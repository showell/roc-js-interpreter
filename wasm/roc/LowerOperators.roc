## This module is the wasm lowering's operators (wasm/roc/Lower.roc): a
## value's test, the arithmetic of numbers and of kava's integers (`%`,
## checked products, `divTrunc`), the bitwise operators, the orderings and
## `===` of strings, a template literal's parts and the unary operators.

import js.Ast
import x86.ConstantDivisor
import x86.IntegerPower
import x86.QuotientRange
import Printing
import Strings
import Wasm
import x86.LoweringBasics
import LowerTypes
import LowerStack
import LowerTraps

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Kind : LowerTypes.Kind

Low : LowerTypes.Low

Quotient : LowerTypes.Quotient

LowerOperators :: [].{

	## The code that turns the value on top into an `i32`, 1 when it is truthy,
	## or 1 when it is falsy with `falsy`.
	test_instructions : U64, { kind : Kind, falsy : Bool } -> Try(List(Wasm.Instruction), Str)
	test_instructions = |frame, { kind, falsy }| {
		truthy = match kind {
			Number => truthy_instructions(frame)
			# A string is truthy when its length word isn't 0.
			Text => [
				I32WrapI64,
				I32Load({ align: 2, offset: 0 }),
				I32Const(0),
				I32Ne,
			]
			Boolean => []
			# An array and an object are always truthy.
			Array(_) | Object(_) => [Drop, I32Const(1)]
			other => return Err("a test of ${LowerTypes.kind_said(other)}")
		}
		if falsy {
			Ok(truthy.append(I32Eqz))
		} else {
			Ok(truthy)
		}
	}

	## The product of two `Integer`s within 2^53, each read by its code, as an
	## `Integer` that is exact wherever it is within 2^53, never wrapped:
	## `i64.mul` when both are at most 2^26 in size (x + 2^26 below 2^27
	## unsigned, one test for the two by their `or`), so the product is at most
	## 2^52; else the doubles' product, exact within 2^53 and past it at least
	## 2^53 in size, made an `Integer` by the saturating truncation, still past
	## 2^53, so the range trap after it (`range_guarded`) fires as the double's
	## would. kava's checked mode traps the same products.
	checked_product_instructions :
		{
			left_instructions : List(Wasm.Instruction),
			right_instructions : List(Wasm.Instruction),
		} -> List(Wasm.Instruction)
	checked_product_instructions = |{ left_instructions, right_instructions }| List.join([
		left_instructions,
		[I64Const(product_half_limit), I64Add],
		right_instructions,
		[
			I64Const(product_half_limit),
			I64Add,
			I64Or,
			I64Const(2 * product_half_limit),
			I64LtU,
			If(Value(I64)),
		],
		left_instructions,
		right_instructions,
		[I64Mul, Else],
		left_instructions,
		[F64ConvertI64S],
		right_instructions,
		[F64ConvertI64S, F64Mul, I64TruncSatF64S, End],
	])

	## `**` of the two `Integer`s on top, kava's `Powered` trap (x86's
	## IntegerPower.roc, the one home of the algorithm): a negative exponent
	## by `negative_way` of the bases 1 and -1, a trap for any other; else
	## `loop_steps` in a `block` and a `loop`, the base and the exponent in
	## their depths' `i64` locals, the result in the scratch `i64`, each
	## product `checked_product_instructions`' and its range trapped. An
	## `Integer` here is an `i64`, so an i32 is held to its own range.
	powered_lowered : Context, { low : Low, trap : LoweringBasics.Trap } -> Try(Low, Str)
	powered_lowered = |context, { low, trap }| {
		size = low.stack_entries.len()
		both = size >= 2
			and low.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
		if !both {
			return Err("`**` of integers held as numbers")
		}
		ready = LowerStack.spill(low)
		base = LowerStack.depth_local(ready, { depth: size - 2, kind: Integer })
		exponent = LowerStack.depth_local(ready, { depth: size - 1, kind: Integer })
		result = ready.texts
		trapped = |message| LowerTraps.trap_call_instructions(context, { low: ready, message })
		multiplied = |local, by| List.join([
			checked_product_instructions({
				left_instructions: [LocalGet(local)],
				right_instructions: [LocalGet(by)],
			}),
			[
				LocalSet(local),
				LocalGet(local),
				I64Const(trap.range.low),
				I64LtS,
				LocalGet(local),
				I64Const(trap.range.high),
				I64GtS,
				I32Or,
				If(Empty),
			],
			trapped(trap.overflow),
			[End],
		])
		steps = IntegerPower.loop_steps.join_map(
			|step| match step {
				Done => [LocalGet(exponent), I64Eqz, BrIf(1)]
				MultiplyIfOdd => List.join([
					[
						LocalGet(exponent),
						I64Const(1),
						I64And,
						I32WrapI64,
						If(Empty),
					],
					multiplied(result, base),
					[End],
				])
				Halve => [
					LocalGet(exponent),
					I64Const(1),
					I64ShrS,
					LocalSet(exponent),
				]
				Square => multiplied(base, base)
				Again => [Br(0)]
			},
		)
		way = |negative_way| match negative_way {
			One => [I64Const(1)]
			ByParity => [
				I64Const(1),
				I64Const(-1),
				LocalGet(exponent),
				I64Const(1),
				I64And,
				I64Eqz,
				Select,
			]
			Traps => trapped(trap.negative).append(I64Const(0))
		}
		# Each of IntegerPower's `negative_bases` tested in turn, its way in
		# its `if`, and any other base's trap in the last `else`.
		listed = IntegerPower.negative_bases
		tested = listed.join_map(
			|case| List.join([
				[
					LocalGet(base),
					I64Const(case.base),
					I64Eq,
					If(Value(I64)),
				],
				way(case.way),
				[Else],
			]),
		)
		closed = List.repeat(End, listed.len())
		negative = List.join([tested, way(Traps), closed])
		code = List.join([
			[
				LocalGet(exponent),
				I64Const(0),
				I64LtS,
				If(Value(I64)),
			],
			negative,
			[
				Else,
				I64Const(1),
				LocalSet(result),
				Block(Empty),
				Loop(Empty),
			],
			steps,
			[End, End, LocalGet(result), End],
		])
		rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
		Ok(LowerStack.push(rest, { kind: Integer, instructions: code }))
	}

	## A binary operator of the two values on top. Of two `Integer`s, `+`, `-`
	## and the comparisons are `i64`'s, exact within 2^53, the answer's range
	## trapped (`range_guarded`), and the bitwise operators `i32`'s. A `*` of
	## two `Integer`s is `i64`'s, an i64's with its range checked
	## (`checked_product_instructions`), and a `%` of two is
	## `integer_remainder_instructions`'. Any other pair is numbers.
	binary_lowered : Low,
	{
		operator : Ast.BinaryOperator,
		checked : Bool,
		quotient : Quotient,
	} -> Try(Low, Str)
	binary_lowered = |given, { operator, checked, quotient }| {
		# Read before `operands` takes the run, so the run is its alone
		# (QUADRATIC.md, entry 15).
		frame = given.frame
		texts = given.texts
		routines = given.routines
		size = given.stack_entries.len()
		both = given.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
		if both and checked {
			ready = LowerStack.spill(given)
			code = checked_product_instructions({
				left_instructions: LowerStack.read_instructions(ready, size - 2),
				right_instructions: LowerStack.read_instructions(ready, size - 1),
			})
			rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
			return Ok(LowerStack.push(rest, { kind: Integer, instructions: code }))
		}
		if both and operator == Remainder {
			# A literal divisor, never 0 (the run keeps it a constant,
			# `integers_on_top`), takes its way's code, with no test and no call.
			match LowerStack.literal_on_top(given) {
				Ok(divisor) if divisor != 0 => {
					under = {
						..given,
						stack_entries: given.stack_entries.drop_last(1),
						out: given.out.drop_last(1),
					}
					ready = LowerStack.spill(under)
					# `n % -d` is `n % d`: the divisor's size is its distance from 0.
					divisor_size = if divisor < 0 {
						(0 - divisor).to_u64_wrap()
					} else {
						divisor.to_u64_wrap()
					}
					code = constant_remainder_instructions({
						dividend_instructions: LowerStack.read_instructions(ready, size - 2),
						size: divisor_size,
					})
					rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
					return Ok(LowerStack.push(rest, { kind: Integer, instructions: code }))
				}
				_ => {}
			}
			ready = LowerStack.spill(given)
			code = integer_remainder_instructions({
				dividend_instructions: LowerStack.read_instructions(ready, size - 2),
				divisor_instructions: LowerStack.read_instructions(ready, size - 1),
				remainder: LowerTypes.printing_routine(routines, Printing.remainder_routine),
				quotient,
			})
			rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
			return Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
		}
		if both and exact_in_integers(operator) {
			taken = LowerStack.operands(given, 2)
			(kind, code) = match operator {
				Add => (Integer, I64Add)
				Subtract => (Integer, I64Sub)
				Multiply => (Integer, I64Mul)
				Less => (Boolean, I64LtS)
				LessOrEqual => (Boolean, I64LeS)
				Greater => (Boolean, I64GtS)
				GreaterOrEqual => (Boolean, I64GeS)
				StrictEqual => (Boolean, I64Eq)
				_ => (Boolean, I64Ne)
			}
			return Ok(LowerStack.push(taken.low, { kind, instructions: [code] }))
		}
		if both {
			match integer_bitwise(operator) {
				Ok((code, widened)) => {
					taken = LowerStack.operands(given, 2)
					# kava's bitwise operators take `i32`s alone, so each `Integer`
					# wraps to its `i32` exactly; the right one waits in the scratch
					# `i64` while the left is wrapped.
					wrapped = [
						LocalSet(texts),
						I32WrapI64,
						LocalGet(texts),
						I32WrapI64,
						code,
						widened,
					]
					return Ok(LowerStack.push(taken.low, { kind: Integer, instructions: wrapped }))
				}
				Err(NotBitwise) => {}
			}
		}
		low = LowerStack.number_at(LowerStack.number_at(given, size - 2), size - 1)
		taken = LowerStack.operands(low, 2)
		(left, right) = match taken.kinds {
			[first_kind, second_kind] => (first_kind, second_kind)
			_ => crash "LowerOperators.binary_lowered: two operands"
		}
		said = operator_said(operator)
		numbers = |code, kind|
			match (left, right) {
				(Number, Number) => Ok(LowerStack.push(taken.low, { kind, instructions: code }))
				(Number, other) | (other, _) => Err("`${said}` of ${LowerTypes.kind_said(other)}")
			}
		concat = Call(routines + Strings.concat_routine)
		joined = Call(routines + Strings.number_joined_routine)
		match operator {
			Add =>
				match (left, right) {
					(Text, Text) => Ok(
						LowerStack.push(taken.low, { kind: Text, instructions: [concat] }),
					)
					(Text, Number) => {
						# `number_joined(x, a, 0)`: the number waits in the scratch
						# `f64`, the string in the scratch `i64`.
						code = [
							LocalSet(taken.low.frame),
							LocalSet(texts),
							LocalGet(taken.low.frame),
							LocalGet(texts),
							I64Const(0),
							joined,
						]
						Ok(LowerStack.push(taken.low, { kind: Text, instructions: code }))
					}
					(Number, Text) => {
						# `number_joined(x, 0, b)`: the string waits in the scratch
						# `i64`.
						code = [
							LocalSet(texts),
							I64Const(0),
							LocalGet(texts),
							joined,
						]
						Ok(LowerStack.push(taken.low, { kind: Text, instructions: code }))
					}
					_ => numbers([F64Add], Number)
				}
			Subtract => numbers([F64Sub], Number)
			Multiply => numbers([F64Mul], Number)
			Divide => numbers([F64Div], Number)
			Remainder => numbers(
				remainder_instructions(
					frame,
					LowerTypes.printing_routine(routines, Printing.remainder_routine),
				),
				Number,
			)
			Less => ordering_lowered(
				{ low: taken.low, left, right, said },
				{ number: F64Lt, sign: (0, I32LtS) },
			)
			LessOrEqual => ordering_lowered(
				{ low: taken.low, left, right, said },
				{ number: F64Le, sign: (1, I32LtS) },
			)
			Greater => ordering_lowered(
				{ low: taken.low, left, right, said },
				{ number: F64Gt, sign: (0, I32GtS) },
			)
			GreaterOrEqual => ordering_lowered(
				{ low: taken.low, left, right, said },
				{ number: F64Ge, sign: (-1, I32GtS) },
			)
			StrictEqual | StrictNotEqual => {
				same = operator == StrictEqual
				equal = Call(routines + Strings.equal_routine)
				compared = match (left, right) {
					(Number, Number) => if same {
						[F64Eq]
					} else {
						[F64Ne]
					}
					(Boolean, Boolean) => if same {
						[I32Eq]
					} else {
						[I32Ne]
					}
					(Text, Text) => if same {
						[equal]
					} else {
						[equal, I32Eqz]
					}
					# Two arrays or two objects are the same when they are one.
					(Array(_), Array(_)) | (Object(_), Object(_)) => if same {
						[I64Eq]
					} else {
						[I64Ne]
					}
					# Two values of different kinds are never the same.
					_ if LowerTypes.is_value(left) and LowerTypes.is_value(right) => if same {
						[Drop, Drop, I32Const(0)]
					} else {
						[Drop, Drop, I32Const(1)]
					}
					_ => {
						left_said = LowerTypes.kind_said(left)
						right_said = LowerTypes.kind_said(right)
						return Err("`${said}` of ${left_said} and ${right_said}")
					}
				}
				Ok(LowerStack.push(taken.low, { kind: Boolean, instructions: compared }))
			}
			Power => Err("`**`")
			BitAnd => numbers(
				bitwise_instructions(frame, { operator: I32And, unsigned: False }),
				Number,
			)
			BitOr => numbers(
				bitwise_instructions(frame, { operator: I32Or, unsigned: False }),
				Number,
			)
			BitExclusiveOr => numbers(
				bitwise_instructions(frame, { operator: I32Xor, unsigned: False }),
				Number,
			)
			ShiftLeft => numbers(
				bitwise_instructions(frame, { operator: I32Shl, unsigned: False }),
				Number,
			)
			ShiftRight => numbers(
				bitwise_instructions(frame, { operator: I32ShrS, unsigned: False }),
				Number,
			)
			ShiftRightUnsigned => numbers(
				bitwise_instructions(frame, { operator: I32ShrU, unsigned: True }),
				Number,
			)
		}
	}

	## ToInt32 of the `f64` in the local `place`, as an `i32`: the number less
	## its whole multiples of 2^32 (each step exact in doubles: the scalings are
	## by powers of two, and what is left is below 2^32 in size), then i64's
	## saturating truncation, wrapped. A NaN, an infinity (whose remainder is
	## NaN) and -0 come to 0, a fraction is truncated toward 0, as JavaScript's
	## ToInt32 has them; ToUint32 is the same bits.
	integer_instructions : U64 -> List(Wasm.Instruction)
	integer_instructions = |place| [
		LocalGet(place),
		LocalGet(place),
		F64Const(1.0 / 4294967296.0),
		F64Mul,
		F64Trunc,
		F64Const(4294967296.0),
		F64Mul,
		F64Sub,
		I64TruncSatF64S,
		I32WrapI64,
	]

	## A template literal's substitution and the piece after it: the value on
	## top made a string (a number by the runtime's `number_text`, a boolean
	## `true` or `false`) and added to the string under it, then the piece.
	template_part : Context, { low : Low, piece : Str } -> Try(Low, Str)
	template_part = |context, { low, piece }| {
		routines = low.routines
		taken = LowerStack.operands(low, 2)
		# The piece, or 0 for none, as `concat3` and `number_joined` take it.
		after = if piece == "" {
			I64Const(0)
		} else {
			I64Const(LowerTypes.text_bits(context, piece))
		}
		joined = |substitution| {
			if piece == "" {
				substitution.append(Call(routines + Strings.concat_routine))
			} else {
				substitution.concat([after, Call(routines + Strings.concat3_routine)])
			}
		}
		made = match taken.kinds {
			[Text, Text] => joined([])
			[Text, Number] => [
				LocalSet(taken.low.frame),
				LocalSet(taken.low.texts),
				LocalGet(taken.low.frame),
				LocalGet(taken.low.texts),
				after,
				Call(routines + Strings.number_joined_routine),
			]
			[Text, Boolean] =>
				joined([
					If(Value(I64)),
					I64Const(LowerTypes.text_bits(context, "true")),
					Else,
					I64Const(LowerTypes.text_bits(context, "false")),
					End,
				])
			[
				Text,
				other,
			] => return Err("a template literal's substitution of ${LowerTypes.kind_said(other)}")
			_ => crash "LowerOperators.template_part: a template's string under its substitution"
		}
		Ok(LowerStack.push(taken.low, { kind: Text, instructions: made }))
	}

	## A unary operator of numbers.
	unary_lowered : Low, { said : Str, instructions : List(Wasm.Instruction) } -> Try(Low, Str)
	unary_lowered = |low, { said, instructions }| {
		taken = LowerStack.operands(low, 1)
		match taken.kinds.first() ?? Undefined {
			Number => Ok(LowerStack.push(taken.low, { kind: Number, instructions }))
			other => Err("`${said}` of ${LowerTypes.kind_said(other)}")
		}
	}

	## Whether the value on top is a literal divisor no whole dividend's
	## division can trap on: whole, and neither 0 nor -1 (`-2^31` over -1 is
	## past `i32`'s range), so the quotient is no larger than the dividend.
	is_safe_divisor : Low -> Bool
	is_safe_divisor = |low| match (low.stack_entries.last(), low.out.last()) {
		(Ok({ held: OnStack, .. }), Ok(F64Const(x))) =>
			match x.to_i64_try() {
				Ok(whole) => whole.to_f64() == x and (whole >= 1 or whole <= -2)
				Err(_) => False
			}
		_ => False
	}

	## `divTrunc` (or `divFloor`, `floored`) of an `Integer`, read by
	## `dividend_instructions` (each read the same value), by a literal
	## divisor of `size`, at least 1, by the divisor's way
	## (x86/roc/ConstantDivisor.roc): 1 the dividend itself; 2^k an
	## arithmetic shift by k, a truncating one after adding 2^k - 1 to a
	## negative dividend (`rounding_addend`); any other size, truncating, a
	## division by the `i64.const`, which wasm's compiler makes a multiply. A
	## floor by any other size has no way here.
	constant_quotient_instructions :
		{
			dividend_instructions : List(Wasm.Instruction),
			size : U64,
			floored : Bool,
		} -> Try(List(Wasm.Instruction), [NoWay])
	constant_quotient_instructions = |{ dividend_instructions, size, floored }|
		match (ConstantDivisor.way_of(size), floored) {
			(One, _) => Ok(dividend_instructions)
			(Power(power), True) => {
				shifted = [I64Const(power.to_i64()), I64ShrS]
				Ok(dividend_instructions.concat(shifted))
			}
			(Power(power), False) => Ok(
				List.join([
					dividend_instructions,
					rounding_addend(dividend_instructions, power),
					[I64Add, I64Const(power.to_i64()), I64ShrS],
				]),
			)
			(Other(_), False) => {
				divided = [I64Const(size.to_i64_wrap()), I64DivS]
				Ok(dividend_instructions.concat(divided))
			}
			(Other(_), True) => Err(NoWay)
		}

	## `divTrunc` or `divFloor` of two `Integer`s, each read by its code, as an
	## `Integer`: the zero divisor trapped first, as the doubles' path traps it;
	## then i64's `div_s` (never a trap: -1 can't meet -2^63 here), less one for
	## `divFloor` where a remainder is left and the signs differ. A division
	## paired with a `%` (LowerDivisions.roc) makes its truncated quotient into
	## the pair's local as it divides, or reads it there, after its own zero
	## test, when the `%` came first; `divFloor`'s remainder is then
	## `remainder_instructions_of_quotient`'s, with no second division.
	## Within 2^53 the doubles' `Math.trunc(a / b)` is this quotient exactly: a quotient short
	## of a whole n by 1/b or more can't round to n, since n · b < 2^53. A
	## quotient of 0 is 0 whatever the signs: an integer holds no -0
	## (kava/LANGUAGE.md, "No -0"). Then the quotient's range trapped by the
	## trap's type where it can leave it (QuotientRange: an i32's `-2^31 / -1`;
	## never an i64's), with the doubles' message, in
	## `i64` as `range_guarded` tests a range: the quotient, waiting in the
	## `i64` local `kept`, less the range's lowest is past its width unsigned
	## when it is outside. A quotient of two `Integer`s is within 2^53, so no
	## double is made, and a `%` of it after takes it as it is.
	integer_division_instructions : Context,
	{
		low : Low,
		dividend_instructions : List(Wasm.Instruction),
		divisor_instructions : List(Wasm.Instruction),
		floored : Bool,
		trap : LoweringBasics.Trap,
		quotient : Quotient,
		kept : U64,
	} -> List(Wasm.Instruction)
	integer_division_instructions = |context, division| {
		{
			low,
			dividend_instructions,
			divisor_instructions,
			floored,
			trap,
			quotient,
			kept,
		} = division
		divided = List.join([dividend_instructions, divisor_instructions, [I64DivS]])
		quotient_made = match quotient {
			Alone => divided
			Makes(local) => divided.append(LocalTee(local))
			Reads(local) => [LocalGet(local)]
		}
		remainder_left = match quotient {
			Alone => List.join([dividend_instructions, divisor_instructions, [I64RemS]])
			Makes(local) | Reads(local) =>
				remainder_instructions_of_quotient({
					dividend_instructions,
					divisor_instructions,
					quotient_instructions: [LocalGet(local)],
				})
		}
		floor_step = if floored {
			List.join([
				remainder_left,
				[I64Const(0), I64Ne],
				dividend_instructions,
				divisor_instructions,
				[
					I64Xor,
					I64Const(0),
					I64LtS,
					I32And,
					I64ExtendI32U,
					I64Sub,
				],
			])
		} else {
			[]
		}
		# The quotient's range is tested only where it can leave the trap's
		# (QuotientRange, the decision's one home): an `Integer` dividend may be
		# any, so an i32's quotient is tested (-2^31 / -1) and an i64's never.
		ranged =
			if QuotientRange.is_tested({ dividend: QuotientRange.any_integer, trap: trap.range }) {
				List.join([
					[
						LocalTee(kept),
						I64Const(trap.range.low),
						I64Sub,
						I64Const(trap.range.high - trap.range.low),
						I64GtU,
						If(Empty),
					],
					LowerTraps.trap_call_instructions(context, { low, message: trap.overflow }),
					[End, LocalGet(kept)],
				])
			} else {
				[]
			}
		List.join([
			divisor_instructions,
			[I64Eqz, If(Empty)],
			LowerTraps.trap_call_instructions(context, { low, message: trap.zero }),
			[End],
			quotient_made,
			floor_step,
			ranged,
		])
	}
}

