## This module is the WebAssembly runtime's arrays: their layout in linear
## memory and the routines the lowering (wasm/roc/Lower.roc) calls, each
## plain Roc data, `List(Wasm.Instruction)`, as Strings.roc's are, and the
## mark of an array's items, which the lowering keeps in the array's kind.
##
## **An array is js-x86's array** (x86/roc/Heap.roc, x86/roc/Runtime.roc's
## `container_items`). Its block starts with the heap's 8-byte header: the
## block's kind code in the top 16 bits (15 an Int32Array, every item a whole
## number of 32 bits and never -0; 14 a NumbersArray, every item a double;
## 3 the items' own block once they outgrow the record) and the bytes asked
## in the low 47. Past the header is the record, which the array's value
## points at: its length, its capacity and its items' address, 8 bytes each,
## then room for its first items, at least 4. An item is 8 bytes, a number
## its double's bits. A value that is an array is NaN-boxed with Boxing's tag
## 0xFFFB and the record's address, an `i64`.
##
## **An array of numbers' element kind is not kept**: `new` writes Int32
## and no store changes it, though js-x86 lowers it to Numbers at the first
## item that isn't a whole number of 32 bits. Nothing in a module reads it
## (each item is read as its mark says), and keeping it cost a call at
## every store. An array
## of values (Heap.roc's kind 2, Array) is one whose items are strings,
## booleans, arrays or objects, NaN-boxed as Boxing boxes every value; its
## routines are `value_item_routine`, `value_store_routine` and
## `value_push_routine`, and every store
## of an item sets its kind to Values, as js-x86's first store of a value
## that isn't a number does. An empty literal starts as Int32, as js-x86's.
##
## **An array's items' mark** is the lowering's knowledge of what every item
## holds, kept in the array's kind so kinds compare by `==`: `n` for numbers
## (an array of numbers), else an object's field's mark
## (wasm/roc/Objects.roc: `t`, `b`, `[items]`, `{shape}`), so an array of
## objects of one shape reads back each item as that shape. Every item of an
## array holds what its mark says, so a store of anything else is refused
## before the module is made; an array of mixed kinds is refused. While the
## lowering gathers the kinds, an empty literal's items are `pending_mark`'s
## until a push or a store onto it names them (Lower.roc's hints).
##
## **A full array grows as js-x86's does**: its items are copied to a block
## that holds twice its capacity (`push`, and `reserve` the room asked),
## each block the least power of two that fits, its room all of it past the
## header, so a freed block serves the next growth of its size.
## **The old items' block is freed** (Strings.roc's `free`) when it is a
## block of its own, not the room inside the record's block (the first
## items, at the record + 24), and the module frees at all (`Frees`). It is
## safe because the record's items word is the only place that holds the
## block's address: `new`, `push` and `reserve` alone write it, and every
## reader (the routines here, and Lower.roc's in-line item reads, stores,
## for-of steps and span tests) loads it from the record and uses it at
## once, with no call between, so after the new address is stored nothing
## can reach the old block.
##
## **An index outside the array traps.** node reads one as `undefined` and
## writes one past the end as a hole, neither of which an array of numbers
## holds, so `item` traps for any index that isn't a whole number below the
## length, and `store` for one that isn't below it or at it (at the length
## it is a `push`). A trap ends the run with node's RuntimeError, never a
## wrong value.
import Strings
import Wasm

