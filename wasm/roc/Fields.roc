## This module is what the wasm lowering (wasm/roc/Lower.roc) knows a place
## of the heap holds: a field of an object (wasm/roc/Objects.roc) or the
## items of an array (wasm/roc/Arrays.roc). The lowering keeps it in a
## kind, so kinds compare by `==` and every reader matches on its tags.
##
## **A field** is a number, a boolean, a string, an `i64[]`'s word (`Whole`,
## an array's item alone: ItemLayouts' `Words64`, where the program keeps
## it), an array by its items, or an object by its shape: the keys its
## literal writes, in order, and what each holds. An array of objects of one
## shape reads back each item as that shape.
##
## **An array's items are an `ArrayItem`**: `Settled` with the field each item
## holds, or `Pending` while the lowering gathers the kinds, for an empty
## literal, by its site (its code and place), until a push, a store or a
## typed place it reaches names them (LowerSignatures.roc's hints; `apply_hints`).
## Only an array's items can be pending, so a field never is, and once
## gathered no kind holds a pending item.
Fields :: [].{
	Field := [
		Number,
		Boolean,
		Text,
		Whole,
		Array(Fields.ArrayItem),
		Object(Fields.Shape),
	].{

		## Two fields are one when their tags and payloads are.
		is_eq : Fields.Field, Fields.Field -> Bool
		is_eq = |one, other| match (one, other) {
			(Number, Number) => True
			(Boolean, Boolean) => True
			(Text, Text) => True
			(Whole, Whole) => True
			(Array(left), Array(right)) => left == right
			(Object(left), Object(right)) => left == right
			_ => False
		}
	}

	## An array's item: the field each holds, or, while the kinds are
	## gathered, the site of the empty literal that made the array.
	ArrayItem := [Settled(Fields.Field), Pending(Fields.Site)].{

		## Two items are one when their tags and payloads are.
		is_eq : Fields.ArrayItem, Fields.ArrayItem -> Bool
		is_eq = |one, other| match (one, other) {
			(Settled(left), Settled(right)) => left == right
			(Pending(left), Pending(right)) => left == right
			_ => False
		}
	}

	## A Map's key or a Set's item (wasm/MAPS.md): a string or an integer
	## (`i32` or `i64`); kava refuses any other. A Map is no field yet: a
	## Map's kind is a local's, a parameter's or a result's alone.
	Key : [Text, Whole]

	## An object's keys, in the order of their entries, and what each holds.
	Shape : List(Fields.Keyed)

	## A field of a shape, by its key.
	Keyed : { key : Str, field : Fields.Field }

	## An empty array literal's site: its code's index and its place there.
	Site : { code : U64, at : U64 }

	## A hint: the items an empty literal's site takes.
	Hint : { site : Fields.Site, held : Fields.ArrayItem }

	## Whether a field has a pending item anywhere inside it.
	is_pending : Fields.Field -> Bool
	is_pending = |field| match field {
		Array(items) => Fields.is_item_pending(items)
		Object(shape) => shape.any(|keyed| Fields.is_pending(keyed.field))
		_ => False
	}

	## Whether an array's items are pending, or hold a pending item inside.
	is_item_pending : Fields.ArrayItem -> Bool
	is_item_pending = |item| match item {
		Pending(_) => True
		Settled(field) => Fields.is_pending(field)
	}

	## An array's items with each pending site a hint names put as the hint's
	## items, the hints taken in order, each over what the ones before it
	## left.
	apply_hints : Fields.ArrayItem, List(Fields.Hint) -> Fields.ArrayItem
	apply_hints = |item, hints| {
		if !Fields.is_item_pending(item) {
			return item
		}
		hints.fold(item, item_put)
	}

	## `apply_hints` for a field: each pending item inside it put by the hints.
	apply_field_hints : Fields.Field, List(Fields.Hint) -> Fields.Field
	apply_field_hints = |field, hints| {
		if !Fields.is_pending(field) {
			return field
		}
		hints.fold(field, field_put)
	}
}

## Items with every `Pending(site)` in them the hint's items; what the hint
## puts in is not looked into again.
item_put : Fields.ArrayItem, Fields.Hint -> Fields.ArrayItem
item_put = |item, hint| match item {
	Pending(site) if site == hint.site => hint.held
	Pending(_) => item
	Settled(field) => Settled(field_put(field, hint))
}

## `item_put` for each array's items inside a field.
field_put : Fields.Field, Fields.Hint -> Fields.Field
field_put = |field, hint| match field {
	Array(items) => Array(item_put(items, hint))
	Object(shape) => Object(shape.map(|keyed| { ..keyed, field: field_put(keyed.field, hint) }))
	_ => field
}

## A pending site is put as its hint's items inside a shape and inside an
## array, in the hints' order, and a site no hint names is left.
expect {
	first = { code: 1, at: 2 }
	other = { code: 1, at: 23 }
	inner : Fields.Field
	inner = Object([{ key: "x", field: Number }])
	shape = [{ key: "p", field: Array(Pending(first)) }, { key: "q", field: Array(Pending(other)) }]
	hints = [{ site: first, held: Settled(inner) }]
	made = Fields.apply_field_hints(Object(shape), hints)
	chained = Fields.apply_hints(
		Pending(other),
		[
			{ site: other, held: Settled(Array(Pending(first))) },
			{ site: first, held: Settled(Boolean) },
		],
	)
	wanted : Fields.Field
	wanted = Object([
		{ key: "p", field: Array(Settled(inner)) },
		{ key: "q", field: Array(Pending(other)) },
	])
	made == wanted and chained == Settled(Array(Settled(Boolean)))
}

## Items are pending when a site is anywhere inside them.
expect {
	site = { code: 0, at: 4 }
	nested : Fields.ArrayItem
	nested = Settled(Object([{ key: "a", field: Array(Settled(Array(Pending(site)))) }]))
	plain : Fields.ArrayItem
	plain = Settled(Object([{ key: "a", field: Array(Settled(Text)) }]))
	pending = Fields.is_item_pending(Pending(site))
	pending and Fields.is_item_pending(nested) and !Fields.is_item_pending(plain)
}
