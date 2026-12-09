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
## (`FrameValues.reaching_sets_before`); each statement's loop depth and the
## innermost loops (Registers); the free registers; the places some access
## other than a plain move names (`barred`); and what each statement
## spoils of the free registers (a call all of them, `syscall` r11).
##
## **THE ALGORITHM** (`coloring`), four steps:
## 1. **Webs.** Union-find over the stores: each load joins every store
##    reaching it. A load an unknown value reaches (from before the
##    function, or a way the walk can't follow) makes its web unknown, and
##    an unknown web stays in the frame.
## 2. **Weights.** Each store, and each load whose register is read before
##    it is written (a load Moves would drop as dead weighs nothing),
##    weighs 8 to the power of its loop depth. A dead copy weighs nothing
##    too: a load read only by the store right after it, a store to a place
##    no way loads back (FrameValues' live sets), which FrameValues'
##    `drop_dead_stores` takes out after Registers, and Moves the load with
##    it (squares' inner loop has four such copies of its array, and they
##    won the array `rbx` over values every step reads). So do a dead store
##    and a load FrameValues forwards (`FrameValues.forwarded_loads`: a
##    register, an immediate or another place serves it), and a web no load
##    of which does work weighs nothing, its stores included: in the frame
##    FrameValues serves it for free (dot's copy of its length, in a
##    register, kept the loop's compare from reading the length's place
##    itself). A web whose store is read
##    on one way of the first branch after it, and by no deeper loop,
##    weighs nothing (in the frame,
##    Sinking computes it on that way alone). A web an innermost loop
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
## home: all renamed to one register, or all left in the frame, but for a
## split web, whose stores before its reload stay in the frame and reach
## its loads only through the reload into their register. Webs give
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
import Moves
import X86

