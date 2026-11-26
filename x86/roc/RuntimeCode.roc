## This module assembles the runtime's whole machine code, the list of
## statements every compiled program carries after its own: Runtime's
## routines, then the object table's, then the language's, then the array
## methods', then the string methods', then inspect's, then the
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
import ObjectTable
import Runtime
import RuntimeTexts
import SpareKeeping
import StringMethods
import Timers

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
			.concat(Inspect.items)
			.concat(Collections.items)
			.concat(Timers.items)
			.concat(RuntimeTexts.text_statements)

	## The labels of `items` whose routines keep the spare registers
	## (SpareKeeping's rule), so Registers stores and loads none of them
	## around a call of one.
	spare_keeping_labels : Set(Str)
	spare_keeping_labels = SpareKeeping.spare_keeping_labels(RuntimeCode.items)

	# `===` and truthiness, which the bank race calls each transfer, keep
	# them; the methods that call back, and the property search, which uses
	# r9 to r11, don't.
	expect {
		kept = RuntimeCode.spare_keeping_labels
		calling_back = [Runtime.map, Runtime.for_each, Runtime.sort, "runtime_collection_for_each"]
		kept.contains(Runtime.strict_equal)
			and kept.contains(Runtime.truthy)
			and !calling_back.any(|label| kept.contains(label))
			and !kept.contains("runtime_get_property_hashed")
	}
}
