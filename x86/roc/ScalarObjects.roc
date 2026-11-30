## This module replaces small objects that never leave their function by
## plain slots, one a key, in the bytecode, once Inlining has placed the
## callees' bodies (scalar replacement). An object literal built in line
## (ObjectLiterals: known keys, each new and no index) whose value is only
## kept in local slots and read for its keys makes no object: each
## `SetField` sets the key's slot, each read of a key loads it, and a copy
## of the object from one slot to another copies its keys' slots. Rocco's
## `vec3Add(v, vec3Scale(t, 2))`, both inlined, makes no object at all.
##
## **THE VALUES FOLLOWED.** A value is made by a literal (its `NewObject`,
## the value on top when its last `SetField` is done) or by a `LoadLocal`,
## and is followed down the stack, by `ObjectLiterals.effect_of`, to the
## one instruction that takes it: a `SetLocal` (the value kept in a slot)
## or a `GetProperty` (a key read). An instruction whose effect isn't known
## there (a jump among them), a place a jump lands on, or any other taker
## (a call, a store into an object, an operator, a `return`) and the value
## is not followed: its literal and its slots are left as they were.
##
## **THE SLOTS REPLACED.** A slot is replaced when every instruction that
## names it (`slots_named`) is a `LoadLocal` whose value is followed to a key
## read or a set of a replaced slot, or a `SetLocal` whose value is a
## replaced literal's or a replaced slot's; when the first of them is a
## `SetLocal`, and none of the instructions from the first to the last is a
## jump or a place a jump lands on, so the slot is set before every read on
## every way; when every value set in it comes with the same keys, in the
## same order, and every key read from it is one of them; and when no set of
## it lies between a `LoadLocal` of it and that value's taker. A slot the
## code's entry fills (a box) or the program's `frame` is never replaced. A
## code with a `try` is left as it is. The rules are a fixed point: a slot
## that fails drops the slots and literals that lean on it, until none does.
##
## **WHY IT IS SOUND.** An object kept only in slots and read only by its
## keys is seen only through those reads: no program code can reach it (no
## store puts it in the heap, no call or `return` hands it on, no operator
## or `===` reads its identity), and the language has no getters, so a read
## of a key it has runs no code and gives the value set there. A literal
## sets its keys' slots of its own in its order, and its taker copies them
## into the slot's, so a literal that reads the slot's old keys as it is
## built (`r = { x: r.y, y: r.x }`) reads the old values. Every set of a
## slot sets all of its keys, so its keys' slots hold what the object would
## hold at each read; a value read at its taker, later than its `LoadLocal`,
## is the same, since no set of that slot lies between. A read of a slot
## before any set (`undefined.x`, a `TypeError`) can't happen: the slot's
## instructions are a straight run that starts with a set. Inlining's
## remarks are moved to the instructions' new places.
import js.Bytecode
import Inlining
import ObjectLiterals

ScalarObjects :: [].{

	## The inlined program with its objects replaced, its remarks at their
	## instructions' new places.
	replaced : Inlining.Inlined -> Inlining.Inlined
	replaced = |inlined| {
		program = inlined.program
		results = program.codes.map_with_index(
			|code, index| {
				kept = if index == program.main {
					match program.frame {
						Declared(Slot(slot)) => [slot]
						_ => []
					}
				} else {
					[]
				}
				code_replaced(code, kept)
			},
		)
		moved = |remark|
			match remark.place.at {
				Instruction(old) => {
					starts = results.get(remark.place.function).map_ok(|result| result.starts) ?? []
					at = Instruction(starts.get(old) ?? old)
					{ ..remark, place: { ..remark.place, at } }
				}
				Function => remark
			}
		{
			..inlined,
			program: { ..program, codes: results.map(|result| result.code) },
			remarks: inlined.remarks.map(moved),
		}
	}
}

## Where a followed value comes from: a literal, by its `NewObject`'s
## place, or a slot.
Source : [Site(U64), Slot(U64)]

## A followed value: where it comes from, the place it is made at, and its
## taker's place and what the taker does with it.
Flow : {
	source : Source,
	from : U64,
	taker : U64,
	use : [Field(Str), Into(U64)],
}

## A literal followed to its taker.
Site : {
	at : U64,
	keys : List(Str),
	sets : List(U64),
}

