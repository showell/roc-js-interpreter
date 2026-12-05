## This module is the WebAssembly runtime's reading of a program's
## arguments and of a number from text: `process.argv`, made from WASI's
## `args_sizes_get` and `args_get`, and `Number(s)` of a string. A module
## gets them only when its program uses them (`Uses`), so a module whose
## program uses neither has neither the imports nor the routines, and is
## what it was before this module, byte for byte.
##
## **`process.argv`** is an array of strings made once, by `array`, which the
## program's own code calls first (Lower.roc's `program_module`), so it is
## made before any loop's heap can be handed back (wasm/roc/PassReset.roc),
## and kept in a global of its own; each read of `process.argv` calls
## `array` again, which answers the global. Its items 0 and 1 are both
## WASI's argument 0, the module's path (what wasm/host.mjs and wasmtime
## pass), since the runtime and the script are one file; the program's own
## arguments follow from item 2, as in node. Each argument's bytes are
## copied into a string of StringLayout's layout, its UTF-16 units counted.
##
## **`Number` of a string** (`number`) has js-x86's scoped meaning
## (x86/roc/NumberReading.roc): JavaScript's whitespace (a space, or a tab
## to a carriage return) trimmed from both ends, then empty text is 0, and
## an optional sign and 1 to 15 decimal digits, which a double holds
## exactly, are their number. Any other text stops the program, through
## Printing.roc's trap routine, with `number_text`: without the grammar's
## recognizer, text that is no number (NaN in node) can't be told from a
## valid form not compiled here, so neither is guessed.
import Arrays
import StringLayout
import Strings
import Wasm

Arguments :: [].{

	## What of this module a program uses, read once from its bytecode
	## (Lower.roc's `arguments_uses`): `process.argv`, and `Number`.
	Uses : { arguments : Bool, numbers : Bool }

	## The imports a module adds after Printing.roc's two (functions 2 and
	## 3): WASI's two calls that hand over the arguments, when the program
	## reads `process.argv`.
	## A host function a module imports: its module's name, its own and its
	## type.
	Import : {
		module_name : Str,
		name : Str,
		signature : Wasm.FunctionType,
	}

	argument_imports : Arguments.Uses -> List(Arguments.Import)
	argument_imports = |uses|
		if uses.arguments {
			[sizes_import, values_import]
		} else {
			[]
		}

	## `array()`: `process.argv`, made at the first call and kept in its
	## global, an array boxed in an `i64`.
	array_routine : U64
	array_routine = 0

	## `number(s)`: `Number` of the string `s`, an `f64`, or a stop.
	number_routine : U64
	number_routine = 1

	## The routines' names, in order, for the name section (Names.roc).
	routine_names : List(Str)
	routine_names = ["arguments_array", "number_of_text"]

	## The text `number` stops with.
	number_text : Str
	number_text = "wasm: `Number` of text other than a sign and up to 15 digits is not compiled yet"

	## The routines a module gets after Printing.roc's: both when its program
	## uses either, a routine it can't call being `unreachable` alone, else
	## none. Given what the program uses and where the module puts what they
	## call: Strings.roc's `allocate`, Arrays.roc's `new` and
	## `value_push`, the two imports, the global `array` keeps its array in,
	## Printing.roc's trap routine, and the module's string constants by
	## their texts, `number_text` among them when the program calls `Number`.
	routines : {
		uses : Arguments.Uses,
		allocate : U64,
		new_array : U64,
		value_push : U64,
		sizes_import : U64,
		values_import : U64,
		global : U64,
		trap : U64,
		constants : Dict(Str, U64),
	} -> List(Strings.Routine)
	routines = |places| {
		array = {
			signature: { parameters: [], results: [I64] },
			locals: List.repeat(I32, 9).append(I64),
			instructions: array_instructions({
				allocate: places.allocate,
				new_array: places.new_array,
				value_push: places.value_push,
				sizes_import: places.sizes_import,
				values_import: places.values_import,
				global: places.global,
			}),
		}
		number_signature = { parameters: [I64], results: [F64] }
		number =
			if places.uses.numbers {
				missing = "Arguments.routines: a module that calls `Number` holds its text"
				text_at = places.constants.get(Arguments.number_text) ?? crash missing
				{
					signature: number_signature,
					locals: [I32, I32, I32, I32, I64, I32],
					instructions: number_instructions({ trap: places.trap, text_at }),
				}
			} else {
				{ signature: number_signature, locals: [], instructions: [Unreachable] }
			}
		kept = |routine, wanted|
			if wanted {
				routine
			} else {
				{ ..routine, locals: [], instructions: [Unreachable] }
			}
		if !places.uses.arguments and !places.uses.numbers {
			[]
		} else {
			[kept(array, places.uses.arguments), number]
		}
	}
}

## WASI's `args_sizes_get(count, bytes)`: the arguments' count and their
## bytes', each written at its address.
sizes_import : Arguments.Import
sizes_import = {
	module_name: "wasi_snapshot_preview1",
	name: "args_sizes_get",
	signature: { parameters: [I32, I32], results: [I32] },
}

