## This module assembles the runtime's whole machine code, the list of
## statements every compiled program carries after its own: Runtime's
## routines, then the object table's, then the language's, then the array
## methods', then the string methods', then the numbers read from text, then inspect's, then the
## collections', then the timers', then the texts.
##
## It stands apart from Runtime, its one caller being `Lowering`, because
## the parts it puts together import Runtime for the routines' names and
## labels (the texts, the timers, the collections, inspect, the array
## methods and the language's routines), and Roc forbids the import cycle
## Runtime would make by listing them itself: so the list of every part
## lives one module above them all.
import ArrayMethods
import Assembly
import Boxing
import Collections
import Inspect
import LanguageRoutines
import Moves
import NumberReading
import ObjectTable
import OwnedLowering
import RawArrays
import Runtime
import RuntimeBuilders
import RuntimeTexts
import StringMethods
import Timers
import TypedLowering
import X86

RuntimeCode :: [].{

	## Every routine, Runtime's, the object table's, the language's, the
	## array methods', the string methods', inspect's, the collections', then
	## the timers', then every text under its label.
	items : List(Assembly.Statement)
	items =
		Runtime.routine_items
			.concat(ObjectTable.items)
			.concat(LanguageRoutines.items)
			.concat(ArrayMethods.items)
			.concat(StringMethods.items)
			.concat(NumberReading.items)
			.concat(Inspect.items)
			.concat(Collections.items)
			.concat(Timers.items)
			.concat(OwnedLowering.routine_items)
			.concat(TypedLowering.routine_items)
			.concat(RawArrays.items)
			.concat(RuntimeTexts.text_statements)

	## The labels of the runtime's stops (RuntimeBuilders.stop_labels), found
	## once, when js-x86 is built, not on every compile.
	stop_labels : Set(Str)
	stop_labels = RuntimeBuilders.stop_labels(RuntimeCode.items)

	## Every label the runtime names, found once, when js-x86 is built. It
	## names no label of a program's, so a program reads it beside its own
	## names (`Lowering.is_outside`), never joined into them.
	named : Set(Str)
	named = Assembly.named_labels(RuntimeCode.items)
}

## The runtime's stops are the routines RuntimeBuilders declares, and each
## declared one ends the program reading no frame (`stops_checked`).
expect {
	checked = RuntimeBuilders.stops_checked(RuntimeCode.items, { calls: Runtime.stop_calls })
	checked == Ok({})
}

## Each declared stop's code reads only the registers it declares
## (`Moves.declared_reads_checked`).
expect Moves.declared_reads_checked(RuntimeCode.items) == Ok({})

## Where a value of tag `tag` goes from the runtime's label `start`, read off
## its statements as the processor takes them: past the routine's work up
## to its first tag load, then past its tests (`cmp rcx, tag` and a
## `jcc`), to the label a taken test or a `jmp`
## sends it to (`Arm`), or on into code past the tests (`Past`), which reads
## the value as the tag it was last tested against. It reads a dispatch
## alone: any statement but those (and a stop's text, `stopping_items`)
## ends the walk as `Past`.
tag_arm : List(Assembly.Statement), { start : Str, tag : I64 } -> [Arm(Str), Past, Unstarted]
tag_arm = |statements, { start, tag }| {
	var $first = Err(Unstarted)
	var $index = 0
	while $first == Err(Unstarted) and $index < statements.len() {
		match statements.get($index) {
			Ok(Mark(label)) if label == start => {
				$first = Ok($index + 1)
			}
			_ => {}
		}
		$index = $index + 1
	}
	match $first {
		Err(_) => Unstarted
		Ok(marked) => {
			# The routine's own work before its first tag load (a frame, a
			# store, a call) is passed over; a jump before it ends the walk.
			var $loaded = Err(Unloaded)
			var $before = marked
			while $loaded == Err(Unloaded) and $before < statements.len() {
				$loaded = match statements.get($before) {
					Ok(
						Instruction(Shift({ operation: Shr, reg: Rcx, count })),
					) if count == Boxing.tag_shift =>
						Ok($before + 1)
					Ok(JmpTo(_)) | Ok(JccTo(_)) => Err(Jumped)
					_ => Err(Unloaded)
				}
				$before = $before + 1
			}
			first = $loaded ?? statements.len()
			var $tested = 0
			var $answer = Err(Walking)
			var $at = first
			while $answer == Err(Walking) {
				$answer = match statements.get($at) {
					Ok(Instruction(AluImm({ operation: Cmp, to: Rcx, value }))) => {
						$tested = value.to_i64()
						Err(Walking)
					}
					Ok(Instruction(MovRegReg(_)))
					| Ok(
						Instruction(
							Shift(
								{
									operation: Shr,
									reg: Rcx,
									count: _,
								},
							),
						),
					) =>
						Err(Walking)
					Ok(JccTo({ condition, label })) =>
						match jcc_outcome(condition, { tag, tested: $tested }) {
							Taken => Ok(Arm(label))
							Passed => Err(Walking)
							Unread => Ok(Past)
						}
					Ok(JmpTo(label)) => Ok(Arm(label))
					# A stop's text, its `jmp` next (`stopping_items`).
					Ok(LeaTo({ to: Rsi, label: _ })) => Err(Walking)
					_ => Ok(Past)
				}
				$at = $at + 1
			}
			$answer ?? Past
		}
	}
}

