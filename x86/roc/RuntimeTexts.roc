## This module holds the texts the runtime writes and stops with (every
## message and word, each under its `runtime_text_` label) and
## `text_statements`, which lays their bytes down after the routines.
##
## It stands apart from Runtime, its one caller being `RuntimeCode`,
## because the texts' labels come from Runtime's label functions
## (`error_name_label`, `new_required_text`, `text_label`), so it imports
## Runtime; Roc forbids an import cycle, so Runtime cannot list it in its
## own routines, and `RuntimeCode` puts the two together.
import Assembly
import Heap
import NumberReading
import ObjectTable
import Runtime
import RuntimeBuilders

RuntimeTexts :: [].{

	## The texts' bytes, each a string as the heap holds one
	## (`Runtime.string_data`: its length in 8 bytes, its bytes, its hash),
	## and last the error's key.
	text_statements : List(Assembly.Statement)
	text_statements = {
		var $out = []
		for (label, text) in [texts, NumberReading.texts, Heap.texts, ObjectTable.texts].join() {
			$out = $out.concat([Mark(label), Data(Runtime.string_data(text))])
		}
		# The error's key: one byte, 0xFF, which no string a program writes
		# holds, since a string here is ASCII.
		# An instance's key, 0xFE, the same way.
		$out.concat([
			Mark(RuntimeBuilders.one_byte_texts),
			Data(one_byte_data),
			Mark(RuntimeBuilders.error_mark),
			Data(Runtime.bytes_data([0xFF])),
			Mark(RuntimeBuilders.instance_mark),
			Data(Runtime.bytes_data([0xFE])),
		])
	}
}

## The 256 one-byte strings (`RuntimeBuilders.one_byte_texts`), each laid
## out as `Runtime.string_data` lays one, 24 bytes apart.
one_byte_data : List(U8)
one_byte_data = {
	var $out = List.with_capacity(256 * 24)
	for byte in 0..<256 {
		$out = $out.concat(Runtime.bytes_data([byte.to_u8_wrap()]))
	}
	$out
}

## The one-byte strings take 24 bytes each, all 256 of them.
expect one_byte_data.len() == 256 * 24

