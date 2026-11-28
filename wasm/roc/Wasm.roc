## This module writes a WebAssembly module in the binary format of the
## WebAssembly core specification, version 1: the magic and version, then
## each section that has something in it, in the order the specification
## fixes (type, import, function, memory, export, code, data), each its id
## byte, its size in bytes and its contents. A section's contents are a
## vector, a count and then each item; every count, size and index is
## unsigned LEB128 (Leb128.roc), and a name is its UTF-8 bytes after their
## count.
##
## A module is plain data, a `Wasm.Module`, and `Wasm.module_bytes` is its
## file. The imports are functions alone, and a data segment is active in
## memory 0, which is what a module that prints from its memory needs.
## Function indexes count the imports first, so a module's own first
## function is the index after its last import.
##
## A function body and a data segment's offset each end with the `end`
## instruction, which the writer adds, so no expression can lack it.
import Leb128

Wasm :: [].{
	ValueType := [I32, I64, F32, F64]

	## A function's parameters and results, in order.
	FunctionType : { params : List(Wasm.ValueType), results : List(Wasm.ValueType) }

	## A function the host supplies as `module_name`.`name`, of the type at
	## `type_index`.
	FunctionImport : { module_name : Str, name : Str, type_index : U64 }

	## A memory of at least `min_pages` pages of 64 KiB, with no maximum.
	Memory : { min_pages : U64 }

	## What an export names: a function or a memory, by its index.
	ExportTarget := [Function(U64), Memory(U64)]

	Export : { name : Str, target : Wasm.ExportTarget }

	## A function of the module's own: its type, its locals past its
	## parameters, and its body.
	Function : {
		type_index : U64,
		locals : List(Wasm.ValueType),
		body : List(Wasm.Instruction),
	}

	## Bytes the module's memory 0 holds at `offset` when it starts.
	DataSegment : { offset : I32, bytes : List(U8) }

	Module : {
		types : List(Wasm.FunctionType),
		function_imports : List(Wasm.FunctionImport),
		functions : List(Wasm.Function),
		memories : List(Wasm.Memory),
		exports : List(Wasm.Export),
		data : List(Wasm.DataSegment),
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
				items: wasm.types,
				append_item: append_function_type,
			},
		)
		$out = append_section(
			$out,
			{
				id: import_section_id,
				items: wasm.function_imports,
				append_item: append_import,
			},
		)
		$out = append_section(
			$out,
			{
				id: function_section_id,
				items: wasm.functions,
				append_item: |out, function| Leb128.append_unsigned(out, function.type_index),
			},
		)
		$out = append_section(
			$out,
			{
				id: memory_section_id,
				items: wasm.memories,
				append_item: |out, memory| Leb128.append_unsigned(out.append(no_maximum), memory.min_pages),
			},
		)
		$out = append_section($out, { id: export_section_id, items: wasm.exports, append_item: append_export })
		$out = append_section($out, { id: code_section_id, items: wasm.functions, append_item: append_code_entry })
		append_section($out, { id: data_section_id, items: wasm.data, append_item: append_data_segment })
	}

	## Bytes as hex, two lowercase digits a byte and a space between bytes.
	hex_text : List(U8) -> Str
	hex_text = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		var $out = []
		for byte in bytes {
			if !$out.is_empty() {
				$out = $out.append(' ')
			}
			high = digits.get(byte.div_trunc_by(16).to_u64()) ?? crash "Wasm.hex_text: a nibble < 16"
			low = digits.get(byte.rem_by(16).to_u64()) ?? crash "Wasm.hex_text: a nibble < 16"
			$out = $out.append(high).append(low)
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
			types: [{ params: [], results: [] }],
			functions: [{ type_index: 0, locals: [], body: [] }],
			exports: [{ name: "f", target: Function(0) }],
		})
		Wasm.hex_text(bytes) == "00 61 73 6d 01 00 00 00 01 04 01 60 00 00 03 02 01 00 07 05 01 01 66 00 00 0a 04 01 02 00 0b"
	}

	# An import, a memory exported, and a data segment, past the version.
	expect {
		bytes = Wasm.module_bytes({
			..empty_module,
			types: [{ params: [I32], results: [I64] }],
			function_imports: [{ module_name: "m", name: "g", type_index: 0 }],
			memories: [{ min_pages: 2 }],
			exports: [{ name: "mem", target: Memory(0) }],
			data: [{ offset: 16, bytes: ['o', 'k'] }],
		})
		Wasm.hex_text(bytes.drop_first(8)) == "01 06 01 60 01 7f 01 7e 02 07 01 01 6d 01 67 00 00 05 03 01 00 02 07 07 01 03 6d 65 6d 02 00 0b 08 01 00 41 10 0b 02 6f 6b"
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
		entry = append_code_entry([], { type_index: 0, locals: [I32, F64], body: [LocalGet(0), Drop] })
		Wasm.hex_text(entry) == "09 02 01 7f 01 7c 20 00 1a 0b"
	}

	# A name is its UTF-8 bytes after their count, which is not its letters'.
	expect Wasm.hex_text(append_name([], "é")) == "02 c3 a9"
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
no_maximum : U8
no_maximum = 0x00

