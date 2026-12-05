## This module is what the wasm lowering (wasm/roc/Lower.roc) knows a place
## of the heap holds: a field of an object (wasm/roc/Objects.roc) or the
## items of an array (wasm/roc/Arrays.roc). The lowering keeps it in a
## kind, so kinds compare by `==` and every reader matches on its tags.
##
## **A field** is a number, a boolean, a string, an array by its items'
## field, or an object by its shape: the keys its literal writes, in order,
## and what each holds. An array of objects of one shape reads back each item
## as that shape.
##
## **An empty array literal's items are `Pending`** while the lowering
## gathers the kinds, by the literal's site (its code and place), until a
## push, a store or a typed place it reaches names them (Lower.roc's hints;
## `apply_hints`). Once gathered, no kind holds one.
Fields :: [].{
	Field := [
		Number,
		Boolean,
		Text,
		# An array, by its items' field.
		Array(Fields.Field),
		Object(Fields.Shape),
		# The items of an empty array literal, by its site, while the kinds are
		# gathered.
		Pending(Fields.Site),
	].{

		## Two fields are one when their tags and payloads are.
		is_eq : Fields.Field, Fields.Field -> Bool
		is_eq = |one, other| match (one, other) {
			(Number, Number) => True
			(Boolean, Boolean) => True
			(Text, Text) => True
			(Array(left), Array(right)) => left == right
			(Object(left), Object(right)) => left == right
			(Pending(left), Pending(right)) => left == right
			_ => False
		}
	}

	## An object's keys, in the order of their entries, and what each holds.
	Shape : List(Fields.Keyed)

	## A field of a shape, by its key.
	Keyed : { key : Str, field : Fields.Field }

	## An empty array literal's site: its code's index and its place there.
	Site : { code : U64, at : U64 }

	## Whether a field, or a field inside it, is still pending.
	is_pending : Fields.Field -> Bool
	is_pending = |field| match field {
		Pending(_) => True
		Array(items) => Fields.is_pending(items)
		Object(shape) => shape.any(|keyed| Fields.is_pending(keyed.field))
		_ => False
	}

	## A field with each pending site a hint names put as the hint's field,
	## the hints taken in order, each over the field the ones before it left.
	apply_hints : Fields.Field, List({ site : Fields.Site, mark : Fields.Field }) -> Fields.Field
	apply_hints = |field, hints| {
		if !Fields.is_pending(field) {
			return field
		}
		hints.fold(field, put)
	}
}

## A field with every `Pending(site)` in it the hint's field; what the hint
## puts in is not looked into again.
put : Fields.Field, { site : Fields.Site, mark : Fields.Field } -> Fields.Field
put = |field, hint| match field {
	Pending(site) if site == hint.site => hint.mark
	Array(items) => Array(put(items, hint))
	Object(shape) => Object(shape.map(|keyed| { ..keyed, field: put(keyed.field, hint) }))
	_ => field
}

## A pending site is put as its hint's field inside a shape and inside an
## array, in the hints' order, and a site no hint names is left.
expect {
	first = { code: 1, at: 2 }
	other = { code: 1, at: 23 }
	inner : Fields.Field
	inner = Object([{ key: "x", field: Number }])
	shape = [{ key: "p", field: Array(Pending(first)) }, { key: "q", field: Array(Pending(other)) }]
	hints = [{ site: first, mark: inner }]
	made = Fields.apply_hints(Object(shape), hints)
	chained = Fields.apply_hints(
		Array(Pending(other)),
		[{ site: other, mark: Array(Pending(first)) }, { site: first, mark: Boolean }],
	)
	wanted : Fields.Field
	wanted = Object([{ key: "p", field: Array(inner) }, { key: "q", field: Array(Pending(other)) }])
	made == wanted and chained == Array(Array(Boolean))
}

## A field is pending when a site is anywhere inside it.
expect {
	site = { code: 0, at: 4 }
	nested : Fields.Field
	nested = Object([{ key: "a", field: Array(Array(Pending(site))) }])
	plain : Fields.Field
	plain = Object([{ key: "a", field: Array(Text) }])
	Fields.is_pending(nested) and !Fields.is_pending(plain) and !Fields.is_pending(Number)
}
