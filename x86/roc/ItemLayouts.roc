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
## The list is empty until slice B1 lays `boolean[]` out as bytes, so every
## array is stored today as it always was.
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

	## The item types stored in their own layout (`layout_of`): none yet.
	laid_out_items : List(KavaProved.Item)
	laid_out_items = []

	## The layout an item type is stored in: its own when the type is on
	## `laid_out_items`, else boxed values.
	stored_layout : KavaProved.Item -> ItemLayouts.ItemLayout
	stored_layout = |item|
		if ItemLayouts.laid_out_items.contains(item) {
			ItemLayouts.layout_of(item)
		} else {
			Boxed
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

## No item type is laid out yet, so each is stored as boxed values, a
## `boolean` among them, whose own layout is bytes.
expect {
	items = [Number, Whole32, Whole64, Boolean, String, Array, Object, Unkinded]
	ItemLayouts.laid_out_items.is_empty()
		and items.all(|item| ItemLayouts.stored_layout(item) == Boxed)
		and ItemLayouts.layout_of(Boolean) != ItemLayouts.stored_layout(Boolean)
}
