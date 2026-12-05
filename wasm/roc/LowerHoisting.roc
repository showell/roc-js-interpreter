## This module is the wasm lowering's loop hoisting (wasm/roc/Lower.roc):
## a loop whose items' indices a test before it proves inside their arrays
## is placed twice, a fast copy with no test of its own on each read and
## store and the plain one, the test before them choosing
## (`items_hoisted`, `loop_hoisting`), with the regions versioned and
## deepened to hold them.

import js.Ast
import js.Bytecode
import Arrays
import SlotEffects
import Structure
import Wasm
import LowerTypes
import LowerStack
import LowerLoops
import LowerInstructions

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Planned : LowerTypes.Planned

States : LowerTypes.States

LowerHoisting :: [].{

	## A loop whose reads and stores `a[b + x]` (or `a[x]`) are tested once,
	## before it: its head's place, the test, nonzero when every such index the
	## loop makes is inside its array, and the sites it proves.
	Hoisted : {
		head : U64,
		test_instructions : List(Wasm.Instruction),
		sites : List(Ast.Where),
	}

	## The structure's items with each hoisted loop made two (`loop_hoisting`):
	## `if` the test passes, a copy whose sites are lowered with no test of their
	## own (`fast`), `else` the loop as it was, so a span that leaves its array
	## traps as checked mode does, at the same item. Each copy is inside one
	## `if` more, so a branch out of the loop goes one label further.
	items_hoisted : Context,
	{
		states : States,
		items : List(Structure.Item),
	} -> { items : List(Planned), sites : List(Ast.Where) }
	items_hoisted = |context, { states, items }| {
		ops = context.code.ops
		loops = ops.map_with_index(|_, back| back).keep_oks(
			|back| loop_hoisting(context, { states, back }),
		)
		plain = items.map(|structured| { structured, fast: False })
		if loops.is_empty() {
			return { items: plain, sites: [] }
		}
		var $out = []
		var $region_items = []
		var $open = 0
		var $test_instructions = []
		for structured in items {
			if $open > 0 {
				$region_items = $region_items.append(structured)
				match structured {
					Wasm(Block(_)) | Wasm(Loop(_)) | Wasm(If(_)) => {
						$open = $open + 1
					}
					Wasm(End) => {
						$open = $open - 1
					}
					_ => {}
				}
				if $open == 0 {
					versioned = region_versioned({
						region_items: $region_items,
						test_instructions: $test_instructions,
					})
					$out = $out.concat(versioned)
					$region_items = []
				}
			} else {
				# A loop's head is the first code inside its `loop`, after the
				# `block`s of the merges it dominates. Only a hoisted head's item
				# looks back, so the walk stays linear.
				headed = match structured {
					Code(at) => loops.find_first(|each| each.head == at)
					_ => Err(NotFound)
				}
				blocks = match headed {
					Ok(_) => trailing_blocks($out)
					Err(_) => 0
				}
				before = if $out.len() > blocks {
					$out.get($out.len() - 1 - blocks)
				} else {
					Err(OutOfBounds)
				}
				began = match (before, headed) {
					(Ok({ structured: Wasm(Loop(_)), .. }), Ok(found)) => Ok(found)
					_ => Err(NotFound)
				}
				match began {
					Ok(found) => {
						opened = $out.take_last(blocks + 1).map(|each| each.structured)
						$out = $out.drop_last(blocks + 1)
						$region_items = opened.append(structured)
						$open = blocks + 1
						$test_instructions = found.test_instructions
					}
					Err(_) => {
						$out = $out.append({ structured, fast: False })
					}
				}
			}
		}
		if $open > 0 {
			crash "LowerHoisting.items_hoisted: a loop's `loop` is closed"
		}
		{ items: $out, sites: loops.join_map(|each| each.sites) }
	}

	## How many `block`s end the items so far.
	trailing_blocks : List(Planned) -> U64
	trailing_blocks = |planned_items| {
		var $count = 0
		for entry in planned_items {
			match entry.structured {
				Wasm(Block(_)) => {
					$count = $count + 1
				}
				_ => {
					$count = 0
				}
			}
		}
		$count
	}

	## A loop's items as the test, `if`, the fast copy, `else`, the loop as it
	## was, and `end`; or as they were, when a branch table in it can't be
	## moved a label further.
	region_versioned : {
		region_items : List(Structure.Item),
		test_instructions : List(Wasm.Instruction),
	} -> List(Planned)
	region_versioned = |{ region_items, test_instructions }| {
		as_was = region_items.map(|structured| { structured, fast: False })
		match region_deepened(region_items) {
			Ok(deeper) => {
				tested = test_instructions.append(If(Empty)).map(
					|instruction| { structured: Wasm(instruction), fast: False },
				)
				List.join([
					tested,
					deeper.map(|structured| { structured, fast: True }),
					[{ structured: Wasm(Else), fast: False }],
					deeper.map(|structured| { structured, fast: False }),
					[{ structured: Wasm(End), fast: False }],
				])
			}
			Err(_) => as_was
		}
	}

	## A loop's items with each branch past the loop one label further, for the
	## `if` around it.
	region_deepened : List(Structure.Item) -> Try(List(Structure.Item), [BranchTable])
	region_deepened = |region_items| {
		var $open = 0
		var $out = []
		for structured in region_items {
			made = match structured {
				Wasm(Block(_)) | Wasm(Loop(_)) | Wasm(If(_)) => {
					$open = $open + 1
					structured
				}
				Wasm(End) => {
					$open = $open - 1
					structured
				}
				Wasm(Br(label)) if label >= $open => Wasm(Br(label + 1))
				Wasm(BrIf(label)) if label >= $open => Wasm(BrIf(label + 1))
				Wasm(BrTable(_)) => return Err(BranchTable)
				_ => structured
			}
			$out = $out.append(made)
		}
		Ok($out)
	}

	## The loop whose back jump is at `back`, if its reads and stores of `a[b +
	## x]` and `a[x]` can be tested once before it. The loop is a C-form `for`
	## whose head tests `x < t` and whose update alone writes `x`, a step up;
	## `x`, `t` and `b` are integer locals and `a` an array local, none captured
	## and none but `x` written in the loop, which holds no loop of its own.
	## Then inside the loop `x0 <= x < t`, with `x0` its value at the loop's
	## entry, so with `0 <= x0`, `0 <= b` and `t <= a.length - b`, each index
	## `b + x` lies in `0..<a.length`. No array shrinks (an array's length only
	## grows, by a push), so the length at the entry bounds every pass's: every
	## array method but `push` is refused (`the method `<name>` of an array`),
	## and kava refuses every `length` write. wasm/tests/refused/
	## array-pop-proved-loop.js pins the refusal this rests on, and the
	## array-span port holds a proved store to node; `store_guarded` (R1) leans on
	## the same proof.
	loop_hoisting : Context, { states : States, back : U64 } -> Try(Hoisted, [NotHoisted])
	loop_hoisting = |context, { states, back }| {
		ops = context.code.ops
		count = match ops.get(back) {
			Ok(Loop(jump)) if jump >= 6 and jump <= back + 1 => jump
			_ => return Err(NotHoisted)
		}
		head = back + 1 - count
		tested = (
			ops.get(head),
			ops.get(head + 1),
			ops.get(head + 2),
			ops.get(head + 3),
		)
		(x, bound) = match tested {
			(
				Ok(LoadLocal(walked)),
				Ok(LoadLocal(limit)),
				Ok(Binary(Less, _)),
				Ok(JumpIfFalse(_)),
			) if walked != limit => (walked, limit)
			_ => return Err(NotHoisted)
		}
		stepped = match (ops.get(back - 2), ops.get(back - 1)) {
			(Ok(UpdateLocal({ slot, step })), Ok(Pop)) => slot == x and step.delta > 0.0
			_ => False
		}
		if !stepped {
			return Err(NotHoisted)
		}
		var $written = []
		var $inner = False
		for at in head..<back {
			instruction = LowerTypes.item_at(ops, at)
			# An instruction SlotEffects.roc doesn't name: nothing hoisted.
			match SlotEffects.of(instruction) {
				Ok(effect) if at != back - 2 => {
					$written = $written.concat(effect.writes)
				}
				Ok(_) => {}
				Err(Unnamed) => return Err(NotHoisted)
			}
			match instruction {
				Loop(_) => {
					$inner = True
				}
				_ => {}
			}
		}
		written = $written
		if $inner or written.contains(x) {
			return Err(NotHoisted)
		}
		state = match states.get(head) {
			Ok(Seen(seen)) => seen
			_ => return Err(NotHoisted)
		}
		steady = |slot|
			LowerStack.slot_use(context, slot) == Plain
				and !written.contains(slot)
				and (state.assigned.get(slot) ?? False)
		integer = |slot| steady(slot) and context.integer_slots.contains(slot)
		walked_integer = LowerStack.slot_use(
			context,
			x,
		) == Plain and context.integer_slots.contains(x)
		if !(integer(bound) and walked_integer) {
			return Err(NotHoisted)
		}
		landings = LowerLoops.jump_targets(ops)
		var $sites = []
		var $spans = []
		for at in (head + 4)..<back {
			loaded = (
				ops.get(at),
				ops.get(at + 1),
				ops.get(at + 2),
				ops.get(at + 3),
			)
			pattern = match loaded {
				(
					Ok(LoadLocal(array_slot)),
					Ok(LoadLocal(base_slot)),
					Ok(LoadLocal(walked)),
					Ok(Binary(Add, _)),
				) if walked == x and base_slot != x =>
					Ok({
						array: array_slot,
						base: Based(base_slot),
						last: at + 3,
					})
				(
					Ok(LoadLocal(array_slot)),
					Ok(LoadLocal(walked)),
					_,
					_,
				) if walked == x =>
					Ok({
						array: array_slot,
						base: Unbased,
						last: at + 1,
					})
				_ => Err(NoSite)
			}
			match pattern {
				Ok({ array, base, last }) => {
					based_ok = match base {
						Based(base_slot) => integer(base_slot)
						Unbased => True
					}
					holds_array = match state.holds.get(array) {
						Ok(HoldsArray(_)) => True
						_ => False
					}
					depth = match states.get(last + 1) {
						Ok(Seen(seen)) => seen.kinds.len()
						_ => 0
					}
					if based_ok and holds_array and steady(array) and depth >= 2 {
						walk = {
							states,
							landings,
							at: last + 1,
							depth,
							back,
							begun: at,
						}
						match site_consumer(ops, walk) {
							Ok(site) => {
								$sites = $sites.append(site)
								if !$spans.contains({ array, base }) {
									$spans = $spans.append({ array, base })
								}
							}
							Err(_) => {}
						}
					}
				}
				Err(_) => {}
			}
		}
		if $sites.is_empty() {
			return Err(NotHoisted)
		}
		tests = $spans.map(|{ array, base }| span_test_instructions({ x, bound, array, base }))
		first = tests.first() ?? crash "LowerHoisting.loop_hoisting: a site's test"
		rest = tests.drop_first(1).join_map(|next| next.append(I32And))
		Ok({
			head,
			test_instructions: first.concat(rest),
			sites: $sites,
		})
	}

	## The test before a loop that a site `a[b + x]` (or `a[x]`) is inside its
	## array on every pass: `0 <= x`, `0 <= b` and `t <= a.length - b`, an
	## `i32` that is nonzero when all three hold. None overflows: `b` and the
	## length are at least 0.
	span_test_instructions : {
		x : U64,
		bound : U64,
		array : U64,
		base : [Based(U64), Unbased],
	} -> List(Wasm.Instruction)
	span_test_instructions = |{ x, bound, array, base }| {
		length = [LocalGet(array), I32WrapI64, I64Load(Arrays.length_place)]
		lowest = [LocalGet(x), I64Const(0), I64GeS]
		match base {
			Based(base_slot) =>
				List.join([
					lowest,
					[
						LocalGet(base_slot),
						I64Const(0),
						I64GeS,
						I32And,
						LocalGet(bound),
					],
					length,
					[LocalGet(base_slot), I64Sub, I64LeS, I32And],
				])
			Unbased =>
				List.join([
					lowest,
					[LocalGet(bound)],
					length,
					[I64LeS, I32And],
				])
		}
	}

	## Where the index made by the instructions ending before `at` is taken: an
	## item read or store at `at` or after, in straight code (no jump from
	## anywhere lands between `begun` and it, and none leaves), that takes the
	## array and the index at `depth`'s top two, with nothing between reaching
	## below them.
	site_consumer : List(Bytecode.Op),
	{
		states : States,
		landings : List(U64),
		at : U64,
		depth : U64,
		back : U64,
		begun : U64,
	} -> Try(Ast.Where, [NoSite])
	site_consumer = |
		ops,
		{
			states,
			landings,
			at,
			depth,
			back,
			begun,
		},
	| {
		if at >= back or landings.any(|target| target > begun and target <= at) {
			return Err(NoSite)
		}
		size = match states.get(at) {
			Ok(Seen(seen)) => seen.kinds.len()
			_ => return Err(NoSite)
		}
		match LowerTypes.item_at(ops, at) {
			GetIndex(site) if size == depth => Ok(site)
			SetIndex(site) if size == depth + 1 => Ok(site)
			Return => Err(NoSite)
			instruction =>
				match LowerInstructions.operand_count(instruction) {
					Takes(taken) if size >= taken and size - taken >= depth => {
						next = {
							states,
							landings,
							at: at + 1,
							depth,
							back,
							begun,
						}
						site_consumer(ops, next)
					}
					_ => Err(NoSite)
				}
		}
	}
}

