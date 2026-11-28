## This module is the runtime's `%` of two doubles, JavaScript's remainder,
## which is C's `fmod`: exact, the dividend's sign, NaN for a zero divisor,
## an infinite dividend or a NaN, and the dividend itself for an infinite
## divisor. It is musl's fmod (src/math/fmod.c), ported line for line: both
## significands made whole, the divisor taken from the dividend's shifted
## bits once a bit, then the result scaled back. wasm/roc/Lower.roc calls it
## for the pairs its inline i64 `rem_s` doesn't take, where the module once
## called the host's `%`, so the module needs no host of its own.
import Code
import Wasm

Remainder :: [].{

	## `remainder(x : f64, y : f64) -> f64`.
	routine : { locals : List(Wasm.ValueType), instructions : List(Wasm.Instruction) }
	routine = { locals: [I64, I64, I32, I32, I64, I64], instructions: remainder_instructions }
}

sign_bit : I64
sign_bit = -0x7FFFFFFFFFFFFFFF - 1

hidden_bit : I64
hidden_bit = 0x10000000000000

## The code that makes a double's bits `bits`, of biased exponent `exponent`,
## a whole significand: a subnormal's shifted up to its leading bit, the
## exponent counted down for each place; a normal's hidden bit set.
normalized : { bits : U64, exponent : U64, scratch : U64 } -> List(Wasm.Instruction)
normalized = |{ bits, exponent, scratch }|
	Code.choose(
		Code.un(Code.get(exponent), I32Eqz),
		Code.seq([
			Code.set(scratch, Code.op(Code.get(bits), Code.i64(12), I64Shl)),
			Code.repeat_while(
				Code.op(Code.get(scratch), Code.i64(0), I64GeS),
				Code.seq([
					Code.set(exponent, Code.op(Code.get(exponent), Code.i32(1), I32Sub)),
					Code.set(scratch, Code.op(Code.get(scratch), Code.i64(1), I64Shl)),
				]),
			),
			Code.set(
				bits,
				Code.op(Code.get(bits), Code.un(Code.op(Code.i32(1), Code.get(exponent), I32Sub), I64ExtendI32U), I64Shl),
			),
		]),
		Code.set(
			bits,
			Code.op(Code.op(Code.get(bits), Code.i64(hidden_bit - 1), I64And), Code.i64(hidden_bit), I64Or),
		),
	)

remainder_instructions : List(Wasm.Instruction)
remainder_instructions = {
	x = 0
	y = 1
	ux = 2
	uy = 3
	ex = 4
	ey = 5
	sx = 6
	i = 7
	exponent_of = |bits| Code.op(Code.un(Code.op(Code.get(bits), Code.i64(52), I64ShrU), I32WrapI64), Code.i32(0x7FF), I32And)
	doubled = |bits| Code.op(Code.get(bits), Code.i64(1), I64Shl)
	zero_signed = Code.ret(Code.op(Code.f64(0.0), Code.get(x), F64Mul))
	# The divisor taken from the dividend when it fits; an exact zero is
	# the dividend's signed zero.
	taken = Code.seq([
		Code.set(i, Code.op(Code.get(ux), Code.get(uy), I64Sub)),
		Code.when(
			Code.op(Code.get(i), Code.i64(0), I64GeS),
			Code.seq([
				Code.when(Code.un(Code.get(i), I64Eqz), zero_signed),
				Code.set(ux, Code.get(i)),
			]),
		),
	])
	product = Code.op(Code.get(x), Code.get(y), F64Mul)
	Code.seq([
		Code.set(ux, Code.un(Code.get(x), I64ReinterpretF64)),
		Code.set(uy, Code.un(Code.get(y), I64ReinterpretF64)),
		Code.set(ex, exponent_of(ux)),
		Code.set(ey, exponent_of(uy)),
		Code.set(sx, Code.op(Code.get(ux), Code.i64(sign_bit), I64And)),
		Code.when(
			Code.seq([
				Code.un(doubled(uy), I64Eqz),
				Code.op(Code.get(y), Code.get(y), F64Ne),
				[I32Or],
				Code.op(Code.get(ex), Code.i32(0x7FF), I32Eq),
				[I32Or],
			]),
			Code.ret(Code.op(product, product, F64Div)),
		),
		Code.when(
			Code.op(doubled(ux), doubled(uy), I64LeU),
			Code.seq([
				Code.when(Code.op(doubled(ux), doubled(uy), I64Eq), zero_signed),
				Code.ret(Code.get(x)),
			]),
		),
		normalized({ bits: ux, exponent: ex, scratch: i }),
		normalized({ bits: uy, exponent: ey, scratch: i }),
		Code.repeat_while(
			Code.op(Code.get(ex), Code.get(ey), I32GtS),
			Code.seq([
				taken,
				Code.set(ux, Code.op(Code.get(ux), Code.i64(1), I64Shl)),
				Code.set(ex, Code.op(Code.get(ex), Code.i32(1), I32Sub)),
			]),
		),
		taken,
		Code.repeat_while(
			Code.un(Code.op(Code.get(ux), Code.i64(52), I64ShrU), I64Eqz),
			Code.seq([
				Code.set(ux, Code.op(Code.get(ux), Code.i64(1), I64Shl)),
				Code.set(ex, Code.op(Code.get(ex), Code.i32(1), I32Sub)),
			]),
		),
		Code.choose(
			Code.op(Code.get(ex), Code.i32(0), I32GtS),
			Code.set(
				ux,
				Code.op(
					Code.op(Code.get(ux), Code.i64(hidden_bit), I64Sub),
					Code.op(Code.un(Code.get(ex), I64ExtendI32U), Code.i64(52), I64Shl),
					I64Or,
				),
			),
			Code.set(
				ux,
				Code.op(Code.get(ux), Code.un(Code.op(Code.i32(1), Code.get(ex), I32Sub), I64ExtendI32U), I64ShrU),
			),
		),
		Code.un(Code.op(Code.get(ux), Code.get(sx), I64Or), F64ReinterpretI64),
	])
}

# The routine's locals are its two bit patterns, two exponents, the sign
# and a scratch word.
expect Remainder.routine.locals.len() == 6