Webs :: [].{
	Prepared : {
		statements : List(Assembly.Statement),
		live_sets : List(FrameValues.Live),
		reaching_sets : List(Try(FrameValues.Reaching, [Unreached])),
		depths : List(U64),
		innermost_loops : List({ head : U64, back : U64 }),
		free_registers : List(X86.Register),
		extra_registers : List(X86.Register),
		busy_sets : List({ read_after : U32, written : U32 }),
		barred : Set(I32),
		spoils : List(List(X86.Register)),
		forwarded : Set(U64),
	}

	## A colored web, for js-x86's `registers` text.
	Colored : {
		displacement : I32,
		register : X86.Register,
		weight : U64,
		moves : U64,
	}

	Answer : {
		moves : Dict(U64, X86.Register),
		reloads : Dict(U64, List({ displacement : I32, register : X86.Register })),
		around : Dict(U64, List({ displacement : I32, register : X86.Register })),
		registers : List(X86.Register),
		colored_webs : List(Webs.Colored),
	}

	## The answer for one function's prepared facts, by the four steps above.
	coloring : Webs.Prepared -> Webs.Answer
	coloring = |prepared| {
		{
			statements,
			live_sets: live,
			reaching_sets: reaching,
			depths,
			innermost_loops: innermost,
			free_registers: free,
			extra_registers: extra,
			busy_sets: busy_parts,
			barred,
			spoils,
			forwarded,
		} = prepared
		busy = busy_parts.map(|one| U32.bitwise_or(one.read_after, one.written))
		# The number FrameValues' reaching sets give a value from before the
		# function or from a way its walk can't follow: the statements' count.
		unknown = statements.len()
		moves = place_moves(statements)
		# 1. Webs: each load joins the stores reaching it.
		var $parents = Dict.empty()
		var $unknown_roots = []
		for one in moves {
			if !one.stores {
				stores = reaching_stores({
					reaching_sets: reaching,
					at: one.at,
					displacement: one.displacement,
					unknown,
				})
				node = |store| if store == unknown {
					unknown_node(unknown, one.displacement)
				} else {
					store
				}
				first = node(stores.first() ?? unknown)
				for store in stores {
					$parents = union_of($parents, { first, other: node(store) })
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
		unknown_places = moves.keep_if(
			|one| {
				stores = reaching_stores({
					reaching_sets: reaching,
					at: one.at,
					displacement: one.displacement,
					unknown,
				})
				!one.stores and stores.contains(unknown)
			},
		).map(|one| one.displacement)
		web_of = |one|
			if one.stores {
				root_of(parents, one.at)
			} else {
				stores = reaching_stores({
					reaching_sets: reaching,
					at: one.at,
					displacement: one.displacement,
					unknown,
				})
				first = stores.first() ?? unknown
				root_of(
					parents,
					if first == unknown {
						unknown_node(unknown, one.displacement)
					} else {
						first
					},
				)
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
			one = webs.get(web) ?? crash "Webs.coloring: a web"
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
							_ => reaching_stores({
								reaching_sets: reaching,
								at,
								displacement: one.displacement,
								unknown,
							})
						}
					_ => reaching_stores({
						reaching_sets: reaching,
						at,
						displacement: one.displacement,
						unknown,
					})
				}
				past.any(|store| store != unknown and root_of(parents, store) == web)
			}
		}
		# 2. Weights.
		in_innermost = |at| innermost.any(|loop| loop.head <= at and at <= loop.back)
		var $label_at = Dict.empty()
		var $marked_at = 0
		for statement in statements {
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					$label_at = $label_at.insert(label, $marked_at)
				}
				_ => {}
			}
			$marked_at = $marked_at + 1
		}
		label_at = $label_at
		var $jumps_to = Dict.empty()
		var $slow_done = Dict.empty()
		var $walked = 0
		for statement in statements {
			match statement {
				JmpTo(label) | JccTo({ condition: _, label }) => {
					before = $jumps_to.get(label) ?? []
					# Let go of the list first, so the append grows it in place.
					$jumps_to = $jumps_to.insert(label, [])
					$jumps_to = $jumps_to.insert(label, before.append($walked))
				}
				SlowMark({ label, done }) => {
					$slow_done = $slow_done.insert(label, done)
				}
				_ => {}
			}
			$walked = $walked + 1
		}
		jumps_to = $jumps_to
		slow_done = $slow_done
		# Whether a web is live just before statement `at`.
		live_before = |web, at, displacement|
			match statements.get(at) {
				Ok(Instruction(instruction)) =>
					match FrameValues.place_of(instruction) {
						Ok({ offset, stores }) if offset == displacement => !stores
						_ => live_after(web, at)
					}
				Ok(_) => live_after(web, at)
				Err(_) => False
			}
		# Whether a store's value is read on one way of the first branch after
		# it and not the other: Sinking moves such a store, and what computes
		# it, onto the way that reads it, which only the frame allows.
		read_one_way = |web, store, displacement| {
			var $at = store + 1
			var $answer = False
			var $going = True
			while $going {
				match statements.get($at) {
					Ok(Mark(_)) | Ok(SlowMark(_)) => {}
					Ok(Instruction(instruction)) =>
						match FrameValues.place_of(instruction) {
							Ok({ offset, stores: _ }) if offset == displacement => {
								$going = False
							}
							_ => {}
						}
					Ok(JccTo({ condition: _, label })) => {
						taken = match label_at.get(label) {
							Ok(marked) => live_before(web, marked, displacement)
							Err(_) => True
						}
						falls = live_before(web, $at + 1, displacement)
						$answer = taken != falls
						$going = False
					}
					_ => {
						$going = False
					}
				}
				$at = $at + 1
			}
			$answer
		}
		var $place_moves = Dict.empty()
		for one in moves {
			$place_moves = $place_moves.insert(
				one.displacement,
				match $place_moves.get(one.displacement) {
					Ok(before) => before + 1
					Err(_) => 1
				},
			)
		}
		place_moves_of = $place_moves
		depth_at = |at| depths.get(at) ?? crash "Webs.coloring: a statement's depth"
		# A dead store: one to a place no way loads back before storing it
		# again (FrameValues' live sets, whose `drop_dead_stores` takes it out
		# after Registers). A dead copy: a load whose register goes only to a
		# dead store right after it (`mov rax, [a]`, `mov [b], rax`, `b` never
		# loaded back, `rax` written before it is read again), which does no
		# work a register would save.
		dead_store = |at, displacement|
			match live.get(at) {
				Ok(set) => !FrameValues.may_be_live(set, displacement)
				Err(_) => False
			}
		var $stored_at = Dict.empty()
		for one in moves {
			if one.stores {
				$stored_at = $stored_at.insert(one.at, one)
			}
		}
		stored_at = $stored_at
		dead_copy = |load|
			match stored_at.get(load.at + 1) {
				Ok(store) =>
					same_unit(store.moved, load.moved)
						and dead_store(store.at, store.displacement)
						and !load_read(statements, store)
				Err(_) => False
			}
		weighed =
			webs
				.to_list()
				.map(
					|(web, one)| {
						# A dead store weighs nothing, and so does a load the frame
						# serves without loading its place (FrameValues forwards it).
						store_weight = one.stores.fold(
							0,
							|sum, at|
								if dead_store(at, one.displacement) {
									sum
								} else {
									sum + depth_weight(depth_at(at))
								},
						)
						forwarded_load = |load| forwarded.contains(load.at)
						works = |load| load_read(
							statements,
							load,
						) and !dead_copy(load) and !forwarded_load(load)
						load_weight = one.loads.fold(
							0,
							|sum, load|
								if works(load) {
									sum + depth_weight(depth_at(load.at))
								} else {
									sum
								},
						)
						count = one.stores.len() + one.loads.len()
						# A web read on one way of a branch weighs nothing: in the frame,
						# Sinking computes it on that way alone.
						# Sinking moves a store along its way, never into a loop, so a
						# value a deeper loop reads isn't sunk.
						deeper_than = |store, load| depth_at(load.at) > depth_at(store)
						read_deeper = |store| one.loads.any(|load| deeper_than(store, load))
						sunk = one.stores.any(
							|store| read_one_way(
								web,
								store,
								one.displacement,
							) and !read_deeper(store),
						)
						moves_of_place =
							place_moves_of.get(one.displacement) ?? crash "Webs: a place's moves"
						place_moved_often = moves_of_place >= 4
						loaded_innermost = one.loads.any(|load| in_innermost(load.at))
						# In a function with a loop, a web no loop moves stays in the frame:
						# there a register only trades a frame move for a register move,
						# while FrameValues forwards the frame's and drops its dead stores.
						stored_in_a_loop = one.stores.any(|at| depth_at(at) > 0)
						in_a_loop = stored_in_a_loop or one.loads.any(|load| depth_at(load.at) > 0)
						may =
							one.displacement < 0
								and !barred.contains(one.displacement)
								and !unknown_roots.contains(web)
								and !unknown_places.contains(one.displacement)
								and (place_moved_often or loaded_innermost)
								and (innermost.is_empty() or in_a_loop)
						carried_depth = innermost.fold(
							Err(NotCarried),
							|found, loop| {
								inside = |at| loop.head <= at and at <= loop.back
								# Carried: loaded in the loop before its first store there,
								# so the load reads the last trip's store.
								first_store = one.stores.keep_if(inside).fold(
									loop.back + 1,
									|least, at| U64.min(least, at),
								)
								loaded_first = one.loads.any(
									|load| inside(load.at) and load.at < first_store,
								)
								if first_store <= loop.back and loaded_first {
									Ok(depth_at(loop.head))
								} else {
									found
								}
							},
						)
						deepest = one.stores.concat(one.loads.map(|load| load.at)).fold(
							0,
							|most, at| U64.max(most, depth_at(at)),
						)
						# A web no load of which does work holds nothing a register
						# would save: its stores weigh nothing either.
						weight = if sunk or load_weight == 0 {
							0
						} else {
							store_weight + load_weight
						}
						{
							web,
							displacement: one.displacement,
							weight,
							count,
							may,
							carried_depth,
							deepest,
							rank: 0,
						}
					},
				)
				.keep_if(|one| one.may)
		ranked =
			weighed
				.map(
					|one| {
						rank = match one.carried_depth {
							Ok(depth) => {
								no_deeper = |other|
									!is_carried(other.carried_depth) and other.deepest <= depth
								shallower = weighed.keep_if(no_deeper)
								U64.max(
									one.weight,
									shallower.fold(
										0,
										|most, other| U64.max(most, other.weight + 1),
									),
								)
							}
							Err(_) => one.weight
						}
						{ ..one, rank }
					},
				)
				.sort_with(rank_order)
		# 3. Interference, with copies.
		# Each copy of one web's value into another place: a load of the
		# first right before a store of the same register to the second.
		var $copies = []
		var $before = Err(NoMove)
		for one in moves {
			match $before {
				Ok(load) if !load.stores and one.stores and one.at == load.at + 1 and same_unit(
					load.moved,
					one.moved,
				) => {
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
		copies = $copies
		stored_while_live = |one, other|
			(webs.get(one) ?? crash "Webs.coloring: a web").stores.any(|at| live_after(other, at))
		apart = |one, other| !stored_while_live(one, other) and !stored_while_live(other, one)
		interferes = |one, other| {
			copied = |web| copies.keep_if(|pair| pair.from == web).map(|pair| pair.to)
			!apart(one, other)
				or copied(one).any(|copy| copy != other and !apart(copy, other))
				or copied(other).any(|copy| copy != one and !apart(one, copy))
		}
		# 4. Coloring.
		spoiling = spoils.map_with_index(
			|spoiled, at| { at, spoiled },
		).keep_if(|one| !one.spoiled.is_empty())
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
		# An extra register is precolored: the lowering writes and reads it
		# itself, so a web may take one only where it is free all along the
		# web's life (`busy`, Moves' walk of the statements as written).
		bit_of = |register| U32.shl_wrap(1, X86.register_index(register))
		free_along = |web, register| {
			stores = (webs.get(web) ?? crash "Webs.coloring: a web").stores
			busy
				.map_with_index(|bits, at| { bits, at })
				.all(
					|one| U32.bitwise_and(
						one.bits,
						bit_of(register),
					) == 0 or !(live_after(web, one.at) or stores.contains(one.at)),
				)
		}
		# A web whose only clashes with an extra register come before its
		# first load is split: its stores before the point past the last
		# clash and the statement after it (which may read the register)
		# stay in the frame, and one reload into the register there
		# serves every load after it. The stores before it must sit in one
		# straight run up to the point, so every way from them to a load
		# passes the reload.
		split_point = |web, register| {
			stores = (webs.get(web) ?? crash "Webs.coloring: a web").stores
			loads = (webs.get(web) ?? crash "Webs.coloring: a web").loads
			clashes = busy
				.map_with_index(|bits, at| { bits, at })
				.keep_if(
					|one| U32.bitwise_and(one.bits, bit_of(register)) != 0
						and (live_after(web, one.at) or stores.contains(one.at)),
				)
				.map(|one| one.at)
			# A statement's busy bits are what it writes and what is read after
			# it, so the statement after the last clash may still read the
			# register (the clash's read): the reload goes after that one too.
			point = clashes.fold(0, |most, at| U64.max(most, at + 2))
			before = stores.keep_if(|at| at < point)
			first = before.fold(point, |least, at| U64.min(least, at))
			inside = |label|
				match label_at.get(label) {
					Ok(marked) => marked >= first and marked < point
					Err(_) => False
				}
			# No way into the run but its start, and none out of it but a
			# call that comes back or a slow way that comes back into it.
			entered_only_inside = |label|
				(jumps_to.get(label) ?? []).all(|at| at >= first and at < point)
			straight = statements
				.sublist({ start: first, len: point - first })
				.all(
					|statement|
						match statement {
							Instruction(_) | CallTo(_) => True
							Mark(label) | SlowMark({ label, done: _ }) => entered_only_inside(label)
							JmpTo(label) | JccTo({ condition: _, label }) =>
								inside(label)
									or (
										match slow_done.get(label) {
											Ok(done) => inside(done)
											Err(_) => False
										}
									)
							_ => False
						},
				)
			none_loaded_before = loads.all(|load| load.at >= point)
			# The reload writes the register: the lowering reads it no more
			# from the point on before writing it again.
			read_on = match busy_parts.get(point - 1) {
				Ok(one) => U32.bitwise_and(one.read_after, bit_of(register)) != 0
				Err(_) => True
			}
			reload_free = none_loaded_before and straight and !read_on
			if !clashes.is_empty() and !before.is_empty() and reload_free {
				Ok(point)
			} else {
				Err(NoSplit)
			}
		}
		var $chosen = []
		for one in ranked {
			if one.weight > spill_cost(one.web) {
				var $given = []
				# The extra registers cost their save and restore on every call of
				# the function; static depth can't count calls, so only a web a
				# loop inside a loop moves takes one.
				extra_worth = one.deepest >= 2

				candidates = free.concat(
					if extra_worth {
						extra
					} else {
						[]
					},
				)
				for register in candidates {
					if $given.is_empty() {
						holders = $chosen.keep_if(|pick| same_register(pick.register, register))
						precolored = extra.any(|other| same_register(other, register))
						apart_from_holders = holders.all(|pick| !interferes(pick.web, one.web))
						if apart_from_holders and (!precolored or free_along(one.web, register)) {
							$given = [{ register, from: 0 }]
						} else if apart_from_holders and precolored {
							match split_point(one.web, register) {
								Ok(point) => {
									$given = [{ register, from: point }]
								}
								Err(_) => {}
							}
						}
					}
				}
				for { register, from } in $given {
					$chosen = $chosen.append({
						web: one.web,
						displacement: one.displacement,
						register,
						from,
						weight: one.weight,
						count: one.count,
					})
				}
			}
		}
		chosen = $chosen
		pick_of = |web| chosen.find_first(|pick| pick.web == web)
		var $renamed = Dict.empty()
		var $split_stores = Dict.empty()
		for one in moves {
			match pick_of(web_of(one)) {
				Ok(pick) if one.stores and one.at < pick.from => {
					$split_stores = $split_stores.insert(one.at, pick.register)
				}
				Ok(pick) => {
					$renamed = $renamed.insert(one.at, pick.register)
				}
				Err(_) => {}
			}
		}
		renamed = $renamed
		split_stores = $split_stores
		var $reloads = Dict.empty()
		for pick in chosen {
			if pick.from > 0 {
				before = $reloads.get(pick.from) ?? []
				reload = { displacement: pick.displacement, register: pick.register }
				# Let go of the list first, so the append grows it in place.
				$reloads = $reloads.insert(pick.from, [])
				$reloads = $reloads.insert(pick.from, before.append(reload))
			}
		}
		# THE INVARIANT, held at every compile: a load and every store
		# reaching it are renamed to one register, or all left in the frame.
		for one in moves {
			if !one.stores {
				home = renamed.get(one.at)
				for store in reaching_stores({
					reaching_sets: reaching,
					at: one.at,
					displacement: one.displacement,
					unknown,
				}) {
					# A split web's store before its reload reaches the load
					# through the reload, into the load's register.
					store_home = if store == unknown {
						Err(Frame)
					} else {
						match renamed.get(store) {
							Ok(register) => Ok(register)
							Err(_) => split_stores.get(store)
						}
					}
					same_home = match (home, store_home) {
						(Ok(left), Ok(right)) => same_register(left, right)
						(Err(_), Err(_)) => True
						_ => False
					}
					if !same_home {
						load_at = one.at.to_str()
						store_at = store.to_str()
						crash "Webs.coloring: load ${load_at}, store ${store_at}: two homes"
					}
				}
			}
		}
		# THE EXTRA REGISTERS' RULES, held at every compile. A web in rsi or
		# rdi, which the lowering writes and reads itself:
		# - is moved by a loop inside a loop;
		# - holds its register only where the lowering neither writes it nor
		#   reads it after (`busy`), from its reload on when it is split;
		# - when split, is reloaded where the lowering reads the register no
		#   more, after its last store before the reload, and loaded only
		#   after the reload, in a run no way enters but at its start.
		for pick in chosen {
			if extra.any(|other| same_register(other, pick.register)) {
				web = webs.get(pick.web) ?? crash "Webs.coloring: a web"
				place = pick.displacement.to_str()
				deepest = web.stores.concat(web.loads.map(|load| load.at)).fold(
					0,
					|most, at| U64.max(most, depth_at(at)),
				)
				if deepest < 2 {
					crash "Webs.coloring: ${place}'s extra register outside a loop in a loop"
				}
				bit = bit_of(pick.register)
				busy_held = busy.map_with_index(|bits, at| { bits, at }).any(
					|one|
						one.at >= pick.from
							and U32.bitwise_and(one.bits, bit) != 0
							and (live_after(pick.web, one.at) or web.stores.contains(one.at)),
				)
				if busy_held {
					crash "Webs.coloring: ${place}'s extra register is busy"
				}
				if pick.from > 0 {
					read_on = match busy_parts.get(pick.from - 1) {
						Ok(one) => U32.bitwise_and(one.read_after, bit) != 0
						Err(_) => True
					}
					loaded_early = web.loads.any(|load| load.at < pick.from)
					first = web.stores.keep_if(|at| at < pick.from).fold(
						pick.from,
						|least, at| U64.min(least, at),
					)
					entered = |label|
						(jumps_to.get(label) ?? []).any(|at| at < first or at >= pick.from)
					entered_inside = statements.sublist({
						start: first,
						len: pick.from - first,
					}).any(
						|statement|
							match statement {
								Mark(label) | SlowMark({ label, done: _ }) => entered(label)
								_ => False
							},
					)
					if read_on or loaded_early or entered_inside {
						crash "Webs.coloring: ${place}'s split breaks the reload rule"
					}
				}
			}
		}
		var $around = Dict.empty()
		for one in spoiling {
			kept = chosen.keep_if(
				|pick|
					one.spoiled.any(|register| same_register(register, pick.register))
						and live_after(pick.web, one.at),
			)
			if !kept.is_empty() {
				$around = $around.insert(
					one.at,
					kept.map(|pick| { displacement: pick.displacement, register: pick.register }),
				)
			}
		}
		# THE SPOILING RULE, held at every compile: a colored web live across a
		# statement that spoils its register is stored before it and loaded
		# after it.
		around = $around
		for one in spoiling {
			for pick in chosen {
				spoiled = one.spoiled.any(|register| same_register(register, pick.register))
				if spoiled and live_after(pick.web, one.at) {
					kept = (around.get(one.at) ?? []).any(
						|held| held.displacement == pick.displacement and same_register(
							held.register,
							pick.register,
						),
					)
					if !kept {
						place = pick.displacement.to_str()
						crash "Webs.coloring: ${place} spoiled, unkept"
					}
				}
			}
		}
		var $registers = []
		for pick in chosen {
			if !$registers.any(|register| same_register(register, pick.register)) {
				$registers = $registers.append(pick.register)
			}
		}
		{
			moves: renamed,
			reloads: $reloads,
			around,
			registers: $registers,
			colored_webs: chosen.map(
				|pick| {
					displacement: pick.displacement,
					register: pick.register,
					weight: pick.weight,
					moves: pick.count,
				},
			),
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
PlaceMove : {
	at : U64,
	displacement : I32,
	stores : Bool,
	moved : InstructionTable.OperandRegister,
}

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
						$moves = $moves.append({
							at,
							displacement: offset,
							stores,
							moved: General(to),
						})
					}
					(Ok({ offset, stores }), MovMemReg({ to: _, from })) => {
						$moves = $moves.append({
							at,
							displacement: offset,
							stores,
							moved: General(from),
						})
					}
					(Ok({ offset, stores }), MovsdLoad({ to, from: _ })) => {
						$moves = $moves.append({
							at,
							displacement: offset,
							stores,
							moved: Xmm(to),
						})
					}
					(Ok({ offset, stores }), MovsdStore({ to: _, from })) => {
						$moves = $moves.append({
							at,
							displacement: offset,
							stores,
							moved: Xmm(from),
						})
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
reaching_stores : {
	reaching_sets : List(Try(FrameValues.Reaching, [Unreached])),
	at : U64,
	displacement : I32,
	unknown : U64,
} -> List(U64)
reaching_stores = |{ reaching_sets, at, displacement, unknown }|
	match reaching_sets.get(at) {
		Ok(Ok(sets)) => sets.get(displacement) ?? [unknown]
		Ok(Err(Unreached)) => []
		Err(_) => [unknown]
	}

## The union-find node standing for an unknown value of a place.
unknown_node : U64, I32 -> U64
unknown_node = |
	unknown,
	displacement,
| unknown + 1 + (displacement.to_i64() + 2147483648).to_u64_wrap()

## The sets with two nodes' sets made one, the first's root the root.
union_of : Dict(U64, U64), { first : U64, other : U64 } -> Dict(U64, U64)
union_of = |parents, { first, other }| {
	first_root = root_of(parents, first)
	other_root = root_of(parents, other)
	if first_root == other_root {
		parents
	} else {
		parents.insert(other_root, first_root)
	}
}

## Joining 1 and 2, then 3 and 2, gives all three 3's root.
expect {
	parents = union_of(union_of(Dict.empty(), { first: 1, other: 2 }), { first: 3, other: 2 })
	root_of(parents, 1) == 3 and root_of(parents, 2) == 3 and root_of(parents, 3) == 3
}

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

## Whether a load's register is read before it is written again, along
## the straight run after it: any statement but an instruction or a label
## (a jump, a call) may read it, and so may any instruction Moves takes to
## read every register (`Moves.accesses`' `Opaque`: a `ret`, a raw jump or
## call, a `syscall`, a 64-bit divide).
load_read : List(Assembly.Statement), PlaceMove -> Bool
load_read = |statements, load| {
	var $at = load.at + 1
	var $settled = False
	var $answer = True
	while !$settled {
		match statements.get($at) {
			Ok(Instruction(instruction)) if Moves.accesses(instruction) == Err(Opaque) => {
				$answer = True
				$settled = True
			}
			Ok(Instruction(instruction)) => {
				operands = InstructionTable.operands_of(instruction)
				implicit = InstructionTable.form_of(instruction).implicit
				same = |unit| same_unit(unit, load.moved)
				based = operands.mems.any(|mem| mem_names(mem, load.moved))
				same_general = |register| same(General(register))
				reads = operands.reads.any(same) or implicit.reads.any(same_general) or based
				writes = operands.writes.any(same) or implicit.writes.any(same_general)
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
		(General(left), General(right)) => same_register(left, right)
		(Xmm(left), Xmm(right)) => X86.xmm_index(left) == X86.xmm_index(right)
		_ => False
	}

## Whether a memory operand's base or index is the register.
mem_names : X86.Mem, InstructionTable.OperandRegister -> Bool
mem_names = |mem, unit|
	match (mem, unit) {
		(
			Based(
				{
					base,
					index: Scaled({ reg, scale: _ }),
					displacement: _,
				},
			),
			General(register),
		) =>
			same_register(base, register) or same_register(reg, register)
		(Based({ base, index: NoIndex, displacement: _ }), General(register)) =>
			same_register(base, register)
		_ => False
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
		if one.rank > other.rank {
			Before
		} else {
			After
		}
	} else if one.weight != other.weight {
		if one.weight > other.weight {
			Before
		} else {
			After
		}
	} else if one.displacement != other.displacement {
		if one.displacement > other.displacement {
			Before
		} else {
			After
		}
	} else if one.web != other.web {
		if one.web < other.web {
			Before
		} else {
			After
		}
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

## ── Expects: one function's statements in a frame, promoted as Registers does ──

## A web split for an extra register is reloaded after the lowering's last
## read of the register: `mov rdx, [rdi+16]` after the web's store reads
## rdi, so the reload goes after it, before the web's first load
## (kava/tests/words-fallback-walked-rows.kava died when it went before).
expect {
	place = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -8,
	})
	through_rdi = |displacement| Based({ base: Rdi, index: NoIndex, displacement })
	framed = [
		Assembly.Statement.Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: 48,
			}),
		),
		Mark("outer"),
		Mark("inner"),
		Instruction(MovRegReg({ to: Rdi, from: Rax })),
		Instruction(MovRegMem({ to: Rcx, from: through_rdi(0) })),
		Instruction(MovMemReg({ to: place, from: Rcx })),
		Instruction(MovRegMem({ to: Rdx, from: through_rdi(16) })),
		Instruction(MovRegMem({ to: Rax, from: place })),
		Instruction(MovRegMem({ to: Rcx, from: place })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rdx,
			}),
		),
		JccTo({ condition: L, label: "inner" }),
		JccTo({ condition: L, label: "outer" }),
		Instruction(MovRegReg({ to: Rsp, from: Rbp })),
		Instruction(Pop(Rbp)),
		Instruction(Ret),
	]
	loops = loops_of(framed)
	answer = Webs.coloring({
		statements: framed,
		live_sets: FrameValues.live_sets_after(framed, |_| False),
		reaching_sets: FrameValues.reaching_sets_before(framed),
		depths: framed.map_with_index(
			|_, at| loops.keep_if(|loop| loop.head <= at and at <= loop.back).len(),
		),
		innermost_loops: loops,
		free_registers: [],
		extra_registers: [Rdi],
		busy_sets: Moves.busy_sets(framed),
		barred: Set.empty(),
		spoils: framed.map(|_| []),
		forwarded: Set.empty(),
	})
	# The reload comes before the first load (9), after the read of rdi (8).
	answer.reloads.keys() == [9]
}

## `body` in a frame made at its start and taken down before its `ret`,
## promoted, with a routine for its calls after it.
promoted_body : List(Assembly.Statement) -> List(Assembly.Statement)
promoted_body = |body_statements| {
	framed = [
		[
			Assembly.Statement.Instruction(Push(Rbp)),
			Instruction(MovRegReg({ to: Rbp, from: Rsp })),
			Instruction(
				AluImm({
					operation: Sub,
					to: Rsp,
					value: 48,
				}),
			),
		],
		body_statements,
		[
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
			Mark("routine"),
			Instruction(Ret),
		],
	].join()
	live = FrameValues.live_sets_after(framed, |_| False)
	loops = loops_of(framed)
	answer = Webs.coloring({
		statements: framed,
		live_sets: live,
		reaching_sets: FrameValues.reaching_sets_before(framed),
		depths: framed.map_with_index(
			|
				_,
				at,
			| loops.keep_if(|loop| loop.head <= at and at <= loop.back).len(),
		),
		innermost_loops: loops,
		free_registers: [R9, R10, R11, Rbx],
		extra_registers: [],
		busy_sets: List.repeat({ read_after: 0, written: 0 }, framed.len()),
		barred: Set.empty(),
		spoils: framed.map(
			|statement|
				match statement {
					CallTo(_) => [R9, R10, R11, Rbx]
					Instruction(Syscall) => [R11]
					_ => []
				},
		),
		forwarded: FrameValues.forwarded_loads(framed, |_| False),
	})
	var $out = []
	var $at = 0
	for statement in framed {
		at = $at
		$at = $at + 1
		around = answer.around.get(at) ?? []
		stores = around.map(
			|kept| Assembly.Statement.Instruction(
				MovMemReg({
					to: Based({
						base: Rbp,
						index: NoIndex,
						displacement: kept.displacement,
					}),
					from: kept.register,
				}),
			),
		)
		loads = around.map(
			|kept| Assembly.Statement.Instruction(
				MovRegMem({
					to: kept.register,
					from: Based({
						base: Rbp,
						index: NoIndex,
						displacement: kept.displacement,
					}),
				}),
			),
		)
		renamed = match (statement, answer.moves.get(at)) {
			(
				Instruction(MovRegMem({ to, from: _ })),
				Ok(register),
			) => Instruction(MovRegReg({ to, from: register }))
			(
				Instruction(MovMemReg({ to: _, from })),
				Ok(register),
			) => Instruction(MovRegReg({ to: register, from }))
			_ => statement
		}
		$out = $out.concat(stores).append(renamed).concat(loads)
	}
	$out
}

## Each label and the furthest jump back to it, for the expects' bodies,
## which hold one loop at most.
loops_of : List(Assembly.Statement) -> List({ head : U64, back : U64 })
loops_of = |statements| {
	var $marks = Dict.empty()
	var $loops = []
	var $at = 0
	for statement in statements {
		at = $at
		$at = $at + 1
		match statement {
			Mark(label) => {
				$marks = $marks.insert(label, at)
			}
			JmpTo(label) | JccTo({ condition: _, label }) =>
				match $marks.get(label) {
					Ok(head) => {
						$loops = $loops.append({ head, back: at })
					}
					Err(_) => {}
				}
			_ => {}
		}
	}
	$loops
}

## The moves of the frame's place at `displacement` in `statements`.
frame_moves : List(Assembly.Statement), I32 -> U64
frame_moves = |statements, displacement|
	statements
		.keep_if(
			|statement|
				match statement {
					Instruction(instruction) =>
						match FrameValues.place_of(instruction) {
							Ok({ offset, stores: _ }) => offset == displacement
							Err(_) => False
						}
					_ => False
				},
		)
		.len()

## A loop's counter is kept in a register, stored before a call it is live
## across and loaded after: its only two moves of the frame.
expect {
	counter = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -8,
	})
	promoted = promoted_body([
		Assembly.Statement.Instruction(MovMemReg({ to: counter, from: Rax })),
		Mark("head"),
		Instruction(MovRegMem({ to: Rcx, from: counter })),
		Instruction(
			AluImm({
				operation: Add,
				to: Rcx,
				value: 1,
			}),
		),
		Instruction(MovMemReg({ to: counter, from: Rcx })),
		CallTo("routine"),
		Instruction(MovRegMem({ to: Rax, from: counter })),
		Instruction(
			AluImm({
				operation: Cmp,
				to: Rax,
				value: 9,
			}),
		),
		JccTo({ condition: L, label: "head" }),
		Instruction(MovRegMem({ to: Rax, from: counter })),
	])
	frame_moves(promoted, -8) == 2
}

