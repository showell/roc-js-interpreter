## This module is the WebAssembly runtime's plain objects: their layout in
## linear memory, the two routines the lowering (wasm/roc/Lower.roc) calls,
## and an object's shape, the keys its literal writes and what each holds,
## which the lowering keeps in the object's kind.
##
## **An object is js-x86's object** (x86/roc/Runtime.roc's
## `container_items`, x86/roc/ObjectTable.roc). Its block starts with the
## heap's 8-byte header, the kind code 4 (Object) in the top 16 bits and the
## bytes asked in the low 47, and past it is the record the object's value
## points at, five words: its count of keys, its capacity, its entries'
## address, its table's address (0, none yet) and the count of entries the
## table covers. Room for its first 4 entries follows. An entry is 16 bytes:
## its key's address, a string's, raw, then its value, NaN-boxed as Boxing
## boxes every value (a number its double's bits, a boolean Boxing's false
## or true constant, a string, an array or an object its tag and address). A
## value that is an object is boxed with the tag 0xFFFC and the record's
## address, an `i64`.
##
## **A full object grows as js-x86's does**: its entries are copied to an
## Entries block (kind 5) of twice its capacity (`grow`). **The old entries'
## block is freed** when it is a block of its own, not the room inside the
## record's block (the first 4, at the record + 40), and the module frees
## (Arrays.roc's `Frees`). It is safe because the record's entries word is
## the only place that holds the block's address: `new` and `grow` alone
## write it, and every reader (`load_instructions`, `store_instructions`,
## `added_instructions`) loads it from the record and uses it at once, the
## value stored being a local's read or a load, never a call, so after the
## new address is stored nothing can reach the old block.
##
## **Every key is found at compile time.** An object's kind holds its shape,
## the keys its literal writes in order and what each holds, so a read or a
## write of `o.k` is a load or a store at the entry the key has, the place
## js-x86's FieldSlots guesses for a literal's key and tests in line; here
## the kind makes the test needless. A key the literal didn't write is
## refused, so an object's keys never change: no lookup at run time, and so
## no hash and no table, which js-x86 makes only on its first lookup of an
## object of 8 keys or more. The table's two words stay 0, as a js-x86
## object's are before that lookup.
##
## **A shape is a text** (`shape_with`, `fields_of`), so a kind holding one
## compares by `==` as every kind does: `pool:a,n:n,ok:b,name:t,at:{x:n}`,
## each key then what it holds (`n` a number, `b` a boolean, `t` a string,
## an array's items' mark in brackets, `[n]` for numbers, an object's own
## shape in braces). A mark of a field is Arrays.roc's mark of an item too.
## Only this module writes and reads it; a key is a name, so it holds none
## of `:`, `,`, the brackets and the braces.
import Arrays
import Strings
import Wasm