## WASI's `args_get(pointers, bytes)`: each argument's NUL-ended bytes, and
## its address among the pointers.
values_import : Arguments.Import
values_import = {
	module_name: "wasi_snapshot_preview1",
	name: "args_get",
	signature: { parameters: [I32, I32], results: [I32] },
}

## A 4-byte word at an address on the stack.
word : Wasm.MemoryArgument
word = { align: 2, offset: 0 }

## A byte at an address on the stack.
byte : Wasm.MemoryArgument
byte = { align: 0, offset: 0 }

## `array`'s body. Its locals: 0 the count of arguments, 1 their bytes, 2
## the pointers' block, 3 the bytes' block, 4 the next argument's place, 5
## an argument's address, 6 its length, 7 its UTF-16 units, 8 a string's
## block, 9 the array (an `i64`).
array_instructions : {
	allocate : U64,
	new_array : U64,
	value_push : U64,
	sizes_import : U64,
	values_import : U64,
	global : U64,
} -> List(Wasm.Instruction)
array_instructions = |places| {
	count = 0
	bytes = 1
	pointers = 2
	buffer = 3
	place = 4
	at = 5
	length = 6
	units = 7
	made = 8
	array = 9
	# A WASI call's errno, which is 0 unless the host failed: a trap then.
	checked = [
		I32Eqz,
		I32Eqz,
		If(Empty),
		Unreachable,
		End,
	]
	# The string of the NUL-ended bytes at `at`, its UTF-16 units counted as
	# StringLayout's `code_units` counts them, pushed onto the array.
	pushed = List.join([
		[
			I32Const(0),
			LocalSet(length),
			I32Const(0),
			LocalSet(units),
			Block(Empty),
			Loop(Empty),
			LocalGet(at),
			LocalGet(length),
			I32Add,
			I32Load8U(byte),
			LocalTee(made),
			I32Eqz,
			BrIf(1),
			LocalGet(units),
			LocalGet(made),
			I32Const(0x80),
			I32LtU,
			LocalGet(made),
			I32Const(0xC0),
			I32GeU,
			I32Or,
			I32Add,
			LocalGet(made),
			I32Const(0xF0),
			I32GeU,
			I32Add,
			LocalSet(units),
			LocalGet(length),
			I32Const(1),
			I32Add,
			LocalSet(length),
			Br(0),
			End,
			End,
		],
		Strings.block_size_instructions([LocalGet(length)]),
		[
			Call(places.allocate),
			LocalTee(made),
			LocalGet(length),
			I64ExtendI32U,
			I64Store({ align: 3, offset: StringLayout.bytes_offset }),
			LocalGet(made),
			LocalGet(units),
			I64ExtendI32U,
			I64Store({ align: 3, offset: StringLayout.units_offset }),
			LocalGet(made),
			I32Const(StringLayout.text_offset.to_i32_wrap()),
			I32Add,
			LocalGet(at),
			LocalGet(length),
			MemoryCopy,
			LocalGet(array),
			LocalGet(made),
			I64ExtendI32U,
			I64Const(Strings.tag_bits),
			I64Or,
			Call(places.value_push),
			Drop,
		],
	])
	List.join([
		[
			GlobalGet(places.global),
			I64Eqz,
			I32Eqz,
			If(Empty),
			GlobalGet(places.global),
			Return,
			End,
			# The two counts, in a block of 8 bytes.
			I32Const(8),
			Call(places.allocate),
			LocalTee(pointers),
			LocalGet(pointers),
			I32Const(4),
			I32Add,
			Call(places.sizes_import),
		],
		checked,
		[
			LocalGet(pointers),
			I32Load(word),
			LocalSet(count),
			LocalGet(pointers),
			I32Load({ align: 2, offset: 4 }),
			LocalSet(bytes),
			# The pointers, 4 bytes each, and the bytes with a 0 past them, so
			# a module given no argument at all reads its path as "".
			LocalGet(count),
			I32Const(2),
			I32Shl,
			I32Const(8),
			I32Add,
			Call(places.allocate),
			LocalSet(pointers),
			LocalGet(bytes),
			I32Const(1),
			I32Add,
			Call(places.allocate),
			LocalTee(buffer),
			LocalGet(bytes),
			I32Add,
			I32Const(0),
			I32Store8(byte),
			LocalGet(pointers),
			LocalGet(buffer),
			Call(places.values_import),
		],
		checked,
		Arrays.new_called_instructions({
			count: 0,
			held: Settled(Text),
			new: places.new_array,
		}),
		[
			LocalSet(array),
			LocalGet(buffer),
			LocalGet(bytes),
			I32Add,
			LocalSet(at),
			LocalGet(count),
			If(Empty),
			LocalGet(pointers),
			I32Load(word),
			LocalSet(at),
			End,
		],
		# The path, twice: its string, which `made` still holds, again.
		pushed,
		[
			LocalGet(array),
			LocalGet(made),
			I64ExtendI32U,
			I64Const(Strings.tag_bits),
			I64Or,
			Call(places.value_push),
			Drop,
			# The program's own, from WASI's argument 1.
			I32Const(1),
			LocalSet(place),
			Block(Empty),
			Loop(Empty),
			LocalGet(place),
			LocalGet(count),
			I32GeU,
			BrIf(1),
			LocalGet(pointers),
			LocalGet(place),
			I32Const(2),
			I32Shl,
			I32Add,
			I32Load(word),
			LocalSet(at),
		],
		pushed,
		[
			LocalGet(place),
			I32Const(1),
			I32Add,
			LocalSet(place),
			Br(0),
			End,
			End,
			LocalGet(array),
			GlobalSet(places.global),
			LocalGet(array),
		],
	])
}