## A value dead after a call is neither stored nor loaded around it.
expect {
	value = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -8,
	})
	read = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: value })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
	]
	promoted = promoted_body(
		[
			[Assembly.Statement.Instruction(MovMemReg({ to: value, from: Rax })), Mark("head")],
			read,
			read,
			read,
			[
				Instruction(
					AluImm({
						operation: Cmp,
						to: Rax,
						value: 9,
					}),
				),
				JccTo({ condition: L, label: "head" }),
				CallTo("routine"),
			],
		].join(),
	)
	frame_moves(promoted, -8) == 0
}

## Two temporaries of one stack place, one after the other, each loaded
## back after the register it came from is written (so FrameValues has no
## register to forward it from), are two webs, each kept in a register: the
## place is never moved through the frame.
expect {
	temporary = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -24,
	})
	promoted = promoted_body([
		Assembly.Statement.Mark("head"),
		Instruction(MovMemReg({ to: temporary, from: Rax })),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		Instruction(MovRegMem({ to: Rcx, from: temporary })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(MovMemReg({ to: temporary, from: Rdx })),
		Instruction(MovRegImm({ to: Rdx, value: 2 })),
		Instruction(MovRegMem({ to: Rcx, from: temporary })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(
			AluImm({
				operation: Cmp,
				to: Rax,
				value: 9,
			}),
		),
		JccTo({ condition: L, label: "head" }),
	])
	frame_moves(promoted, -24) == 0
}

## A place read before any store (an unknown value) stays in the frame.
expect {
	value = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -8,
	})
	body = [
		Assembly.Statement.Mark("head"),
		Instruction(MovRegMem({ to: Rcx, from: value })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
		Instruction(MovMemReg({ to: value, from: Rax })),
		Instruction(
			AluImm({
				operation: Cmp,
				to: Rax,
				value: 9,
			}),
		),
		JccTo({ condition: L, label: "head" }),
	]
	frame_moves(promoted_body(body), -8) == 2
}

