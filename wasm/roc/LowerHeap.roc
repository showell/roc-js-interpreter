## This module is the wasm lowering's heap values (wasm/roc/Lower.roc): an
## array's literal, items, stores and pushes (the runtime's Arrays.roc), an
## object's literal and its fields' reads, writes and updates (Objects.roc),
## a class's instance (Classes.roc), and the fields of an object scalar
## replaced, each a wasm local (`Scalar`).

import js.Ast
import js.Bytecode
import Arrays
import Classes
import Fields
import Objects
import Strings
import Wasm
import LowerTypes
import LowerStack
import LowerTraps
import LowerOwned

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Kind : LowerTypes.Kind

Low : LowerTypes.Low

Replaced : LowerTypes.Replaced

Settled : LowerTypes.Settled

LowerHeap :: [].{

	## `new C(...)`'s instance, made from its class's table on top
	## (wasm/roc/Classes.roc): an object holding its class's key and each field
	## its constructor sets, all made at once, each 0 until the constructor
	## stores it, kept in the scratch `i64` while it is made.
	instance_made : Context, Low -> Try(Low, Str)
	instance_made = |context, low| {
		name = match low.stack_entries.last() {
			Ok({ kind: ClassTable(found), .. }) => found
			_ => return Err("an instance made from a value that isn't a class's table")
		}
		shape = match context.instances.get(name) {
			Ok(found) => found
			Err(_) => crash "LowerHeap.instance_made: every class has its instances' shape"
		}
		taken = LowerStack.operands(low, 1)
		scratch = taken.low.texts
		grow = objects_routine(taken.low, Objects.grow_routine)
		var $code = [Call(objects_routine(taken.low, Objects.new_routine)), LocalSet(scratch)]
		for slot in 0..<shape.len() {
			keyed = LowerTypes.item_at(shape, slot)
			# The mark holds the class's number (Classes.roc's `table_value`), and
			# the class's key true, as js-x86's does.
			value = match keyed.field {
				Number if slot == 0 => [F64Const(Classes.table_value(context.classes, name))]
				Number => [F64Const(0.0)]
				Boolean if slot == 1 => [I32Const(1)]
				Boolean => [I32Const(0)]
				_ => [I64Const(0)]
			}
			key_at = if slot == 0 {
				context.mark_at
			} else {
				LowerTypes.text_address(context, keyed.key)
			}
			added = Objects.added_instructions({
				object_instructions: [LocalGet(scratch)],
				value_instructions: value,
				slot,
				field: keyed.field,
				key_at,
				grow,
			})
			$code = $code.concat(added)
		}
		Ok(
			LowerStack.push(
				taken.low,
				{ kind: Object(shape), instructions: $code.append(LocalGet(scratch)) },
			),
		)
	}

	## An array literal of `count` items of one kind: the array made, each
	## item stored in its place, through the scratch `i64`. An empty literal's
	## items are its hint's, or pending while there is none. A literal the
	## program keeps as words (`words`, by its `[`'s `place`) holds `i64`
	## words, each item made an `Integer` (kava proved it an i64, so exactly).
	array_made : Context,
	{
		low : Low,
		count : U64,
		at : U64,
		place : Ast.Where,
	} -> Try(Low, Str)
	array_made = |context, { low, count, at, place }| {
		words = context.words.contains(place)
		size = low.stack_entries.len()
		base = size - count
		var $whole = low
		if words {
			for depth in base..<size {
				$whole = LowerStack.integer_at($whole, depth)
			}
		}
		ready = LowerStack.spill($whole)
		items = ready.stack_entries.drop_first(base).map(|entry| entry.kind)
		if words and !items.all(|kind| kind == Integer) {
			return Err("an i64[] literal of an item that is no integer")
		}
		held = if words {
			Settled(Whole)
		} else {
			match items.first() {
				Err(_) => {
					site = { code: context.index, at }
					# While the kinds are gathered the array's kind names its site, so
					# it is the same from pass to pass; then it is its hint's.
					if context.gathering {
						Pending(site)
					} else {
						match context.hint_items.get(site) {
							Ok(hinted) => hinted
							Err(_) => Settled(Number)
						}
					}
				}
				Ok(kind) => {
					fields = items.map_try(
						|each|
							match LowerTypes.field_of_kind(each) {
								Ok(found) => Ok(found)
								Err(_) => Err("an array of ${LowerTypes.kind_said(each)}")
							},
					)?
					# While the kinds are gathered, an empty literal among the items
					# takes the others' field.
					known = fields.find_first(|each| !Fields.is_pending(each))
					chosen = known ?? (fields.first() ?? Number)
					for i in 0..<fields.len() {
						each_field = LowerTypes.item_at(fields, i)
						pending = Fields.is_pending(each_field) or Fields.is_pending(chosen)
						if each_field != chosen and !(context.gathering and pending) {
							other = LowerTypes.item_at(items, i)
							first_said = LowerTypes.kind_said(kind)
							other_said = LowerTypes.kind_said(other)
							said = "${first_said} and ${other_said}"
							return Err("an array literal of ${said}")
						}
					}
					Settled(chosen)
				}
			}
		}
		# Rule O1 keeps the value for its free (`owned_sites`).
		kept = match context.owned.get(at) {
			Ok(local) => [LocalTee(local)]
			Err(_) => []
		}
		field = emitted_field(context, held)
		made = List.join([
			ready.out,
			LowerOwned.remade_freed(context, { routines: ready.routines, at }),
			Arrays.new_called_instructions({
				count: count.to_i32_wrap(),
				held: field,
				new: ready.routines + Strings.routines_count + Arrays.new_routine,
			}),
			kept,
			[LocalSet(ready.texts)],
		])
		var $item_codes = []
		for depth in base..<size {
			$item_codes = $item_codes.append(LowerStack.read_instructions(ready, depth))
		}
		stored = Arrays.literal_instructions({
			array: ready.texts,
			held: field,
			items: $item_codes,
		})
		rest = {
			..ready,
			stack_entries: ready.stack_entries.take_first(base),
			out: made.concat(stored),
		}
		Ok(LowerStack.push(rest, { kind: Array(held), instructions: [LocalGet(ready.texts)] }))
	}

	## The kind of an array's items, by their field, or the refusal of items no
	## push or store has named yet.
	item_kind : Context, Fields.ArrayItem -> Try(Kind, Str)
	item_kind = |context, items| match Fields.apply_hints(items, context.hints) {
		Pending(_) => Err("an item of an array nothing is put in")
		Settled(field) => Ok(LowerTypes.kind_of_field(field))
	}

	## The field an array's items hold, for the code that makes, reads or writes
	## them, which takes a settled field alone. The last lowering's items are
	## every one settled (`settled_hints` names every empty literal's), so a
	## pending one there is a bug. While the kinds are gathered a pass's
	## instructions are dropped, so a string's field stands in for a pending
	## one, as `field_local`'s any local does.
	emitted_field : Context, Fields.ArrayItem -> Fields.Field
	emitted_field = |context, items| match items {
		Settled(field) => field
		Pending(_) if context.gathering => Text
		Pending(_) => crash "LowerHeap.emitted_field: the last lowering settles every array's items"
	}

	## `a[i]` of the array and index on top: the item as its kind's wasm value.
	## Where kava found the read's trap, `item_guarded` has already tested the
	## index against the array, so the item is loaded in line, with no routine's
	## second test.
	item_read : Context, { low : Low, at : Ast.Where } -> Try(Low, Str)
	item_read = |context, { low, at }| {
		frame = low.frame
		texts = low.texts
		taken = LowerStack.operands(low, 2)
		guarded = context.unchecked.contains(at)
			or LowerTraps.traps_at(context, at).any(|each| each.kind == Indexed)
		match taken.kinds {
			[Array(items), Number] => {
				kind = item_kind(context, items)?
				# Every item is 8 bytes.
				code = if guarded {
					[
						LocalSet(frame),
						I32WrapI64,
						I32Load(Arrays.items_place),
						LocalGet(frame),
						I32TruncF64U,
						I32Const(Arrays.item_shift(emitted_field(context, items))),
						I32Shl,
						I32Add,
					].concat(Arrays.item_load_instructions(emitted_field(context, items)))
				} else {
					field = emitted_field(context, items)
					checked_read_instructions(texts, { index: frame, field })
				}
				Ok(LowerStack.push(taken.low, { kind, instructions: code }))
			}
			# A whole index, through the scratch `i64`; the routine takes a double.
			[Array(items), Integer] => {
				kind = item_kind(context, items)?
				code = if guarded {
					[
						LocalSet(texts),
						I32WrapI64,
						I32Load(Arrays.items_place),
						LocalGet(texts),
						I32WrapI64,
						I32Const(Arrays.item_shift(emitted_field(context, items))),
						I32Shl,
						I32Add,
					].concat(Arrays.item_load_instructions(emitted_field(context, items)))
				} else {
					# The index in its own depth local: one unsigned compare with the
					# length, below 0 being past it, then the in-line load.
					index = taken.low.integers + taken.low.stack_entries.len() + 1
					field = emitted_field(context, items)
					record = [LocalGet(texts), I32WrapI64]
					List.join([
						[
							LocalSet(index),
							LocalSet(texts),
							LocalGet(index),
						],
						record,
						[
							I64Load(Arrays.length_place),
							I64LtU,
							I32Eqz,
							If(Empty),
							Unreachable,
							End,
						],
						record,
						[
							I32Load(Arrays.items_place),
							LocalGet(index),
							I32WrapI64,
							I32Const(Arrays.item_shift(field)),
							I32Shl,
							I32Add,
						],
						Arrays.item_load_instructions(field),
					])
				}
				Ok(LowerStack.push(taken.low, { kind, instructions: code }))
			}
			[Array(_), other] => Err("an array's index that is ${LowerTypes.kind_said(other)}")
			[other, _] => Err("an index `[...]` of ${LowerTypes.kind_said(other)}")
			_ => crash "LowerHeap.item_read: two operands"
		}
	}

	## `a[i] = x` (`AtIndex`: the array, the index and `x` on top; `x` stored
	## and left) or `a.push(x)` (`AtEnd`: the array, its `push` and `x`; the
	## new length left), `x` of the array's items' kind.
	item_put : Context,
	{
		low : Low,
		place : [AtIndex, AtEnd],
		unchecked : Bool,
	} -> Try(Low, Str)
	item_put = |context, { low, place, unchecked }| {
		taken = LowerStack.operands(low, 3)
		(items, given) = match (place, taken.kinds) {
			(AtIndex, [Array(found), Integer, Integer]) if found == Settled(Whole) => {
				stored = word_stored(taken.low, unchecked)
				return Ok(LowerStack.push(taken.low, { kind: Integer, instructions: stored }))
			}
			(AtIndex, [Array(found), Integer, kind]) if found == Settled(Number) => {
				item_fits(context, { held: found, given: kind })?
				store = array_routine(
					taken.low,
					{ held: emitted_field(context, found), number: Arrays.store_routine },
				)
				# The index waits in its own depth local, free once it is taken,
				# and the array in the scratch `i64`: inside the array is one
				# unsigned compare with the length, below 0 being past it, and
				# the routine takes the index as a double.
				index = taken.low.integers + taken.low.stack_entries.len() + 1
				x = taken.low.frame + 1
				array = taken.low.texts
				record = [LocalGet(array), I32WrapI64]
				# A store its loop's test proved inside the array (`hoisted_loop`)
				# is the in-line store alone.
				if unchecked {
					stored = List.join([
						[
							LocalSet(x),
							LocalSet(index),
							LocalSet(array),
						],
						record,
						[
							I32Load(Arrays.items_place),
							LocalGet(index),
							I32WrapI64,
							I32Const(3),
							I32Shl,
							I32Add,
							LocalGet(x),
							F64Store(Arrays.item_place),
							LocalGet(x),
						],
					])
					return Ok(LowerStack.push(taken.low, { kind, instructions: stored }))
				}
				code = List.join([
					[
						LocalSet(x),
						LocalSet(index),
						LocalSet(array),
						LocalGet(index),
					],
					record,
					[
						I64Load(Arrays.length_place),
						I64LtU,
						If(Value(F64)),
					],
					record,
					[
						I32Load(Arrays.items_place),
						LocalGet(index),
						I32WrapI64,
						I32Const(3),
						I32Shl,
						I32Add,
						LocalGet(x),
						F64Store(Arrays.item_place),
						LocalGet(x),
						Else,
						LocalGet(array),
						LocalGet(index),
						F64ConvertI64S,
						LocalGet(x),
						store,
						End,
					],
				])
				return Ok(LowerStack.push(taken.low, { kind, instructions: code }))
			}
			(AtIndex, [Array(found), Number, kind]) => (found, kind)
			(AtIndex, [Array(_), other, _]) =>
				return Err("an array's index that is ${LowerTypes.kind_said(other)}")
			(
				AtIndex,
				[other, _, _],
			) => return Err("an index `[...]` of ${LowerTypes.kind_said(other)}")
			(AtEnd, [Array(found), ArrayPush, kind]) => (found, kind)
			_ => return Err("the method `push` of a value but an array")
		}
		match place {
			AtIndex => {
				item_fits(context, { held: items, given })?
				store = array_routine(
					taken.low,
					{ held: emitted_field(context, items), number: Arrays.store_routine },
				)
				code = if items == Settled(Number) {
					number_stored(taken.low, store)
				} else {
					[store]
				}
				Ok(LowerStack.push(taken.low, { kind: given, instructions: code }))
			}
			AtEnd => {
				item_fits(context, { held: items, given }).map_err(|why| "a `push`: ${why}")?
				appended = array_routine(
					taken.low,
					{ held: emitted_field(context, items), number: Arrays.push_routine },
				)
				code = word_made(items, given).append(appended)
				Ok(LowerStack.push(taken.low, { kind: Number, instructions: code }))
			}
		}
	}

	## `a.push(x, y, ...)` of `count` items (the array, its `push` and the items
	## on top): each pushed in order, as `push` of one does, the last new length
	## left.
	items_pushed : Context, { low : Low, count : U64 } -> Try(Low, Str)
	items_pushed = |context, { low, count }| {
		ready = LowerStack.spill(low)
		size = ready.stack_entries.len()
		array = size - 2 - count
		items = match LowerTypes.item_at(ready.stack_entries, array).kind {
			Array(found) => found
			_ => return Err("the method `push` of a value but an array")
		}
		appended = array_routine(
			ready,
			{ held: emitted_field(context, items), number: Arrays.push_routine },
		)
		var $code = []
		for j in 0..<count {
			depth = array + 2 + j
			given = LowerTypes.item_at(ready.stack_entries, depth).kind
			item_fits(context, { held: items, given }).map_err(|why| "a `push`: ${why}")?
			dropped = if j == 0 {
				[]
			} else {
				[Drop]
			}
			$code = List.join([
				$code,
				dropped,
				LowerStack.read_instructions(ready, array),
				LowerStack.read_instructions(ready, depth),
				word_made(items, given),
				[appended],
			])
		}
		rest = { ..ready, stack_entries: ready.stack_entries.drop_last(count + 2) }
		Ok(LowerStack.push(rest, { kind: Number, instructions: $code }))
	}

	## The function index of an object routine (wasm/roc/Objects.roc), past the
	## strings' and the arrays'.
	objects_routine : Low, U64 -> U64
	objects_routine = |
		low,
		number,
	| low.routines + Strings.routines_count + Arrays.routines_count + number

	## An object literal's field `key: value`, the value on top and the object
	## under it: a key new to the literal added at the next entry, and the
	## object's kind its shape with the key; a key written twice keeps its
	## first entry, as node keeps it.
	field_set : Context, { low : Low, key : Str } -> Try(Low, Str)
	field_set = |context, { low, key }| {
		if !Objects.is_name(key) {
			return Err("an object's key `${key}`, which isn't a name")
		}
		ready = LowerStack.spill(low)
		size = ready.stack_entries.len()
		shape = match LowerTypes.item_at(ready.stack_entries, size - 2).kind {
			Object(found) => found
			Scalar(replaced) => return scalar_field_set(ready, { replaced, key })
			_ => crash "LowerHeap.field_set: a literal's object under its value"
		}
		given = LowerTypes.item_at(ready.stack_entries, size - 1).kind
		field = LowerTypes.field_of_kind(given)?
		object_instructions = LowerStack.read_instructions(ready, size - 2)
		value_instructions = LowerStack.read_instructions(ready, size - 1)
		(code, made) = match Objects.field_of(shape, key) {
			Ok(found) if found.field == field => {
				stored = { object_instructions, value_instructions, slot: found.slot, field }
				(Objects.store_instructions(stored), shape)
			}
			Ok(found) => return Err(field_mixed({ key, had: found.field, given }))
			Err(Missing) => {
				added = {
					object_instructions,
					value_instructions,
					slot: shape.len(),
					field,
					key_at: LowerTypes.text_address(context, key),
					grow: objects_routine(ready, Objects.grow_routine),
				}
				(Objects.added_instructions(added), shape.append({ key, field }))
			}
		}
		object_entry_made = { kind: Object(made), held: InLocal }
		stack = ready.stack_entries.take_first(size - 2).append(object_entry_made)
		Ok({
			..ready,
			stack_entries: stack,
			out: ready.out.concat(code),
		})
	}

	## The entry of `key` in an object of `shape`, or the refusal of a key its
	## literal didn't write.
	object_entry : { shape : Fields.Shape, key : Str } -> Try(
		{ slot : U64, field : Fields.Field },
		Str,
	)
	object_entry = |{ shape, key }| match Objects.field_of(shape, key) {
		Ok(found) => Ok(found)
		Err(Missing) => Err("the property `${key}`, which the object's literal doesn't write")
	}

	## `o.k` of the object on top: its entry's value, read where its key is.
	property_read : Low, { shape : Fields.Shape, key : Str } -> Try(Low, Str)
	property_read = |low, { shape, key }| {
		found = object_entry({ shape, key })?
		taken = LowerStack.operands(low, 1)
		loaded = Objects.load_instructions(found)
		Ok(
			LowerStack.push(
				taken.low,
				{ kind: LowerTypes.kind_of_field(found.field), instructions: loaded },
			),
		)
	}

	## `o.k = v`, the value on top and the object under it: the value stored in
	## the key's entry, and left. A key the object lacks would change its shape,
	## so it is refused.
	property_written : Low, Str -> Try(Low, Str)
	property_written = |low, key| {
		ready = LowerStack.spill(low)
		size = ready.stack_entries.len()
		shape = match LowerTypes.item_at(ready.stack_entries, size - 2).kind {
			Object(found) => found
			Scalar(replaced) => return scalar_written(ready, { replaced, key })
			other => return Err("the property `${key}` set on ${LowerTypes.kind_said(other)}")
		}
		found = match Objects.field_of(shape, key) {
			Ok(entry) => entry
			Err(Missing) => return Err("the key `${key}` added to an object after its literal")
		}
		given = LowerTypes.item_at(ready.stack_entries, size - 1).kind
		if LowerTypes.field_of_kind(given)? != found.field {
			return Err(field_mixed({ key, had: found.field, given }))
		}
		value_instructions = LowerStack.read_instructions(ready, size - 1)
		stored = Objects.store_instructions({
			object_instructions: LowerStack.read_instructions(ready, size - 2),
			value_instructions,
			slot: found.slot,
			field: found.field,
		})
		rest = {
			..ready,
			stack_entries: ready.stack_entries.take_first(size - 2),
			out: ready.out.concat(stored),
		}
		Ok(LowerStack.push(rest, { kind: given, instructions: value_instructions }))
	}

	## `o.k++` and its kin of the object on top, a number's field: the number
	## read, stepped and stored, the old one left (postfix) or the new one
	## (prefix), through the first scratch `f64`.
	property_updated : Low, { key : Str, step : Bytecode.Update } -> Try(Low, Str)
	property_updated = |low, { key, step }| {
		ready = LowerStack.spill(low)
		size = ready.stack_entries.len()
		shape = match LowerTypes.item_at(ready.stack_entries, size - 1).kind {
			Object(found) => found
			Scalar(replaced) => return scalar_updated(ready, { replaced, key, step })
			other => {
				said = LowerTypes.kind_said(other)
				return Err("`++` or `--` of the property `${key}` of ${said}")
			}
		}
		found = object_entry({ shape, key })?
		if found.field != Number {
			return Err("`++` or `--` of the field `${key}`, which isn't a number")
		}
		object_instructions = LowerStack.read_instructions(ready, size - 1)
		old = ready.frame
		stepped = [LocalGet(old), F64Const(step.delta), F64Add]
		value_instructions = object_instructions
			.concat(Objects.load_instructions(found))
			.append(LocalTee(old))
			.concat(stepped.drop_first(1))
		stored = Objects.store_instructions({
			object_instructions,
			value_instructions,
			slot: found.slot,
			field: Number,
		})
		answer = match step.fixity {
			Postfix => [LocalGet(old)]
			Prefix => stepped
		}
		rest = {
			..ready,
			stack_entries: ready.stack_entries.take_first(size - 1),
			out: ready.out.concat(stored),
		}
		Ok(LowerStack.push(rest, { kind: Number, instructions: answer }))
	}

	## The local of field `slot` of a scalar replaced site's objects, or the
	## refusal of a field its literal's shape didn't place. While the pass over
	## the places finds the shapes, no local is placed yet and the instructions
	## are dropped, so any local stands in.
	field_local : Low, { site : U64, slot : U64 } -> Try(U64, Str)
	field_local = |low, { site, slot }|
		match low.scalars {
			Unplaced => Ok(0)
			Placed(places) =>
				match places.find_first(|each| each.site == site) {
					Ok(found) => Ok(found.first + slot)
					Err(_) => Err("an object scalar replaced with no fields placed")
				}
		}

}

