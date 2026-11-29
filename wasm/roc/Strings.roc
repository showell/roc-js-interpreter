## This module is the WebAssembly runtime's first brick, strings: their
## layout in linear memory, the constants' data segment, and the routines
## the lowering (wasm/roc/Lower.roc) calls, each a function of plain Roc data,
## `List(Wasm.Instruction)`, as js-x86's runtime is Roc data.
##
## **A string is js-x86's string**: at its address, 8 bytes of its length in
## bytes, then its UTF-8 bytes. A value that is a string is NaN-boxed as
## x86/roc/Boxing.roc boxes one, the tag 0xFFFA in its top 16 bits and the
## address in its low 48, an `i64`; the address is 32 bits in wasm32, so
## `i32.wrap_i64` unboxes it. js-x86 refuses a text that isn't ASCII, since
## its `.length` is the bytes'; here `length` counts UTF-16's units from the
## bytes, so any text compiles.
##
## **Memory is a bump allocator, with no collector yet.** The constants sit
## in the data segment from `data_start`; the heap starts after them, its
## next free address in a global, and `allocate` grows the memory by
## `memory.grow` when a block would pass its end, doubling it, and traps
## when the engine gives no more. Nothing is freed: a program that makes many strings runs
## until the memory's 4 GiB, as js-x86's first heap ran before its collector.
import Wasm

Strings :: [].{

	## The routine that gives a block of a count of bytes (`i32`) and answers
	## its address, 8-aligned; the others call it.
	allocate_routine : U64
	allocate_routine = 0

	## The string of two strings' bytes one after the other, boxed.
	concat_routine : U64
	concat_routine = 1

	## 1 when two strings hold the same bytes, else 0, an `i32`.
	equal_routine : U64
	equal_routine = 2

	## A string's `.length`, its UTF-16 units, as an `f64`.
	length_routine : U64
	length_routine = 3

	## A number's string, boxed: its text is `String(x)`, NumberText.roc's.
	number_text_routine : U64
	number_text_routine = 4

	## A string's bytes and a newline to file 1: console.log's last value.
	print_routine : U64
	print_routine = 5

	## A string's bytes and a space: each value but the last.
	write_routine : U64
	write_routine = 6

	## -1, 0 or 1 as a string is before, the same as or after another, an
	## `i32`, by UTF-16's code units as JavaScript orders strings.
	compare_routine : U64
	compare_routine = 7

	## How many routines `routines` gives; the arrays' (wasm/roc/Arrays.roc)
	## follow them.
	routines_count : U64
	routines_count = 8

	## Where the constants start in memory: address 0 is never a string.
	data_start : U64
	data_start = 8

	## The bits a string's address is or-ed with to box it, Boxing's
	## `tag_bits(string_tag)`.
	tag_bits : I64
	tag_bits = (string_tag.to_u64_wrap() * 0x1000000000000).to_i64_wrap()

	## The constants' bytes, laid out from `data_start`, each a string 8-aligned,
	## and each text's address.
	constants : List(Str) -> { bytes : List(U8), places : List({ text : Str, at : U64 }) }
	constants = |texts| {
		var $bytes = []
		var $places = []
		for text in texts {
			at = Strings.data_start + $bytes.len()
			$places = $places.append({ text, at })
			$bytes = $bytes.concat(string_bytes(text.to_utf8()))
		}
		{ bytes: $bytes, places: $places }
	}

	## A string's boxed bits, from its address.
	boxed_bits : U64 -> I64
	boxed_bits = |at| tag_bits + at.to_i64_wrap()

	## A routine: its type, its locals past its parameters, its body.
	Routine : {
		signature : Wasm.FunctionType,
		locals : List(Wasm.ValueType),
		instructions : List(Wasm.Instruction),
	}

	## The routines, in the order of their numbers above, given where the
	## module puts them: `first`, the first routine's function index; `heap`,
	## the global holding the heap's next free address; the function indexes
	## of wasm/roc/Printing.roc's `write_all` and NumberText's `number_text`;
	## and the addresses of the separators " " and "\n".
	routines : {
		first : U64,
		heap : U64,
		write : U64,
		number_text : U64,
		space : U64,
		newline : U64,
	} -> List(Strings.Routine)
	routines = |places| {
		allocate = places.first + Strings.allocate_routine
		[
			{
				signature: { parameters: [I32], results: [I32] },
				locals: [I32, I32, I32, I32],
				instructions: allocate_instructions(places.heap),
			},
			{
				signature: { parameters: [I64, I64], results: [I64] },
				locals: [I32, I32, I32, I32, I32],
				instructions: concat_instructions(allocate),
			},
			{
				signature: { parameters: [I64, I64], results: [I32] },
				locals: [I32, I32, I32, I32],
				instructions: equal_instructions,
			},
			{
				signature: { parameters: [I64], results: [F64] },
				locals: [I32, I32, I32, I32, I32],
				instructions: length_instructions,
			},
			{
				signature: { parameters: [F64], results: [I64] },
				locals: [I32, I32],
				instructions: number_text_instructions(
					{ allocate, heap: places.heap, text: places.number_text },
				),
			},
			{
				signature: { parameters: [I64], results: [] },
				locals: [I32],
				instructions: handed_instructions({
					write: places.write,
					separator: places.newline,
				}),
			},
			{
				signature: { parameters: [I64], results: [] },
				locals: [I32],
				instructions: handed_instructions({ write: places.write, separator: places.space }),
			},
			{
				signature: { parameters: [I64, I64], results: [I32] },
				locals: List.repeat(I32, 9),
				instructions: compare_instructions,
			},
		]
	}
}