Objects :: [].{

	## What a field of an object holds.
	Field : [
		Number,
		Boolean,
		Text,
		# An array, by its items' mark (wasm/roc/Arrays.roc).
		Array(Str),
		Object(Str),
	]

	## A field's mark in a shape's text: `n`, `b`, `t`, `[items]` or
	## `{shape}`.
	mark_of : Objects.Field -> Str
	mark_of = |field| field_text(field)

	## The field a mark spells, `mark_of`'s inverse.
	field_of_mark : Str -> Objects.Field
	field_of_mark = |mark| mark_field(mark.to_utf8())

	## A field of a shape, by its key.
	Keyed : { key : Str, field : Objects.Field }

	## Where an object's first entries sit past its record: the room inside
	## the record's own block, after its five words.
	inline_room : I32
	inline_room = 40

	## `new()`: an object of no keys, its record allocated with room for 4
	## entries; it answers the boxed object.
	new_routine : U64
	new_routine = 0

	## `grow(record)`: the record's entries copied to a block of twice its
	## capacity, its capacity doubled. The caller calls it before the entry
	## that would pass the capacity is written.
	grow_routine : U64
	grow_routine = 1

	## The routines, in the order of their numbers above, given where the
	## module puts Strings' allocator, and whether `grow` frees (`free`).
	routines : { allocate : U64, free : Arrays.Frees } -> List(Strings.Routine)
	routines = |{ allocate, free }| [
		{
			signature: { parameters: [], results: [I64] },
			locals: [I32, I32],
			instructions: new_instructions(allocate),
		},
		{
			signature: { parameters: [I32], results: [] },
			locals: [I32, I32, I32, I32],
			instructions: grow_instructions({ allocate, free }),
		},
	]

	## How many routines `routines` gives.
	routines_count : U64
	routines_count = 2

	## Whether a text is a key the lowering takes: a name, a letter, `_` or
	## `$` and then those or digits. An index key (`"7"`) would go among the
	## entries in node's order, and a quoted key may hold the shape's marks.
	is_name : Str -> Bool
	is_name = |key| {
		bytes = key.to_utf8()
		match bytes.first() {
			Ok(first) => is_name_start(first) and bytes.all(is_name_byte)
			Err(_) => False
		}
	}

	## The shape with one more key, at the end.
	shape_with : Str, Objects.Keyed -> Str
	shape_with = |shape, { key, field }| {
		part = "${key}:${field_text(field)}"
		if shape == "" {
			part
		} else {
			"${shape},${part}"
		}
	}

	## A shape's fields, in the order of their entries.
	fields_of : Str -> List(Objects.Keyed)
	fields_of = |shape| {
		bytes = shape.to_utf8()
		if bytes.is_empty() {
			return []
		}
		var $fields = []
		var $start = 0
		var $at = 0
		var $depth = 0
		for byte in bytes {
			if byte == ',' and $depth == 0 {
				$fields = $fields.append(
					keyed_of(bytes.sublist({ start: $start, len: $at - $start })),
				)
				$start = $at + 1
			}
			$depth = $depth + depth_change(byte)
			$at = $at + 1
		}
		$fields.append(keyed_of(bytes.drop_first($start)))
	}

	## The entry a key has in a shape and what it holds, or `Missing`.
	field_of : Str, Str -> Try({ slot : U64, field : Objects.Field }, [Missing])
	field_of = |shape, key| {
		fields = Objects.fields_of(shape)
		for slot in 0..<fields.len() {
			match fields.get(slot) {
				Ok(found) if found.key == key => return Ok({ slot, field: found.field })
				_ => {}
			}
		}
		Err(Missing)
	}

	## The code that, from the boxed object on the stack, leaves the value of
	## the entry at `slot` as its kind's wasm value: a number's `f64`, a
	## boolean's `i32`, any other's boxed `i64`.
	load_instructions : { slot : U64, field : Objects.Field } -> List(Wasm.Instruction)
	load_instructions = |{ slot, field }| {
		entries = [I32WrapI64, I32Load(entries_place)]
		match field {
			Number => entries.append(F64Load(value_place(slot)))
			# The low word of `false_bits` is 2, of the true constant 3.
			Boolean => entries.concat([
				I32Load({ align: 2, offset: 16 * slot + 8 }),
				I32Const(1),
				I32And,
			])
			_ => entries.append(I64Load(value_place(slot)))
		}
	}

	## The code that stores the wasm value `value_instructions` leave, boxed,
	## in the entry at `slot` of the object `object_instructions` reads.
	store_instructions : {
		object_instructions : List(Wasm.Instruction),
		value_instructions : List(Wasm.Instruction),
		slot : U64,
		field : Objects.Field,
	} -> List(Wasm.Instruction)
	store_instructions = |{ object_instructions, value_instructions, slot, field }| {
		place = value_place(slot)
		stored = match field {
			Number => [F64Store(place)]
			Boolean => [
				I64ExtendI32U,
				I64Const(false_bits),
				I64Or,
				I64Store(place),
			]
			_ => [I64Store(place)]
		}
		object_instructions
			.concat([I32WrapI64, I32Load(entries_place)])
			.concat(value_instructions)
			.concat(stored)
	}

	## The code that adds the key at `key_at` as the entry at `slot`, the
	## object's count before it: the entries grown first when they are full,
	## the key's address and the value stored, and the count moved on.
	added_instructions : {
		object_instructions : List(Wasm.Instruction),
		value_instructions : List(Wasm.Instruction),
		slot : U64,
		field : Objects.Field,
		key_at : U64,
		grow : U64,
	} -> List(Wasm.Instruction)
	added_instructions = |
		{
			object_instructions,
			value_instructions,
			slot,
			field,
			key_at,
			grow,
		},
	| {
		grown = if is_full(slot) {
			object_instructions.concat([I32WrapI64, Call(grow)])
		} else {
			[]
		}
		key = object_instructions.concat([
			I32WrapI64,
			I32Load(entries_place),
			I64Const(key_at.to_i64_wrap()),
			I64Store({ align: 3, offset: 16 * slot }),
		])
		count = object_instructions.concat([
			I32WrapI64,
			I64Const((slot + 1).to_i64_wrap()),
			I64Store(record_word(0)),
		])
		grown
			.concat(key)
			.concat(
				Objects.store_instructions({
					object_instructions,
					value_instructions,
					slot,
					field,
				}),
			)
			.concat(count)
	}

	## The bits a record's address is or-ed with to box it, Boxing's
	## `tag_bits(object_tag)`.
	tag_bits : I64
	tag_bits = Arrays.header_bits(0xFFFC)
}