## The statements that leave 1 when the byte in local `at_byte` is
## JavaScript's whitespace in ASCII (a space, or a tab to a carriage
## return), else 0.
whitespace_test_instructions : U64 -> List(Wasm.Instruction)
whitespace_test_instructions = |at_byte| [
	LocalGet(at_byte),
	I32Const(32),
	I32Eq,
	LocalGet(at_byte),
	I32Const(9),
	I32Sub,
	I32Const(5),
	I32LtU,
	I32Or,
]

## `number`'s body. Its locals past the string (local 0): 1 the next byte's
## address, 2 the end's, 3 whether a minus led, 4 the digits read, 5 the
## value so far (an `i64`), 6 a byte.
number_instructions : { trap : U64, text_at : U64 } -> List(Wasm.Instruction)
number_instructions = |places| {
	at = 1
	end = 2
	negative = 3
	digits = 4
	value = 5
	read = 6
	message = places.text_at + StringLayout.text_offset
	stop = [
		I32Const(message.to_i32_wrap()),
		I32Const(Arguments.number_text.count_utf8_bytes().to_i32_wrap()),
		F64Const(0.0),
		I32Const(0),
		I32Const(0),
		I32Const(0),
		Call(places.trap),
		Unreachable,
	]
	List.join([
		[
			LocalGet(0),
			I32WrapI64,
			LocalTee(at),
			LocalGet(at),
			I32Load(word),
			I32Add,
			I32Const(StringLayout.text_offset.to_i32_wrap()),
			I32Add,
			LocalSet(end),
			LocalGet(at),
			I32Const(StringLayout.text_offset.to_i32_wrap()),
			I32Add,
			LocalSet(at),
			# The whitespace before.
			Block(Empty),
			Loop(Empty),
			LocalGet(at),
			LocalGet(end),
			I32GeU,
			BrIf(1),
			LocalGet(at),
			I32Load8U(byte),
			LocalSet(read),
		],
		whitespace_test_instructions(read),
		[
			I32Eqz,
			BrIf(1),
			LocalGet(at),
			I32Const(1),
			I32Add,
			LocalSet(at),
			Br(0),
			End,
			End,
			# The whitespace after.
			Block(Empty),
			Loop(Empty),
			LocalGet(end),
			LocalGet(at),
			I32LeU,
			BrIf(1),
			LocalGet(end),
			I32Const(1),
			I32Sub,
			I32Load8U(byte),
			LocalSet(read),
		],
		whitespace_test_instructions(read),
		[
			I32Eqz,
			BrIf(1),
			LocalGet(end),
			I32Const(1),
			I32Sub,
			LocalSet(end),
			Br(0),
			End,
			End,
			# Empty text is 0.
			LocalGet(at),
			LocalGet(end),
			I32Eq,
			If(Empty),
			F64Const(0.0),
			Return,
			End,
			# A sign.
			LocalGet(at),
			I32Load8U(byte),
			LocalTee(read),
			I32Const('-'),
			I32Eq,
			LocalTee(negative),
			LocalGet(read),
			I32Const('+'),
			I32Eq,
			I32Or,
			If(Empty),
			LocalGet(at),
			I32Const(1),
			I32Add,
			LocalSet(at),
			End,
			LocalGet(at),
			LocalGet(end),
			I32Eq,
			If(Empty),
		],
		stop,
		[
			End,
			# The digits, at most 15.
			Block(Empty),
			Loop(Empty),
			LocalGet(at),
			LocalGet(end),
			I32GeU,
			BrIf(1),
			LocalGet(at),
			I32Load8U(byte),
			I32Const('0'),
			I32Sub,
			LocalTee(read),
			I32Const(9),
			I32GtU,
			LocalGet(digits),
			I32Const(15),
			I32GeU,
			I32Or,
			If(Empty),
		],
		stop,
		[
			End,
			LocalGet(value),
			I64Const(10),
			I64Mul,
			LocalGet(read),
			I64ExtendI32U,
			I64Add,
			LocalSet(value),
			LocalGet(digits),
			I32Const(1),
			I32Add,
			LocalSet(digits),
			LocalGet(at),
			I32Const(1),
			I32Add,
			LocalSet(at),
			Br(0),
			End,
			End,
			# A minus's -1 makes "-0" -0, as node has it.
			LocalGet(value),
			F64ConvertI64S,
			F64Const(-1.0),
			F64Const(1.0),
			LocalGet(negative),
			Select,
			F64Mul,
		],
	])
}
