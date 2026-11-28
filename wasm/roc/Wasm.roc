## This module writes a WebAssembly module in the binary format of the
## WebAssembly core specification, version 1: the magic and version, then
## each section that has something in it, in the order the specification
## fixes (type, import, function, memory, export, code, data), each its id
## byte, its size in bytes and its contents. A section's contents are a
## vector, a count and then each entry. A name is its UTF-8 bytes after
## their count.
##
## Every count, size and index is an unsigned LEB128, and every integer
## immediate a signed one: seven bits a byte, least significant first, the
## high bit set on every byte but the last. An unsigned number stops when
## no bits are left; a signed one stops when the bits left are all copies
## of the sign, which the last byte's bit 6 carries.
##
## A module is plain data, a `Wasm.Module`, and `Wasm.module_bytes` is its
## file. The imports are functions alone, and a data segment is active in
## memory 0, which is what a module that prints from its memory needs.
## Function indexes count the imports first, so a module's own first
## function is the index after its last import.
##
## A function body and a data segment's offset each end with the `end`
## instruction, which the writer adds, so no expression can lack it.
Wasm :: [].{
	ValueType := [I32, I64, F32, F64]

	## A function's parameters and results, in order.
	FunctionType : { parameters : List(Wasm.ValueType), results : List(Wasm.ValueType) }

	## A function the host supplies as `module_name`.`name`, of the type at
	## `type_index`.
	FunctionImport : {
		module_name : Str,
		name : Str,
		type_index : U64,
	}

	## A memory of at least `min_pages` pages of 64 KiB, with no maximum.
	Memory : { min_pages : U64 }

	## What an export names: a function or a memory, by its index.
	ExportTarget := [Function(U64), Memory(U64)]

	Export : { name : Str, target : Wasm.ExportTarget }

	## A function of the module's own: its type, its locals past its
	## parameters, and its body's instructions.
	Function : {
		type_index : U64,
		locals : List(Wasm.ValueType),
		instructions : List(Wasm.Instruction),
	}

	## Bytes the module's memory 0 holds at `offset` when it starts.
	DataSegment : { offset : I32, bytes : List(U8) }

	Module : {
		types : List(Wasm.FunctionType),
		function_imports : List(Wasm.FunctionImport),
		functions : List(Wasm.Function),
		memories : List(Wasm.Memory),
		exports : List(Wasm.Export),
		data_segments : List(Wasm.DataSegment),
	}

	## The instructions the writer knows, each with its immediate: a
	## constant, a function's index or a local's.
	Instruction := [
		I32Const(I32),
		I64Const(I64),
		I32Add,
		Call(U64),
		LocalGet(U64),
		LocalSet(U64),
		Drop,
		Return,
	]

	## The module's file.
	module_bytes : Wasm.Module -> List(U8)
	module_bytes = |wasm| {
		var $out = [0x00, 'a', 's', 'm', 0x01, 0x00, 0x00, 0x00]
		$out = append_section(
			$out,
			{
				id: type_section_id,
				section_entries: wasm.types,
				append_entry: append_function_type,
			},
		)
		$out = append_section(
			$out,
			{
				id: import_section_id,
				section_entries: wasm.function_imports,
				append_entry: append_import,
			},
		)
		$out = append_section(
			$out,
			{
				id: function_section_id,
				section_entries: wasm.functions,
				append_entry: append_function_type_index,
			},
		)
		$out = append_section(
			$out,
			{
				id: memory_section_id,
				section_entries: wasm.memories,
				append_entry: append_memory,
			},
		)
		$out = append_section(
			$out,
			{
				id: export_section_id,
				section_entries: wasm.exports,
				append_entry: append_export,
			},
		)
		$out = append_section(
			$out,
			{
				id: code_section_id,
				section_entries: wasm.functions,
				append_entry: append_code_entry,
			},
		)
		append_section(
			$out,
			{
				id: data_section_id,
				section_entries: wasm.data_segments,
				append_entry: append_data_segment,
			},
		)
	}

	## Bytes as hex, two lowercase digits a byte and a space between bytes.
	hex_text : List(U8) -> Str
	hex_text = |bytes| {
		var $out = []
		for byte in bytes {
			if !$out.is_empty() {
				$out = $out.append(' ')
			}
			$out = $out.append(hex_digit(byte.div_trunc_by(16))).append(hex_digit(byte.rem_by(16)))
		}
		Str.from_utf8($out) ?? crash "Wasm.hex_text: hex digits are ASCII"
	}

	# A module with nothing in it is the magic and the version alone.
	expect Wasm.hex_text(Wasm.module_bytes(empty_module)) == "00 61 73 6d 01 00 00 00"

	# One function of no parameters and no results, exported as "f", doing
	# nothing: the type, function, export and code sections.
	expect {
		bytes = Wasm.module_bytes({
			..empty_module,
			types: [{ parameters: [], results: [] }],
			functions: [{ type_index: 0, locals: [], instructions: [] }],
			exports: [{ name: "f", target: Function(0) }],
		})
		sections = [
			"00 61 73 6d 01 00 00 00",
			"01 04 01 60 00 00",
			"03 02 01 00",
			"07 05 01 01 66 00 00",
			"0a 04 01 02 00 0b",
		]
		Wasm.hex_text(bytes) == Str.join_with(sections, " ")
	}

	# An import, a memory exported, and a data segment, past the version.
	expect {
		bytes = Wasm.module_bytes({
			..empty_module,
			types: [{ parameters: [I32], results: [I64] }],
			function_imports: [
				{
					module_name: "m",
					name: "g",
					type_index: 0,
				},
			],
			memories: [{ min_pages: 2 }],
			exports: [{ name: "mem", target: Memory(0) }],
			data_segments: [{ offset: 16, bytes: ['o', 'k'] }],
		})
		sections = [
			"01 06 01 60 01 7f 01 7e",
			"02 07 01 01 6d 01 67 00 00",
			"05 03 01 00 02",
			"07 07 01 03 6d 65 6d 02 00",
			"0b 08 01 00 41 10 0b 02 6f 6b",
		]
		Wasm.hex_text(bytes.drop_first(8)) == Str.join_with(sections, " ")
	}

	# Each instruction's bytes: its opcode, then its immediate in LEB128.
	expect instruction_hex(I32Const(0)) == "41 00"
	expect instruction_hex(I32Const(-1)) == "41 7f"
	expect instruction_hex(I32Const(64)) == "41 c0 00"
	expect instruction_hex(I32Const(-2147483648)) == "41 80 80 80 80 78"
	expect instruction_hex(I64Const(-65)) == "42 bf 7f"
	expect instruction_hex(I32Add) == "6a"
	expect instruction_hex(Call(300)) == "10 ac 02"
	expect instruction_hex(LocalGet(1)) == "20 01"
	expect instruction_hex(LocalSet(2)) == "21 02"
	expect instruction_hex(Drop) == "1a"
	expect instruction_hex(Return) == "0f"

	# A code entry: its size, its locals one group each, its body and `end`.
	expect {
		function = {
			type_index: 0,
			locals: [I32, F64],
			instructions: [LocalGet(0), Drop],
		}
		Wasm.hex_text(append_code_entry([], function)) == "09 02 01 7f 01 7c 20 00 1a 0b"
	}

	# A name is its UTF-8 bytes after their count, which is not its letters'.
	expect Wasm.hex_text(append_name([], "é")) == "02 c3 a9"

	# Unsigned LEB128 at the edges of each byte count, the specification's
	# example, and the 64-bit limit.
	expect append_unsigned([], 0) == [0x00]
	expect append_unsigned([], 127) == [0x7F]
	expect append_unsigned([], 128) == [0x80, 0x01]
	expect append_unsigned([], 16383) == [0xFF, 0x7F]
	expect append_unsigned([], 16384) == [0x80, 0x80, 0x01]
	expect append_unsigned([], 624485) == [0xE5, 0x8E, 0x26]
	expect append_unsigned([], 18446744073709551615) == List.repeat(0xFF, 9).append(0x01)
	expect append_unsigned([0xAA], 1) == [0xAA, 0x01]

	# Signed LEB128 at the edges of each byte count, either sign, and the
	# 64-bit limits.
	expect append_signed([], 0) == [0x00]
	expect append_signed([], 63) == [0x3F]
	expect append_signed([], 64) == [0xC0, 0x00]
	expect append_signed([], 127) == [0xFF, 0x00]
	expect append_signed([], 128) == [0x80, 0x01]
	expect append_signed([], -1) == [0x7F]
	expect append_signed([], -64) == [0x40]
	expect append_signed([], -65) == [0xBF, 0x7F]
	expect append_signed([], -128) == [0x80, 0x7F]
	expect append_signed([], -123456) == [0xC0, 0xBB, 0x78]
	expect append_signed([], 9223372036854775807) == List.repeat(0xFF, 9).append(0x00)
	expect append_signed([], -9223372036854775808) == List.repeat(0x80, 9).append(0x7F)
}