## A value read on one way of the branch after its store stays in the
## frame, where Sinking moves its store onto that way.
expect {
	value = Based({
		base: Rbp,
		index: NoIndex,
		displacement: -8,
	})
	body = [
		Assembly.Statement.Mark("head"),
		Instruction(MovMemReg({ to: value, from: Rax })),
		JccTo({ condition: E, label: "skip" }),
		Instruction(MovRegMem({ to: Rcx, from: value })),
		Instruction(
			Alu({
				operation: Add,
				to: Rdx,
				from: Rcx,
			}),
		),
		Mark("skip"),
		Instruction(
			AluImm({
				operation: Cmp,
				to: Rdx,
				value: 9,
			}),
		),
		JccTo({ condition: L, label: "head" }),
	]
	frame_moves(promoted_body(body), -8) == 2
}

## Around a `syscall`, which spoils r11 alone, only a value in r11 is
## stored and loaded back: four values live across it take the four
## registers, and one of them is stored before it and loaded after.
expect {
	place = |displacement| Based({ base: Rbp, index: NoIndex, displacement })
	places = [-8, -16, -24, -32].map(place)
	stored = places.map(|one| Assembly.Statement.Instruction(MovMemReg({ to: one, from: Rax })))
	read = places.join_map(
		|one| [
			Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: one })),
			Instruction(
				Alu({
					operation: Add,
					to: Rax,
					from: Rcx,
				}),
			),
		],
	)
	promoted = promoted_body(
		[
			stored,
			[Assembly.Statement.Mark("head")],
			read,
			[Instruction(Syscall)],
			read,
			[
				Instruction(
					AluImm({
						operation: Cmp,
						to: Rax,
						value: 9,
					}),
				),
				JccTo({ condition: L, label: "head" }),
			],
		].join(),
	)
	moved = [-8, -16, -24, -32].map(|displacement| frame_moves(promoted, displacement))
	moved.fold(0, |sum, moves| sum + moves) == 2
}