## Whether a value of `given` may be put in an array whose items each hold
## `held`: its field is theirs, or, while the kinds are gathered, one of them
## is still pending.
item_fits : Context, { held : Fields.ArrayItem, given : Kind } -> Try({}, Str)
item_fits = |context, { held: items, given }| {
	# An `i64[]`'s words take an `Integer`, or a number kava proved an i64.
	if items == Settled(Whole) and (given == Integer or given == Number) {
		return Ok({})
	}
	field = LowerTypes.field_of_kind(given)
		.map_err(|_| "an array's item that is ${LowerTypes.kind_said(given)}")?
	pending = Fields.is_item_pending(items) or Fields.is_pending(field)
	if Settled(field) == items or (context.gathering and pending) {
		Ok({})
	} else {
		match LowerHeap.item_kind(context, items) {
			Ok(kind) if LowerTypes.kind_said(kind) == LowerTypes.kind_said(given) =>
				Err("an array of ${items_said(kind)} given one of another shape")
			# An empty literal's items are the first kind put in that isn't a
			# number (LowerSignatures.roc's `found_hints`), so a number put in
			# may have come before or after them: say both, and no order.
			Ok(kind) if given == Number => {
				others = "another push or store puts ${items_said(kind)} in"
				Err("a number put in an array that ${others}, and an array's items are of one kind")
			}
			Ok(kind) =>
				Err("an array of ${items_said(kind)} given ${LowerTypes.kind_said(given)}")
			Err(why) => Err(why)
		}
	}
}

