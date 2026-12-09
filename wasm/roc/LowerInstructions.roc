## This module is one instruction's lowering in the wasm lowering
## (wasm/roc/Lower.roc): `instruction_lowered` takes a bytecode instruction
## and the run so far to its wasm instructions and the kinds after it,
## guarding each trap kava found, and dispatches to the operators, the heap's
## values and the calls (LowerOperators, LowerHeap, LowerCalls);
## `jump_lowered` lowers a jump's test. The pass over each code's places
## runs the same lowering, so a kind is found where it is made.

import js.Ast
import js.Bytecode
import Arguments
import Arrays
import Classes
import Fields
import Math
import Objects
import StringLayout
import Strings
import Wasm
import LowerTypes
import LowerStack
import LowerTraps
import LowerOwned
import LowerOperators
import LowerHeap
import LowerCalls

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Kind : LowerTypes.Kind

Low : LowerTypes.Low

Settled : LowerTypes.Settled

SlotUse : LowerTypes.SlotUse

StackEntry : LowerTypes.StackEntry

LowerInstructions :: [].{

	## One instruction at a place that isn't a jump, lowered onto the run, its
	## `Integer`s as kava's types have them. An operator's operands are each
	## made `Integer`s where kava proves its answer an `i32` or an `i64`, or
	## where it compares an `Integer` (kava's types never compare one with a
	## `number`), and numbers otherwise; a move, a write or a drop takes its
	## values as they are; any other instruction takes numbers, so each
	## `Integer` among its operands (`operand_count`) is made one first. A value
	## is made an `Integer` or a number only where an instruction takes it so,
	## never at the place it is made; the types prove it whole and in range, so
	## the conversion is exact. Its loops over the operands are while loops: a
	## `for` over a range cost the dev build thousands of instructions a step,
	## at every instruction lowered.
	instruction_lowered : Context,
	{
		at : U64,
		instruction : Bytecode.Op,
		low : Low,
	} -> Try(Low, Str)
	instruction_lowered = |context, { at, instruction, low }| {
		match map_refusal(low, instruction) {
			Refused(why) => return Err(why)
			NoCollection => {}
		}
		size = low.stack_entries.len()
		var $low = low
		match instruction {
			Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => {}
			StoreLocal(_) | StoreBoxed(_) | SetLocal(_) | SetBoxed(_) | AppendLocal(_) => {}
			Binary(operator, place) if size >= 2 => {
				compared = is_comparison(operator)
					and low.stack_entries.drop_first(size - 2).any(|entry| entry.kind == Integer)
				# An operation kava proves an integer's is done in `i64`: an i32 or
				# an i64 holds no -0 (kava/LANGUAGE.md, "No -0"), so `-5 * 0` and
				# `-5 % 5` are 0 there, as checked mode gives them.
				integers = is_whole_answer(context, place) or compared
				# A `%` of two `Integer`s takes them as they are
				# (`integer_remainder_instructions`).
				whole_remainder = operator == Remainder
					and low.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
				if whole_remainder {
					{}
				} else if integers {
					$low = LowerStack.integers_on_top($low)
				} else {
					$low = LowerStack.number_at(LowerStack.number_at($low, size - 2), size - 1)
				}
			}
			# A direct call's argument is an `Integer` where the callee's parameter
			# is one (`integer_signatures`): a number is made one at the call, exact
			# since kava's types prove it whole and in range.
			Call({ count, .. }) if size > count => {
				wanted = match low.stack_entries.get(size - 1 - count) {
					Ok({ kind: Function(callee), .. }) =>
						match context.signatures.get(callee) {
							Ok(signature) => signature.parameters
							Err(_) => []
						}
					_ => []
				}
				# A division's whole dividend over a literal that can't trap it
				# stays an `Integer` (`conversion_called`).
				divided = match low.stack_entries.get(size - 1 - count) {
					Ok({ kind: Conversion({ name, .. }), .. }) =>
						["divTrunc", "divFloor"].contains(name)
					_ => False
				}
				kept = divided
					and count == 2
					and LowerTypes.item_at(low.stack_entries, size - 2).kind == Integer
					and LowerOperators.is_safe_divisor(low)
				# A division of two `Integer`s takes them as they are
				# (`integer_division_instructions`).
				whole = divided
					and count == 2
					and LowerTypes.item_at(low.stack_entries, size - 2).kind == Integer
					and LowerTypes.item_at(low.stack_entries, size - 1).kind == Integer
				var $j = 0
				while $j < count {
					depth = size - count + $j
					if whole or (kept and $j == 0) {
						{}
					} else if wanted.get($j) == Ok(Integer) {
						$low = LowerStack.integer_at($low, depth)
					} else {
						$low = LowerStack.number_at($low, depth)
					}
					$j = $j + 1
				}
			}
			# An index that is an `Integer` stays one (`item_read`), as does a
			# store's into an array of numbers (`item_put`): its test against the
			# length is one unsigned compare, with no double.
			GetIndex(_) if size >= 2 => {}
			SetIndex(_) if size >= 3 and is_numbers_array(
				LowerTypes.item_at(low.stack_entries, size - 3),
			) => {
				$low = LowerStack.number_at($low, size - 1)
			}
			# A store into an `i64[]`'s words takes an `Integer` (`item_put`).
			SetIndex(_) if size >= 3 and is_words_array(
				LowerTypes.item_at(low.stack_entries, size - 3),
			) => {
				$low = LowerStack.integer_at($low, size - 1)
			}
			_ => {
				first = match operand_count(instruction) {
					Takes(count) if count <= size => size - count
					_ => 0
				}
				var $depth = first
				while $depth < size {
					$low = LowerStack.number_at($low, $depth)
					$depth = $depth + 1
				}
			}
		}
		trap = LowerTraps.trap_of(context, instruction)
		# A `%` that reads its pair's quotient (LowerDivisions.roc) has a divisor
		# its division tested, and trapped on, when it was 0.
		zero_trap = match context.quotients.get(at) {
			Ok(Reads(_)) => Err(NoTrap)
			_ => trap
		}
		guarded = LowerTraps.store_guarded(
			context,
			{
				low: LowerTraps.item_guarded(
					context,
					{
						low: LowerTraps.zero_guarded(context, { low: $low, trap: zero_trap }),
						step: at,
						instruction,
					},
				),
				instruction,
			},
		)
		presized = presize_added(
			context,
			{ at, low: instruction_made(context, { at, instruction, low: guarded })? },
		)
		# Each loop-invariant product of the loop after this instruction, made
		# into its local (`invariant_products`).
		hoisted = (context.hoists.get(at) ?? []).join_map(
			|hoist|
				LowerOperators.checked_product_instructions({
					left_instructions: operand_instructions(hoist.left),
					right_instructions: operand_instructions(hoist.right),
				}).append(LocalSet(hoist.local)),
		)
		made = { ..presized, out: presized.out.concat(hoisted) }
		bounded = match trap {
			Ok(found) => found.scalar == Whole64 and context.bounded_steps.contains(at)
			Err(_) => False
		}
		# A product LowerProducts.roc's `small_products` proves needs no check.
		small = context.small_products.contains(at)
		if bounded or small or LowerTraps.index_sum_trap(context, { at, low: made }).is_ok() {
			Ok(made)
		} else {
			Ok(LowerTraps.range_guarded(context, { low: made, trap, instruction }))
		}
	}

	## **PARTIAL WORK REFUSES BY NAME.** A Map or a Set has a kind (a typed
	## local, parameter or result, LowerSignatures.roc's `proof_kind`) but no
	## lowering yet (wasm/MAPS.md): any instruction that takes one, or one of
	## its methods, walks or entries, refuses here, naming what it does, before
	## any arm can treat it as another kind. An instruction this lowering
	## doesn't count the operands of (`All`) is judged by the top of the stack.
	map_refusal : Low, Bytecode.Op -> [Refused(Str), NoCollection]
	map_refusal = |low, instruction| {
		size = low.stack_entries.len()
		wanted = match operand_count(instruction) {
			Takes(count) => count
			All => 1
		}
		taken = if wanted < size {
			wanted
		} else {
			size
		}
		taken_entries = low.stack_entries.drop_first(size - taken)
		found = taken_entries.find_first(|entry| LowerTypes.is_collection(entry.kind))
		match found {
			Ok({ kind, .. }) => {
				said = LowerTypes.kind_said(kind)
				what = match instruction {
					GetProperty(name, _) => "`.${name}` of ${said}"
					MethodLookup(name, _) => "the method `${name}` of ${said}"
					IterStart(_) => "a `for ... of` of ${said}"
					StoreLocal(_) | SetLocal(_) => "a variable holding ${said}"
					StoreBoxed(_) | SetBoxed(_) => "a variable holding ${said}"
					Call(_) => "a call given ${said}"
					Return => "a function returning ${said}"
					_ => "${said} used here"
				}
				Refused("${what} isn't compiled yet")
			}
			Err(_) => NoCollection
		}
	}

	## Whether an operator compares its two values.
	is_comparison : Ast.BinaryOperator -> Bool
	is_comparison = |operator| match operator {
		Less | LessOrEqual | Greater | GreaterOrEqual | StrictEqual | StrictNotEqual => True
		_ => False
	}

	## How many values on top of the stack an instruction takes, or `All`
	## where this lowering doesn't say.
	operand_count : Bytecode.Op -> [Takes(U64), All]
	operand_count = |instruction| match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushUndefined | PushNull => Takes(0)
		LoadLocal(_) | LoadBoxed(_) | PeekBoxed(_) | LoadBuiltin(_) => Takes(0)
		# A name with no declaration: a kava conversion's (`divTrunc`) or
		# `process`, pushed with no value; it takes none, so the `Integer`s
		# under it stay `Integer`s (an inlined call's first argument under a
		# `divTrunc` in its second, Nibble's `step(run, divTrunc(...) % 4)`).
		MissingName(_) => Takes(0)
		UpdateLocal(_) | UpdateBoxed(_) | NewBox(_) | CopyBox(_) => Takes(0)
		MakeClosure(_) | NewObject => Takes(0)
		GetProperty(_, _) | MethodLookup(_, _) | Unary(_, _) | IterStart(_) => Takes(1)
		UpdateProperty(_) | Return => Takes(1)
		SetProperty(_, _) | SetField(_) | GetIndex(_) => Takes(2)
		SetIndex(_) => Takes(3)
		MakeArray({ count, at: _ }) => Takes(count)
		Call({ count, .. }) => Takes(count + 1)
		CallMethod({ site, .. }) => Takes(site.count + 2)
		_ => All
	}

	## A conditional jump's test: the `i32` that is nonzero when it is taken,
	## with every value set into its local first, and the kinds left on each
	## way. A `Skip*` keeps its value on the way it jumps.
	jump_lowered : Context,
	{ low : Low, instruction : Bytecode.Op } -> Try(
		{
			low : Low,
			taken_kinds : List(Kind),
			fall_kinds : List(Kind),
		},
		Str,
	)
	jump_lowered = |context, { low, instruction }| {
		ready = LowerStack.settled_run(low)
		kinds = ready.stack_entries.map(|entry| entry.kind)
		size = kinds.len()
		# A `for ... of`'s step tests no value, and may find the stack empty.
		top = kinds.last() ?? Undefined
		popped = kinds.drop_last(1)
		tested = |falsy| LowerOperators.test_instructions(ready.frame, { kind: top, falsy })
		(test, taken, fall) = match instruction {
			JumpIfFalse(_) => (
				LowerStack.read_instructions(ready, size - 1).concat(tested(True)?),
				popped,
				popped,
			)
			SkipIfFalsy(_) => (
				LowerStack.read_instructions(ready, size - 1).concat(tested(True)?),
				kinds,
				popped,
			)
			SkipIfTruthy(_) => (
				LowerStack.read_instructions(ready, size - 1).concat(tested(False)?),
				kinds,
				popped,
			)
			JumpIfSame(_) => {
				under = LowerTypes.item_at(kinds, size - 2)
				same = match (under, top) {
					(Number, Number) => F64Eq
					(Boolean, Boolean) => I32Eq
					(Text, Text) => Call(ready.routines + Strings.equal_routine)
					_ => {
						under_said = LowerTypes.kind_said(under)
						top_said = LowerTypes.kind_said(top)
						return Err("a `switch` case of ${under_said} and ${top_said}")
					}
				}
				both = kinds.drop_last(2)
				(
					LowerStack.read_instructions(
						ready,
						size - 2,
					).concat(LowerStack.read_instructions(ready, size - 1)).append(same),
					both,
					both,
				)
			}
			# A `for ... of`'s step: the array in `slot`, its place, a number, in
			# the slot after. Past the end the jump is taken; before it, the item
			# is set into the local of the depth it takes and the place moved on.
			IterNext({ slot, .. }) => {
				place = slot + 1
				items = match (LowerStack.held_by(ready, slot), LowerStack.held_by(ready, place)) {
					(HoldsArray(found), HoldsNumber) => found
					(HoldsText, HoldsNumber) => {
						walked = text_step(context, { ready, slot, kinds })
						return Ok(walked)
					}
					_ => return Err("a `for ... of` of a value but an array")
				}
				kind = LowerHeap.item_kind(context, items)?
				# The test's flag is a depth above the item, whose local a boolean
				# item takes.
				past = LowerStack.depth_local(ready, { depth: size + 1, kind: Boolean })
				item = LowerStack.depth_local(ready, { depth: size, kind })
				step = [
					LocalGet(place),
					LocalGet(slot),
					I32WrapI64,
					I64Load(Arrays.length_place),
					F64ConvertI64U,
					F64Ge,
					LocalTee(past),
					I32Eqz,
					If(Empty),
					LocalGet(slot),
					I32WrapI64,
					I32Load(Arrays.items_place),
					LocalGet(place),
					I32TruncF64U,
					I32Const(Arrays.item_shift(LowerHeap.emitted_field(context, items))),
					I32Shl,
					I32Add,
				]
					.concat(Arrays.item_load_instructions(LowerHeap.emitted_field(context, items)))
					.concat([
						LocalSet(item),
						LocalGet(place),
						F64Const(1.0),
						F64Add,
						LocalSet(place),
						End,
						LocalGet(past),
					])
				(step, kinds, kinds.append(kind))
			}
			_ => crash "LowerInstructions.jump_lowered: a conditional jump"
		}
		stack = fall.map(|kind| { kind, held: LowerStack.resting(kind) })
		Ok({
			low: {
				..ready,
				stack_entries: stack,
				out: ready.out.concat(test),
			},
			taken_kinds: taken,
			fall_kinds: fall,
		})
	}
}