## Whether a `jcc` after `cmp rcx, tested` is taken with `tag` in `rcx`.
jcc_outcome : X86.Condition, { tag : I64, tested : I64 } -> [Taken, Passed, Unread]
jcc_outcome = |condition, { tag, tested }| {
	taken = match condition {
		B => Ok(tag < tested)
		Ae => Ok(tag >= tested)
		E => Ok(tag == tested)
		Ne => Ok(tag != tested)
		_ => Err(Unread)
	}
	match taken {
		Ok(True) => Taken
		Ok(False) => Passed
		Err(_) => Unread
	}
}

## A raw tag no value has yet, the typed-array design's 0xFFFF: a routine
## that branches on tags meets it, or any tag added later, at a stop.
unknown_tag : I64
unknown_tag = 0xFFFF

## Whether `tag` from `start` reaches one of the runtime's stops.
is_stopped : Str, I64 -> Bool
is_stopped = |start, tag|
	match tag_arm(RuntimeCode.items, { start, tag }) {
		Arm(label) => RuntimeCode.stop_labels.contains(label)
		_ => False
	}

## `String(x)`'s text names each tag: a string, an array and an object go
## to their own arms, and a tag it doesn't know stops, never read as an
## object (it was, before
## quality_assurance/check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale
## held every dispatch).
expect {
	arm = |tag| tag_arm(RuntimeCode.items, { start: "runtime_text_of", tag })
	arm(Boxing.string_tag) == Arm("runtime_text_of_string")
		and arm(Boxing.array_tag) == Arm("runtime_text_of_array")
		and arm(Boxing.object_tag) == Arm("runtime_text_of_object")
		and is_stopped("runtime_text_of", unknown_tag)
		and !is_stopped("runtime_text_of", Boxing.object_tag)
}

## A walk's next item reads an array's items only for an array: a Map or a
## Set goes to its own arm, and any other tag stops, never read as an
## array (an object was, before).
expect {
	arm = |tag| tag_arm(RuntimeCode.items, { start: Runtime.next_item, tag })
	arm(Boxing.array_tag) == Past
		and arm(Boxing.collection_tag) == Arm("runtime_next_item_collection")
		and is_stopped(Runtime.next_item, Boxing.object_tag)
		and is_stopped(Runtime.next_item, unknown_tag)
		and !is_stopped(Runtime.next_item, Boxing.array_tag)
}

## The other routines the class held: a Map's or a Set's walk, a number
## made of a value, `concat` and an object's keys each stop on a tag they
## don't know; a number made of a constant does not.
expect {
	is_stopped("runtime_collection_next", unknown_tag)
		and is_stopped(Runtime.to_number, unknown_tag)
		and is_stopped(Runtime.to_number, Boxing.string_tag)
		and !is_stopped(Runtime.to_number, Boxing.first_tag)
		and is_stopped(Runtime.concat_item, unknown_tag)
		and !is_stopped(Runtime.concat_item, Boxing.object_tag)
}

## An object's keys, read by a spread of its fields and by an object
## rest's (LanguageRoutines' `keyed`), stop on a tag they don't know: such
## a value was taken to have no properties, silently, before. A Map's or
## a Set's, which has none, does not stop.
expect {
	is_stopped("runtime_spread_fields", unknown_tag)
		and is_stopped("runtime_properties_left", unknown_tag)
		and !is_stopped("runtime_spread_fields", Boxing.collection_tag)
}
