## This module is the WebAssembly runtime's first brick, strings: their
## layout in linear memory, the constants' data segment, and the routines
## the lowering (wasm/roc/Lower.roc) calls, each a function of plain Roc data,
## `List(Wasm.Instruction)`, as js-x86's runtime is Roc data.
##
## **A string's layout is wasm/roc/StringLayout.roc's**: at its address, 8
## bytes of its count of bytes, 8 of its count of UTF-16 units, then its
## UTF-8 bytes: js-x86's string and one word more, which js-x86 is to adopt.
## A value that is a string is NaN-boxed as x86/roc/Boxing.roc boxes one, the
## tag 0xFFFA in its top 16 bits and the address in its low 48, an `i64`; the
## address is 32 bits in wasm32, so `i32.wrap_i64` unboxes it. js-x86
## refuses a text that isn't ASCII, since its `.length` is the bytes'; here
## `length` reads the units' word, so any text compiles and `.length` is one
## load.
##
## **Memory is a bump allocator with free lists, and no collector yet.** The
## constants sit in the data segment from `data_start`; the heap starts after
## them, its next free address in a global, and `bump` grows the memory by
## `memory.grow` when a block would pass its end, doubling it, and traps
## when the engine gives no more. `free(block, size)` puts a block on the
## free list of its size class, the k whose 2^k is the most that fits in it,
## and `allocate(n)` takes the first block of the class of the least 2^k at
## least n, so any block it takes holds n bytes; with none there, it bumps.
## A block is handed back only where a rule proves nothing reaches it
## (wasm/README.md says which frees exist); every other block stays, so a
## program that makes many strings runs until the memory's 4 GiB, as
## js-x86's first heap ran before its collector.
import StringLayout
import Wasm