Arrays :: [].{

	## `new(count)`: an array of `count` items (`i32`), its record allocated
	## with room for at least 4, its length set and its kind Int32; the
	## caller stores the items. It answers the boxed array.
	new_routine : U64
	new_routine = 0

	## `item(array, index)`: the item at a whole index below the length, an
	## `f64`, else a trap.
	item_routine : U64
	item_routine = 1

	## `store(array, index, x)`: `x` stored at the index, or pushed when
	## the index is the length, and answered; any other index traps.
	store_routine : U64
	store_routine = 2

	## `push(array, x)`: `x` after the last item, the items moved to twice
	## the room when they are full, and the new length answered, an `f64`.
	push_routine : U64
	push_routine = 3

	## `value_item_routine(array, index)`: `item_routine`'s, the item a
	## boxed `i64`.
	value_item_routine : U64
	value_item_routine = 4

	## `value_store_routine(array, index, x)`: `store_routine`'s, `x` a boxed
	## `i64`, the kind set to Values.
	value_store_routine : U64
	value_store_routine = 5

	## `value_push_routine(array, x)`: `push_routine`'s, `x` a boxed `i64`,
	## the kind set to Values.
	value_push_routine : U64
	value_push_routine = 6

	## `byte_item_routine(array, index)`: `item_routine`'s for an array of
	## booleans, one byte an item, the item an `i32`, 0 or 1.
	byte_item_routine : U64
	byte_item_routine = 7

	## `byte_store_routine(array, index, x)`: `store_routine`'s for an array of
	## booleans, `x` an `i32`.
	byte_store_routine : U64
	byte_store_routine = 8

	## `byte_push_routine(array, x)`: `push_routine`'s for an array of
	## booleans, `x` an `i32`.
	byte_push_routine : U64
	byte_push_routine = 9

	## `reserve_routine(array, count, shift)`: the array's room made at least
	## its length and `count` (an `i64`) items of 2^`shift` bytes, its items
	## copied to a block of exactly that room when they have less; a presized
	## loop's (Lower.roc's `presize_added`). Its length is left.
	reserve_routine : U64
	reserve_routine = 10

	## Whether a module's growth routines free the block they leave
	## (`Freeing`, with Strings.roc's `free`), or keep it (`Kept`): a module
	## with exports keeps every block, since its page sets the heap's address
	## back between calls without the free lists, and may hold a view of an
	## array's items across calls (wasm/README.md).
	Frees : [Freeing(U64), Kept]

	## The code that frees a container's old block, whose address is the
	## `place` word of the record in local `record`, when it isn't the room
	## `inline` bytes past the record, the block's bytes being 8 (its header)
	## and what `size_instructions` leave. Local `old` is the routine's own scratch.
	old_freed_instructions : {
		free : Arrays.Frees,
		record : U64,
		old : U64,
		place : Wasm.MemoryArgument,
		inline : I32,
		size_instructions : List(Wasm.Instruction),
	} -> List(Wasm.Instruction)
	old_freed_instructions = |
		{
			free,
			record,
			old,
			place,
			inline,
			size_instructions,
		},
	|
		match free {
			Kept => []
			Freeing(routine) =>
				List.join([
					[
						LocalGet(record),
						I32Load(place),
						LocalTee(old),
						LocalGet(record),
						I32Const(inline),
						I32Add,
						I32Ne,
						If(Empty),
					],
					[LocalGet(old), I32Const(8), I32Sub],
					size_instructions,
					[
						I32Const(8),
						I32Add,
						Call(routine),
						End,
					],
				])
		}

	## Where an array's first items sit past its record: the room inside the
	## record's own block.
	inline_room : I32
	inline_room = 24

	## The code that frees an array or an object a literal made, whose boxed
	## value is in the `i64` local `value` (0 when the literal hasn't run):
	## first its items' or entries' block, when it is one of its own (not the
	## room `inline` bytes past the record), then the record's block. Each
	## block's size is the bytes its header says were asked (the low word,
	## which every maker writes: `new`, `push`, `reserve` and Objects.roc's
	## `new` and `grow`; a kind's store changes the top bytes alone) and the
	## header's 8, so a block that came off a larger class's list is filed one
	## class down, never above its size. Lower.roc's rule O1 places it.
	owned_freed_instructions : {
		free : U64,
		value : U64,
		inline : I32,
	} -> List(Wasm.Instruction)
	owned_freed_instructions = |{ free, value, inline }| {
		record = [LocalGet(value), I32WrapI64]
		items = record.append(I32Load(Arrays.items_place))
		# The block's header and its size, given the code leaving its payload.
		freed = |payload|
			List.join([
				payload,
				[I32Const(8), I32Sub],
				payload,
				[
					I32Const(8),
					I32Sub,
					I32Load({ align: 2, offset: 0 }),
					I32Const(8),
					I32Add,
					Call(free),
				],
			])
		made = [
			LocalGet(value),
			I64Eqz,
			I32Eqz,
			If(Empty),
		]
		own_block = [
			I32Const(inline),
			I32Add,
			I32Ne,
			If(Empty),
		]
		List.join([
			made,
			items,
			record,
			own_block,
			freed(items),
			[End],
			freed(record),
			[End],
		])
	}

	## How many routines `routines` gives; the objects' (wasm/roc/Objects.roc)
	## follow them.
	routines_count : U64
	routines_count = 11

	## The mark of an array of booleans' items, whose items are one byte each.
	booleans_mark : Str
	booleans_mark = "b"

	## How far an item's index is shifted to its place in an array of this
	## mark: 0 for booleans, one byte an item; 3 for any other, 8 bytes.
	item_shift : Str -> I32
	item_shift = |mark| if mark == Arrays.booleans_mark {
		0
	} else {
		value_shift
	}

	## The mark of an array of numbers' items.
	numbers_mark : Str
	numbers_mark = "n"

	## The mark an empty literal's items have while the lowering gathers
	## kinds, by the literal's code and place: `?<code>.<place>;`, which no
	## other mark holds.
	pending_mark : { code : U64, at : U64 } -> Str
	pending_mark = |{ code, at }| "?${code.to_str()}.${at.to_str()};"

	## Whether a mark, or a mark inside it, is still pending.
	is_pending : Str -> Bool
	is_pending = |mark| mark.contains("?")

	## A text (a mark or a shape) with each pending mark a hint names put
	## as the hint's mark.
	marks_resolved : Str, List({ site : Str, mark : Str }) -> Str
	marks_resolved = |text, hints| {
		if !Arrays.is_pending(text) {
			return text
		}
		hints.fold(text, |made, hint| Str.join_with(made.split_on(hint.site), hint.mark))
	}

	## The routine for an array of these items that does what the numbers'
	## routine `number` does (`item_routine`, `store_routine` or
	## `push_routine`): that one for numbers, its value twin for any other.
	routine_of : { mark : Str, number : U64 } -> U64
	routine_of = |{ mark, number }|
		if mark == Arrays.numbers_mark {
			number
		} else if mark == Arrays.booleans_mark {
			number + Arrays.byte_item_routine - Arrays.item_routine
		} else {
			number + Arrays.value_item_routine - Arrays.item_routine
		}

	## The code that loads the item at the address on the stack as its wasm
	## value: a number's double, a boolean's byte, any other's boxed `i64`.
	item_load_instructions : Str -> List(Wasm.Instruction)
	item_load_instructions = |mark| if mark == Arrays.numbers_mark {
		[F64Load(Arrays.item_place)]
	} else if mark == Arrays.booleans_mark {
		[I32Load8U(byte_place)]
	} else {
		[I64Load(Arrays.item_place)]
	}

	## The code that stores a literal's items, each's wasm value made by its
	## code in `items`, in the new array in local `array`: a number's double,
	## a value's boxed bits, the kind of an array of values set to Values
	## first.
	literal_instructions : {
		array : U64,
		mark : Str,
		items : List(List(Wasm.Instruction)),
	} -> List(Wasm.Instruction)
	literal_instructions = |{ array, mark, items }| {
		record = [LocalGet(array), I32WrapI64]
		numbers = mark == Arrays.numbers_mark
		booleans = mark == Arrays.booleans_mark
		var $out = if numbers or booleans or items.is_empty() {
			[]
		} else {
			record.concat(values_kind_instructions)
		}
		for index in 0..<items.len() {
			item_code = items.get(index) ?? []
			value = record.concat(item_code)
			stored = if numbers {
				value.append(F64Store({ align: 3, offset: 24 + 8 * index }))
			} else if booleans {
				value.append(I32Store8({ align: 0, offset: 24 + index }))
			} else {
				value.append(I64Store({ align: 3, offset: 24 + 8 * index }))
			}
			$out = $out.concat(stored)
		}
		$out
	}

	## `false_bits`, Boxing's: the tag 0xFFF9 and the payload 2 (true's is
	## 3).
	false_bits : I64
	false_bits = Arrays.header_bits(0xFFF9) + 2

	## The bits an array's record address is or-ed with to box it, Boxing's
	## `tag_bits(array_tag)`.
	tag_bits : I64
	tag_bits = Arrays.header_bits(array_tag)

	## A code in a word's top 16 bits: a block kind's in a header, or a tag
	## in a boxed value.
	header_bits : I64 -> I64
	header_bits = |code| (code.to_u64_wrap() * 0x1000000000000).to_i64_wrap()

	## The length word's place in a record.
	length_place : Wasm.MemoryArgument
	length_place = { align: 3, offset: 0 }

	## The low 32 bits of the items' address, in a record.
	items_place : Wasm.MemoryArgument
	items_place = { align: 2, offset: 16 }

	## An item at its address.
	item_place : Wasm.MemoryArgument
	item_place = { align: 3, offset: 0 }

	## The routines, in the order of their numbers above, given where the
	## module puts them: `first`, the first array routine's function index,
	## `allocate`, Strings' allocator's, and whether the growths free (`free`).
	routines : {
		first : U64,
		allocate : U64,
		free : Arrays.Frees,
	} -> List(Strings.Routine)
	routines = |{ first, allocate, free }| {
		push = first + Arrays.push_routine
		value_push = first + Arrays.value_push_routine
		byte_push = first + Arrays.byte_push_routine
		numbers_kept = |_, _| []
		numbers_stored = F64Store(Arrays.item_place)
		bytes_stored = I32Store8(byte_place)
		values_stored = I64Store(Arrays.item_place)
		values_kept = |record, _| [LocalGet(record)].concat(values_kind_instructions)
		[
			{
				signature: { parameters: [I32], results: [I64] },
				locals: [I32, I32, I32, I32],
				instructions: new_instructions(allocate),
			},
			{
				signature: { parameters: [I64, F64], results: [F64] },
				locals: [I32],
				instructions: reading_instructions({ shift: 3, load: F64Load(Arrays.item_place) }),
			},
			{
				signature: { parameters: [I64, F64, F64], results: [F64] },
				locals: [I32],
				instructions: storing_instructions({
					kept: numbers_kept,
					store: numbers_stored,
					push,
					shift: value_shift,
				}),
			},
			{
				signature: { parameters: [I64, F64], results: [F64] },
				locals: [I32, I32, I32, I32, I32, I32],
				instructions: appending_instructions({
					kept: numbers_kept,
					store: numbers_stored,
					allocate,
					free,
					shift: value_shift,
				}),
			},
			{
				signature: { parameters: [I64, F64], results: [I64] },
				locals: [I32],
				instructions: reading_instructions({
					shift: value_shift,
					load: I64Load(Arrays.item_place),
				}),
			},
			{
				signature: { parameters: [I64, F64, I64], results: [I64] },
				locals: [I32],
				instructions: storing_instructions({
					kept: values_kept,
					store: values_stored,
					push: value_push,
					shift: value_shift,
				}),
			},
			{
				signature: { parameters: [I64, I64], results: [F64] },
				locals: [I32, I32, I32, I32, I32, I32],
				instructions: appending_instructions({
					kept: values_kept,
					store: values_stored,
					allocate,
					free,
					shift: value_shift,
				}),
			},
			{
				signature: { parameters: [I64, F64], results: [I32] },
				locals: [I32],
				instructions: reading_instructions({ shift: 0, load: I32Load8U(byte_place) }),
			},
			{
				signature: { parameters: [I64, F64, I32], results: [I32] },
				locals: [I32],
				instructions: storing_instructions({
					kept: numbers_kept,
					store: bytes_stored,
					push: byte_push,
					shift: 0,
				}),
			},
			{
				signature: { parameters: [I64, I32], results: [F64] },
				locals: [I32, I32, I32, I32, I32, I32],
				instructions: appending_instructions({
					kept: numbers_kept,
					store: bytes_stored,
					allocate,
					free,
					shift: 0,
				}),
			},
			{
				signature: { parameters: [I64, I64, I32], results: [] },
				locals: [I32, I32, I32, I32, I32, I32],
				instructions: reserving_instructions({ allocate, free }),
			},
		]
	}
}

