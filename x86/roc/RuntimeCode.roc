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
import Collections
import Inspect
import LanguageRoutines
import NumberReading
import ObjectTable
import OwnedLowering
import Runtime
import RuntimeBuilders
import RuntimeTexts
import StringMethods
import Timers
import TypedLowering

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