## `a[i]` of the array and the double index on top, in line, as the item
## routine reads it: the index set into the scratch `f64` `index` and the
## array into the scratch `i64` `array`, a trap (`unreachable`, the
## routine's) unless the index is a whole number, not below 0 and below the
## length, then the item at it loaded as its field's wasm value. It is the
## routine's own test and load with no call.
checked_read_instructions : U64, { index : U64, field : Fields.Field } -> List(Wasm.Instruction)
checked_read_instructions = |array, { index, field }| {
	record = [LocalGet(array), I32WrapI64]
	List.join([
		[
			LocalSet(index),
			LocalSet(array),
			LocalGet(index),
			F64Const(0.0),
			F64Ge,
			LocalGet(index),
		],
		record,
		[
			I64Load(Arrays.length_place),
			F64ConvertI64U,
			F64Lt,
			I32And,
			LocalGet(index),
			F64Trunc,
			LocalGet(index),
			F64Eq,
			I32And,
			I32Eqz,
			If(Empty),
			Unreachable,
			End,
		],
		record,
		[
			I32Load(Arrays.items_place),
			LocalGet(index),
			I32TruncF64U,
			I32Const(Arrays.item_shift(field)),
			I32Shl,
			I32Add,
		],
		Arrays.item_load_instructions(field),
	])
}