## `reserve(array, count, shift)` (`reserve_routine`): when the length and
## `count` pass the room, a block of the least power of two that holds that
## room and its header (`class_payload_instructions`), the items copied in,
## its address and its whole room stored.
reserving_instructions : { allocate : U64, free : Arrays.Frees } -> List(Wasm.Instruction)
reserving_instructions = |{ allocate, free }| {
	array = 0
	count = 1
	shift = 2
	record = 3
	length = 4
	wanted = 5
	asked = 6
	items = 7
	old = 8
	List.join([
		[LocalGet(array), I32WrapI64, LocalSet(record)],
		[
			LocalGet(record),
			I32Load({ align: 2, offset: 0 }),
			LocalTee(length),
			LocalGet(count),
			I32WrapI64,
			I32Add,
			LocalTee(wanted),
			LocalGet(record),
			I32Load({ align: 2, offset: 8 }),
			I32GtU,
			If(Empty),
		],
		[
			LocalGet(wanted),
			LocalGet(shift),
			I32Shl,
			I32Const(8),
			I32Add,
			LocalSet(asked),
		],
		class_payload_instructions(asked),
		[
			LocalTee(asked),
			I32Const(8),
			I32Add,
			Call(allocate),
			LocalTee(items),
			I64Const(Arrays.header_bits(items_code)),
			LocalGet(asked),
			I64ExtendI32U,
			I64Or,
			I64Store(record_word(0)),
		],
		[
			LocalGet(items),
			I32Const(8),
			I32Add,
			LocalTee(items),
			LocalGet(record),
			I32Load(Arrays.items_place),
			LocalGet(length),
			LocalGet(shift),
			I32Shl,
			MemoryCopy,
		],
		Arrays.old_freed_instructions({
			free,
			record,
			old,
			place: Arrays.items_place,
			inline: 24,
			size_instructions: [
				LocalGet(record),
				I32Load({ align: 2, offset: 8 }),
				LocalGet(shift),
				I32Shl,
			],
		}),
		[
			LocalGet(record),
			LocalGet(items),
			I64ExtendI32U,
			I64Store(record_word(16)),
			LocalGet(record),
			LocalGet(asked),
			LocalGet(shift),
			I32ShrU,
			I64ExtendI32U,
			I64Store(record_word(8)),
			End,
		],
	])
}