string_tag : I64
string_tag = 0xFFFA

## The low 32 bits of a string's length word, or of any 4 bytes at a
## multiple of 4.
word : Wasm.MemoryArgument
word = { align: 2, offset: 0 }

## A string's length word, whole.
length_word : Wasm.MemoryArgument
length_word = { align: 3, offset: 0 }

## A byte of a string's text, past its length word.
text_byte : Wasm.MemoryArgument
text_byte = { align: 0, offset: 8 }

## A string's bytes as memory holds them: the 8 bytes of its length, least
## significant first, the bytes, and zeros to the next multiple of 8.
string_bytes : List(U8) -> List(U8)
string_bytes = |text| {
	var $out = []
	var $left = text.len()
	for _ in 0..<8 {
		$out = $out.append(($left - ($left // 256) * 256).to_u8_wrap())
		$left = $left // 256
	}
	$out = $out.concat(text)
	over = $out.len() - ($out.len() // 8) * 8
	if over == 0 {
		$out
	} else {
		$out.concat(List.repeat(0, 8 - over))
	}
}

## `allocate(n)`: the heap's next free address, the next one moved past n
## bytes and up to a multiple of 8; when that passes the memory's end, the
## memory grows, and a refused growth traps.
##
## **It grows geometrically**: by the pages the block lacks or by the
## memory's own size, whichever is more, so the memory at least doubles and
## a program that allocates M bytes grows it about log2(M / 64 KiB) times.
## Growing by the pages lacked alone, one page most often, cost V8 a time
## that rose with the memory's size at each `memory.grow` (3,000 one-page
## growths of a bare memory take node 22 about 1.9 s, 12 doublings 19 ms),
## so the Rocco math race spent nearly all its time growing:
## x86/rocco/rocco.js at 300 rounds grew 4,843 times, 2.7 s of user CPU,
## and 0.08 s with the memory grown up front. The doubling is held under
## 65,536 pages (`growth_cap`), where `memory_end`'s `i32` would wrap to 0,
## and a doubling the engine refuses falls back to the pages lacked, so a
## program reaches every page it did before.
allocate_instructions : U64 -> List(Wasm.Instruction)
allocate_instructions = |heap| {
	count = 0
	start = 1
	end = 2
	lacking = 3
	doubled = 4
	memory_end = [MemorySize, I32Const(16), I32Shl]
	refused = [I32Const(-1), I32Eq]
	# The bigger of two `i32`s in locals, unsigned.
	bigger = |first, second| [
		LocalGet(first),
		LocalGet(second),
		LocalGet(first),
		LocalGet(second),
		I32GtU,
		Select,
	]
	[
		GlobalGet(heap),
		LocalTee(start),
		LocalGet(count),
		I32Add,
	]
		.concat([
			I32Const(7),
			I32Add,
			I32Const(-8),
			I32And,
			LocalTee(end),
			GlobalSet(heap),
		])
		.concat([LocalGet(end)])
		.concat(memory_end)
		.concat([I32GtU, If(Empty), LocalGet(end)])
		.concat(memory_end)
		.concat([
			I32Sub,
			I32Const(65535),
			I32Add,
			I32Const(16),
			I32ShrU,
			LocalSet(lacking),
		])
		# The memory's size, or what keeps it under the cap when that is less.
		.concat([
			I32Const(growth_cap),
			MemorySize,
			I32Sub,
			MemorySize,
			I32Const(growth_cap),
			MemorySize,
			I32Sub,
			MemorySize,
			I32LtU,
			Select,
			LocalSet(doubled),
		])
		.concat(bigger(lacking, doubled))
		.concat([MemoryGrow])
		.concat(refused)
		.concat([If(Empty), LocalGet(lacking), MemoryGrow])
		.concat(refused)
		.concat([
			If(Empty),
			Unreachable,
			End,
			End,
			End,
		])
		.concat([LocalGet(start)])
}

## The pages a doubling grows the memory to at most: one under wasm32's
## 65,536, so `memory_end`'s `i32` never wraps by a doubling.
growth_cap : I32
growth_cap = 65535

## The code that leaves the boxed bits of the address in `local`.
boxed_instructions : U64 -> List(Wasm.Instruction)
boxed_instructions = |local| [
	LocalGet(local),
	I64ExtendI32U,
	I64Const(Strings.tag_bits),
	I64Or,
]

## `concat(a, b)`: a block of both lengths' bytes and its length word, a's
## bytes then b's copied in.
concat_instructions : U64 -> List(Wasm.Instruction)
concat_instructions = |allocate| {
	first = 2
	second = 3
	first_count = 4
	second_count = 5
	made = 6
	[
		LocalGet(0),
		I32WrapI64,
		LocalTee(first),
		I32Load(word),
		LocalSet(first_count),
	]
		.concat([
			LocalGet(1),
			I32WrapI64,
			LocalTee(second),
			I32Load(word),
			LocalSet(second_count),
		])
		.concat([
			LocalGet(first_count),
			LocalGet(second_count),
			I32Add,
			I32Const(8),
			I32Add,
		])
		.concat([
			Call(allocate),
			LocalTee(made),
			LocalGet(first_count),
			LocalGet(second_count),
		])
		.concat([I32Add, I64ExtendI32U, I64Store(length_word)])
		.concat([
			LocalGet(made),
			I32Const(8),
			I32Add,
			LocalGet(first),
			I32Const(8),
			I32Add,
		])
		.concat([LocalGet(first_count), MemoryCopy])
		.concat([
			LocalGet(made),
			I32Const(8),
			I32Add,
			LocalGet(first_count),
			I32Add,
		])
		.concat([
			LocalGet(second),
			I32Const(8),
			I32Add,
			LocalGet(second_count),
			MemoryCopy,
		])
		.concat(boxed_instructions(made))
}

## `equal(a, b)`: 1 for the same bits, 0 for two lengths that differ, else
## the bytes compared one by one.
equal_instructions : List(Wasm.Instruction)
equal_instructions = {
	first = 2
	second = 3
	count = 4
	place = 5
	[
		LocalGet(0),
		LocalGet(1),
		I64Eq,
		If(Empty),
		I32Const(1),
		Return,
		End,
	]
		.concat([
			LocalGet(0),
			I32WrapI64,
			LocalTee(first),
			I32Load(word),
		])
		.concat([
			LocalGet(1),
			I32WrapI64,
			LocalTee(second),
			I32Load(word),
			LocalTee(count),
		])
		.concat([
			I32Ne,
			If(Empty),
			I32Const(0),
			Return,
			End,
		])
		.concat([
			Block(Empty),
			Loop(Empty),
			LocalGet(place),
			LocalGet(count),
			I32GeU,
			BrIf(1),
		])
		.concat([
			LocalGet(first),
			LocalGet(place),
			I32Add,
			I32Load8U(text_byte),
		])
		.concat([
			LocalGet(second),
			LocalGet(place),
			I32Add,
			I32Load8U(text_byte),
		])
		.concat([
			I32Ne,
			If(Empty),
			I32Const(0),
			Return,
			End,
		])
		.concat([
			LocalGet(place),
			I32Const(1),
			I32Add,
			LocalSet(place),
			Br(0),
			End,
			End,
		])
		.concat([I32Const(1)])
}

## `compare(a, b)`: -1 when a is before b, 0 when they are the same, 1 when
## a is after, by UTF-16's code units, as JavaScript's `<` orders strings.
## UTF-8's bytes compared one by one order the texts by code point, which is
## UTF-16's order but at one pair: a character past U+FFFF, two surrogates
## from 0xD800, is after one from U+E000 to U+FFFF by code point and before
## it by code unit. So at the first byte that differs the walk goes back to
## the start of its character; when one string's character there starts 4
## bytes (a lead byte from 0xF0) and the other's is from U+E000 (a lead byte
## 0xEE or 0xEF), the 4-byte one is first. Else the two bytes decide, and a
## string that is the other's start is first.
compare_instructions : List(Wasm.Instruction)
compare_instructions = {
	first = 2
	second = 3
	first_count = 4
	second_count = 5
	shorter = 6
	place = 7
	first_byte = 8
	second_byte = 9
	start = 10
	byte_at = |text, at| [
		LocalGet(text),
		LocalGet(at),
		I32Add,
		I32Load8U(text_byte),
	]
	# 1 when the lead byte in `local` starts 4 bytes, past U+FFFF.
	astral = |local| [LocalGet(local), I32Const(0xF0), I32GeU]
	# 1 when the lead byte in `local` starts a character from U+E000 to U+FFFF.
	high = |local| [
		LocalGet(local),
		I32Const(0xEE),
		I32GeU,
		LocalGet(local),
		I32Const(0xF0),
		I32LtU,
		I32And,
	]
	[
		LocalGet(0),
		I32WrapI64,
		LocalTee(first),
		I32Load(word),
		LocalSet(first_count),
	]
		.concat([
			LocalGet(1),
			I32WrapI64,
			LocalTee(second),
			I32Load(word),
			LocalSet(second_count),
		])
		.concat([
			LocalGet(first_count),
			LocalGet(second_count),
			LocalGet(first_count),
			LocalGet(second_count),
			I32LtU,
			Select,
			LocalSet(shorter),
		])
		.concat([
			Block(Empty),
			Loop(Empty),
			LocalGet(place),
			LocalGet(shorter),
			I32GeU,
			BrIf(1),
		])
		.concat(byte_at(first, place))
		.concat([LocalSet(first_byte)])
		.concat(byte_at(second, place))
		.concat([
			LocalTee(second_byte),
			LocalGet(first_byte),
			I32Ne,
			BrIf(1),
		])
		.concat([
			LocalGet(place),
			I32Const(1),
			I32Add,
			LocalSet(place),
			Br(0),
			End,
			End,
		])
		# One string is the other's start: the shorter is first.
		.concat([
			LocalGet(place),
			LocalGet(shorter),
			I32Eq,
			If(Empty),
		])
		.concat([
			LocalGet(first_count),
			LocalGet(second_count),
			I32GtU,
			LocalGet(first_count),
			LocalGet(second_count),
			I32LtU,
			I32Sub,
			Return,
			End,
		])
		# Back to the start of the character holding the byte that differs:
		# the bytes before it are the same in both, so is its start.
		.concat([
			LocalGet(place),
			LocalSet(start),
			Block(Empty),
			Loop(Empty),
		])
		.concat(byte_at(first, start))
		.concat([
			I32Const(0xC0),
			I32And,
			I32Const(0x80),
			I32Ne,
			BrIf(1),
		])
		.concat([
			LocalGet(start),
			I32Const(1),
			I32Sub,
			LocalSet(start),
			Br(0),
			End,
			End,
		])
		# The lead bytes there, in the counts' locals, done with.
		.concat(byte_at(first, start))
		.concat([LocalSet(first_count)])
		.concat(byte_at(second, start))
		.concat([LocalSet(second_count)])
		.concat(astral(first_count))
		.concat(high(second_count))
		.concat([
			I32And,
			If(Empty),
			I32Const(-1),
			Return,
			End,
		])
		.concat(astral(second_count))
		.concat(high(first_count))
		.concat([
			I32And,
			If(Empty),
			I32Const(1),
			Return,
			End,
		])
		.concat([
			I32Const(-1),
			I32Const(1),
			LocalGet(first_byte),
			LocalGet(second_byte),
			I32LtU,
			Select,
		])
}

## `length(a)`: UTF-16's units of a's UTF-8, each byte that starts a
## character one and each that starts one of 4 bytes (past U+FFFF, a
## surrogate pair) one more.
length_instructions : List(Wasm.Instruction)
length_instructions = {
	text = 1
	count = 2
	place = 3
	units = 4
	byte = 5
	[
		LocalGet(0),
		I32WrapI64,
		LocalTee(text),
		I32Load(word),
		LocalSet(count),
	]
		.concat([
			Block(Empty),
			Loop(Empty),
			LocalGet(place),
			LocalGet(count),
			I32GeU,
			BrIf(1),
		])
		.concat([
			LocalGet(text),
			LocalGet(place),
			I32Add,
			I32Load8U(text_byte),
			LocalSet(byte),
		])
		.concat([
			LocalGet(units),
			LocalGet(byte),
			I32Const(0xC0),
			I32And,
			I32Const(0x80),
			I32Ne,
		])
		.concat([
			I32Add,
			LocalGet(byte),
			I32Const(0xF0),
			I32GeU,
			I32Add,
			LocalSet(units),
		])
		.concat([
			LocalGet(place),
			I32Const(1),
			I32Add,
			LocalSet(place),
			Br(0),
			End,
			End,
		])
		.concat([LocalGet(units), F64ConvertI32U])
}

## `number_text(x)`: a block of 40 bytes, x's text written past
## its length word (a number's text is at most 25 bytes), its length set,
## and the heap's next address moved back to just past the text.
number_text_instructions : {
	allocate : U64,
	heap : U64,
	text : U64,
} -> List(Wasm.Instruction)
number_text_instructions = |{ allocate, heap, text }| {
	made = 1
	count = 2
	[
		I32Const(40),
		Call(allocate),
		LocalSet(made),
	]
		.concat([
			LocalGet(0),
			LocalGet(made),
			I32Const(8),
			I32Add,
			Call(text),
			LocalSet(count),
		])
		.concat([
			LocalGet(made),
			LocalGet(count),
			I64ExtendI32U,
			I64Store(length_word),
		])
		.concat([
			LocalGet(made),
			I32Const(8),
			I32Add,
			LocalGet(count),
			I32Add,
		])
		.concat([
			I32Const(7),
			I32Add,
			I32Const(-8),
			I32And,
			GlobalSet(heap),
		])
		.concat(boxed_instructions(made))
}

## A string's bytes, then a separator's one byte, handed to `write`.
handed_instructions : { write : U64, separator : U64 } -> List(Wasm.Instruction)
handed_instructions = |{ write, separator }| {
	text = 1
	[
		LocalGet(0),
		I32WrapI64,
		LocalTee(text),
		I32Const(8),
		I32Add,
	]
		.concat([
			LocalGet(text),
			I32Load(word),
			Call(write),
		])
		.concat([
			I32Const(separator.to_i32_wrap()),
			I32Const(1),
			Call(write),
		])
}

## A string's layout: the length word, the bytes, the zeros to 8.
expect string_bytes(['h', 'i']) == [2, 0, 0, 0, 0, 0, 0, 0, 'h', 'i', 0, 0, 0, 0, 0, 0]

## The empty string is its length word alone.
expect string_bytes([]) == [0, 0, 0, 0, 0, 0, 0, 0]

## The constants are laid out from address 8, each at a multiple of 8.
expect {
	made = Strings.constants(["", "abcdefghi"])
	made.places.map(|each| each.at) == [8, 16] and made.bytes.len() == 32
}

## The tag is Boxing's, 0xFFFA in the top 16 bits.
expect Strings.tag_bits.to_u64_wrap() == 0xFFFA000000000000