# The places `body` in a frame keeps in registers when Webs has `r9` alone
## to give, in the order it colors them, with `barred` barred and the loads
## FrameValues forwards known, as Registers prepares them.
colored_with_one : List(Assembly.Statement), Set(I32) -> List(I32)
colored_with_one = |body_statements, barred| {
	framed = [
		[Assembly.Statement.Instruction(Push(Rbp)), Instruction(MovRegReg({ to: Rbp, from: Rsp }))],
		body_statements,
		[
			Instruction(MovRegReg({ to: Rsp, from: Rbp })),
			Instruction(Pop(Rbp)),
			Instruction(Ret),
		],
	].join()
	loops = loops_of(framed)
	answer = Webs.coloring({
		statements: framed,
		live_sets: FrameValues.live_sets_after(framed, |_| False),
		reaching_sets: FrameValues.reaching_sets_before(framed),
		depths: framed.map_with_index(
			|_, at| loops.keep_if(|loop| loop.head <= at and at <= loop.back).len(),
		),
		innermost_loops: loops,
		free_registers: [R9],
		extra_registers: [],
		busy_sets: List.repeat({ read_after: 0, written: 0 }, framed.len()),
		barred,
		spoils: framed.map(|_| []),
		forwarded: FrameValues.forwarded_loads(framed, |_| False),
	})
	answer.colored_webs.map(|web| web.displacement)
}