## The code that leaves the bytes past the header of the block a growth
## asks for, given the bytes it needs, its header's 8 among them, in local
## `asked`: the least power of two at least that, less the header. **Every
## items block is a power of two**, so the room past its header is its
## whole, and its free (`old_freed_instructions`, its room's bytes and 8)
## files it under its own class, the one the next growth of that size asks
## of `allocate`.
class_payload_instructions : U64 -> List(Wasm.Instruction)
class_payload_instructions = |asked| [
	I32Const(1),
	I32Const(32),
	LocalGet(asked),
	I32Const(1),
	I32Sub,
	I32Clz,
	I32Sub,
	I32Shl,
	I32Const(8),
	I32Sub,
]

## A boolean item at its address, one byte.
byte_place : Wasm.MemoryArgument
byte_place = { align: 0, offset: 0 }

array_tag : I64
array_tag = 0xFFFB

## The kind codes of Heap.roc's `BlockKind`s, in a header's top 16 bits.
whole_kind_code : I64
whole_kind_code = 15

items_code : I64
items_code = 3

## Heap.roc's Array: an array whose items are values.
values_code : I32
values_code = 2

## How far a value item's index is shifted to its place: 8 bytes an item.
value_shift : I32
value_shift = 3

## The code that sets the kind of the record whose address is on the stack
## to Values, its header's byte 6.
values_kind_instructions : List(Wasm.Instruction)
values_kind_instructions = [
	I32Const(2),
	I32Sub,
	I32Const(values_code),
	I32Store8({ align: 0, offset: 0 }),
]