## The largest double up to which every integer is exact, 2^53.
exact_limit : F64
exact_limit = 9007199254740992.0

## The code that leaves 1 when the number on top is truthy (neither 0, -0
## nor NaN), through the first scratch local.
truthy_instructions : U64 -> List(Wasm.Instruction)
truthy_instructions = |frame| [
	LocalTee(frame),
	F64Const(0.0),
	F64Ne,
	LocalGet(frame),
	LocalGet(frame),
	F64Eq,
	I32And,
]

## The code that leaves 1 when the double in `local` is an integer no
## larger than 2^53 (so never NaN or infinite).
whole_instructions : U64 -> List(Wasm.Instruction)
whole_instructions = |local| [
	LocalGet(local),
	F64Trunc,
	LocalGet(local),
	F64Eq,
	LocalGet(local),
	F64Abs,
	F64Const(exact_limit),
	F64Le,
	I32And,
]

## JavaScript's `%` of the two numbers on top. When both are integers no
## larger than 2^53 and the divisor isn't 0, it is i64's `rem_s`, exact; the
## result takes the dividend's sign, so a zero is -0 after a negative one,
## as in JavaScript. Any other pair goes to the runtime's `remainder`
## (wasm/roc/Remainder.roc), function `remainder`.
remainder_instructions : U64, U64 -> List(Wasm.Instruction)
remainder_instructions = |frame, remainder| {
	dividend = frame
	divisor = frame + 1
	tested = [LocalSet(divisor), LocalSet(dividend)]
		.concat(whole_instructions(dividend))
		.concat(whole_instructions(divisor))
		.concat([
			I32And,
			LocalGet(divisor),
			F64Const(0.0),
			F64Ne,
			I32And,
			If(Value(F64)),
		])
	exact = [
		LocalGet(dividend),
		I64TruncF64S,
		LocalGet(divisor),
		I64TruncF64S,
		I64RemS,
		F64ConvertI64S,
		LocalGet(dividend),
		F64Copysign,
	]
	tested.concat(exact).concat([
		Else,
		LocalGet(dividend),
		LocalGet(divisor),
		Call(remainder),
		End,
	])
}

