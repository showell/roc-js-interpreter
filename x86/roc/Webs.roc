## This module chooses which of a function's values live in the spare
## registers, as one algorithm over facts prepared elsewhere. A place of
## the frame holds many values over a function's run (a bytecode stack
## place holds every temporary pushed at its depth), so the unit here is a
## web: the stores of one place and the loads they reach, joined until
## every load's stores are one web's. Two webs of different places share a
## register when neither is stored while the other is live, so the four
## registers hold far more than four places' worth of values.
##
## **THE INPUTS, PREPARED** (`Prepared`): the statements; what is live
## after each (`FrameValues.live_sets_after`); the stores reaching each
## (`FrameValues.reaching_before`); each statement's loop depth and the
## innermost loops (Registers); the free registers; the places some access
## other than a plain move names (`barred`); and what each statement
## spoils of the free registers (a call all of them, `syscall` r11).
##
## **THE ALGORITHM** (`colored`), four steps:
## 1. **Webs.** Union-find over the stores: each load joins every store
##    reaching it. A load an unknown value reaches (from before the
##    function, or a way the walk can't follow) makes its web unknown, and
##    an unknown web stays in the frame.
## 2. **Weights.** Each store, and each load whose register is read before
##    it is written (a load Moves would drop as dead weighs nothing),
##    weighs 8 to the power of its loop depth. A web an innermost loop
##    carries (loaded and stored in it) ranks before every web no deeper,
##    as the busiest value of a loop must not wait on memory a trip. A web
##    may be colored when it is below `rbp`, its place isn't barred, it
##    isn't unknown, and its place has four moves or more or it has a load
##    in an innermost loop.
## 3. **Interference.** Two webs interfere when either is stored where the
##    other is live after (its place live there, and one of its stores
##    reaching there). A web copied to another place (`mov reg, [a]` then
##    `mov [b], reg`) lives on in the copy: Moves reads the copy from the
##    first web's register while it holds the value, so a web stored while
##    the copy is live interferes with the first web too.
## 4. **Coloring.** In rank order, each web takes the first free register
##    whose webs it doesn't interfere with, when its weight beats the
##    stores and loads around the spoiling statements it is live across
##    (2 moves each, at their depth).
##
## **THE INVARIANT:** a load and every store that may reach it have one
## home: all renamed to one register, or all left in the frame. Webs give
## it by construction (a load joins every store reaching it), and a place
## any load reads an unknown value of stays in the frame whole, since the
## frame is where that value is. `colored` checks it on every compile and
## stops the compile, not the program, when it breaks. (It broke once:
## FrameValues read a slow way's `done` label as an entry from outside, so
## the loads after it read "unknown" and kept the frame while the stores
## before it moved to a register; a loop counter was never reloaded.)
##
## The answer (`Answer`) is the register of each renamed move, the places
## to store before and load after each spoiling statement, and the
## registers used, which Registers saves and restores.
import Assembly
import FrameValues
import InstructionTable
import X86

