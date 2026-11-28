## This module is the runtime's printing through WASI: every module imports
## `wasi_snapshot_preview1.fd_write` alone, and writes console.log's line to
## file 1 itself, numbers by wasm/roc/NumberText.roc, strings from their
## bytes, so a module runs under any WASI host (wasmtime, node's `node:wasi`)
## with nothing of ours beside it.
##
## **The runtime's area** is a block of memory after the program's string
## constants, the same for every module, which the data segment fills:
##
##     0   the iovec fd_write reads: an address and a count, two i32s
##     8   the count fd_write answers it wrote, an i32
##     12  " " and "\n", console.log's separators
##     16  32 bytes a printed number's text is written into
##     48  24 bytes NumberText's `layout` writes digits into, to 72
##     72  the exponent NumberText's `shortest` leaves, an i32
##     80  "NaN-Infinity-0", the special numbers' texts
##     96  Schubfach's table, 617 entries of 16 bytes (wasm/roc/NumberTable.roc)
##
## and the heap starts past it.
##
## **The routines,** which every module gets after its codes, in this order:
## Strings.roc's seven, then `write_all`, `print_number`, `write_number`,
## `remainder` (wasm/roc/Remainder.roc), `number_text`, `layout`,
## `shortest`, `rop` and `mul_high` (NumberText.roc). Their numbers below are
## their places after the first.
import Code
import NumberText
import Remainder
import Strings
import Wasm

Printing :: [].{

	## `write_all(ptr, len)`: the bytes to file 1, fd_write again for what a
	## short write left, trapping on an error.
	write_all_routine : U64
	write_all_routine = 7

	## console.log's last number, and a newline; -0 is `-0`, as console.log
	## writes it.
	print_number_routine : U64
	print_number_routine = 8

	## Each number but the last, and a space.
	write_number_routine : U64
	write_number_routine = 9

	## JavaScript's `%` of two doubles.
	remainder_routine : U64
	remainder_routine = 10

	## `number_text(x, at) -> count`: String(x)'s UTF-8 at `at`.
	number_text_routine : U64
	number_text_routine = 11

	## The import every module has, function 0.
	fd_write : { module_name : Str, name : Str, signature : Wasm.FunctionType }
	fd_write = {
		module_name: "wasi_snapshot_preview1",
		name: "fd_write",
		signature: { parameters: [I32, I32, I32, I32], results: [I32] },
	}

	## The area's bytes, as the module's data segment holds them.
	area_bytes : List(U8)
	area_bytes = {
		separators = List.repeat(0, 12).concat([' ', '\n']).concat(List.repeat(0, 80 - 14))
		separators.concat(NumberText.texts).concat([0, 0]).concat(NumberText.table_bytes)
	}

	## The runtime's routines, given the first one's function index, the
	## heap's global, and the area's address.
	routines : { first : U64, heap : U64, area : U64 } -> List(Strings.Routine)
	routines = |{ first, heap, area }| {
		places = {
			mul_high: first + 15,
			rop: first + 14,
			shortest: first + 13,
			layout: first + 12,
			exponent: area + exponent_offset,
			digits_end: area + exponent_offset,
			texts: area + texts_offset,
			table: area + table_offset,
		}
		write_all = first + Printing.write_all_routine
		number_text = first + Printing.number_text_routine
		strings = Strings.routines({
			first,
			heap,
			write: write_all,
			number_text,
			space: area + space_offset,
			newline: area + space_offset + 1,
		})
		number = |separator| {
			signature: { parameters: [F64], results: [] },
			locals: [],
			instructions: number_printed({ write_all, number_text, area, separator }),
		}
		typed = |made, signature| { signature, locals: made.locals, instructions: made.instructions }
		strings.concat([
			{
				signature: { parameters: [I32, I32], results: [] },
				locals: [I32],
				instructions: write_all_instructions(area),
			},
			number(area + space_offset + 1),
			number(area + space_offset),
			typed(Remainder.routine, { parameters: [F64, F64], results: [F64] }),
			typed(NumberText.number_text(places), { parameters: [F64, I32], results: [I32] }),
			typed(NumberText.layout(places), { parameters: [I64, I32, I32], results: [I32] }),
			typed(NumberText.shortest(places), { parameters: [I32, I64], results: [I64] }),
			typed(NumberText.rop(places), { parameters: [I64, I64, I64], results: [I64] }),
			typed(NumberText.mul_high, { parameters: [I64, I64], results: [I64] }),
		])
	}
}

written_offset : U64
written_offset = 8

space_offset : U64
space_offset = 12

buffer_offset : U64
buffer_offset = 16

exponent_offset : U64
exponent_offset = 72

texts_offset : U64
texts_offset = 80

table_offset : U64
table_offset = 96

## `write_all(ptr, len)`.
write_all_instructions : U64 -> List(Wasm.Instruction)
write_all_instructions = |area| {
	ptr = 0
	len = 1
	wrote = 2
	Code.repeat_while(
		Code.op(Code.get(len), Code.i32(0), I32Ne),
		Code.seq([
			Code.store32(Code.at(area), Code.get(ptr)),
			Code.store32(Code.at(area + 4), Code.get(len)),
			Code.when(
				Code.call(0, [Code.i32(1), Code.at(area), Code.i32(1), Code.at(area + written_offset)]),
				[Unreachable],
			),
			Code.set(wrote, Code.load32(Code.at(area + written_offset))),
			Code.set(ptr, Code.op(Code.get(ptr), Code.get(wrote), I32Add)),
			Code.set(len, Code.op(Code.get(len), Code.get(wrote), I32Sub)),
		]),
	)
}

## A number printed, then its separator: -0 as `-0`, any other by
## `number_text` into the area's buffer.
number_printed : { write_all : U64, number_text : U64, area : U64, separator : U64 } -> List(Wasm.Instruction)
number_printed = |{ write_all, number_text, area, separator }| {
	buffer = Code.at(area + buffer_offset)
	Code.seq([
		Code.choose(
			Code.op(Code.un(Code.get(0), I64ReinterpretF64), Code.i64(-0x7FFFFFFFFFFFFFFF - 1), I64Eq),
			Code.call(write_all, [Code.at(area + texts_offset + 12), Code.i32(2)]),
			Code.call(write_all, [buffer, Code.call(number_text, [Code.get(0), buffer])]),
		),
		Code.call(write_all, [Code.at(separator), Code.i32(1)]),
	])
}

# The area: the separators at 12, the texts at 80, the table at 96.
expect {
	bytes = Printing.area_bytes
	bytes.get(12) == Ok(' ') and bytes.get(80) == Ok('N') and bytes.len() == 96 + 617 * 16
}