## JavaScript's `%` of two `Integer`s, each read by its code: both are whole
## and within 2^53 already, so `remainder_instructions`' tests come to the
## divisor's alone. A divisor that isn't 0 is i64's `rem_s` (never a trap:
## -1 can't meet -2^63 here), its zero 0 after a negative dividend too: an
## integer holds no -0 (kava/LANGUAGE.md, "No -0"); a 0 divisor goes to the
## runtime's `remainder`, NaN. A `%` paired with a division
## (LowerDivisions.roc) is `remainder_instructions_of_quotient`'s: after the
## division it reads the quotient, its divisor not 0 (the division tested
## it, and trapped on 0); before the division it makes the quotient, by
## `div_s`, into the pair's local where its divisor isn't 0.
integer_remainder_instructions :
	{
		dividend_instructions : List(Wasm.Instruction),
		divisor_instructions : List(Wasm.Instruction),
		remainder : U64,
		quotient : Quotient,
	} -> List(Wasm.Instruction)
integer_remainder_instructions = |remainder_operands| {
	{ dividend_instructions, divisor_instructions, remainder, quotient } = remainder_operands
	left = match quotient {
		Alone => List.join([dividend_instructions, divisor_instructions, [I64RemS]])
		Makes(local) =>
			remainder_instructions_of_quotient({
				dividend_instructions,
				divisor_instructions,
				quotient_instructions: List.join([
					dividend_instructions,
					divisor_instructions,
					[I64DivS, LocalTee(local)],
				]),
			})
		Reads(local) =>
			return remainder_instructions_of_quotient({
				dividend_instructions,
				divisor_instructions,
				quotient_instructions: [LocalGet(local)],
			}).append(F64ConvertI64S)
	}
	List.join([
		divisor_instructions,
		[I64Eqz, If(Value(F64))],
		dividend_instructions,
		[F64ConvertI64S],
		divisor_instructions,
		[F64ConvertI64S, Call(remainder), Else],
		left,
		[F64ConvertI64S, End],
	])
}