## Every text, with its label.
texts : List((Str, Str))
texts = [
	(Runtime.text_label(Space), " "),
	(Runtime.text_label(Newline), "\n"),
	("runtime_text_undefined", "undefined"),
	("runtime_text_null", "null"),
	("runtime_text_false", "false"),
	("runtime_text_true", "true"),
	("runtime_text_infinity", "Infinity"),
	("runtime_text_negative_infinity", "-Infinity"),
	("runtime_text_not_a_number", "NaN"),
	("runtime_text_negative_zero", "-0"),
	("runtime_text_stack_overflow", "RangeError: Maximum call stack size exceeded\n"),
	("runtime_text_call_stack", "Maximum call stack size exceeded"),
	("runtime_text_invalid_array_length", "Invalid array length"),
	(
		"runtime_text_format_directive",
		"x86: console.log format directives (`%`) are not compiled yet\n",
	),
	(
		"runtime_text_array_from_length",
		Str.concat(
			"x86: `Array.from` of an object whose `length` is not a number, a boolean,",
			" null or undefined is not compiled yet\n",
		),
	),
	("runtime_text_name", "name"),
	("runtime_text_size", "size"),
	("runtime_text_entry_before", "Iterator value "),
	("runtime_text_entry_after", " is not an entry object"),
	("runtime_text_object_map", "[object Map]"),
	("runtime_text_object_set", "[object Set]"),
	("runtime_text_map_open", "Map("),
	("runtime_text_set_open", "Set("),
	("runtime_text_size_close", ") "),
	("runtime_text_empty_map", "Map(0) {}"),
	("runtime_text_empty_set", "Set(0) {}"),
	("runtime_text_deep_map", "[Map]"),
	("runtime_text_deep_set", "[Set]"),
	("runtime_text_arrow", " => "),
	(Runtime.new_required_text("Map"), "Constructor Map requires 'new'"),
	(Runtime.new_required_text("Set"), "Constructor Set requires 'new'"),
	(
		"runtime_text_callbacks_most",
		Str.concat(
			"x86: 100,000 timer callbacks have run,",
			" and an interval never cleared runs for good in node\n",
		),
	),
	(
		"runtime_text_collection_method",
		"x86: this method of a Map, a Set or an iterator is not compiled yet\n",
	),
	(
		"runtime_text_iterator_written",
		Str.concat(
			"x86: console.log of an iterator or a timer,",
			" or a string made of one, is not compiled yet\n",
		),
	),
	("runtime_text_cannot_read", "Cannot read properties of "),
	(Runtime.constant_assigned_text, "Assignment to constant variable."),
	("runtime_text_cannot_set", "Cannot set properties of "),
	("runtime_text_reading", " (reading '"),
	("runtime_text_setting", " (setting '"),
	("runtime_text_quote_closed", "')"),
	("runtime_text_message", "message"),
	(Runtime.error_name_label("Error"), "Error"),
	(Runtime.error_name_label("TypeError"), "TypeError"),
	(Runtime.error_name_label("RangeError"), "RangeError"),
	(Runtime.error_name_label("ReferenceError"), "ReferenceError"),
	(Runtime.error_name_label("SyntaxError"), "SyntaxError"),
	(
		"runtime_text_uncaught",
		Str.concat(
			"x86: a throw that nothing catches, which node reports with its source line,",
			" is not compiled yet\n",
		),
	),
	(
		"runtime_text_error_written",
		"x86: console.log of an error, which node writes with its stack, is not compiled yet\n",
	),
	(
		"runtime_text_instance_written",
		Str.concat(
			"x86: console.log of a class's instance, which node writes with its class's name,",
			" is not compiled yet\n",
		),
	),
	(
		"runtime_text_instance_listed",
		"x86: a class's instance listed or spread is not compiled yet\n",
	),
	(
		"runtime_text_out_of_memory",
		"x86: out of memory: the heap of 2 GiB is full of what is still reachable\n",
	),
	(
		"runtime_text_too_big",
		"x86: out of memory: a block of more than the heap's 2 GiB was asked for\n",
	),
	("runtime_text_no_heap", "x86: the heap could not be mapped\n"),
	("runtime_text_wrap_past", "x86: `wrapI32` of a number past 2^63 is not compiled yet\n"),
	("runtime_text_take_other", "kava: `take` moves an item out of a Map or an Array"),
	("runtime_text_heap_counts", "heap: "),
	("runtime_text_heap_allocations", " allocations, "),
	("runtime_text_heap_collections", " collections, "),
	("runtime_text_heap_peak", " pages at most; live at the exit: "),
	("runtime_text_heap_blocks", " blocks, "),
	("runtime_text_heap_asked", " bytes asked, "),
	("runtime_text_heap_held", " bytes in blocks, "),
	("runtime_text_heap_pages", " pages\n"),
	("runtime_text_length", "length"),
	("runtime_text_zero", "0"),
	(
		"runtime_text_remainder",
		"x86: `%` of numbers that are not whole numbers of at most 2^53 is not compiled yet\n",
	),
	(
		"runtime_text_not_iterable",
		Str.concat(
			"x86: a `for ... of` or an array pattern over a value that is neither",
			" an array nor a string is not compiled yet\n",
		),
	),
	("runtime_text_empty_array", "[]"),
	("runtime_text_comma", ","),
	("runtime_text_empty", ""),
	(
		"runtime_text_empty_reduce",
		Str.concat(
			"x86: `reduce` of an empty array with no first value,",
			" which throws in node, is not compiled yet\n",
		),
	),
	(
		"runtime_text_map_hole",
		Str.concat(
			"x86: `map` over an array its function shortened, which leaves holes in node,",
			" is not compiled yet\n",
		),
	),
	("runtime_text_empty_object", "{}"),
	("runtime_text_ref_open", "<ref *"),
	("runtime_text_ref_close", "> "),
	("runtime_text_circular_open", "[Circular *"),
	("runtime_text_circular_close", "]"),
	(
		"runtime_text_wide_char",
		"x86: `String.fromCharCode` of a code past ASCII is not compiled yet\n",
	),
	(
		"runtime_text_not_destructurable",
		"x86: an object pattern of null or undefined, which throws in node, is not compiled yet\n",
	),
	(
		"runtime_text_wide_argument",
		"x86: a program's argument that is not ASCII is not compiled yet\n",
	),
	("runtime_text_clock", "x86: the kernel's clock could not be read for `Date.now()`\n"),
	("runtime_text_type_number", "number"),
	("runtime_text_type_string", "string"),
	("runtime_text_type_boolean", "boolean"),
	("runtime_text_type_object", "object"),
	("runtime_text_type_function", "function"),
	(
		"runtime_text_power",
		Str.concat(
			"x86: `**` of numbers that are not whole, with a negative exponent,",
			" or past 2^53 in size, is not compiled yet\n",
		),
	),
	("runtime_text_deep_array", "[Array]"),
	("runtime_text_deep_object", "[Object]"),
	("runtime_text_colon", ": "),
	(
		"runtime_text_integer_key",
		"x86: an object with an integer key of ten digits or more is not compiled yet\n",
	),
	# Runtime's `not_compiled_items` makes its stops' messages of these.
	("runtime_text_index_named", "x86: an index of "),
	("runtime_text_index_by", " by "),
	("runtime_text_property_named", "x86: the property `"),
	("runtime_text_property_of", "` of "),
	("runtime_text_not_compiled_end", " is not compiled yet\n"),
	("runtime_text_written_end", ", written, is not compiled yet\n"),
	("runtime_text_conversion_end", ", which node would call here, is not compiled yet\n"),
	("runtime_text_kind_number", "a number"),
	("runtime_text_kind_string", "a string"),
	("runtime_text_kind_array", "an array"),
	("runtime_text_kind_object", "an object"),
	("runtime_text_kind_function", "a function"),
	("runtime_text_kind_boolean", "a boolean"),
	("runtime_text_kind_map", "a Map"),
	("runtime_text_kind_set", "a Set"),
	("runtime_text_kind_iterator", "an iterator"),
	("runtime_text_kind_timer", "a timer"),
	(
		"runtime_text_numbers_read_not_compiled",
		"x86: an array of numbers read where it has no item is not compiled yet\n",
	),
	(
		"runtime_text_array_hole",
		"x86: an array written past its end, leaving holes, is not compiled yet\n",
	),
	(
		"runtime_text_not_an_array",
		"x86: an array method called on a value that is not an array is not compiled yet\n",
	),
	(
		"runtime_text_many",
		"x86: console.log of an array or object of more than 100 items is not compiled yet\n",
	),
	(
		"runtime_text_object_keys",
		Str.concat(
			"x86: `Object.keys`, `values` or `entries` of a value that is not a plain object",
			" is not compiled yet\n",
		),
	),
	("runtime_text_object_object", "[object Object]"),
	(
		"runtime_text_rest_listed",
		"x86: an object pattern's rest of an array or a string is not compiled yet\n",
	),
	(
		"runtime_text_spread_error",
		"x86: an error's properties spread or taken by a pattern's rest are not compiled yet\n",
	),
	(
		"runtime_text_index_of_sought",
		Str.concat(
			"x86: a string's `indexOf` or `includes` of a value that is not a string",
			" is not compiled yet\n",
		),
	),
	(
		"runtime_text_to_string_not_function",
		Str.concat(
			"x86: an object whose `toString` and `valueOf` give no primitive (node throws",
			" \"TypeError: Cannot convert object to primitive value\") is not compiled yet\n",
		),
	),
	(
		"runtime_text_sort_answer",
		Str.concat(
			"x86: a `sort` whose function gives a value that is not a number, a boolean,",
			" null or undefined is not compiled yet\n",
		),
	),
	(
		"runtime_text_split_separator",
		"x86: `split` at a value that is not a string is not compiled yet\n",
	),
	("runtime_text_split_limit", "x86: `split` to a limit is not compiled yet\n"),
	(
		"runtime_text_radix",
		Str.concat(
			"x86: a number's `toString` in a radix that is no whole number from 2 to 36",
			" is not compiled yet\n",
		),
	),
	(
		"runtime_text_radix_number",
		Str.concat(
			"x86: a number's `toString` in a radix other than 10, of a number with a fraction",
			" or past 2^53 in size, is not compiled yet\n",
		),
	),
	(
		"runtime_text_repeat_count",
		"x86: `repeat` of a count that is not a whole number of at least 0 is not compiled yet\n",
	),
	(
		"runtime_text_pad",
		Str.concat(
			"x86: `padStart` or `padEnd` other than to a whole length with a string",
			" is not compiled yet\n",
		),
	),
	("runtime_text_string_too_long", "x86: a string of more than 2^30 bytes is not compiled yet\n"),
	(
		"runtime_text_affix",
		Str.concat(
			"x86: `startsWith` or `endsWith` of a value that is not a string, or from a place,",
			" is not compiled yet\n",
		),
	),
	(
		"runtime_text_replace",
		Str.concat(
			"x86: `replace` or `replaceAll` other than of a string by a string without `$`,",
			" or `replaceAll` of the empty string, is not compiled yet\n",
		),
	),
	(
		"runtime_text_text_of_function",
		"x86: a string made of a function, its source's text, is not compiled yet\n",
	),
	# A value whose tag a routine doesn't name stops it, never read as
	# another kind (quality_assurance/check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale).
	(
		"runtime_text_unknown_text_of",
		"x86: a string made of a value of a tag `String` doesn't know\n",
	),
	(
		"runtime_text_unknown_next_item",
		"x86: a walk's next item of a value that is no array, Map or Set\n",
	),
	(
		"runtime_text_unknown_to_number",
		"x86: a number made of a value that is no number or constant\n",
	),
	(
		"runtime_text_unknown_collection_next",
		"x86: a Map's or a Set's walk of a value that is neither\n",
	),
	("runtime_text_unknown_concat", "x86: `concat` of a value of a tag it doesn't know\n"),
	("runtime_text_unknown_keys", "x86: the properties of a value of a tag it doesn't know\n"),
	("runtime_text_unknown_tag", "x86: a value of a tag no routine knows\n"),
	("runtime_text_bytes_outside", "x86: a boolean[] read or written outside its items\n"),
	("runtime_text_words_outside", "x86: an i64[] read or written outside its items\n"),
	(
		"runtime_text_not_a_function",
		Str.concat(
			"x86: a call of a value that is not a function,",
			" which throws in node, is not compiled yet\n",
		),
	),
	(
		"runtime_text_add_not_compiled",
		"x86: `+` of a function, which node makes its source's text, is not compiled yet\n",
	),
	(
		"runtime_text_arithmetic_not_compiled",
		"x86: arithmetic on a value that is not a number is not compiled yet\n",
	),
	(
		"runtime_text_compare_not_compiled",
		"x86: an order of values that are not two numbers or two strings is not compiled yet\n",
	),
	(
		"runtime_text_value_not_written",
		"x86: console.log of this kind of value is not compiled yet\n",
	),
]