## Only the `block`s after the last other item count.
expect {
	planned = [
		Wasm(Loop(Empty)),
		Wasm(Block(Empty)),
		Wasm(Block(Empty)),
	]
	LowerHoisting.trailing_blocks(planned.map(|structured| { structured, fast: False })) == 2
}

## A loop's back branch stays; its exit, past the loop, goes one label
## further, in both copies.
expect {
	versioned = LowerHoisting.region_versioned({
		region_items: [
			Wasm(Loop(Empty)),
			Wasm(BrIf(1)),
			Wasm(Br(0)),
			Wasm(End),
		],
		test_instructions: [I32Const(1)],
	})
	fast = versioned.keep_if(|each| each.fast).len()
	branched = versioned.keep_if(
		|each|
			match each.structured {
				Wasm(BrIf(2)) => True
				_ => False
			},
	).len()
	versioned.len() == 12 and fast == 4 and branched == 2
}

## A span's test with a base tests three things, and without one two.
expect {
	based = LowerHoisting.span_test_instructions({
		x: 1,
		bound: 2,
		array: 3,
		base: Based(4),
	})
	unbased = LowerHoisting.span_test_instructions({
		x: 1,
		bound: 2,
		array: 3,
		base: Unbased,
	})
	based.len() == 15 and unbased.len() == 9
}
