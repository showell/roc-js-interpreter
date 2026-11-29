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
## **The element kind is kept true as js-x86 keeps it**: a literal starts as
## Int32 and every store of an item that isn't such a whole number lowers it
## to Numbers (`kind_kept`), the header's byte 6, one byte stored. An array
## of values (Heap.roc's kind 2, Array) is one whose items are strings,
## booleans, arrays or objects, NaN-boxed as Boxing boxes every value; its
## routines are `value_item`, `value_store` and `value_push`, and every store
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
## of twice its capacity (`push`). There is no collector yet: the old items
## stay where they were, as every block does in the bump allocator.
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

	## `kind_kept(record, x)`: the record's element kind lowered from Int32
	## to Numbers when `x` is no whole number of 32 bits.
	kind_kept_routine : U64
	kind_kept_routine = 1

	## `item(array, index)`: the item at a whole index below the length, an
	## `f64`, else a trap.
	item_routine : U64
	item_routine = 2

	## `store(array, index, x)`: `x` stored at the index, or pushed when
	## the index is the length, and answered; any other index traps.
	store_routine : U64
	store_routine = 3

	## `push(array, x)`: `x` after the last item, the items moved to twice
	## the room when they are full, and the new length answered, an `f64`.
	push_routine : U64
	push_routine = 4

	## `value_item(array, index)`: `item`'s, the item a boxed `i64`.
	value_item_routine : U64
	value_item_routine = 5

	## `value_store(array, index, x)`: `store`'s, `x` a boxed `i64`, the kind
	## set to Values.
	value_store_routine : U64
	value_store_routine = 6

	## `value_push(array, x)`: `push`'s, `x` a boxed `i64`, the kind set to
	## Values.
	value_push_routine : U64
	value_push_routine = 7

	## How many routines `routines` gives; the objects' (wasm/roc/Objects.roc)
	## follow them.
	routines_count : U64
	routines_count = 8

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
	resolved : Str, List({ site : Str, mark : Str }) -> Str
	resolved = |text, hints| {
		if !Arrays.is_pending(text) {
			return text
		}
		hints.fold(text, |made, hint| Str.join_with(made.split_on(hint.site), hint.mark))
	}

	## `item`'s routine for an array of these items.
	item_routine_of : Str -> U64
	item_routine_of = |mark| if mark == Arrays.numbers_mark {
		Arrays.item_routine
	} else {
		Arrays.value_item_routine
	}

	## `store`'s routine for an array of these items.
	store_routine_of : Str -> U64
	store_routine_of = |mark| if mark == Arrays.numbers_mark {
		Arrays.store_routine
	} else {
		Arrays.value_store_routine
	}

	## `push`'s routine for an array of these items.
	push_routine_of : Str -> U64
	push_routine_of = |mark| if mark == Arrays.numbers_mark {
		Arrays.push_routine
	} else {
		Arrays.value_push_routine
	}

	## The code that makes the wasm value an item of this mark has (`b` an
	## `i32`, any other but a number an `i64`) its boxed `i64`, Boxing's.
	boxed_instructions : Str -> List(Wasm.Instruction)
	boxed_instructions = |mark| if mark == "b" {
		[I64ExtendI32U, I64Const(Arrays.false_bits), I64Or]
	} else {
		[]
	}

	## The code that makes a boxed `i64` item of this mark its wasm value.
	## The low word of `false_bits` is 2, of the true constant 3.
	unboxed_instructions : Str -> List(Wasm.Instruction)
	unboxed_instructions = |mark| if mark == "b" {
		[I32WrapI64, I32Const(1), I32And]
	} else {
		[]
	}

	## The code that loads the item at the address on the stack as its wasm
	## value, for a `for ... of`.
	item_load_instructions : Str -> List(Wasm.Instruction)
	item_load_instructions = |mark| if mark == Arrays.numbers_mark {
		[F64Load(Arrays.item_place)]
	} else {
		[I64Load(Arrays.item_place)].concat(Arrays.unboxed_instructions(mark))
	}

	## The code that stores a literal's item `index`, its wasm value made by
	## `item`, in the new array in local `array`: a number's kind kept, a
	## value's boxed bits.
	literal_item_instructions : {
		array : U64,
		index : U64,
		mark : Str,
		item : List(Wasm.Instruction),
		kind_kept : U64,
	} -> List(Wasm.Instruction)
	literal_item_instructions = |{ array, index, mark, item, kind_kept }| {
		record = [LocalGet(array), I32WrapI64]
		place = { align: 3, offset: 24 + 8 * index }
		if mark == Arrays.numbers_mark {
			record
				.concat(item)
				.append(Call(kind_kept))
				.concat(record)
				.concat(item)
				.append(F64Store(place))
		} else {
			record
				.concat(item)
				.concat(Arrays.boxed_instructions(mark))
				.append(I64Store(place))
		}
	}

	## The code that sets a new array's kind to Values, in local `array`, for
	## a literal of values with an item.
	values_kind_instructions : U64 -> List(Wasm.Instruction)
	values_kind_instructions = |array| [LocalGet(array), I32WrapI64].concat(values_kind_set)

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
	## and `allocate`, Strings' allocator's.
	routines : { first : U64, allocate : U64 } -> List(Strings.Routine)
	routines = |{ first, allocate }| {
		kind_kept = first + Arrays.kind_kept_routine
		push = first + Arrays.push_routine
		value_push = first + Arrays.value_push_routine
		numbers_kept = |record, x| [LocalGet(record), LocalGet(x), Call(kind_kept)]
		values_kept = |record, _| [LocalGet(record)].concat(values_kind_set)
		[
			{
				signature: { parameters: [I32], results: [I64] },
				locals: [I32, I32, I32, I32],
				instructions: new_instructions(allocate),
			},
			{
				signature: { parameters: [I32, F64], results: [] },
				locals: [I32],
				instructions: kind_kept_instructions,
			},
			{
				signature: { parameters: [I64, F64], results: [F64] },
				locals: [I32],
				instructions: item_instructions,
			},
			{
				signature: { parameters: [I64, F64, F64], results: [F64] },
				locals: [I32],
				instructions: storing_instructions({ kept: numbers_kept, store: F64Store(Arrays.item_place), push }),
			},
			{
				signature: { parameters: [I64, F64], results: [F64] },
				locals: [I32, I32, I32, I32, I32],
				instructions: appending_instructions({ kept: numbers_kept, store: F64Store(Arrays.item_place), allocate }),
			},
			{
				signature: { parameters: [I64, F64], results: [I64] },
				locals: [I32],
				instructions: value_item_instructions,
			},
			{
				signature: { parameters: [I64, F64, I64], results: [I64] },
				locals: [I32],
				instructions: storing_instructions({ kept: values_kept, store: I64Store(Arrays.item_place), push: value_push }),
			},
			{
				signature: { parameters: [I64, I64], results: [F64] },
				locals: [I32, I32, I32, I32, I32],
				instructions: appending_instructions({ kept: values_kept, store: I64Store(Arrays.item_place), allocate }),
			},
		]
	}
}