## The flag of a data segment active in memory 0.
active_in_memory_zero : U8
active_in_memory_zero = 0x00

end_opcode : U8
end_opcode = 0x0B

## The section `id` holding `items`, each written by `append_item`, appended
## to `out`; nothing when there are no items, as the format allows.
append_section : List(U8), { id : U8, items : List(item), append_item : (List(U8), item -> List(U8)) } -> List(U8)
append_section = |out, { id, items, append_item }|
	if items.is_empty() {
		out
	} else {
		var $contents = Leb128.append_unsigned([], items.len())
		for item in items {
			$contents = append_item($contents, item)
		}
		Leb128.append_unsigned(out.append(id), $contents.len()).concat($contents)
	}

## A vector of value types: its count, then each type's byte.
append_value_types : List(U8), List(Wasm.ValueType) -> List(U8)
append_value_types = |out, value_types| {
	var $bytes = Leb128.append_unsigned(out, value_types.len())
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
	append_value_types(out.append(function_type_form), function_type.params)
		|> append_value_types(function_type.results)

## A name: its UTF-8 bytes' count, then the bytes.
append_name : List(U8), Str -> List(U8)
append_name = |out, name| {
	bytes = name.to_utf8()
	Leb128.append_unsigned(out, bytes.len()).concat(bytes)
}

## A function import: its module's name, its own name, the function kind
## (0x00) and its type's index.
append_import : List(U8), Wasm.FunctionImport -> List(U8)
append_import = |out, function_import| {
	named = append_name(out, function_import.module_name) |> append_name(function_import.name)
	Leb128.append_unsigned(named.append(0x00), function_import.type_index)
}

## An export: its name, then its kind's byte and the index.
append_export : List(U8), Wasm.Export -> List(U8)
append_export = |out, export| {
	named = append_name(out, export.name)
	match export.target {
		Function(index) => Leb128.append_unsigned(named.append(0x00), index)
		Memory(index) => Leb128.append_unsigned(named.append(0x02), index)
	}
}

## A function's code entry: the size of what follows, its locals (one group
## of one a local, which the format allows), its body and `end`.
append_code_entry : List(U8), Wasm.Function -> List(U8)
append_code_entry = |out, function| {
	var $body = Leb128.append_unsigned([], function.locals.len())
	for local in function.locals {
		$body = Leb128.append_unsigned($body, 1).append(value_type_byte(local))
	}
	for instruction in function.body {
		$body = append_instruction($body, instruction)
	}
	finished = $body.append(end_opcode)
	Leb128.append_unsigned(out, finished.len()).concat(finished)
}

## An active data segment in memory 0: its flag, its offset as a constant
## expression, then its bytes as a vector.
append_data_segment : List(U8), Wasm.DataSegment -> List(U8)
append_data_segment = |out, segment| {
	offset = append_instruction(out.append(active_in_memory_zero), I32Const(segment.offset)).append(end_opcode)
	Leb128.append_unsigned(offset, segment.bytes.len()).concat(segment.bytes)
}

append_instruction : List(U8), Wasm.Instruction -> List(U8)
append_instruction = |out, instruction|
	match instruction {
		I32Const(value) => Leb128.append_signed(out.append(0x41), value.to_i64())
		I64Const(value) => Leb128.append_signed(out.append(0x42), value)
		I32Add => out.append(0x6A)
		Call(index) => Leb128.append_unsigned(out.append(0x10), index)
		LocalGet(index) => Leb128.append_unsigned(out.append(0x20), index)
		LocalSet(index) => Leb128.append_unsigned(out.append(0x21), index)
		Drop => out.append(0x1A)
		Return => out.append(0x0F)
	}

## A module with no sections, which the expects extend.
empty_module : Wasm.Module
empty_module = {
	types: [],
	function_imports: [],
	functions: [],
	memories: [],
	exports: [],
	data: [],
}

## One instruction's bytes as hex, for the expects.
instruction_hex : Wasm.Instruction -> Str
instruction_hex = |instruction| Wasm.hex_text(append_instruction([], instruction))