## A word of a record, whole.
record_word : U64 -> Wasm.MemoryArgument
record_word = |offset| { align: 3, offset }

## The code that leaves the address of item `index` (an `f64` known to be a
## whole number below 2^32 in its local) of the record in `record`.
item_address_instructions : {
	record : U64,
	index : U64,
	shift : I32,
} -> List(Wasm.Instruction)
item_address_instructions = |{ record, index, shift }| [
	LocalGet(record),
	I32Load(Arrays.items_place),
	LocalGet(index),
	I32TruncF64U,
	I32Const(shift),
	I32Shl,
	I32Add,
]

## The code that leaves 1 when the `f64` in `index` is a whole number, not
## below 0 and below the length of the record in `record`. NaN fails every
## compare; -0 passes, as node reads `a[-0]` as `a[0]`.
inside_instructions : { record : U64, index : U64 } -> List(Wasm.Instruction)
inside_instructions = |{ record, index }| [
	LocalGet(index),
	F64Const(0.0),
	F64Ge,
	LocalGet(index),
	LocalGet(record),
	I64Load(Arrays.length_place),
	F64ConvertI64U,
	F64Lt,
	I32And,
	LocalGet(index),
	F64Trunc,
	LocalGet(index),
	F64Eq,
	I32And,
]

## `new(count)`: the record's room `max(count, 4)` items, its block the
## header and 24 + 8 room bytes asked.
new_instructions : U64 -> List(Wasm.Instruction)
new_instructions = |allocate| {
	count = 0
	room = 1
	asked = 2
	block = 3
	record = 4
	[
		LocalGet(count),
		I32Const(4),
		LocalGet(count),
		I32Const(4),
		I32GtU,
		Select,
		LocalTee(room),
	]
		.concat([
			I32Const(3),
			I32Shl,
			I32Const(24),
			I32Add,
			LocalTee(asked),
			I32Const(8),
			I32Add,
			Call(allocate),
			LocalTee(block),
		])
		.concat([
			I64Const(Arrays.header_bits(whole_kind_code)),
			LocalGet(asked),
			I64ExtendI32U,
			I64Or,
			I64Store(record_word(0)),
		])
		.concat([
			LocalGet(block),
			I32Const(8),
			I32Add,
			LocalTee(record),
			LocalGet(count),
			I64ExtendI32U,
			I64Store(record_word(0)),
		])
		.concat([
			LocalGet(record),
			LocalGet(room),
			I64ExtendI32U,
			I64Store(record_word(8)),
		])
		.concat([
			LocalGet(record),
			LocalGet(record),
			I32Const(24),
			I32Add,
			I64ExtendI32U,
			I64Store(record_word(16)),
		])
		.concat([
			LocalGet(record),
			I64ExtendI32U,
			I64Const(Arrays.tag_bits),
			I64Or,
		])
}

