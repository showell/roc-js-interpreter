## This module is the runtime's printing through WASI, and the one list of
## the runtime's routines a module gets. Every module imports
## `wasi_snapshot_preview1.fd_write` and `proc_exit` alone (a trap's exit,
## `trap_routine`) and writes console.log's line to
## file 1 itself, numbers by wasm/roc/NumberText.roc, strings from their
## bytes, so a module runs under any WASI host (wasmtime, node's `node:wasi`)
## with nothing of ours beside it.
##
## **The runtime's area** is a block of memory after the program's string
## constants, which the data segment fills:
##
##     0   the iovec fd_write reads: an address and a count, two i32s
##     8   the count fd_write answers it wrote, an i32
##     12  " " and "\n", console.log's separators
##     16  32 bytes a printed number's text is written into
##     48  24 bytes NumberText's `layout` writes digits into, to 72
##     72  the exponent NumberText's `shortest` leaves, an i32
##     80  "NaN-Infinity-0", the special numbers' texts
##     96  "falsetrue", a boolean's texts
##     112 Schubfach's table, 617 entries of 16 bytes (wasm/roc/NumberTable.roc)
##
## then, in a module with a heap, the allocator's free lists (Strings.roc's
## `free_lists_bytes`) and the scratch string a number's text is written
## into on its way into a new string (Strings.roc's `scratch_bytes`, read and
## written inside `number_joined_routine` alone), and the heap starts past
## it. The scratch overlaps nothing: the iovec, the buffers and the table are before
## it, the heap after it.
##
## **The routines** follow the module's codes, at places fixed whatever the
## program: Strings.roc's twelve, Arrays.roc's eleven, Objects.roc's two, then
## this module's twelve,
## writing all of a text, printing a number last or before another, the
## remainder (wasm/roc/Remainder.roc), NumberText's five, printing a
## boolean last or before another, and the trap routine (`trap_routine`). **A module
## carries only what its codes can call**: once the codes are lowered,
## their calls are read, and a routine no path can reach is unreachable,
## its type kept and its body the one instruction `unreachable`, so the
## places stay fixed and a wrong reading would trap rather than print.
## NumberText and its table (9,872 bytes) come only with a call that prints
## a number or a string's `+` of one; the remainder and the booleans' two
## only with their calls; the strings', arrays' and objects' routines only
## with a heap.
import Arrays
import NumberText
import Objects
import Remainder
import Strings
import Wasm