## The frame's place at `displacement`, for the expects.
frame_place : I32 -> X86.Mem
frame_place = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## A loop that copies an array (-8) to a stack place (-24) three times a
## trip, each copy followed by `copy_reads` and then `rcx` written, and
## reads a width (-16) once; `closing_statements` follow the loop, and
## `barred` is barred. Copies no way reads are dead, so they weigh nothing
## and the width takes the one register; copies that do work give it to
## the array.
colored_of_array_and_width : {
	copy_reads : List(Assembly.Statement),
	closing_statements : List(Assembly.Statement),
	barred : Set(I32),
} -> List(I32)
colored_of_array_and_width = |{ copy_reads, closing_statements, barred }| {
	copied = [
		[
			Assembly.Statement.Instruction(MovRegMem({ to: Rcx, from: frame_place(-8) })),
			Instruction(MovMemReg({ to: frame_place(-24), from: Rcx })),
		],
		copy_reads,
		[Instruction(MovRegImm({ to: Rcx, value: 0 }))],
	].join()
	colored_with_one(
		[
			[
				Assembly.Statement.Instruction(MovMemReg({ to: frame_place(-8), from: Rax })),
				Instruction(MovMemReg({ to: frame_place(-16), from: Rdx })),
				Mark("head"),
			],
			copied,
			copied,
			copied,
			[
				Instruction(MovRegMem({ to: Rcx, from: frame_place(-16) })),
				Instruction(
					Alu({
						operation: Add,
						to: Rax,
						from: Rcx,
					}),
				),
				Instruction(
					AluImm({
						operation: Cmp,
						to: Rax,
						value: 9,
					}),
				),
				JccTo({ condition: L, label: "head" }),
			],
			closing_statements,
		].join(),
		barred,
	)
}