## A first byte of a name: a letter, `_` or `$`.
is_name_start : U8 -> Bool
is_name_start = |byte| {
	letter = (byte >= 'a' and byte <= 'z') or (byte >= 'A' and byte <= 'Z')
	letter or byte == '_' or byte == '$'
}

## A byte of a name past its first: those or a digit.
is_name_byte : U8 -> Bool
is_name_byte = |byte| is_name_start(byte) or (byte >= '0' and byte <= '9')

## How a byte of a shape's text moves the depth of the braces.
depth_change : U8 -> I64
depth_change = |byte| match byte {
	'{' | '[' => 1
	'}' | ']' => -1
	_ => 0
}

## A field's mark in a shape's text.
field_text : Objects.Field -> Str
field_text = |field| match field {
	Number => "n"
	Boolean => "b"
	Text => "t"
	Array(items) => "[${items}]"
	Object(inner) => "{${inner}}"
}

## One field of a shape's text, its key, `:` and its mark.
keyed_of : List(U8) -> Objects.Keyed
keyed_of = |bytes| {
	var $colon = 0
	for at in 0..<bytes.len() {
		if bytes.get(at) == Ok(':') and $colon == 0 {
			$colon = at
		}
	}
	key = Str.from_utf8(bytes.take_first($colon)) ?? crash "Objects.keyed_of: a key is a name"
	{ key, field: mark_field(bytes.drop_first($colon + 1)) }
}

## The field a mark's bytes spell.
mark_field : List(U8) -> Objects.Field
mark_field = |mark| {
	inside = mark.drop_first(1).drop_last(1)
	inner = Str.from_utf8(inside) ?? crash "Objects.mark_field: names and marks"
	match mark.first() {
		Ok('n') => Number
		Ok('b') => Boolean
		Ok('t') => Text
		Ok('[') => Array(inner)
		_ => Object(inner)
	}
}

## Whether an object of `count` keys has its entries full, so the next key
## grows them: its capacity is 4, doubled at each growth.
is_full : U64 -> Bool
is_full = |count| {
	var $capacity = 4
	for _ in 0..<64 {
		if count == $capacity {
			return True
		}
		if count < $capacity {
			return False
		}
		$capacity = $capacity * 2
	}
	False
}

## The kind codes of Heap.roc's `BlockKind`s, Object and Entries.
object_code : I64
object_code = 4

entries_code : I64
entries_code = 5

## The bytes a new object's block asks, past its header: the record's 40
## and room for 4 entries.
object_asked : I64
object_asked = 40 + 4 * 16

false_bits : I64
false_bits = Arrays.false_bits

## A word of a record, whole.
record_word : U64 -> Wasm.MemoryArgument
record_word = |offset| { align: 3, offset }

## The low 32 bits of the entries' address, in a record.
entries_place : Wasm.MemoryArgument
entries_place = { align: 2, offset: 16 }

## The value's word of the entry at `slot`, past the entries' address.
value_place : U64 -> Wasm.MemoryArgument
value_place = |slot| { align: 3, offset: 16 * slot + 8 }