Printing :: [].{

	## `write_all(address, count)`: the bytes to file 1, fd_write again for
	## what a short write left, trapping on an error.
	write_all_routine : U64
	write_all_routine = 0

	## console.log's last number, and a newline; -0 is `-0`, as console.log
	## writes it.
	print_number_routine : U64
	print_number_routine = 1

	## Each number but the last, and a space.
	write_number_routine : U64
	write_number_routine = 2

	## JavaScript's `%` of two doubles.
	remainder_routine : U64
	remainder_routine = 3

	## `number_text(x, at) -> count`: String(x)'s UTF-8 at `at`.
	number_text_routine : U64
	number_text_routine = 4

	## console.log's last boolean, `true` or `false`, and a newline.
	print_boolean_routine : U64
	print_boolean_routine = 9

	## Each boolean but the last, and a space.
	write_boolean_routine : U64
	write_boolean_routine = 10

	## The trap routine, of six parameters (a text's address and count, a
	## value, whether the value is given, and a second text's address and
	## count): a trap of kava's checked mode, its message to file 2 as checked
	## mode throws it (the text, then the value's text and the second text
	## where the value is given, a conversion's), a newline, and
	## `proc_exit(1)`.
	trap_routine : U64
	trap_routine = 11

	## Each runtime routine's name, in the module's order (the strings',
	## the arrays', the objects', then this module's), for the name section
	## (Names.roc), so a profile names the routine that took the time.
	routine_names : List(Str)
	routine_names = [
		"allocate",
		"string_concat",
		"string_equal",
		"string_length",
		"string_number_joined",
		"string_print",
		"string_write",
		"string_compare",
		"string_concat3",
		"free",
		"floor",
		"lists_reset",
		"string_slice",
		"array_new",
		"array_item",
		"array_store",
		"array_push",
		"array_value_item",
		"array_value_store",
		"array_value_push",
		"array_byte_item",
		"array_byte_store",
		"array_byte_push",
		"array_reserve",
		"array_join",
		"array_word_item",
		"array_word_store",
		"array_word_push",
		"object_new",
		"object_grow",
		"write_all",
		"number_print",
		"number_write",
		"remainder",
		"number_text",
		"number_layout",
		"number_shortest",
		"rounded_product",
		"high_product",
		"boolean_print",
		"boolean_write",
		"trap",
	]

	## How many routines of this module's a module gets; wasm/roc/Arguments.roc's
	## follow them, where a program uses them.
	own_routines_count : U64
	own_routines_count = 12

	## Where this module's routines start, counted from the strings' first.
	first_offset : U64
	first_offset = Strings.routines_count + Arrays.routines_count + Objects.routines_count

	## The import every module has, function 0.
	write_import : {
		module_name : Str,
		name : Str,
		signature : Wasm.FunctionType,
	}
	write_import = {
		module_name: "wasi_snapshot_preview1",
		name: "fd_write",
		signature: { parameters: [I32, I32, I32, I32], results: [I32] },
	}

	## The second import every module has, function 1: the exit a trap of
	## kava's ends the run with, 1 as checked mode's uncaught Error's.
	exit_import : {
		module_name : Str,
		name : Str,
		signature : Wasm.FunctionType,
	}
	exit_import = {
		module_name: "wasi_snapshot_preview1",
		name: "proc_exit",
		signature: { parameters: [I32], results: [] },
	}

	## The routines a module gets after its codes, and its area's bytes.
	Runtime : { routines : List(Strings.Routine), area_bytes : List(U8) }

	## The runtime of a module, given the first routine's function index, the
	## heap's global, the area's address, whether the module has a heap,
	## whether its growths free the blocks they leave (Arrays.roc's `Frees`),
	## and every function its codes call.
	runtime : {
		first : U64,
		area : U64,
		heap : Bool,
		frees : Bool,
		calls : List(U64),
	} -> Printing.Runtime
	runtime = |{ first, area, heap, frees, calls }| {
		own = first + Printing.first_offset
		numbers = calls.contains(own + Printing.print_number_routine)
			or calls.contains(own + Printing.write_number_routine)
			or (heap and calls.contains(first + Strings.number_joined_routine))
		remainder = calls.contains(own + Printing.remainder_routine)
		booleans = calls.contains(own + Printing.print_boolean_routine)
			or calls.contains(own + Printing.write_boolean_routine)
		# A `slice` stops a cut inside a surrogate pair by the trap routine.
		sliced = heap and calls.contains(first + Strings.slice_routine)
		traps = calls.contains(own + Printing.trap_routine) or sliced
		trap_numbers = numbers or traps
		numbered_area = if trap_numbers {
			small_area_bytes.concat(NumberText.table_bytes)
		} else {
			small_area_bytes
		}
		# A module with a heap gets the free lists' table past the area, then the
		# scratch string, then `slice`'s stop (Strings.roc's `cut_text`).
		area_bytes = if heap {
			List.join([
				numbered_area,
				List.repeat(0, Strings.free_lists_bytes + Strings.scratch_bytes),
				Str.to_utf8(Strings.cut_text),
				# Zeros to 8, so the heap after the area starts 8-aligned.
				List.repeat(0, (8 - Strings.cut_text.count_utf8_bytes() % 8) % 8),
			])
		} else {
			numbered_area
		}
		strings = Strings.routines({
			first,
			heap: 0,
			table: area + numbered_area.len(),
			write: own + Printing.write_all_routine,
			number_text: own + Printing.number_text_routine,
			space: area + space_offset,
			newline: area + space_offset + 1,
			scratch: area + numbered_area.len() + Strings.free_lists_bytes,
			trap: own + Printing.trap_routine,
			cut: area + numbered_area.len() + Strings.free_lists_bytes + Strings.scratch_bytes,
		})
		allocate = first + Strings.allocate_routine
		free = if frees {
			Freeing(first + Strings.free_routine)
		} else {
			Kept
		}
		arrays = Arrays.routines({ first: first + Strings.routines_count, allocate, free })
		printing = own_routines({ own, area })
		objects = Objects.routines({ allocate, free })
		blocks = strings.concat(arrays).concat(objects)
		heaped = if heap {
			blocks
		} else {
			blocks.map(unreachable_routine)
		}
		mine = printing.map_with_index(
			|routine, index| own_kept({
				routine,
				index,
				numbers: trap_numbers,
				remainder,
				booleans,
				traps,
			}),
		)
		{ routines: heaped.concat(mine), area_bytes }
	}

	## Every function the bodies call, by its index.
	calls_of : List(Wasm.Function) -> List(U64)
	calls_of = |functions| {
		var $calls = []
		for function in functions {
			for instruction in function.instructions {
				match instruction {
					Call(index) => {
						$calls = $calls.append(index)
					}
					_ => {}
				}
			}
		}
		$calls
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

booleans_offset : U64
booleans_offset = 96

table_offset : U64
table_offset = 112

## The area's bytes before the table, as the module's data segment holds
## them.
small_area_bytes : List(U8)
small_area_bytes =
	List.repeat(0, space_offset)
		.concat([' ', '\n'])
		.concat(List.repeat(0, texts_offset - space_offset - 2))
		.concat(NumberText.texts)
		.concat([0, 0])
		.concat(Str.to_utf8("falsetrue"))
		.concat(List.repeat(0, table_offset - booleans_offset - 9))

## This module's routine `index` as the module gets it: `write_all`
## always, `remainder` when it is called, the booleans' two when a boolean
## is printed, and the rest when a number is printed; else unreachable.
own_kept : {
	routine : Strings.Routine,
	index : U64,
	numbers : Bool,
	remainder : Bool,
	booleans : Bool,
	traps : Bool,
} -> Strings.Routine
own_kept = |
	{
		routine,
		index,
		numbers,
		remainder,
		booleans,
		traps,
	},
| {
	wanted = if index == Printing.write_all_routine {
		True
	} else if index == Printing.trap_routine {
		traps
	} else if index == Printing.remainder_routine {
		remainder
	} else if index == Printing.print_boolean_routine or index == Printing.write_boolean_routine {
		booleans
	} else {
		numbers
	}
	if wanted {
		routine
	} else {
		unreachable_routine(routine)
	}
}

## A routine no path reaches: its type kept, its body `unreachable`.
unreachable_routine : Strings.Routine -> Strings.Routine
unreachable_routine = |routine| { ..routine, locals: [], instructions: [Unreachable] }

## This module's routines, in the order of their numbers, given the first's
## function index and the area's address.
own_routines : { own : U64, area : U64 } -> List(Strings.Routine)
own_routines = |{ own, area }| {
	places = {
		high_product: own + 8,
		rounded_product: own + 7,
		shortest: own + 6,
		layout: own + 5,
		exponent: area + exponent_offset,
		digits_end: area + exponent_offset,
		texts: area + texts_offset,
		table: area + table_offset,
	}
	write_all = own + Printing.write_all_routine
	number_text = own + Printing.number_text_routine
	number = |separator| {
		signature: { parameters: [F64], results: [] },
		locals: [],
		instructions: number_printed_instructions({ write_all, number_text, area, separator }),
	}
	typed = |made, signature| { signature, locals: made.locals, instructions: made.instructions }
	boolean = |separator| {
		signature: { parameters: [I32], results: [] },
		locals: [],
		instructions: boolean_printed_instructions({ write_all, area, separator }),
	}
	[
		{
			signature: { parameters: [I32, I32], results: [] },
			locals: [I32],
			# `write_all(address, count)`, to file 1.
			instructions: written_to({ area, file: 1, wrote: 2 }),
		},
		number(area + space_offset + 1),
		number(area + space_offset),
		typed(Remainder.routine, { parameters: [F64, F64], results: [F64] }),
		typed(NumberText.number_text(places), { parameters: [F64, I32], results: [I32] }),
		typed(NumberText.layout(places), { parameters: [I64, I32, I32], results: [I32] }),
		typed(NumberText.shortest(places), { parameters: [I32, I64], results: [I64] }),
		typed(NumberText.rounded_product(places), { parameters: [I64, I64, I64], results: [I64] }),
		typed(NumberText.high_product, { parameters: [I64, I64], results: [I64] }),
		boolean(area + space_offset + 1),
		boolean(area + space_offset),
		{
			signature: { parameters: [I32, I32, F64, I32, I32, I32], results: [] },
			locals: [I32],
			instructions: trap_instructions({ area, number_text }),
		},
	]
}

## The trap routine's body: each text to file 2 by `written_to`'s loop on its
## parameters 0 and 1 (local 6 the count each write answers), the value's
## text from `number_text` into the area's buffer and the text after it where
## parameter 3 is 1, a newline, then `proc_exit(1)` (import 1).
trap_instructions : { area : U64, number_text : U64 } -> List(Wasm.Instruction)
trap_instructions = |{ area, number_text }| {
	buffer = I32Const((area + buffer_offset).to_i32_wrap())
	written = written_to({ area, file: 2, wrote: 6 })
	List.join([
		written,
		[
			LocalGet(3),
			If(Empty),
			buffer,
			LocalGet(2),
			buffer,
			Call(number_text),
			LocalSet(1),
			LocalSet(0),
		],
		written,
		[
			LocalGet(4),
			LocalSet(0),
			LocalGet(5),
			LocalSet(1),
		],
		written,
		[End],
		[
			I32Const((area + space_offset + 1).to_i32_wrap()),
			LocalSet(0),
			I32Const(1),
			LocalSet(1),
		],
		written,
		[I32Const(1), Call(1), Unreachable],
	])
}

word_place : Wasm.MemoryArgument
word_place = { align: 2, offset: 0 }

## The bytes at local 0, local 1's count of them, to `file`, fd_write again
## for what a short write left, trapping on an error; `wrote` the local the
## count each write answers goes in.
written_to : {
	area : U64,
	file : I32,
	wrote : U64,
} -> List(Wasm.Instruction)
written_to = |{ area, file, wrote }| {
	address = 0
	count = 1
	iovec = I32Const(area.to_i32_wrap())
	written = I32Const((area + written_offset).to_i32_wrap())
	[
		Block(Empty),
		Loop(Empty),
		LocalGet(count),
		I32Eqz,
		BrIf(1),
	]
		.concat([iovec, LocalGet(address), I32Store(word_place)])
		.concat([
			I32Const((area + 4).to_i32_wrap()),
			LocalGet(count),
			I32Store(word_place),
		])
		.concat([
			I32Const(file),
			iovec,
			I32Const(1),
			written,
			Call(0),
		])
		.concat([If(Empty), Unreachable, End])
		.concat([written, I32Load(word_place), LocalSet(wrote)])
		.concat([
			LocalGet(address),
			LocalGet(wrote),
			I32Add,
			LocalSet(address),
		])
		.concat([
			LocalGet(count),
			LocalGet(wrote),
			I32Sub,
			LocalSet(count),
			Br(0),
			End,
			End,
		])
}

## A number printed, then its separator: -0 as `-0`, any other by
## `number_text` into the area's buffer.
number_printed_instructions : {
	write_all : U64,
	number_text : U64,
	area : U64,
	separator : U64,
} -> List(Wasm.Instruction)
number_printed_instructions = |{ write_all, number_text, area, separator }| {
	buffer = I32Const((area + buffer_offset).to_i32_wrap())
	minus_zero = I32Const((area + texts_offset + 12).to_i32_wrap())
	[
		LocalGet(0),
		I64ReinterpretF64,
		I64Const(-0x7FFFFFFFFFFFFFFF - 1),
		I64Eq,
		If(Empty),
	]
		.concat([
			minus_zero,
			I32Const(2),
			Call(write_all),
			Else,
		])
		.concat([
			buffer,
			LocalGet(0),
			buffer,
			Call(number_text),
			Call(write_all),
			End,
		])
		.concat([
			I32Const(separator.to_i32_wrap()),
			I32Const(1),
			Call(write_all),
		])
}

## A boolean printed, then its separator. A boolean's `i32` is 0 or 1, so
## "falsetrue" gives its text: `false` from the start, 5 bytes, or `true`
## 5 bytes on, 4 bytes.
boolean_printed_instructions : {
	write_all : U64,
	area : U64,
	separator : U64,
} -> List(Wasm.Instruction)
boolean_printed_instructions = |{ write_all, area, separator }| [
	I32Const((area + booleans_offset).to_i32_wrap()),
	LocalGet(0),
	I32Const(5),
	I32Mul,
	I32Add,
	I32Const(5),
	LocalGet(0),
	I32Sub,
	Call(write_all),
	I32Const(separator.to_i32_wrap()),
	I32Const(1),
	Call(write_all),
]

## The area: the separators at 12, the texts at 80, the booleans' at 96, the
## table after them.
expect {
	separated = small_area_bytes.get(12) == Ok(' ')
	texts_of_booleans = Str.to_utf8("falsetrue")
	booleans = small_area_bytes.drop_first(booleans_offset).take_first(9) == texts_of_booleans
	texts = separated and small_area_bytes.get(80) == Ok('N')
	texts and booleans and small_area_bytes.len() == table_offset
}

## A module that calls none of the routines gets each unreachable but write_all,
## and no table.
expect {
	made = Printing.runtime({
		first: 10,
		area: 8,
		heap: False,
		frees: True,
		calls: [],
	})
	reached = made.routines.keep_if(|routine| routine.instructions.len() > 1).len()
	reached == 1 and made.area_bytes.len() == table_offset
}

## Every runtime routine has its name, one for one.
expect {
	made = Printing.runtime({
		first: 10,
		area: 8,
		heap: True,
		frees: True,
		calls: [],
	})
	made.routines.len() == Printing.routine_names.len()
}

## A module with a heap gets the free lists' table and the scratch string,
## zeros, past the area, then `slice`'s stop, padded with zeros to 8.
expect {
	made = Printing.runtime({
		first: 10,
		area: 8,
		heap: True,
		frees: True,
		calls: [],
	})
	zeros = Strings.free_lists_bytes + Strings.scratch_bytes
	table = made.area_bytes.drop_first(table_offset)
	cut = Str.to_utf8(Strings.cut_text)
	blank = table.take_first(zeros).all(|byte| byte == 0)
	stop = table.drop_first(zeros).take_first(cut.len()) == cut
	blank and stop and made.area_bytes.len() % 8 == 0
}

## Printing's own routines are `own_routines_count`.
expect own_routines({ own: 0, area: 0 }).len() == Printing.own_routines_count