## JavaScript's `%` of an `Integer`, read by `dividend_instructions` (each
## read the same value), by a literal divisor of `size`, at least 1, by the
## divisor's way (x86/roc/ConstantDivisor.roc, the decision's one home): 1
## leaves 0; 2^k the dividend less its multiple of 2^k toward 0 (the
## dividend and `rounding_addend` kept to the multiple by an `and`), the
## dividend's sign, as `rem_s` gives it; any other size `rem_s` by the
## `i64.const`, which wasm's compiler makes a multiply. An integer holds no
## -0, so 0 after a negative dividend is 0 (kava/LANGUAGE.md, "No -0").
constant_remainder_instructions :
	{ dividend_instructions : List(Wasm.Instruction), size : U64 } -> List(Wasm.Instruction)
constant_remainder_instructions = |{ dividend_instructions, size }|
	match ConstantDivisor.way_of(size) {
		One => [I64Const(0)]
		Power(power) => List.join([
			dividend_instructions,
			dividend_instructions,
			rounding_addend(dividend_instructions, power),
			[
				I64Add,
				I64Const(0 - size.to_i64_wrap()),
				I64And,
				I64Sub,
			],
		])
		Other(_) => dividend_instructions.concat([I64Const(size.to_i64_wrap()), I64RemS])
	}

