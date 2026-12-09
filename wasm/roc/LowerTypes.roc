## This module is the wasm lowering's vocabulary (wasm/roc/Lower.roc and its
## Lower* parts): the types every part shares (a value's `Kind`, what a slot
## `Holds`, a place's `State`, a run's `Low`, a code's `Context`, the
## program's `Shared` facts, and the loop and branch facts a context carries),
## each in its one home here, and the small facts of them several parts read
## (a routine's function index, a list's item, a kind's field and name).

import js.Ast
import js.Bytecode
import Classes
import Fields
import Printing
import Strings
import Structure
import Wasm
import kava.KavaTypes
import kava.KavaTypingProved
import x86.IntegerSlots
import x86.LoweringBasics

LowerTypes :: [].{

	## What a value on the stack is: a number, a string, a boolean, a function
	## by its code, `console`, its `log`, or the `undefined` a call of it
	## answers. Only numbers, strings and booleans are wasm values; the rest are
	## known at compile time and have no code.
	Kind : [
		Number,
		# A number kava's types prove an `i32` or an `i64`, held as an `i64`: a
		# typed local or parameter, and an operation whose answer kava proves an
		# integer (`is_whole_answer`), its range trapped (`range_guarded`).
		Integer,
		Text,
		Boolean,
		# An array (wasm/roc/Arrays.roc), a NaN-boxed `i64`, by its items' field
		# (wasm/roc/Fields.roc).
		Array(Fields.ArrayItem),
		# An array's `push`, which a method lookup on it finds.
		ArrayPush,
		# An array's `join` and a string's `slice`, which a method lookup finds,
		# the receiver under it: neither has a value at run time.
		ArrayJoin,
		TextSlice,
		# A string's `charCodeAt`, `indexOf` or `includes`, by its name, which a
		# method lookup finds, the receiver under it (Strings.roc's reads).
		TextRead(Str),
		# A plain object (wasm/roc/Objects.roc), a NaN-boxed `i64`, by its shape:
		# the keys its literal writes and what each holds.
		Object(Fields.Shape),
		# An object scalar replaced (`Placement`): the one value of its site, by
		# its literal's place, never allocated; its fields are wasm locals, so it
		# has no wasm value of its own.
		Scalar(Replaced),
		Function(U64),
		Console,
		Log,
		Undefined,
		# `Math`, and one of its methods that a method lookup on it finds.
		MathObject,
		MathMethod(Str),
		# A class's table (wasm/roc/Classes.roc), by the class's name, and a
		# method a lookup on an instance finds, by its code: neither has a value
		# at run time, since a method call on an instance is a direct call.
		ClassTable(Str),
		MethodOf(U64),
		# One of kava's conversions (`toI32`, `toI64`, `toNumber`, `divTrunc`),
		# by its name and the name's place (where kava places its trap), for its
		# call: it has no value at run time.
		Conversion({ name : Str, at : Ast.Where }),
		# `process`, which the front end declares nowhere, for its `.argv`
		# (wasm/roc/Arguments.roc): it has no value at run time.
		Process,
		# The builtin `Number`, for its call of a string or a number: it has no
		# value at run time.
		NumberFunction,
		# A Map by its key and the field its values hold, and a Set by its
		# items' key (wasm/MAPS.md), each a NaN-boxed `i64`. Neither is
		# compiled yet: every instruction on one refuses by name
		# (LowerInstructions.roc's `map_refusal`).
		Map(Fields.Key, Fields.Field),
		Set(Fields.Key),
		# A Map's or a Set's method that a method lookup finds, by its name,
		# the receiver under it: it has no value at run time.
		MapMethod(Str),
		# A Map's `keys()`, `values()` or `entries()`, which only a
		# `for ... of` takes, by the Map's key and value fields.
		MapWalk(
			{
				keyed_by : Fields.Key,
				holding : Fields.Field,
				part : [Keys, Values, Entries],
			},
		),
		# The entry a walk of a Map is at, by its key and value fields, which
		# only a `[key, value]` pattern takes apart.
		MapEntry(Fields.Key, Fields.Field),
	]

	## A code's parameters' kinds and its result's, from its calls and its
	## returns (`signatures_of`).
	Signature : { parameters : List(Kind), result : Kind }

	## Where a value on the stack is now: on wasm's stack, in its depth's
	## local, or nowhere, for a kind with no wasm value.
	Held : [OnStack, InLocal, Virtual]

	StackEntry : { kind : Kind, held : Held }

	## What a slot holds once it is assigned: nothing yet, numbers, strings,
	## booleans, arrays or objects of one shape. A slot's local has one type in
	## all its function.
	Holds : [
		Unset,
		HoldsNumber,
		HoldsText,
		HoldsBoolean,
		HoldsArray(Fields.ArrayItem),
		HoldsObject(Fields.Shape),
		HoldsScalar(Replaced),
	]

	## A scalar replaced object's site, by its `NewObject`'s place, and its
	## shape so far.
	Replaced : { site : U64, shape : Fields.Shape }

	## Where the fields of the scalar replaced objects of a code are: unplaced
	## while the pass over its places finds their shapes (`states_of`, whose
	## instructions are dropped), then the first local of each site's, its fields
	## after it in their shape's order.
	Placement : [Unplaced, Placed(List({ site : U64, first : U64 }))]

	## An empty array literal's items, by its site (Fields.roc's `Pending`):
	## the field of what a push or a store onto it puts in, gathered as the
	## signatures are.
	Hint : Fields.Hint

	## Every code's signature and the hints of the empty array literals, as
	## `signatures_of` gathers them, and each code's walk in the pass that found
	## them settled, over these signatures and hints (`Unwalked` for a code
	## refused there, and for every code when the passes' bound ends them).
	Gathered : {
		signatures : List(Signature),
		hints : List(Hint),
		walks : List([Unwalked, Walked(StatesWalk)]),
	}

	## What a code's pass knows at a place: the kinds on the stack, bottom
	## first, which slots are certainly assigned, and what each holds.
	State : {
		kinds : List(Kind),
		assigned : List(Bool),
		holds : List(Holds),
	}

	## Where a code's locals are: its frame size, where the scratch `f64`s and
	## the number and boolean depth locals start; `texts`, the scratch `i64`,
	## with a string's depth locals after it; and `routines`, the first string
	## routine's function index.
	Layout : {
		frame : U64,
		texts : U64,
		routines : U64,
		# The first `Integer` depth local, an `i64` a depth.
		integers : U64,
		scalars : Placement,
	}

	## The lowering of a run so far: the code's layout, the stack, the slots
	## assigned and what they hold, and the instructions made.
	Low : {
		frame : U64,
		texts : U64,
		routines : U64,
		integers : U64,
		scalars : Placement,
		stack_entries : List(StackEntry),
		assigned : List(Bool),
		holds : List(Holds),
		out : List(Wasm.Instruction),
	}

	## How a code uses a slot: a plain variable (an `f64` local), a box that
	## holds a function declaration for good, a box of the program's own code
	## holding a top-level constant (`TopConstant`, by its slot there), or a box
	## a closure captures, which isn't compiled.
	SlotUse : [
		Plain,
		Known(U64),
		Constant(U64),
		# A box of the program's own code holding a class's table for good.
		Table(Str),
		Captured,
	]

	## A top-level variable of the program's own code that functions read and
	## nothing changes: set once, by a `SetBoxed` in the program's own scope,
	## and never written again, there or in any function. kava refuses a
	## top-level call made before a `const` its callee reads (kava/LANGUAGE.md;
	## the kava-faults lane's rule), so a program it accepts sets each one
	## before any read of it can run, whatever calls come first. The program's
	## own code keeps it in its
	## local as a plain variable; a function reads it as a constant, a number
	## the program wrote as a literal, or else from its wasm global, which the
	## program's own code sets beside its local.
	TopConstant : {
		slot : U64,
		kind : Kind,
		read_as : [Literal(F64), Global(U64)],
	}

	## What lowering a code needs to know of it.
	Context : {
		program : Bytecode.Program,
		code : Bytecode.Code,
		slots : List(SlotUse),
		# The places of the declarations' `MakeClosure`s at the code's start.
		declared : Set(U64),
		is_main : Bool,
		# The code's index in the program.
		index : U64,
		# Each empty array literal's items, as far as they are known, and once
		# gathered, each site's items (empty while gathering).
		hints : List(Hint),
		hint_items : Dict(Fields.Site, Fields.ArrayItem),
		# Each string constant's address in memory, by its text.
		constants : Dict(Str, U64),
		routines : U64,
		# The first of Strings.roc's reads, the module's last routines.
		reads : U64,
		imported : U64,
		# The top-level constants, by slot.
		top_constants : Dict(U64, TopConstant),
		# The program's classes, their instances' shapes by the class's name, and
		# the address of an instance's mark.
		classes : List(Classes.Class),
		instances : Dict(Str, Fields.Shape),
		mark_at : U64,
		# Every code's signature, this one's among them.
		signatures : List(Signature),
		signature : Signature,
		# While the signatures are gathered, a call's arguments and a return's
		# value aren't held to them.
		gathering : Bool,
		# What kava's types prove each operation answers
		# (KavaTypingProved.Proved's `expressions`), and the plain variables
		# they prove integers, each an `i64` local.
		operations : Dict(KavaTypingProved.Site, KavaTypes.Shape),
		integer_slots : Set(U64),
		# The array literals of `i64[]`s kept as words (Shared's `words`).
		words : Set(Ast.Where),
		# The places of the code's object literals scalar replaced (`Scalar`).
		scalar_sites : List(U64),
		# The traps kava found (KavaProgram.Read's `traps`), by place.
		traps : Dict(Ast.Where, List(LoweringBasics.Trap)),
		# The `++` of an `i64` counter that can't pass 2^53 - 1, by the place of
		# its `UpdateLocal` (`bounded_steps`), lowered with no range trap.
		bounded_steps : Set(U64),
		# The loops whose one push a pass is reserved for before them
		# (`presized_loops`), by the place of the instruction before the loop.
		presized : Dict(U64, Presized),
		# The item reads and stores whose index a test before their loop proved
		# inside the array (`hoisted_loop`), lowered with no test of their own:
		# empty but in a loop's tested copy.
		unchecked : Set(Ast.Where),
		# The `if`s lowered branch-free (`branch_free_tests`), by the place of
		# their first jump: empty but in the last lowering's body.
		branch_free : Dict(U64, BranchFree),
		# The conditionals lowered as an `i64` `select` (`integer_selects`), by
		# the place of their comparison, and the places of the products of
		# `Integer`s that need no check (LowerProducts.roc's `small_products`):
		# both empty but in the last lowering's body.
		selects : Dict(U64, Selected),
		small_products : Set(U64),
		# The products made before their loop (`invariant_products`), and once
		# their locals are placed, each one's local by the place of its `*`, and
		# each loop's products by the place of the instruction before it: empty
		# but in the last lowering's body.
		invariants : List(Invariant),
		hoisted : Dict(U64, U64),
		hoists : Dict(U64, List(Hoist)),
		# The loops whose passes hand the heap back (wasm/roc/PassReset.roc), each
		# its head's place and the local its mark is saved in: empty but in the
		# last lowering's body.
		resets : Dict(U64, U64),
		# The literals rule O1 frees at every `return` (`owned_sites`), each by
		# its place, the `i64` local its value is kept in: empty but in the last
		# lowering's body.
		owned : Dict(U64, U64),
		# The owned literals rule O2 frees when they run again, each by its
		# place: empty but in the last lowering's body.
		remade : Set(U64),
		# The divisions paired with a remainder of the same two `Integer`s
		# (LowerDivisions.roc), each end by its place, with its pair's quotient
		# local: empty but in the last lowering's body.
		quotients : Dict(U64, Quotient),
	}

	## How a division or a `%` paired with its other (LowerDivisions.roc's
	## `paired_divisions`) takes the truncated quotient: the first end makes
	## it into the pair's `i64` local, the second reads it there. An end of no
	## pair is `Alone`.
	Quotient : [Alone, Makes(U64), Reads(U64)]

	## A loop-invariant `i64` product (`invariant_products`): the place of its
	## `*`, the place of the instruction before its loop, and its two operands.
	Invariant : {
		at : U64,
		before : U64,
		left : Bytecode.Op,
		right : Bytecode.Op,
	}

	## An invariant product made before its loop, into its own local.
	Hoist : {
		local : U64,
		left : Bytecode.Op,
		right : Bytecode.Op,
	}

	## A refusal, at a place.
	Refusal : { at : U64, why : Str }

	## Each place's state, `Unseen` where no path reaches.
	States : List([Unseen, Seen(State)])

	## A code's walk (`walked_states`): its states, and whether it passed by no
	## refusal.
	StatesWalk : { states : States, clean : Bool }

	## The function index of Arguments.roc's routine `number`, given the
	## strings' first: after Printing.roc's own routines.
	arguments_routine : U64, U64 -> U64
	arguments_routine = |routines, number| {
		first = routines + Printing.first_offset + Printing.own_routines_count
		first + number
	}

	## The function index of Printing.roc's routine `number`, given the
	## strings' first.
	printing_routine : U64, U64 -> U64
	printing_routine = |routines, number| routines + Printing.first_offset + number

	## The function index of code `index`, after the module's `imported`
	## functions.
	code_function : U64, U64 -> U64
	code_function = |imported, index| index + imported

	## A refusal of a variable that holds two kinds, a number first, then a
	## string, a boolean, an array.
	mixed_said : Holds, Holds -> Str
	mixed_said = |one, other| {
		rank = |held| match held {
			HoldsNumber => 0
			HoldsText => 1
			HoldsBoolean => 2
			HoldsArray(_) => 3
			_ => 4
		}
		said = |held| match held {
			HoldsNumber => "a number"
			HoldsText => "a string"
			HoldsBoolean => "a boolean"
			HoldsArray(_) => "an array"
			_ => "an object"
		}
		if rank(one) == 4 and rank(other) == 4 {
			return "a variable holding objects of two shapes"
		}
		if rank(one) == 3 and rank(other) == 3 {
			return "a variable holding arrays of two kinds of items"
		}
		(first, second) = if rank(one) <= rank(other) {
			(one, other)
		} else {
			(other, one)
		}
		"a variable holding ${said(first)} and ${said(second)}"
	}

	## What a variable holds once a value of a kind is set in it, for a kind a
	## variable may hold.
	holds_of : Kind -> [Holding(Holds), NotHeld]
	holds_of = |kind| match kind {
		Number | Integer => Holding(HoldsNumber)
		Text => Holding(HoldsText)
		Boolean => Holding(HoldsBoolean)
		Array(items) => Holding(HoldsArray(items))
		Object(shape) => Holding(HoldsObject(shape))
		Scalar(replaced) => Holding(HoldsScalar(replaced))
		_ => NotHeld
	}

	## The item at an index every caller knows is inside the list.
	item_at : List(item), U64 -> item
	item_at = |
		items,
		index,
	| items.get(index) ?? crash "LowerTypes.item_at: an index inside its list"

	## The list with the item at an index every caller knows is inside it set.
	item_set : List(item), { index : U64, replacement : item } -> List(item)
	item_set = |items, { index, replacement }|
		items.set(index, replacement) ?? crash "LowerTypes.item_set: an index inside its list"

	## What every code's lowering shares: the string constants, the first
	## routine's function index, whether the module has a heap, and the
	## program's top-level constants.
	Shared : {
		# Each string constant's address, by its text.
		constants : Dict(Str, U64),
		routines : U64,
		# The first of Strings.roc's reads, after Arguments.roc's routines.
		reads : U64,
		# The module's imports' count (`program_module`'s): code k is function
		# `imported` + k.
		imported : U64,
		heap : Bool,
		top_constants : List(TopConstant),
		# What kava's types prove each operation answers.
		operations : Dict(KavaTypingProved.Site, KavaTypes.Shape),
		hints : List(Hint),
		classes : List(Classes.Class),
		# The address of an instance's mark, the key of its first entry.
		mark_at : U64,
		# Each code's object literals js-x86's escape facts prove `Local`, by
		# their places: the ones a lowering may scalar replace (`Scalar`).
		replaceable_sites : List(List(U64)),
		# Each code's object and array literals whose values die when the call
		# that made them returns (Kinds.roc's `is_owned`), by their places, and
		# whether the module frees at all (no exports): rule O1's facts
		# (`owned_sites`).
		owned_sites : List(List(U64)),
		# Each code's string sites whose values die when the call that made them
		# returns (Kinds.roc's `owned_strings`), by their places: rules O1 and
		# O2's strings, found once each code's kinds are known; empty before.
		owned_strings : List(List(U64)),
		frees : Bool,
		# Each code's locals kava's types prove an `i32` or an `i64`, by slot
		# (IntegerSlots.roc's `whole_locals_of`).
		whole_locals : List(List(IntegerSlots.Whole)),
		# The traps kava found, by place.
		traps : Dict(Ast.Where, List(LoweringBasics.Trap)),
		# How many slots the program's own scope has (its top-level names).
		top_scope : U64,
		# Each code's slots' uses, by its index (`slot_uses_of`), worked out once
		# for these top-level constants rather than at each pass over a code.
		slot_uses : List(List(SlotUse)),
		# The codes a pass whose heap is handed back may call, and those that may
		# allocate (wasm/roc/PassReset.roc), each by its index.
		clean_codes : Set(U64),
		allocating_codes : Set(U64),
		# The array literals of `i64[]`s the program keeps as words, by their
		# places (x86/roc/LaidOut.roc's decision, Lower.roc's `word_literals`).
		words : Set(Ast.Where),
	}

	## A code's parameters' and result's kinds as kava's types prove them, by
	## its code's index: `Untyped` where a type has no kind here (a class's
	## instance) or the code has no signature.
	Typed : {
		parameters : List([Typed(Kind), Untyped]),
		result : [Typed(Kind), Untyped],
		# The parameters typed an `i32` or an `i64`, by slot, each with its
		# type's range.
		wholes : List(IntegerSlots.Whole),
	}

	## A loop whose every pass pushes one item onto an array local: the array's
	## slot, the counter's, and the bound's instructions, between the head's
	## counter and its `<`.
	Presized : {
		array : U64,
		counter : U64,
		bound_ops : List(Bytecode.Op),
	}

	## A list's items by a key of each, built once (a program's or a code's),
	## so a lookup is no scan of the list at each instruction (QUADRATIC.md,
	## entry 14). The first item of a key wins, as a scan's first match did.
	first_by_key = |items, { key, value }| {
		var $found = Dict.empty()
		for each in items {
			match $found.get(key(each)) {
				Ok(_) => {}
				Err(_) => {
					$found = $found.insert(key(each), value(each))
				}
			}
		}
		$found
	}

	## What the gathering's walks settled, for the last lowering: the
	## signatures they read (`signatures_of`'s), each code's walk in the pass
	## that settled them, and whether the top-level constants are those the
	## walks read, with no pending site.
	Settled : {
		signatures : List(Signature),
		walks : List([Unwalked, Walked(StatesWalk)]),
		constants_kept : Bool,
	}

	## Whether a kind names an array or an object with a pending site in it
	## (Fields.is_pending).
	is_pending_kind : Kind -> Bool
	is_pending_kind = |kind| match kind {
		Array(items) => Fields.is_item_pending(items)
		Object(shape) => Fields.is_pending(Object(shape))
		Map(_, value) | MapEntry(_, value) => Fields.is_pending(value)
		MapWalk(walk) => Fields.is_pending(walk.holding)
		Number | Integer | Text | Boolean | ArrayPush | ArrayJoin | Scalar(_) => False
		TextSlice | TextRead(_) => False
		Function(_) | Console | Log | Undefined | MathObject | MathMethod(_) => False
		ClassTable(_) | MethodOf(_) | Conversion(_) | Process | NumberFunction => False
		Set(_) | MapMethod(_) => False
	}

	## A structure's item to lower, and whether it is in a hoisted loop's
	## tested copy, whose sites have no test of their own.
	Planned : { structured : Structure.Item, fast : Bool }

	## An `if (a && b && ...) n++` (or `n--`) lowered with no branch
	## (`branch_free_tests`): `n` steps by the test's `i32`, 0 or 1. `first` is
	## the place of the first jump after `a`, which is lowered as it was;
	## `jumps` are the test's jumps, straight code to the structure; `last` is
	## the step's `Pop`; `operands` are the reads after `a`.
	BranchFree : {
		first : U64,
		last : U64,
		jumps : List(U64),
		operands : List(FreeOperand),
		counter : U64,
		step_at : U64,
		step : Bytecode.Op,
	}

	## A read `&&` may take with no branch: a boolean local, an item of a
	## `boolean[]` local at an `Integer` local, or a comparison of two `Integer`
	## locals or whole literals. None has an effect, and none traps but the
	## item's read outside its array, which stays checked mode's (below).
	FreeOperand : [
		Flag(U64),
		Item(
			{
				array : U64,
				index : U64,
				site : Ast.Where,
			},
		),
		Compared(
			{
				left : Leaf,
				right : Leaf,
				operator : Ast.BinaryOperator,
			},
		),
	]

	## A comparison's side: an `Integer` local or a whole literal.
	Leaf : [Slot(U64), Whole(I64)]

	## A conditional of two integer arms after a comparison, lowered as an
	## `i64` `select` (LowerSelects.roc's `integer_selects`): `at` is the
	## comparison's place, lowered as it was; `last` the second arm's last;
	## `jumps` the conditional's two, straight code to the structure; `held`
	## the arm taken when the comparison holds, `otherwise` the other.
	Selected : {
		at : U64,
		last : U64,
		jumps : List(U64),
		held : Leaf,
		otherwise : Leaf,
	}

	## An `Integer`'s range, both ends in it, as kava's facts carry a type's.
	IntegerRange : { low : I64, high : I64 }

	## A kind's name, for a refusal.
	kind_said : Kind -> Str
	kind_said = |kind| match kind {
		Number | Integer => "a number"
		Text => "a string"
		Boolean => "a boolean"
		Array(_) => "an array"
		ArrayPush => "an array's `push`"
		ArrayJoin => "an array's `join`"
		TextSlice => "a string's `slice`"
		TextRead(name) => "a string's `${name}`"
		Object(_) | Scalar(_) => "an object"
		Function(_) => "a function"
		Console => "console"
		Log => "console.log"
		Undefined => "undefined"
		MathObject => "Math"
		MathMethod(name) => "`Math.${name}`"
		ClassTable(name) => "the class `${name}`'s table"
		MethodOf(_) => "a method"
		Conversion({ name, .. }) => "`${name}`"
		Process => "`process`"
		NumberFunction => "`Number`"
		Map(_, _) => "a Map"
		Set(_) => "a Set"
		MapMethod(name) => "a Map's or a Set's `${name}`"
		MapWalk({ part, .. }) => "a Map's `${walk_said(part)}()`"
		MapEntry(_, _) => "a Map's entry"
	}

	## A Map walk's method, by its part.
	walk_said : [Keys, Values, Entries] -> Str
	walk_said = |part| match part {
		Keys => "keys"
		Values => "values"
		Entries => "entries"
	}

	## Whether a kind is a Map, a Set, or one of their methods, walks or
	## entries: none is compiled yet (wasm/MAPS.md), so every instruction
	## that takes one refuses by name (LowerInstructions.roc's
	## `map_refusal`).
	is_collection : Kind -> Bool
	is_collection = |kind| match kind {
		Map(_, _) | Set(_) | MapMethod(_) | MapWalk(_) | MapEntry(_, _) => True
		Number | Integer | Text | Boolean | Array(_) | ArrayPush | ArrayJoin => False
		TextSlice | TextRead(_) => False
		Object(_) | Scalar(_) | Function(_) | Console | Log | Undefined => False
		MathObject | MathMethod(_) | ClassTable(_) | MethodOf(_) => False
		Conversion(_) | Process | NumberFunction => False
	}

	## Whether a kind is a value wasm holds: a number, a string or a boolean.
	is_value : Kind -> Bool
	is_value = |kind| match kind {
		Number | Integer | Text | Boolean | Array(_) | Object(_) => True
		_ => False
	}

	## A string constant's boxed bits.
	text_bits : Context, Str -> I64
	text_bits = |context, text| Strings.boxed_bits(text_address(context, text))

	## A string constant's address.
	text_address : Context, Str -> U64
	text_address = |context, text| {
		missing = "LowerTypes.text_address: every text pushed and every key written is a constant"
		context.constants.get(text) ?? crash missing
	}

	## What an object's field holds for a value of a kind, or the refusal of a
	## kind no field holds.
	field_of_kind : Kind -> Try(Fields.Field, Str)
	field_of_kind = |kind| match kind {
		Number => Ok(Number)
		Boolean => Ok(Boolean)
		Text => Ok(Text)
		Array(items) => Ok(Array(items))
		Object(shape) => Ok(Object(shape))
		other => Err("an object's field holding ${kind_said(other)}")
	}

	## The kind of the value a field holds.
	kind_of_field : Fields.Field -> Kind
	kind_of_field = |field| match field {
		Number => Number
		Boolean => Boolean
		Text => Text
		Whole => Integer
		Array(items) => Array(items)
		Object(shape) => Object(shape)
	}
}