## The code that makes a number put in an `i64[]`'s words its word (exact:
## kava proved it an i64); none for any other.
word_made : Fields.ArrayItem, Kind -> List(Wasm.Instruction)
word_made = |items, given|
	if items == Settled(Whole) and given == Number {
		[I64TruncF64S]
	} else {
		[]
	}

## `a[i] = x` into an `i64[]`'s words, the array, a whole index and an
## `Integer` `x` on top, through the depth locals of the index and `x` and
## the scratch `i64` for the array: an index inside the array (one unsigned
## compare with the length, below 0 being past it) is stored in line, and
## any other goes to the words' `store` routine, which pushes at the length
## and traps elsewhere; a store its loop's test proved inside (`unchecked`)
## is the in-line store alone. `x` is left.
word_stored : Low, Bool -> List(Wasm.Instruction)
word_stored = |low, unchecked| {
	base = low.stack_entries.len()
	index = low.integers + base + 1
	x = low.integers + base + 2
	array = low.texts
	record = [LocalGet(array), I32WrapI64]
	taken = [
		LocalSet(x),
		LocalSet(index),
		LocalSet(array),
	]
	in_line = List.join([
		record,
		[
			I32Load(Arrays.items_place),
			LocalGet(index),
			I32WrapI64,
			I32Const(Arrays.item_shift(Whole)),
			I32Shl,
			I32Add,
			LocalGet(x),
			I64Store(Arrays.item_place),
			LocalGet(x),
		],
	])
	if unchecked {
		return taken.concat(in_line)
	}
	store = array_routine(low, { held: Whole, number: Arrays.store_routine })
	List.join([
		taken,
		[LocalGet(index)],
		record,
		[
			I64Load(Arrays.length_place),
			I64LtU,
			If(Value(I64)),
		],
		in_line,
		[
			Else,
			LocalGet(array),
			LocalGet(index),
			F64ConvertI64S,
			LocalGet(x),
			store,
			End,
		],
	])
}