## 2^power - 1 for a negative dividend and 0 for any other: its sign bits,
## all ones or none, shifted down to the low `power` (Hacker's Delight,
## 10-1), so a negative dividend's shift goes toward 0.
rounding_addend : List(Wasm.Instruction), U8 -> List(Wasm.Instruction)
rounding_addend = |dividend_instructions, power|
	dividend_instructions.concat([
		I64Const(63),
		I64ShrS,
		I64Const(64 - power.to_i64()),
		I64ShrU,
	])

## The remainder of a truncating division from its quotient, `a - q * b`,
## in `i64`: the dividend's sign, as `rem_s` gives it, and exact, since
## |q * b| is at most |a|.
remainder_instructions_of_quotient :
	{
		dividend_instructions : List(Wasm.Instruction),
		divisor_instructions : List(Wasm.Instruction),
		quotient_instructions : List(Wasm.Instruction),
	} -> List(Wasm.Instruction)
remainder_instructions_of_quotient = |
	{ dividend_instructions, divisor_instructions, quotient_instructions },
| List.join([dividend_instructions, quotient_instructions, divisor_instructions, [I64Mul, I64Sub]])

## 2^26: two `Integer`s no larger make a product of at most 2^52.
product_half_limit : I64
product_half_limit = 67108864

## An operator as the program writes it, for a refusal.
operator_said : Ast.BinaryOperator -> Str
operator_said = |operator| match operator {
	Add => "+"
	Subtract => "-"
	Multiply => "*"
	Divide => "/"
	Remainder => "%"
	Power => "**"
	StrictEqual => "==="
	StrictNotEqual => "!=="
	Less => "<"
	LessOrEqual => "<="
	Greater => ">"
	GreaterOrEqual => ">="
	BitAnd => "&"
	BitOr => "|"
	BitExclusiveOr => "^"
	ShiftLeft => "<<"
	ShiftRight => ">>"
	ShiftRightUnsigned => ">>>"
}

