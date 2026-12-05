## This module is the loop facts the wasm lowering (wasm/roc/Lower.roc)
## finds in a code's bytecode before it lowers it: the `i64` counters whose
## `++` can't pass 2^53 - 1 (`bounded_steps`), the loops whose one push a
## pass is reserved for before them (`presized_loops`, and the reserve's
## instructions), and the loop-invariant products made before their loop
## (`invariant_products`).

import js.Bytecode
import js.Compile
import js.Successors
import js.Parser
import Arrays
import Fields
import SlotEffects
import Strings
import Wasm
import LowerTypes
import LowerStack
import LowerHeap
import js.InstructionSamples

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Invariant : LowerTypes.Invariant

Low : LowerTypes.Low

Presized : LowerTypes.Presized

LowerLoops :: [].{

	## The steps an `i64` counter's range trap can't fire at, each the place of
	## an `UpdateLocal` that adds 1: a C-form loop's update, by its `Loop` back
	## to the test (`bounded_step`). The test is `counter < bound`, and nothing
	## from the test to the update writes the counter, so the counter at the
	## update is below the bound, which is at most 2^53 - 1 (an `i64`'s, or an
	## array's length), and one more is still at most 2^53 - 1. Each loop's
	## span is read once for each loop around it.
	bounded_steps : List(Bytecode.Op), Set(U64) -> Set(U64)
	bounded_steps = |ops, integer_slots| {
		# An instruction SlotEffects.roc doesn't name: no step is bounded.
		writes = match slot_writes(ops) {
			Ok(found) => found
			Err(Unnamed) => return Set.empty()
		}
		var $found = Set.empty()
		var $at = 0
		count = ops.len()
		while $at < count {
			match ops.get($at) {
				Ok(Loop(back)) if back <= $at + 1 =>
					match bounded_step(
						ops,
						{
							head: $at + 1 - back,
							back_edge: $at,
							integer_slots,
							writes,
						},
					) {
						Ok(loop) => {
							$found = $found.insert(loop.step)
						}
						Err(NotBounded) => {}
					}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}

	## The place of the bounded step of the loop from `head` to its `Loop` at
	## `back_edge`, held to an allow-list of shapes: at the head the counter
	## (an `Integer` local), then the bound, one value made of `Integer`
	## locals, whole literals within 2^53, an array's `.length`, and `+`, `-`
	## and `*` of them (each with its own range trap); then `<` and the
	## `JumpIfFalse` out past the loop; the last instruction before the `Loop`
	## (or before its `Pop`) the counter's `UpdateLocal` of 1; and no write of
	## the counter in between. Any other shape is `NotBounded`. A `.length` here
	## is an integer within 2^53 whatever holds it: kava refuses a `<` of an
	## `i64` and a number (wasm/tests/refused/loop-bound-number-length.js).
	bounded_step :
		List(Bytecode.Op),
		{
			head : U64,
			back_edge : U64,
			integer_slots : Set(U64),
			writes : Dict(U64, List(U64)),
		} -> Try(BoundedLoop, [NotBounded])
	bounded_step = |ops, { head, back_edge, integer_slots, writes }| {
		counter = match ops.get(head) {
			Ok(LoadLocal(slot)) if integer_slots.contains(slot) => slot
			_ => return Err(NotBounded)
		}
		arithmetic = [Add, Subtract, Multiply]
		var $i = head + 1
		var $depth = 0
		var $compared = 0
		while $compared == 0 {
			match ops.get($i) {
				Ok(LoadLocal(slot)) if integer_slots.contains(slot) => {
					$depth = $depth + 1
					$i = $i + 1
				}
				Ok(LoadLocal(_)) =>
					match ops.get($i + 1) {
						Ok(GetProperty("length", _)) => {
							$depth = $depth + 1
							$i = $i + 2
						}
						_ => return Err(NotBounded)
					}
				Ok(PushNumber(x)) if is_safe_whole(x) => {
					$depth = $depth + 1
					$i = $i + 1
				}
				Ok(Binary(operator, _)) if $depth >= 2 and arithmetic.contains(operator) => {
					$depth = $depth - 1
					$i = $i + 1
				}
				Ok(Binary(Less, _)) if $depth == 1 => {
					$compared = $i
				}
				_ => return Err(NotBounded)
			}
		}
		exits = match ops.get($compared + 1) {
			Ok(JumpIfFalse(skip)) => $compared + 2 + skip > back_edge
			_ => False
		}
		step = match ops.get(back_edge - 1) {
			Ok(Pop) => back_edge - 2
			_ => back_edge - 1
		}
		steps_counter = match ops.get(step) {
			Ok(UpdateLocal({ slot, step: update })) => slot == counter and update.delta == 1.0
			_ => False
		}
		if !steps_counter {
			return Err(NotBounded)
		}
		written = is_written_between(writes.get(counter) ?? [], { from: head, to: step })
		if exits and !written {
			Ok({ step, counter, compared: $compared })
		} else {
			Err(NotBounded)
		}
	}

	## A loop `bounded_step` proved: its step's place, its counter's slot, and
	## the place of its test's `<`, after the bound's instructions.
	BoundedLoop : {
		step : U64,
		counter : U64,
		compared : U64,
	}

	## The bounded loops (`bounded_step`) whose every pass pushes exactly one
	## item onto one array local, so the loop pushes (bound - counter) items,
	## by the place of the instruction before the loop (`presized_of` holds
	## the shape). Any other loop keeps the array's growth as it is.
	presized_loops : List(Bytecode.Op), Set(U64) -> Dict(U64, Presized)
	presized_loops = |ops, integer_slots| {
		# An instruction SlotEffects.roc doesn't name: no loop is presized.
		writes = match slot_writes(ops) {
			Ok(found) => found
			Err(Unnamed) => return Dict.empty()
		}
		var $found = Dict.empty()
		var $at = 0
		count = ops.len()
		while $at < count {
			match ops.get($at) {
				Ok(Loop(back)) if back <= $at and back >= 1 => {
					head = $at + 1 - back
					bounded = bounded_step(ops, { head, back_edge: $at, integer_slots, writes })
					match bounded {
						Ok(loop) =>
							match presized_of(ops, { head, loop, writes }) {
								Ok(made) => {
									$found = $found.insert(head - 1, made)
								}
								Err(NotPresized) => {}
							}
						Err(NotBounded) => {}
					}
				}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}

	## The presize of one bounded loop, or `NotPresized`. The instruction before
	## the loop is a set or a `Pop`, which falls into the loop. The body, from
	## the test's `JumpIfFalse` to the step, is held to an allow-list
	## (`is_presize_safe`) and one `push` of one item whose receiver is an
	## array local the loop writes nowhere: no jump, return or other call, so
	## every pass runs the push once and the loop leaves only at its test.
	presized_of :
		List(Bytecode.Op),
		{
			head : U64,
			loop : BoundedLoop,
			writes : Dict(U64, List(U64)),
		} -> Try(Presized, [NotPresized])
	presized_of = |ops, { head, loop, writes }| {
		falls_in = match ops.get(head - 1) {
			Ok(SetLocal(_)) | Ok(StoreLocal(_)) | Ok(Pop) => True
			_ => False
		}
		if !falls_in {
			return Err(NotPresized)
		}
		start = loop.compared + 2
		var $receivers = []
		var $i = start
		while $i < loop.step {
			match ops.get($i) {
				Ok(MethodLookup("push", _)) =>
					match ops.get($i - 1) {
						Ok(LoadLocal(slot)) if $i > start => {
							$receivers = $receivers.append(slot)
						}
						_ => return Err(NotPresized)
					}
				Ok(CallMethod({ name: "push", site })) if site.count == 1 => {}
				Ok(instruction) if is_presize_safe(instruction) => {}
				_ => return Err(NotPresized)
			}
			$i = $i + 1
		}
		array = match $receivers {
			[slot] => slot
			_ => return Err(NotPresized)
		}
		if is_written_between(writes.get(array) ?? [], { from: head, to: loop.step + 1 }) {
			return Err(NotPresized)
		}
		bound_ops = ops.sublist({ start: head + 1, len: loop.compared - head - 1 })
		Ok({ array, counter: loop.counter, bound_ops })
	}

	## Whether an instruction may be in a presized loop's body, an allow-list:
	## loads and sets of locals, literals, operators, `.length`, item reads and
	## a local's step. None jumps, returns or calls.
	is_presize_safe : Bytecode.Op -> Bool
	is_presize_safe = |instruction| match instruction {
		PushNumber(_) | PushBoolean(_) | LoadLocal(_) | StoreLocal(_) | SetLocal(_) | Pop => True
		Binary(_, _) | Unary(_, _) | GetProperty("length", _) | GetIndex(_) | UpdateLocal(_) => True
		_ => False
	}

	## The bound's instructions remade as `i64` code on `Integer` locals,
	## literals and an array local's `.length` (`bounded_step` allows no other),
	## or `NotPresized`.
	bound_instructions : List(Bytecode.Op) -> Try(List(Wasm.Instruction), [NotPresized])
	bound_instructions = |bound_ops| {
		var $code = []
		var $i = 0
		while $i < bound_ops.len() {
			match (bound_ops.get($i), bound_ops.get($i + 1)) {
				(Ok(LoadLocal(slot)), Ok(GetProperty("length", _))) => {
					$code = $code.concat([LocalGet(slot), I32WrapI64, I64Load(Arrays.length_place)])
					$i = $i + 2
				}
				(Ok(LoadLocal(slot)), _) => {
					$code = $code.append(LocalGet(slot))
					$i = $i + 1
				}
				(Ok(PushNumber(x)), _) =>
					match x.to_i64_try() {
						Ok(whole) => {
							$code = $code.append(I64Const(whole))
							$i = $i + 1
						}
						Err(_) => return Err(NotPresized)
					}
				(Ok(Binary(operator, _)), _) => {
					code = match operator {
						Add => I64Add
						Subtract => I64Sub
						Multiply => I64Mul
						_ => return Err(NotPresized)
					}
					$code = $code.append(code)
					$i = $i + 1
				}
				_ => return Err(NotPresized)
			}
		}
		Ok($code)
	}

	## The run with a presized loop's room reserved after the instruction at
	## `at`, the one before the loop (`presized_loops`): the bound less the
	## counter, as an `i64` count, and when it is 1 to 2^20 items, the routine
	## `reserve` makes the array's room at least its length and that many, by
	## its items' size. A larger count reserves nothing, so a loop that a trap
	## would end early never asks for more than a few MiB first; the pushes
	## grow the array as before. Any array the run doesn't hold in its local,
	## or a bound it can't remake, is left alone.
	presize_added : Context, { at : U64, low : Low } -> Low
	presize_added = |context, { at, low }| {
		presized = match context.presized.get(at) {
			Ok(found) => found
			Err(_) => return low
		}
		items = match LowerStack.held_by(low, presized.array) {
			HoldsArray(found) => found
			_ => return low
		}
		bound = match bound_instructions(presized.bound_ops) {
			Ok(code) => code
			Err(NotPresized) => return low
		}
		scratch = low.texts
		reserve = low.routines + Strings.routines_count + Arrays.reserve_routine
		code = List.join([
			bound,
			[
				LocalGet(presized.counter),
				I64Sub,
				LocalTee(scratch),
				I64Const(1),
				I64Sub,
				I64Const(1048576),
				I64LtU,
				If(Empty),
			],
			[
				LocalGet(presized.array),
				LocalGet(scratch),
				I32Const(
					Arrays.item_shift(
						LowerHeap.emitted_field(context, Fields.apply_hints(items, context.hints)),
					),
				),
				Call(reserve),
				End,
			],
		])
		{ ..low, out: low.out.concat(code) }
	}

	## The products of a loop's body worth making once before the loop, held
	## to an allow-list: a `*` of two operands, each an `Integer` local the loop
	## writes nowhere or a whole literal within 2^53, in the innermost loop
	## around it, no jump landing on either operand's end or on the `*` (so its
	## operands are those two), and a loop entered only by falling in from a
	## set or a `Pop` before its head, where the product is made. Each loop's span is read once:
	## the loops open and close as one walk passes them.
	##
	## The product is made by `checked_product_instructions`, which never traps
	## (a product past 2^53 saturates), so making it before a loop that runs no
	## pass, or before a pass that never reaches the `*`, changes nothing. Its
	## range trap stays at the `*` (`range_guarded`, on the local read there):
	## the operands are the same values at every pass, so the local holds what
	## the `*` would make, and the trap fires where and when it fired before.
	invariant_products : List(Bytecode.Op), Set(U64) -> List(Invariant)
	invariant_products = |ops, integer_slots| {
		# An instruction SlotEffects.roc doesn't name: no product is hoisted.
		writes = match slot_writes(ops) {
			Ok(found) => found
			Err(Unnamed) => return []
		}
		count = ops.len()
		var $ends = Dict.empty()
		var $landings = Set.empty()
		var $at = 0
		while $at < count {
			match ops.get($at) {
				Ok(Loop(back)) if back <= $at and back >= 1 => {
					$ends = $ends.insert($at + 1 - back, $at)
				}
				# The kinds that may jump, as `jump_targets` names them: only these ask
				# Successors (`jump_targets`' doc says why).
				Ok(Jump(_))
				| Ok(Loop(_))
				| Ok(JumpIfFalse(_))
				| Ok(SkipIfFalsy(_))
				| Ok(SkipIfTruthy(_))
				| Ok(SkipIfDefined(_))
				| Ok(SkipIfNotUndefined(_))
				| Ok(JumpIfSame(_))
				| Ok(ShortIfNullish(_))
				| Ok(IterNext(_)) =>
					match Successors.forward_landing(
						Successors.of(LowerTypes.item_at(ops, $at), $at),
					) {
						Ok(landing) => {
							$landings = $landings.insert(landing)
						}
						Err(NoJump) => {}
					}
				_ => {}
			}
			$at = $at + 1
		}
		landings = $landings
		var $open = []
		var $found = []
		$at = 0
		while $at < count {
			while ($open.last() ?? { head: 0, back_edge: count }).back_edge < $at {
				$open = $open.drop_last(1)
			}
			match $ends.get($at) {
				Ok(back_edge) => {
					$open = $open.append({ head: $at, back_edge })
				}
				Err(_) => {}
			}
			match (ops.get($at), $open.last()) {
				(Ok(Binary(Multiply, _)), Ok(loop)) if $at >= loop.head + 2 => {
					invariant = |operand| match operand {
						Ok(LoadLocal(slot)) if integer_slots.contains(slot) =>
							!is_written_between(
								writes.get(slot) ?? [],
								{ from: loop.head, to: loop.back_edge + 1 },
							)
						Ok(PushNumber(x)) => is_safe_whole(x)
						_ => False
					}
					falls_in = if loop.head == 0 {
						False
					} else {
						match ops.get(loop.head - 1) {
							Ok(SetLocal(_)) | Ok(StoreLocal(_)) | Ok(Pop) => True
							_ => False
						}
					}
					left = ops.get($at - 2)
					right = ops.get($at - 1)
					entered = falls_in and !landings.contains(loop.head)
					straight = !landings.contains($at - 1) and !landings.contains($at)
					if entered and straight and invariant(left) and invariant(right) {
						$found = $found.append({
							at: $at,
							before: loop.head - 1,
							left: left ?? Pop,
							right: right ?? Pop,
						})
					}
				}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}

	## A hoisted product's operand as `i64` code: its local, or its literal.
	operand_instructions : Bytecode.Op -> List(Wasm.Instruction)
	operand_instructions = |operand| match operand {
		LoadLocal(slot) => [LocalGet(slot)]
		PushNumber(x) => {
			whole = x.to_i64_try() ?? crash "LowerLoops.operand_instructions: a whole literal"
			[I64Const(whole)]
		}
		_ => crash "LowerLoops.operand_instructions: a local or a literal"
	}

	## Each slot's writes, the places of the instructions that write it, in
	## order: one pass, so each loop's test of its counter is a search, and the
	## loops' spans are never read again for each loop around them.
	slot_writes : List(Bytecode.Op) -> Try(Dict(U64, List(U64)), [Unnamed])
	slot_writes = |ops| {
		var $writes = Dict.empty()
		var $at = 0
		count = ops.len()
		while $at < count {
			effect = SlotEffects.of(LowerTypes.item_at(ops, $at))?
			for slot in effect.writes {
				# Taken out before it grows (QUADRATIC.md's class B).
				earlier = $writes.get(slot) ?? []
				$writes = $writes.insert(slot, [])
				$writes = $writes.insert(slot, earlier.append($at))
			}
			$at = $at + 1
		}
		Ok($writes)
	}

	## Whether a slot's writes, in order, hold one at a place from `from` up to
	## but not at `to`: a binary search for the first at `from` or later.
	is_written_between : List(U64), { from : U64, to : U64 } -> Bool
	is_written_between = |places, { from, to }| {
		var $low = 0
		var $high = places.len()
		while $low < $high {
			middle = ($low + $high) // 2
			match places.get(middle) {
				Ok(place) if place < from => {
					$low = middle + 1
				}
				_ => {
					$high = middle
				}
			}
		}
		match places.get($low) {
			Ok(place) => place < to
			Err(_) => False
		}
	}

	## Whether a literal is whole and within 2^53 - 1, an `i64`'s.
	is_safe_whole : F64 -> Bool
	is_safe_whole = |x| match x.to_i64_try() {
		Ok(whole) =>
			whole.to_f64() == x and whole <= 9007199254740991 and whole >= -9007199254740991
		Err(_) => False
	}

	## Every place a jump of the code lands. Only the kinds that may jump ask
	## Successors: a call of `Successors.of` for each instruction costs the dev build
	## more than the scan it serves, here and in `invariant_products`, which
	## asks for the same kinds.
	jump_targets : List(Bytecode.Op) -> List(U64)
	jump_targets = |ops|
		ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
			|(instruction, at)|
				match instruction {
					Jump(_)
					| Loop(_)
					| JumpIfFalse(_)
					| SkipIfFalsy(_)
					| SkipIfTruthy(_)
					| SkipIfDefined(_)
					| SkipIfNotUndefined(_)
					| JumpIfSame(_)
					| ShortIfNullish(_)
					| IterNext(_) =>
						Successors.jump_landing(Successors.of(instruction, at))
					_ => Err(NoJump)
				},
		)
}

## A product of two locals the inner loop never writes is made before it;
## one whose operand the loop writes, and one outside every loop, aren't.
expect {
	found = |text| {
		tree = Parser.program_of(text, Core) ?? crash "Lower: a program that parses"
		program = Compile.program(tree) ?? crash "Lower: a program that compiles"
		all = Set.from_list([0, 1, 2, 3, 4, 5, 6, 7])
		program.codes.join_map(|code| LowerLoops.invariant_products(code.ops, all)).len()
	}
	hoisted = found("function f(a,b,n){let s=0;for(let i=0;i<n;i++)s=s+a*b+i;return s}")
	written = found("function f(a,b,n){let s=0;for(let i=0;i<n;i++){s=s+a*b+i;a=a+1}return s}")
	outside = found("function f(a,b){let s=0;s=s+a*b;return s}")
	hoisted == 1 and written == 0 and outside == 0
}

## `invariant_products`' scan finds a forward jump's landing on a loop's
## head, for each kind of jump SlotEffects.roc names (one it doesn't name
## stops the scan before it reads a landing): with such a jump put before
## the code, aimed at the head, the product stays in the loop. An
## `IterNext`'s exit lands on no forward landing, nor does a `Pop` aim
## anywhere, so with either the product is made before the loop still.
expect {
	text = "function f(a,b,n){let s=0;for(let i=0;i<n;i++)s=s+a*b+i;return s}"
	tree = Parser.program_of(text, Core) ?? crash "Lower: a program that parses"
	program = Compile.program(tree) ?? crash "Lower: a program that compiles"
	all = Set.from_list([0, 1, 2, 3, 4, 5, 6, 7])
	products_with = |first|
		program.codes.join_map(
			|code| {
				heads = code.ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
					|(instruction, at)|
						match instruction {
							Loop(back) if back >= 1 and back <= at => Ok(at + 1 - back)
							_ => Err(NoLoop)
						},
				)
				match heads.first() {
					Ok(head) => LowerLoops.invariant_products([first(head)].concat(code.ops), all)
					Err(_) => []
				}
			},
		).len()
	landing = [
		|head| Jump(head),
		|head| JumpIfFalse(head),
		|head| SkipIfFalsy(head),
		|head| SkipIfTruthy(head),
		|head| JumpIfSame(head),
	]
	landing.all(|first| products_with(first) == 0)
		and products_with(|head| IterNext({ slot: 40, exit: head })) == 1
		and products_with(|_| Pop) == 1
}

## A write before the span, one in it and one at its end: only the one in
## it counts.
expect {
	inside = LowerLoops.is_written_between([2, 7, 12], { from: 5, to: 12 })
	at_end = LowerLoops.is_written_between([2, 12], { from: 5, to: 12 })
	inside and !at_end and !LowerLoops.is_written_between([], { from: 0, to: 9 })
}

## 2^53 - 1 is a safe whole literal; 2^53 and a fraction aren't.
expect {
	largest = LowerLoops.is_safe_whole(9007199254740991.0)
	largest and !LowerLoops.is_safe_whole(9007199254740992.0) and !LowerLoops.is_safe_whole(0.5)
}

## `jump_targets`' fast way past the kinds that land nowhere loses nothing:
## it gives what Successors gives over every kind of instruction, where each kind
## sits at a place of its own, and so does `invariant_products`' scan, which
## asks Successors for the same kinds.
expect {
	ops = InstructionSamples.sample_instructions
	slow = ops.map_with_index(|instruction, at| Successors.of(instruction, at))
	LowerLoops.jump_targets(ops) == slow.keep_oks(Successors.jump_landing)
}