## The code with its objects replaced, and where each old place starts
## among the new instructions (empty when nothing changed).
code_replaced : Bytecode.Code, List(U64) -> { code : Bytecode.Code, starts : List(U64) }
code_replaced = |code, kept| {
	unchanged = { code, starts: [] }
	ops = code.ops
	indexed = ops.map_with_index(|instruction, at| (instruction, at))
	var $landings = []
	var $jumps = []
	for (instruction, at) in indexed {
		match instruction {
			EnterTry(_) => return unchanged
			_ => {}
		}
		match Inlining.jump_target(instruction, at) {
			Ok(target) => {
				$landings = $landings.append(target)
				$jumps = $jumps.append(at)
			}
			Err(NoJump) => {}
		}
	}
	landings = $landings
	jumps = $jumps
	# Every literal and every load, each followed to its taker.
	var $sites = []
	var $flows = []
	for (instruction, at) in indexed {
		match instruction {
			NewObject =>
				match (ObjectLiterals.plan_at(ops, at), ObjectLiterals.literal_from(ops, at)) {
					(InLine(_), Ok(literal)) if !lands_within(landings, at + 1, literal.end) =>
						match taker_of(ops, landings, literal.end) {
							Ok(found) => {
								$sites = $sites.append({ at, keys: literal.keys, sets: literal.sets })
								$flows = $flows.append({ source: Site(at), from: literal.end, taker: found.at, use: found.use })
							}
							Err(Untaken) => {}
						}
					_ => {}
				}
			LoadLocal(slot) =>
				match taker_of(ops, landings, at + 1) {
					Ok(found) => {
						$flows = $flows.append({ source: Slot(slot), from: at, taker: found.at, use: found.use })
					}
					Err(Untaken) => {}
				}
			_ => {}
		}
	}
	sites = $sites
	flows = $flows
	entered = code.entry.map(
		|entry|
			match entry {
				FreshBox(slot) => slot
				FilledBox(slot) => slot
				CapturedBox({ slot, capture: _ }) => slot
			},
	)
	# The slots set from a followed value, then the fixed point.
	var $slots = []
	for flow in flows {
		match flow.use {
			Into(slot) if !$slots.contains(slot) and !kept.contains(slot) and !entered.contains(slot) =>
				{
					$slots = $slots.append(slot)
				}
			_ => {}
		}
	}
	var $changed = True
	var $keys = []
	while $changed {
		$changed = False
		$keys = slot_keys({ slots: $slots, sites, flows })
		current = $slots
		current_keys = $keys
		left = current.keep_if(|slot| is_replaced({ slot, slots: current, keys: current_keys, sites, flows, ops, landings, jumps }))
		if left.len() != current.len() {
			$slots = left
			$changed = True
		}
	}
	slots = $slots
	keys = $keys
	# A literal is replaced when its taker reads one of its keys or sets a
	# replaced slot.
	replaced_sites = sites.keep_if(
		|site|
			match flows.find_first(|flow| flow.source == Site(site.at)) {
				Ok({ use: Into(slot), source: _, from: _, taker: _ }) => slots.contains(slot)
				Ok({ use: Field(key), source: _, from: _, taker: _ }) => site.keys.contains(key)
				Err(_) => False
			},
	)
	if replaced_sites.is_empty() {
		return unchanged
	}
	replaced_flows = flows.keep_if(
		|flow|
			match flow.source {
				Site(at) => replaced_sites.any(|site| site.at == at)
				Slot(slot) => slots.contains(slot)
			},
	)
	# Each replaced slot's and literal's keys' slots, past the frame.
	var $bases = []
	var $next = code.frame_size
	for slot in slots {
		$bases = $bases.append((Slot(slot), $next))
		$next = $next + (keys_of(keys, slot)).len()
	}
	for site in replaced_sites {
		$bases = $bases.append((Site(site.at), $next))
		$next = $next + site.keys.len()
	}
	bases = $bases
	frame_size = $next
	base_of = |source|
		match bases.find_first(|(named, _)| named == source) {
			Ok((_, base)) => base
			Err(_) => crash "ScalarObjects.code_replaced: a replaced source's base"
		}
	order_of = |source|
		match source {
			Slot(slot) => keys_of(keys, slot)
			Site(at) =>
				match replaced_sites.find_first(|site| site.at == at) {
					Ok(site) => site.keys
					Err(_) => crash "ScalarObjects.code_replaced: a replaced literal"
				}
		}
	place_of = |source, key|
		match order_of(source).find_first_index(|named| named == key) {
			Ok(place) => base_of(source) + place
			Err(_) => crash "ScalarObjects.code_replaced: a key of a replaced value"
		}
	# Each old instruction's new ones.
	pieces = indexed.map(
		|(instruction, at)|
			match replaced_sites.find_first(|site| site.at == at) {
				Ok(_) => []
				Err(_) =>
					match replaced_sites.find_first(|site| site.sets.contains(at)) {
						Ok(site) =>
							match instruction {
								SetField(key) => [SetLocal(place_of(Site(site.at), key))]
								_ => crash "ScalarObjects.code_replaced: a literal's set"
							}
						Err(_) =>
							match replaced_flows.find_first(|flow| flow.taker == at) {
								Ok(flow) =>
									match flow.use {
										Field(key) => [LoadLocal(place_of(flow.source, key))]
										Into(slot) =>
											order_of(flow.source).join_map(
												|key| [
													LoadLocal(place_of(flow.source, key)),
													SetLocal(place_of(Slot(slot), key)),
												],
											)
									}
								Err(_) =>
									if is_load(instruction) and replaced_flows.any(|flow| flow.from == at and flow.source == Slot(load_slot(instruction))) {
										[]
									} else {
										[instruction]
									}
							}
					}
			},
	)
	var $starts = []
	var $count = 0
	for piece in pieces {
		$starts = $starts.append($count)
		$count = $count + piece.len()
	}
	$starts = $starts.append($count)
	starts = $starts
	var $out = []
	for (piece, old) in pieces.map_with_index(|piece, old| (piece, old)) {
		for instruction in piece {
			at = $out.len()
			moved = match Inlining.jump_target(instruction, old) {
				Ok(target) => Inlining.jump_with_target(instruction, { at, target: starts.get(target) ?? crash "ScalarObjects.code_replaced: a jump's new target" })
				Err(NoJump) => instruction
			}
			$out = $out.append(moved)
		}
	}
	{ code: { ..code, ops: $out, frame_size }, starts }
}