Strings :: [].{

	## The routine that gives a block of a count of bytes (`i32`) and answers
	## its address, 8-aligned: a block off its size class's free list, else
	## `bump`'s. The others call it.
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

	## The routine of `(x, a, b)`: a, then x's text (`String(x)`, NumberText's),
	## then b, one new string, boxed; a or b 0 for none. x's text is written
	## into the scratch string (`scratch_bytes`) and copied out within this one
	## call, so no value the program holds is ever the scratch's: no routine but
	## this one forms its address (`number_joined_instructions`).
	number_joined_routine : U64
	number_joined_routine = 4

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

	## `concat3(a, b, c)`: the three strings' bytes one after another, one new
	## string, boxed; an operand 0 is none. A template literal's substitution
	## and the piece after it, so no middle string is made.
	concat3_routine : U64
	concat3_routine = 8

	## `free(block, size)`: the block of `size` bytes (its header counted) at
	## `block` put on its size class's free list, the list's link in its first
	## word; a block under 8 bytes is left.
	free_routine : U64
	free_routine = 9

	## `floor(at)`: no block below `at` is listed or taken from here on; a
	## proved loop's head sets it to its mark (wasm/roc/PassReset.roc).
	floor_routine : U64
	floor_routine = 10

	## The free lists' reset, given a mark (`lists_reset_instructions`): a
	## proved loop's jump back, the heap's address
	## already set back to the mark: the floor set to it and every listed
	## block at or above it dropped.
	lists_reset_routine : U64
	lists_reset_routine = 11

	## `slice(s, start, end)`: JavaScript's `s.slice(start, end)`, `start` and
	## `end` as `f64`s, `end` +Infinity for none (`slice_instructions`).
	slice_routine : U64
	slice_routine = 12

	## The stop of a `slice` whose place falls between a surrogate pair's two
	## units, which the runtime's area holds past the scratch string in a module
	## with a heap (wasm/roc/Printing.roc), written by the trap routine.
	cut_text : Str
	cut_text = Str.concat(
		"wasm: a string's `slice` inside a surrogate pair isn't compiled yet: ",
		"`slice` compiles cuts on code-point boundaries",
	)

	## How many routines `routines` gives; the arrays' (wasm/roc/Arrays.roc)
	## follow them.
	routines_count : U64
	routines_count = 13

	## The bytes of the free lists' table, which follows the runtime's area
	## in a module with a heap: 33 `i32` heads, the list of class k at 4 * k
	## (class 32, of a count of 0, is never filled), the floor (`floor_word`),
	## the highest listed address (`high_word`), and a word kept 0.
	free_lists_bytes : U64
	free_lists_bytes = 144

	## The bytes of the scratch string, which follows the free lists' table in
	## a module with a heap: a number's text in a string's layout, its two
	## words and at most 25 bytes, written and read inside
	## `number_joined_routine` alone.
	scratch_bytes : U64
	scratch_bytes = 48

	## A string site's value, kept in the `i64` local `value`, freed by its
	## block's class (`block_size_instructions`, the size `concat` and
	## `concat3` asked for), when the local isn't 0: rules O1 and O2's free of a
	## string (wasm/roc/LowerOwned.roc's `owned_sites`). The local only ever holds
	## a string its site made, never a constant.
	owned_freed_instructions : { free : U64, value : U64 } -> List(Wasm.Instruction)
	owned_freed_instructions = |{ free, value }| {
		block = [LocalGet(value), I32WrapI64]
		List.join([
			[
				LocalGet(value),
				I64Eqz,
				I32Eqz,
				If(Empty),
			],
			block,
			Strings.block_size_instructions(block.append(I32Load(word))),
			[Call(free), End],
		])
	}

	## The bytes of a string block holding `count` bytes of text: its two words
	## and the text, up to the least power of two that holds them, so a freed
	## block is filed under the very class `allocate` takes it from. The
	## instructions leave the size, an `i32`, given those that push the count.
	block_size_instructions : List(Wasm.Instruction) -> List(Wasm.Instruction)
	block_size_instructions = |count_instructions| {
		taken = I32Const((StringLayout.text_offset - 1).to_i32_wrap())
		List.join([
			[I32Const(1), I32Const(32)],
			count_instructions,
			[taken, I32Add, I32Clz, I32Sub, I32Shl],
		])
	}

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
			$bytes = $bytes.concat(StringLayout.laid_out(text.to_utf8()))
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
	## the addresses of the separators " " and "\n"; the free lists' table's
	## (`free_lists_bytes`); and the scratch string's (`scratch_bytes`).
	routines : {
		first : U64,
		heap : U64,
		table : U64,
		write : U64,
		number_text : U64,
		space : U64,
		newline : U64,
		scratch : U64,
		trap : U64,
		cut : U64,
	} -> List(Strings.Routine)
	routines = |places| {
		allocate = places.first + Strings.allocate_routine
		concat3 = places.first + Strings.concat3_routine
		[
			{
				signature: { parameters: [I32], results: [I32] },
				locals: [I32, I32, I32, I32, I32, I32],
				instructions: List.concat(
					taken_instructions(places.table),
					bump_instructions(places.heap),
				),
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
				locals: [],
				instructions: length_instructions,
			},
			{
				signature: { parameters: [F64, I64, I64], results: [I64] },
				locals: [I32],
				instructions: number_joined_instructions(
					{ concat3, scratch: places.scratch, text: places.number_text },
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
			{
				signature: { parameters: [I64, I64, I64], results: [I64] },
				locals: List.repeat(I32, 7),
				instructions: concat3_instructions(allocate),
			},
			{
				signature: { parameters: [I32, I32], results: [] },
				locals: [I32],
				instructions: free_instructions(places.table),
			},
			{
				signature: { parameters: [I32], results: [] },
				locals: [],
				instructions: floor_instructions(places.table),
			},
			{
				signature: { parameters: [I32], results: [] },
				locals: [I32, I32],
				instructions: lists_reset_instructions(places.table),
			},
			{
				signature: { parameters: [I64, F64, F64], results: [I64] },
				locals: List.repeat(I32, 8).append(F64),
				instructions: slice_instructions({ allocate, trap: places.trap, cut: places.cut }),
			},
		]
	}

	## **The reads**, a group of routines a module gets last, after
	## wasm/roc/Arguments.roc's, and only when its codes call one, so a module
	## that calls none is what it was before them, byte for byte. Each reads a
	## string's UTF-8 bytes by JavaScript's UTF-16 units.
	##
	## The routine of `(s, index)`: JavaScript's `s.charCodeAt(index)`, an `f64`:
	## NaN past either end, a surrogate pair's two halves from its one 4-byte
	## character (`unit_code_instructions`).
	char_code_at_routine : U64
	char_code_at_routine = 0

	## The routine of `(s, sought, from)`: JavaScript's `s.indexOf(sought, from)`, an
	## `i64` count of units, -1 when absent (`search_instructions`).
	index_of_routine : U64
	index_of_routine = 1

	## `character(s, place)`: the one character starting at byte `place`
	## (an `i32`) of s, a new string, boxed: a `for ... of` step's.
	character_routine : U64
	character_routine = 2

	## The reads' names, in order, for the name section (Names.roc).
	reads_names : List(Str)
	reads_names = ["string_char_code_at", "string_index_of", "string_character"]

	## The reads, given `allocate`'s function index.
	reads_routines : U64 -> List(Strings.Routine)
	reads_routines = |allocate| [
		{
			signature: { parameters: [I64, F64], results: [F64] },
			locals: List.repeat(I32, 6),
			instructions: unit_code_instructions,
		},
		{
			signature: { parameters: [I64, I64, F64], results: [I64] },
			locals: List.repeat(I32, 9),
			instructions: search_instructions,
		},
		{
			signature: { parameters: [I64, I32], results: [I64] },
			locals: List.repeat(I32, 4),
			instructions: character_instructions(allocate),
		},
	]
}

string_tag : I64
string_tag = 0xFFFA

## The low 32 bits of a string's length word, or of any 4 bytes at a
## multiple of 4.
word : Wasm.MemoryArgument
word = { align: 2, offset: 0 }

## A string's length word, its count of bytes, whole.
length_word : Wasm.MemoryArgument
length_word = { align: 3, offset: StringLayout.bytes_offset }

## A string's units word, its count of UTF-16 units, whole.
units_word : Wasm.MemoryArgument
units_word = { align: 3, offset: StringLayout.units_offset }

## A byte of a string's text, past its two words.
text_byte : Wasm.MemoryArgument
text_byte = { align: 0, offset: StringLayout.text_offset }

## How far a string's text is past its address, an `i32`.
text_start : Wasm.Instruction
text_start = I32Const(StringLayout.text_offset.to_i32_wrap())

## `allocate(n)`'s first part: the first block of the free list of n's
## class, the least k with 2^k at least n, taken off the list and answered
## when it is at or above the floor (`floor_word`). The class's head is at
## `table + 4 * k`, k being 32 - clz(n - 1): 0 for n = 1, and 32 for n = 0,
## a list never filled. With the list empty or its first block below the
## floor, the code after it (`bump_instructions`) runs. Its locals are
## `bump`'s and two more, 5 and 6.
taken_instructions : U64 -> List(Wasm.Instruction)
taken_instructions = |table| {
	count = 0
	head = 5
	block = 6
	List.join([
		[
			I32Const((table + 128).to_i32_wrap()),
			LocalGet(count),
			I32Const(1),
			I32Sub,
			I32Clz,
			I32Const(2),
			I32Shl,
			I32Sub,
			LocalTee(head),
		],
		[
			I32Load(word),
			LocalTee(block),
			I32Eqz,
			I32Eqz,
			LocalGet(block),
			I32Const((table + floor_word).to_i32_wrap()),
			I32Load(word),
			I32GeU,
			I32And,
			If(Empty),
		],
		[
			LocalGet(head),
			LocalGet(block),
			I32Load(word),
			I32Store(word),
			LocalGet(block),
			Return,
			End,
		],
	])
}

## `free(block, size)`: the block pushed onto the list of its class, the
## greatest k with 2^k at most `size` (31 - clz(size)), its first word the
## link to the block that headed the list, and the highest listed address
## (`high_word`) raised to it. A block under 8 bytes, or below the floor, is
## left: a leak, never a block listed under a pass's mark.
free_instructions : U64 -> List(Wasm.Instruction)
free_instructions = |table| {
	block = 0
	size = 1
	head = 2
	high = I32Const((table + high_word).to_i32_wrap())
	List.join([
		[
			LocalGet(size),
			I32Const(8),
			I32LtU,
			LocalGet(block),
			I32Const((table + floor_word).to_i32_wrap()),
			I32Load(word),
			I32LtU,
			I32Or,
			If(Empty),
			Return,
			End,
		],
		[
			I32Const((table + 124).to_i32_wrap()),
			LocalGet(size),
			I32Clz,
			I32Const(2),
			I32Shl,
			I32Sub,
			LocalSet(head),
		],
		[
			LocalGet(block),
			LocalGet(head),
			I32Load(word),
			I32Store(word),
			LocalGet(head),
			LocalGet(block),
			I32Store(word),
		],
		[
			high,
			LocalGet(block),
			high,
			I32Load(word),
			LocalGet(block),
			high,
			I32Load(word),
			I32GtU,
			Select,
			I32Store(word),
		],
	])
}

## `floor(at)`: the floor set to `at`, a proved loop's mark, taken at its
## head (wasm/roc/PassReset.roc).
floor_instructions : U64 -> List(Wasm.Instruction)
floor_instructions = |table| [
	I32Const((table + floor_word).to_i32_wrap()),
	LocalGet(0),
	I32Store(word),
]

## The free lists' reset, given a `mark`, at a proved loop's jump back, once the heap's next
## address is the mark again: the floor set to the mark, and every block at
## or above it taken off the lists. While the floor is the mark, `free` lists
## no block below it and `allocate` takes none, so each list's blocks at or
## above the mark lie above every block below it, and popping each list's
## head while it is at or above the mark takes exactly those. With the
## highest listed address below the mark, there are none, and no list is
## walked.
lists_reset_instructions : U64 -> List(Wasm.Instruction)
lists_reset_instructions = |table| {
	mark = 0
	head = 1
	block = 2
	high = I32Const((table + high_word).to_i32_wrap())
	List.join([
		[
			I32Const((table + floor_word).to_i32_wrap()),
			LocalGet(mark),
			I32Store(word),
			high,
			I32Load(word),
			LocalGet(mark),
			I32LtU,
			If(Empty),
			Return,
			End,
		],
		[
			I32Const(table.to_i32_wrap()),
			LocalSet(head),
			Block(Empty),
			Loop(Empty),
			Block(Empty),
			Loop(Empty),
		],
		[
			LocalGet(head),
			I32Load(word),
			LocalTee(block),
			LocalGet(mark),
			I32LtU,
			BrIf(1),
			LocalGet(head),
			LocalGet(block),
			I32Load(word),
			I32Store(word),
			Br(0),
			End,
			End,
		],
		[
			LocalGet(head),
			I32Const(4),
			I32Add,
			LocalTee(head),
			I32Const((table + floor_word).to_i32_wrap()),
			I32LtU,
			BrIf(0),
			End,
			End,
		],
		[
			high,
			LocalGet(mark),
			I32Const(1),
			I32Sub,
			I32Store(word),
		],
	])
}

## The floor's word in the free lists' table, past the 33 heads: no block
## below it is listed or taken.
floor_word : U64
floor_word = 132

## The word past the floor's: at least every listed block's address.
high_word : U64
high_word = 136

## `bump(n)`: the heap's next free address, the next one moved past n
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
## benchmark_races/rocco/rocco.js at 300 rounds grew 4,843 times, 2.7 s of user CPU,
## and 0.08 s with the memory grown up front. The doubling is held under
## 65,536 pages (`growth_cap`), where `memory_end`'s `i32` would wrap to 0,
## and a doubling the engine refuses falls back to the pages lacked, so a
## program reaches every page it did before.
bump_instructions : U64 -> List(Wasm.Instruction)
bump_instructions = |heap| {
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

## `concat(a, b)`: a block of both lengths' bytes and its two words, sized
## to its class (`block_size_instructions`), the counts of bytes added and
## the counts of UTF-16 units added, then a's bytes and b's copied in.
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
		.concat(
			Strings.block_size_instructions([
				LocalGet(first_count),
				LocalGet(second_count),
				I32Add,
			]),
		)
		.concat([
			Call(allocate),
			LocalTee(made),
			LocalGet(first_count),
			LocalGet(second_count),
		])
		.concat([I32Add, I64ExtendI32U, I64Store(length_word)])
		.concat([
			LocalGet(made),
			LocalGet(first),
			I64Load(units_word),
			LocalGet(second),
			I64Load(units_word),
			I64Add,
			I64Store(units_word),
		])
		.concat([
			LocalGet(made),
			text_start,
			I32Add,
			LocalGet(first),
			text_start,
			I32Add,
		])
		.concat([LocalGet(first_count), MemoryCopy])
		.concat([
			LocalGet(made),
			text_start,
			I32Add,
			LocalGet(first_count),
			I32Add,
		])
		.concat([
			LocalGet(second),
			text_start,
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

## `length(a)`: a's units word, the UTF-16 units its maker counted
## (StringLayout.roc), one load.
length_instructions : List(Wasm.Instruction)
length_instructions = [
	LocalGet(0),
	I32WrapI64,
	I64Load(units_word),
	F64ConvertI64U,
]

## `number_joined_routine`, of `(x, a, b)`: x's text written past the
## scratch string's two words (`scratch_bytes`), both its counts set to the
## text's length (the text is ASCII, a unit a byte), then `concat3(a, scratch, b)`, which
## copies it into the new string. The scratch's address is formed here
## alone and is given only to that call, which keeps no address past it, so
## at most one number's text is alive at a time and no value the program
## holds is ever the scratch's.
number_joined_instructions : {
	concat3 : U64,
	scratch : U64,
	text : U64,
} -> List(Wasm.Instruction)
number_joined_instructions = |{ concat3, scratch, text }| {
	count = 3
	at = I32Const(scratch.to_i32_wrap())
	[
		LocalGet(0),
		I32Const((scratch + StringLayout.text_offset).to_i32_wrap()),
		Call(text),
		LocalSet(count),
	]
		.concat([
			at,
			LocalGet(count),
			I64ExtendI32U,
			I64Store(length_word),
		])
		.concat([
			at,
			LocalGet(count),
			I64ExtendI32U,
			I64Store(units_word),
		])
		.concat([
			LocalGet(1),
			I64Const(Strings.boxed_bits(scratch)),
			LocalGet(2),
			Call(concat3),
		])
}

## `concat3(a, b, c)`: one block of the three lengths' bytes and its two
## words, sized to its class (`block_size_instructions`), the counts added,
## then each one's bytes copied in, in order. An operand whose address is 0
## counts no bytes and no units, so a caller passes 0 for none.
concat3_instructions : U64 -> List(Wasm.Instruction)
concat3_instructions = |allocate| {
	made = 9
	# Each operand's address (local 3 + i) and count of bytes (local 6 + i),
	# 0 for an address of 0.
	unboxed = |operand| [
		LocalGet(operand),
		I32WrapI64,
		LocalTee(3 + operand),
		I32Load(word),
		I32Const(0),
		LocalGet(3 + operand),
		Select,
		LocalSet(6 + operand),
	]
	units = |operand| [
		LocalGet(3 + operand),
		I64Load(units_word),
		I64Const(0),
		LocalGet(3 + operand),
		Select,
	]
	all_counts = [
		LocalGet(6),
		LocalGet(7),
		I32Add,
		LocalGet(8),
		I32Add,
	]
	# The copy of an operand's bytes to the new string, past `before` bytes.
	copied = |operand, before| {
		List.join([
			[LocalGet(made), text_start, I32Add],
			before,
			[
				LocalGet(3 + operand),
				text_start,
				I32Add,
				LocalGet(6 + operand),
				MemoryCopy,
			],
		])
	}
	List.join([
		unboxed(0),
		unboxed(1),
		unboxed(2),
		Strings.block_size_instructions(all_counts),
		[Call(allocate), LocalTee(made)],
		all_counts,
		[I64ExtendI32U, I64Store(length_word), LocalGet(made)],
		units(0),
		units(1),
		[I64Add],
		units(2),
		[I64Add, I64Store(units_word)],
		copied(0, []),
		copied(1, [LocalGet(6), I32Add]),
		copied(
			2,
			[
				LocalGet(6),
				I32Add,
				LocalGet(7),
				I32Add,
			],
		),
		boxed_instructions(made),
	])
}

## `slice(s, start, end)`: each index made a place in 0 to s's UTF-16 units
## as JavaScript's `slice` makes it (NaN 0, a fraction truncated, a negative
## counted back from the end and held at 0, a place past the end held at
## it; `end` +Infinity is the end), `end` raised to `start` when it is
## before it, and the units between copied to a new string, sized to its
## class (`block_size_instructions`). A string of only ASCII, whose counts
## of bytes and units are the same, has a byte a unit; any other is walked
## from its start, a character at a time, to the byte of each place; an
## empty piece is no walk at all, so it never stops (below). A place
## between a surrogate pair's two units, which UTF-8 can't hold apart,
## isn't compiled yet: the walk passes it, and the routine stops the run as
## a trap of kava's does, Printing.roc's trap routine (`trap`) writing
## `cut_text` (at `cut`) and exiting 1.
slice_instructions : {
	allocate : U64,
	trap : U64,
	cut : U64,
} -> List(Wasm.Instruction)
slice_instructions = |{ allocate, trap, cut }| {
	start = 1
	end = 2
	text = 3
	from = 4
	to = 5
	place = 6
	seen = 7
	from_byte = 8
	count = 9
	made = 10
	units = 11
	# The index in the `f64` local `index` made a place, an `i32` in `into`.
	clamped = |index, into| [
		LocalGet(index),
		F64Trunc,
		F64Const(0.0),
		LocalGet(index),
		LocalGet(index),
		F64Eq,
		Select,
		LocalSet(index),
		LocalGet(units),
		LocalGet(index),
		F64Add,
		F64Const(0.0),
		F64Max,
		LocalGet(index),
		LocalGet(units),
		F64Min,
		LocalGet(index),
		F64Const(0.0),
		F64Lt,
		Select,
		I32TruncF64U,
		LocalSet(into),
	]
	# The walk on from byte `place`, `seen` units before it, a character at a
	# time to the place in local `unit`: a lead byte's character is 1 unit, 2
	# from 0xF0, and 1 byte, 2 from 0xC0, 3 from 0xE0, 4 from 0xF0. `count`
	# holds the lead byte. Past the place, it was inside a pair: the stop.
	walked = |unit| [
		Block(Empty),
		Loop(Empty),
		LocalGet(seen),
		LocalGet(unit),
		I32GeU,
		BrIf(1),
		LocalGet(text),
		LocalGet(place),
		I32Add,
		I32Load8U(text_byte),
		LocalSet(count),
		LocalGet(seen),
		I32Const(1),
		I32Add,
		LocalGet(count),
		I32Const(0xF0),
		I32GeU,
		I32Add,
		LocalSet(seen),
		LocalGet(place),
		I32Const(1),
		I32Add,
		LocalGet(count),
		I32Const(0xC0),
		I32GeU,
		I32Add,
		LocalGet(count),
		I32Const(0xE0),
		I32GeU,
		I32Add,
		LocalGet(count),
		I32Const(0xF0),
		I32GeU,
		I32Add,
		LocalSet(place),
		Br(0),
		End,
		End,
		LocalGet(seen),
		LocalGet(unit),
		I32Ne,
		If(Empty),
		I32Const(cut.to_i32_wrap()),
		I32Const(Strings.cut_text.count_utf8_bytes().to_i32_wrap()),
		F64Const(0.0),
		I32Const(0),
		I32Const(0),
		I32Const(0),
		Call(trap),
		End,
	]
	List.join([
		[
			LocalGet(0),
			I32WrapI64,
			LocalTee(text),
			I64Load(units_word),
			F64ConvertI64U,
			LocalSet(units),
		],
		clamped(start, from),
		clamped(end, to),
		[
			LocalGet(to),
			LocalGet(from),
			LocalGet(to),
			LocalGet(from),
			I32GtU,
			Select,
			LocalSet(to),
		],
		# ASCII, a byte a unit, or an empty piece, which no walk can find inside a
		# pair: JavaScript's `slice(2, 2)` of "a😀b" is "".
		[
			LocalGet(text),
			I32Load(word),
			LocalGet(text),
			I64Load(units_word),
			I32WrapI64,
			I32Eq,
			LocalGet(to),
			LocalGet(from),
			I32Eq,
			I32Or,
			If(Empty),
			LocalGet(from),
			LocalSet(from_byte),
			LocalGet(to),
			LocalGet(from),
			I32Sub,
			LocalSet(count),
			Else,
		],
		walked(from),
		[LocalGet(place), LocalSet(from_byte)],
		walked(to),
		[
			LocalGet(place),
			LocalGet(from_byte),
			I32Sub,
			LocalSet(count),
			End,
		],
		Strings.block_size_instructions([LocalGet(count)]),
		[
			Call(allocate),
			LocalTee(made),
			LocalGet(count),
			I64ExtendI32U,
			I64Store(length_word),
		],
		[
			LocalGet(made),
			LocalGet(to),
			LocalGet(from),
			I32Sub,
			I64ExtendI32U,
			I64Store(units_word),
		],
		[
			LocalGet(made),
			text_start,
			I32Add,
			LocalGet(text),
			text_start,
			I32Add,
			LocalGet(from_byte),
			I32Add,
			LocalGet(count),
			MemoryCopy,
		],
		boxed_instructions(made),
	])
}

## A string's bytes, then a separator's one byte, handed to `write`.
handed_instructions : { write : U64, separator : U64 } -> List(Wasm.Instruction)
handed_instructions = |{ write, separator }| {
	text = 1
	[
		LocalGet(0),
		I32WrapI64,
		LocalTee(text),
		text_start,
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

## The byte `ahead` bytes past byte `place` of the text at `text`, an `i32`.
byte_instructions : {
	text : U64,
	place : U64,
	ahead : U64,
} -> List(Wasm.Instruction)
byte_instructions = |{ text, place, ahead }| [
	LocalGet(text),
	LocalGet(place),
	I32Add,
	I32Load8U({ align: 0, offset: StringLayout.text_offset + ahead }),
]

## The step past the character whose lead byte is in `lead`: `seen` its
## UTF-16 units on (1, 2 from a lead 0xF0), and `place` its bytes (1, 2
## from 0xC0, 3 from 0xE0, 4 from 0xF0), `slice`'s walk.
past_character_instructions : {
	lead : U64,
	seen : U64,
	place : U64,
} -> List(Wasm.Instruction)
past_character_instructions = |{ lead, seen, place }| [
	LocalGet(seen),
	I32Const(1),
	I32Add,
	LocalGet(lead),
	I32Const(0xF0),
	I32GeU,
	I32Add,
	LocalSet(seen),
	LocalGet(place),
	I32Const(1),
	I32Add,
	LocalGet(lead),
	I32Const(0xC0),
	I32GeU,
	I32Add,
	LocalGet(lead),
	I32Const(0xE0),
	I32GeU,
	I32Add,
	LocalGet(lead),
	I32Const(0xF0),
	I32GeU,
	I32Add,
	LocalSet(place),
]

## A string's `charCodeAt(index)`: the index NaN 0, else truncated; outside 0 to
## s's units, NaN. A string of only ASCII (its two counts the same) is its
## byte there; any other is walked a character at a time to the one holding
## the unit, then decoded from UTF-8: a character past U+FFFF answers its
## high surrogate at its first unit and its low at its second, as
## JavaScript's two units of it.
unit_code_instructions : List(Wasm.Instruction)
unit_code_instructions = {
	index = 1
	text = 2
	unit = 3
	place = 4
	seen = 5
	lead = 6
	next = 7
	low6 = |ahead| byte_instructions({ text, place, ahead }).concat([I32Const(0x3F), I32And])
	List.join([
		[
			LocalGet(0),
			I32WrapI64,
			LocalSet(text),
			LocalGet(index),
			F64Trunc,
			F64Const(0.0),
			LocalGet(index),
			LocalGet(index),
			F64Eq,
			Select,
			LocalTee(index),
			F64Const(0.0),
			F64Lt,
			LocalGet(index),
			LocalGet(text),
			I64Load(units_word),
			F64ConvertI64U,
			F64Ge,
			I32Or,
			If(Empty),
			F64Const(0.0 / 0.0),
			Return,
			End,
			LocalGet(index),
			I32TruncF64U,
			LocalSet(unit),
			# ASCII: a byte a unit.
			LocalGet(text),
			I64Load(length_word),
			LocalGet(text),
			I64Load(units_word),
			I64Eq,
			If(Empty),
			LocalGet(text),
			LocalGet(unit),
			I32Add,
			I32Load8U(text_byte),
			F64ConvertI32U,
			Return,
			End,
			# The walk to the character holding the unit.
			Block(Empty),
			Loop(Empty),
		],
		byte_instructions({ text, place, ahead: 0 }),
		[
			LocalSet(lead),
			LocalGet(seen),
			I32Const(1),
			I32Add,
			LocalGet(lead),
			I32Const(0xF0),
			I32GeU,
			I32Add,
			LocalTee(next),
			LocalGet(unit),
			I32GtU,
			BrIf(1),
		],
		past_character_instructions({ lead, seen, place }),
		[
			Br(0),
			End,
			End,
			LocalGet(lead),
			I32Const(0x80),
			I32LtU,
			If(Empty),
			LocalGet(lead),
			F64ConvertI32U,
			Return,
			End,
			LocalGet(lead),
			I32Const(0xE0),
			I32LtU,
			If(Empty),
			LocalGet(lead),
			I32Const(0x1F),
			I32And,
			I32Const(6),
			I32Shl,
		],
		low6(1),
		[
			I32Or,
			F64ConvertI32U,
			Return,
			End,
			LocalGet(lead),
			I32Const(0xF0),
			I32LtU,
			If(Empty),
			LocalGet(lead),
			I32Const(0x0F),
			I32And,
			I32Const(12),
			I32Shl,
		],
		low6(1),
		[I32Const(6), I32Shl, I32Or],
		low6(2),
		[
			I32Or,
			F64ConvertI32U,
			Return,
			End,
			# Past U+FFFF: the code point less 0x10000, in `next`.
			LocalGet(lead),
			I32Const(0x07),
			I32And,
			I32Const(18),
			I32Shl,
		],
		low6(1),
		[I32Const(12), I32Shl, I32Or],
		low6(2),
		[I32Const(6), I32Shl, I32Or],
		low6(3),
		[
			I32Or,
			I32Const(0x10000),
			I32Sub,
			LocalSet(next),
			LocalGet(unit),
			LocalGet(seen),
			I32Eq,
			If(Empty),
			LocalGet(next),
			I32Const(10),
			I32ShrU,
			I32Const(0xD800),
			I32Add,
			F64ConvertI32U,
			Return,
			End,
			LocalGet(next),
			I32Const(0x3FF),
			I32And,
			I32Const(0xDC00),
			I32Add,
			F64ConvertI32U,
		],
	])
}

## A string's `indexOf(sought, from)`: `from` NaN 0, else truncated and held to 0
## to s's units. An empty `sought` is `from`. Else s is walked a character
## at a time, its units counted, and at each character at or past `from`
## sought's bytes are compared with s's there; the first whole match
## answers its count of units, and a walk past the last place sought fits
## answers -1. A `from` between a surrogate pair's two units starts at the
## character after it, where JavaScript's first match can be too, since
## sought, UTF-8, starts with a character.
search_instructions : List(Wasm.Instruction)
search_instructions = {
	from = 2
	text = 3
	sought = 4
	count = 5
	size = 6
	place = 7
	seen = 8
	lead = 9
	offset = 10
	start = 11
	List.join([
		[
			LocalGet(0),
			I32WrapI64,
			LocalTee(text),
			I32Load(word),
			LocalSet(size),
			LocalGet(1),
			I32WrapI64,
			LocalTee(sought),
			I32Load(word),
			LocalSet(count),
			LocalGet(from),
			F64Trunc,
			F64Const(0.0),
			LocalGet(from),
			LocalGet(from),
			F64Eq,
			Select,
			F64Const(0.0),
			F64Max,
			LocalGet(text),
			I64Load(units_word),
			F64ConvertI64U,
			F64Min,
			I32TruncF64U,
			LocalSet(start),
			LocalGet(count),
			I32Eqz,
			If(Empty),
			LocalGet(start),
			I64ExtendI32U,
			Return,
			End,
			Block(Empty),
			Loop(Empty),
			LocalGet(place),
			LocalGet(count),
			I32Add,
			LocalGet(size),
			I32GtU,
			BrIf(1),
		],
		byte_instructions({ text, place, ahead: 0 }),
		[
			LocalSet(lead),
			LocalGet(seen),
			LocalGet(start),
			I32GeU,
			If(Empty),
			I32Const(0),
			LocalSet(offset),
			Block(Empty),
			Loop(Empty),
			LocalGet(offset),
			LocalGet(count),
			I32GeU,
			If(Empty),
			LocalGet(seen),
			I64ExtendI32U,
			Return,
			End,
			LocalGet(text),
			LocalGet(place),
			I32Add,
			LocalGet(offset),
			I32Add,
			I32Load8U(text_byte),
			LocalGet(sought),
			LocalGet(offset),
			I32Add,
			I32Load8U(text_byte),
			I32Ne,
			BrIf(1),
			LocalGet(offset),
			I32Const(1),
			I32Add,
			LocalSet(offset),
			Br(0),
			End,
			End,
			End,
		],
		past_character_instructions({ lead, seen, place }),
		[
			Br(0),
			End,
			End,
			I64Const(-1),
		],
	])
}

## `character(s, place)`: the character whose lead byte is at byte `place`
## of s, 1 to 4 bytes (1, 2 from 0xC0, 3 from 0xE0, 4 from 0xF0) and 1 or 2
## units (2 from 0xF0), copied to a new string sized to its class
## (`block_size_instructions`), boxed.
character_instructions : U64 -> List(Wasm.Instruction)
character_instructions = |allocate| {
	place = 1
	text = 2
	lead = 3
	count = 4
	made = 5
	List.join([
		[LocalGet(0), I32WrapI64, LocalSet(text)],
		byte_instructions({ text, place, ahead: 0 }),
		[
			LocalTee(lead),
			I32Const(0xC0),
			I32GeU,
			I32Const(1),
			I32Add,
			LocalGet(lead),
			I32Const(0xE0),
			I32GeU,
			I32Add,
			LocalGet(lead),
			I32Const(0xF0),
			I32GeU,
			I32Add,
			LocalSet(count),
		],
		Strings.block_size_instructions([LocalGet(count)]),
		[
			Call(allocate),
			LocalTee(made),
			LocalGet(count),
			I64ExtendI32U,
			I64Store(length_word),
			LocalGet(made),
			LocalGet(lead),
			I32Const(0xF0),
			I32GeU,
			I32Const(1),
			I32Add,
			I64ExtendI32U,
			I64Store(units_word),
			LocalGet(made),
			text_start,
			I32Add,
			LocalGet(text),
			text_start,
			I32Add,
			LocalGet(place),
			I32Add,
			LocalGet(count),
			MemoryCopy,
		],
		boxed_instructions(made),
	])
}

## The reads are as many as their names, each routine's locals past its
## parameters, so the name section names each one.
expect {
	reads = Strings.reads_routines(0)
	reads.len() == Strings.reads_names.len() and reads.all(|routine| !routine.locals.is_empty())
}

## The constants are laid out from address 8, each at a multiple of 8, in
## StringLayout.roc's layout.
expect {
	made = Strings.constants(["", "abcdefghi"])
	made.places.map(|each| each.at) == [8, 24] and made.bytes.len() == 48
}

## A constant's units word counts UTF-16's units: "é😀" is 6 bytes, 3 units.
expect {
	made = Strings.constants(["é😀"])
	made.bytes.take_first(16) == [6, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0]
}

## The tag is Boxing's, 0xFFFA in the top 16 bits.
expect Strings.tag_bits.to_u64_wrap() == 0xFFFA000000000000

## The scratch string's address is formed by `number_joined_routine` alone:
## no other routine holds it, as an address or boxed, so no string the program holds
## can be the scratch, and at most one number's text is alive at a time.
expect {
	scratch = 4144
	made = Strings.routines({
		first: 100,
		heap: 0,
		table: 4000,
		write: 50,
		number_text: 60,
		space: 12,
		newline: 13,
		scratch,
		trap: 70,
		cut: scratch + Strings.scratch_bytes,
	})
	end = scratch + Strings.scratch_bytes
	inside = |value| value >= scratch.to_i32_wrap() and value < end.to_i32_wrap()
	holds = |routine|
		routine.instructions.any(
			|instruction|
				match instruction {
					I32Const(value) => inside(value)
					I64Const(value) => value == Strings.boxed_bits(scratch)
					_ => False
				},
		)
	numbered = made.map_with_index(|routine, index| (holds(routine), index))
	holders = numbered.keep_if(|(held, _)| held).map(|(_, index)| index)
	holders == [Strings.number_joined_routine]
}