Webs :: [].{
	Prepared : {
		statements : List(Assembly.Statement),
		live : List(FrameValues.Live),
		reaching : List(Try(FrameValues.Reaching, [Unreached])),
		depths : List(U64),
		innermost : List({ head : U64, back : U64 }),
		free : List(X86.Register),
		barred : Set(I32),
		spoils : List(List(X86.Register)),
	}

	## A colored web, for js-x86's `registers` text.
	Colored : { displacement : I32, register : X86.Register, weight : U64, moves : U64 }

	Answer : {
		moves : Dict(U64, X86.Register),
		around : Dict(U64, List({ displacement : I32, register : X86.Register })),
		registers : List(X86.Register),
		colored : List(Webs.Colored),
	}

	## The answer for one function's prepared facts, by the four steps above.
	colored : Webs.Prepared -> Webs.Answer
	colored = |prepared| {
		{ statements, live, reaching, depths, innermost, free, barred, spoils } = prepared
		unknown = FrameValues.unknown_store(statements)
		moves = place_moves(statements)
		# 1. Webs: each load joins the stores reaching it.
		var $parents = Dict.empty()
		var $unknown_roots = []
		for one in moves {
			if !one.stores {
				stores = reaching_at(reaching, one.at, one.displacement, unknown)
				node = |store| if store == unknown { unknown_node(unknown, one.displacement) } else { store }
				first = node(stores.first() ?? unknown)
				for store in stores {
					$parents = joined($parents, first, node(store))
				}
				if stores.contains(unknown) {
					$unknown_roots = $unknown_roots.append(first)
				}
			}
		}
		parents = $parents
		unknown_roots = $unknown_roots.map(|node| root_of(parents, node))
		# A place any load reads an unknown value of stays in the frame, every
		# web of it: the frame is where that value is.
		unknown_places = moves.keep_if(|one| !one.stores and reaching_at(reaching, one.at, one.displacement, unknown).contains(unknown)).map(|one| one.displacement)
		web_of = |one|
			if one.stores {
				root_of(parents, one.at)
			} else {
				stores = reaching_at(reaching, one.at, one.displacement, unknown)
				first = stores.first() ?? unknown
				root_of(parents, if first == unknown { unknown_node(unknown, one.displacement) } else { first })
			}
		var $webs = Dict.empty()
		for one in moves {
			web = web_of(one)
			before = $webs.get(web) ?? { displacement: one.displacement, stores: [], loads: [] }
			$webs = $webs.insert(
				web,
				if one.stores {
					{ ..before, stores: before.stores.append(one.at) }
				} else {
					{ ..before, loads: before.loads.append(one) }
				},
			)
		}
		webs = $webs
		# 3's liveness: a web is live after `at` when its place is, and one of
		# its stores reaches past `at`.
		live_after = |web, at| {
			one = webs.get(web) ?? crash "Webs.colored: a web"
			place_live = match live.get(at) {
				Ok(set) => FrameValues.may_be_live(set, one.displacement)
				Err(_) => True
			}
			if !place_live {
				False
			} else {
				past = match statements.get(at) {
					Ok(Instruction(instruction)) =>
						match FrameValues.place_of(instruction) {
							Ok({ offset, stores: True }) if offset == one.displacement => [at]
							_ => reaching_at(reaching, at, one.displacement, unknown)
						}
					_ => reaching_at(reaching, at, one.displacement, unknown)
				}
				past.any(|store| store != unknown and root_of(parents, store) == web)
			}
		}
		# 2. Weights.
		in_innermost = |at| innermost.any(|loop| loop.head <= at and at <= loop.back)
		var $place_moves = Dict.empty()
		for one in moves {
			$place_moves = $place_moves.insert(one.displacement, ($place_moves.get(one.displacement) ?? 0) + 1)
		}
		place_moves_of = $place_moves
		depth_at = |at| depths.get(at) ?? 0
		weighed =
			webs
				.to_list()
				.map(
					|(web, one)| {
						store_weight = one.stores.fold(0, |sum, at| sum + depth_weight(depth_at(at)))
						load_weight = one.loads.fold(
							0,
							|sum, load|
								if load_read(statements, load) {
									sum + depth_weight(depth_at(load.at))
								} else {
									sum
								},
						)
						count = one.stores.len() + one.loads.len()
						may =
							one.displacement < 0
							and !barred.contains(one.displacement)
							and !unknown_roots.contains(web)
							and !unknown_places.contains(one.displacement)
							and ((place_moves_of.get(one.displacement) ?? 0) >= 4 or one.loads.any(|load| in_innermost(load.at)))
						carried_depth = innermost.fold(
							Err(NotCarried),
							|found, loop| {
								inside = |at| loop.head <= at and at <= loop.back
								if one.stores.any(inside) and one.loads.any(|load| inside(load.at)) {
									Ok(depth_at(loop.head))
								} else {
									found
								}
							},
						)
						deepest = one.stores.concat(one.loads.map(|load| load.at)).fold(0, |most, at| U64.max(most, depth_at(at)))
						{ web, displacement: one.displacement, weight: store_weight + load_weight, count, may, carried_depth, deepest, rank: 0 }
					},
				)
				.keep_if(|one| one.may)
		ranked =
			weighed
				.map(
					|one| {
						rank = match one.carried_depth {
							Ok(depth) => {
								shallower = weighed.keep_if(|other| !is_carried(other.carried_depth) and other.deepest <= depth)
								U64.max(one.weight, shallower.fold(0, |most, other| U64.max(most, other.weight + 1)))
							}
							Err(_) => one.weight
						}
						{ ..one, rank }
					},
				)
				.sort_with(rank_order)
		# 3. Interference, with copies.
		copies = copies_of(statements, moves, web_of)
		stored_while_live = |one, other|
			(webs.get(one) ?? crash "Webs.colored: a web").stores.any(|at| live_after(other, at))
		apart = |one, other| !stored_while_live(one, other) and !stored_while_live(other, one)
		interferes = |one, other| {
			copied = |web| copies.keep_if(|pair| pair.from == web).map(|pair| pair.to)
			!apart(one, other)
			or copied(one).any(|copy| copy != other and !apart(copy, other))
			or copied(other).any(|copy| copy != one and !apart(one, copy))
		}
		# 4. Coloring.
		spoiling = spoils.map_with_index(|spoiled, at| { at, spoiled }).keep_if(|one| !one.spoiled.is_empty())
		spill_cost = |web|
			spoiling.fold(
				0,
				|sum, one|
					if live_after(web, one.at) {
						sum + 2 * depth_weight(depth_at(one.at))
					} else {
						sum
					},
			)
		var $chosen = []
		for one in ranked {
			if one.weight > spill_cost(one.web) {
				var $given = []
				for register in free {
					if $given.is_empty() {
						holders = $chosen.keep_if(|pick| X86.register_index(pick.register) == X86.register_index(register))
						if holders.all(|pick| !interferes(pick.web, one.web)) {
							$given = [register]
						}
					}
				}
				for register in $given {
					$chosen = $chosen.append({ web: one.web, displacement: one.displacement, register, weight: one.weight, count: one.count })
				}
			}
		}
		chosen = $chosen
		register_of = |web| chosen.find_first(|pick| pick.web == web).map_ok(|pick| pick.register)
		var $renamed = Dict.empty()
		for one in moves {
			match register_of(web_of(one)) {
				Ok(register) => {
					$renamed = $renamed.insert(one.at, register)
				}
				Err(_) => {}
			}
		}
		renamed = $renamed
		# THE INVARIANT, held at every compile: a load and every store
		# reaching it are renamed to one register, or all left in the frame.
		for one in moves {
			if !one.stores {
				home = renamed.get(one.at)
				for store in reaching_at(reaching, one.at, one.displacement, unknown) {
					store_home = if store == unknown { Err(Frame) } else { renamed.get(store) }
					same_home = match (home, store_home) {
						(Ok(left), Ok(right)) => X86.register_index(left) == X86.register_index(right)
						(Err(_), Err(_)) => True
						_ => False
					}
					if !same_home {
						crash "Webs.colored: the load at ${one.at.to_str()} and a store reaching it (${store.to_str()}) have different homes"
					}
				}
			}
		}
		var $around = Dict.empty()
		for one in spoiling {
			kept = chosen.keep_if(
				|pick|
					one.spoiled.any(|register| X86.register_index(register) == X86.register_index(pick.register))
					and live_after(pick.web, one.at),
			)
			if !kept.is_empty() {
				$around = $around.insert(one.at, kept.map(|pick| { displacement: pick.displacement, register: pick.register }))
			}
		}
		var $registers = []
		for pick in chosen {
			if !$registers.any(|register| X86.register_index(register) == X86.register_index(pick.register)) {
				$registers = $registers.append(pick.register)
			}
		}
		{
			moves: renamed,
			around: $around,
			registers: $registers,
			colored: chosen.map(|pick| { displacement: pick.displacement, register: pick.register, weight: pick.weight, moves: pick.count }),
		}
	}
}

