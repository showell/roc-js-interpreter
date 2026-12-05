## This module is the runtime's `%` of two doubles, JavaScript's remainder,
## which is C's `fmod`: exact, the dividend's sign, NaN for a zero divisor,
## an infinite dividend or a NaN, and the dividend itself for an infinite
## divisor. It follows musl's fmod (src/math/fmod.c) line for line: both
## significands made whole, the divisor taken from the dividend's shifted
## bits once a bit, then the result scaled back. wasm/roc/LowerOperators.roc calls it
## for the pairs its inline i64 remainder doesn't take, so the module needs
## no host of its own for `%`.
import Wasm

Remainder :: [].{

	## `remainder(x : f64, y : f64) -> f64`: its locals past its parameters
	## and its body.
	routine : { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	routine = { locals: [I64, I64, I32, I32, I64, I64], instructions: remainder_instructions }
}

sign_bit : I64
sign_bit = -0x7FFFFFFFFFFFFFFF - 1

hidden_bit : I64
hidden_bit = 0x10000000000000

## The parameters, the dividend `x` and the divisor `y`, and the locals.
dividend : U64
dividend = 0

divisor : U64
divisor = 1

dividend_bits : U64
dividend_bits = 2

divisor_bits : U64
divisor_bits = 3

dividend_exponent : U64
dividend_exponent = 4

divisor_exponent : U64
divisor_exponent = 5

sign : U64
sign = 6

difference : U64
difference = 7

## The biased exponent of the double whose bits are in `from`, into `into`.
exponent_instructions : U64, U64 -> List(Wasm.Instruction)
exponent_instructions = |from, into|
	[
		LocalGet(from),
		I64Const(52),
		I64ShrU,
		I32WrapI64,
	]
		.concat([I32Const(0x7FF), I32And, LocalSet(into)])

## The code that makes the bits in `bits`, of biased exponent `exponent`, a
## whole significand: a subnormal's shifted up to its leading bit, the
## exponent counted down for each place; a normal's hidden bit set.
normalized_instructions : U64, U64 -> List(Wasm.Instruction)
normalized_instructions = |bits, exponent| {
	subnormal = [
		LocalGet(bits),
		I64Const(12),
		I64Shl,
		LocalSet(difference),
	]
		.concat([
			Block(Empty),
			Loop(Empty),
			LocalGet(difference),
			I64Const(0),
			I64LtS,
			BrIf(1),
		])
		.concat([
			LocalGet(exponent),
			I32Const(1),
			I32Sub,
			LocalSet(exponent),
		])
		.concat([
			LocalGet(difference),
			I64Const(1),
			I64Shl,
			LocalSet(difference),
			Br(0),
			End,
			End,
		])
		.concat([
			LocalGet(bits),
			I32Const(1),
			LocalGet(exponent),
			I32Sub,
			I64ExtendI32U,
		])
		.concat([I64Shl, LocalSet(bits)])
	normal = [
		LocalGet(bits),
		I64Const(hidden_bit - 1),
		I64And,
	]
		.concat([I64Const(hidden_bit), I64Or, LocalSet(bits)])
	[LocalGet(exponent), I32Eqz, If(Empty)]
		.concat(subnormal)
		.concat([Else])
		.concat(normal)
		.concat([End])
}

## The dividend's signed zero, returned.
zero_returned_instructions : List(Wasm.Instruction)
zero_returned_instructions = [
	F64Const(0.0),
	LocalGet(dividend),
	F64Mul,
	Return,
]

## The divisor taken from the dividend when it fits; an exact zero returns
## the dividend's signed zero.
taken_instructions : List(Wasm.Instruction)
taken_instructions =
	[
		LocalGet(dividend_bits),
		LocalGet(divisor_bits),
		I64Sub,
		LocalTee(difference),
	]
		.concat([
			I64Const(0),
			I64GeS,
			If(Empty),
			LocalGet(difference),
			I64Eqz,
			If(Empty),
		])
		.concat(zero_returned_instructions)
		.concat([
			End,
			LocalGet(difference),
			LocalSet(dividend_bits),
			End,
		])

## The cases fmod answers before it divides: NaN, and a dividend smaller
## than the divisor or the same size.
answered_instructions : List(Wasm.Instruction)
answered_instructions = {
	product = [LocalGet(dividend), LocalGet(divisor), F64Mul]
	not_a_number = [
		LocalGet(divisor_bits),
		I64Const(1),
		I64Shl,
		I64Eqz,
	]
		.concat([
			LocalGet(divisor),
			LocalGet(divisor),
			F64Ne,
			I32Or,
		])
		.concat([
			LocalGet(dividend_exponent),
			I32Const(0x7FF),
			I32Eq,
			I32Or,
			If(Empty),
		])
		.concat(product)
		.concat(product)
		.concat([F64Div, Return, End])
	doubled = [LocalGet(dividend_bits), I64Const(1), I64Shl]
		.concat([LocalGet(divisor_bits), I64Const(1), I64Shl])
	not_larger = doubled
		.concat([I64LeU, If(Empty)])
		.concat(doubled)
		.concat([I64Eq, If(Empty)])
		.concat(zero_returned_instructions)
		.concat([End, LocalGet(dividend), Return, End])
	not_a_number.concat(not_larger)
}

remainder_instructions : List(Wasm.Instruction)
remainder_instructions = {
	split = [LocalGet(dividend), I64ReinterpretF64, LocalSet(dividend_bits)]
		.concat([LocalGet(divisor), I64ReinterpretF64, LocalSet(divisor_bits)])
		.concat(exponent_instructions(dividend_bits, dividend_exponent))
		.concat(exponent_instructions(divisor_bits, divisor_exponent))
		.concat([
			LocalGet(dividend_bits),
			I64Const(sign_bit),
			I64And,
			LocalSet(sign),
		])
	stepped = [
		Block(Empty),
		Loop(Empty),
		LocalGet(dividend_exponent),
		LocalGet(divisor_exponent),
	]
		.concat([I32LeS, BrIf(1)])
		.concat(taken_instructions)
		.concat([
			LocalGet(dividend_bits),
			I64Const(1),
			I64Shl,
			LocalSet(dividend_bits),
		])
		.concat([
			LocalGet(dividend_exponent),
			I32Const(1),
			I32Sub,
			LocalSet(dividend_exponent),
		])
		.concat([Br(0), End, End])
		.concat(taken_instructions)
	raised = [
		Block(Empty),
		Loop(Empty),
		LocalGet(dividend_bits),
		I64Const(52),
		I64ShrU,
	]
		.concat([I64Eqz, I32Eqz, BrIf(1)])
		.concat([
			LocalGet(dividend_bits),
			I64Const(1),
			I64Shl,
			LocalSet(dividend_bits),
		])
		.concat([
			LocalGet(dividend_exponent),
			I32Const(1),
			I32Sub,
			LocalSet(dividend_exponent),
		])
		.concat([Br(0), End, End])
	scaled = [
		LocalGet(dividend_exponent),
		I32Const(0),
		I32GtS,
		If(Empty),
	]
		.concat([LocalGet(dividend_bits), I64Const(hidden_bit), I64Sub])
		.concat([
			LocalGet(dividend_exponent),
			I64ExtendI32U,
			I64Const(52),
			I64Shl,
			I64Or,
		])
		.concat([
			LocalSet(dividend_bits),
			Else,
			LocalGet(dividend_bits),
			I32Const(1),
		])
		.concat([LocalGet(dividend_exponent), I32Sub, I64ExtendI32U, I64ShrU])
		.concat([LocalSet(dividend_bits), End])
	split
		.concat(answered_instructions)
		.concat(normalized_instructions(dividend_bits, dividend_exponent))
		.concat(normalized_instructions(divisor_bits, divisor_exponent))
		.concat(stepped)
		.concat(raised)
		.concat(scaled)
		.concat([
			LocalGet(dividend_bits),
			LocalGet(sign),
			I64Or,
			F64ReinterpretI64,
		])
}

## The routine's locals are its two bit patterns, two exponents, the sign
## and a scratch word.
expect Remainder.routine.locals.len() == 6
