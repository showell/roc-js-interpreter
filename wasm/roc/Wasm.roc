## This module writes a WebAssembly module in the binary format of the
## WebAssembly core specification: the magic and version 1, then each
## section that has something in it, in the order the specification fixes
## (type, import, function, table, memory, global, export, element, code,
## data), each its id byte, its size in bytes and its contents. A section's
## contents are a vector, a count and then each entry. A name is its UTF-8
## bytes after their count.
##
## Every count, size and index is an unsigned LEB128, and every integer
## immediate a signed one: seven bits a byte, least significant first, the
## high bit set on every byte but the last. An unsigned number stops when
## no bits are left; a signed one stops when the bits left are all copies
## of the sign, which the last byte's bit 6 carries. An `f64.const`'s
## immediate is its double's eight bytes, least significant first.
##
## A module is plain data, a `Wasm.Module`, and `Wasm.module_bytes` is its
## file. The imports are functions alone, a table holds functions, a data
## segment is active in memory 0 and an element segment in table 0, which
## is what a module that prints from its memory and calls through a table
## needs. Function indexes count the imports first, so a module's own first
## function is the index after its last import.
##
## A function body, a global's initial value and a segment's offset each
## end with the `end` instruction, which the writer adds, so no expression
## can lack it. The `end` that closes a `block`, `loop` or `if` inside a
## body is the instruction `End`, the caller's.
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

	## A table of function references of at least `min_size` entries, with
	## no maximum.
	Table : { min_size : U64 }

	## A memory of at least `min_pages` pages of 64 KiB, with no maximum.
	Memory : { min_pages : U64 }

	Mutability := [Constant, Mutable]

	## A global of the module's own: its type, whether `global.set` may
	## change it, and its initial value, a constant instruction.
	Global : {
		value_type : Wasm.ValueType,
		mutability : Wasm.Mutability,
		init : Wasm.Instruction,
	}

	## What an export names: a function, a memory or a global, by its index.
	ExportTarget := [
		Function(U64),
		Memory(U64),
		Global(U64),
	]

	Export : { name : Str, target : Wasm.ExportTarget }

	## Function indexes table 0 holds from `offset` when the module starts.
	ElementSegment : { offset : I32, functions : List(U64) }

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
		tables : List(Wasm.Table),
		memories : List(Wasm.Memory),
		globals : List(Wasm.Global),
		exports : List(Wasm.Export),
		element_segments : List(Wasm.ElementSegment),
		data_segments : List(Wasm.DataSegment),
		# The name section's function names, for a profiler: each function's
		# index and its name. None, no name section.
		function_names : List({ index : U64, name : Str }),
	}

	## What a `block`, `loop` or `if` takes and leaves: nothing, one value,
	## or the parameters and results of the type at an index.
	BlockType := [Empty, Value(Wasm.ValueType), TypeIndex(U64)]

	## A load's or store's immediate: the alignment as a power of two (3
	## for eight bytes) and the offset added to the address.
	MemoryArgument : { align : U64, offset : U64 }

	## A `BrTable`'s branches: the label for each index, and the label for
	## an index past them.
	BranchTable : { labels : List(U64), default : U64 }

	## The instructions the writer knows, each with its immediate. A label
	## is the depth of the enclosing `block`, `loop` or `if` it names, 0 the
	## innermost.
	##
	## The truncations from `f64` to an integer come two ways: `I32TruncF64S`
	## and its kin trap on NaN and on a double out of the integer's range,
	## and the `TruncSat` forms (WebAssembly 2.0's non-trapping conversions,
	## which node runs) saturate instead, NaN to 0. js-x86's ToInt32 relies
	## on `cvttsd2si`'s -2^63 for those cases (wasm/SPLIT.md, "NaN-boxing"),
	## which neither form gives, so a wasm lowering tests before it converts
	## and wants the form that cannot trap.
	Instruction := [
		# Control.
		Unreachable,
		Nop,
		Block(Wasm.BlockType),
		Loop(Wasm.BlockType),
		If(Wasm.BlockType),
		Else,
		End,
		Br(U64),
		BrIf(U64),
		BrTable(Wasm.BranchTable),
		Return,
		Call(U64),
		# The function type's index; the table is table 0.
		CallIndirect(U64),
		# Parametric.
		Drop,
		Select,
		# Variables, by index.
		LocalGet(U64),
		LocalSet(U64),
		LocalTee(U64),
		GlobalGet(U64),
		GlobalSet(U64),
		# Memory 0.
		I32Load(Wasm.MemoryArgument),
		I64Load(Wasm.MemoryArgument),
		F64Load(Wasm.MemoryArgument),
		I32Load8U(Wasm.MemoryArgument),
		I32Store(Wasm.MemoryArgument),
		I64Store(Wasm.MemoryArgument),
		F64Store(Wasm.MemoryArgument),
		I32Store8(Wasm.MemoryArgument),
		MemorySize,
		MemoryGrow,
		# `memory.copy` (bulk memory, which node runs): the destination, the
		# source and the count of bytes, on the stack in that order.
		MemoryCopy,
		# Constants.
		I32Const(I32),
		I64Const(I64),
		F64Const(F64),
		# i32 tests and comparisons.
		I32Eqz,
		I32Eq,
		I32Ne,
		I32LtS,
		I32LtU,
		I32GtS,
		I32GtU,
		I32LeS,
		I32LeU,
		I32GeS,
		I32GeU,
		# i64 tests and comparisons.
		I64Eqz,
		I64Eq,
		I64Ne,
		I64LtS,
		I64LtU,
		I64GtS,
		I64GtU,
		I64LeS,
		I64LeU,
		I64GeS,
		I64GeU,
		# f64 comparisons.
		F64Eq,
		F64Ne,
		F64Lt,
		F64Gt,
		F64Le,
		F64Ge,
		# i32 arithmetic and bits.
		I32Clz,
		I32Ctz,
		I32Popcnt,
		I32Add,
		I32Sub,
		I32Mul,
		I32DivS,
		I32DivU,
		I32RemS,
		I32RemU,
		I32And,
		I32Or,
		I32Xor,
		I32Shl,
		I32ShrS,
		I32ShrU,
		I32Rotl,
		I32Rotr,
		# i64 arithmetic and bits.
		I64Clz,
		I64Ctz,
		I64Popcnt,
		I64Add,
		I64Sub,
		I64Mul,
		I64DivS,
		I64DivU,
		I64RemS,
		I64RemU,
		I64And,
		I64Or,
		I64Xor,
		I64Shl,
		I64ShrS,
		I64ShrU,
		I64Rotl,
		I64Rotr,
		# f64 arithmetic; f64 has no remainder.
		F64Abs,
		F64Neg,
		F64Ceil,
		F64Floor,
		F64Trunc,
		F64Nearest,
		F64Sqrt,
		F64Add,
		F64Sub,
		F64Mul,
		F64Div,
		F64Min,
		F64Max,
		F64Copysign,
		# Conversions between i32, i64 and f64.
		I32WrapI64,
		I32TruncF64S,
		I32TruncF64U,
		I64ExtendI32S,
		I64ExtendI32U,
		I64TruncF64S,
		I64TruncF64U,
		F64ConvertI32S,
		F64ConvertI32U,
		F64ConvertI64S,
		F64ConvertI64U,
		I64ReinterpretF64,
		F64ReinterpretI64,
		# f64 to f32 and back, IEEE's rounding to nearest, ties to even
		# (JavaScript's `Math.fround` is the two in turn).
		F32DemoteF64,
		F64PromoteF32,
		# The saturating truncations.
		I32TruncSatF64S,
		I32TruncSatF64U,
		I64TruncSatF64S,
		I64TruncSatF64U,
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
				id: table_section_id,
				section_entries: wasm.tables,
				append_entry: append_table,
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
				id: global_section_id,
				section_entries: wasm.globals,
				append_entry: append_global,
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
				id: element_section_id,
				section_entries: wasm.element_segments,
				append_entry: append_element_segment,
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
		$out = append_section(
			$out,
			{
				id: data_section_id,
				section_entries: wasm.data_segments,
				append_entry: append_data_segment,
			},
		)
		append_names($out, wasm.function_names)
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

	# A call through a table, past the version: function 0 answers 7, and
	# function 1 calls table 0's entry 0, which the element segment makes
	# function 0. The table section comes before the element section, and
	# the element section before the code.
	expect {
		bytes = Wasm.module_bytes({
			..empty_module,
			types: [{ parameters: [], results: [I32] }],
			functions: [
				{
					type_index: 0,
					locals: [],
					instructions: [I32Const(7)],
				},
				{
					type_index: 0,
					locals: [],
					instructions: [I32Const(0), CallIndirect(0)],
				},
			],
			tables: [{ min_size: 1 }],
			element_segments: [{ offset: 0, functions: [0] }],
		})
		sections = [
			"01 05 01 60 00 01 7f",
			"03 03 02 00 00",
			"04 04 01 70 00 01",
			"09 07 01 00 41 00 0b 01 00",
			"0a 0e 02 04 00 41 07 0b 07 00 41 00 11 00 00 0b",
		]
		Wasm.hex_text(bytes.drop_first(8)) == Str.join_with(sections, " ")
	}

	# Two globals past the version: a mutable i64 starting at -1, and a
	# constant f64 of 1.5, whose bits are 0x3FF8000000000000.
	expect {
		bytes = Wasm.module_bytes({
			..empty_module,
			globals: [
				{
					value_type: I64,
					mutability: Mutable,
					init: I64Const(-1),
				},
				{
					value_type: F64,
					mutability: Constant,
					init: F64Const(1.5),
				},
			],
		})
		entries = ["06 12 02", "7e 01 42 7f 0b", "7c 00 44 00 00 00 00 00 00 f8 3f 0b"]
		Wasm.hex_text(bytes.drop_first(8)) == Str.join_with(entries, " ")
	}

	# A body with a block, a loop and an if, each closed by `End`: a count
	# down of local 0 from 3, then local 1 set to 1 if it reached 0. The
	# writer's own `end` closes the body after the caller's.
	expect {
		function = {
			type_index: 0,
			locals: [I32, I32],
			instructions: [
				I32Const(3),
				LocalSet(0),
				Block(Empty),
				Loop(Empty),
				LocalGet(0),
				I32Eqz,
				BrIf(1),
				LocalGet(0),
				I32Const(1),
				I32Sub,
				LocalSet(0),
				Br(0),
				End,
				End,
				LocalGet(0),
				I32Eqz,
				If(Empty),
				I32Const(1),
				LocalSet(1),
				End,
			],
		}
		body = [
			"02 01 7f 01 7f",
			"41 03 21 00",
			"02 40 03 40 20 00 45 0d 01 20 00 41 01 6b 21 00 0c 00 0b 0b",
			"20 00 45 04 40 41 01 21 01 0b 0b",
		]
		Wasm.hex_text(append_code_entry([], function)) == "28 ${Str.join_with(body, " ")}"
	}

	# Each instruction's bytes: its opcode, then its immediate, from the
	# specification's section 5.4. Control, 5.4.1.
	expect instruction_hex(Unreachable) == "00"
	expect instruction_hex(Nop) == "01"
	expect instruction_hex(Block(Empty)) == "02 40"
	expect instruction_hex(Loop(Value(F64))) == "03 7c"
	expect instruction_hex(If(Value(I32))) == "04 7f"
	# A type index as a block type is a signed 33-bit LEB128, so 64 takes two bytes.
	expect instruction_hex(Block(TypeIndex(3))) == "02 03"
	expect instruction_hex(Block(TypeIndex(64))) == "02 c0 00"
	expect instruction_hex(Else) == "05"
	expect instruction_hex(End) == "0b"
	expect instruction_hex(Br(0)) == "0c 00"
	expect instruction_hex(BrIf(2)) == "0d 02"
	expect instruction_hex(BrTable({ labels: [0, 2], default: 1 })) == "0e 02 00 02 01"
	expect instruction_hex(BrTable({ labels: [], default: 0 })) == "0e 00 00"
	expect instruction_hex(Return) == "0f"
	expect instruction_hex(Call(300)) == "10 ac 02"
	expect instruction_hex(CallIndirect(5)) == "11 05 00"

	# Parametric, 5.4.2.
	expect instruction_hex(Drop) == "1a"
	expect instruction_hex(Select) == "1b"

	# Variables, 5.4.3.
	expect instruction_hex(LocalGet(1)) == "20 01"
	expect instruction_hex(LocalSet(2)) == "21 02"
	expect instruction_hex(LocalTee(3)) == "22 03"
	expect instruction_hex(GlobalGet(0)) == "23 00"
	expect instruction_hex(GlobalSet(129)) == "24 81 01"

	# Memory, 5.4.6: the alignment's exponent, then the offset.
	expect instruction_hex(I32Load({ align: 2, offset: 200 })) == "28 02 c8 01"
	expect instruction_hex(I64Load({ align: 3, offset: 8 })) == "29 03 08"
	expect instruction_hex(F64Load({ align: 3, offset: 0 })) == "2b 03 00"
	expect instruction_hex(I32Load8U({ align: 0, offset: 1 })) == "2d 00 01"
	expect instruction_hex(I32Store({ align: 2, offset: 4 })) == "36 02 04"
	expect instruction_hex(I64Store({ align: 3, offset: 16 })) == "37 03 10"
	expect instruction_hex(F64Store({ align: 3, offset: 24 })) == "39 03 18"
	expect instruction_hex(I32Store8({ align: 0, offset: 0 })) == "3a 00 00"
	expect instruction_hex(MemorySize) == "3f 00"
	expect instruction_hex(MemoryGrow) == "40 00"

	# Constants, 5.4.7: integers in signed LEB128, a double's bits least
	# significant byte first (0.1 is 0x3FB999999999999A).
	expect instruction_hex(I32Const(0)) == "41 00"
	expect instruction_hex(I32Const(-1)) == "41 7f"
	expect instruction_hex(I32Const(64)) == "41 c0 00"
	expect instruction_hex(I32Const(-2147483648)) == "41 80 80 80 80 78"
	expect instruction_hex(I64Const(-65)) == "42 bf 7f"
	expect instruction_hex(F64Const(1.0)) == "44 00 00 00 00 00 00 f0 3f"
	expect instruction_hex(F64Const(0.1)) == "44 9a 99 99 99 99 99 b9 3f"
	expect instruction_hex(F64Const(-2.0)) == "44 00 00 00 00 00 00 00 c0"

	# Numeric, 5.4.7: one opcode each, no immediate.
	expect instruction_hex(I32Eqz) == "45"
	expect instruction_hex(I32Eq) == "46"
	expect instruction_hex(I32Ne) == "47"
	expect instruction_hex(I32LtS) == "48"
	expect instruction_hex(I32LtU) == "49"
	expect instruction_hex(I32GtS) == "4a"
	expect instruction_hex(I32GtU) == "4b"
	expect instruction_hex(I32LeS) == "4c"
	expect instruction_hex(I32LeU) == "4d"
	expect instruction_hex(I32GeS) == "4e"
	expect instruction_hex(I32GeU) == "4f"
	expect instruction_hex(I64Eqz) == "50"
	expect instruction_hex(I64Eq) == "51"
	expect instruction_hex(I64Ne) == "52"
	expect instruction_hex(I64LtS) == "53"
	expect instruction_hex(I64LtU) == "54"
	expect instruction_hex(I64GtS) == "55"
	expect instruction_hex(I64GtU) == "56"
	expect instruction_hex(I64LeS) == "57"
	expect instruction_hex(I64LeU) == "58"
	expect instruction_hex(I64GeS) == "59"
	expect instruction_hex(I64GeU) == "5a"
	expect instruction_hex(F64Eq) == "61"
	expect instruction_hex(F64Ne) == "62"
	expect instruction_hex(F64Lt) == "63"
	expect instruction_hex(F64Gt) == "64"
	expect instruction_hex(F64Le) == "65"
	expect instruction_hex(F64Ge) == "66"
	expect instruction_hex(I32Clz) == "67"
	expect instruction_hex(I32Ctz) == "68"
	expect instruction_hex(I32Popcnt) == "69"
	expect instruction_hex(I32Add) == "6a"
	expect instruction_hex(I32Sub) == "6b"
	expect instruction_hex(I32Mul) == "6c"
	expect instruction_hex(I32DivS) == "6d"
	expect instruction_hex(I32DivU) == "6e"
	expect instruction_hex(I32RemS) == "6f"
	expect instruction_hex(I32RemU) == "70"
	expect instruction_hex(I32And) == "71"
	expect instruction_hex(I32Or) == "72"
	expect instruction_hex(I32Xor) == "73"
	expect instruction_hex(I32Shl) == "74"
	expect instruction_hex(I32ShrS) == "75"
	expect instruction_hex(I32ShrU) == "76"
	expect instruction_hex(I32Rotl) == "77"
	expect instruction_hex(I32Rotr) == "78"
	expect instruction_hex(I64Clz) == "79"
	expect instruction_hex(I64Ctz) == "7a"
	expect instruction_hex(I64Popcnt) == "7b"
	expect instruction_hex(I64Add) == "7c"
	expect instruction_hex(I64Sub) == "7d"
	expect instruction_hex(I64Mul) == "7e"
	expect instruction_hex(I64DivS) == "7f"
	expect instruction_hex(I64DivU) == "80"
	expect instruction_hex(I64RemS) == "81"
	expect instruction_hex(I64RemU) == "82"
	expect instruction_hex(I64And) == "83"
	expect instruction_hex(I64Or) == "84"
	expect instruction_hex(I64Xor) == "85"
	expect instruction_hex(I64Shl) == "86"
	expect instruction_hex(I64ShrS) == "87"
	expect instruction_hex(I64ShrU) == "88"
	expect instruction_hex(I64Rotl) == "89"
	expect instruction_hex(I64Rotr) == "8a"
	expect instruction_hex(F64Abs) == "99"
	expect instruction_hex(F64Neg) == "9a"
	expect instruction_hex(F64Ceil) == "9b"
	expect instruction_hex(F64Floor) == "9c"
	expect instruction_hex(F64Trunc) == "9d"
	expect instruction_hex(F64Nearest) == "9e"
	expect instruction_hex(F64Sqrt) == "9f"
	expect instruction_hex(F64Add) == "a0"
	expect instruction_hex(F64Sub) == "a1"
	expect instruction_hex(F64Mul) == "a2"
	expect instruction_hex(F64Div) == "a3"
	expect instruction_hex(F64Min) == "a4"
	expect instruction_hex(F64Max) == "a5"
	expect instruction_hex(F64Copysign) == "a6"
	expect instruction_hex(I32WrapI64) == "a7"
	expect instruction_hex(I32TruncF64S) == "aa"
	expect instruction_hex(I32TruncF64U) == "ab"
	expect instruction_hex(I64ExtendI32S) == "ac"
	expect instruction_hex(I64ExtendI32U) == "ad"
	expect instruction_hex(I64TruncF64S) == "b0"
	expect instruction_hex(I64TruncF64U) == "b1"
	expect instruction_hex(F64ConvertI32S) == "b7"
	expect instruction_hex(F64ConvertI32U) == "b8"
	expect instruction_hex(F64ConvertI64S) == "b9"
	expect instruction_hex(F64ConvertI64U) == "ba"
	expect instruction_hex(I64ReinterpretF64) == "bd"
	expect instruction_hex(F64ReinterpretI64) == "bf"
	expect instruction_hex(F32DemoteF64) == "b6"
	expect instruction_hex(F64PromoteF32) == "bb"

	# The saturating truncations: the prefix 0xFC, then the operation's
	# number as an unsigned LEB128.
	expect instruction_hex(I32TruncSatF64S) == "fc 02"
	expect instruction_hex(I32TruncSatF64U) == "fc 03"
	expect instruction_hex(I64TruncSatF64S) == "fc 06"
	expect instruction_hex(I64TruncSatF64U) == "fc 07"

	# `memory.copy` is the prefix's operation 10, then the two memories'
	# indexes, both memory 0.
	expect instruction_hex(MemoryCopy) == "fc 0a 00 00"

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

table_section_id : U8
table_section_id = 4

memory_section_id : U8
memory_section_id = 5

global_section_id : U8
global_section_id = 6

export_section_id : U8
export_section_id = 7

element_section_id : U8
element_section_id = 9

code_section_id : U8
code_section_id = 10

data_section_id : U8
data_section_id = 11

function_type_form : U8
function_type_form = 0x60

## The reference type of a table of functions.
function_reference_type : U8
function_reference_type = 0x70

## The block type of a block that takes and leaves nothing.
empty_block_type : U8
empty_block_type = 0x40

## A memory's or table's limits flag when only the minimum is given.
minimum_only_flag : U8
minimum_only_flag = 0x00

## The flag of a data segment active in memory 0, and of an element
## segment active in table 0 holding function indexes.
active_in_index_zero : U8
active_in_index_zero = 0x00

## The prefix byte of the saturating truncations, and of other
## instructions added after version 1.0 of the specification.
extension_prefix : U8
extension_prefix = 0xFC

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

## The custom section `name` with its function names' subsection (1), each
## function's index and its name; nothing when there are none. Engines
## read it for a stack's and a profile's names alone.
append_names : List(U8), List({ index : U64, name : Str }) -> List(U8)
append_names = |out, names|
	if names.is_empty() {
		out
	} else {
		var $map = append_unsigned([], names.len())
		for { index, name } in names {
			$map = append_name(append_unsigned($map, index), name)
		}
		subsection = append_unsigned([1], $map.len()).concat($map)
		contents = append_name([], "name").concat(subsection)
		append_unsigned(out.append(0), contents.len()).concat(contents)
	}

## A name section of one function's name, after the module's other sections.
expect Wasm.hex_text(append_names([], [{ index: 2, name: "f" }])) == "00 0b 04 6e 61 6d 65 01 04 01 02 01 66"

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

## A double's eight bytes, least significant first, appended to `out`.
append_double : List(U8), F64 -> List(U8)
append_double = |out, value| {
	var $rest = value.to_bits()
	var $bytes = out
	for _ in List.repeat({}, 8) {
		$bytes = $bytes.append($rest.rem_by(256).to_u8_wrap())
		$rest = $rest.div_trunc_by(256)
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

## A table's type: function references, then limits of a minimum alone.
append_table : List(U8), Wasm.Table -> List(U8)
append_table = |out, table| {
	typed = out.append(function_reference_type).append(minimum_only_flag)
	append_unsigned(typed, table.min_size)
}

## A memory's limits: the flag that only a minimum follows, then the minimum.
append_memory : List(U8), Wasm.Memory -> List(U8)
append_memory = |out, memory| append_unsigned(out.append(minimum_only_flag), memory.min_pages)

## A global: its value type, 0x00 for a constant or 0x01 for a mutable one,
## then its initial value as a constant expression.
append_global : List(U8), Wasm.Global -> List(U8)
append_global = |out, global| {
	mutability_byte =
		match global.mutability {
			Constant => 0x00
			Mutable => 0x01
		}
	typed = out.append(value_type_byte(global.value_type)).append(mutability_byte)
	append_instruction(typed, global.init).append(end_opcode)
}

## An export: its name, then its kind's byte and the index.
append_export : List(U8), Wasm.Export -> List(U8)
append_export = |out, export| {
	named = append_name(out, export.name)
	match export.target {
		Function(index) => append_unsigned(named.append(0x00), index)
		Memory(index) => append_unsigned(named.append(0x02), index)
		Global(index) => append_unsigned(named.append(0x03), index)
	}
}

## An active element segment in table 0: its flag, its offset as a
## constant expression, then its function indexes as a vector.
append_element_segment : List(U8), Wasm.ElementSegment -> List(U8)
append_element_segment = |out, segment| {
	flagged = out.append(active_in_index_zero)
	var $bytes = append_instruction(flagged, I32Const(segment.offset)).append(end_opcode)
	$bytes = append_unsigned($bytes, segment.functions.len())
	for index in segment.functions {
		$bytes = append_unsigned($bytes, index)
	}
	$bytes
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
	flagged = out.append(active_in_index_zero)
	offset = append_instruction(flagged, I32Const(segment.offset)).append(end_opcode)
	append_unsigned(offset, segment.bytes.len()).concat(segment.bytes)
}

## A block type: 0x40 for none, a value type's byte, or a type's index as
## a signed 33-bit LEB128, which is never negative.
append_block_type : List(U8), Wasm.BlockType -> List(U8)
append_block_type = |out, block_type|
	match block_type {
		Empty => out.append(empty_block_type)
		Value(value_type) => out.append(value_type_byte(value_type))
		TypeIndex(index) => append_signed(out, index.to_i64_wrap())
	}

## A load's or store's opcode, then its alignment and offset.
append_memory_instruction : List(U8), { opcode : U8, argument : Wasm.MemoryArgument } -> List(U8)
append_memory_instruction = |out, { opcode, argument }|
	append_unsigned(out.append(opcode), argument.align) |> append_unsigned(argument.offset)

## A `BrTable`: its labels as a vector, then the default label.
append_branch_table : List(U8), Wasm.BranchTable -> List(U8)
append_branch_table = |out, table| {
	var $bytes = append_unsigned(out.append(0x0E), table.labels.len())
	for label in table.labels {
		$bytes = append_unsigned($bytes, label)
	}
	append_unsigned($bytes, table.default)
}

append_instruction : List(U8), Wasm.Instruction -> List(U8)
append_instruction = |out, instruction|
	match instruction {
		Unreachable => out.append(0x00)
		Nop => out.append(0x01)
		Block(block_type) => append_block_type(out.append(0x02), block_type)
		Loop(block_type) => append_block_type(out.append(0x03), block_type)
		If(block_type) => append_block_type(out.append(0x04), block_type)
		Else => out.append(0x05)
		End => out.append(end_opcode)
		Br(label) => append_unsigned(out.append(0x0C), label)
		BrIf(label) => append_unsigned(out.append(0x0D), label)
		BrTable(table) => append_branch_table(out, table)
		Return => out.append(0x0F)
		Call(index) => append_unsigned(out.append(0x10), index)
		CallIndirect(type_index) => append_unsigned(out.append(0x11), type_index).append(0x00)
		Drop => out.append(0x1A)
		Select => out.append(0x1B)
		LocalGet(index) => append_unsigned(out.append(0x20), index)
		LocalSet(index) => append_unsigned(out.append(0x21), index)
		LocalTee(index) => append_unsigned(out.append(0x22), index)
		GlobalGet(index) => append_unsigned(out.append(0x23), index)
		GlobalSet(index) => append_unsigned(out.append(0x24), index)
		I32Load(argument) => append_memory_instruction(out, { opcode: 0x28, argument })
		I64Load(argument) => append_memory_instruction(out, { opcode: 0x29, argument })
		F64Load(argument) => append_memory_instruction(out, { opcode: 0x2B, argument })
		I32Load8U(argument) => append_memory_instruction(out, { opcode: 0x2D, argument })
		I32Store(argument) => append_memory_instruction(out, { opcode: 0x36, argument })
		I64Store(argument) => append_memory_instruction(out, { opcode: 0x37, argument })
		F64Store(argument) => append_memory_instruction(out, { opcode: 0x39, argument })
		I32Store8(argument) => append_memory_instruction(out, { opcode: 0x3A, argument })
		MemorySize => out.append(0x3F).append(0x00)
		MemoryGrow => out.append(0x40).append(0x00)
		I32Const(value) => append_signed(out.append(0x41), value.to_i64())
		I64Const(value) => append_signed(out.append(0x42), value)
		F64Const(value) => append_double(out.append(0x44), value)
		I32Eqz => out.append(0x45)
		I32Eq => out.append(0x46)
		I32Ne => out.append(0x47)
		I32LtS => out.append(0x48)
		I32LtU => out.append(0x49)
		I32GtS => out.append(0x4A)
		I32GtU => out.append(0x4B)
		I32LeS => out.append(0x4C)
		I32LeU => out.append(0x4D)
		I32GeS => out.append(0x4E)
		I32GeU => out.append(0x4F)
		I64Eqz => out.append(0x50)
		I64Eq => out.append(0x51)
		I64Ne => out.append(0x52)
		I64LtS => out.append(0x53)
		I64LtU => out.append(0x54)
		I64GtS => out.append(0x55)
		I64GtU => out.append(0x56)
		I64LeS => out.append(0x57)
		I64LeU => out.append(0x58)
		I64GeS => out.append(0x59)
		I64GeU => out.append(0x5A)
		F64Eq => out.append(0x61)
		F64Ne => out.append(0x62)
		F64Lt => out.append(0x63)
		F64Gt => out.append(0x64)
		F64Le => out.append(0x65)
		F64Ge => out.append(0x66)
		I32Clz => out.append(0x67)
		I32Ctz => out.append(0x68)
		I32Popcnt => out.append(0x69)
		I32Add => out.append(0x6A)
		I32Sub => out.append(0x6B)
		I32Mul => out.append(0x6C)
		I32DivS => out.append(0x6D)
		I32DivU => out.append(0x6E)
		I32RemS => out.append(0x6F)
		I32RemU => out.append(0x70)
		I32And => out.append(0x71)
		I32Or => out.append(0x72)
		I32Xor => out.append(0x73)
		I32Shl => out.append(0x74)
		I32ShrS => out.append(0x75)
		I32ShrU => out.append(0x76)
		I32Rotl => out.append(0x77)
		I32Rotr => out.append(0x78)
		I64Clz => out.append(0x79)
		I64Ctz => out.append(0x7A)
		I64Popcnt => out.append(0x7B)
		I64Add => out.append(0x7C)
		I64Sub => out.append(0x7D)
		I64Mul => out.append(0x7E)
		I64DivS => out.append(0x7F)
		I64DivU => out.append(0x80)
		I64RemS => out.append(0x81)
		I64RemU => out.append(0x82)
		I64And => out.append(0x83)
		I64Or => out.append(0x84)
		I64Xor => out.append(0x85)
		I64Shl => out.append(0x86)
		I64ShrS => out.append(0x87)
		I64ShrU => out.append(0x88)
		I64Rotl => out.append(0x89)
		I64Rotr => out.append(0x8A)
		F64Abs => out.append(0x99)
		F64Neg => out.append(0x9A)
		F64Ceil => out.append(0x9B)
		F64Floor => out.append(0x9C)
		F64Trunc => out.append(0x9D)
		F64Nearest => out.append(0x9E)
		F64Sqrt => out.append(0x9F)
		F64Add => out.append(0xA0)
		F64Sub => out.append(0xA1)
		F64Mul => out.append(0xA2)
		F64Div => out.append(0xA3)
		F64Min => out.append(0xA4)
		F64Max => out.append(0xA5)
		F64Copysign => out.append(0xA6)
		I32WrapI64 => out.append(0xA7)
		I32TruncF64S => out.append(0xAA)
		I32TruncF64U => out.append(0xAB)
		I64ExtendI32S => out.append(0xAC)
		I64ExtendI32U => out.append(0xAD)
		I64TruncF64S => out.append(0xB0)
		I64TruncF64U => out.append(0xB1)
		F64ConvertI32S => out.append(0xB7)
		F64ConvertI32U => out.append(0xB8)
		F64ConvertI64S => out.append(0xB9)
		F64ConvertI64U => out.append(0xBA)
		I64ReinterpretF64 => out.append(0xBD)
		F64ReinterpretI64 => out.append(0xBF)
		F32DemoteF64 => out.append(0xB6)
		F64PromoteF32 => out.append(0xBB)
		I32TruncSatF64S => append_unsigned(out.append(extension_prefix), 2)
		I32TruncSatF64U => append_unsigned(out.append(extension_prefix), 3)
		I64TruncSatF64S => append_unsigned(out.append(extension_prefix), 6)
		I64TruncSatF64U => append_unsigned(out.append(extension_prefix), 7)
		MemoryCopy => append_unsigned(out.append(extension_prefix), 10).append(0x00).append(0x00)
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
	tables: [],
	memories: [],
	globals: [],
	exports: [],
	element_segments: [],
	data_segments: [],
	function_names: [],
}

## One instruction's bytes as hex, for the expects.
instruction_hex : Wasm.Instruction -> Str
instruction_hex = |instruction| Wasm.hex_text(append_instruction([], instruction))
