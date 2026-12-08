## This module holds the layout of a value's 8 bytes, NaN-boxed, which the
## lowering and the runtime share.
##
## A number is its IEEE double, as it is. Any other value is a NaN no
## arithmetic makes: its top 16 bits are a tag from 0xFFF9 up, and its low
## 48 a payload, a pointer or a constant. The doubles x86-64 makes as NaNs
## are 0x7FF8... (`NaN`) and 0xFFF8... (`0 / 0`), both below every tag, so a
## value is a number exactly when it is below `Boxing.first_tag` shifted
## into place, one unsigned compare.
##
## | top 16 bits | value | low 48 bits |
## |---|---|---|
## | below 0xFFF9 | a number | (the double's) |
## | 0xFFF9 | `undefined`, `null`, `false`, `true` | 0, 1, 2, 3 |
## | 0xFFFA | a string | its address |
## | 0xFFFB | an array | its address |
## | 0xFFFC | a plain object | its address |
## | 0xFFFD | a function | its closure record's address |
## | 0xFFFE | a Map, a Set or an iterator | its record's address |
## | 0xFFFF | a `boolean[]` laid out as bytes | its record's address |
##
## Every value has these bits wherever it is held, so a kind known before
## the program runs costs no conversion where two ways meet and the kind
## becomes unknown; a known kind only lets the code skip the tag's test.
Boxing :: [].{

	## The tag of `undefined`, `null` and the booleans, and the least tag:
	## a value whose top 16 bits are below it is a number.
	first_tag : I64
	first_tag = 0xFFF9

	string_tag : I64
	string_tag = 0xFFFA

	array_tag : I64
	array_tag = 0xFFFB

	object_tag : I64
	object_tag = 0xFFFC

	## A function's tag. Its payload is a closure record's address: 8 bytes
	## holding the distance from them to the code a call through the value
	## enters, 8 the distance from them to the text console.log writes
	## (`[Function: f]`), 8 the count of captures, then each capture's cell's
	## address, 8 bytes each (0 for a function known before the program runs).
	function_tag : I64
	function_tag = 0xFFFD

	## The tag of a Map, a Set and an iterator over one or over an array.
	## The payload is a record's address whose first 8 bytes say which:
	## 0 a Map, 1 a Set (then their size, the entries used, their room and
	## the entries' address: 16 bytes each, a key and a value, a Set's value
	## its key, a deleted entry's key `Boxing.gone_bits`; then its index,
	## Collections.roc's header), 2 an iterator
	## (then what it walks, its place there and what it gives: 0 keys, 1
	## values, 2 entries).
	collection_tag : I64
	collection_tag = 0xFFFE

	## The highest tag a value has today: a tag above it is one no routine
	## knows (the typed-array design's raw 0xFFFF), which a test that answers
	## for every tag (a `setcc`) sends to a stop first
	## (quality_assurance/check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale).
	last_tag : I64
	last_tag = Boxing.collection_tag

	## A `boolean[]` laid out as bytes (ItemLayouts' `Bytes`, HeapKinds'
	## `BooleanBytes`): the typed-array design's raw tag. Only code that knows
	## the layout reads its items; every other routine that tests tags stops
	## on it by name
	## (quality_assurance/check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale),
	## but for `console.log`'s and
	## `join`'s, which read a boxed copy (RawArrays.roc).
	raw_array_tag : I64
	raw_array_tag = 0xFFFF

	## The key of a Map's or a Set's deleted entry: a constant no program
	## makes, so a walk under way passes it and keeps its place.
	gone_bits : I64
	gone_bits = constant_bits(0xFF)

	## How far a tag is shifted into a value's top bits.
	tag_shift : U8
	tag_shift = 48

	undefined_bits : I64
	undefined_bits = constant_bits(0)

	null_bits : I64
	null_bits = constant_bits(1)

	false_bits : I64
	false_bits = constant_bits(2)

	true_bits : I64
	true_bits = constant_bits(3)

	## A tag in its place: the bits a pointer is or-ed with to box it.
	tag_bits : I64 -> I64
	tag_bits = |tag| (tag.to_u64_wrap() * 0x1000000000000).to_i64_wrap()

	## `true` is the constants' tag with payload 3, read as a signed word.
	expect Boxing.true_bits == -1970324836974589

	## A string's tag sits in the top 16 bits.
	expect Boxing.tag_bits(Boxing.string_tag).to_u64_wrap() == 0xFFFA000000000000

	## `false` is the constants' tag with payload 2.
	expect Boxing.false_bits.to_u64_wrap() == 0xFFF9000000000002

	## `undefined` and `null` differ in their last bit alone, so one test of
	## a value or-ed with 1 finds both (Lowering's `deferred_lookup_items`).
	expect I64.bitwise_or(Boxing.undefined_bits, 1) == Boxing.null_bits
}

constant_bits : I64 -> I64
constant_bits = |payload| Boxing.tag_bits(Boxing.first_tag) + payload