## Whether an operator of two `Integer`s is `i64`'s (`binary_lowered`).
exact_in_integers : Ast.BinaryOperator -> Bool
exact_in_integers = |operator| match operator {
	Add | Subtract | Multiply => True
	Less | LessOrEqual | Greater | GreaterOrEqual => True
	StrictEqual | StrictNotEqual => True
	_ => False
}

## A bitwise operator's `i32` instruction and the widening of its answer
## back to an `Integer` (`>>>`'s is unsigned).
integer_bitwise : Ast.BinaryOperator -> Try((Wasm.Instruction, Wasm.Instruction), [NotBitwise])
integer_bitwise = |operator| match operator {
	BitAnd => Ok((I32And, I64ExtendI32S))
	BitOr => Ok((I32Or, I64ExtendI32S))
	BitExclusiveOr => Ok((I32Xor, I64ExtendI32S))
	ShiftLeft => Ok((I32Shl, I64ExtendI32S))
	ShiftRight => Ok((I32ShrS, I64ExtendI32S))
	ShiftRightUnsigned => Ok((I32ShrU, I64ExtendI32U))
	_ => Err(NotBitwise)
}

## A bitwise operator of the two numbers on top, by the scratch `f64`s at
## `frame`: each made ToInt32's, `operator` of the two `i32`s (a shift's
## count is taken modulo 32 by wasm, as JavaScript takes it), and the result
## a number again, read unsigned for `>>>`.
bitwise_instructions :
	U64, { operator : Wasm.Instruction, unsigned : Bool } -> List(Wasm.Instruction)