## A web weighed and ranked (`colored`'s step 2).
Ranked : {
	web : U64,
	displacement : I32,
	weight : U64,
	count : U64,
	may : Bool,
	carried_depth : Try(U64, [NotCarried]),
	deepest : U64,
	rank : U64,
}

## One plain move of a place: its statement, its place, whether it stores,
## and the register it moves (a general one or an xmm one).
PlaceMove : { at : U64, displacement : I32, stores : Bool, moved : InstructionTable.OperandRegister }

## Every plain move of a place at `rbp`, in order.
place_moves : List(Assembly.Statement) -> List(PlaceMove)
place_moves = |statements| {
	var $moves = []
	var $at = 0
	for statement in statements {
		at = $at
		$at = $at + 1
		match statement {
			Instruction(instruction) =>
				match (FrameValues.place_of(instruction), instruction) {
					(Ok({ offset, stores }), MovRegMem({ to, from: _ })) => {
						$moves = $moves.append({ at, displacement: offset, stores, moved: General(to) })
					}
					(Ok({ offset, stores }), MovMemReg({ to: _, from })) => {
						$moves = $moves.append({ at, displacement: offset, stores, moved: General(from) })
					}
					(Ok({ offset, stores }), MovsdLoad({ to, from: _ })) => {
						$moves = $moves.append({ at, displacement: offset, stores, moved: Xmm(to) })
					}
					(Ok({ offset, stores }), MovsdStore({ to: _, from })) => {
						$moves = $moves.append({ at, displacement: offset, stores, moved: Xmm(from) })
					}
					_ => {}
				}
			_ => {}
		}
	}
	$moves
}

## The stores of `displacement` reaching statement `at`, `unknown` for a
## place no store names there, none where no way reaches.
reaching_at : List(Try(FrameValues.Reaching, [Unreached])), U64, I32, U64 -> List(U64)
reaching_at = |reaching, at, displacement, unknown|
	match reaching.get(at) {
		Ok(Ok(sets)) => sets.get(displacement) ?? [unknown]
		Ok(Err(Unreached)) => []
		Err(_) => [unknown]
	}