## Dead copies of the array: the width, read every trip, gets `r9`.
expect colored_of_array_and_width({
	copy_reads: [],
	closing_statements: [],
	barred: Set.empty(),
}) == [-16]

## Near miss: each copy is loaded back and read, so the array's loads work
## and it gets `r9`.
expect {
	read_copies = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rdx, from: frame_place(-24) })),
		Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rdx,
			}),
		),
	]
	colored_of_array_and_width({
		copy_reads: read_copies,
		closing_statements: [],
		barred: Set.empty(),
	}) == [-8]
}

## Near miss: the copy's register is read after its store, so the load
## works though the store is dead, and the array gets `r9`.
expect {
	register_read = [
		Assembly.Statement.Instruction(
			Alu({
				operation: Add,
				to: Rax,
				from: Rcx,
			}),
		),
	]
	colored_of_array_and_width({
		copy_reads: register_read,
		closing_statements: [],
		barred: Set.empty(),
	}) == [-8]
}

## Near miss: -24 is loaded back into a register written before it is read,
## so its store is live, FrameValues keeps it, and the array gets `r9`.
expect {
	loaded_unread = [
		Assembly.Statement.Instruction(MovRegMem({ to: Rdx, from: frame_place(-24) })),
		Instruction(MovRegReg({ to: Rdx, from: Rax })),
	]
	colored_of_array_and_width({
		copy_reads: loaded_unread,
		closing_statements: [],
		barred: Set.empty(),
	}) == [-8]
}