type_section_id : U8
type_section_id = 1

import_section_id : U8
import_section_id = 2

function_section_id : U8
function_section_id = 3

memory_section_id : U8
memory_section_id = 5

export_section_id : U8
export_section_id = 7

code_section_id : U8
code_section_id = 10

data_section_id : U8
data_section_id = 11

function_type_form : U8
function_type_form = 0x60

## A memory's limits flag when only the minimum is given.
minimum_only_flag : U8
minimum_only_flag = 0x00

## The flag of a data segment active in memory 0.
active_in_memory_zero : U8
active_in_memory_zero = 0x00

end_opcode : U8
end_opcode = 0x0B

## The bit of a LEB128 byte that says another byte follows.
continuation_bit : U8
continuation_bit = 0x80

## The section `id` holding `section_entries`, each written by
## `append_entry`, appended to `out`; nothing when there are none, as the format
## allows.
append_section : List(U8),
{
	id : U8,
	section_entries : List(entry),
	append_entry : (List(U8), entry -> List(U8)),
} -> List(U8)
append_section = |out, { id, section_entries, append_entry }|
	if section_entries.is_empty() {
		out
	} else {
		var $contents = append_unsigned([], section_entries.len())
		for entry in section_entries {
			$contents = append_entry($contents, entry)
		}
		append_unsigned(out.append(id), $contents.len()).concat($contents)
	}

