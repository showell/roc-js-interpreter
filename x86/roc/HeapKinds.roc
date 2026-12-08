## This module holds the heap's block kinds and every fact about each one:
## its code in a header's top 16 bits, its word in its labels, the bytes it
## keeps past those asked, and the words a collection traces
## (`HeapKinds.kind_layout`, their one home), with the header's bits that
## hold the kind and the collector's mark. x86/roc/Heap.roc is the heap's
## design.
import ItemLayouts

HeapKinds :: [].{

	## What a block holds, so a collector can trace it and the heap walk can
	## check it. Every allocation names one.
	BlockKind := [
		# Its length in 8 bytes, then its bytes, then its hash's word
		# (`Runtime.text_hash_place`), which its entry adds to the bytes
		# asked; no pointer.
		String,
		# An array's record: its length, its capacity and its items' address,
		# then room for its first items, the address pointing past the record.
		Array,
		# An array's items, each a value, once they outgrow the record.
		Items,
		# A plain object's record: its count, its capacity, its entries'
		# address, its table's address and the count the table covers, then
		# room for its first entries, the address pointing past the record.
		Object,
		# An object's entries, 16 bytes each: a key's address and a value.
		Entries,
		# An object's or a Map's or a Set's hash table: its mask, then places;
		# no pointer.
		Table,
		# A closure record: two distances, the count of captures, then each
		# capture's cell's address.
		Closure,
		# A captured variable's cell: one value.
		Cell,
		# A Map's or a Set's record: what it is, its size, the entries used,
		# their room and their address, its table's address and the count the
		# table covers, then room for its first entries.
		Collection,
		# A Map's or a Set's entries, 16 bytes each: a key and a value.
		CollectionEntries,
		# An iterator: what it says it is, what it walks, its place and what
		# it gives.
		Iterator,
		# A timer: what it says it is, its time, its callback and the rest
		# `Timers` lays out.
		Timer,
		# A routine's list of strings' addresses, raw, as `join` and
		# console.log keep the texts they put together.
		Texts,
		# An array's record, as `Array`'s, whose items are all numbers.
		NumbersArray,
		# An array's record, as `Array`'s, whose items are all whole numbers
		# of 32 bits.
		Int32Array,
		# A `boolean[]`'s record (ItemLayouts' `Bytes`), as `Array`'s, but each
		# item one byte, 0 or 1, and its capacity counted in bytes: no pointer
		# but its items' address. Its value's tag is `Boxing.raw_array_tag`.
		BooleanBytes,
		# A raw array's items (a `boolean[]`'s bytes, an `i64[]`'s words), once
		# they outgrow the record; no pointer.
		RawItems,
		# An `i64[]`'s record (ItemLayouts' `Words64`), as `Array`'s, but each
		# item an int64 within ±(2^53 - 1), no value: no pointer but its items'
		# address. Its value's tag is `Boxing.raw_array_tag`.
		I64Words,
	]

	## Every kind, in the order of their codes.
	kinds : List(HeapKinds.BlockKind)
	kinds = [
		String,
		Array,
		Items,
		Object,
		Entries,
		Table,
		Closure,
		Cell,
		Collection,
		CollectionEntries,
		Iterator,
		Timer,
		Texts,
		NumbersArray,
		Int32Array,
		BooleanBytes,
		RawItems,
		I64Words,
	]

	## A kind's code in a header's top 16 bits (`kind_layout`'s).
	kind_code : HeapKinds.BlockKind -> I64
	kind_code = |kind| HeapKinds.kind_layout(kind).code

	## **A BLOCK KIND'S FACTS, THEIR ONE HOME.** Each kind's:
	## - `code`, in a header's top 16 bits: 1 and on, so no header is 0, in the
	##   order `HeapKinds.kinds` lists them (an expect holds the two together);
	## - `word`, in its entry's label;
	## - `kept`, the bytes its block keeps past those its caller asks for: a
	##   string's hash's word, past its bytes (`Runtime.text_hash_place`), so
	##   every caller asks for its length and its bytes alone;
	## - `trace`, the words a collection reads as possible pointers (`Trace`).
	## The allocator's entries, the trace, the collector's pushes, the walk's
	## header check and its pointer checks read it. A new kind is the union's
	## tag, its line in `HeapKinds.kinds` and its arm here; one that is an array's
	## record also joins HeapElementKinds' ElementKind and element_code (which the walk's
	## items check reads) and `array_trace`'s allowed kinds, and a block its
	## record may point into joins that record's allowed kinds.
	kind_layout : HeapKinds.BlockKind -> HeapKinds.KindLayout
	kind_layout = |kind|
		match kind {
			String => {
				code: 1,
				word: "string",
				kept: 8,
				trace: untraced,
			}
			Array => {
				code: 2,
				word: "array",
				kept: 0,
				trace: array_trace,
			}
			Items => {
				code: 3,
				word: "items",
				kept: 0,
				trace: values_from(0),
			}
			Object => {
				code: 4,
				word: "object",
				kept: 0,
				trace: values_from(16),
			}
			Entries => {
				code: 5,
				word: "entries",
				kept: 0,
				trace: values_from(0),
			}
			Table => {
				code: 6,
				word: "table",
				kept: 0,
				trace: untraced,
			}
			Closure => {
				code: 7,
				word: "closure",
				kept: 0,
				trace: values_from(24),
			}
			Cell => {
				code: 8,
				word: "cell",
				kept: 0,
				trace: values_from(0),
			}
			Collection => {
				code: 9,
				word: "collection",
				kept: 0,
				trace: values_from(0),
			}
			CollectionEntries => {
				code: 10,
				word: "collection_entries",
				kept: 0,
				trace: values_from(0),
			}
			Iterator => {
				code: 11,
				word: "iterator",
				kept: 0,
				trace: values_from(0),
			}
			Timer => {
				code: 12,
				word: "timer",
				kept: 0,
				trace: values_from(0),
			}
			Texts => {
				code: 13,
				word: "texts",
				kept: 0,
				trace: values_from(0),
			}
			NumbersArray => {
				code: 14,
				word: "numbers_array",
				kept: 0,
				trace: array_trace,
			}
			Int32Array => {
				code: 15,
				word: "int32_array",
				kept: 0,
				trace: array_trace,
			}
			BooleanBytes => {
				code: 16,
				word: "boolean_bytes",
				kept: 0,
				trace: {
					pointers: [
						{
							at: 16,
							name: "items address",
							allowed_kinds: [RawItems, BooleanBytes],
							counted: LengthAndCapacityBytes,
						},
					],
					values: NoValues,
				},
			}
			RawItems => {
				code: 17,
				word: "raw_items",
				kept: 0,
				trace: untraced,
			}
			I64Words => {
				code: 18,
				word: "i64_words",
				kept: 0,
				trace: {
					pointers: [
						{
							at: 16,
							name: "items address",
							allowed_kinds: [RawItems, I64Words],
							counted: LengthAndCapacity,
						},
					],
					values: NoValues,
				},
			}
		}

	## A block kind's facts, as `kind_layout` gives them.
	KindLayout : {
		code : I64,
		word : Str,
		kept : I64,
		trace : HeapKinds.Trace,
	}

	## The words of a block a collection reads as possible pointers, each as a
	## root is read (a value, or a raw address of a block), in bytes past its
	## header: each of `pointers`, then, when `values` is `From(offset)`, every
	## word from that offset to the end of its bytes asked. A record's counts
	## and distances hold none; a string's bytes and a table's places are
	## never read as pointers. A kind with neither is never pushed on the mark
	## stack. The walk holds each of `pointers` to its `Pointer`.
	Trace : { pointers : List(HeapKinds.Pointer), values : [NoValues, From(I64)] }

	## A record's word that holds a raw address: its place in bytes past the
	## address the allocator answers (8 past the header), its name in a stop's
	## text, the kinds of block it may point into (the walk's allow-list), and
	## whether the record's words 0 and 8 are the length and the capacity of
	## the items it points at, 8 bytes each (`LengthAndCapacity`) or one byte
	## each (`LengthAndCapacityBytes`), which must fit the room from there to
	## the end of its block's bytes asked.
	Pointer : {
		at : I64,
		name : Str,
		allowed_kinds : List(HeapKinds.BlockKind),
		counted : [Uncounted, LengthAndCapacity, LengthAndCapacityBytes],
	}

	## **EACH RAW LAYOUT'S RECORD KIND, THEIR ONE HOME** (x86/ARRAY_LAYOUTS.md,
	## §3, group D): the record of an array whose items are laid out raw, by
	## its layout. Its outgrown items are a `RawItems` block whatever the
	## layout. RawArrays allocates by it, and the heap walk and Inspect's raw
	## arm dispatch on it.
	raw_records : List({ layout : ItemLayouts.ItemLayout, record : HeapKinds.BlockKind })
	raw_records = [{ layout: Bytes, record: BooleanBytes }, { layout: Words64, record: I64Words }]

	## A kind's word in its entry's label.
	kind_word : HeapKinds.BlockKind -> Str
	kind_word = |kind| HeapKinds.kind_layout(kind).word

	## What a kind's code is multiplied by in a header: its place, the top 16
	## bits.
	kind_place : I64
	kind_place = 0x1000000000000

	## How far a header's kind is shifted into its top 16 bits: `kind_place`
	## is 2 to it.
	kind_shift : U8
	kind_shift = 48

	## The collector's mark in a header.
	mark_bit : I64
	mark_bit = 0x800000000000

	## The shift that clears a header's kind and mark, left then right, leaving
	## its bytes asked.
	asked_shift : U8
	asked_shift = 17

	## The lowest and highest kinds' codes: the codes from the one to the other
	## are exactly the kinds' (the expect below), so the header check's two
	## compares are an exact test of a kind.
	lowest_code : I64
	lowest_code = 1

	highest_code : I64
	highest_code = HeapKinds.kinds.len().to_i64_wrap()
}

## An array record's trace: its items' address, then its inline room's
## values. The items lie in an `Items` block once they outgrow the record,
## else in the record's own room past 24; after a splice whose result fits
## that room, in the room of the result's record, an array record of any
## element kind (ArrayMethods' splice).
array_trace : HeapKinds.Trace
array_trace = {
	pointers: [
		{
			at: 16,
			name: "items address",
			allowed_kinds: [Items, Array, NumbersArray, Int32Array],
			counted: LengthAndCapacity,
		},
	],
	values: From(24),
}

## A trace of no word.
untraced : HeapKinds.Trace
untraced = { pointers: [], values: NoValues }

## A trace of every word from `offset` on.
values_from : I64 -> HeapKinds.Trace
values_from = |offset| { pointers: [], values: From(offset) }

## The kinds' codes are 1 to their number, in the order `HeapKinds.kinds` lists
## them, so no two share a code; and no two kinds share a word.
expect {
	codes = HeapKinds.kinds.map(HeapKinds.kind_code)
	var $counted = []
	for at in 0..<codes.len().to_i64_wrap() {
		$counted = $counted.append(at + 1)
	}
	words = HeapKinds.kinds.map(HeapKinds.kind_word)
	codes == $counted and Set.from_list(words).len() == words.len()
}