## `item(array, index)` and `value_item_routine`'s: the trap unless the
## index is inside, then the item at the index shifted by `shift`, loaded by
## `load`.
reading_instructions : { shift : I32, load : Wasm.Instruction } -> List(Wasm.Instruction)
reading_instructions = |{ shift, load }| {
	array = 0
	index = 1
	record = 2
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(inside_instructions({ record, index }))
		.concat([I32Eqz, If(Empty), Unreachable, End])
		.concat(item_address_instructions({ record, index, shift }))
		.append(load)
}

## `store(array, index, x)`: inside, the kind kept (`kept`, given the
## record's local and `x`'s) and `x` stored by `store`; at the length,
## `push`; anywhere else, the trap.
storing_instructions : {
	kept : U64, U64 -> List(Wasm.Instruction),
	store : Wasm.Instruction,
	push : U64,
	shift : I32,
} -> List(Wasm.Instruction)
storing_instructions = |{ kept, store, push, shift }| {
	array = 0
	index = 1
	x = 2
	record = 3
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(inside_instructions({ record, index }))
		.append(If(Empty))
		.concat(kept(record, x))
		.concat(item_address_instructions({ record, index, shift }))
		.concat([
			LocalGet(x),
			store,
			LocalGet(x),
			Return,
			End,
		])
		.concat([
			LocalGet(index),
			LocalGet(record),
			I64Load(Arrays.length_place),
			F64ConvertI64U,
			F64Ne,
			If(Empty),
			Unreachable,
			End,
		])
		.concat([
			LocalGet(array),
			LocalGet(x),
			Call(push),
			Drop,
			LocalGet(x),
		])
}