## `value`'s unsigned LEB128 appended to `out`.
append_unsigned : List(U8), U64 -> List(U8)
append_unsigned = |out, value| {
	var $rest = value
	var $bytes = out
	var $remaining = Bits
	while $remaining == Bits {
		low = $rest.rem_by(128).to_u8_wrap()
		$rest = $rest.div_trunc_by(128)
		if $rest == 0 {
			$bytes = $bytes.append(low)
			$remaining = Done
		} else {
			$bytes = $bytes.append(low + continuation_bit)
		}
	}
	$bytes
}

## `value`'s signed LEB128 appended to `out`, in two's complement.
append_signed : List(U8), I64 -> List(U8)
append_signed = |out, value| {
	var $rest = value
	var $bytes = out
	var $remaining = Bits
	while $remaining == Bits {
		low = $rest.mod_by(128)
		$rest = $rest.div_floor_by(128)
		is_last = ($rest == 0 and low < 64) or ($rest == -1 and low >= 64)
		if is_last {
			$bytes = $bytes.append(low.to_u8_wrap())
			$remaining = Done
		} else {
			$bytes = $bytes.append(low.to_u8_wrap() + continuation_bit)
		}
	}
	$bytes
}

## A vector of value types: its count, then each type's byte.
append_value_types : List(U8), List(Wasm.ValueType) -> List(U8)
append_value_types = |out, value_types| {
	var $bytes = append_unsigned(out, value_types.len())
	for value_type in value_types {
		$bytes = $bytes.append(value_type_byte(value_type))
	}
	$bytes
}