## Whether the instruction is a `LoadLocal`.
is_load : Bytecode.Op -> Bool
is_load = |instruction|
	match instruction {
		LoadLocal(_) => True
		_ => False
	}

## Whether the instruction is a `SetLocal`.
is_set : Bytecode.Op -> Bool
is_set = |instruction|
	match instruction {
		SetLocal(_) => True
		_ => False
	}

## The slot a `LoadLocal` loads.
load_slot : Bytecode.Op -> U64
load_slot = |instruction|
	match instruction {
		LoadLocal(slot) => slot
		_ => crash "ScalarObjects.load_slot: a load"
	}

## The keys of a replaced slot, from `slot_keys`.
keys_of : List((U64, List(Str))), U64 -> List(Str)
keys_of = |keys, slot|
	match keys.find_first(|(named, _)| named == slot) {
		Ok((_, found)) => found
		Err(_) => []
	}

## Whether a place in `from` up to `to` (not included) is a jump's target.
lands_within : List(U64), U64, U64 -> Bool
lands_within = |landings, from, to| landings.any(|target| target >= from and target < to)

## The instruction that takes the value on top of the stack before `start`:
## a `SetLocal` or a `GetProperty`, reached by a straight run no jump lands
## in, or `Untaken`.
taker_of : List(Bytecode.Op), List(U64), U64 -> Try({ at : U64, use : [Field(Str), Into(U64)] }, [Untaken])
taker_of = |ops, landings, start| {
	var $depth = 0
	var $at = start
	while $at < ops.len() {
		if landings.contains($at) {
			return Err(Untaken)
		}
		instruction = ops.get($at) ?? crash "ScalarObjects.taker_of: an instruction"
		match instruction {
			SetLocal(slot) if $depth == 0 => return Ok({ at: $at, use: Into(slot) })
			GetProperty(key, _) if $depth == 0 => return Ok({ at: $at, use: Field(key) })
			_ =>
				match ObjectLiterals.effect_of(instruction) {
					Ok(effect) => {
						if effect.taken > $depth {
							return Err(Untaken)
						}
						$depth = $depth - effect.taken + effect.given
					}
					Err(Unknown) => return Err(Untaken)
				}
		}
		$at = $at + 1
	}
	Err(Untaken)
}