## `push(array, x)`: the kind kept; a full record's items copied to an
## Items block of the least power of two that holds twice the room and its
## header (`class_payload_instructions`), its address and whole room
## stored; then `x`
## stored past the last item by `store` and the length moved on.
appending_instructions : {
	kept : U64, U64 -> List(Wasm.Instruction),
	store : Wasm.Instruction,
	allocate : U64,
	free : Arrays.Frees,
	shift : I32,
} -> List(Wasm.Instruction)
appending_instructions = |{ kept, store, allocate, free, shift }| {
	array = 0
	x = 1
	record = 2
	length = 3
	room = 4
	asked = 5
	items = 6
	old = 7
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(kept(record, x))
		.concat([
			LocalGet(record),
			I32Load({ align: 2, offset: 0 }),
			LocalSet(length),
			LocalGet(record),
			I32Load({ align: 2, offset: 8 }),
			LocalSet(room),
		])
		.concat([
			LocalGet(length),
			LocalGet(room),
			I32GeU,
			If(Empty),
			LocalGet(room),
			I32Const(shift + 1),
			I32Shl,
			I32Const(8),
			I32Add,
			LocalSet(asked),
		])
		.concat(class_payload_instructions(asked))
		.concat([
			LocalTee(asked),
			I32Const(8),
			I32Add,
			Call(allocate),
			LocalTee(items),
		])
		.concat([
			I64Const(Arrays.header_bits(items_code)),
			LocalGet(asked),
			I64ExtendI32U,
			I64Or,
			I64Store(record_word(0)),
		])
		.concat([
			LocalGet(items),
			I32Const(8),
			I32Add,
			LocalTee(items),
			LocalGet(record),
			I32Load(Arrays.items_place),
			LocalGet(length),
			I32Const(shift),
			I32Shl,
			MemoryCopy,
		])
		.concat(
			Arrays.old_freed_instructions({
				free,
				record,
				old,
				place: Arrays.items_place,
				inline: 24,
				size_instructions: [LocalGet(room), I32Const(shift), I32Shl],
			}),
		)
		.concat([
			LocalGet(record),
			LocalGet(items),
			I64ExtendI32U,
			I64Store(record_word(16)),
			LocalGet(record),
			LocalGet(asked),
			I32Const(shift),
			I32ShrU,
			I64ExtendI32U,
			I64Store(record_word(8)),
			End,
		])
		.concat([
			LocalGet(record),
			I32Load(Arrays.items_place),
			LocalGet(length),
			I32Const(shift),
			I32Shl,
			I32Add,
			LocalGet(x),
			store,
		])
		.concat([
			LocalGet(record),
			LocalGet(length),
			I32Const(1),
			I32Add,
			LocalTee(length),
			I64ExtendI32U,
			I64Store(record_word(0)),
			LocalGet(length),
			F64ConvertI32U,
		])
}