## What an array of items of a kind holds, for a refusal.
items_said : Kind -> Str
items_said = |kind| match kind {
	Number => "numbers"
	Integer => "i64 words"
	Text => "strings"
	Boolean => "booleans"
	Array(_) => "arrays"
	_ => "objects"
}

## The call of the array routine that does what the numbers' routine
## `number` does, for an array of these items.
array_routine : Low, { held : Fields.Field, number : U64 } -> Wasm.Instruction
array_routine = |low, chosen| {
	first = low.routines + Strings.routines_count
	Call(first + Arrays.routine_of(chosen))
}

## `a[i] = x` of a number, the array, the index and `x` on top, by the
## scratch locals: an index inside the array is stored in line, and any
## other goes to the `store` routine, which pushes at the length and traps
## elsewhere. `x` is left.
number_stored : Low, Wasm.Instruction -> List(Wasm.Instruction)
number_stored = |low, store| {
	index = low.frame
	x = low.frame + 1
	array = low.texts
	record = [LocalGet(array), I32WrapI64]
	# The index is whole, not below 0 and below the length.
	inside = [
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
	stored_or_called = [
		I32Load(Arrays.items_place),
		LocalGet(index),
		I32TruncF64U,
		I32Const(3),
		I32Shl,
		I32Add,
		LocalGet(x),
		F64Store(Arrays.item_place),
		LocalGet(x),
		Else,
		LocalGet(array),
		LocalGet(index),
		LocalGet(x),
		store,
		End,
	]
	taken = [
		LocalSet(x),
		LocalSet(index),
		LocalSet(array),
		LocalGet(index),
		F64Const(0.0),
		F64Ge,
		LocalGet(index),
	]
	List.join([
		taken,
		record,
		inside.append(If(Value(F64))),
		record,
		stored_or_called,
	])
}

## A refusal of a field written with a value of another kind than its own.
field_mixed : {
	key : Str,
	had : Fields.Field,
	given : Kind,
} -> Str
field_mixed = |{ key, had, given }| {
	held = LowerTypes.kind_said(LowerTypes.kind_of_field(had))
	"the field `${key}` holding ${held} and ${LowerTypes.kind_said(given)}"
}

## A scalar replaced literal's field `key: value`, the value on top (in its
## local, `field_set` spilled the stack) and the object under it: the value
## set in the field's local, a key new to the literal added to its shape.
scalar_field_set : Low, { replaced : Replaced, key : Str } -> Try(Low, Str)
scalar_field_set = |ready, { replaced, key }| {
	size = ready.stack_entries.len()
	given = LowerTypes.item_at(ready.stack_entries, size - 1).kind
	field = LowerTypes.field_of_kind(given)?
	(slot, made) = match Objects.field_of(replaced.shape, key) {
		Ok(found) if found.field == field => (found.slot, replaced.shape)
		Ok(found) => return Err(field_mixed({ key, had: found.field, given }))
		Err(Missing) => (replaced.shape.len(), replaced.shape.append({ key, field }))
	}
	local = LowerHeap.field_local(ready, { site: replaced.site, slot })?
	code = LowerStack.read_instructions(ready, size - 1).append(LocalSet(local))
	entry = { kind: Scalar({ ..replaced, shape: made }), held: Virtual }
	Ok({
		..ready,
		stack_entries: ready.stack_entries.take_first(size - 2).append(entry),
		out: ready.out.concat(code),
	})
}

## `o.k = v` of a scalar replaced object, the value on top (spilled) and the
## object under it: the value set in the field's local, and left.
scalar_written : Low, { replaced : Replaced, key : Str } -> Try(Low, Str)
scalar_written = |ready, { replaced, key }| {
	size = ready.stack_entries.len()
	found = match Objects.field_of(replaced.shape, key) {
		Ok(entry) => entry
		Err(Missing) => return Err("the key `${key}` added to an object after its literal")
	}
	given = LowerTypes.item_at(ready.stack_entries, size - 1).kind
	if LowerTypes.field_of_kind(given)? != found.field {
		return Err(field_mixed({ key, had: found.field, given }))
	}
	local = LowerHeap.field_local(ready, { site: replaced.site, slot: found.slot })?
	value_instructions = LowerStack.read_instructions(ready, size - 1)
	rest = {
		..ready,
		stack_entries: ready.stack_entries.take_first(size - 2),
		out: ready.out.concat(value_instructions).append(LocalSet(local)),
	}
	Ok(LowerStack.push(rest, { kind: given, instructions: value_instructions }))
}

## `o.k++` and its kin of a scalar replaced object on top, a number's field:
## its local stepped, the old number left (postfix) or the new (prefix).
scalar_updated : Low,
{
	replaced : Replaced,
	key : Str,
	step : Bytecode.Update,
} -> Try(Low, Str)
scalar_updated = |ready, { replaced, key, step }| {
	found = LowerHeap.object_entry({ shape: replaced.shape, key })?
	if found.field != Number {
		return Err("`++` or `--` of the field `${key}`, which isn't a number")
	}
	local = LowerHeap.field_local(ready, { site: replaced.site, slot: found.slot })?
	code = match step.fixity {
		Postfix => [
			LocalGet(local),
			LocalGet(local),
			F64Const(step.delta),
			F64Add,
			LocalSet(local),
		]
		Prefix => [
			LocalGet(local),
			F64Const(step.delta),
			F64Add,
			LocalTee(local),
		]
	}
	rest = { ..ready, stack_entries: ready.stack_entries.drop_last(1) }
	Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
}

## An unguarded read by a double index tests it whole, not below 0 and
## below the length, traps on any other (`unreachable`, the routine's), and
## loads an `i64[]`'s word with an `i64.load`.
expect {
	code = checked_read_instructions(7, { index: 3, field: Whole })
	tests = code.keep_if(
		|each|
			match each {
				F64Ge | F64Lt | F64Trunc | Unreachable | I64Load(_) => True
				_ => False
			},
	)
	tests.len() == 6
}
