## This module is the methods of JavaScript's `Math` that the lowering
## (wasm/roc/Lower.roc) compiles, each one or two wasm instructions whose
## answer is JavaScript's own for every double, the edges included
## (ECMA-262's "Function Properties of the Math Object", and the WebAssembly
## core specification's numeric instructions, section 4.3.3):
##
## - `Math.floor`, `Math.ceil` and `Math.trunc` are `f64.floor`, `f64.ceil`
##   and `f64.trunc`, IEEE 754's rounding to an integral value: NaN stays
##   NaN, an infinity and a zero keep their sign, and a number between -1
##   and 0 that rounds to zero is -0 (`Math.ceil(-0.5)`, `Math.trunc(-0.5)`),
##   as JavaScript has it. A double of 2^52 or more is already whole.
## - `Math.abs` is `f64.abs` and `Math.sqrt` `f64.sqrt`, IEEE's correctly
##   rounded root, `Math.sqrt(-0)` -0 and a negative number's NaN.
## - `Math.min` and `Math.max` fold `f64.min` and `f64.max` over their
##   arguments. Both give NaN when either side is NaN, and order -0 below
##   +0, which is JavaScript's rule ("+0 is considered to be larger than
##   -0"); both are commutative and associative under it, so a fold of any
##   count is exact. With no argument they are Infinity and -Infinity.
## - `Math.fround` is `f32.demote_f64` then `f64.promote_f32`: the double
##   rounded to the nearest single, ties to even, past its range an
##   infinity, as JavaScript's roundTiesToEven does.
##
## - `Math.round` is JavaScript's, ties toward +Infinity: `f64.floor`, and
##   one more where the number is at least a half past it (exact: a
##   double less its floor is a double), the answer given the number's sign
##   by `f64.copysign` so -0.5 to -0 round to -0; NaN and the infinities
##   stay as they are. It keeps the number and its floor in two scratch
##   `f64` locals.
## - `Math.PI` is the double nearest pi (LowerInstructions.roc reads the property).
##
## Every other method of `Math` is refused by name.
import Wasm

Math :: [].{

	## Whether a method of `Math` by this name is compiled.
	is_compiled : Str -> Bool
	is_compiled = |name|
		unary_methods.any(|each| each.name == name) or ["min", "max", "round"].contains(name)

	## The instructions of `Math.<name>` of `count` numbers, on wasm's stack
	## in order, leaving the answer, or the refusal's text; `scratch` the
	## first of two `f64` locals free to use.
	instructions : Str, { count : U64, scratch : U64 } -> Try(List(Wasm.Instruction), Str)
	instructions = |name, { count, scratch }| {
		if name == "round" and count == 1 {
			return Ok(round_instructions(scratch))
		}
		infinity = 1.0 / 0.0
		if name == "min" {
			return Ok(fold_instructions({ step: F64Min, empty: infinity, count }))
		}
		if name == "max" {
			return Ok(fold_instructions({ step: F64Max, empty: -infinity, count }))
		}
		match unary_methods.find_first(|each| each.name == name) {
			Ok(found) if count == 1 => Ok(found.instructions)
			Ok(_) => Err("`Math.${name}` of ${count.to_str()} arguments")
			Err(_) => Err("the method `Math.${name}`")
		}
	}
}

## The methods of one number, each with its instructions.
unary_methods : List({ name : Str, instructions : List(Wasm.Instruction) })
unary_methods = [
	{ name: "floor", instructions: [F64Floor] },
	{ name: "ceil", instructions: [F64Ceil] },
	{ name: "trunc", instructions: [F64Trunc] },
	{ name: "abs", instructions: [F64Abs] },
	{ name: "sqrt", instructions: [F64Sqrt] },
	{ name: "fround", instructions: [F32DemoteF64, F64PromoteF32] },
]

## `Math.round` of the number on top, with the scratch `f64` locals
## `scratch` (the number) and `scratch + 1` (its floor).
round_instructions : U64 -> List(Wasm.Instruction)
round_instructions = |scratch| {
	number = scratch
	floor = scratch + 1
	[
		LocalTee(number),
		F64Floor,
		LocalTee(floor),
		F64Const(1.0),
		F64Add,
		LocalGet(floor),
		LocalGet(number),
		LocalGet(floor),
		F64Sub,
		F64Const(0.5),
		F64Ge,
		Select,
		LocalGet(number),
		F64Copysign,
	]
}

## `step` folded over `count` numbers on the stack, or `empty` for none.
fold_instructions : {
	step : Wasm.Instruction,
	empty : F64,
	count : U64,
} -> List(Wasm.Instruction)
fold_instructions = |{ step, empty, count }|
	if count == 0 {
		[F64Const(empty)]
	} else {
		List.repeat(step, count - 1)
	}

## `Math.floor` of one number is `f64.floor`.
expect match Math.instructions("floor", { count: 1, scratch: 0 }) {
	Ok([F64Floor]) => True
	_ => False
}

## `Math.min` of three numbers is two `f64.min`s.
expect match Math.instructions("min", { count: 3, scratch: 0 }) {
	Ok([F64Min, F64Min]) => True
	_ => False
}

## `Math.max` of no numbers is -Infinity.
expect match Math.instructions("max", { count: 0, scratch: 0 }) {
	Ok([F64Const(x)]) => x < -1.0e308
	_ => False
}

## `Math.fround` is a demotion and a promotion.
expect match Math.instructions("fround", { count: 1, scratch: 0 }) {
	Ok([F32DemoteF64, F64PromoteF32]) => True
	_ => False
}

## A method of one number called with two is refused.
expect match Math.instructions("ceil", { count: 2, scratch: 0 }) {
	Err(why) => why == "`Math.ceil` of 2 arguments"
	Ok(_) => False
}

## A method that isn't compiled is refused; `trunc` is compiled.
expect !Math.is_compiled("random") and Math.is_compiled("trunc")

## `Math.round` of one number is its floor, one more past a half, and the
## number's sign.
expect match (Math.instructions("round", { count: 1, scratch: 4 }), round_instructions(4)) {
	(Ok([LocalTee(4), F64Floor, ..]), [LocalTee(4), F64Floor, LocalTee(5), ..]) => True
	_ => False
}