## `new()`: the block's header, then the record: no keys, room for 4, the
## entries just past it, no table.
new_instructions : U64 -> List(Wasm.Instruction)
new_instructions = |allocate| {
	block = 0
	record = 1
	stored = |offset, value| [LocalGet(record)].concat(value).append(I64Store(record_word(offset)))
	[
		I32Const((object_asked + 8).to_i32_wrap()),
		Call(allocate),
		LocalTee(block),
		I64Const(Arrays.header_bits(object_code) + object_asked),
		I64Store(record_word(0)),
		LocalGet(block),
		I32Const(8),
		I32Add,
		LocalSet(record),
	]
		.concat(stored(0, [I64Const(0)]))
		.concat(stored(8, [I64Const(4)]))
		.concat(
			stored(
				16,
				[
					LocalGet(record),
					I32Const(40),
					I32Add,
					I64ExtendI32U,
				],
			),
		)
		.concat(stored(24, [I64Const(0)]))
		.concat(stored(32, [I64Const(0)]))
		.concat([
			LocalGet(record),
			I64ExtendI32U,
			I64Const(Objects.tag_bits),
			I64Or,
		])
}

## `grow(record)`: an Entries block of the capacity's 32 bytes (twice the
## entries), the full entries copied in, its address and the doubled
## capacity stored.
grow_instructions : { allocate : U64, free : Arrays.Frees } -> List(Wasm.Instruction)
grow_instructions = |{ allocate, free }| {
	record = 0
	room = 1
	asked = 2
	entries = 3
	old = 4
	[
		LocalGet(record),
		I32Load({ align: 2, offset: 8 }),
		LocalTee(room),
		I32Const(5),
		I32Shl,
		LocalTee(asked),
		I32Const(8),
		I32Add,
		Call(allocate),
		LocalTee(entries),
	]
		.concat([
			I64Const(Arrays.header_bits(entries_code)),
			LocalGet(asked),
			I64ExtendI32U,
			I64Or,
			I64Store(record_word(0)),
		])
		.concat([
			LocalGet(entries),
			I32Const(8),
			I32Add,
			LocalTee(entries),
			LocalGet(record),
			I32Load(entries_place),
			LocalGet(room),
			I32Const(4),
			I32Shl,
			MemoryCopy,
		])
		.concat(
			Arrays.old_freed_instructions({
				free,
				record,
				old,
				place: entries_place,
				inline: 40,
				size_instructions: [LocalGet(room), I32Const(4), I32Shl],
			}),
		)
		.concat([
			LocalGet(record),
			LocalGet(entries),
			I64ExtendI32U,
			I64Store(record_word(16)),
			LocalGet(record),
			LocalGet(room),
			I32Const(1),
			I32Shl,
			I64ExtendI32U,
			I64Store(record_word(8)),
		])
}

## The tag is Boxing's, 0xFFFC in the top 16 bits.
expect Objects.tag_bits.to_u64_wrap() == 0xFFFC000000000000

## `false_bits` is Boxing's `false`: the tag 0xFFF9 and the payload 2.
expect false_bits.to_u64_wrap() == 0xFFF9000000000002

## A shape's text and its fields, a nested object's shape among them.
expect {
	inner = Objects.shape_with("", { key: "x", field: Number })
	shape = Objects.shape_with(
		Objects.shape_with("", { key: "ok", field: Boolean }),
		{ key: "at", field: Object(inner) },
	)
	fields = Objects.fields_of(shape)
	shape == "ok:b,at:{x:n}" and fields == [
		{ key: "ok", field: Boolean },
		{ key: "at", field: Object("x:n") },
	]
}

## A key's entry is its place in the shape; a key not there is missing.
expect {
	shape = "a:n,b:{c:[n],d:t},e:[{x:n,y:[t]}]"
	Objects.field_of(shape, "e") == Ok({
		slot: 2,
		field: Array("{x:n,y:[t]}"),
	}) and Objects.field_of(shape, "c") == Err(Missing)
}

## A field's mark reads back as the field.
expect {
	fields = [
		Number,
		Boolean,
		Text,
		Array("n"),
		Array("[{a:t}]"),
		Object("p:[b]"),
	]
	fields.map(|field| Objects.field_of_mark(Objects.mark_of(field))) == fields
}

## The entries are full at 4 keys, then 8, 16 and so on.
expect [3, 4, 5, 8, 12, 16, 32].map(is_full) == [False, True, False, True, False, True, True]

## A key is a name.
expect [
	Objects.is_name("num_vars"),
	Objects.is_name("$x1"),
	Objects.is_name("7"),
	Objects.is_name("a b"),
	Objects.is_name(""),
] == [True, True, False, False, False]