bitwise_instructions = |frame, { operator, unsigned }| {
	converted = if unsigned {
		F64ConvertI32U
	} else {
		F64ConvertI32S
	}
	List.join([
		[LocalSet(frame + 1), LocalSet(frame)],
		LowerOperators.integer_instructions(frame),
		LowerOperators.integer_instructions(frame + 1),
		[operator, converted],
	])
}

## An ordering, `<` and its kin, of the two values taken: two numbers by
## the `f64` comparison, two strings by the runtime's `compare`, its -1, 0
## or 1 held to a bound by `sign` (`<` is `compare(a, b) < 0`).
ordering_lowered : {
	low : Low,
	left : Kind,
	right : Kind,
	said : Str,
},
{ number : Wasm.Instruction, sign : (I32, Wasm.Instruction) } -> Try(Low, Str)
ordering_lowered = |{ low, left, right, said }, { number, sign }| {
	(bound, test) = sign
	code = match (left, right) {
		(Number, Number) => [number]
		(Text, Text) => [
			Call(low.routines + Strings.compare_routine),
			I32Const(bound),
			test,
		]
		(Number, other)
		| (other, _) => return Err("`${said}` of ${LowerTypes.kind_said(other)}")
	}
	Ok(LowerStack.push(low, { kind: Boolean, instructions: code }))
}