## Near miss: -24 is barred (its address taken after the loop), so the
## frame isn't plain, every place is live, no copy is dead, and the array
## gets `r9`.
expect {
	address_taken = [Assembly.Statement.Instruction(Lea({ to: Rdi, from: frame_place(-24) }))]
	colored_of_array_and_width({
		copy_reads: [],
		closing_statements: address_taken,
		barred: Set.single(-24),
	}) == [-8]
}

# A loop that loads a length (-80), stores one more than it to a stack
## place (-144) and loads that back, with `inserted` between the store and
## the load. With nothing between, FrameValues forwards the load (from
## `rax`, which still holds the sum), so the stack place weighs nothing and
## the length takes `r9`.
colored_of_length_and_sum : List(Assembly.Statement) -> List(I32)
colored_of_length_and_sum = |inserted|
	colored_with_one(
		[
			[
				Assembly.Statement.Instruction(MovMemReg({ to: frame_place(-80), from: Rdx })),
				Mark("head"),
				Instruction(MovRegMem({ to: Rax, from: frame_place(-80) })),
				Instruction(
					AluImm({
						operation: Add,
						to: Rax,
						value: 1,
					}),
				),
				Instruction(MovMemReg({ to: frame_place(-144), from: Rax })),
			],
			inserted,
			[
				Instruction(MovRegMem({ to: Rcx, from: frame_place(-144) })),
				Instruction(
					Alu({
						operation: Add,
						to: Rsi,
						from: Rcx,
					}),
				),
				Instruction(
					AluImm({
						operation: Cmp,
						to: Rsi,
						value: 9,
					}),
				),
				JccTo({ condition: L, label: "head" }),
			],
		].join(),
		Set.empty(),
	)

## The forwarded load weighs nothing: the length gets `r9`.
expect colored_of_length_and_sum([]) == [-80]

## Near miss: `rax` is written between the store and the load, and no other
## register or place serves the sum, so the load is a load, the stack place
## works, and it gets `r9`.
expect colored_of_length_and_sum([Instruction(MovRegImm({ to: Rax, value: 0 }))]) == [-144]

## Whether two general registers are one.
same_register : X86.Register, X86.Register -> Bool
same_register = |one, other| X86.register_index(one) == X86.register_index(other)