array_tag : I64
array_tag = 0xFFFB

## The kind codes of Heap.roc's `BlockKind`s, in a header's top 16 bits.
whole_kind_code : I64
whole_kind_code = 15

numbers_code : I64
numbers_code = 14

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
values_kind_set : List(Wasm.Instruction)
values_kind_set = [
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
item_address_instructions : { record : U64, index : U64 } -> List(Wasm.Instruction)
item_address_instructions = |{ record, index }| [
	LocalGet(record),
	I32Load(Arrays.items_place),
	LocalGet(index),
	I32TruncF64U,
	I32Const(3),
	I32Shl,
	I32Add,
]

## `value_item(array, index)`: the trap unless the index is inside, then the
## item's boxed bits, at `value_shift`'s stride.
value_item_instructions : List(Wasm.Instruction)
value_item_instructions = {
	array = 0
	index = 1
	record = 2
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(inside_instructions({ record, index }))
		.concat([I32Eqz, If(Empty), Unreachable, End])
		.concat([
			LocalGet(record),
			I32Load(Arrays.items_place),
			LocalGet(index),
			I32TruncF64U,
			I32Const(value_shift),
			I32Shl,
			I32Add,
			I64Load(Arrays.item_place),
		])
}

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

## `kind_kept(record, x)`: nothing unless the kind is Int32; then nothing
## when `x`'s bits are those of the double its 32-bit integer makes (a NaN,
## -0, a fraction and a number past 32 bits all differ), else Numbers.
kind_kept_instructions : List(Wasm.Instruction)
kind_kept_instructions = {
	record = 0
	x = 1
	kind = 2
	[
		LocalGet(record),
		I32Const(2),
		I32Sub,
		LocalTee(kind),
		I32Load8U({ align: 0, offset: 0 }),
		I32Const(whole_kind_code.to_i32_wrap()),
		I32Ne,
		If(Empty),
		Return,
		End,
	]
		.concat([
			LocalGet(x),
			I32TruncSatF64S,
			F64ConvertI32S,
			I64ReinterpretF64,
			LocalGet(x),
			I64ReinterpretF64,
			I64Eq,
			If(Empty),
			Return,
			End,
		])
		.concat([
			LocalGet(kind),
			I32Const(numbers_code.to_i32_wrap()),
			I32Store8({ align: 0, offset: 0 }),
		])
}

## `item(array, index)`: the trap unless the index is inside, then the item.
item_instructions : List(Wasm.Instruction)
item_instructions = {
	array = 0
	index = 1
	record = 2
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(inside_instructions({ record, index }))
		.concat([I32Eqz, If(Empty), Unreachable, End])
		.concat(item_address_instructions({ record, index }))
		.append(F64Load(Arrays.item_place))
}

## `store(array, index, x)`: inside, the kind kept (`kept`, given the
## record's local and `x`'s) and `x` stored by `store`; at the length,
## `push`; anywhere else, the trap.
storing_instructions : {
	kept : U64, U64 -> List(Wasm.Instruction),
	store : Wasm.Instruction,
	push : U64,
} -> List(Wasm.Instruction)
storing_instructions = |{ kept, store, push }| {
	array = 0
	index = 1
	x = 2
	record = 3
	[LocalGet(array), I32WrapI64, LocalSet(record)]
		.concat(inside_instructions({ record, index }))
		.append(If(Empty))
		.concat(kept(record, x))
		.concat(item_address_instructions({ record, index }))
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
## Items block of twice the room, its address and room stored; then `x`
## stored past the last item by `store` and the length moved on.
appending_instructions : {
	kept : U64, U64 -> List(Wasm.Instruction),
	store : Wasm.Instruction,
	allocate : U64,
} -> List(Wasm.Instruction)
appending_instructions = |{ kept, store, allocate }| {
	array = 0
	x = 1
	record = 2
	length = 3
	room = 4
	asked = 5
	items = 6
	[
		LocalGet(array),
		I32WrapI64,
		LocalSet(record),
	]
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
			I32Const(4),
			I32Shl,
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
			I32Const(3),
			I32Shl,
			MemoryCopy,
		])
		.concat([
			LocalGet(record),
			LocalGet(items),
			I64ExtendI32U,
			I64Store(record_word(16)),
			LocalGet(record),
			LocalGet(room),
			I32Const(1),
			I32Shl,
			I64ExtendI32U,
			I64Store(record_word(8)),
			End,
		])
		.concat([
			LocalGet(record),
			I32Load(Arrays.items_place),
			LocalGet(length),
			I32Const(3),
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

# The tag is Boxing's, 0xFFFB in the top 16 bits.
expect Arrays.tag_bits.to_u64_wrap() == 0xFFFB000000000000

# An Int32Array's header bits: code 15 in the top 16.
expect Arrays.header_bits(whole_kind_code).to_u64_wrap() == 0x000F000000000000

# A pending mark is resolved by its hint, inside a shape too, and a mark
# that starts as another's prefix is left.
expect {
	hints = [{ site: Arrays.pending_mark({ code: 1, at: 2 }), mark: "{x:n}" }]
	Arrays.resolved("p:[?1.2;],q:[?1.23;]", hints) == "p:[{x:n}],q:[?1.23;]"
}

# `routines_count` is the routines' count.
expect Arrays.routines({ first: 0, allocate: 0 }).len() == Arrays.routines_count
