## This module holds how an array's items are laid out by their type, for
## js-x86 and js-to-wasm alike: its one home (the typed-array design's "one
## home" table). It is pure: it imports no Heap, Assembly or Wasm module, so
## Heap can import it and each backend reads one copy.
##
## An item type is kava's own word for it (`KavaProved.Item`), never a
## backend's. Each type has the layout it is meant to take (`layout_of`),
## and a type is stored in that layout only once it is on `laid_out_items`, the
## allow-list of types whose every maker, reader, writer and walker knows
## the layout; any other type is stored as boxed values (`stored_layout`).
## Slice B1 lays `boolean[]` out as bytes and W1a `i64[]` as words; whether
## a program keeps a layout is LaidOut.roc's decision, made before its
## lowering.
import kava.KavaProved

ItemLayouts :: [].{

	## How an array's items sit in its items block: one byte each, 0 or 1
	## (`Bytes`); a 32-bit or a 64-bit integer each (`Words32`, `Words64`);
	## a double each, whose bits are its own (`Doubles`); or a boxed value
	## each (`Boxed`), as every array is today.
	ItemLayout : [Bytes, Words32, Words64, Doubles, Boxed]

	## The layout an item type is meant to take.
	layout_of : KavaProved.Item -> ItemLayouts.ItemLayout
	layout_of = |item|
		match item {
			Boolean => Bytes
			Whole32 => Words32
			Whole64 => Words64
			Number => Doubles
			String | Array | Object | Unkinded => Boxed
		}

	## The item types stored in their own layout (`layout_of`): `boolean`
	## (slice B1) and `i64` (slice W1a).
	laid_out_items : List(KavaProved.Item)
	laid_out_items = [Boolean, Whole64]

	## The layout an item type is stored in: its own when the type is on
	## `laid_out_items`, else boxed values.
	stored_layout : KavaProved.Item -> ItemLayouts.ItemLayout
	stored_layout = |item|
		if ItemLayouts.laid_out_items.contains(item) {
			ItemLayouts.layout_of(item)
		} else {
			Boxed
		}

	## What every backend handles of an array laid out as a layout, past a
	## move, an item read or write at an index, its `length` and a pass to a
	## parameter typed so: the methods it takes, whether the global
	## `console`'s `log` prints it, and whether `for ... of` walks it. It is
	## the one home of those uses: LaidOut.roc's rule allows a layout's array
	## these and no others, so a program keeps a layout only where js-x86
	## (RawArrays.roc) and js-to-wasm (wasm/roc/Arrays.roc) both handle every
	## use. A layout no type is laid out in takes none.
	uses_of : ItemLayouts.ItemLayout -> ItemLayouts.LayoutUses
	uses_of = |layout|
		match layout {
			Bytes => {
				methods: ["push", "join"],
				prints: True,
				walks: True,
			}
			Words64 => {
				methods: ["push"],
				prints: False,
				walks: True,
			}
			Words32 | Doubles | Boxed => { methods: [], prints: False, walks: False }
		}

	## A layout's uses past the moves and the item accesses (`uses_of`).
	LayoutUses : {
		methods : List(Str),
		prints : Bool,
		walks : Bool,
	}

	## The bytes one item takes.
	stride : ItemLayouts.ItemLayout -> U64
	stride = |layout|
		match layout {
			Bytes => 1
			Words32 => 4
			Words64 | Doubles | Boxed => 8
		}

	## The shift that scales an index to its item's offset: the stride's
	## base-2 logarithm.
	shift : ItemLayouts.ItemLayout -> U8
	shift = |layout|
		match layout {
			Bytes => 0
			Words32 => 2
			Words64 | Doubles | Boxed => 3
		}
}

## Each item type's layout: a `boolean` a byte, the integer types their
## words, a `number` a double, and every other type a boxed value; and each
## layout's stride, 2 to its shift.
expect {
	ItemLayouts.layout_of(Boolean) == Bytes
		and ItemLayouts.layout_of(Whole32) == Words32
		and ItemLayouts.layout_of(Whole64) == Words64
		and ItemLayouts.layout_of(Number) == Doubles
		and [String, Array, Object, Unkinded].all(|item| ItemLayouts.layout_of(item) == Boxed)
		and [Bytes, Words32, Words64, Doubles, Boxed].map(ItemLayouts.stride) == [1, 4, 8, 8, 8]
		and [Bytes, Words32, Words64, Doubles, Boxed].map(ItemLayouts.shift) == [0, 2, 3, 3, 3]
}

## A `boolean` is laid out as bytes and an `i64` as words; every other item
## type is stored as boxed values.
expect {
	items = [Number, Whole32, String, Array, Object, Unkinded]
	ItemLayouts.laid_out_items == [Boolean, Whole64]
		and items.all(|item| ItemLayouts.stored_layout(item) == Boxed)
		and ItemLayouts.stored_layout(Boolean) == Bytes
		and ItemLayouts.stored_layout(Whole64) == Words64
}