## The tag is Boxing's, 0xFFFB in the top 16 bits.
expect Arrays.tag_bits.to_u64_wrap() == 0xFFFB000000000000

## An Int32Array's header bits: code 15 in the top 16.
expect Arrays.header_bits(whole_kind_code).to_u64_wrap() == 0x000F000000000000

## A pending mark is resolved by its hint, inside a shape too, and a mark
## that starts as another's prefix is left.
expect {
	hints = [{ site: Arrays.pending_mark({ code: 1, at: 2 }), mark: "{x:n}" }]
	Arrays.marks_resolved("p:[?1.2;],q:[?1.23;]", hints) == "p:[{x:n}],q:[?1.23;]"
}

## A literal of two booleans: each item's byte stored at 24 and 25 past the
## record, the kind left; a literal of two strings sets the kind to Values
## and stores each 8 bytes apart.
expect {
	made = Arrays.literal_instructions({
		array: 7,
		mark: "b",
		items: [[I32Const(1)], [I32Const(0)]],
	})
	texts = Arrays.literal_instructions({
		array: 7,
		mark: "t",
		items: [[LocalGet(1)], [LocalGet(2)]],
	})
	offsets = |code|
		code.keep_oks(
			|each|
				match each {
					I64Store(place) => Ok(place.offset)
					I32Store8(place) => Ok(place.offset)
					_ => Err(NoStore)
				},
		)
	offsets(made) == [24, 25] and offsets(texts) == [0, 24, 32]
}

## A `for ... of` loads a number's double and a boolean's byte.
expect {
	number = Arrays.item_load_instructions(Arrays.numbers_mark)
	boolean = Arrays.item_load_instructions("b")
	loads_double = match number {
		[F64Load(_)] => True
		_ => False
	}
	loads_byte = match boolean {
		[I32Load8U(_)] => True
		_ => False
	}
	loads_double and loads_byte
}

## Each numbers' routine has its value twin and its byte twin.
expect {
	numbers = [Arrays.item_routine, Arrays.store_routine, Arrays.push_routine]
	twins = numbers.map(|number| Arrays.routine_of({ mark: "t", number }))
	bytes = numbers.map(|number| Arrays.routine_of({ mark: Arrays.booleans_mark, number }))
	values = [Arrays.value_item_routine, Arrays.value_store_routine, Arrays.value_push_routine]
	byte_twins = [Arrays.byte_item_routine, Arrays.byte_store_routine, Arrays.byte_push_routine]
	twins == values and bytes == byte_twins
}

## An owned literal's free (`owned_freed_instructions`): nothing unless its
## local isn't 0; its items' block, by its header's size, only when it isn't
## the room inside the record; then the record's block.
expect {
	code = Arrays.owned_freed_instructions({
		free: 9,
		value: 4,
		inline: 24,
	})
	count = |wanted|
		code.keep_if(
			|each|
				match each {
					Call(9) => wanted == "free"
					If(Empty) => wanted == "if"
					I32Const(24) => wanted == "room"
					_ => False
				},
		).len()
	guarded = match code.take_first(4) {
		[
			LocalGet(4),
			I64Eqz,
			I32Eqz,
			If(Empty),
		] => True
		_ => False
	}
	ends = match code.last() {
		Ok(End) => True
		_ => False
	}
	count("free") == 2 and count("if") == 2 and count("room") == 1 and guarded and ends
}

## `routines_count` is the routines' count.
expect Arrays.routines({
	first: 0,
	allocate: 0,
	free: Kept,
}).len() == Arrays.routines_count