value_type_byte : Wasm.ValueType -> U8
value_type_byte = |value_type|
	match value_type {
		I32 => 0x7F
		I64 => 0x7E
		F32 => 0x7D
		F64 => 0x7C
	}

append_function_type : List(U8), Wasm.FunctionType -> List(U8)
append_function_type = |out, function_type|
	append_value_types(out.append(function_type_form), function_type.parameters)
		|> append_value_types(function_type.results)

## A name: its UTF-8 bytes' count, then the bytes.
append_name : List(U8), Str -> List(U8)
append_name = |out, name| {
	bytes = name.to_utf8()
	append_unsigned(out, bytes.len()).concat(bytes)
}

## A function import: its module's name, its own name, the function kind
## (0x00) and its type's index.
append_import : List(U8), Wasm.FunctionImport -> List(U8)
append_import = |out, function_import| {
	named = append_name(out, function_import.module_name) |> append_name(function_import.name)
	append_unsigned(named.append(0x00), function_import.type_index)
}

## A function section's entry: the function's type's index.
append_function_type_index : List(U8), Wasm.Function -> List(U8)
append_function_type_index = |out, function| append_unsigned(out, function.type_index)

## A memory's limits: the flag that only a minimum follows, then the minimum.
append_memory : List(U8), Wasm.Memory -> List(U8)
append_memory = |out, memory| append_unsigned(out.append(minimum_only_flag), memory.min_pages)

## An export: its name, then its kind's byte and the index.
append_export : List(U8), Wasm.Export -> List(U8)
append_export = |out, export| {
	named = append_name(out, export.name)
	match export.target {
		Function(index) => append_unsigned(named.append(0x00), index)
		Memory(index) => append_unsigned(named.append(0x02), index)
	}
}

## A function's code entry: the size of what follows, its locals (one group
## of one a local, which the format allows), its instructions and `end`.
append_code_entry : List(U8), Wasm.Function -> List(U8)
append_code_entry = |out, function| {
	var $body = append_unsigned([], function.locals.len())
	for local in function.locals {
		$body = append_unsigned($body, 1).append(value_type_byte(local))
	}
	for instruction in function.instructions {
		$body = append_instruction($body, instruction)
	}
	finished = $body.append(end_opcode)
	append_unsigned(out, finished.len()).concat(finished)
}

## An active data segment in memory 0: its flag, its offset as a constant
## expression, then its bytes as a vector.
append_data_segment : List(U8), Wasm.DataSegment -> List(U8)
append_data_segment = |out, segment| {
	flagged = out.append(active_in_memory_zero)
	offset = append_instruction(flagged, I32Const(segment.offset)).append(end_opcode)
	append_unsigned(offset, segment.bytes.len()).concat(segment.bytes)
}

append_instruction : List(U8), Wasm.Instruction -> List(U8)
append_instruction = |out, instruction|
	match instruction {
		I32Const(value) => append_signed(out.append(0x41), value.to_i64())
		I64Const(value) => append_signed(out.append(0x42), value)
		I32Add => out.append(0x6A)
		Call(index) => append_unsigned(out.append(0x10), index)
		LocalGet(index) => append_unsigned(out.append(0x20), index)
		LocalSet(index) => append_unsigned(out.append(0x21), index)
		Drop => out.append(0x1A)
		Return => out.append(0x0F)
	}

## The lowercase hex digit of a nibble, below 16.
hex_digit : U8 -> U8
hex_digit = |nibble|
	if nibble < 10 {
		'0' + nibble
	} else {
		'a' + nibble - 10
	}

## A module with no sections, which the expects extend.
empty_module : Wasm.Module
empty_module = {
	types: [],
	function_imports: [],
	functions: [],
	memories: [],
	exports: [],
	data_segments: [],
}

## One instruction's bytes as hex, for the expects.
instruction_hex : Wasm.Instruction -> Str
instruction_hex = |instruction| Wasm.hex_text(append_instruction([], instruction))
