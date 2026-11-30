# A numeric module Roc writes for WebAssembly: the Fibonacci numbers modulo
# m in doubles, by a loop of f64 adds, the answer printed through the host.
# wasm/fibonacci_remainder.shale runs it under node and holds it to
# wasm/fibonacci_remainder.js.
#
#   wasm-fibonacci-remainder <n> <m>
#
# The module's `main` starts from a = 0 and b = 1 and steps n times, each
# step a, b = b, (a + b) mod m, then hands a to the host's
# `env.print_number(f64)`. Its locals are a, b and the sum, three f64s, and
# the steps left, an i64 counted down to 0 by a `loop` inside a `block`; m
# is a constant f64 global.
#
# f64 has no remainder instruction, so x mod m is x - trunc(x / m) * m.
# That is JavaScript's `%` exactly here: a and b are integers below m, so x
# is an integer below 2m, the quotient's truncation is 0 or 1 when m is at
# most 2^52 (x / m rounds to neither side of an integer), and each product
# and difference is an integer below 2^53, which a double holds exactly.
# So m is held to 1 through 2^52.
#
# It runs on Roc's default platform, so it prints the module's bytes as hex
# (Wasm.hex_text), as wasm/roc/Hello.roc does.
import Wasm

main! = |arguments| {
	match steps_and_modulus(arguments) {
		Ok({ steps, modulus }) => {
			bytes = Wasm.module_bytes(fibonacci_module(steps, modulus))
			echo!(Wasm.hex_text(bytes))
			Ok({})
		}
		Err(_) => {
			echo!("usage: wasm-fibonacci-remainder <n> <m>, decimal, m from 1 through 2^52\n")
			Err(Exit(2))
		}
	}
}

## The largest modulus whose remainders the trunc formula gives exactly.
largest_modulus : U64
largest_modulus = 4503599627370496

## The steps and the modulus the arguments spell.
steps_and_modulus : List(Str) -> Try({ steps : U64, modulus : U64 }, [Usage])
steps_and_modulus = |arguments|
	match (arguments.get(0), arguments.get(1)) {
		(Ok(steps_text), Ok(modulus_text)) =>
			match (decimal(steps_text), decimal(modulus_text)) {
				(Ok(steps), Ok(modulus)) =>
					if modulus >= 1 and modulus <= largest_modulus {
						Ok({ steps, modulus })
					} else {
						Err(Usage)
					}
				_ => Err(Usage)
			}
		_ => Err(Usage)
	}

## The number `text` spells in decimal digits, or Err when it spells none.
decimal : Str -> Try(U64, [Usage])
decimal = |text| {
	digits = text.to_utf8()
	var $value = 0
	var $others = 0
	for digit in digits {
		if digit >= '0' and digit <= '9' {
			$value = $value * 10 + (digit - '0').to_u64()
		} else {
			$others = $others + 1
		}
	}
	if digits.is_empty() or $others > 0 {
		Err(Usage)
	} else {
		Ok($value)
	}
}

## The module whose `main` prints F(steps) mod `modulus`: the import is
## function 0, so `main` is function 1.
fibonacci_module : U64, U64 -> Wasm.Module
fibonacci_module = |steps, modulus| {
	types: [{ parameters: [F64], results: [] }, { parameters: [], results: [] }],
	function_imports: [
		{
			module_name: "env",
			name: "print_number",
			type_index: 0,
		},
	],
	functions: [
		{
			type_index: 1,
			locals: [F64, F64, F64, I64],
			instructions: fibonacci_instructions(steps),
		},
	],
	tables: [],
	memories: [],
	globals: [
		{
			value_type: F64,
			mutability: Constant,
			init: F64Const(modulus.to_f64()),
		},
	],
	exports: [{ name: "main", target: Function(1) }],
	element_segments: [],
	data_segments: [],
	function_names: [],
}

## `main`'s body. Local 0 is a, 1 is b, 2 the sum, 3 the steps left;
## global 0 is m. `br_if 1` leaves the block when no steps are left, and
## `br 0` goes back to the loop's start.
fibonacci_instructions : U64 -> List(Wasm.Instruction)
fibonacci_instructions = |steps| [
	F64Const(0.0),
	LocalSet(0),
	F64Const(1.0),
	LocalSet(1),
	I64Const(steps.to_i64_wrap()),
	LocalSet(3),
	Block(Empty),
	Loop(Empty),
	LocalGet(3),
	I64Eqz,
	BrIf(1),
	# The sum a + b, kept in local 2 and left on the stack.
	LocalGet(0),
	LocalGet(1),
	F64Add,
	LocalTee(2),
	# Less trunc(sum / m) * m: the sum mod m.
	LocalGet(2),
	GlobalGet(0),
	F64Div,
	F64Trunc,
	GlobalGet(0),
	F64Mul,
	F64Sub,
	# a = b, then b = the remainder.
	LocalGet(1),
	LocalSet(0),
	LocalSet(1),
	LocalGet(3),
	I64Const(1),
	I64Sub,
	LocalSet(3),
	Br(0),
	End,
	End,
	LocalGet(0),
	Call(0),
]

# The whole module for 10 steps modulo 1000, section by section: the two
# types, the import, the function, the global (1000.0 is
# 0x408F400000000000), the export and the code.
expect {
	hex = Wasm.hex_text(Wasm.module_bytes(fibonacci_module(10, 1000)))
	sections = [
		"00 61 73 6d 01 00 00 00",
		"01 08 02 60 01 7c 00 60 00 00",
		"02 14 01 03 65 6e 76 0c 70 72 69 6e 74 5f 6e 75 6d 62 65 72 00 00",
		"03 02 01 01",
		"06 0d 01 7c 00 44 00 00 00 00 00 40 8f 40 0b",
		"07 08 01 04 6d 61 69 6e 00 01",
		"0a 55 01 53 04 01 7c 01 7c 01 7c 01 7e",
		"44 00 00 00 00 00 00 00 00 21 00",
		"44 00 00 00 00 00 00 f0 3f 21 01",
		"42 0a 21 03",
		"02 40 03 40 20 03 50 0d 01",
		"20 00 20 01 a0 22 02",
		"20 02 23 00 a3 9d 23 00 a2 a1",
		"20 01 21 00 21 01",
		"20 03 42 01 7d 21 03 0c 00 0b 0b",
		"20 00 10 00 0b",
	]
	hex == Str.join_with(sections, " ")
}

expect decimal("4503599627370496") == Ok(largest_modulus)
expect decimal("") == Err(Usage)
expect decimal("1e3") == Err(Usage)
expect steps_and_modulus(["10", "0"]) == Err(Usage)
expect steps_and_modulus(["10", "4503599627370497"]) == Err(Usage)
expect steps_and_modulus(["10", "1000"]) == Ok({ steps: 10, modulus: 1000 })