## Each slot's keys: those of the values set in it, in the order of the
## sets (a set's value's slot is set before it). A slot whose values come
## with other keys, or from a value not followed, gets none, which
## `is_replaced` refuses.
slot_keys : { slots : List(U64), sites : List(Site), flows : List(Flow) } -> List((U64, List(Str)))
slot_keys = |{ slots, sites, flows }| {
	var $keys = []
	var $refused = []
	for flow in flows.sort_with(
		|a, b| if a.taker < b.taker {
			Before
		} else if a.taker > b.taker {
			After
		} else {
			Same
		},
	) {
		match flow.use {
			Into(slot) if slots.contains(slot) => {
				given = match flow.source {
					Site(at) =>
						match sites.find_first(|site| site.at == at) {
							Ok(site) => site.keys
							Err(_) => []
						}
					Slot(from) => keys_of($keys, from)
				}
				had = keys_of($keys, slot)
				if had.is_empty() and !$refused.contains(slot) and !given.is_empty() {
					$keys = $keys.append((slot, given))
				} else if had != given {
					$refused = $refused.append(slot)
				}
			}
			_ => {}
		}
	}
	refused = $refused
	$keys.keep_if(|(slot, _)| !refused.contains(slot))
}

## Whether a slot is replaced under the header's rules, given the slots
## still held replaced and their keys.
is_replaced : {
	slot : U64,
	slots : List(U64),
	keys : List((U64, List(Str))),
	sites : List(Site),
	flows : List(Flow),
	ops : List(Bytecode.Op),
	landings : List(U64),
	jumps : List(U64),
} -> Bool
is_replaced = |{ slot, slots, keys, sites, flows, ops, landings, jumps }| {
	own_keys = keys_of(keys, slot)
	if own_keys.is_empty() {
		return False
	}
	places = ops.map_with_index(|instruction, at| (instruction, at)).keep_if(|(instruction, _)| slots_named(instruction).contains(slot))
	first = places.first().map_ok(|(_, at)| at) ?? 0
	last = places.last().map_ok(|(_, at)| at) ?? 0
	straight = !lands_within(landings, first + 1, last + 1) and !jumps.any(|at| at >= first and at <= last)
	sets = places.keep_if(|(instruction, _)| is_set(instruction)).map(|(_, at)| at)
	starts_with_set = sets.first().map_ok(|at| at == first) ?? False
	each_known = places.all(
		|(instruction, at)|
			match instruction {
				LoadLocal(_) =>
					match flows.find_first(|flow| flow.from == at and flow.source == Slot(slot)) {
						Ok(flow) => {
							set_between = sets.any(|set| set > at and set < flow.taker)
							taken = match flow.use {
								Field(key) => own_keys.contains(key)
								Into(into) => slots.contains(into)
							}
							taken and !set_between
						}
						Err(_) => False
					}
				SetLocal(_) =>
					match flows.find_first(|flow| flow.taker == at) {
						Ok(flow) =>
							match flow.source {
								Site(made) => sites.any(|site| site.at == made)
								Slot(from) => slots.contains(from)
							}
						Err(_) => False
					}
				_ => False
			},
	)
	straight and starts_with_set and each_known
}

## The slots an instruction names, in its frame.
slots_named : Bytecode.Op -> List(U64)
slots_named = |instruction|
	match instruction {
		LoadLocal(slot) | StoreLocal(slot) | SetLocal(slot) => [slot]
		PeekBoxed(slot) | SetBoxed(slot) | NewBox(slot) | CopyBox(slot) => [slot]
		LoadBoxed({ slot, name: _, at: _ }) => [slot]
		StoreBoxed({ slot, name: _, kind: _, at: _ }) => [slot]
		AppendLocal({ slot, at: _ }) => [slot]
		UpdateLocal({ slot, step: _ }) => [slot]
		UpdateBoxed({ slot, name: _, kind: _, step: _ }) => [slot]
		IterNext({ slot, exit: _ }) => [slot]
		MakeClosure({ code: _, captures, definition: _ }) => captures
		_ => []
	}