## The union-find node standing for an unknown value of a place.
unknown_node : U64, I32 -> U64
unknown_node = |unknown, displacement| unknown + 1 + (displacement.to_i64() + 2147483648).to_u64_wrap()

## The root of a node's set.
root_of : Dict(U64, U64), U64 -> U64
root_of = |parents, node| {
	var $at = node
	var $going = True
	while $going {
		match parents.get($at) {
			Ok(parent) if parent != $at => {
				$at = parent
			}
			_ => {
				$going = False
			}
		}
	}
	$at
}

## The sets of `one` and `other` joined.
joined : Dict(U64, U64), U64, U64 -> Dict(U64, U64)
joined = |parents, one, other| {
	one_root = root_of(parents, one)
	other_root = root_of(parents, other)
	if one_root == other_root {
		parents
	} else {
		parents.insert(other_root, one_root)
	}
}

## Whether a load's register is read before it is written again, along
## the straight run after it: any statement but an instruction or a label
## (a jump, a call) may read it.
load_read : List(Assembly.Statement), PlaceMove -> Bool
load_read = |statements, load| {
	var $at = load.at + 1
	var $settled = False
	var $answer = True
	while !$settled {
		match statements.get($at) {
			Ok(Instruction(instruction)) => {
				operands = InstructionTable.operands_of(instruction)
				implicit = InstructionTable.form_of(instruction).implicit
				same = |unit| same_unit(unit, load.moved)
				based = operands.mems.any(|mem| mem_names(mem, load.moved))
				reads = operands.reads.any(same) or implicit.reads.any(|register| same(General(register))) or based
				writes = operands.writes.any(same) or implicit.writes.any(|register| same(General(register)))
				if reads {
					$answer = True
					$settled = True
				} else if writes {
					$answer = False
					$settled = True
				}
			}
			Ok(Mark(_)) => {}
			Ok(_) => {
				$answer = True
				$settled = True
			}
			Err(_) => {
				$answer = True
				$settled = True
			}
		}
		$at = $at + 1
	}
	$answer
}

## Whether two operand registers are one.
same_unit : InstructionTable.OperandRegister, InstructionTable.OperandRegister -> Bool
same_unit = |one, other|
	match (one, other) {
		(General(left), General(right)) => X86.register_index(left) == X86.register_index(right)
		(Xmm(left), Xmm(right)) => X86.xmm_index(left) == X86.xmm_index(right)
		_ => False
	}

## Whether a memory operand's base or index is the register.
mem_names : X86.Mem, InstructionTable.OperandRegister -> Bool
mem_names = |mem, unit|
	match (mem, unit) {
		(Based({ base, index: Scaled({ reg, scale: _ }), displacement: _ }), General(register)) =>
			X86.register_index(base) == X86.register_index(register) or X86.register_index(reg) == X86.register_index(register)
		(Based({ base, index: NoIndex, displacement: _ }), General(register)) =>
			X86.register_index(base) == X86.register_index(register)
		_ => False
	}

## Each copy of one web's value into another place: a load of the first
## right before a store of the same register to the second.
copies_of : List(Assembly.Statement), List(PlaceMove), (PlaceMove -> U64) -> List({ from : U64, to : U64 })
copies_of = |_, moves, web_of| {
	var $copies = []
	var $before = Err(NoMove)
	for one in moves {
		match $before {
			Ok(load) if !load.stores and one.stores and one.at == load.at + 1 and same_unit(load.moved, one.moved) => {
				from = web_of(load)
				to = web_of(one)
				if from != to {
					$copies = $copies.append({ from, to })
				}
			}
			_ => {}
		}
		$before = Ok(one)
	}
	$copies
}

## What one move weighs at a loop depth: 8 times what it weighs one loop
## out, to four loops deep.
depth_weight : U64 -> U64
depth_weight = |depth| {
	var $weight = 1
	for _ in 0..<U64.min(depth, 4) {
		$weight = $weight * 8
	}
	$weight
}

## Higher rank first, then heavier, then the place nearer `rbp`, then the
## earlier web: a total order, so the coloring is the same every compile.
rank_order : Ranked, Ranked -> [Before, Same, After]
rank_order = |one, other|
	if one.rank != other.rank {
		if one.rank > other.rank { Before } else { After }
	} else if one.weight != other.weight {
		if one.weight > other.weight { Before } else { After }
	} else if one.displacement != other.displacement {
		if one.displacement > other.displacement { Before } else { After }
	} else if one.web != other.web {
		if one.web < other.web { Before } else { After }
	} else {
		Same
	}

## Whether a web is carried by an innermost loop.
is_carried : Try(U64, [NotCarried]) -> Bool
is_carried = |carried|
	match carried {
		Ok(_) => True
		Err(_) => False
	}