## A `for ... of` of a string's step: the string in `slot`, its place, a
## count of bytes as a number, in the slot after. Past its last byte the
## jump is taken; before it, the character there (Strings.roc's
## `character`, 1 or 2 UTF-16 units, as JavaScript's walk by code point
## gives) is set into the local of the depth it takes, and the place moved
## past its bytes.
text_step : Context,
{
	ready : Low,
	slot : U64,
	kinds : List(Kind),
} -> {
	low : Low,
	taken_kinds : List(Kind),
	fall_kinds : List(Kind),
}
text_step = |context, { ready, slot, kinds }| {
	place = slot + 1
	size = kinds.len()
	past = LowerStack.depth_local(ready, { depth: size + 1, kind: Boolean })
	item = LowerStack.depth_local(ready, { depth: size, kind: Text })
	bytes = { align: 3, offset: StringLayout.bytes_offset }
	step = [
		LocalGet(place),
		LocalGet(slot),
		I32WrapI64,
		I64Load(bytes),
		F64ConvertI64U,
		F64Ge,
		LocalTee(past),
		I32Eqz,
		If(Empty),
		LocalGet(slot),
		LocalGet(place),
		I32TruncF64U,
		Call(context.reads + Strings.character_routine),
		LocalTee(item),
		I32WrapI64,
		I64Load(bytes),
		F64ConvertI64U,
		LocalGet(place),
		F64Add,
		LocalSet(place),
		End,
		LocalGet(past),
	]
	fall = kinds.append(Text)
	stack = fall.map(|kind| { kind, held: LowerStack.resting(kind) })
	{
		low: {
			..ready,
			stack_entries: stack,
			out: ready.out.concat(step),
		},
		taken_kinds: kinds,
		fall_kinds: fall,
	}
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

## A hoisted product's operand as `i64` code: its local, or its literal.
operand_instructions : Bytecode.Op -> List(Wasm.Instruction)
operand_instructions = |operand| match operand {
	LoadLocal(slot) => [LocalGet(slot)]
	PushNumber(x) => {
		whole = x.to_i64_try() ?? crash "LowerInstructions.operand_instructions: a whole literal"
		[I64Const(whole)]
	}
	_ => crash "LowerInstructions.operand_instructions: a local or a literal"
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

## Whether kava's types prove the answer of the operation at `place` an
## `i32` or an `i64` (KavaTypingProved.Proved's `expressions`).
is_whole_answer : Context, Ast.Where -> Bool
is_whole_answer = |context, place| match context.operations.get({ node: Binary, at: place }) {
	Ok(Whole32) | Ok(Whole64) => True
	_ => False
}

## One instruction lowered onto the run (`instruction_lowered`).
instruction_made : Context,
{
	at : U64,
	instruction : Bytecode.Op,
	low : Low,
} -> Try(Low, Str)
instruction_made = |context, { at, instruction, low }| match instruction {
	PushNumber(x) => Ok(LowerStack.push(low, { kind: Number, instructions: [F64Const(x)] }))
	PushText(text) => Ok(
		LowerStack.push(
			low,
			{ kind: Text, instructions: [I64Const(LowerTypes.text_bits(context, text))] },
		),
	)
	GetProperty(name, _) =>
		match low.stack_entries.last() {
			# `Math.PI`, the double nearest pi; `Math` itself has no value.
			Ok({ kind: MathObject, .. }) if name == "PI" => {
				taken = LowerStack.operands(low, 1)
				Ok(
					LowerStack.push(
						taken.low,
						{ kind: Number, instructions: [F64Const(3.141592653589793)] },
					),
				)
			}
			Ok({ kind: Text, .. }) if name == "length" => {
				length = Call(low.routines + Strings.length_routine)
				taken = LowerStack.operands(low, 1)
				Ok(LowerStack.push(taken.low, { kind: Number, instructions: [length] }))
			}
			Ok({ kind: Text, .. }) => Err("the property `${name}` of a string")
			# An array's length word, a whole number, an `Integer` as it is.
			Ok({ kind: Array(_), .. }) if name == "length" => {
				taken = LowerStack.operands(low, 1)
				code = [I32WrapI64, I64Load(Arrays.length_place)]
				Ok(LowerStack.push(taken.low, { kind: Integer, instructions: code }))
			}
			Ok({ kind: Array(_), .. }) => Err("the property `${name}` of an array")
			# `process.argv`, an array of strings (Arguments.roc's `array`).
			Ok({ kind: Process, .. }) if name == "argv" => {
				made = Call(LowerTypes.arguments_routine(low.routines, Arguments.array_routine))
				taken = LowerStack.operands(low, 1)
				Ok(
					LowerStack.push(
						taken.low,
						{ kind: Array(Settled(Text)), instructions: [made] },
					),
				)
			}
			Ok({ kind: Process, .. }) => Err("the property `${name}` of `process`")
			Ok({ kind: Object(shape), .. }) => LowerHeap.property_read(low, { shape, key: name })
			Ok({ kind: Scalar(replaced), .. }) => {
				found = LowerHeap.object_entry({ shape: replaced.shape, key: name })?
				local = LowerHeap.field_local(low, { site: replaced.site, slot: found.slot })?
				taken = LowerStack.operands(low, 1)
				Ok(
					LowerStack.push(
						taken.low,
						{
							kind: LowerTypes.kind_of_field(found.field),
							instructions: [LocalGet(local)],
						},
					),
				)
			}
			_ => Err("an object")
		}
	PushBoolean(truth) => {
		bit = if truth {
			1
		} else {
			0
		}
		Ok(LowerStack.push(low, { kind: Boolean, instructions: [I32Const(bit)] }))
	}
	Pop => {
		top = low.stack_entries.last()
			?? crash "LowerInstructions.instruction_lowered: a value to pop"
		dropped = if top.held == OnStack {
			[Drop]
		} else {
			[]
		}
		Ok({
			..low,
			stack_entries: low.stack_entries.drop_last(1),
			out: low.out.concat(dropped),
		})
	}
	Duplicate => Ok(LowerStack.shuffle(low, { count: 1, picks: [0, 0] }))
	DuplicatePair => Ok(LowerStack.shuffle(low, { count: 2, picks: [0, 1, 0, 1] }))
	Nip => Ok(LowerStack.shuffle(low, { count: 2, picks: [1] }))
	Swap => Ok(LowerStack.shuffle(low, { count: 2, picks: [1, 0] }))
	Rotate => Ok(LowerStack.shuffle(low, { count: 3, picks: [1, 2, 0] }))
	LoadLocal(slot) => LowerStack.slot_read(context, { low, slot })
	LoadBoxed({ slot, .. }) => LowerStack.slot_read(context, { low, slot })
	PeekBoxed(slot) => LowerStack.slot_read(context, { low, slot })
	StoreLocal(slot) => LowerStack.slot_written(context, { low, slot, keep: True })
	StoreBoxed({ slot, .. }) => LowerStack.slot_written(context, { low, slot, keep: True })
	SetLocal(slot) => LowerStack.slot_written(context, { low, slot, keep: False })
	SetBoxed(slot) => LowerStack.slot_written(context, { low, slot, keep: False })
	NewBox(slot) =>
		match LowerStack.slot_use(context, slot) {
			Plain => Ok(LowerStack.with_assigned(low, { slot, assigned: False }))
			_ => Err("a variable a closure captures")
		}
	CopyBox(slot) =>
		match LowerStack.slot_use(context, slot) {
			Plain => Ok(low)
			_ => Err("a variable a closure captures")
		}
	UpdateLocal({ slot, step }) => LowerStack.update_slot(context, { low, slot, step })
	UpdateBoxed({ slot, step, .. }) => LowerStack.update_slot(context, { low, slot, step })
	AppendLocal({ slot, .. }) => LowerOwned.string_kept(
		context,
		{ made: LowerStack.slot_sum(context, { low, slot }), at },
	)
	LoadBuiltin(0) => Ok(LowerStack.push(low, { kind: Console, instructions: [] }))
	LoadBuiltin(1) => Ok(LowerStack.push(low, { kind: MathObject, instructions: [] }))
	LoadBuiltin(5) => Ok(LowerStack.push(low, { kind: NumberFunction, instructions: [] }))
	LoadBuiltin(6) => Ok(
		LowerStack.push(low, { kind: Number, instructions: [F64Const(0.0 / 0.0)] }),
	)
	LoadBuiltin(7) => Ok(
		LowerStack.push(low, { kind: Number, instructions: [F64Const(1.0 / 0.0)] }),
	)
	LoadBuiltin(place) => {
		match Ast.global_names_of(Core).get(place) {
			Ok(name) => Err("the builtin `${name}`")
			Err(_) => Err("a builtin of the canvas library")
		}
	}
	MethodLookup(name, _) =>
		match low.stack_entries.last() {
			Ok({ kind: Console, .. }) if name == "log" => Ok(
				LowerStack.push(low, { kind: Log, instructions: [] }),
			)
			# The array stays under its method, the receiver of the call.
			Ok({ kind: Array(_), .. }) if name == "push" => Ok(
				LowerStack.push(low, { kind: ArrayPush, instructions: [] }),
			)
			Ok({ kind: Array(_), .. }) if name == "join" => Ok(
				LowerStack.push(low, { kind: ArrayJoin, instructions: [] }),
			)
			Ok({ kind: Array(_), .. }) => Err("the method `${name}` of an array")
			Ok({ kind: Text, .. }) if name == "slice" => Ok(
				LowerStack.push(low, { kind: TextSlice, instructions: [] }),
			)
			Ok({ kind: Text, .. }) if LowerCalls.is_text_read(name) => Ok(
				LowerStack.push(low, { kind: TextRead(name), instructions: [] }),
			)
			# An instance's method, by its class's table: the instance stays under
			# it, the call's receiver.
			Ok({ kind: Object(shape), .. }) =>
				match Classes.class_of_shape(context.classes, shape) {
					Ok(class) =>
						match class.methods.find_first(|method| method.name == name) {
							Ok(method) => Ok(
								LowerStack.push(
									low,
									{ kind: MethodOf(method.code), instructions: [] },
								),
							)
							Err(_) => {
								lacking = "the class `${class.name}`"
								Err("the method `${name}`, which ${lacking} lacks")
							}
						}
					Err(_) => Err("the method `${name}` of an object")
				}
			Ok({ kind: MathObject, .. }) =>
				if Math.is_compiled(name) {
					Ok(LowerStack.push(low, { kind: MathMethod(name), instructions: [] }))
				} else {
					Err("the method `Math.${name}`")
				}
			_ => Err("the method `${name}`")
		}
	CallMethod({ name, site }) =>
		if LowerCalls.is_method_call(low, site.count) {
			LowerCalls.method_called(context, { low, count: site.count })
		} else if name == "push" and site.count == 1 {
			LowerHeap.item_put(context, { low, place: AtEnd, unchecked: False })
		} else if name == "push" and site.count > 1 {
			LowerHeap.items_pushed(context, { low, count: site.count })
		} else if LowerCalls.is_math_call(low, site.count) {
			LowerCalls.math_lowered(low, { name, count: site.count })
		} else if LowerCalls.is_called_kind(low, { count: site.count, kind: ArrayJoin }) {
			LowerCalls.join_lowered(context, { low, count: site.count })
		} else if LowerCalls.is_called_kind(low, { count: site.count, kind: TextSlice }) {
			LowerCalls.slice_lowered(low, { count: site.count })
		} else if LowerCalls.is_called_kind(low, { count: site.count, kind: TextRead(name) }) {
			LowerCalls.read_lowered(context, { low, name, count: site.count })
		} else {
			LowerCalls.log_values({ low, name, count: site.count })
		}
	# An integer's `-` (kava's trap marks it) gives 0 for 0, never -0
	# (kava/LANGUAGE.md, "No -0"): `+ 0` after the negation.
	Unary(Negate, place) => {
		negated = match LowerTraps.trap_of(context, Unary(Negate, place)) {
			Ok(_) => [F64Neg, F64Const(0.0), F64Add]
			Err(NoTrap) => [F64Neg]
		}
		LowerOperators.unary_lowered(low, { said: "-", instructions: negated })
	}
	Unary(Plus, _) => LowerOperators.unary_lowered(low, { said: "+", instructions: [] })
	Unary(Not, _) => {
		frame = low.frame
		taken = LowerStack.operands(low, 1)
		kind = taken.kinds.first() ?? Undefined
		code = LowerOperators.test_instructions(frame, { kind, falsy: True })?
		Ok(LowerStack.push(taken.low, { kind: Boolean, instructions: code }))
	}
	Unary(TypeOf, _) => Err("`typeof`")
	Unary(BitNot, _) => {
		code = List.join([
			[LocalSet(low.frame)],
			LowerOperators.integer_instructions(low.frame),
			[I32Const(-1), I32Xor, F64ConvertI32S],
		])
		top = LowerStack.number_at(low, low.stack_entries.len() - 1)
		LowerOperators.unary_lowered(top, { said: "~", instructions: code })
	}
	Binary(Power, place) if LowerTraps.traps_at(
		context,
		place,
	).any(|found| found.kind == Powered) =>
		match LowerTraps.traps_at(context, place).find_first(|found| found.kind == Powered) {
			Ok(trap) => LowerOperators.powered_lowered(context, { low, trap })
			Err(_) => Err("`**` with no power's trap")
		}
	Binary(operator, place) => {
		# An `i64` product whose range kava traps may be past 2^63, where
		# `i64.mul` wraps (`checked_product_instructions`), unless its operands'
		# ranges hold it within its type's (LowerProducts.roc's `small_products`).
		small = context.small_products.contains(at)
		checked = match LowerTraps.trap_of(context, Binary(Multiply, place)) {
			Ok(found) =>
				operator == Multiply and found.scalar == Whole64 and found.overflow != "" and !small
			Err(_) => False
		}
		size = low.stack_entries.len()
		both = size >= 2
			and low.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
		match context.hoisted.get(at) {
			# Its loop made the product before it (`invariant_products`).
			Ok(local) if checked and both => {
				ready = LowerStack.spill(low)
				rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
				Ok(LowerStack.push(rest, { kind: Integer, instructions: [LocalGet(local)] }))
			}
			_ => LowerOwned.string_kept(
				context,
				{
					made: LowerOperators.binary_lowered(
						low,
						{
							operator,
							checked,
							quotient: context.quotients.get(at) ?? Alone,
						},
					),
					at,
				},
			)
		}
	}
	MakeClosure({ code, captures, .. }) =>
		if !context.declared.contains(at) {
			Err("a function used as a value (only function declarations are compiled)")
		} else if !captures.all(|slot| is_fixed(LowerStack.slot_use(context, slot))) {
			Err("a closure, a function that captures a variable")
		} else {
			Ok(LowerStack.push(low, { kind: Function(code), instructions: [] }))
		}
	Call({ count, .. }) =>
		match low.stack_entries.get(low.stack_entries.len() - 1 - count) {
			Ok({ kind: Conversion({ name, at: named }), .. }) => LowerCalls.conversion_called(
				context,
				{
					low,
					name,
					count,
					at: named,
					quotient: context.quotients.get(at) ?? Alone,
				},
			)
			Ok({ kind: NumberFunction, .. }) => LowerCalls.number_called({ low, count })
			_ => LowerCalls.call_declaration(context, { low, count })
		}
	Return =>
		if context.is_main {
			Err("a `return` outside a function")
		} else {
			taken = LowerStack.operands(low, 1)
			returned = taken.kinds.first() ?? Undefined
			match returned {
				Number | Text | Boolean | Array(_) | Object(_) | Undefined =>
					if context.gathering or returned == context.signature.result {
						# Rule O1's frees (`owned_sites`), each owned literal's value
						# whose local isn't 0, leave the result where it is.
						free = taken.low.routines + Strings.free_routine
						freed = context.owned.to_list().join_map(
							|(site, local)| {
								maker = context.code.ops.get(site) ?? Finish
								inline = match maker {
									NewObject => Objects.inline_room
									_ => Arrays.inline_room
								}
								if LowerOwned.is_string_site(maker) {
									Strings.owned_freed_instructions({ free, value: local })
								} else {
									Arrays.owned_freed_instructions({ free, value: local, inline })
								}
							},
						)
						Ok({ ..taken.low, out: taken.low.out.concat(freed).append(Return) })
					} else {
						one = LowerTypes.kind_said(returned)
						other = LowerTypes.kind_said(context.signature.result)
						both = "${one} and ${other}"
						Err("a function returning ${both}")
					}
				other => Err("a function returning ${LowerTypes.kind_said(other)}")
			}
		}
	Finish => Ok({ ..low, out: low.out.append(Return) })
	TemplatePart(piece, _) => LowerOwned.string_kept(
		context,
		{ made: LowerOperators.template_part(context, { low, piece }), at },
	)
	PushNull => Err("`null`")
	# `undefined` has no wasm value: a function's end returns it, and a call
	# of that function answers it, for a statement to drop.
	PushUndefined => Ok(LowerStack.push(low, { kind: Undefined, instructions: [] }))
	NewObject =>
		match context.classes.find_first(|class| context.is_main and class.table_place == at) {
			Ok(class) => Ok(
				LowerStack.push(low, { kind: ClassTable(class.name), instructions: [] }),
			)
			Err(_) =>
				if context.scalar_sites.contains(at) {
					# A scalar replaced literal's object, allocated nowhere: the one
					# object of its site that can be reached, since ScalarSites
					# (x86/roc/ScalarSites.roc, "MADE AGAIN") decides no site whose
					# last object may still be reached where it is made again.
					Ok(
						LowerStack.push(
							low,
							{ kind: Scalar({ site: at, shape: [] }), instructions: [] },
						),
					)
				} else {
					allocated = Call(LowerHeap.objects_routine(low, Objects.new_routine))
					# Rule O1 keeps the value for its free (`owned_sites`).
					kept = match context.owned.get(at) {
						Ok(local) => [LocalTee(local)]
						Err(_) => []
					}
					code = LowerOwned.remade_freed(context, { routines: low.routines, at })
						.append(allocated)
						.concat(kept)
					Ok(LowerStack.push(low, { kind: Object([]), instructions: code }))
				}
		}
	SetField(key) =>
		match low.stack_entries.get(low.stack_entries.len() - 2) {
			# A method set in its class's table, which has no value: the table stays.
			Ok({ kind: ClassTable(_), .. }) => Ok({
				..low,
				stack_entries: low.stack_entries.drop_last(1),
			})
			_ => LowerHeap.field_set(context, { low, key })
		}
	NewInstance(_) => LowerHeap.instance_made(context, low)
	SpreadFields(_) => Err("an object spread `{...}`")
	SetProperty(key, _) => LowerHeap.property_written(low, key)
	UpdateProperty({ key, step }) => LowerHeap.property_updated(low, { key, step })
	CheckDestructurable(_) | PropertiesLeft(_) => Err("an object pattern")
	MakeArray({ count, at: place }) => LowerHeap.array_made(context, { low, count, at, place })
	NewArray | AppendItem | AppendSpread(_) => Err("an array literal with a spread")
	GetIndex(place) => LowerHeap.item_read(context, { low, at: place })
	SetIndex(place) => {
		unchecked = context.unchecked.contains(place)
		LowerHeap.item_put(context, { low, place: AtIndex, unchecked })
	}
	UpdateIndex(_) => Err("`++` or `--` of an index `[...]`")
	DestructureItems(_) | ItemOf(_) | ItemsFrom(_) => Err("an array pattern")
	# A `for ... of` walks an array as it is.
	IterStart(_) =>
		match low.stack_entries.last() {
			Ok({ kind: Array(_), .. }) => Ok(low)
			Ok({ kind: Text, .. }) => Ok(low)
			Ok({ kind, .. }) => Err("a `for ... of` of ${LowerTypes.kind_said(kind)}")
			Err(_) => crash "LowerInstructions.instruction_lowered: a value to walk"
		}
	IterNext(_) =>
		crash "LowerInstructions.instruction_lowered: a `for ... of`'s step is a jump"
	InstanceOf(_) | Construct(_) => Err("a class or `new`")
	CallSpread(_) | CallMethodSpread(_) => Err("a call with a spread")
	CallIndexed(_) => Err("a method call by a computed key")
	EnterTry(_) | LeaveTry | Rethrow => Err("a `try`")
	Throw(_) => Err("a `throw`")
	MissingName({ name, at: named }) if conversion_names.contains(name) => Ok(
		LowerStack.push(low, { kind: Conversion({ name, at: named }), instructions: [] }),
	)
	MissingName({ name: "process", .. }) => Ok(
		LowerStack.push(low, { kind: Process, instructions: [] }),
	)
	MissingName({ name, .. }) => Err("the name `${name}`, declared nowhere")
	ThrowUnready({ name, .. }) => Err("the variable `${name}` read before its declaration")
	ThrowConstant(_) | UpdateFixed(_) => Err("a constant assigned")
	Refuse(why) => Err(why)
	SkipIfDefined(_) | SkipIfNotUndefined(_) => Err("`??` or a default value")
	ShortIfNullish(_) => Err("an optional chain `?.`")
	_ => Err("an instruction the lowering doesn't take yet")
}

## Whether a slot's box holds a function declaration or a top-level
## constant for good.
is_fixed : SlotUse -> Bool
is_fixed = |slot_kind| match slot_kind {
	Known(_) | Constant(_) | Table(_) => True
	_ => False
}

## The names kava reserves for its conversions (kava/README.md, "Numbers").
conversion_names : List(Str)
conversion_names = ["toI32", "toI64", "toNumber", "divTrunc", "divFloor", "wrapI32"]

## Whether a stack entry is an `i64[]` laid out as words.
is_words_array : StackEntry -> Bool
is_words_array = |entry| entry.kind == Array(Settled(Whole))

## Whether a kind is an array of numbers.
is_numbers_array : StackEntry -> Bool
is_numbers_array = |entry| entry.kind == Array(Settled(Number))

## An array of numbers is one; of strings, not.
expect {
	numbers = is_numbers_array({ kind: Array(Settled(Number)), held: OnStack })
	numbers and !is_numbers_array({ kind: Array(Settled(Text)), held: OnStack })
}

## An instruction that takes a Map refuses by name; the same instruction on
## an array, and one that takes nothing with a Map under it, go on.
expect {
	low_of = |kinds| {
		frame: 0,
		texts: 0,
		routines: 0,
		integers: 0,
		scalars: Unplaced,
		stack_entries: kinds.map(|kind| { kind, held: OnStack }),
		assigned: [],
		holds: [],
		out: [],
	}
	place = { line: 2, column: 3 }
	map = Map(Text, Number)
	looked = LowerInstructions.map_refusal(low_of([map]), MethodLookup("get", place))
	sized = LowerInstructions.map_refusal(low_of([map]), GetProperty("size", place))
	walked = LowerInstructions.map_refusal(low_of([Set(Whole)]), Return)
	array = Array(Settled(Number))
	on_array = LowerInstructions.map_refusal(low_of([array]), MethodLookup("get", place))
	under = LowerInstructions.map_refusal(low_of([map]), PushNumber(1.0))
	looked == Refused("the method `get` of a Map isn't compiled yet")
		and sized == Refused("`.size` of a Map isn't compiled yet")
		and walked == Refused("a function returning a Set isn't compiled yet")
		and on_array == NoCollection
		and under == NoCollection
}
