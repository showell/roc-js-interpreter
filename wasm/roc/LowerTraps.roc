## This module is checked mode's traps in the wasm lowering
## (wasm/roc/Lower.roc): each trap kava found, by its place, lowered as
## checked mode has it, a call of Printing.roc's `kava_trap` with its
## message: an integer past its type's range (`range_guarded`), a zero
## divisor (`zero_guarded`), an item read or stored outside its array
## (`item_guarded`, `store_guarded`), and the texts those messages are.

import js.Ast
import js.Bytecode
import kava.KavaTypes
import Arrays
import Printing
import StringLayout
import Wasm
import x86.LoweringBasics
import LowerTypes
import LowerStack

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Low : LowerTypes.Low

LowerTraps :: [].{

	## The traps kava found at a place, in kava's order.
	traps_at : Context, Ast.Where -> List(LoweringBasics.Trap)
	traps_at = |context, place| context.traps.get(place) ?? []

	## The trap kava found at an instruction's place (`Arithmetic`, `Kept` and
	## `Remainder`; a conversion's and `divTrunc`'s are `conversion_called`'s,
	## an item read's `item_guarded`'s), or none.
	trap_of : Context, Bytecode.Op -> Try(LoweringBasics.Trap, [NoTrap])
	trap_of = |context, instruction| {
		place = match instruction {
			Binary(_, at) | Unary(_, at) => at
			UpdateLocal({ step, .. }) => step.at
			_ => return Err(NoTrap)
		}
		match traps_at(context, place).first() {
			Ok(found) if [Arithmetic, Kept, Remainder].contains(found.kind) => Ok(found)
			_ => Err(NoTrap)
		}
	}

	## A trap's message as `kava_trap` takes it: its constant's bytes and their
	## count, and no value.
	trap_call_instructions : Context, { low : Low, message : Str } -> List(Wasm.Instruction)
	trap_call_instructions = |context, { low, message }| {
		bytes = (LowerTypes.text_address(context, message) + StringLayout.text_offset).to_i32_wrap()
		count = message.count_utf8_bytes().to_i32_wrap()
		[
			I32Const(bytes),
			I32Const(count),
			F64Const(0.0),
			I32Const(0),
			I32Const(0),
			I32Const(0),
			Call(LowerTypes.printing_routine(low.routines, Printing.trap_routine)),
		]
	}

	## An item store outside its array trapped as it lands, with checked mode's
	## message, where kava found the trap (`Stored`, R1): a whole index past the
	## array's length, or below 0, which is past it unsigned; at the length it is
	## a push. The value is on the stack already, so the test sees the length
	## the value's walk left, as JavaScript's store does. A store `loop_hoisting`
	## proved inside the array (`unchecked`) has none: that proof holds because
	## no array shrinks here (every array method but `push` and `join`, which
	## only reads, is refused,
	## `method_called`'s "the method `<name>` of an array", and kava refuses
	## every `length` write). An index wasm holds as a double (a literal, an
	## item read) is tested whole first, as a read's is.
	store_guarded : Context, { low : Low, instruction : Bytecode.Op } -> Low
	store_guarded = |context, { low, instruction }| {
		place = match instruction {
			SetIndex(at) => at
			_ => return low
		}
		if context.unchecked.contains(place) {
			return low
		}
		found = match traps_at(context, place).find_first(|each| each.kind == Stored) {
			Ok(trap) => trap
			Err(_) => return low
		}
		size = low.stack_entries.len()
		if size < 3 {
			return low
		}
		ready = LowerStack.spill(low)
		if LowerTypes.item_at(ready.stack_entries, size - 2).kind != Integer {
			# An index wasm holds as a double (a literal, an item read): the
			# trap unless it is whole, not below 0 and not past the length, as
			# `item_guarded`'s double path tests a read's (P4-M2).
			index = number_read_instructions(ready, size - 2)
			length = LowerStack.read_instructions(ready, size - 3).concat([
				I32WrapI64,
				I64Load(Arrays.length_place),
				F64ConvertI64S,
			])
			test = List.join([
				index,
				index,
				[F64Trunc, F64Ne],
				index,
				[F64Const(0.0), F64Lt, I32Or],
				index,
				length,
				[F64Gt, I32Or, If(Empty)],
			])
			doubled = test.concat(
				trap_call_instructions(context, { low: ready, message: found.overflow }),
			).append(End)
			return { ..ready, out: ready.out.concat(doubled) }
		}
		code = List.join([
			LowerStack.read_instructions(ready, size - 2),
			LowerStack.read_instructions(ready, size - 3),
			[
				I32WrapI64,
				I64Load(Arrays.length_place),
				I64GtU,
				If(Empty),
			],
			trap_call_instructions(context, { low: ready, message: found.overflow }),
			[End],
		])
		{ ..ready, out: ready.out.concat(code) }
	}

	## An item read outside its array trapped before it lands, with checked
	## mode's message, where kava found the trap (`Indexed`): an index that
	## isn't whole, is below 0, or isn't below the array's length.
	item_guarded : Context,
	{
		low : Low,
		step : U64,
		instruction : Bytecode.Op,
	} -> Low
	item_guarded = |context, { low, step, instruction }| {
		place = match instruction {
			GetIndex(at) => at
			_ => return low
		}
		if context.unchecked.contains(place) {
			return low
		}
		found = match traps_at(context, place).find_first(|each| each.kind == Indexed) {
			Ok(trap) => trap
			Err(_) => return low
		}
		size = low.stack_entries.len()
		if size < 2 {
			return low
		}
		ready = LowerStack.spill(low)
		if LowerTypes.item_at(ready.stack_entries, size - 1).kind == Integer {
			# A whole index: below 0 is past the length unsigned.
			whole_test = List.join([
				LowerStack.read_instructions(ready, size - 1),
				LowerStack.read_instructions(ready, size - 2),
				[
					I32WrapI64,
					I64Load(Arrays.length_place),
					I64GeU,
					If(Empty),
				],
			])
			# An index summed just before keeps its range trap on this way alone
			# (`index_sum_trap`), first, as it fired before the read.
			summed = if step == 0 {
				Err(NotIndex)
			} else {
				index_sum_trap(context, { at: step - 1, low: ready })
			}
			sum_test = match summed {
				Ok(sum) =>
					List.join([
						LowerStack.read_instructions(ready, size - 1),
						[
							I64Const(sum.range.low),
							I64Sub,
							I64Const(sum.range.high - sum.range.low),
							I64GtU,
							If(Empty),
						],
						trap_call_instructions(context, { low: ready, message: sum.overflow }),
						[End],
					])
				_ => []
			}
			whole_code = List.join([
				whole_test,
				sum_test,
				trap_call_instructions(context, { low: ready, message: found.overflow }),
				[End],
			])
			return { ..ready, out: ready.out.concat(whole_code) }
		}
		index = number_read_instructions(ready, size - 1)
		length = LowerStack.read_instructions(ready, size - 2).concat([
			I32WrapI64,
			I64Load(Arrays.length_place),
			F64ConvertI64S,
		])
		test = List.join([
			index,
			index,
			[F64Trunc, F64Ne],
			index,
			[F64Const(0.0), F64Lt, I32Or],
			index,
			length,
			[F64Ge, I32Or, If(Empty)],
		])
		code = test.concat(
			trap_call_instructions(context, { low: ready, message: found.overflow }),
		).append(End)
		{ ..ready, out: ready.out.concat(code) }
	}

	## A `%`'s zero divisor trapped before it, with checked mode's message. A
	## literal divisor that isn't 0 (`literal_on_top`) can't trap, and stays
	## on wasm's stack untested.
	zero_guarded : Context, { low : Low, trap : Try(LoweringBasics.Trap, [NoTrap]) } -> Low
	zero_guarded = |context, { low, trap }| match trap {
		Ok(found) if found.kind == Remainder
			and found.zero != ""
			and !low.stack_entries.is_empty()
			and !is_nonzero_literal(low) => {
			ready = LowerStack.spill(low)
			top = ready.stack_entries.len() - 1
			test = number_read_instructions(ready, top).concat([F64Const(0.0), F64Eq, If(Empty)])
			code = test.concat(
				trap_call_instructions(context, { low: ready, message: found.zero }),
			).append(End)
			{ ..ready, out: ready.out.concat(code) }
		}
		_ => low
	}

	## An operation's answer past its type's range trapped after it, with
	## checked mode's message: an `i32` from -2^31 to 2^31 - 1, an `i64` within
	## ±(2^53 - 1). A step's answer is its variable's.
	range_guarded : Context,
	{
		low : Low,
		trap : Try(LoweringBasics.Trap, [NoTrap]),
		instruction : Bytecode.Op,
	} -> Low
	range_guarded = |context, { low, trap, instruction }| match trap {
		Ok(found) if found.overflow != "" => {
			ready = LowerStack.spill(low)
			# An `Integer`'s range is one unsigned compare in i64: x less the
			# lowest is past the width when x is outside. A sum of two within
			# 2^53 and an `i32`'s product never wrap there; a saturated product
			# (`checked_product_instructions`) wraps to 2^63 or more unsigned,
			# still past the width.
			integer_read = match instruction {
				UpdateLocal({ slot, .. }) if context.integer_slots.contains(slot) =>
					[LocalGet(slot)]
				UpdateLocal(_) => []
				_ if ready.stack_entries.is_empty() => []
				_ =>
					if LowerTypes.item_at(
						ready.stack_entries,
						ready.stack_entries.len() - 1,
					).kind == Integer {
						LowerStack.read_instructions(ready, ready.stack_entries.len() - 1)
					} else {
						[]
					}
			}
			if !integer_read.is_empty() {
				test = integer_read.concat([
					I64Const(found.range.low),
					I64Sub,
					I64Const(found.range.high - found.range.low),
					I64GtU,
					If(Empty),
				])
				code = test.concat(
					trap_call_instructions(context, { low: ready, message: found.overflow }),
				).append(End)
				return { ..ready, out: ready.out.concat(code) }
			}
			read = match instruction {
				UpdateLocal({ slot, .. }) if context.integer_slots.contains(slot) => [
					LocalGet(slot),
					F64ConvertI64S,
				]
				UpdateLocal({ slot, .. }) => [LocalGet(slot)]
				_ if ready.stack_entries.is_empty() => []
				_ => number_read_instructions(ready, ready.stack_entries.len() - 1)
			}
			if read.is_empty() {
				return low
			}
			(lowest, highest) = whole_range(found.range)
			test = List.join([
				read,
				[F64Const(lowest), F64Lt],
				read,
				[
					F64Const(highest),
					F64Gt,
					I32Or,
					If(Empty),
				],
			])
			code = test.concat(
				trap_call_instructions(context, { low: ready, message: found.overflow }),
			).append(End)
			{ ..ready, out: ready.out.concat(code) }
		}
		_ => low
	}

	## An integer type's range (a trap's, kava's facts carry it), as doubles.
	whole_range : { low : I64, high : I64 } -> (F64, F64)
	whole_range = |range| (range.low.to_f64(), range.high.to_f64())

	## The program's texts with each trap's messages after them, once.
	with_trap_texts : List(Str), List(LoweringBasics.Trap) -> List(Str)
	with_trap_texts = |texts, traps| {
		var $texts = texts
		for trap in traps {
			for message in [trap.overflow, trap.zero, trap.negative, trap.before, trap.after] {
				if message != "" and !$texts.contains(message) {
					$texts = $texts.append(message)
				}
			}
		}
		$texts
	}

	## The range trap of the `+` or `-` at `at` whose `Integer` answer, on top
	## of `low`'s stack over its array, is at once read as an item
	## (`item_guarded`), or `NotIndex`. Its trap moves into the read's test of
	## its index: an index below the array's length is below 2^32, so the sum
	## was within 2^53 and its trap couldn't fire; past the length, the sum's
	## range is tested first, with its own message, then the read's trap fires.
	## Nothing runs between the sum and the read. Its operands are `Integer`s
	## within 2^53, so the `i64` sum never wraps into the length's window.
	## Only the last operation is moved: an earlier one out of range could be
	## brought back below the length by the next (2^53 + 1 then - 2^53), so
	## each earlier one keeps its trap.
	index_sum_trap : Context, { at : U64, low : Low } -> Try(LoweringBasics.Trap, [NotIndex])
	index_sum_trap = |context, { at, low }| {
		read_at = match (context.code.ops.get(at), context.code.ops.get(at + 1)) {
			(Ok(Binary(Add, _)), Ok(GetIndex(place)))
			| (Ok(Binary(Subtract, _)), Ok(GetIndex(place))) => place
			_ => return Err(NotIndex)
		}
		checked = traps_at(context, read_at).any(|each| each.kind == Indexed)
		size = low.stack_entries.len()
		whole = size >= 2 and LowerTypes.item_at(low.stack_entries, size - 1).kind == Integer
		if !checked or !whole or context.unchecked.contains(read_at) {
			return Err(NotIndex)
		}
		operation = context.code.ops.get(at) ?? crash "LowerTraps.index_sum_trap: an operation"
		match trap_of(context, operation) {
			Ok(found) if found.scalar == Whole64 and found.overflow != "" => Ok(found)
			_ => Err(NotIndex)
		}
	}
}

## Whether the value on top is a whole literal other than 0.
is_nonzero_literal : Low -> Bool
is_nonzero_literal = |low| match LowerStack.literal_on_top(low) {
	Ok(whole) => whole != 0
	Err(NotLiteral) => False
}

## The value at a depth of the stack, read from its local, as a double.
number_read_instructions : Low, U64 -> List(Wasm.Instruction)
number_read_instructions = |low, depth| {
	read = LowerStack.read_instructions(low, depth)
	match LowerTypes.item_at(low.stack_entries, depth).kind {
		Integer => read.append(F64ConvertI64S)
		_ => read
	}
}

## A trap's messages join the program's texts once each, a blank one never.
expect {
	trap = {
		at: { line: 1, column: 1 },
		scalar: Whole32,
		range: KavaTypes.int32_range,
		kind: Divided,
		overflow: "o",
		zero: "z",
		negative: "",
		before: "",
		after: "",
	}
	LowerTraps.with_trap_texts(["z"], [trap, trap]) == ["z", "o"]
}