## The product's test reads each operand twice and keeps both ways: i64's
## product under the test, the doubles' saturated one past it.
expect {
	code = LowerOperators.checked_product_instructions(
		{ left_instructions: [LocalGet(1)], right_instructions: [LocalGet(2)] },
	)
	reads = code.keep_if(
		|each|
			match each {
				LocalGet(_) => True
				_ => False
			},
	)
	ways = code.keep_if(
		|each|
			match each {
				I64Mul | I64TruncSatF64S | I64LtU => True
				_ => False
			},
	)
	reads.len() == 6 and ways.len() == 3
}

## A remainder by a divisor that may be 0 calls the runtime's routine on
## that way alone, and keeps no sign of the dividend's on i64's `rem_s`.
expect {
	code = integer_remainder_instructions({
		dividend_instructions: [LocalGet(1)],
		divisor_instructions: [LocalGet(2)],
		remainder: 9,
		quotient: Alone,
	})
	found = code.keep_if(
		|each|
			match each {
				Call(9) | I64RemS => True
				_ => False
			},
	)
	signed = code.keep_if(
		|each|
			match each {
				F64Copysign => True
				_ => False
			},
	)
	found.len() == 2 and signed.is_empty()
}

## A `%` paired with a division divides by `div_s` at most once, and never
## by `rem_s`: after the division it only reads the quotient (no zero test,
## no call, no division), before it it makes the quotient into the pair's
## local.
expect {
	code = |quotient|
		integer_remainder_instructions({
			dividend_instructions: [LocalGet(1)],
			divisor_instructions: [LocalGet(2)],
			remainder: 9,
			quotient,
		})
	divisions = |instructions|
		instructions.keep_if(
			|each|
				match each {
					I64DivS | I64RemS | Call(9) | I64Eqz => True
					_ => False
				},
		).len()
	quotients = |instructions|
		instructions.keep_if(
			|each|
				match each {
					LocalGet(5) | LocalTee(5) => True
					_ => False
				},
		).len()
	after = code(Reads(5))
	before = code(Makes(5))
	read = divisions(after) == 0 and quotients(after) == 1
	read and divisions(before) == 3 and quotients(before) == 1
}
