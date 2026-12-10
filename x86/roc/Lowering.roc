## This module lowers a compiled JavaScript program (`Bytecode`) to x86-64
## (`Assembly` statements), one instruction's machine code after another, as
## the VM would run them. It holds the passes over the program's functions
## until their kinds settle (`items_with_numbers`), the walk over one function's
## instructions, and the match that hands each instruction to the module
## that lowers its family: `OperatorLowering`, `BuiltinLowering`,
## `CallLowering` and `IndexLowering`, beside `KnownFunctions`, which finds
## the functions known before the program runs, and `LoweringBasics`, the
## types and basics they all share. Classes are lowered too (the parser
## writes them as plain functions; `NewInstance` and `InstanceOf` below,
## `FieldSlots` and `MethodTables`). What it can't lower, a function known
## by its code met with another kind where two ways meet for one
## (x86/README.md, "Refused"), is refused by name before a byte is written.
##
## **EVERY VALUE'S KIND IS KNOWN BEFORE THE PROGRAM RUNS.** The lowering
## walks each function's instructions in order and keeps, for each slot of
## the frame and each place on the stack, what kind of value it holds
## (`Kind`). Where two ways meet (a jump's target, a loop's head) the kinds
## must agree, so no value needs a tag at run time: a number is its 8 bytes
## of IEEE double, a boolean 0 or 1, `undefined` 0. A function is known by
## which code it runs, and `console` and its `log` take no bytes at all.
##
## **KINDS ONLY RISE.** A function's parameters take the kinds its calls
## pass, and a call's result the kind its function returns, so the lowering
## passes over every function until those kinds settle: each pass lowers
## with the last pass's kinds. The first pass guesses each result and each
## parameter a number, so a function whose result comes back to it as its
## own argument (`run = step(run, op)`, the result of numbers) starts where
## it settles; a parameter guessed a value would make the result a value,
## which the call passes back while the parameter is found a number, and
## the two would swap for good. A guess may fall as well as rise (a
## parameter guessed a number, then found a string), so the passes take
## each pass's kinds as they come. A result that flows back into its own
## function's parameter (`x = t(x)`) can go round that way for good: the
## parameter a number gives a number, which the call takes as a value, which
## gives a value, which the call takes as a number. So once the kinds a pass
## begins with are ones an earlier pass began with, or `most_passes` have
## run, each pass's kinds are met with the last pass's (`met_kind`, as two
## ways meet at a loop's head), and only rise: a parameter from none to a
## kind to `Value`, a result from a kind to `Value`. Each pass that doesn't
## settle raises one, so the passes end within `most_rises`. A program
## that settles before then lowers as the passes found it. Every
## value has the same bits whatever its kind (`Boxing.roc`), so a call
## that passes a number to a parameter that holds a value, or a function
## that returns one where its calls take a value, needs no conversion.
##
## **A FRAME IS FIXED WHEN THE FUNCTION IS LOWERED.** A function's frame,
## below `rbp`, holds its slots (slot s at `rbp - 8(s + 1)`), then the
## bytecode's stack, as deep as the function ever makes it, so a push or a
## pop is a store or a load at a place known here. A call pushes its
## arguments, the last first, and the callee copies each to its parameter's
## slot; the result comes back in `rax`.
##
## **A FUNCTION KNOWN BEFORE THE PROGRAM RUNS TAKES NO BYTES.** A function
## whose captures are all names of such functions, or numbers held for good
## (`KnownFunctions.statics_of`: fib, which captures only itself) is known
## by its code alone, as
## `Function(code)`, and called directly. Where it is used as a value
## (stored, passed, returned) it becomes its closure record in the read-only
## segment, boxed with `Boxing.function_tag`, and it is `escaped_codes`.
## Any other function is made as it runs: `MakeClosure` takes a record from
## the heap and fills it with the cells of the variables it captures
## (`Boxing.roc` has the layout). A variable a closure captures, and that
## holds a value, lives in a cell of 8 bytes on the heap, its slot holding
## the cell's address, as the VM's box; its kind is `Value`. A call of a
## function known by its code is a direct call, `rbx` holding the record
## when it has one; any other is a call through the value, which enters the
## code at its value entry with `rcx` the count of arguments. A function a
## value may hold takes `Value` parameters, since no call shows what reaches
## it that way.
##
## **NUMBER-ONLY ARRAYS.** An array literal whose items are all known
## numbers, or that is empty, is made `Numbers`: an array that holds only
## numbers for good, so an item read of it is a known `Number`, with no tag
## to test where it is used. The rule that keeps that true is conservative,
## and every instruction is held to it as it is lowered
## (`numbers_escaping`): a `Numbers` value may be read for its `length`,
## walked by `for ... of`, read by a number index, written at a number index with a known number,
## given `push` of known numbers, printed by console.log, moved between the
## frame's own slots (never a cell, which a closure may write through) and
## the stack, dropped, and passed to a function called directly, by its
## code, whose parameter then holds it. Any other instruction that reaches
## one (stores it in an object, an array or a cell, returns it, calls a
## method or an operator on it, passes it through a value), a meeting of
## two ways where only one holds it, and a call that passes it to a
## parameter whose settled kind is not `Numbers` or of a function a value
## may hold (`numbers_escape`) is a refusal. Any refusal at all lowers the
## whole program again with no `Numbers` (`program_items`), so the rule
## can only take code to the fast way, never refuse a program. An item read
## that finds no item (past the end, or an index that is no whole number)
## would be `undefined` in node, which is no number: the executable stops
## there with a line saying so, as for the other things only the value
## decides.
##
## **INTEGER ARRAYS.** An array literal whose items are all whole number
## literals, each pushed as an `Integer` (`integer_literal`), is made
## `Integers` of their hull: an array of numbers whose items are, for good,
## whole numbers in that range, kept as doubles as `Numbers`' are, so the
## runtime and console.log read them as ever. An item read or walked is
## that `Integer`, made one from its double by one `cvttsd2si`. It is held
## to `Numbers`' rule and more: an item written or pushed must have been an
## `Integer` within the range before the walk made it a double
## (`integer_items_widened`), a parameter must settle at the same range,
## and two ways meeting with two ranges are a refusal. Any refusal lowers
## the program again with `Numbers` alone, then with neither
## (`program_items`), and a program with no such literal starts at
## `Numbers` (`has_integer_items`), so the rule only takes code to the fast
## way.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import js.ValueRules
import Assembly
import Boxing
import BuiltinLowering
import ColdPaths
import ConstantDivisor
import Emit
import FrameValues
import IntegerSelect
import ItemLayouts
import KnownFunctions
import LaidOut
import LoopInvariants
import LoweringBasics
import LoweringWork
import MagicDivision
import FieldSlots
import Intermediate
import HeapElementKinds
import HeapState
import MethodTables
import ObjectLiterals
import ObjectTable
import RawArrays
import CallLowering
import CountedWalks
import EqualityThreading
import Facts
import IndexLowering
import Inlining
import IntegerSlots
import OperatorLowering
import OwnedLowering
import TypedLowering
import Registers
import Remarks
import Runtime
import RuntimeBuilders
import RuntimeCode
import RuntimePosts
import ScalarReplacement
import ShapeGuards
import Sinking
import SkipThreading
import Versioning
import X86

Lowering :: [].{

	## The program's machine code, its entry first, or what in it can't be
	## lowered yet.
	program_items : Bytecode.Program -> Try(List(Assembly.Statement), [Refused(Str)])
	program_items = |compiled| {
		lowered = Lowering.program_lowering(compiled)?
		Ok(lowered.statements)
	}

	## The program's machine code, how many call sites `Inlining` put in
	## line and the instructions their bodies placed, and how many loops
	## `Versioning` placed twice and the instructions their fast copies hold:
	## the inlined program's, or the program's as it was when the inlined one
	## is refused, so inlining never refuses a program; and that program's
	## loops versioned, or the program as it was when the versioned one is
	## refused, so versioning never refuses one either. A program with no loop
	## to version is lowered once.
	##
	## `posts` says how the post-passes ran (RuntimePosts.posts' `way`).
	program_lowering : Bytecode.Program -> Try(Lowering.ProgramLowered, [Refused(Str)])
	program_lowering = |compiled| Lowering.program_lowering_with(
		compiled,
		{ flip: False, proved: LoweringBasics.unannotated },
	)

	## A function's registers: `Trying` in a program with a `try`, where
	## Registers renames nothing, else what it weighed and chose.
	RegistersChosen : [Trying, Chosen(Registers.Choice)]

	## A program lowered: its machine code, what Inlining and Versioning
	## did, how the post-passes ran, and the remarks of the lowering whose
	## code it is (Remarks.roc), which change no byte of it.
	ProgramLowered : {
		statements : List(Assembly.Statement),
		# The same code by its parts, the runtime's units done once kept by
		# their places (RuntimeBytes.code_of_parts encodes it).
		parts : List(RuntimePosts.CodePart),
		inlined : { sites : U64, instructions : U64 },
		versioned : { loops : U64, instructions : U64 },
		posts : Str,
		# What Registers weighed and chose in each function, for js-x86's
		# `registers` mode; it changes no byte of the code.
		registers : List({ index : U64, choice : Lowering.RegistersChosen }),
		remarks : List(Remarks.Remark),
		# What the lowering whose code it is proved of the program, whatever
		# the target (Facts.roc), which changes no byte of it either.
		analysis : Facts.Analysis,
		# Every lowering tried and Versioning's, with what each walked
		# (LoweringWork.roc), for js-x86's `work` mode; no byte of it either.
		work : LoweringWork.Work,
	}

	## The same, with each side exit of a versioned loop's fast copy also
	## taken at every eighth of its tests the program makes when `flip` says
	## so (js-x86's `guardsflip`, LoweringBasics.Versions' `flip`), and each
	## KavaScript's facts lowered (`LoweringBasics.Kava`): each `+` at a
	## place of its `appends` an owned append (kava's
	## `KavaOwnershipTypes.Append`'s `operator`, OwnedLowering.roc), and each
	## operation at a place of its `traps` trapping as checked mode throws
	## (TypedLowering.roc): none for JavaScript.
	program_lowering_with : Bytecode.Program,
	{ flip : Bool, proved : LoweringBasics.Proved } -> Try(
		Lowering.ProgramLowered,
		[Refused(Str)],
	)
	program_lowering_with = |compiled, { flip, proved }|
		limited_lowering(compiled, { flip, limits: X86Limits, proved }).map_ok(finished_lowering)

	## What the lowering proves of a program, whatever the target, or the
	## analysis's refusal: the program lowered as `program_lowering` lowers
	## it, but refused only for what the analysis can't type, never for
	## x86's own limits (LoweringBasics.Limits), so a backend that reads the
	## facts has them for every program the analysis types. Its choices
	## (counted walks, Inlining, the rule, Versioning) are the ones the
	## analysis's refusals alone make, so where x86's own refusal sent
	## js-x86 to a fallback, this analysis is the program's before the
	## fallback.
	program_analysis : Bytecode.Program -> Try(Facts.Analysis, [Refused(Str)])
	program_analysis = |compiled|
		limited_lowering(
			compiled,
			{
				flip: False,
				limits: AnalysisLimits,
				proved: LoweringBasics.unannotated,
			},
		).map_ok(|lowered| lowered.analysis)

	## `program_analysis` of a KavaScript program, with what kava's rules
	## proved of it (`LoweringBasics.Proved`): its traps, so its conversions
	## (`toI32`, `toI64`, `toNumber`, `divTrunc`) are known by their places
	## and not refused as names declared nowhere, and its proved kinds, under
	## the analysis's limits alone, as `program_analysis` runs.
	program_analysis_with : Bytecode.Program,
	LoweringBasics.Proved -> Try(
		Facts.Analysis,
		[Refused(Str)],
	)
	program_analysis_with = |compiled, proved|
		limited_lowering(
			compiled,
			{ flip: False, limits: AnalysisLimits, proved },
		).map_ok(|lowered| lowered.analysis)

	## What this module's lowerings decided to emit for an instruction, a
	## versioned loop's guard or exit, or a fast copy's side exit, as plain
	## data: `lowering_items` emits it.
	LoweringPlan : [
		## A proved integer's double at `place` truncated where it lies.
		IntegerTruncated({ place : X86.Mem }),

		## A builtin method's lookup on the `Value` at `receiver` put off to
		## its call: `undefined` and `null` alone read by the property
		## `reader` (the key's `key_label` and `hash`), which throws; any
		## other value goes on at `held`.
		LookupDeferred(
			{
				receiver : X86.Mem,
				held : Str,
				key_label : Str,
				hash : I64,
				reader : Str,
			},
		),

		## A whole number literal's `Integer` stored at `place`.
		IntegerPushed({ whole : I64, place : X86.Mem }),

		## A guard's test of the value or number at `from` for a whole number
		## of 32 bits, stored at the fast slot `to`; a jump to `failed` when
		## it isn't one (`int32_tested_items`).
		GuardTested(
			{
				from : X86.Mem,
				to : X86.Mem,
				failed : Str,
			},
		),

		## A guard's test of the value at `from` for an array whose header
		## says Int32, its tag `TagTested` (a `Value`'s) or `TagKnown` (an
		## `Array`'s), stored at the fast slot `to`; a jump to `failed` when
		## it isn't one (`int32_array_tested_items`).
		GuardArrayTested(
			{
				from : X86.Mem,
				tag : [TagTested, TagKnown],
				failed : Str,
				to : X86.Mem,
			},
		),

		## A fast copy's test of a store into a slot it keeps as `Int32Items`
		## (`fast_before`): the side exit's `flip`, then the value at `from`
		## tested for an array whose header says Int32, its tag `TagTested`
		## (a `Value`'s) or `TagKnown` (an `Array`'s), a jump to `failed`
		## when it isn't one (`int32_array_tested_items`).
		FastStoreTested(
			{
				flip : Flip,
				from : X86.Mem,
				tag : [TagTested, TagKnown],
				failed : Str,
			},
		),

		## A value copied into a slot as `made` says (`slot_copy_items`): a
		## slot's into its fast slot, by a guard, or the stack's top, by a
		## store.
		SlotCopied(PlaceCopy),

		## A versioned loop's exit: the fast slots copied back (`copies`),
		## then the jump to `target`.
		LoopExited({ copies : List(PlaceCopy), target : Str }),

		## A `boolean[]`'s byte at `index` of `receiver` tested where it lies,
		## a zero jumping to `target`; its slow way kava's `trap` throw
		## (TypedLowering's `read_throw`), or the layout's stop.
		## The emitter looks the layout's lowering up (`RawArrays.lowering_of`):
		## a `RawLowering` holds closures, which a plan, plain data, can't.
		ByteTested(
			{
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.ReadThrow, [NoTrap]),
				target : Str,
				way : { slow : Str, done : Str },
			},
		),

		## A constant's `bits` stored at `place`: a number, a boolean, `null`
		## or `undefined`.
		ConstantPushed({ bits : U64, place : X86.Mem }),

		## The string whose text is at `label` stored at `place`.
		TextPushed({ label : Str, place : X86.Mem }),

		## A template's string so far (`joined`) and its substitution
		## (`part`) joined with the piece after it (`piece_label`), in the
		## string's place.
		TemplateJoined(
			{
				joined : X86.Mem,
				part : X86.Mem,
				piece_label : Str,
			},
		),

		## A property of the value at `receiver` read as `read` says, its slow
		## way the runtime's `reader` of the key (`key_label`, `hash`).
		PropertyRead(
			{
				receiver : X86.Mem,
				key_label : Str,
				hash : I64,
				reader : Str,
				read : PropertyReading,
			},
		),

		## An array literal of the items at `item_places`, made at the
		## element kind `element_kind` says (`literal_element`), at `place`,
		## the first item's.
		ArrayMade(
			{
				item_places : List(X86.Mem),
				place : X86.Mem,
				element_kind : [Int32, Numbers, Values, Found],
			},
		),

		## An object made at `place`, the room of its literal's entries made
		## now when `room` is `InLine` (ObjectLiterals).
		ObjectMade({ place : X86.Mem, room : [InLine(U64), General] }),

		## A class's instance made at `place` and put in the place of its
		## class's `table`: its mark holding the table, then a key for each
		## class it is (`class_labels`).
		InstanceMade(
			{
				place : X86.Mem,
				table : X86.Mem,
				class_labels : List(Str),
			},
		),

		## `instanceof` of the value at `tested` and the class whose key is at
		## `class_label`, the boolean in the value's place.
		InstanceTested({ tested : X86.Mem, class_label : Str }),

		## An empty array made at `place`.
		EmptyArrayMade({ place : X86.Mem }),

		## An object literal's entry written: the value at `value_place` stored
		## in the `object` at its key (`key_label`), in the `room` the literal
		## made (`Entry`) or by the runtime (`General`).
		FieldStored(
			{
				object : X86.Mem,
				value_place : X86.Mem,
				key_label : Str,
				room : [Entry({ place : U64, count : U64 }), General],
			},
		),

		## `o.key = v`: the value at `value_place` written to the property
		## (`key_label`, `hash`) of the value at `receiver`, in line as
		## `field` says (`field_write_items`) or by the runtime, whose call
		## the loops' kept facts follow (`refresh`), then left in the
		## receiver's place.
		PropertyWritten(
			{
				field : FieldAccess,
				key_label : Str,
				hash : I64,
				receiver : X86.Mem,
				value_place : X86.Mem,
				refresh : LoopInvariants.Refresh,
			},
		),

		## An item read of an `Int32Items` array in a fast copy, a side
		## `exit` where it can't be (flipped as `flip` says), then on at
		## `done`.
		Int32ItemRead(
			{
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				flip : Flip,
				exit : ExitCode,
				done : Str,
			},
		),

		## An item write of an `Int32Items` array in a fast copy, of an
		## `int32` value or not, the value then in the receiver's place; a
		## side `exit` where it can't be, or always with `NoFastWay`; then on
		## at `done`.
		Int32ItemWritten(
			{
				access : Try(IndexLowering.ItemAccess, [NoFastWay]),
				receiver : X86.Mem,
				index : X86.Mem,
				value_place : X86.Mem,
				int32 : Bool,
				flip : Flip,
				exit : ExitCode,
				done : Str,
			},
		),

		## An item read of an array of numbers, its double `made` the
		## `Integer` it is from an array of whole numbers (`item_made`); the
		## slow way kava's `trap` throw, or the runtime's stop.
		NumbersItemRead(
			{
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.ReadThrow, [NoTrap]),
				made : [MadeInteger, KeptDouble],
				way : { slow : Str, done : Str },
			},
		),

		## An item read of any other value, its slow way kava's `trap` throw,
		## or the runtime's `get_index` after the index's `conversion`.
		ItemRead(
			{
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.ReadThrow, [NoTrap]),
				conversion : IndexConversion,
				way : { slow : Str, done : Str },
			},
		),

		## An item write, the value then in the receiver's place; its slow
		## way kava's store test (`trap`, TypedLowering's `store_test`), the
		## index's `conversion` and the runtime's `set_index`, whose call the
		## loops' kept facts follow (`refresh`).
		ItemWritten(
			{
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				value_place : X86.Mem,
				value_kind : LoweringBasics.Kind,
				stored : HeapElementKinds.ItemStored,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.BoundsTest, [NoTrap]),
				conversion : IndexConversion,
				refresh : LoopInvariants.Refresh,
				way : { slow : Str, done : Str },
				item_label : Str,
			},
		),

		## The value at `place` made an array of its items, in its place.
		ItemsListed({ place : X86.Mem }),

		## A walk of the value at `place` begun by the runtime, its iterator
		## in its place.
		WalkStarted({ place : X86.Mem }),

		## The item at `position` of the value at `place`, in its place.
		ItemTaken({ place : X86.Mem, position : U64 }),

		## The items from `position` of the value at `place`, an array in its
		## place.
		ItemsSliced({ place : X86.Mem, position : U64 }),

		## The value at `place` checked for one a pattern can take apart.
		DestructurableChecked({ place : X86.Mem }),

		## A `for ... of` step over the walk in `slot`: the next item stored
		## at `item_place`, or a jump to `exit_label` past the last; read as
		## `step` says: a raw layout's, a boxed array's (its double
		## `MadeInteger` from an array of whole numbers), or the runtime's
		## `Live` walk.
		## The emitter looks the layout's lowering up (`RawArrays.lowering_of`):
		## a `RawLowering` holds closures, which a plan, plain data, can't.
		WalkStepped(
			{
				slot : U64,
				item_place : X86.Mem,
				exit_label : Str,
				step : [
					Raw(ItemLayouts.ItemLayout),
					Boxed([MadeInteger, KeptDouble]),
					Live,
				],
			},
		),

		## The value at `from` copied to `to`.
		ValueCopied({ from : X86.Mem, to : X86.Mem }),

		## The two values on top (`under`, `top`) pushed again, at `next` and
		## `above`.
		PairDuplicated(
			{
				under : X86.Mem,
				top : X86.Mem,
				next : X86.Mem,
				above : X86.Mem,
			},
		),

		## The two values on top swapped.
		Swapped({ under : X86.Mem, top : X86.Mem }),

		## The three values on top turned: the third to the top.
		Rotated(
			{
				third : X86.Mem,
				second : X86.Mem,
				top : X86.Mem,
			},
		),

		## The value of the cell whose address is at `cell` pushed at `to`.
		CellLoaded({ cell : X86.Mem, to : X86.Mem }),

		## The value at `from` stored in the cell whose address is at `cell`.
		CellStored({ cell : X86.Mem, from : X86.Mem }),

		## A new cell, holding `undefined`, its address at `cell`.
		CellMade({ cell : X86.Mem }),

		## The cell whose address is at `cell` copied to a new one, its
		## address there.
		CellCopied({ cell : X86.Mem }),

		## `a[i]++` and its kin: the runtime's read, step by the double
		## `delta`'s bits and write, the index's `conversion` first, the old
		## value the answer (`Postfix`) or the new (`Prefix`), in the
		## receiver's place.
		IndexUpdated(
			{
				receiver : X86.Mem,
				index : X86.Mem,
				delta : I64,
				fixity : [Postfix, Prefix],
				conversion : IndexConversion,
			},
		),

		## `slot += n` of two known numbers: the sum stored at `slot_place`
		## and at `top`.
		NumberAddedToSlot({ slot_place : X86.Mem, top : X86.Mem }),

		## `-` of the `Integer` at `place`, in its place.
		IntegerNegated({ place : X86.Mem }),

		## A `%` that shares its `divTrunc`'s `idiv`: the remainder the call
		## `kept` moved into the `first` operand's place.
		RemainderMoved({ kept : X86.Mem, first : X86.Mem }),

		## A jump to `target`.
		Jumped({ target : Str }),

		## A method's name read of the `receiver_kind` at `receiver` into
		## `result`: from the instance's class's table where `table` names
		## its expected places and its slow way's labels (MethodTables), else
		## by the runtime's `reader` of the key (`key_label`, `hash`).
		MethodRead(
			{
				receiver : X86.Mem,
				receiver_kind : LoweringBasics.Kind,
				key_label : Str,
				hash : I64,
				reader : Str,
				result : X86.Mem,
				table : [
					Table(
						{
							guesses : List(FieldSlots.ExpectedPlace),
							way : { slow : Str, done : Str },
						},
					),
					NoTable,
				],
			},
		),

		## A return of the value at `place`.
		Returned({ place : X86.Mem }),

		## The jump to the timers, once the program's own code is done.
		Finished,

		## The closure record of the code `made`, of the cells of the slots
		## it `captures` (`NoCell` for a slot that holds none), at `place`.
		ClosureMade(
			{
				made : U64,
				captures : List([Cell(U64), NoCell]),
				place : X86.Mem,
			},
		),

		## A `try`'s handler taken off the stack.
		TryLeft,

		## A throw of the value at `place`.
		Thrown({ place : X86.Mem }),

		## A Map (`MapMade`) or a Set (`SetMade`) made of its argument
		## (`Argument`, or `undefined`), at `place`.
		CollectionMade(
			{
				given : [NoArgument, Argument(X86.Mem)],
				collection : [MapMade, SetMade],
				place : X86.Mem,
			},
		),

		## A literal of an array laid out as `layout` (LaidOut.roc): made
		## with room for its items, each at its place in `item_places`, of its
		## kind in `item_kinds`, made its layout's; the array at `place`, the
		## first item's.
		## The emitter looks the layout's lowering up (`RawArrays.lowering_of`):
		## a `RawLowering` holds closures, which a plan, plain data, can't.
		RawMade(
			{
				layout : ItemLayouts.ItemLayout,
				item_places : List(X86.Mem),
				item_kinds : List(LoweringBasics.Kind),
				place : X86.Mem,
			},
		),

		## An item of an array laid out as `layout` read in line, its slow
		## way kava's `trap` throw, or the layout's stop.
		## The emitter looks the layout's lowering up (`RawArrays.lowering_of`):
		## a `RawLowering` holds closures, which a plan, plain data, can't.
		RawRead(
			{
				layout : ItemLayouts.ItemLayout,
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.ReadThrow, [NoTrap]),
				way : { slow : Str, done : Str },
			},
		),

		## An item of an array laid out as `layout` written in line, the
		## value then in the receiver's place; its slow way kava's store test
		## (`trap`), the index's `conversion` and the layout's append, which
		## the loops' kept facts follow (`refresh`).
		## The emitter looks the layout's lowering up (`RawArrays.lowering_of`):
		## a `RawLowering` holds closures, which a plan, plain data, can't.
		RawWritten(
			{
				layout : ItemLayouts.ItemLayout,
				access : IndexLowering.ItemAccess,
				receiver : X86.Mem,
				index : X86.Mem,
				value_place : X86.Mem,
				value_kind : LoweringBasics.Kind,
				hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
				trap : Try(TypedLowering.BoundsTest, [NoTrap]),
				conversion : IndexConversion,
				refresh : LoopInvariants.Refresh,
				way : { slow : Str, done : Str },
				item_label : Str,
			},
		),

		## After an instruction of a fast copy: the slots `Retested` for
		## `Int32Items` (a side exit to `label` where one isn't, flipped as
		## `flip` says), the jump to `done`, and the side `exit` out of line.
		FastExited(
			{
				retested : [Retested({ label : Str, slots : List(X86.Mem) }), Untested],
				flip : Flip,
				done : Str,
				exit : ExitCode,
			},
		),
	]

	## The statements a plan emits.
	lowering_items : Lowering.LoweringPlan -> List(Assembly.Statement)
	lowering_items = |plan|
		match plan {
			IntegerTruncated({ place }) => LoweringBasics.truncated_items({
				from: place,
				to: place,
			})
			LookupDeferred({ receiver, held, key_label, hash, reader }) => [
				Emit.load(Rax, receiver),
				Instruction(
					AluImm({
						operation: Or,
						to: Rax,
						value: 1,
					}),
				),
				Emit.imm(Rcx, Boxing.null_bits),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(Ne, held),
				Emit.load(Rdi, receiver),
				Emit.address_of(Rsi, key_label),
				Emit.imm(R8, hash),
				Emit.call(reader),
				Emit.mark(held),
			]
			IntegerPushed({ whole, place }) => [Emit.imm(Rax, whole), Emit.store(place, Rax)]
			GuardTested({ from, to, failed }) => int32_tested_items({ from, to, failed })
			GuardArrayTested({ from, tag, failed, to }) =>
				int32_array_tested_items({ from, tagged: tag, failed }).append(Emit.store(to, Rax))
			FastStoreTested({ flip, from, tag, failed }) =>
				flip_items(flip, failed).concat(
					int32_array_tested_items({ from, tagged: tag, failed }),
				)
			SlotCopied(copy) => slot_copy_items(copy)
			LoopExited({ copies, target }) => exit_copies_items(copies).append(JmpTo(target))
			ByteTested(
				{
					access,
					receiver,
					index,
					hoisted,
					trap,
					target,
					way,
				},
			) => {
				lowering = RawArrays.lowering_of(Bytes)
				slow_items =
					match trap {
						Ok(thrown) => TypedLowering.read_throw_items(thrown)
						Err(NoTrap) => [Emit.jmp(lowering.outside_stop_label)]
					}
				IndexLowering.raw_read_items({
					lowering,
					kinds: access.kinds,
					receiver,
					index,
					checks: access.checks,
					hoisted,
					way,
					slow_items,
					used: JumpIfZero(target),
				})
			}
			ConstantPushed({ bits, place }) => LoweringBasics.constant_items({ bits, to: place })
			TextPushed({ label, place }) => [
				Emit.address_of(Rax, label),
				Emit.imm(Rcx, Boxing.tag_bits(Boxing.string_tag)),
				Emit.plus(Rax, Rcx),
				Emit.store(place, Rax),
			]
			TemplateJoined({ joined, part, piece_label }) => [
				Emit.load(Rdi, joined),
				Emit.load(Rsi, part),
				Emit.address_of(Rdx, piece_label),
				Emit.call(Runtime.template),
				Emit.store(joined, Rax),
			]
			PropertyRead({ receiver, key_label, hash, reader, read }) => {
				called = [
					Emit.load(Rdi, receiver),
					Emit.address_of(Rsi, key_label),
					Emit.imm(R8, hash),
					Emit.call(reader),
					Emit.store(receiver, Rax),
				]
				match read {
					Length({ kind, integer, hoisted, way, array_label }) =>
						IndexLowering.length_items({
							kind,
							place: receiver,
							integer,
							hoisted,
							way,
							array_label,
							slow_items: called,
						})
					Field(access) => field_read_items(access, { receiver, slow_items: called })
					Size({ access, way }) =>
						BuiltinLowering.collection_size_items({
							place: receiver,
							way,
							slow_items: field_read_items(access, { receiver, slow_items: called }),
						})
				}
			}
			ArrayMade({ item_places, place, element_kind: element }) => {
				made = match element {
					Int32 => LoweringBasics.array_made_items({
						places: item_places,
						made_by: Runtime.new_int32_array,
					})
					Numbers => LoweringBasics.array_made_items({
						places: item_places,
						made_by: Runtime.new_numbers_array,
					})
					Values => LoweringBasics.arguments_array_items(item_places)
					Found => LoweringBasics.arguments_array_items(item_places).append(
						Emit.call(HeapElementKinds.find_element_kind),
					)
				}
				made.append(Emit.store(place, Rax))
			}
			ObjectMade({ place, room: entries }) => {
				grown = match entries {
					InLine(count) => ObjectLiterals.made_items({ count, place })
					General => []
				}
				[Emit.call(Runtime.new_object), Emit.store(place, Rax)].concat(grown)
			}
			InstanceMade({ place, table, class_labels }) => {
				marked : { key : Str, value : Assembly.Statement } -> List(Assembly.Statement)
				marked = |{ key, value }| [
					Emit.load(Rdi, place),
					Emit.address_of(Rsi, key),
					value,
					Emit.call(Runtime.set_property),
				]
				keys = List.concat(
					[{ key: RuntimeBuilders.instance_mark, value: Emit.load(Rdx, table) }],
					class_labels.map(
						|label| { key: label, value: Emit.imm(Rdx, Boxing.true_bits) },
					),
				)
				[Emit.call(Runtime.new_object), Emit.store(place, Rax)]
					.concat(keys.map(marked).join())
					.concat([Emit.load(Rax, place), Emit.store(table, Rax)])
			}
			InstanceTested({ tested: value, class_label }) => [
				Emit.load(Rdi, value),
				Emit.address_of(Rsi, class_label),
				Emit.call(Runtime.instance_of),
				Emit.store(value, Rax),
			]
			EmptyArrayMade({ place }) => [
				Emit.zero(Rdi),
				Emit.call(Runtime.new_int32_array),
				Emit.store(place, Rax),
			]
			FieldStored(
				{
					object,
					value_place: value,
					key_label,
					room: entry,
				},
			) =>
				match entry {
					Entry(written) => ObjectLiterals.stored_items({
						written,
						object,
						value_place: value,
						key_label,
					})
					General => [
						Emit.load(Rdi, object),
						Emit.address_of(Rsi, key_label),
						Emit.load(Rdx, value),
						Emit.call(Runtime.set_property),
					]
				}
			PropertyWritten(
				{
					field,
					key_label,
					hash,
					receiver,
					value_place: value,
					refresh,
				},
			) => {
				called = [
					Emit.load(Rdi, receiver),
					Emit.address_of(Rsi, key_label),
					Emit.load(Rdx, value),
					Emit.imm(R8, hash),
					Emit.call(ObjectTable.set_property_hashed),
				].concat(LoopInvariants.refresh_items(refresh))
				field_write_items(field, { receiver, value_place: value, slow_items: called })
					.concat(LoweringBasics.copy_items({ from: value, to: receiver }))
			}
			Int32ItemRead(
				{
					access,
					receiver,
					index,
					hoisted,
					flip,
					exit,
					done,
				},
			) => {
				read = IndexLowering.int32_read_items({
					access,
					receiver,
					index,
					hoisted,
					exit: exit.label,
				})
				flip_items(flip, exit.label)
					.concat(read)
					.append(Emit.jmp(done))
					.concat(side_exit_statements(exit))
					.append(Emit.mark(done))
			}
			Int32ItemWritten(
				{
					access,
					receiver,
					index,
					value_place: value,
					int32,
					flip,
					exit,
					done,
				},
			) => {
				written = match access {
					Ok(accessed) =>
						IndexLowering.int32_write_items({
							access: accessed,
							receiver,
							index,
							value_place: value,
							int32,
							exit: exit.label,
						}).concat(LoweringBasics.copy_items({ from: value, to: receiver }))
					Err(NoFastWay) => [Emit.jmp(exit.label)]
				}
				flip_items(flip, exit.label)
					.concat(written)
					.append(Emit.jmp(done))
					.concat(side_exit_statements(exit))
					.append(Emit.mark(done))
			}
			NumbersItemRead(
				{
					access,
					receiver,
					index,
					hoisted,
					trap,
					made: item,
					way,
				},
			) => {
				missed =
					match trap {
						Ok(thrown) => TypedLowering.read_throw_items(thrown)
						Err(NoTrap) => [Emit.jmp(Runtime.numbers_read_not_compiled)]
					}
				read = IndexLowering.item_read_items({
					kinds: access.kinds,
					receiver,
					index,
					checks: access.checks,
					hoisted,
					way,
					slow_items: missed,
				})
				made = match item {
					MadeInteger => LoweringBasics.truncated_items({ from: receiver, to: receiver })
					KeptDouble => []
				}
				read.concat(made)
			}
			ItemRead(
				{
					access,
					receiver,
					index,
					hoisted,
					trap,
					conversion,
					way,
				},
			) => {
				called =
					match trap {
						Ok(thrown) => TypedLowering.read_throw_items(thrown)
						Err(NoTrap) =>
							index_conversion_items(conversion).concat([
								Emit.load(Rdi, receiver),
								Emit.load(Rsi, index),
								Emit.call(Runtime.get_index),
								Emit.store(receiver, Rax),
							])
					}
				IndexLowering.item_read_items({
					kinds: access.kinds,
					receiver,
					index,
					checks: access.checks,
					hoisted,
					way,
					slow_items: called,
				})
			}
			ItemWritten(
				{
					access,
					receiver,
					index,
					value_place: value,
					value_kind,
					stored,
					hoisted,
					trap,
					conversion,
					refresh,
					way,
					item_label,
				},
			) => {
				called =
					kava_store_items(trap)
						.concat(index_conversion_items(conversion))
						.concat([
							Emit.load(Rdi, receiver),
							Emit.load(Rsi, index),
							Emit.load(Rdx, value),
							Emit.call(Runtime.set_index),
						])
						.concat(LoopInvariants.refresh_items(refresh))
				IndexLowering.item_write_items({
					kinds: access.kinds,
					receiver,
					index,
					value_place: value,
					value_kind,
					stored,
					hoisted,
					checks: access.checks,
					way,
					item_label,
					slow_items: called,
				}).concat(LoweringBasics.copy_items({ from: value, to: receiver }))
			}
			ItemsListed({ place }) => [
				Emit.load(Rdi, place),
				Emit.call(Runtime.items_of),
				Emit.store(place, Rax),
			]
			WalkStarted({ place }) => [
				Emit.load(Rdi, place),
				Emit.call(Runtime.iter_start),
				Emit.store(place, Rax),
			]
			ItemTaken({ place, position }) => [
				Emit.load(Rdi, place),
				Emit.imm(Rsi, position.to_f64().to_bits().to_i64_wrap()),
				Emit.call(Runtime.get_index),
				Emit.store(place, Rax),
			]
			ItemsSliced({ place, position }) => [
				Emit.load(Rdi, place),
				Emit.imm(Rsi, position.to_f64().to_bits().to_i64_wrap()),
				Emit.imm(Rcx, 1),
				Emit.call(Runtime.slice),
				Emit.store(place, Rax),
			]
			DestructurableChecked({ place }) => [
				Emit.load(Rax, place),
				Emit.call(Runtime.check_destructurable),
			]
			WalkStepped({ slot, item_place, exit_label, step }) =>
				match step {
					Raw(layout) =>
						IndexLowering.walk_step_items({
							slot,
							stored: item_place,
							exit: exit_label,
							laid: Raw(RawArrays.lowering_of(layout)),
						})
					Boxed(item) => {
						made = match item {
							MadeInteger => LoweringBasics.truncated_items({
								from: item_place,
								to: item_place,
							})
							KeptDouble => []
						}
						IndexLowering.walk_step_items({
							slot,
							stored: item_place,
							exit: exit_label,
							laid: Boxed,
						}).concat(made)
					}
					Live => [
						Emit.load(Rdi, LoweringBasics.slot_place(slot)),
						Emit.load(Rsi, LoweringBasics.slot_place(slot + 1)),
						Emit.call(Runtime.next_item),
						Emit.test(Rdx, Rdx),
						Emit.jcc(E, exit_label),
						Emit.store(item_place, Rax),
						Emit.store(LoweringBasics.slot_place(slot + 1), Rcx),
					]
				}
			ValueCopied({ from, to }) => LoweringBasics.copy_items({ from, to })
			PairDuplicated({ under, top, next, above }) =>
				LoweringBasics.copy_items({ from: under, to: next }).concat(
					LoweringBasics.copy_items({ from: top, to: above }),
				)
			Swapped({ under, top }) => [
				Instruction(MovRegMem({ to: Rax, from: under })),
				Instruction(MovRegMem({ to: Rcx, from: top })),
				Instruction(MovMemReg({ to: under, from: Rcx })),
				Instruction(MovMemReg({ to: top, from: Rax })),
			]
			Rotated({ third, second, top }) => [
				Instruction(MovRegMem({ to: Rax, from: third })),
				Instruction(MovRegMem({ to: Rcx, from: second })),
				Instruction(MovRegMem({ to: Rdx, from: top })),
				Instruction(MovMemReg({ to: third, from: Rcx })),
				Instruction(MovMemReg({ to: second, from: Rdx })),
				Instruction(MovMemReg({ to: top, from: Rax })),
			]
			CellLoaded({ cell, to }) => [
				Emit.load(Rax, cell),
				Emit.load(Rax, Emit.mem(Rax, 0)),
				Emit.store(to, Rax),
			]
			CellStored({ cell, from }) => [
				Emit.load(Rcx, cell),
				Emit.load(Rax, from),
				Emit.store(Emit.mem(Rcx, 0), Rax),
			]
			CellMade({ cell }) => [
				Emit.imm(Rsi, Boxing.undefined_bits),
				Emit.call(Runtime.new_cell),
				Emit.store(cell, Rax),
			]
			CellCopied({ cell }) => [
				Emit.load(Rax, cell),
				Emit.load(Rsi, Emit.mem(Rax, 0)),
				Emit.call(Runtime.new_cell),
				Emit.store(cell, Rax),
			]
			IndexUpdated({ receiver, index, delta, fixity, conversion }) => {
				# The runtime's number of the fixity.
				fixity_number = match fixity {
					Postfix => 0
					Prefix => 1
				}
				index_conversion_items(conversion).concat([
					Emit.load(Rdi, receiver),
					Emit.load(Rsi, index),
					Emit.imm(Rdx, delta),
					Emit.imm(Rcx, fixity_number),
					Emit.call(Runtime.update_index),
					Emit.store(receiver, Rax),
				])
			}
			NumberAddedToSlot({ slot_place, top }) => [
				Instruction(MovsdLoad({ to: Xmm0, from: slot_place })),
				Instruction(MovsdLoad({ to: Xmm1, from: top })),
				Instruction(
					Sse({
						operation: Addsd,
						to: Xmm0,
						from: Xmm1,
					}),
				),
				Instruction(MovsdStore({ to: slot_place, from: Xmm0 })),
				Instruction(MovsdStore({ to: top, from: Xmm0 })),
			]
			IntegerNegated({ place }) => [
				Emit.load(Rax, place),
				Instruction(Neg(Rax)),
				Emit.store(place, Rax),
			]
			RemainderMoved({ kept, first }) => [Emit.load(Rax, kept), Emit.store(first, Rax)]
			Jumped({ target }) => [JmpTo(target)]
			MethodRead(
				{
					receiver,
					receiver_kind,
					key_label,
					hash,
					reader,
					result,
					table,
				},
			) => {
				slow_items = [
					Emit.load(Rdi, receiver),
					Emit.address_of(Rsi, key_label),
					Emit.imm(R8, hash),
					Emit.call(reader),
					Emit.store(result, Rax),
				]
				match table {
					Table({ guesses, way }) =>
						MethodTables.table_read_items({
							guesses,
							way,
							receiver,
							receiver_kind,
							key_label,
							result,
							slow_items,
						})
					NoTable => slow_items
				}
			}
			Returned({ place }) => [
				Instruction(MovRegMem({ to: Rax, from: place })),
				Instruction(MovRegReg({ to: Rsp, from: Rbp })),
				Instruction(Pop(Rbp)),
				Instruction(Ret),
			]
			Finished => [Emit.jmp(Runtime.run_timers)]
			ClosureMade(
				{ made, captures, place },
			) => CallLowering.record_items({ made, captures, place })
			TryLeft => [
				Emit.load(Rcx, Emit.mem(Rsp, 0)),
				Emit.store(Runtime.handler_place, Rcx),
				Emit.plus_imm(Rsp, 24),
			]
			Thrown({ place }) => [Emit.load(Rax, place), Emit.jmp(Runtime.throw)]
			CollectionMade({ given, collection, place }) => {
				argument = match given {
					NoArgument => Emit.imm(Rsi, Boxing.undefined_bits)
					Argument(from) => Emit.load(Rsi, from)
				}
				# The runtime's number of the collection.
				collection_number = match collection {
					MapMade => 0
					SetMade => 1
				}
				[
					argument,
					Emit.imm(Rdi, collection_number),
					Emit.call(Runtime.new_collection),
					Emit.store(place, Rax),
				]
			}
			RawMade({ layout, item_places, item_kinds, place }) => {
				lowering = RawArrays.lowering_of(layout)
				var $made = [
					Emit.imm(Rdi, item_places.len().to_i64_wrap()),
					Emit.call(lowering.made_label),
					Emit.mov(Rdi, Rax),
					Emit.mov(Rdx, Rax),
				]
				items_address = Emit.load(R8, Emit.mem(Rdx, 16))
				$made = $made.concat(RuntimeBuilders.unboxed_items(Rdx)).append(items_address)
				placed = List.map2(
					item_places,
					item_kinds,
					|item_place, kind| (item_place, kind),
				)
				for ((item_place, kind), item) in placed.map_with_index(|pair, item| (pair, item)) {
					loaded = Emit.load(Rax, item_place)
					$made = [
						$made,
						[loaded],
						(lowering.prepared)({ register: Rax, kind }),
						(lowering.stored)(RawArrays.literal_place(layout, item)),
					].join()
				}
				$made.append(Emit.store(place, Rdi))
			}
			RawRead(
				{
					layout,
					access,
					receiver,
					index,
					hoisted,
					trap,
					way,
				},
			) => {
				lowering = RawArrays.lowering_of(layout)
				called =
					match trap {
						Ok(thrown) => TypedLowering.read_throw_items(thrown)
						Err(NoTrap) => [Emit.jmp(lowering.outside_stop_label)]
					}
				IndexLowering.raw_read_items({
					lowering,
					kinds: access.kinds,
					receiver,
					index,
					checks: access.checks,
					hoisted,
					way,
					slow_items: called,
					used: Valued,
				})
			}
			RawWritten(
				{
					layout,
					access,
					receiver,
					index,
					value_place: value,
					value_kind,
					hoisted,
					trap,
					conversion,
					refresh,
					way,
					item_label,
				},
			) => {
				lowering = RawArrays.lowering_of(layout)
				stored_at_end = [
					[Emit.load(Rdi, receiver), Emit.load(Rsi, value)],
					(lowering.prepared)({ register: Rsi, kind: value_kind }),
					[Emit.load(Rdx, index), Emit.call(lowering.stored_at_end_label)],
				].join()
				# Where kava traps the store, its test runs first on the slow way
				# (TypedLowering's `store_test`).
				called = [
					kava_store_items(trap),
					index_conversion_items(conversion),
					stored_at_end,
					LoopInvariants.refresh_items(refresh),
				].join()
				IndexLowering.item_write_items({
					kinds: access.kinds,
					receiver,
					index,
					value_place: value,
					value_kind,
					stored: NotNumber,
					hoisted,
					checks: access.checks,
					way,
					item_label,
					slow_items: called,
				}).concat(LoweringBasics.copy_items({ from: value, to: receiver }))
			}
			FastExited({ retested, flip, done, exit }) => {
				tests = match retested {
					Retested({ label, slots }) => {
						var $items = flip_items(flip, label)
						for place in slots {
							$items = $items.append(
								Emit.load(Rax, place),
							).concat(int32_kind_tested_items(label))
						}
						$items
					}
					Untested => []
				}
				tests
					.append(Emit.jmp(done))
					.concat(side_exit_statements(exit))
					.append(Emit.mark(done))
			}
		}
}

## A program lowered as `Lowering.ProgramLowered` holds it, but with its
## code before the post-passes (`Unposted`): the post-passes run only for
## the lowering whose code is wanted (`finished_lowering`), never for the
## analysis, which reads none of the code (`program_analysis`).
Tried : {
	unposted : Unposted,
	inlined : { sites : U64, instructions : U64 },
	versioned : { loops : U64, instructions : U64 },
	remarks : List(Remarks.Remark),
	analysis : Facts.Analysis,
	work : LoweringWork.Work,
}

## A lowering tried, its code through the post-passes (`finished_code`).
finished_lowering : Tried -> Lowering.ProgramLowered
finished_lowering = |tried| {
	finished = finished_code(tried.unposted)
	{
		statements: finished.statements,
		parts: finished.parts,
		inlined: tried.inlined,
		versioned: tried.versioned,
		posts: finished.posts,
		registers: finished.registers,
		remarks: tried.remarks.concat(finished.remarks),
		analysis: tried.analysis,
		work: tried.work,
	}
}

## A program lowered under `limits` (`program_lowering_with`'s rule).
limited_lowering : Bytecode.Program,
{
	flip : Bool,
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
} -> Try(Tried, [Refused(Str)])
limited_lowering = |compiled, { flip, limits, proved }| {
	# Whether the program's `boolean[]`s are laid out as bytes, decided once,
	# before any lowering (LaidOut.roc), its remark joining the lowering's.
	decision = LaidOut.decision_of(compiled, proved)
	laid = |tried| { ..tried, remarks: tried.remarks.concat(decision.boxed_by) }
	laid_lowering(compiled, { flip, limits, proved: decision.proved }).map_ok(laid)
}

## A program lowered under `limits`, its layouts decided (`limited_lowering`).
laid_lowering : Bytecode.Program,
{
	flip : Bool,
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
} -> Try(Tried, [Refused(Str)])
laid_lowering = |compiled, { flip, limits, proved }| {
	# Each code's skips threaded, then its known equalities (EqualityThreading).
	threaded_code = |code| EqualityThreading.threaded_equalities(SkipThreading.threaded_code(code))
	threaded = { ..compiled, codes: compiled.codes.map(threaded_code) }
	# The walks counted first (CountedWalks), and the program as it was
	# when a counted walk's value isn't known to be an array, or the counted
	# program is refused.
	counted = CountedWalks.counted_array_walks(threaded, proved)
	var $earlier = []
	if counted.walks > 0 {
		match inlined_lowering(
			counted.program,
			{
				flip,
				limits,
				proved,
				recount: True,
				steps: [Counted],
			},
		) {
			Ok(lowered) => return Ok(lowered)
			Err(Unlowered(unlowered)) =>
				match unlowered.refusal {
					Uncountable => return lowered_after(
						inlined_lowering(
							threaded,
							{
								flip,
								limits,
								proved,
								recount: False,
								steps: [],
							},
						),
						unlowered.attempts,
					)
					Refused(_) => {
						$earlier = unlowered.attempts
					}
				}
		}
	}
	lowered_after(
		inlined_lowering(
			threaded,
			{
				flip,
				limits,
				proved,
				recount: True,
				steps: [],
			},
		),
		$earlier,
	)
}

## A lowering's answer after the lowerings tried before it (`earlier_attempts`),
## which come first in its work, or its refusal (`as_refusal`).
lowered_after : Try(Tried, [Unlowered(Unlowered)]),
List(LoweringWork.Attempt) -> Try(
	Tried,
	[Refused(Str)],
)
lowered_after = |answer, earlier_attempts|
	match answer {
		Ok(tried) => Ok({
			..tried,
			work: { ..tried.work, attempts: earlier_attempts.concat(tried.work.attempts) },
		})
		Err(Unlowered(unlowered)) => Err(as_refusal(unlowered.refusal))
	}

## **AN ATTEMPT LIST'S ONE HOME ON A REFUSAL**: a lowering refused, as
## `Refused` or `Uncountable` (`inlined_lowering`'s), with every lowering
## it tried (LoweringWork). A lowering that lowers holds its own in its
## `Tried`'s work, and nowhere else.
Unlowered : { refusal : [Refused(Str), Uncountable], attempts : List(LoweringWork.Attempt) }

## **AN `Uncountable`'S REFUSAL, ITS ONE HOME**: of a lowering whose walks
## were not counted, so it holds none, a counted walk's words
## (`uncounted_walk_text`); any other refusal is its own.
as_refusal : [Refused(Str), Uncountable] -> [Refused(Str)]
as_refusal = |refusal|
	match refusal {
		Refused(why) => Refused(why)
		Uncountable => Refused(uncounted_walk_text)
	}

## A program lowered by `program_lowering_with`'s rule after its walks are
## counted or not: the inlined program first, with its walks counted again
## when `recount` says so, then the program as it was.
##
## **ONE WALK OVER A VALUE NOT KNOWN TO BE AN ARRAY UNCOUNTS THE PROGRAM.**
## A lowering of a counted program whose walk is over another value
## (`Uncountable`, found under the last rule for arrays of numbers,
## `AnyItems`, whose arrays are all one kind, `rules_items`) ends here,
## and the program is lowered with no walk counted, again or at all: each
## counted program would count that walk, and each lowering of one would be
## refused for it. Only the recounted program's `Uncountable` goes on to the
## inlined program, whose walks are the ones counted before inlining, which
## may not hold that one.
##
## Every lowering it tries is in its `Tried`'s work, or in its refusal
## (`Unlowered`), in order (LoweringWork); `steps` is how its program was
## made.
inlined_lowering : Bytecode.Program,
{
	flip : Bool,
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
	recount : Bool,
	steps : List(LoweringWork.ProgramStep),
} -> Try(Tried, [Unlowered(Unlowered)])
inlined_lowering = |
	threaded,
	{
		flip,
		limits,
		proved: as_given,
		recount,
		steps,
	},
| {
	inlining = Inlining.inlined_program(threaded)
	var $attempts = []
	if inlining.sites > 0 {
		# The inlined bodies' parameters' slots, for `inlined_integers`.
		proved = { ..as_given, inlined_parameters: inlining.parameters }
		# The walks counted again once the calls are in line: a walk whose
		# loop held a call LoopInvariants can't plan may keep its facts now.
		# The inlined program is taken as it was when that one is refused.
		if recount {
			recounted = CountedWalks.counted_array_walks(inlining.program, proved)
			if recounted.walks > 0 {
				counted = counted_remarks(inlining.remarks, recounted.steps)
				ruled = replaced_rules(
					recounted.program,
					{
						limits,
						proved,
						remarks: counted,
						steps: steps.concat([Inlined, Counted]),
					},
				)
				$attempts = $attempts.concat(ruled.attempts)
				match ruled.answer {
					Ok(replaced) => return Ok(
						versions_tried(
							replaced.program,
							{
								lowered: replaced.lowered,
								inlined: {
									sites: inlining.sites,
									instructions: inlining.instructions,
								},
								inlining_remarks: replaced.remarks,
								flip,
								limits,
								proved,
								attempts: $attempts,
							},
						),
					)
					Err(_) => {}
				}
			}
		}
		ruled = replaced_rules(
			inlining.program,
			{
				limits,
				proved,
				remarks: inlining.remarks,
				steps: steps.append(Inlined),
			},
		)
		$attempts = $attempts.concat(ruled.attempts)
		match ruled.answer {
			Ok(replaced) => return Ok(
				versions_tried(
					replaced.program,
					{
						lowered: replaced.lowered,
						inlined: { sites: inlining.sites, instructions: inlining.instructions },
						inlining_remarks: replaced.remarks,
						flip,
						limits,
						proved,
						attempts: $attempts,
					},
				),
			)
			Err(Uncountable) => return Err(Unlowered({ refusal: Uncountable, attempts: $attempts }))
			Err(Refused(_)) => {}
		}
	}
	proved = as_given
	ruled = replaced_rules(threaded, { limits, proved, remarks: inlining.plain_remarks, steps })
	attempts = $attempts.concat(ruled.attempts)
	match ruled.answer {
		Ok(replaced) => Ok(
			versions_tried(
				replaced.program,
				{
					lowered: replaced.lowered,
					inlined: { sites: 0, instructions: 0 },
					inlining_remarks: replaced.remarks,
					flip,
					limits,
					proved,
					attempts,
				},
			),
		)
		Err(refusal) => Err(Unlowered({ refusal, attempts }))
	}
}

## A program lowered by `rules_items` with its object literals scalar
## replaced first (ScalarReplacement.roc, the sites ScalarSites.roc
## decides), or as it is when no site is replaced or the replaced program is
## refused, so replacement never refuses a program: the program lowered,
## its lowering, and `remarks` (made before the rewrite, Inlining's) each
## moved to its place in that program. The fallback is the whole
## program's: a refusal is a text, naming no code to take back alone.
ReplacedLowered : {
	program : Bytecode.Program,
	lowered : RulesLowered,
	remarks : List(Remarks.Remark),
}

## Each lowering it tried is in `attempts`, in order (LoweringWork), its
## program made by `steps` and, for the replaced program, `Replaced` after.
replaced_rules : Bytecode.Program,
{
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
	remarks : List(Remarks.Remark),
	steps : List(LoweringWork.ProgramStep),
} -> {
	answer : Try(ReplacedLowered, [Refused(Str), Uncountable]),
	attempts : List(LoweringWork.Attempt),
}
replaced_rules = |program, { limits, proved, remarks, steps }| {
	replacing = ScalarReplacement.replaced_program(program)
	var $attempts = []
	if replacing.sites > 0 {
		ruled = rules_items(replacing.program, { limits, proved, steps: steps.append(Replaced) })
		$attempts = [ruled.attempt]
		match ruled.answer {
			Ok(lowered) => return {
				answer: Ok({
					program: replacing.program,
					lowered,
					remarks: replaced_remarks(remarks, replacing.placed),
				}),
				attempts: $attempts,
			}
			Err(_) => {}
		}
	}
	ruled = rules_items(program, { limits, proved, steps })
	{
		answer: ruled.answer.map_ok(|lowered| { program, lowered, remarks }),
		attempts: $attempts.append(ruled.attempt),
	}
}

## Remarks made before the scalar rewrite, each at its place in the
## rewritten program (`ScalarReplacement.Replaced`'s `placed`).
replaced_remarks : List(Remarks.Remark), List(List(U64)) -> List(Remarks.Remark)
replaced_remarks = |remarks, placed|
	remarks.map(
		|remark|
			match remark.place.at {
				Function => remark
				Instruction(old) => {
					moved = placed.get(remark.place.function) ?? []
					if moved.is_empty() {
						remark
					} else {
						at = moved.get(old) ?? crash "Lowering.replaced_remarks: an old place"
						{ ..remark, place: { ..remark.place, at: Instruction(at) } }
					}
				}
			},
	)

## A program lowered (`lowered`, by `rule`), and then with its loops
## versioned where `Versioning` finds some, lowered again by the same rule:
## that lowering's code when it lowers, else the program's as it was. The
## Inlining remarks of `program` join the lowering's, each moved where
## versioning placed its call (`placed_remarks`). Its work is `attempts`,
## every lowering its `inlined_lowering` tried before (LoweringWork), and
## Versioning's; `lowered_after` puts an earlier lowering's attempts first.
versions_tried : Bytecode.Program,
{
	lowered : RulesLowered,
	inlined : { sites : U64, instructions : U64 },
	inlining_remarks : List(Remarks.Remark),
	flip : Bool,
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
	attempts : List(LoweringWork.Attempt),
} -> Tried
versions_tried = |
	program,
	{
		lowered,
		inlined,
		inlining_remarks,
		flip,
		limits,
		proved,
		attempts,
	},
| {
	# The program's code as it was, when it is the answer: a versioned
	# lowering that lowers replaces it.
	unversioned = |versioning| {
		unposted: lowered.unposted,
		inlined,
		versioned: { loops: 0, instructions: 0 },
		remarks: lowered.remarks.concat(inlining_remarks),
		analysis: lowered.analysis,
		work: { attempts, versioning },
	}
	makers = match KnownFunctions.makers_of(program) {
		Ok(found) => found
		Err(Refused(why)) => return unversioned(MakersRefused(why))
	}
	known = {
		program,
		makers,
		statics: KnownFunctions.statics_of(program, makers),
	}
	var $cells = []
	for index in 0..<program.codes.len() {
		$cells = $cells.append(KnownFunctions.celled_slots(known, index))
	}
	cells = $cells
	versioning = Versioning.versioned_program({
		program,
		heads: lowered.heads,
		cells,
		proved: proved.kinds.operations,
		flip,
	})
	if versioning.loops == 0 {
		return unversioned(NoLoops)
	}
	loops = versioning.loops
	# The versioned program has the codes and parameters of the program as
	# it was, so its passes start from that lowering's settled kinds: most
	# settle at the first pass, and a code Versioning left as it was takes
	# its settled walk when the kinds it reads are those (`Taken`).
	tried = items_unposted(
		versioning.program,
		{
			arrays: lowered.rule,
			versions: versioning.versions,
			seed: Seeded(lowered.settled),
			taken: Unversioned({
				kinds: lowered.settled,
				walks: lowered.settled_walks,
				contexts: lowered.contexts,
				unchanged: versioning.unchanged,
			}),
			limits,
			proved,
		},
	)
	match tried.answer {
		Ok(again) => {
			unposted: again.unposted,
			inlined,
			versioned: { loops, instructions: versioning.instructions },
			remarks: again.remarks.concat(placed_remarks(inlining_remarks, versioning)),
			analysis: again.analysis,
			work: { attempts, versioning: Versioned({ loops, setup: tried.passes_run }) },
		}
		Err(_) => unversioned(Versioned({ loops, setup: tried.passes_run }))
	}
}

## Remarks made before walks were counted, each at its place once each
## code's `steps` (CountedWalks' `Counted`) are counted.
counted_remarks : List(Remarks.Remark), List(List(U64)) -> List(Remarks.Remark)
counted_remarks = |remarks, steps|
	remarks.map(
		|remark|
			match remark.place.at {
				Function => remark
				Instruction(old) => {
					function = remark.place.function
					counted = steps.get(function) ?? crash "Lowering.counted_remarks: no steps"
					at = CountedWalks.counted_place(counted, old)
					{ ..remark, place: { ..remark.place, at: Instruction(at) } }
				}
			},
	)

## Remarks made before versioning, each at its place in the versioned
## program: a place in a versioned loop is in both copies, so its remark is
## made twice, at the fast copy's place and at the generic copy's.
placed_remarks : List(Remarks.Remark), Versioning.Versioned -> List(Remarks.Remark)
placed_remarks = |remarks, versioning|
	remarks.join_map(
		|remark|
			match remark.place.at {
				Function => [remark]
				Instruction(old) => {
					function = remark.place.function
					placed = versioning.placed.get(function) ?? []
					if placed.is_empty() {
						[remark]
					} else {
						generic = placed.get(old) ?? crash "Lowering.placed_remarks: an old place"
						fast = match versioning.versions.get(function) {
							Ok(versions) =>
								versions.fast
									.to_list()
									.keep_if(|(_, twin)| twin.generic == generic)
									.map(|(place, _)| place)
							Err(_) => []
						}
						fast.append(generic).map(
							|at| { ..remark, place: { ..remark.place, at: Instruction(at) } },
						)
					}
				}
			},
	)

## A program's lowering: its code before the post-passes, the kinds at
## each code's loops' heads, the rule for arrays of numbers it took, and
## what it proved (Facts.roc).
RulesLowered : {
	unposted : Unposted,
	heads : List(Dict(U64, LoweringBasics.State)),
	rule : LoweringBasics.ArrayRule,
	settled : Settled,
	remarks : List(Remarks.Remark),
	analysis : Facts.Analysis,
	# Each code's walk in the settled pass and its setup's context, for the
	# versioned lowering to take where Versioning left the code as it was
	# (`Taken`).
	settled_walks : List(Walked),
	contexts : List(LoweringBasics.Context),
}

## The kinds a lowering's passes settled at (Facts.Settled, its one home).
Settled : Facts.Settled

## The program's machine code under the first rule for arrays of numbers
## that lowers it, or `Uncountable` when its last rule found a counted
## walk over a value not known to be an array.
rules_items : Bytecode.Program,
{
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
	steps : List(LoweringWork.ProgramStep),
} -> {
	answer : Try(RulesLowered, [Refused(Str), Uncountable]),
	attempt : LoweringWork.Attempt,
}
rules_items = |program, { limits, proved, steps }| {
	# Any refusal with arrays of numbers on may be one of an array of
	# numbers escaping, or of whole numbers taking another, so the program
	# is lowered again with fewer of them, and the last answer, a refusal
	# or the code, is the program's. An `Uncountable` comes of the last rule
	# alone (`items_unposted`).
	rules =
		if has_integer_items(program) {
			[IntegerItems, NumberItems, AnyItems]
		} else {
			[NumberItems, AnyItems]
		}
	# The setup is the same under every rule (`Setup`), and so is a code's
	# walk that reads no rule under the same kinds (`Trail`).
	setup = match items_setup(program, { versions: plain_versions_of(program), limits, proved }) {
		Ok(found) => found
		Err(Refused(why)) => return {
			answer: Err(Refused(why)),
			attempt: { steps, setup: SetupRefused(why) },
		}
	}
	var $answer = Err(Refused("Lowering.program_items: no rule"))
	var $trail = []
	var $runs = []
	for rule in rules {
		passed = items_passes(
			setup,
			{
				arrays: rule,
				seed: Unseeded,
				taken: RuleBefore($trail),
			},
		)
		$trail = passed.trail
		$runs = $runs.append({ rule, run: passed.passes_run })
		attempt = { steps, setup: Ruled($runs) }
		match passed.answer {
			Ok(lowered) => return {
				answer: Ok({
					unposted: lowered.unposted,
					heads: lowered.heads,
					rule,
					settled: lowered.settled,
					remarks: lowered.remarks,
					analysis: lowered.analysis,
					settled_walks: lowered.settled_walks,
					contexts: setup.contexts,
				}),
				attempt,
			}
			Err(Uncountable) => return { answer: Err(Uncountable), attempt }
			Err(refusal) => {
				$answer = Err(refusal_answer(refusal))
			}
		}
	}
	{ answer: $answer, attempt: { steps, setup: Ruled($runs) } }
}

## No loop of the program's codes placed twice.
plain_versions_of : Bytecode.Program -> List(LoweringBasics.Versions)
plain_versions_of = |program| program.codes.map(|_| LoweringBasics.plain_versions)

## The program's machine code, as `items_unposted` lowers it, through the
## post-passes: for the expects, which compare two rules' code.
items_with_numbers : Bytecode.Program,
{
	arrays : LoweringBasics.ArrayRule,
	versions : List(LoweringBasics.Versions),
} -> Try({ statements : List(Assembly.Statement) }, [Refused(Str)])
items_with_numbers = |program, { arrays, versions }| {
	match items_unposted(
		program,
		{
			arrays,
			versions,
			seed: Unseeded,
			taken: RuleBefore([]),
			limits: X86Limits,
			proved: LoweringBasics.unannotated,
		},
	).answer {
		Ok(lowered) => Ok({ statements: finished_code(lowered.unposted).statements })
		Err(refusal) => Err(as_refusal(refusal))
	}
}

## A lowering's code before the post-passes: its functions' statements
## (`functions_trimmed`'s), whether the program has a `try`, the entry's
## label, and the texts and closure records that end the code. The
## post-passes are the costliest piece of a lowering after its walks, so
## they run only on the lowering that is the program's answer
## (`finished_code`),
## never on one a versioned lowering replaces.
Unposted : {
	functions : List(
		{
			index : U64,
			emission : Emission,
			promotion : Promotion,
		},
	),
	trying : Bool,
	main_label : Str,
	tail_statements : List(Assembly.Statement),
}

## The program's code, the runtime's, then the texts and the closure
## records, through the post-passes, the runtime's done once when js-x86 is
## built where they may be (RuntimePosts), how they ran, and the remarks
## of the post-passes that make them (Sinking's).
## The codes are written from the IR of the settled lowering (Intermediate.roc):
## each code's commands, every one `Legacy` for now, at their bytecode places,
## with what its last walk settled at attached by place, and what x86 writes
## the code with beside them (`WrittenWith`).
finished_code : Unposted -> {
	statements : List(Assembly.Statement),
	parts : List(RuntimePosts.CodePart),
	posts : Str,
	registers : List({ index : U64, choice : Lowering.RegistersChosen }),
	remarks : List(Remarks.Remark),
}
finished_code = |{ functions, trying, main_label, tail_statements }| {
	codes = functions.map(
		|{ index, emission, promotion }| {
			{
				context,
				frames,
				setup,
				heads,
				doubted,
				demoted,
				thresholds,
				spent,
			} = emission
			spent_at = Set.from_list(spent)
			lines = setup.code.ops.map_with_index(
				|instruction, at| {
					at,
					command: Legacy(instruction),
					widened: match heads.get(at) {
						Ok(head) => Widened(head)
						Err(_) => Unwidened
					},
					doubted: doubted.get(at) ?? [],
					spent: spent_at.contains(at),
				},
			)
			{
				index,
				lines,
				variables: [],
				demoted,
				thresholds,
				backend: { context, frames, setup, promotion },
			}
		},
	)
	program : Intermediate.Program(WrittenWith)
	program = { codes, trying }
	# A jump to one of the runtime's stops reads none of the frame.
	stops = |label| RuntimeCode.stop_labels.contains(label)
	start_items = Runtime.start_items(main_label)
	written_with = program.codes.map(|code| written_function(code, stops))
	written = written_with.map(|{ index, statements, choice: _ }| { index, statements })
	named = named_outside({ functions: written, others: start_items.concat(tail_statements) })
	trimmed = functions_trimmed({
		functions: written,
		trying: program.trying,
		stops,
		named,
	})
	finished = RuntimePosts.posts({
		program_statements: start_items.concat(trimmed.statements),
		tail_statements,
	})
	registers = written_with.map(|{ index, statements: _, choice }| { index, choice })
	{
		statements: finished.statements,
		parts: finished.parts,
		posts: finished.way,
		registers,
		remarks: trimmed.remarks,
	}
}

## The program's machine code before the post-passes, with array literals
## of numbers made `Numbers` or `Integers` as `arrays` says and each code's
## loops placed twice as `versions` says, and the kinds at each code's loops'
## heads and those its passes settled at, and what the settled pass proved
## (Facts.roc). The passes start from `seed`'s
## kinds when it has some (`Seeded`), else from every result and parameter
## a number. `passes_run` is its setup's refusal or its passes' run
## (LoweringWork).
items_unposted : Bytecode.Program,
{
	arrays : LoweringBasics.ArrayRule,
	versions : List(LoweringBasics.Versions),
	seed : [Unseeded, Seeded(Settled)],
	taken : Taken,
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
} -> {
	answer : Try(ItemsLowered, [Refused(Str), Uncountable]),
	passes_run : [SetupRefused(Str), Ran(LoweringWork.PassesRun)],
}
items_unposted = |
	program,
	{
		arrays,
		versions,
		seed,
		taken,
		limits,
		proved,
	},
|
	match items_setup(program, { versions, limits, proved }) {
		Ok(setup) => {
			passed = items_passes(setup, { arrays, seed, taken })
			{ answer: passed.answer.map_err(refusal_answer), passes_run: Ran(passed.passes_run) }
		}
		Err(Refused(why)) => { answer: Err(Refused(why)), passes_run: SetupRefused(why) }
	}

## A refusal of the passes (LoweringWork.PassesRefusal) as a lowering's answer
## holds it: its words, or `Uncountable`.
refusal_answer : LoweringWork.PassesRefusal -> [Refused(Str), Uncountable]
refusal_answer = |refusal|
	match refusal {
		NumbersEscape => Refused(numbers_escape_text)
		WalkRefused({ function: _, why }) => Refused(why)
		Uncountable => Uncountable
	}

## A program lowered by `items_unposted`.
ItemsLowered : {
	unposted : Unposted,
	heads : List(Dict(U64, LoweringBasics.State)),
	settled : Settled,
	remarks : List(Remarks.Remark),
	analysis : Facts.Analysis,
	settled_walks : List(Walked),
}

## The walks a run may take from another run's instead of walking (each
## held to `reads_unchanged`): the rule before's at the same pass, for a code
## that reads no rule (`Trail`); or the unversioned lowering's settled pass
## (its kinds and walks), at every pass, for a code Versioning left as it
## was (`unchanged`, Versioning's). The versioned program keeps every code's
## index and such a code's instructions, but its setup is the versioned
## program's: a taken walk's code is written later with the unversioned
## setup's context (`WrittenWith`), so `items_passes` holds each unchanged
## code's two contexts equal, but for the program and the versions' `flip`
## (the unversioned lowering's is False), and crashes where they differ.
Taken : [
	RuleBefore(Trail),
	Unversioned(
		{
			kinds : Settled,
			walks : List(Walked),
			contexts : List(LoweringBasics.Context),
			unchanged : List(Bool),
		},
	),
]

## What `items_unposted`'s walks read of a program but the passes' kinds and
## the rule for arrays of numbers: the same under every rule, so
## `rules_items` finds it once for all its rules, not once a rule. Each
## code's context (`contexts`) holds all of it, and each pass puts in its
## kinds and the rule (`items_passes`); `fixed` is each code's codes that
## `reads_unchanged` starts from; `rule_free_codes` are the codes whose
## walks read no rule (`Trail`).
Setup : {
	program : Bytecode.Program,
	makers : Dict(U64, LoweringBasics.Maker),
	statics : List(U64),
	trying : Bool,
	literals : Dict(Str, U64),
	escaped : List(U64),
	contexts : List(LoweringBasics.Context),
	frames : List(FramePlans),
	fixed : List(List(U64)),
	rule_free_codes : List(U64),
}

## A code's walk in a pass (`code_items`).
Walked : Try(CodeItems, { refused : Halt, calls : List(LoweringBasics.CallKinds) })

## Why a function's lowering halted: a refusal's words, or a counted walk
## (CountedWalks) of a value not known to be an array, decided once where
## the code walk meets its `IterStart` (`is_uncounted_start`), its words
## made only where they are printed (`items_passes`).
Halt : [Refused(Str), UncountedWalk({ named : Str, at : U64 })]

## Each pass's kinds and each code's walk under them, by the pass, of the
## rule `rules_items` tried before. **A CODE WITH NO ARRAY LITERAL READS NO
## RULE:** a walk reads the rule for arrays of numbers only at a `MakeArray`
## of its own code (`boxed_literal_kind`) and at a number literal that such
## a `MakeArray` takes (`integer_literal`), and all else it reads but the
## passes' kinds is the program's (`Setup`), the same under every rule. So
## such a code's walk at a pass of the next rule is its walk at the same pass
## of this one whenever the kinds it reads are the same (`reads_unchanged`):
## every rule's first pass starts from the same kinds, and most codes' kinds
## move alike from there.
Trail : List({ kinds : Settled, walks : List(Walked) })

## `items_unposted`'s setup of a program (`Setup`), or its refusal.
items_setup : Bytecode.Program,
{
	versions : List(LoweringBasics.Versions),
	limits : LoweringBasics.Limits,
	proved : LoweringBasics.Proved,
} -> Try(Setup, [Refused(Str)])
items_setup = |program, { versions, limits, proved }| {
	makers = KnownFunctions.makers_of(program)?
	TypedLowering.trap_placement(program, proved.traps)?
	literals = TypedLowering.with_trap_texts(literals_of(program, limits)?, proved.traps)
	field_slots = FieldSlots.with_literal_slots(FieldSlots.field_slots(program, makers), program)
	statics = KnownFunctions.statics_of(program, makers)
	known = { program, makers, statics }
	methods = MethodTables.method_tables(known)
	signed_by_code = LoweringBasics.signatures_by_code(program, proved.signatures)
	typed_by_code = signed_by_code.map(|parameters| parameters.map(|parameter| parameter.kind))
	entry_by_code = signed_by_code.map(
		|parameters| parameters.map(|parameter| parameter.required_range),
	)
	trying = program.codes.any(
		|code|
			code.ops.any(
				|instruction|
					match instruction {
						EnterTry(_) => True
						_ => False
					},
			),
	)
	# The slots each code's declarations kava proves integers hold
	# (IntegerSlots.roc), each with its type's range.
	wholes = IntegerSlots.whole_locals_of(program, proved.integers)
	# Each code's context, all but the passes' kinds and the rule, which
	# each pass puts in (`items_passes`): its cells, captured numbers, held
	# and declared functions, owned appends and the rest are the same in
	# every pass, so they are found once.
	# Each code's index sums and hoistable products (TypedLowering's
	# `index_sums_of`) and its `%`s that share a `divTrunc`'s `idiv`
	# (`remainder_pairs_of`), found once from its instructions.
	sums_by_code = program.codes.map(
		|code| {
			landed = LoopInvariants.landings(code.ops)
			{
				sums: TypedLowering.index_sums_of(code, { traps: proved.traps, landed }),
				pairs: TypedLowering.remainder_pairs_of(code, landed),
			}
		},
	)
	sums_of = |index| sums_by_code.get(index) ?? crash "Lowering.items_setup: a code's sums"
	contexts = program.codes.map_with_index(
		|code, index| {
			cells = KnownFunctions.celled_slots(known, index)
			found = sums_of(index)
			sums = found.sums
			# A program with a `try` makes no `Integer` (`trying`), so it has no
			# integer slot. A versioned loop's fast copy names a twin in place of
			# each slot it renames (Versioning's `twins`), which keeps that
			# slot's type (x86/INTEGERS.md, §4).
			integer_slots =
				if trying {
					[]
				} else {
					typed = IntegerSlots.integer_locals(
						code,
						{
							wholes: (wholes.get(index) ?? []).concat(
								inlined_integers(
									proved.inlined_parameters,
									{ typed_by_code, index },
								),
							),
							boxed: Set.from_list(cells),
							parameters: parameter_count(code),
						},
					)
					twins = (versions.get(index) ?? LoweringBasics.plain_versions).twins
					typed.concat(
						twins.keep_oks(
							|{ from, to }|
								typed
									.find_first(|whole| whole.slot == from)
									.map_ok(|whole| { slot: to, range: whole.range }),
						),
					)
				}
			{
				program,
				makers,
				statics,
				escaped_codes: [],
				cells,
				numbers: KnownFunctions.held_numbers(known, index),
				held: held_slots(known, index),
				declared: declared_statics(statics, code),
				skipped: skipped_places(statics, code),
				trying,
				arrays: AnyItems,
				returns: Dict.empty(),
				parameters: Dict.empty(),
				literals,
				field_slots,
				methods,
				versions: versions.get(index) ?? LoweringBasics.plain_versions,
				index,
				limits,
				owned: OwnedLowering.owned_of(code, proved.appends),
				traps: proved.traps,
				integer_slots,
				typed_codes: typed_by_code,
				entry_codes: entry_by_code,
				proved_kinds: proved.kinds,
				takes: proved.takes,
				index_sums: sums.sums,
				product_sums: sums.products,
				compared: sums.compared,
				remainder_pairs: found.pairs,
				emitting: False,
			}
		},
	)
	# Each code's kept shapes, its loops' hoisted facts and its loops' heads
	# are the same in every walk of every pass, so they are planned once.
	frames = program.codes.map_with_index(
		|code, index|
			frame_plans_of(
				code,
				{
					trying,
					field_slots,
					versions: versions.get(index) ?? LoweringBasics.plain_versions,
					products: sums_of(index).sums.hoistable,
				},
			),
	)
	# The codes whose function values each code's walk may hold without the
	# passes' kinds (`reads_unchanged`): its own, those it makes, holds or
	# declares, those its typed parameters and kava's proved kinds name, and
	# the methods its method calls may guess (CallLowering.method_call_items).
	proved_codes = proved.kinds.bindings.to_list().join_map(|(_, kind)| kind_codes(kind))
	fixed = program.codes.map_with_index(
		|code, index| {
			context = contexts.get(index) ?? crash "Lowering.items_setup: a context"
			made = code.ops.join_map(
				|instruction|
					match instruction {
						MakeClosure(closure) => [closure.code]
						CallMethod({ name, site: _ }) => methods.codes.get(name) ?? []
						_ => []
					},
			)
			[
				[index],
				context.held.to_list().map(|(_, function)| function),
				context.declared.map(|(_, function)| function),
				made,
				(typed_by_code.get(index) ?? []).join_map(kind_codes),
				proved_codes,
			].join_map(|codes| codes)
		},
	)
	rule_free_codes = program.codes.map_with_index(|code, index| (code, index)).keep_if(
		|(code, _)|
			!code.ops.any(
				|instruction|
					match instruction {
						MakeArray(_) => True
						_ => False
					},
			),
	).map(|(_, index)| index)
	Ok({
		program,
		makers,
		statics,
		trying,
		literals,
		escaped: makers.to_list().keep_if(
			|
				(made, _),
			| !statics.contains(made),
		).map(|(made, _)| made),
		contexts,
		frames,
		fixed,
		rule_free_codes,
	})
}

## `items_unposted`'s passes over a program's setup under the rule `arrays`,
## and each pass's kinds and walks (`Trail`), whose walks the next rule may
## take; `taken` is the walks it may take instead of walking. `passes_run` is how
## it came out, with its refusal decided here (LoweringWork.PassesRefusal),
## and its passes and how each code's walk was had (LoweringWork.Passes).
items_passes : Setup,
{
	arrays : LoweringBasics.ArrayRule,
	seed : [Unseeded, Seeded(Settled)],
	taken : Taken,
} -> {
	answer : Try(
		ItemsLowered,
		[
			NumbersEscape,
			WalkRefused({ function : U64, why : Str }),
			Uncountable,
		],
	),
	trail : Trail,
	passes_run : LoweringWork.PassesRun,
}
items_passes = |setup, { arrays, seed, taken }| {
	match taken {
		Unversioned(
			{
				kinds: _,
				walks: _,
				contexts,
				unchanged,
			},
		) =>
			for (now, index) in setup.contexts.map_with_index(|context, index| (context, index)) {
				if unchanged.get(index) == Ok(True) {
					was = contexts.get(index) ?? crash "Lowering.items_passes: a context"
					if context_compared(now) != context_compared(was) {
						crash "Lowering.items_passes: an unchanged code's contexts differ"
					}
				}
			}
		RuleBefore(_) => {}
	}
	program = setup.program
	makers = setup.makers
	statics = setup.statics
	trying = setup.trying
	literals = setup.literals
	var $escaped_codes = setup.escaped
	var $returns = Dict.empty()
	for index in 0..<program.codes.len() {
		$returns = $returns.insert(index, Number)
	}
	var $parameters = Dict.empty()
	for (code, index) in program.codes.map_with_index(|code, index| (code, index)) {
		$parameters = $parameters.insert(index, List.repeat(Number, parameter_count(code)))
	}
	match seed {
		Seeded(settled) => {
			$returns = settled.returns
			$parameters = settled.parameters
			$escaped_codes = settled.escaped
		}
		Unseeded => {}
	}
	# Whether each pass's kinds are met with the last pass's (`KINDS ONLY
	# RISE` above), and the kinds each pass began with before then.
	var $rising = False
	var $begun = []
	# Each code's walk in the last pass, kept for a pass whose kinds it reads
	# are the same (`reads_unchanged`).
	var $walked = []
	# Each pass's kinds and walks, for the next rule (`Trail`).
	var $trail = []
	# The passes so far, and how each code's walk was had (LoweringWork).
	var $counted = LoweringWork.passes_at_start
	for pass in 0..<(most_passes + most_rises(program)) {
		$counted = { ..$counted, passes: $counted.passes + 1 }
		var $functions = []
		var $found = $returns
		var $called =
			if $rising {
				$parameters
			} else {
				Dict.empty()
			}
		before = $begun.last()
		$begun = $begun.append({
			returns: $returns,
			parameters: $parameters,
			escaped: $escaped_codes,
		})
		var $escaped = $escaped_codes
		var $first_refusal = Ok({})
		var $uncountable = False
		var $calls = []
		var $refused = []
		var $heads = []
		var $remarks = []
		var $facts = []
		var $walks = []
		now = {
			returns: $returns,
			parameters: $parameters,
			escaped: $escaped_codes,
		}
		for index in 0..<program.codes.len() {
			fixed = setup.fixed.get(index) ?? crash "Lowering.items_passes: fixed"
			# The code's walk in the last pass when the kinds it reads are the
			# same, else its walk at this pass of the rule before when it reads
			# no rule (`Trail`), else a walk of its own.
			kept = match (before, $walked.get(index)) {
				(Ok(last), Ok(walked)) if reads_unchanged({
					fixed,
					before: last,
					now,
					index,
					walked,
				}) => Ok(walked)
				_ => Err(OutOfBounds)
			}
			earlier = |{}| {
				before_now = match taken {
					RuleBefore(trail) if setup.rule_free_codes.contains(index) =>
						trail.get(pass).map_err(|_| Untaken)
					Unversioned(
						{ kinds, walks, contexts: _, unchanged },
					) if unchanged.get(index) == Ok(True) =>
						Ok({ kinds, walks })
					_ => Err(Untaken)
				}
				match before_now {
					Ok(tried) =>
						match tried.walks.get(index) {
							Ok(walked) if reads_unchanged({
								fixed,
								before: tried.kinds,
								now,
								index,
								walked,
							}) => Ok(walked)
							_ => Err(OutOfBounds)
						}
					_ => Err(OutOfBounds)
				}
			}
			reused = match kept {
				Ok(walked) => Ok(walked)
				Err(_) => earlier({})
			}
			$counted = match (kept, reused) {
				(Ok(_), _) => { ..$counted, kept: $counted.kept + 1 }
				(_, Ok(_)) =>
					match taken {
						RuleBefore(_) => { ..$counted, trailed: $counted.trailed + 1 }
						Unversioned(_) => { ..$counted, carried: $counted.carried + 1 }
					}
				_ => { ..$counted, walked: $counted.walked + 1 }
			}
			walk = match reused {
				Ok(walked) => walked
				Err(_) => {
					context = {
						..(setup.contexts.get(index) ?? crash "Lowering.items_passes: a context"),
						escaped_codes: $escaped_codes,
						arrays,
						returns: $returns,
						parameters: $parameters,
					}
					frames = setup.frames.get(index) ?? crash "Lowering.items_passes: frames"
					code_items(context, frames)
				}
			}
			$walks = $walks.append(walk)
			match walk {
				Ok(lowered) => {
					$functions = $functions.append(
						{ index, emission: lowered.emission, promotion: lowered.promotion },
					)
					$heads = $heads.append(lowered.heads)
					$remarks = $remarks.concat(lowered.remarks)
					$facts = $facts.append(lowered.facts)
					$found = match lowered.result {
						Gives(kind) =>
							if $rising {
								$found.insert(index, met_result($found.get(index), kind))
							} else {
								$found.insert(index, kind)
							}
						GivesNothing => $found
					}
					for call in lowered.calls {
						$called = with_call_kinds($called, call)
					}
					$calls = $calls.concat(lowered.calls)
					for made in lowered.escaped {
						if !$escaped.contains(made) {
							$escaped = $escaped.append(made)
						}
					}
				}
				Err({ refused, calls }) => {
					for call in calls {
						$called = with_call_kinds($called, call)
					}
					# A refusal may come of a kind not settled yet (a call's
					# result taken as a number on the first pass), so the
					# function's result is widened for the next pass to see
					# what follows it.
					$found = $found.insert(index, Value)
					$refused = $refused.append(index)
					# A halt's words are made here, where they are printed.
					(uncounted, why) = match refused {
						UncountedWalk({ named, at }) =>
							(
								True,
								LoweringBasics.refusal_words(
									named,
									{ at, why: uncounted_walk_text },
								),
							)
						Refused(words) => (False, words)
					}
					$uncountable = $uncountable or uncounted
					if $first_refusal == Ok({}) {
						$first_refusal = Err(WalkRefused({ function: index, why }))
					}
				}
			}
		}
		$walked = $walks
		$trail = $trail.append({ kinds: now, walks: $walks })
		# A function no call reached this pass (its caller refused, say)
		# keeps the kinds its parameters had, unless it refused with them.
		for (index, kinds) in $parameters.to_list() {
			if !$called.contains(index) and !$refused.contains(index) {
				$called = $called.insert(index, kinds)
			}
		}
		$called = parameters_widened({ before: $parameters, called: $called })
		settled = $found == $returns and $called == $parameters
		if settled and $escaped.len() == $escaped_codes.len() {
			# Under another rule, a walk's value may be no array only because an
			# array of numbers met another array (`Numbers` and `Array` meet as
			# `Value`), which a later rule's arrays would not: only the last
			# rule's refusal of a counted walk holds under every rule.
			if $uncountable and arrays == AnyItems {
				return {
					answer: Err(Uncountable),
					trail: $trail,
					passes_run: { outcome: Refused(Uncountable), passes: $counted },
				}
			}
			escaping = numbers_escape({
				calls: $calls,
				parameters: $parameters,
				escaped: $escaped_codes,
			})
			if escaping {
				return {
					answer: Err(NumbersEscape),
					trail: $trail,
					passes_run: { outcome: Refused(NumbersEscape), passes: $counted },
				}
			}
			answer = match $first_refusal {
				Ok({}) => {
					closures = KnownFunctions.closure_statements({
						program,
						makers,
						statics,
						escaped_codes: $escaped_codes,
					})
					settled_kinds = {
						returns: $returns,
						parameters: $parameters,
						escaped: $escaped_codes,
					}
					Ok({
						unposted: {
							functions: $functions,
							trying,
							main_label: LoweringBasics.code_label(program.main),
							tail_statements: literal_statements(literals).concat(closures),
						},
						heads: $heads,
						settled: settled_kinds,
						remarks: $remarks,
						settled_walks: $walks,
						analysis: {
							program,
							rule: arrays,
							settled: settled_kinds,
							makers,
							called: Facts.called_of($calls.map(|call| call.code)),
							statics,
							codes: $facts,
						},
					})
				}
				Err(refusal) => Err(refusal)
			}
			outcome = match answer {
				Ok(_) => Kept
				Err(refusal) => Refused(refusal)
			}
			return {
				answer,
				trail: $trail,
				passes_run: { outcome, passes: $counted },
			}
		}
		# Kinds that go round would go round for good, and so would kinds
		# still moving after `most_passes`: from here on they only rise.
		next = {
			returns: $found,
			parameters: $called,
			escaped: $escaped,
		}
		$rising = $rising or $begun.contains(next) or pass + 1 >= most_passes
		$returns = $found
		$parameters = $called
		$escaped_codes = $escaped
	}
	crash "Lowering.items_with_numbers: kinds that only rise settle within `most_rises`"
}

## How a code's statements get their registers (`Registers.promote_statements`),
## or none, in a program with a `try`.
Promotion : [Kept, Promote({ frame_bytes : U64, worth_renaming : Bool })]

## A settled code's statements, written once and with their registers
## promoted, on the lowering a program keeps (`finished_code`), never in a
## pass whose walks are relearned or replaced. They are written by a walk
## from the code's start over its IR (Intermediate.roc), which carries the kinds its
## walks settled at by place, so it goes as its last walk went
## (`code_items`: a walk restarted at a head goes as one from the start),
## writing each instruction's statements as it goes. The analysis's walks
## write none. `stops` are the runtime's stops, which read no frame.
written_function : Intermediate.Code(WrittenWith),
(Str -> Bool) -> {
	index : U64,
	statements : List(Assembly.Statement),
	choice : Lowering.RegistersChosen,
}
written_function = |
	{
		index,
		lines,
		variables: _,
		demoted,
		thresholds,
		backend,
	},
	stops,
| {
	{ context, frames, setup, promotion } = backend
	walked = code_walk(
		context,
		{
			frames,
			setup,
			walking: Emitting(lines),
			demoted,
			thresholds,
			from: 0,
			marks: Dict.empty(),
		},
	)
	statements = match walked {
		Ok(
			{
				step: Walked({ lowered: _, statements: written }),
				reads: _,
				marks: _,
			},
		) => written
		_ => crash "Lowering.written_function: a settled code walks as its last walk did"
	}
	match promotion {
		Kept => { index, statements, choice: Trying }
		Promote({ frame_bytes, worth_renaming }) => {
			choice = Registers.choice_of({ statements, worth_renaming, stops })
			{
				index,
				statements: Registers.promoted_with(
					statements,
					{ frame_bytes, answer: choice.answer },
				),
				choice: Chosen(choice),
			}
		}
	}
}

## The codes a kind names as a function's: `Function`'s and `Closure`'s.
kind_codes : LoweringBasics.Kind -> List(U64)
kind_codes = |kind|
	match kind {
		Function(made) | Closure(made) => [made]
		_ => []
	}

## Whether a code's walk under the kinds `now` reads only what it read under
## `before`, so its last walk is its walk again (`items_unposted`). **A WALK
## READS THE PASSES' KINDS ONLY AT FUNCTIONS IT HOLDS:** its own parameters
## and whether its own code escaped, and of a function a value holds by its
## code (`Function` or `Closure`), its result (a direct call), its
## parameters (`integer_arguments`) and whether it escaped. Such a code is
## one of `fixed` (those of the code's own instructions, holds and
## declarations, the methods' and the proved kinds'), or one its own
## parameters' kinds name, or one a result of such a code names. So the walk
## is the same when the escaped codes are, and the result and parameters of
## every code reached so from `fixed` are.
##
## **A WALK THAT LOWERED SAYS WHICH IT READ** (`CodeItems`' `reads`), a far
## smaller set, since most of `fixed` is never called: of other codes, a walk
## reads a result only in `CallLowering.direct_call_items` and parameters
## only in `integer_arguments`, both at a `Call` and both of the function
## code below its arguments on the stack of the state the walk reached the
## `Call` with, or of a state made from it by `integers_made`, `values_made`
## or `fast_before`, which make `Integer`s doubles, functions values and
## arrays tested, and never name a function code the state didn't. So every
## function code on that stack at every `Call` of every walk `code_items`
## made (a widened head's walks too) holds every code read. A walk is a
## function of its context, so when its own parameters, the escaped codes
## and each such code's result and parameters are the same, each read gives
## what it gave before, in the same order, and the walk is the same walk. A
## refused walk keeps no record and is held to the reach from `fixed`.
reads_unchanged : {
	fixed : List(U64),
	before : Settled,
	now : Settled,
	index : U64,
	walked : Walked,
} -> Bool
reads_unchanged = |{ fixed, before, now, index, walked }| {
	if before.escaped != now.escaped {
		return False
	}
	if now.parameters.get(index) != before.parameters.get(index) {
		return False
	}
	match walked {
		Ok(lowered) =>
			return lowered.reads.all(
				|made|
					now.returns.get(made) == before.returns.get(made)
						and now.parameters.get(made) == before.parameters.get(made),
			)
		Err(_) => {}
	}
	own = now.parameters.get(index) ?? []
	var $reached = fixed.concat(own.join_map(kind_codes))
	var $at = 0
	while $at < $reached.len() {
		made = $reached.get($at) ?? crash "Lowering.reads_unchanged: a code reached"
		result = now.returns.get(made)
		taken = now.parameters.get(made)
		if result != before.returns.get(made) or taken != before.parameters.get(made) {
			return False
		}
		match result {
			Ok(kind) =>
				for named in kind_codes(kind) {
					if !$reached.contains(named) {
						$reached = $reached.append(named)
					}
				}
			Err(_) => {}
		}
		$at = $at + 1
	}
	True
}

## A function's result, as the passes that only rise keep it: met with what
## the last pass found.
met_result : Try(LoweringBasics.Kind, _), LoweringBasics.Kind -> LoweringBasics.Kind
met_result = |before, kind|
	match before {
		Ok(known) =>
			match LoweringBasics.met_kind(known, kind) {
				Ok(met) => met
				Err(Apart) => crash "Lowering.met_result: results are values"
			}
		Err(_) => kind
	}

## The most passes whose kinds only rise before they must have settled:
## each pass that doesn't settle raises a kind or escapes a function, a
## result rises once (a kind, then `Value`), a parameter five times (none,
## an `Integer`, widened on one side and on the other, a number, then
## `Value`) and a function escapes once.
most_rises : Bytecode.Program -> U64
most_rises = |program| {
	var $rises = 1
	for code in program.codes {
		$rises = $rises + 2 + 5 * parameter_count(code)
	}
	$rises
}

## The parameters' kinds a pass found (`called`), each `Integer` whose range
## grew since the pass before (`before`) widened on the side it grew, to
## ±2^53 there, as a loop's head widens a slot's: a function that passes
## its own parameter stepped (`f(n - 1)`) settles in a pass or two.
parameters_widened : {
	before : Dict(U64, List(LoweringBasics.Kind)),
	called : Dict(U64, List(LoweringBasics.Kind)),
} -> Dict(U64, List(LoweringBasics.Kind))
parameters_widened = |{ before, called }| {
	limit = LoweringBasics.integer_limit
	widened = |was, now|
		match (was, now) {
			(Integer(old), Integer(grown)) if was != now => {
				low = if grown.low < old.low {
					0 - limit
				} else {
					grown.low
				}
				high = if grown.high > old.high {
					limit
				} else {
					grown.high
				}
				Integer({ low, high })
			}
			_ => now
		}
	called.map(
		|index, kinds|
			match before.get(index) {
				Ok(earlier) if earlier.len() == kinds.len() => List.map2(earlier, kinds, widened)
				_ => kinds
			},
	)
}

## Whether a call passes an array of numbers where its function's parameter
## may hold another value: its settled kind isn't `Numbers`, or a value may
## hold the function, so calls no walk sees reach it.
numbers_escape : {
	calls : List(LoweringBasics.CallKinds),
	parameters : Dict(U64, List(LoweringBasics.Kind)),
	escaped : List(U64),
} -> Bool
numbers_escape = |{ calls, parameters, escaped }|
	calls.any(
		|{ code, kinds }| {
			settled = parameters.get(code) ?? []
			kept = |kind, at| !escaped.contains(code) and settled.get(at) == Ok(kind)
			kinds
				.map_with_index(|kind, at| (kind, at))
				.any(|(kind, at)| LoweringBasics.holds_numbers(kind) and !kept(kind, at))
		},
	)

## The most passes over every function that take each pass's kinds as they
## come, before they only rise (`KINDS ONLY RISE` above).
most_passes : U64
most_passes = 8

## The most walks of one function that widen one loop's head (to `Value`, or
## doubting a slot's whole number) before the loop's kinds must have settled:
## a loop that keeps changing them is refused, so the walks end. Each head
## has its own count, so a function of many ordinary loops, each widening
## once or twice, settles however many loops it has, and the cap of the
## whole function grows with its count of loop heads.
most_widenings : U64
most_widenings = 16

## The parameters' kinds of every call so far, with one more call met in.
with_call_kinds : Dict(
	U64,
	List(LoweringBasics.Kind),
),
LoweringBasics.CallKinds -> Dict(U64, List(LoweringBasics.Kind))
with_call_kinds = |called, { code, kinds }|
	match called.get(code) {
		Ok(before) => {
			met = List.map2(
				before,
				kinds,
				|before_kind, call_kind|
					match LoweringBasics.met_kind(before_kind, call_kind) {
						Ok(kind) => kind
						Err(Apart) => crash "Lowering.with_call_kinds: arguments are values"
					},
			)
			called.insert(code, met)
		}
		Err(_) => called.insert(code, kinds)
	}

## The kind of a parameter of the function being lowered: what its calls
## pass (a function no call reaches keeps the first pass's guess, a number,
## until it refuses with it), or `Value` for a function a value may hold, or
## one that refused with the kinds it had; a `Value` narrowed to the kind
## kava's types prove (LoweringBasics.Signature).
parameter_kind : LoweringBasics.Context, U64 -> LoweringBasics.Kind
parameter_kind = |context, slot| {
	found =
		if context.escaped_codes.contains(context.index) {
			Value
		} else {
			match context.parameters.get(context.index) {
				Ok(kinds) => kinds.get(slot) ?? crash "Lowering.parameter_kind: a call passes each"
				Err(_) => Value
			}
		}
	# An integer type fixes its parameter where the function takes Integer
	# parameters, its range the type's met with what the calls pass (every
	# call is direct and passes an `Integer`, `integer_arguments`), and with
	# the interval a proved `requires` gives it at entry, which kava proved
	# at every call (LoweringBasics.Signature's `required_range`); any other proved
	# kind narrows a `Value` and meets an array of another layout
	# (LoweringBasics.proved_parameter).
	typed = (context.typed_codes.get(context.index) ?? []).get(slot)
	match integer_parameter(context, { code: context.index, slot }) {
		Ok(range) => {
			bound = match (context.entry_codes.get(context.index) ?? []).get(slot) {
				Ok(Ok(entry)) => entry
				_ => range
			}
			match found {
				Integer(passed) => LoweringBasics.integer_within_type(passed, bound)
				_ => Integer(bound)
			}
		}
		Err(NotInteger) =>
			match (found, typed) {
				(Value, Ok(Integer(_))) => Number
				(_, Ok(kind)) => LoweringBasics.proved_parameter(found, Ok(kind))
				_ => found
			}
	}
}

## The type's range of a parameter of `code` that holds an `Integer`
## (x86/INTEGERS.md, §4): kava's types prove it an `i32` or an `i64`
## (LoweringBasics.Signature, which `typed_parameters_of` gives an ordinary
## function alone), no value may hold the function (`escaped_codes`), so
## every call is direct and passes the `Integer` (`integer_arguments`), and
## the program has no `try`, which makes no `Integer`. Callers and callee
## both ask here.
integer_parameter : LoweringBasics.Context,
{ code : U64, slot : U64 } -> Try(
	IntegerSlots.TypeRange,
	[NotInteger],
)
integer_parameter = |context, { code, slot }| {
	if context.trying or context.escaped_codes.contains(code) {
		return Err(NotInteger)
	}
	match (context.typed_codes.get(code) ?? []).get(slot) {
		Ok(Integer(range)) => Ok(range)
		_ => Err(NotInteger)
	}
}

## The slots of code `index` that an inlined body's parameter took whose
## parameter kava proves an `i32` or an `i64`, each with its type's range
## (IntegerSlots' `inlined_wholes`, the rule's one home), from the typed
## parameters by each code.
inlined_integers : List(LoweringBasics.InlinedParameter),
{
	typed_by_code : List(List(LoweringBasics.Kind)),
	index : U64,
} -> List(IntegerSlots.Whole)
inlined_integers = |parameters, { typed_by_code, index }|
	IntegerSlots.inlined_wholes(
		parameters,
		{
			index,
			range_of: |callee, parameter|
				match (typed_by_code.get(callee) ?? []).get(parameter) {
					Ok(Integer(range)) => Ok(range)
					_ => Err(NotInteger)
				},
		},
	)

## An instruction's lowering with the value it leaves on top narrowed to
## the kind kava's types prove it (`LoweringBasics.ProvedKinds`), as
## `LoweringBasics.proved_top` says, and only when the instruction falls
## with its value on top.
##
## **AN INTEGER TYPE CONVERTS** (x86/INTEGERS.md, §2, the one exception
## to "only narrows"): a value kava proves an `i32` or an `i64` (a call's
## result, an item read, a walked item, a cell's read) that the walk holds
## as a double's bits is made the `Integer` it is, by one `cvttsd2si`,
## exact, since kava proved it whole and within its type (and 0 for -0,
## which an integer never holds); one the walk holds as an `Integer` has
## its range cut to the type's. A program with a `try` makes no `Integer`,
## so there it narrows a `Value` to a `Number`, as before.
proved_after : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	lowered : LoweringBasics.Lowered,
	walked_items : Dict(U64, LoweringBasics.Kind),
} -> LoweringBasics.Lowered
proved_after = |site, { instruction, lowered, walked_items }| {
	context = site.context
	found = LoweringBasics.proved_given(context.proved_kinds, { instruction, walked_items })
	next = match lowered.falls {
		Falls(after) if !after.stack_kinds.is_empty() => after
		_ => return lowered
	}
	top = next.stack_kinds.len() - 1
	held = LoweringBasics.kind_below(next, 0)
	topped = |kind| {
		kinds = next.stack_kinds.set(top, kind) ?? crash "Lowering.proved_after: a top"
		Falls({ ..next, stack_kinds: kinds })
	}
	match (found, held) {
		# A program with a `try` makes no `Integer`: a proved integer only
		# narrows a `Value` to a `Number` there.
		(Ok(Integer(_)), Value) if context.trying => { ..lowered, falls: topped(Number) }
		(Ok(Integer(_)), _) if context.trying => lowered
		(Ok(Integer(range)), Integer(known)) =>
			{ ..lowered, falls: topped(LoweringBasics.integer_within_type(known, range)) }
		(Ok(Integer(range)), _) if LoweringBasics.holds_double_bits(held) => {
			place = LoweringBasics.stack_place(site.code, top)
			# An answer the next `Pop` drops is never read, so it is left as it is.
			converted =
				if LoweringBasics.is_answer_dropped(site) {
					[]
				} else {
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(IntegerTruncated({ place: place })),
					)
				}
			{
				..lowered,
				statements: lowered.statements.concat(converted),
				falls: topped(Integer(range)),
			}
		}
		(Ok(Integer(_)), _) => lowered
		(Ok(kind), _) =>
			match LoweringBasics.proved_top(held, kind) {
				Ok(met) => { ..lowered, falls: topped(met) }
				Err(Kept) => lowered
			}
		_ => lowered
	}
}

## Each text the program names (its strings, a template's pieces and the
## properties it reads and writes), numbered for its label. Under x86's
## limits a text that isn't ASCII is refused: a string's length is its
## bytes in x86's runtime, and JavaScript's counts UTF-16's units.
literals_of : Bytecode.Program, LoweringBasics.Limits -> Try(Dict(Str, U64), [Refused(Str)])
literals_of = |program, limits| {
	var $found = Dict.empty()
	for code in program.codes {
		for instruction in code.ops {
			named = match instruction {
				PushText(text) => [text]
				TemplatePart(text, _) => [text]
				GetProperty(key, _) => [key]
				MethodLookup(key, _) => [key]
				SetProperty(key, _) => [key]
				UpdateProperty({ key, step: _ }) => [key]
				SetField(key) => [key]
				PropertiesLeft({ keys, at: _ }) => keys
				# The ReferenceError's message of a variable read or written
				# before its declaration has run.
				ThrowUnready({ name, at: _ }) => [ValueRules.unready_message(name)]
				LoadBoxed({ name, slot: _, at: _ }) => [ValueRules.unready_message(name)]
				StoreBoxed(
					{
						name,
						slot: _,
						kind: _,
						at: _,
					},
				) => [ValueRules.unready_message(name)]
				_ => []
			}
			# The keys that mark a class's instances, which no program's
			# text can be.
			marks = match instruction {
				NewInstance(classes) => classes.map(class_key)
				InstanceOf(name) => [class_key(name)]
				_ => []
			}
			for text in marks {
				if !$found.contains(text) {
					$found = $found.insert(text, $found.len())
				}
			}
			for text in named {
				if !$found.contains(text) {
					# A key the class desugaring writes (`super_key`) starts with
					# `þ`, as the class keys do, and no program's text does.
					ascii = !text.to_utf8().any(|byte| byte >= 0x80) or text.starts_with("þsuper ")
					if limits == X86Limits and !ascii {
						return Err(Refused("a string that is not ASCII is not compiled yet"))
					}
					$found = $found.insert(text, $found.len())
				}
			}
		}
	}
	Ok($found)
}

## The routine that reads the property `key`, written in the program: a
## method's name of an instance's class's table first, any other own keys
## first (ObjectTable's header).
property_reader : LoweringBasics.Site, Str -> Str
property_reader = |site, key|
	if KnownFunctions.is_method_name(site.context.makers, key) {
		ObjectTable.get_method_hashed
	} else {
		ObjectTable.get_property_hashed
	}

## A builtin method's lookup on a `Value`, put off to the call, which
## finds the method by the receiver's kind as it runs (`runtime_string_method`
## and its kin). Only `undefined` and `null` are read here, by the property
## reader, which throws node's TypeError (`Cannot read properties of
## undefined`) before the arguments are evaluated, as node throws.
deferred_lookup_items : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	name : Str,
} -> LoweringBasics.Lowered
deferred_lookup_items = |site, { state, name }| {
	receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
	held = LoweringBasics.inner_label(site, "lookup_held")
	# `undefined` and `null` differ in their last bit alone.
	LoweringBasics.falling(
		LoweringBasics.site_items(
			site,
			|_| Lowering.lowering_items(
				LookupDeferred({
					receiver,
					held,
					key_label: LoweringBasics.text_label(site, name),
					hash: ObjectTable.key_hash(name),
					reader: property_reader(site, name),
				}),
			),
		),
		LoweringBasics.with_top(state, Method(name)),
	)
}

## What the function keeps (ShapeGuards) beside what the loops around a site
## keep.
with_function_kept : LoweringBasics.Kept, LoweringBasics.Kept -> LoweringBasics.Kept
with_function_kept = |function_kept, loops_kept|
	if function_kept.shapes.is_empty() {
		loops_kept
	} else {
		{
			arrays: loops_kept.arrays,
			fields: function_kept.fields.concat(loops_kept.fields),
			shapes: function_kept.shapes,
			products: loops_kept.products,
		}
	}

## The kept shapes after an instruction (ShapeGuards): a slot written once
## guarded after its write, and every shape tested again after an
## instruction that may add a key, unless it is a call of a function that
## adds none (`KnownFunctions.adds_no_key`). ShapeGuards' emitters write
## them: the guards, then the tests.
shapes_after : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	before : LoweringBasics.State,
	after : LoweringBasics.State,
	planned : ShapeGuards.ShapePlan,
} -> ShapesAfter
shapes_after = |site, { instruction, before, after, planned }| {
	guards = match ShapeGuards.plain_write(instruction) {
		Ok(slot) => {
			kind = match after.slots.get(slot) {
				Ok(Ready(held)) => held
				_ => Undefined
			}
			ShapeGuards.written_guards(site, { planned, slot, kind })
		}
		Err(NoWrite) => []
	}
	harmless = match instruction {
		Call({ count, written: _, at: _ }) =>
			match LoweringBasics.kind_below(before, count) {
				Function(made) | Closure(made) => KnownFunctions.adds_no_key(
					site.context.program,
					made,
				)
				_ => False
			}
		_ => LoopInvariants.keeps_facts(instruction)
	}
	checks =
		if harmless {
			[]
		} else {
			ShapeGuards.shape_checks(site, { shapes: planned.shapes, piece: "after" })
		}
	{ guards, checks }
}

## The kept shapes' guards and tests after an instruction (`shapes_after`).
ShapesAfter : { guards : List(ShapeGuards.ShapeGuard), checks : List(ShapeGuards.ShapeCheck) }

## How a property is read (`PropertyRead`): a known array's or string's
## `Length` (the array's `kind` as the inline reads take it, `integer` when
## it is an `Integer`, and what its loop keeps hoisted), a `Field` read in
## line where an instance holds it (`field_read_items`, as its
## `FieldAccess` says), or a collection's `Size` (BuiltinLowering's
## `collection_size_items`, its slow way's labels `way`), the field's read
## its slow way.
PropertyReading : [
	Length(
		{
			kind : LoweringBasics.Kind,
			integer : Bool,
			hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
			way : { slow : Str, done : Str },
			array_label : Str,
		},
	),
	Field(FieldAccess),
	Size({ access : FieldAccess, way : { slow : Str, done : Str } }),
]

## How `o.key` of the `kind` on top is read (`PropertyReading`), `given`
## the kind the read gives: its `length` by `IndexLowering.length_items`,
## a `Value`'s `size` by a collection's way first, any other as a field.
property_reading : LoweringBasics.Site,
{
	key : Str,
	kind : LoweringBasics.Kind,
	given : LoweringBasics.Kind,
	state : LoweringBasics.State,
} -> PropertyReading
property_reading = |site, { key, kind, given, state }|
	if key == "length" {
		# An array of numbers is an array to the inline reads and writes.
		array =
			if LoweringBasics.holds_numbers(kind) {
				Array(Boxed)
			} else {
				kind
			}
		Length({
			kind: array,
			integer: LoweringBasics.is_integer(given),
			hoisted: hoisted_receiver(site, { state, down: 0 }),
			way: LoweringBasics.slow_way(site, ""),
			array_label: LoweringBasics.inner_label(site, "array"),
		})
	} else if key == "size" and kind == Value {
		Size({
			access: field_access(site, { kind, key, down: 0 }),
			way: LoweringBasics.slow_way(site, "size"),
		})
	} else {
		Field(field_access(site, { kind, key, down: 0 }))
	}

## How a property's field is reached in line, `o.key` or `o.key = v`
## (`field_access`).
FieldAccess : [
	## At the places an instance is expected to hold the key (FieldSlots'
	## `guard`), and first through the address of its value a loop keeps
	## (`kept`, its test's miss going to `full`), when one does.
	Slotted(
		{
			guard : FieldSlots.FieldGuard,
			kept : Try({ value_address : X86.Mem, full : Str }, [NotKept]),
		},
	),

	## No place is known, or the receiver is no object: the runtime's call
	## alone.
	Unslotted,
]

## How `key` of the `kind` `down` places below the top is reached in line
## (`FieldAccess`): at the places FieldSlots expects an instance to hold
## it, an `Object`'s or a `Value`'s, else by the runtime alone.
field_access : LoweringBasics.Site,
{
	kind : LoweringBasics.Kind,
	key : Str,
	down : U64,
} -> FieldAccess
field_access = |site, { kind, key, down }|
	match (kind, site.context.field_slots.get(key)) {
		(Object, Ok(slots)) | (Value, Ok(slots)) => {
			object =
				if kind == Value {
					ObjectTested
				} else {
					ObjectKnown
				}
			guard = {
				object,
				guesses: FieldSlots.guesses_of(site, slots),
				key_label: LoweringBasics.text_label(site, key),
				way: LoweringBasics.slow_way(site, "field"),
			}
			# A loop that keeps the field holds its value's address.
			held = match LoweringBasics.origin_below(site, { depth: site.origins.len(), down }) {
				Ok(slot) =>
					site.kept.fields.find_first(|kept| kept.slot == slot and kept.key == key)
				Err(NotHoisted) => Err(NotFound)
			}
			kept = match held {
				Ok(field) =>
					Ok({
						value_address: LoweringBasics.slot_place(field.value_address),
						full: LoweringBasics.inner_label(site, "kept_full"),
					})
				Err(_) => Err(NotKept)
			}
			Slotted({ guard, kept })
		}
		_ => Unslotted
	}

## A property's read, `o.key`, on top: the field read in line as `access`
## says (FieldSlots' header), the runtime's call `slow_items` when the test
## misses or no place is known.
field_read_items : FieldAccess,
{
	receiver : X86.Mem,
	slow_items : List(Assembly.Statement),
} -> List(Assembly.Statement)
field_read_items = |access, { receiver, slow_items }|
	match access {
		Slotted({ guard, kept }) => {
			guarded = FieldSlots.slot_read_items(guard, { receiver, slow_items })
			match kept {
				Ok({ value_address, full }) =>
					LoopInvariants.field_read_items({
						value_address,
						full,
						receiver,
						done: guard.way.done,
						guarded,
					})
				Err(NotKept) => guarded
			}
		}
		Unslotted => slow_items
	}

## A property's write, `o.key = v`, the value on top and the object under
## it: the field written in line as `field_read_items` reads one.
field_write_items : FieldAccess,
{
	receiver : X86.Mem,
	value_place : X86.Mem,
	slow_items : List(Assembly.Statement),
} -> List(Assembly.Statement)
field_write_items = |access, { receiver, value_place, slow_items }|
	match access {
		Slotted({ guard, kept }) => {
			guarded = FieldSlots.slot_write_items(guard, { receiver, value_place, slow_items })
			match kept {
				Ok({ value_address, full }) =>
					LoopInvariants.field_write_items({
						value_address,
						full,
						value_place,
						done: guard.way.done,
						guarded,
					})
				Err(NotKept) => guarded
			}
		}
		Unslotted => slow_items
	}

## The key that marks an instance of the class `name`: `þ` (bytes 0xC3
## 0xBE) and the name. A program's strings are ASCII, so none is one.
class_key : Str -> Str
class_key = |name| "þ${name}"

## Each text's bytes under its label, as the runtime's strings are laid out.
literal_statements : Dict(Str, U64) -> List(Assembly.Statement)
literal_statements = |literals| {
	var $out = []
	for (text, number) in literals.to_list() {
		$out = $out.concat([
			Mark(LoweringBasics.literal_label(number)),
			Data(Runtime.string_data(text)),
		])
	}
	$out
}

## The parameters whose calls pass an `Integer` that the entry makes a
## double (`entry_items`): each one a closure captures, whose cell holds a
## value, or that the walk demoted (`Demoted`).
entry_doubles : LoweringBasics.Context, { code : Bytecode.Code, demoted : List(U64) } -> List(U64)
entry_doubles = |context, { code, demoted }| {
	var $out = []
	for slot in 0..<parameter_count(code) {
		held = demoted.contains(slot) or context.cells.contains(slot)
		if held and LoweringBasics.is_integer(parameter_kind(context, slot)) {
			$out = $out.append(slot)
		}
	}
	$out
}

## The kinds when a function's code starts: its parameters hold their
## kinds (a number for those `entered` makes doubles), its declared
## functions known before the program runs and the functions it captures
## are ready, its other captures hold values, and the rest are unready.
start_state : LoweringBasics.Context,
{
	code : Bytecode.Code,
	entered : List(U64),
} -> Try(LoweringBasics.State, [Refused(Str)])
start_state = |context, { code, entered }| {
	var $slots = List.repeat(Unready, code.frame_size)
	for slot in 0..<parameter_count(code) {
		kind =
			if entered.contains(slot) {
				Number
			} else {
				parameter_kind(context, slot)
			}
		$slots = $slots.set(
			slot,
			Ready(kind),
		) ?? crash "Lowering.start_state: a parameter has a slot"
	}
	match code.arguments {
		Packed(slot) => {
			$slots = $slots.set(
				slot,
				Ready(Array(Boxed)),
			) ?? crash "Lowering.start_state: a packed slot"
		}
		Each(_) => {}
	}
	for step in code.entry {
		match step {
			FreshBox(_) => {}
			FilledBox(slot) => {
				kind =
					if context.cells.contains(slot) {
						Value
					} else if entered.contains(slot) {
						Number
					} else {
						parameter_kind(context, slot)
					}
				$slots = $slots.set(
					slot,
					Ready(kind),
				) ?? crash "Lowering.start_state: a boxed parameter has a slot"
			}
			CapturedBox({ slot, capture: _ }) => {
				kind = match context.held.get(slot) {
					Ok(made) => Function(made)
					Err(_) => Value
				}
				$slots = $slots.set(
					slot,
					Ready(kind),
				) ?? crash "Lowering.start_state: a capture has a slot"
			}
		}
	}
	for (slot, made) in context.declared {
		$slots = $slots.set(
			slot,
			Ready(Function(made)),
		) ?? crash "Lowering.start_state: a declaration has a slot"
	}
	Ok({ slots: $slots, stack_kinds: [] })
}

## The count of parameters a code copies to their own slots: none for one
## that packs its arguments into an array.
parameter_count : Bytecode.Code -> U64
parameter_count = |code|
	match code.arguments {
		Each(count) => count
		Packed(_) => 0
	}

## The places of the instructions a code starts with that declare its
## functions known before the program runs: they make no code, since the
## name holds the function from the start.
skipped_places : List(U64), Bytecode.Code -> List(U64)
skipped_places = |statics, code| {
	var $out = []
	for (slot, _) in declared_statics(statics, code) {
		# Each declaration is a `MakeClosure` then its `SetBoxed`.
		at = code.ops.find_first_index(
			|instruction|
				match instruction {
					SetBoxed(set) => set == slot
					_ => False
				},
		) ?? crash "Lowering.skipped_places: a declaration's SetBoxed"
		$out = $out.concat([at - 1, at])
	}
	$out
}

## The functions known before the program runs that a code declares at its
## start, each with its slot, in `KnownFunctions.declared_functions`' order.
declared_statics : List(U64), Bytecode.Code -> List((U64, U64))
declared_statics = |statics, code|
	KnownFunctions.declared_functions(code).to_list().keep_if(|(_, made)| statics.contains(made))

## The function known before the program runs that each captured slot of
## code `index` holds (`KnownFunctions.held_function`), by the slot.
held_slots : LoweringBasics.Known, U64 -> Dict(U64, U64)
held_slots = |known, index| {
	code = known.program.codes.get(index) ?? crash "Lowering.held_slots: a code"
	var $held = Dict.empty()
	for step in code.entry {
		match step {
			CapturedBox({ slot, capture: _ }) =>
				match KnownFunctions.held_function(known, { code: index, slot }) {
					Ok(made) => {
						$held = $held.insert(slot, made)
					}
					Err(Unheld) => {}
				}
			_ => {}
		}
	}
	$held
}

## What one function does that the lowering refuses, and where.
CodeFault : [
	LoopChangesKinds(U64),
	TwoResultKinds,
	TwoStacks(U64),
	TwoSlotKinds(U64),
	FrameTooLarge,
]

## The refusal of a function's fault, the function named.
code_refusal : LoweringBasics.Context, CodeFault -> [Refused(Str)]
code_refusal = |context, fault| {
	why = match fault {
		LoopChangesKinds(at) => {
			within = "within ${most_widenings.to_str()} widenings of its head"
			"a loop's kinds don't settle ${within}, at instruction ${at.to_str()}"
		}
		TwoResultKinds => "it returns a value and a function"
		TwoStacks(at) => "two ways reach instruction ${at.to_str()} with different stacks"
		TwoSlotKinds(at) => "a variable holds values of two kinds at instruction ${at.to_str()}"
		FrameTooLarge => "its frame is over a megabyte"
	}
	Refused("${LoweringBasics.function_name(context)}: ${why}")
}

## What a function lowers to: its machine code, the kind of what it
## returns, and the kinds of the calls it makes.
CodeItems : {
	# What its statements are written from, once its kinds settle
	# (`written_function`): only the lowering a program keeps writes them, and
	# a pass's walks read none of them.
	emission : Emission,
	promotion : Promotion,
	result : [Gives(LoweringBasics.Kind), GivesNothing],
	calls : List(LoweringBasics.CallKinds),
	# The functions known before the program runs that it uses as values.
	escaped : List(U64),
	# The kinds at each loop's head, by the head's place.
	heads : Dict(U64, LoweringBasics.State),
	# What its passes did and didn't do, place by place (Remarks.roc).
	remarks : List(Remarks.Remark),
	# What its walk knew, place by place (Facts.roc).
	facts : Facts.CodeFacts,
	# The codes whose results and parameters its walks may have read
	# (`code_walk`'s `$reads`): every walk's, a widened head's included.
	reads : List(U64),
}

## What one walk of a function gives back: its `CodeItems` but the
## `Emission`, which only `code_items` holds, as the last walk's inputs.
WalkedItems : {
	promotion : Promotion,
	result : [Gives(LoweringBasics.Kind), GivesNothing],
	calls : List(LoweringBasics.CallKinds),
	escaped : List(U64),
	heads : Dict(U64, LoweringBasics.State),
	remarks : List(Remarks.Remark),
	facts : Facts.CodeFacts,
	reads : List(U64),
}

## What a walk reads of the loops' heads: the kinds the analysis has
## widened them to so far (`Analysing`, the walks of `code_items`), or, once
## they have settled, the IR's lines (`Emitting`, `written_function`'s one
## walk, the only walk that writes statements).
Walking : [
	Analysing(
		{
			heads : Dict(U64, LoweringBasics.State),
			doubted : Dict(U64, List(U64)),
			spent : List(U64),
		},
	),
	Emitting(List(Intermediate.Line)),
]

## One function's machine code: its entry, which makes its frame and
## copies its arguments to their slots, then each instruction's. A loop
## whose body gives a variable another kind than it had at the loop's head
## widens the head to `Value` and lowers the function again. A function
## refused still gives the calls it made before the refusal, so the
## functions it calls learn their parameters' kinds.
code_items : LoweringBasics.Context,
FramePlans -> Try(
	CodeItems,
	{ refused : Halt, calls : List(LoweringBasics.CallKinds) },
)
code_items = |context, frames| {
	var $heads = Dict.empty()
	# The slots each loop's head may not take to hold no fraction
	# (IndexLowering's header).
	var $doubted = Dict.empty()
	# The slots that may never hold an `Integer` (x86/README.md, "An integer
	# kind"): each met an `Integer` on one way and another kind on another.
	var $demoted = []
	# How many walks each loop's head has widened or doubted, by the head's
	# instruction. A head is refused at its `most_widenings`th, so the walks
	# end: each such walk counts at one head, a function has no more heads
	# than instructions, and the other walks end on their own (below).
	var $widenings = Dict.empty()
	# The thresholds an `Integer` slot of a loop's head widens through
	# (`integer_thresholds`), and how many walks each head has widened its
	# `Integer`s alone. Those walks count against no `most_widenings`: each
	# head takes at most `most_threshold_walks` of them through the
	# thresholds, then widens a grown side to ±2^53 at once, each side at most
	# once more, so they end as a demotion's do.
	code = context.program.codes.get(context.index) ?? crash "Lowering.code_items: a code's index"
	thresholds = integer_thresholds(context, code)
	var $stepped = Dict.empty()
	var $spent = []
	# What every walk so far may have read of other codes' kinds (`CodeItems`).
	var $reads = []
	# Where the next walk starts, and what the walks held at each loop's head
	# (`WalkMark`). A walk reads the heads' kinds (`heads`, `doubted`) only
	# at their own places, and `spent` only at a jump back to its head, past
	# it; so a walk with one head's entries changed goes exactly as the one
	# before it up to that head, and starts there from its mark, with what
	# that walk held. The kinds each walk reaches are the restarted walk's,
	# and so is the order the heads widen in: the output is the same. Marks
	# past the head are dropped, as they were taken with its old entries. A
	# demotion changes the entry's state (`entry_doubles`), so its walk
	# starts at the function's start, with no marks.
	var $from = 0
	var $marks = Dict.empty()
	# What every walk starts from, made once and again at each demotion,
	# which changes the entry (`WalkSetup`).
	var $setup = match walk_setup(context, { frames, demoted: [] }) {
		Ok(made) => made
		Err(refused) => return Err({ refused: refusal_halt(refused), calls: [] })
	}
	while True {
		walked = code_walk(
			context,
			{
				frames,
				setup: $setup,
				walking: Analysing({
					heads: $heads,
					doubted: $doubted,
					spent: $spent,
				}),
				demoted: $demoted,
				thresholds,
				from: $from,
				marks: $marks,
			},
		)
		walk = match walked {
			Ok({ step, reads, marks }) => {
				for made in reads {
					if !$reads.contains(made) {
						$reads = $reads.append(made)
					}
				}
				$marks = marks
				Ok(step)
			}
			Err(refused) => Err(refused)
		}
		$from = match walk {
			Ok(Widened(widened)) => widened.at
			Ok(Doubted(doubted)) => doubted.at
			_ => 0
		}
		$marks = if $from == 0 {
			Dict.empty()
		} else {
			Dict.from_list($marks.to_list().keep_if(|(place, _)| place <= $from))
		}
		match walk {
			Ok(Walked({ lowered, statements: _ })) => return Ok({
				emission: {
					context,
					frames,
					setup: $setup,
					heads: $heads,
					doubted: $doubted,
					demoted: $demoted,
					thresholds,
					spent: $spent,
				},
				promotion: lowered.promotion,
				result: lowered.result,
				calls: lowered.calls,
				escaped: lowered.escaped,
				heads: lowered.heads,
				remarks: lowered.remarks,
				facts: lowered.facts,
				reads: $reads,
			})
			Ok(Demoted({ slots, at, one, other })) => {
				if slots.all(|slot| $demoted.contains(slot)) {
					crash "Lowering.code_items: a demoted slot holds no Integer"
				}
				# Every write to an integer slot, its twin's included, is its
				# type's integer (x86/INTEGERS.md, §2), so it never meets another
				# kind.
				match context.integer_slots.find_first(|whole| slots.contains(whole.slot)) {
					Ok(whole) => {
						named = LoweringBasics.function_name(context)
						slot = whole.slot.to_str()
						held = |state|
							match state.slots.get(whole.slot) {
								Ok(kind) => LoweringBasics.slot_phrase(kind)
								Err(_) => crash "Lowering.code_items: a slot of the frame"
							}
						kinds = "${held(one)} on one way and ${held(other)} on the other"
						place = at.to_str()
						meeting = "where they meet at instruction ${place}"
						why = "slot ${slot} of ${named} holds ${kinds}, ${meeting}"
						crash "Lowering.code_items: an integer slot is demoted: ${why}"
					}
					Err(_) => {}
				}
				# A demotion is no widening: each slot is demoted at most once,
				# so those walks end too.
				$demoted = $demoted.concat(slots)
				$setup = match walk_setup(context, { frames, demoted: $demoted }) {
					Ok(made) => made
					Err(refused) => return Err({ refused: refusal_halt(refused), calls: [] })
				}
				# A loop's head widened before holds the slots' `Integer`s,
				# which are doubles from now on.
				$heads = $heads.map(|_, head| without_integers(head, slots))
			}
			Ok(Widened({ at, state, integers_only })) => {
				# A head whose `Integer`s alone widened widens each at most once,
				# to the whole range, so those walks end too, as a demotion's.
				if integers_only {
					count = match $stepped.get(at) {
						Ok(before) => before + 1
						Err(_) => 1
					}
					$stepped = $stepped.insert(at, count)
					if count == most_threshold_walks {
						$spent = $spent.append(at)
					}
				} else {
					$widenings = widened_once_more(context, { widenings: $widenings, at })?
				}
				$heads = $heads.insert(at, state)
			}
			Ok(Doubted({ at, slots })) => {
				$widenings = widened_once_more(context, { widenings: $widenings, at })?
				before = $doubted.get(at) ?? []
				# The Dict lets go of the list first, so it grows in place.
				$doubted = $doubted.insert(at, [])
				$doubted = $doubted.insert(at, before.concat(slots))
			}
			Ok(Halted(halted)) => return Err(halted)
			Err(refused) => return Err({ refused: refusal_halt(refused), calls: [] })
		}
	}
}

## The walks each loop's head has widened, with one more at the head `at`,
## or the refusal of a loop whose kinds keep changing: it has used its
## `most_widenings`.
widened_once_more : LoweringBasics.Context,
{ widenings : Dict(U64, U64), at : U64 } -> Try(
	Dict(U64, U64),
	{ refused : Halt, calls : List(LoweringBasics.CallKinds) },
)
widened_once_more = |context, { widenings, at }| {
	count = match widenings.get(at) {
		Ok(before) => before + 1
		Err(_) => 1
	}
	if count >= most_widenings {
		refused = code_refusal(context, LoopChangesKinds(at))
		Err({ refused: refusal_halt(refused), calls: [] })
	} else {
		Ok(widenings.insert(at, count))
	}
}

## Whether a loop's head widened to `after` from `head` differs only in its
## slots' `Integer` ranges, each now holding the one it held.
only_integers_widened : LoweringBasics.State, LoweringBasics.State -> Bool
only_integers_widened = |head, after| {
	kept = |one, other|
		match (one, other) {
			(Ready(Integer(was)), Ready(Integer(now))) =>
				now.low <= was.low and was.high <= now.high
			_ => one == other
		}
	head.stack_kinds == after.stack_kinds and List.map2(
		head.slots,
		after.slots,
		kept,
	).all(|same| same)
}

## A state with each of `slots` that holds an `Integer` holding a number.
without_integers : LoweringBasics.State, List(U64) -> LoweringBasics.State
without_integers = |state, slots| {
	..state,
	slots: state.slots.map_with_index(
		|held, slot|
			match held {
				Ready(Integer(_)) if slots.contains(slot) => Ready(Number)
				_ => held
			},
	),
}

## What a code's walks share of its frame, planned once (`frame_plans_of`):
## the objects whose shapes the function keeps (ShapeGuards), their slots
## past the frame's, then the loops whose arrays' facts are kept hoisted
## (LoopInvariants), their slots past those, and the places its loops go
## back to.
FramePlans : {
	shaped : ShapeGuards.ShapePlan,
	planned : { plans : List(LoopInvariants.LoopPlan), frame_size : U64 },
	# The first plan of each planned loop's head, so a walk finds a head's
	# plan at its place without a scan of them all.
	plan_at : Dict(U64, LoopInvariants.LoopPlan),
	looped_to : List(U64),
	# The same places as a set, so each instruction's test is constant.
	looped_at : Set(U64),
}

## A code's `FramePlans`: none of shapes or loops' facts in a program with
## a `try`, whose handler may land inside a loop. The loops' facts leave out
## the generic copies of versioned loops (`generic_places`).
frame_plans_of : Bytecode.Code,
{
	trying : Bool,
	field_slots : Dict(Str, List(U64)),
	versions : LoweringBasics.Versions,
	products : Set(U64),
} -> FramePlans
frame_plans_of = |original, { trying, field_slots, versions, products }| {
	shaped =
		if trying {
			{ shapes: [], written_once_slots: [], frame_size: original.frame_size }
		} else {
			ShapeGuards.plan(original, { field_slots, keeps_facts: LoopInvariants.keeps_facts })
		}
	planned =
		if trying {
			{ plans: [], frame_size: original.frame_size }
		} else {
			LoopInvariants.plans(
				{ ..original, frame_size: shaped.frame_size },
				{
					excluded: generic_places(versions),
					field_slots,
					held: ShapeGuards.kept_of(shaped).fields,
					products,
				},
			)
		}
	var $plan_at = Dict.empty()
	for plan in planned.plans {
		if !$plan_at.contains(plan.head) {
			$plan_at = $plan_at.insert(plan.head, plan)
		}
	}
	looped_to = loop_targets(original)
	{
		shaped,
		planned,
		plan_at: $plan_at,
		looped_to,
		looped_at: Set.from_list(looped_to),
	}
}

## What a walk holds as it goes, taken at each loop's head before the
## walk lowers it, so a later walk can start there (`code_items`).
WalkMark : {
	fused : List(U64),
	fused_at : Set(U64),
	escaped : List(U64),
	pending : Dict(U64, LoweringBasics.State),
	seen : Dict(U64, LoweringBasics.State),
	states : Dict(U64, LoweringBasics.State),
	arrived : Dict(U64, LoweringBasics.State),
	flowing : [Flowing(LoweringBasics.State), Stopped],
	deepest : U64,
	result : [Gives(LoweringBasics.Kind), GivesNothing],
	calls : List(LoweringBasics.CallKinds),
	reads : List(U64),
	checked : IndexLowering.Checked,
	arrivals : Dict(U64, { count : U64, proved : IndexLowering.Checked }),
	assumed : Dict(U64, List(U64)),
	origins : List(LoweringBasics.StackOrigin),
	active_plans : List(LoopInvariants.LoopPlan),
	live_plans : List(LoopInvariants.LoopPlan),
	remarks : List(Remarks.Remark),
}

## What each of a code's walks starts from, the same for every walk
## between two demotions: the code with its planned frame, what the function
## keeps, the kinds kava proves of its walks' items (`proved_items`), the
## parameters its entry makes doubles (`entry_doubles`) and its start state.
WalkSetup : {
	code : Bytecode.Code,
	function_kept : LoweringBasics.Kept,
	walked_items : Dict(U64, LoweringBasics.Kind),
	entered : List(U64),
	start : LoweringBasics.State,
}

## A code's `WalkSetup` with the slots `demoted` so far.
walk_setup : LoweringBasics.Context,
{
	frames : FramePlans,
	demoted : List(U64),
} -> Try(WalkSetup, [Refused(Str)])
walk_setup = |context, { frames, demoted }| {
	original = context.program.codes.get(context.index) ?? crash "Lowering.walk_setup: a code"
	code = { ..original, frame_size: frames.planned.frame_size }
	entered = entry_doubles(context, { code, demoted })
	start = start_state(context, { code, entered })?
	Ok({
		code,
		function_kept: ShapeGuards.kept_of(frames.shaped),
		walked_items: LoweringBasics.proved_items(context.proved_kinds, code),
		entered,
		start,
	})
}

## One pass of `code_items` with the loop heads widened so far, from the
## function's start or from a loop's head with what an earlier walk held
## there (`marks`). It gives back the marks it holds, its own taken at each
## head it passed.
code_walk : LoweringBasics.Context,
{
	frames : FramePlans,
	setup : WalkSetup,
	walking : Walking,
	demoted : List(U64),
	thresholds : List(I64),
	from : U64,
	marks : Dict(U64, WalkMark),
} -> Try(
	{
		marks : Dict(U64, WalkMark),
		step : [
			Walked({ lowered : WalkedItems, statements : List(Assembly.Statement) }),
			Widened(
				{
					at : U64,
					state : LoweringBasics.State,
					integers_only : Bool,
				},
			),
			Doubted({ at : U64, slots : List(U64) }),
			# The slots that hold an `Integer` on one of two ways meeting at
			# `at` and another kind on the other, and the two ways' states.
			Demoted(
				{
					slots : List(U64),
					at : U64,
					one : LoweringBasics.State,
					other : LoweringBasics.State,
				},
			),
			Halted({ refused : Halt, calls : List(LoweringBasics.CallKinds) }),
		],
		reads : List(U64),
	},
	[Refused(Str)],
)
code_walk = |
	given,
	{
		frames,
		setup,
		walking,
		demoted,
		thresholds,
		from,
		marks,
	},
| {
	emit = match walking {
		Analysing(_) => False
		Emitting(_) => True
	}
	context = { ..given, emitting: emit }
	{
		shaped,
		planned: _,
		plan_at,
		looped_to,
		looped_at,
	} = frames
	{ code, function_kept, walked_items, entered, start } = setup
	skipped = context.skipped
	begun =
		if from == 0 {
			{
				fused: [],
				fused_at: Set.empty(),
				escaped: [],
				pending: Dict.empty(),
				seen: Dict.empty(),
				states: Dict.empty(),
				arrived: Dict.empty(),
				flowing: Flowing(start),
				deepest: 0,
				result: GivesNothing,
				calls: [],
				reads: [],
				checked: IndexLowering.nothing_proved(0),
				arrivals: Dict.empty(),
				assumed: Dict.empty(),
				origins: [],
				active_plans: [],
				live_plans: [],
				remarks: [],
			}
		} else {
			marks.get(from) ?? crash "Lowering.code_walk: a mark at the head it starts from"
		}
	var $marks = marks
	# The places of the `JumpIfFalse`s an ordering before took as its own.
	var $fused = begun.fused
	# The same places as a set, so each instruction's test is constant.
	var $fused_at = begun.fused_at
	var $escaped = begun.escaped
	# The statements written so far, when this walk writes them (`emit`).
	var $body = []
	var $pending = begun.pending
	var $seen = begun.seen
	# The state each reached instruction is lowered with, and the one it
	# arrived with where the lowering changed it first (Facts.CodeFacts).
	var $states = begun.states
	var $arrived = begun.arrived
	var $flowing = begun.flowing
	var $deepest = begun.deepest
	var $result = begun.result
	var $calls = begun.calls
	# The codes whose results and parameters this walk may read
	# (`reads_unchanged`): each function code on the stack at a `Call`.
	var $reads = begun.reads
	# What the straight run so far has proved of its index checks
	# (IndexLowering's header).
	var $checked = begun.checked
	# How many jumps go to each place ahead, and what the first one's way
	# proved (IndexLowering's header).
	var $arrivals = begun.arrivals
	# The slots each loop's head took to hold no fraction.
	var $assumed = begun.assumed
	# Where each stack place came from, and the planned loops whose facts
	# were loaded at their way in (LoopInvariants).
	var $origins = begun.origins
	var $active = begun.active_plans
	# Those of them whose loops the walk is still inside, as it goes past a
	# loop's end for good (`LoopInvariants.kept_at` reads no other).
	var $live = begun.live_plans
	# The bounds checks' remarks, place by place (IndexLowering's
	# `access_remarks`).
	var $remarks = begun.remarks
	for at in from..<code.ops.len() {
		if looped_at.contains(at) {
			$marks = $marks.insert(
				at,
				{
					fused: $fused,
					fused_at: $fused_at,
					escaped: $escaped,
					pending: $pending,
					seen: $seen,
					states: $states,
					arrived: $arrived,
					flowing: $flowing,
					deepest: $deepest,
					result: $result,
					calls: $calls,
					reads: $reads,
					checked: $checked,
					arrivals: $arrivals,
					assumed: $assumed,
					origins: $origins,
					active_plans: $active,
					live_plans: $live,
					remarks: $remarks,
				},
			)
		}
		fell = match $flowing {
			Stopped => False
			Flowing(_) => True
		}
		meets =
			looped_at.contains(at)
				or $pending.contains(at)
				or (
					match $flowing {
						Stopped => True
						Flowing(_) => False
					}
				)
		# No `Integer` on the stack crosses a meeting: the way that falls to one
		# converts its own, and every jump converts before it goes.
		$flowing = match $flowing {
			Flowing(state) if meets => {
				converted = integers_met_state(code, { state, kept: [] })
				if emit {
					$body = $body.concat(integers_converted_items(converted.converted))
				}
				Flowing(converted.state)
			}
			_ => $flowing
		}
		arriving = match ($flowing, $pending.get(at)) {
			(Flowing(state), Ok(waiting)) => {
				# A function known by its code that falls to where a jump
				# brings a value is made a value first.
				made = values_met(context, { state, waiting })
				if emit {
					$body = $body.concat(values_made_items(made.values))
				}
				$escaped = $escaped.concat(made.values.map(|value| value.code))
				clashing = integer_clashes(made.state, waiting)
				if !clashing.is_empty() {
					return Ok({
						step: Demoted({
							slots: clashing,
							at,
							one: made.state,
							other: waiting,
						}),
						reads: $reads,
						marks: $marks,
					})
				}
				Arrives(meeting_state(context, { at, one: made.state, other: waiting })?)
			}
			(Flowing(state), Err(_)) => Arrives(state)
			(Stopped, Ok(waiting)) => Arrives(waiting)
			(Stopped, Err(_)) => Unreached
		}
		# The kept shapes guarded, or their addresses 0, at the function's entry.
		match arriving {
			Arrives(reached) if at == 0 and !shaped.shapes.is_empty() => {
				entry_site = {
					context,
					code,
					at,
					skipped,
					origins: [],
					kept: { arrays: [], fields: [], shapes: [], products: [] },
				}
				kind_of = |slot|
					match reached.slots.get(slot) {
						Ok(Ready(kind)) => kind
						_ => Undefined
					}
				if emit {
					$body = $body.concat(
						ShapeGuards.shape_guards_items(
							ShapeGuards.entry_guards(entry_site, { planned: shaped, kind_of }),
						),
					)
				}
			}
			_ => {}
		}
		# A planned loop's facts, loaded on the way in alone, before its head.
		match (plan_at.get(at), arriving) {
			(Ok(plan), Arrives(reached)) if fell and !$pending.contains(at) => {
				kept = LoopInvariants.kept_at_entry(plan.kept, reached)
				if LoopInvariants.is_kept(kept) {
					head_site = {
						context,
						code,
						at,
						skipped,
						origins: [],
						kept: { arrays: [], fields: [], shapes: [], products: [] },
					}
					if emit {
						$body = $body.concat(
							LoopInvariants.kept_loads_items(
								LoopInvariants.kept_loads(head_site, { kept, piece: "in" }),
							),
						)
					}
					$active = $active.append({ ..plan, kept })
					$live = $live.append({ ..plan, kept })
				}
			}
			_ => {}
		}
		if emit {
			$body = $body.append(Mark(LoweringBasics.place_label(context, at)))
		}
		match arriving {
			Unreached => {
				$flowing = Stopped
				$origins = []
			}
			Arrives(reached) => {
				widened = match walking {
					Analysing(analysing) =>
						match analysing.heads.get(at) {
							Ok(head) => Widened(head)
							Err(_) => Unwidened
						}
					Emitting(lines) => {
						line = lines.get(at) ?? crash "Lowering.code_walk: a line"
						line.widened
					}
				}
				state = match widened {
					Widened(head) => {
						clashing = integer_clashes(reached, head)
						if !clashing.is_empty() {
							return Ok({
								step: Demoted({
									slots: clashing,
									at,
									one: reached,
									other: head,
								}),
								reads: $reads,
								marks: $marks,
							})
						}
						meeting_state(context, { at, one: reached, other: head })?
					}
					Unwidened => reached
				}
				$seen = $seen.insert(at, state)
				instruction = match walking {
					Analysing(_) => code.ops.get(at) ?? crash "Lowering.code_walk: an instruction"
					Emitting(lines) => {
						line = lines.get(at) ?? crash "Lowering.code_walk: a line"
						match line.command {
							Legacy(bytecode) => bytecode
						}
					}
				}
				match instruction {
					Call(_) =>
						for kind in state.stack_kinds {
							for made in kind_codes(kind) {
								if !$reads.contains(made) {
									$reads = $reads.append(made)
								}
							}
						}
					_ => {}
				}
				depth_here = state.stack_kinds.len()
				origins_here =
					if meets or $origins.len() != depth_here {
						List.repeat(Unknown, depth_here)
					} else {
						$origins
					}
				$live = $live.keep_if(|plan| at <= plan.back)
				site = {
					context,
					code,
					at,
					skipped,
					origins: origins_here,
					kept: with_function_kept(function_kept, LoopInvariants.kept_at($live, at)),
				}
				head_alone = looped_at.contains(at) and fell and !$pending.contains(at)
				checked =
					if !meets {
						$checked
					} else if head_alone {
						doubts = match walking {
							Analysing(analysing) =>
								match analysing.doubted.get(at) {
									Ok(slots) => slots
									Err(_) => []
								}
							Emitting(lines) => {
								line = lines.get(at) ?? crash "Lowering.code_walk: a line"
								line.doubted
							}
						}
						started = IndexLowering.at_loop_head(
							$checked,
							{ doubted: doubts, depth: depth_here },
						)
						$assumed = $assumed.insert(at, started.whole_slots)
						started
					} else if fell or looped_at.contains(at) {
						IndexLowering.nothing_proved(depth_here)
					} else {
						match $arrivals.get(at) {
							Ok(
								{ count: 1, proved },
							) => IndexLowering.proofs_at_target(proved, depth_here)
							_ => IndexLowering.nothing_proved(depth_here)
						}
					}
				joined_at = |place| $pending.contains(place) or looped_at.contains(place)
				joined = joined_at(at + 1)
				# What an instruction's `Integer`s are made doubles by changes no
				# value, so what the run proved holds past it; a function made a
				# value (`values_made`) forgets it.
				# In a versioned loop's fast copy, the kinds `Int32Items` this
				# instruction can't take are arrays, and a store into a slot the
				# fast copy keeps as one is tested first (`fast_before`).
				fast = context.versions.fast.get(at)
				valued =
					if skipped.contains(at) or $fused_at.contains(at) {
						{
							values: [],
							before: { test: Untested, state },
							state,
							converted: [],
							truncated: [],
							exit: NoExit,
						}
					} else {
						converted = integers_made(site, { instruction, state, demoted, joined })
						made = values_made(site, { instruction, state: converted.state })
						before = match fast {
							Ok(info) => fast_before(
								site,
								{ instruction, state: made.state, fast: info },
							)
							Err(_) => { test: Untested, state: made.state }
						}
						{
							values: made.values,
							before,
							state: before.state,
							converted: converted.converted,
							truncated: converted.truncated,
							exit: match before.test {
								Tested({ top: _, tagged: _, exit }) => Exits(exit)
								Untested => NoExit
							},
						}
					}
				$escaped = $escaped.concat(valued.values.map(|value| value.code))
				match miscounted_callee(context, { state: valued.state, instruction }) {
					Ok(made) => {
						$escaped = $escaped.append(made)
					}
					Err(Counted) => {}
				}
				$states = $states.insert(at, valued.state)
				# Whether code runs before the instruction's own that changes
				# what it is lowered from: a function made a value, or a fast
				# copy's test of a store (`rewrites`); or an `Integer` made a
				# double besides (`converts`).
				rewrites =
					!valued.values.is_empty()
						or (
							match valued.exit {
								Exits(_) => True
								NoExit => False
							}
						)
				converts = rewrites or !valued.converted.is_empty() or !valued.truncated.is_empty()
				if converts {
					$arrived = $arrived.insert(at, state)
				}
				# A call's kinds are its arguments' before any was made a double.
				# With no `Integer` before, of a stack as deep, the kinds after are
				# the call's, and no list is made of them.
				same_depth = state.stack_kinds.len() == valued.state.stack_kinds.len()
				integers_before =
					if same_depth and !state.stack_kinds.any(LoweringBasics.is_integer) {
						valued.state.stack_kinds
					} else {
						List.map2(
							state.stack_kinds,
							valued.state.stack_kinds,
							|before, after|
								if LoweringBasics.is_integer(before) {
									before
								} else {
									after
								},
						)
					}
				called_state = { ..valued.state, stack_kinds: integers_before }
				$calls = match call_kinds(context, { instruction, state: called_state }) {
					Ok(call) => $calls.append(call)
					Err(NoCall) => $calls
				}
				fused = fused_jump(
					site,
					{
						instruction,
						joined,
						joined_at,
						state: valued.state,
						checked,
					},
				)
				pushing = { instruction, state: valued.state, demoted, joined_at }
				literal =
					if joined {
						Err(NotInteger)
					} else {
						integer_literal(site, pushing)
					}
				if !$fused_at.contains(at) and !skipped.contains(at) {
					selects = select_remarks(
						site,
						{ instruction, joined, joined_at, state: valued.state },
					)
					divisions = division_remarks(site, { instruction, state: valued.state })
					$remarks = [$remarks, selects, divisions].join()
				}
				lowered_base =
					if $fused_at.contains(at) {
						LoweringBasics.falling([], valued.state)
					} else {
						match (fused, literal) {
							(Fused({ done, through }), _) => {
								for step in 0..<through {
									$fused = $fused.append(at + 1 + step)
									$fused_at = $fused_at.insert(at + 1 + step)
								}
								done
							}
							(Unfused, Ok({ whole, kind })) => {
								place = LoweringBasics.stack_place(
									code,
									valued.state.stack_kinds.len(),
								)
								LoweringBasics.falling(
									LoweringBasics.site_items(
										site,
										|_| Lowering.lowering_items(
											IntegerPushed({ whole, place }),
										),
									),
									LoweringBasics.with_top(valued.state, kind),
								)
							}
							(Unfused, Err(NotInteger)) =>
								match versioned_items(
									site,
									{
										instruction,
										state: valued.state,
										demoted,
										pending: $pending,
									},
								) {
									Ok(done) => done
									Err(Unversioned) => {
										if !skipped.contains(at) {
											$remarks = $remarks.concat(
												IndexLowering.access_remarks(
													site,
													{ instruction, state: valued.state, checked },
												),
											)
											$remarks = $remarks.concat(
												OwnedLowering.key_remarks(
													site,
													{ instruction, state: valued.state },
												),
											)
										}
										if is_uncounted_start(
											site,
											{ instruction, state: valued.state },
										) {
											named = LoweringBasics.function_name(context)
											return Ok({
												step: Halted({
													refused: UncountedWalk({ named, at }),
													calls: $calls,
												}),
												reads: $reads,
												marks: $marks,
											})
										}
										match instruction_items(
											site,
											{
												instruction,
												state: valued.state,
												unconverted: integers_before,
												checked,
											},
										) {
											Ok(done) if skipped.contains(at) => done
											Ok(done) => proved_after(
												site,
												{ instruction, lowered: done, walked_items },
											)
											Err(refused) => return Ok({
												step: Halted({
													refused: refusal_halt(refused),
													calls: $calls,
												}),
												reads: $reads,
												marks: $marks,
											})
										}
									}
								}
						}
					}
				# The kept shapes after an instruction that may change one, before a
				# fast copy's tests after it (whose exits take this way too): code
				# alone, so only the walk that writes it asks.
				lowered_here = match lowered_base.falls {
					Falls(next) if emit and !shaped.shapes.is_empty() => {
						shapes = shapes_after(
							site,
							{
								instruction,
								before: valued.state,
								after: next,
								planned: shaped,
							},
						)
						after = ShapeGuards.shape_guards_items(shapes.guards).concat(
							ShapeGuards.shape_checks_items(shapes.checks),
						)
						{ ..lowered_base, statements: lowered_base.statements.concat(after) }
					}
					_ => lowered_base
				}
				lowered = match fast {
					Ok(info) if !skipped.contains(at) =>
						match fast_after(
							site,
							{
								instruction,
								before: valued.state,
								lowered: lowered_here,
								fast: info,
								exit: valued.exit,
							},
						) {
							Ok(done) => done
							Err(refused) => return Ok({
								step: Halted({ refused: refusal_halt(refused), calls: $calls }),
								reads: $reads,
								marks: $marks,
							})
						}
					_ => lowered_here
				}
				# An analysis walk builds no machine code: every emitter is asked
				# through `LoweringBasics.site_items`, in the walk that writes.
				if !emit and !lowered.statements.is_empty() {
					named = Str.inspect(instruction)
					crash "Lowering.code_walk: an analysis walk wrote code, at ${named}"
				}
				if emit {
					$body = $body.concat(integers_converted_items(valued.converted))
					$body = $body.concat(integers_truncated_items(valued.truncated))
					$body = $body
						.concat(values_made_items(valued.values))
						.concat(
							# A fast copy's test of a store (`fast_before`).
							match valued.before.test {
								Tested({ top, tagged, exit }) =>
									LoweringBasics.site_items(
										site,
										|_| Lowering.lowering_items(
											FastStoreTested({
												flip: flip_of(site),
												from: top,
												tag: tagged,
												failed: exit.label,
											}),
										),
									)
								Untested => []
							},
						)
						.concat(lowered.statements)
				}
				# What the instruction's jump sends: what falls, less what only the
				# falling way proved (`IndexLowering.fall_through_checks`).
				jumping = match lowered.falls {
					Falls(next) => {
						depth = next.stack_kinds.len()
						if $fused_at.contains(at) and depth == checked.origins.len() {
							checked
						} else if context.versions.guards.contains(at) {
							# A guard changes no slot of the generic copy's.
							checked
						} else if skipped.contains(at) or rewrites {
							IndexLowering.nothing_proved(depth)
						} else {
							IndexLowering.checked_after(
								checked,
								{ instruction, before: valued.state, depth },
							)
						}
					}
					Ends => IndexLowering.nothing_proved(0)
				}
				$checked = match lowered.falls {
					Falls(_) if !skipped.contains(at) and !rewrites =>
						IndexLowering.fall_through_checks(
							jumping,
							{ checked, instruction, before: valued.state },
						)
					_ => jumping
				}
				$flowing = match lowered.falls {
					Falls(next) => {
						$deepest = U64.max($deepest, next.stack_kinds.len())
						Flowing(next)
					}
					Ends => Stopped
				}
				$origins = match lowered.falls {
					Falls(next) => LoopInvariants.origins_after(
						origins_here,
						{ instruction, after: next.stack_kinds.len() },
					)
					Ends => []
				}
				match lowered.branch {
					NoBranch => {}
					Branch({ target, state: sent }) =>
						if target > at {
							proved = match lowered.falls {
								Falls(_) => jumping
								Ends => checked
							}
							$arrivals = $arrivals.insert(
								target,
								match $arrivals.get(target) {
									Ok(before) => { count: before.count + 1, proved: before.proved }
									Err(_) => { count: 1, proved }
								},
							)
							$deepest = U64.max($deepest, sent.stack_kinds.len())
							if sent.stack_kinds.any(LoweringBasics.is_integer) {
								crash "Lowering.code_walk: a jump's stack holds no Integer"
							}
							$pending = match $pending.get(target) {
								Ok(waiting) => {
									clashing = integer_clashes(waiting, sent)
									if !clashing.is_empty() {
										return Ok({
											step: Demoted({
												slots: clashing,
												at: target,
												one: waiting,
												other: sent,
											}),
											reads: $reads,
											marks: $marks,
										})
									}
									$pending.insert(
										target,
										meeting_state(
											context,
											{
												at: target,
												one: waiting,
												other: sent,
											},
										)?,
									)
								}
								Err(_) => $pending.insert(target, sent)
							}
						} else {
							assumed = match $assumed.get(target) {
								Ok(slots) => slots
								Err(_) => []
							}
							unkept = IndexLowering.unkept_at_back(assumed, checked)
							if !unkept.is_empty() {
								return Ok({
									step: Doubted({ at: target, slots: unkept }),
									reads: $reads,
									marks: $marks,
								})
							}
							head = $seen.get(target) ?? crash "Lowering.code_walk: a loop's head"
							if sent.stack_kinds.any(LoweringBasics.is_integer) {
								crash "Lowering.code_walk: a jump's stack holds no Integer"
							}
							clashing = integer_clashes(head, sent)
							if !clashing.is_empty() {
								return Ok({
									step: Demoted({
										slots: clashing,
										at: target,
										one: head,
										other: sent,
									}),
									reads: $reads,
									marks: $marks,
								})
							}
							met = meeting_state(
								context,
								{
									at: target,
									one: head,
									other: sent,
								},
							)?
							spent = match walking {
								Analysing(analysing) => analysing.spent.contains(target)
								Emitting(lines) => {
									back = lines.get(target) ?? crash "Lowering.code_walk: a head"
									back.spent
								}
							}
							open = if spent {
								[]
							} else {
								thresholds
							}
							widening = { met, thresholds: open, ceilings: context.integer_slots }
							again = integers_widened(head, widening)
							if again != head {
								integers_only = only_integers_widened(head, again)
								return Ok({
									step: Widened({ at: target, state: again, integers_only }),
									reads: $reads,
									marks: $marks,
								})
							}
						}
				}
				$result = match (lowered.result, $result) {
					(GivesNothing, _) => $result
					(Gives(kind), GivesNothing) => Gives(kind)
					(Gives(kind), Gives(before)) =>
						match LoweringBasics.met_kind(kind, before) {
							Ok(met) => Gives(met)
							Err(Apart) => return Err(code_refusal(context, TwoResultKinds))
						}
				}
			}
		}
	}
	frame_bytes = 8 * (code.frame_size + $deepest)
	if context.limits == X86Limits and frame_bytes > 1048576 {
		return Err(code_refusal(context, FrameTooLarge))
	}
	statements =
		if emit {
			entry_items(context, { code, frame_bytes, entered }).concat($body)
		} else {
			[]
		}
	promotion =
		if context.trying {
			Kept
		} else {
			Promote({
				frame_bytes,
				worth_renaming: !looped_to.is_empty() or !code.ops.any(calls_code),
			})
		}
	var $heads = Dict.empty()
	for head in looped_to {
		match $seen.get(head) {
			Ok(state) => {
				$heads = $heads.insert(head, state)
			}
			Err(_) => {}
		}
	}
	Ok({
		step: Walked({
			lowered: {
				promotion,
				result: $result,
				calls: $calls,
				escaped: $escaped,
				heads: $heads,
				remarks: $remarks,
				facts: {
					states: $states,
					arrived: $arrived,
					heads: $heads,
					skipped,
					fused: $fused,
					cells: context.cells,
					demoted,
					versions: context.versions,
					plans: $active,
					shapes: shaped.shapes,
				},
				reads: $reads,
			},
			statements,
		}),
		reads: $reads,
		marks: $marks,
	})
}

## What a settled code's statements are written from: its last walk's
## inputs, the kinds its loops' heads and its demotions settled at.
Emission : {
	context : LoweringBasics.Context,
	frames : FramePlans,
	setup : WalkSetup,
	heads : Dict(U64, LoweringBasics.State),
	doubted : Dict(U64, List(U64)),
	demoted : List(U64),
	thresholds : List(I64),
	spent : List(U64),
}

## What x86 writes a settled code with beside its IR (`Intermediate.Code`'s
## `backend`), until its families read the IR alone: the code's context, its
## frame's plans, its walks' start, and its registers' promotion.
WrittenWith : {
	context : LoweringBasics.Context,
	frames : FramePlans,
	setup : WalkSetup,
	promotion : Promotion,
}

## The settled functions' statements, each with its frame traffic that
## carries nothing taken out (FrameValues), but in a program with a `try`,
## whose handlers read the frame where no jump shows it. Run once, on the
## lowering that is the program's answer (`finished_code`), so the passes before
## it, and a lowering a versioned one replaces, pay nothing for it.
## A jump to one of `stops` reads none of the frame. A label of a function
## is reached from outside it where `named` says so (`is_outside`). Each
## function's stores then sink onto the ways that read them (Sinking, by
## FrameValues' live sets), and its slow ways move after its end (ColdPaths).
## Each sink is a remark at its function's whole (Remarks.roc, "SINKING").
functions_trimmed : {
	functions : List({ index : U64, statements : List(Assembly.Statement) }),
	trying : Bool,
	stops : Str -> Bool,
	named : NamedOutside,
} -> { statements : List(Assembly.Statement), remarks : List(Remarks.Remark) }
functions_trimmed = |{ functions, trying, stops, named }| {
	var $statements = []
	var $remarks = []
	for { index, statements } in functions {
		if trying {
			$statements = $statements.concat(ColdPaths.slow_ways_last(statements))
		} else {
			outside = |label| is_outside(named, { index, label })
			trimmed = FrameValues.trimmed_with_live({ statements, outside, stops })
			sunk = match trimmed.live_sets {
				Ok(live_sets) =>
					Sinking.stores_sunk({
						statements: trimmed.statements,
						live_sets,
						outside,
						stops,
					})
				Err(NotPlain) => { statements: trimmed.statements, sinks: [] }
			}
			$statements = $statements.concat(ColdPaths.slow_ways_last(sunk.statements))
			sink_remarks = sunk.sinks.map(
				|{ offset, moved }| {
					place: {
						function: index,
						at: Function,
						source: Unknown,
						inlined: Direct,
					},
					act: Sinking({ offset, outcome: Applied(Sunk) }),
					saved: moved,
					budget: NoBudget,
					count: Uncounted,
				},
			)
			$remarks = $remarks.concat(sink_remarks)
		}
	}
	{ statements: $statements, remarks: $remarks }
}

## Who names each label the program's statements name, before the
## post-passes (FrameValues' `outside`): one function only (`Only`), or more
## than one, or the start or the tail (`Shared`). Found once a compile, by
## one walk of each function's statements and of the others' (the start's
## and the tail's); the runtime's names are found once, when js-x86 is built
## (`RuntimeCode.named`), and are read beside it, never joined into it.
NamedOutside : Dict(Str, [Only(U64), Shared])

## `NamedOutside` of the functions' statements and the others'.
named_outside : {
	functions : List({ index : U64, statements : List(Assembly.Statement) }),
	others : List(Assembly.Statement),
} -> NamedOutside
named_outside = |{ functions, others }| {
	var $named = Dict.empty()
	for { index, statements } in functions {
		for label in Assembly.named_labels(statements) {
			naming = match $named.get(label) {
				Ok(Only(owner)) if owner == index => Only(owner)
				Ok(_) => Shared
				Err(_) => Only(index)
			}
			$named = $named.insert(label, naming)
		}
	}
	for label in Assembly.named_labels(others) {
		$named = $named.insert(label, Shared)
	}
	$named
}

## Whether a label the function of `index` marks is named from outside it:
## by another function, the start, the tail or the runtime. A label only the
## function itself names (its `start`, which only its value entry's `jmp`
## names, its value entry's `got` and `missing`) is not.
is_outside : NamedOutside, { index : U64, label : Str } -> Bool
is_outside = |named, { index, label }|
	match named.get(label) {
		Ok(Only(owner)) => owner != index
		Ok(Shared) => True
		Err(_) => RuntimeCode.named.contains(label)
	}

## A label named only by its own function is not named from outside it; one
## named by another function, by the start or the tail, or by the runtime
## is.
expect {
	functions = [
		{
			index: 0,
			statements: [
				Assembly.Statement.JmpTo("code_0_start"),
				Mark("code_0_start"),
				CallTo("code_1"),
				Instruction(Ret),
			],
		},
		{
			index: 1,
			statements: [
				Assembly.Statement.Mark("code_1"),
				JmpTo("code_1_3"),
				Mark("code_1_3"),
				CallTo("code_1"),
				Instruction(Ret),
			],
		},
	]
	named = named_outside({ functions, others: [Assembly.Statement.CallTo("code_0")] })
	runtime_label = RuntimeCode.named.to_list().first() ?? crash "the runtime names a label"
	!is_outside(named, { index: 0, label: "code_0_start" })
		and !is_outside(named, { index: 1, label: "code_1_3" })
		and is_outside(named, { index: 1, label: "code_1" })
		and is_outside(named, { index: 0, label: "code_0" })
		and is_outside(named, { index: 0, label: runtime_label })
		and !is_outside(named, { index: 0, label: "code_0_9" })
}

## The facts a loop keeps hoisted (LoopInvariants) of the array `down`
## places below the stack's top, when the walk knows that place holds an
## array.
hoisted_receiver : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	down : U64,
} -> Try(LoweringBasics.HoistedArray, [NotHoisted])
hoisted_receiver = |site, { state, down }|
	if LoopInvariants.is_array_kind(LoweringBasics.kind_below(state, down)) {
		LoweringBasics.hoisted_below(site, { depth: state.stack_kinds.len(), down })
	} else {
		Err(NotHoisted)
	}

## The places of a versioned loop's generic copy: each fast place's twin,
## where its side exits go, past anything placed before its head.
generic_places : LoweringBasics.Versions -> List(U64)
generic_places = |versions| versions.fast.to_list().map(|(_, fast)| fast.generic)

## A versioned loop's guard or exit at the site (`Versioning`), lowered, or
## `Unversioned` for any other instruction.
versioned_items : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	demoted : List(U64),
	pending : Dict(U64, LoweringBasics.State),
} -> Try(LoweringBasics.Lowered, [Unversioned])
versioned_items = |site, { instruction, state, demoted, pending }| {
	versions = site.context.versions
	match versions.guards.get(site.at) {
		Ok(guard) => Ok(guard_items(site, { state, guard, demoted }))
		Err(_) =>
			match (versions.exits.get(site.at), instruction) {
				(Ok(exit), Jump(skip)) => {
					target = LoweringBasics.forward(site, skip)
					Ok(
						exit_items(
							site,
							{
								state,
								exit,
								demoted,
								target,
								waiting: pending.get(target),
							},
						),
					)
				}
				(Ok(_), _) => crash "Lowering.versioned_items: an exit is a jump"
				(Err(_), _) => Err(Unversioned)
			}
	}
}

## A versioned loop's guard: each slot `checked` that holds a value or a
## number tested for a whole number of 32 bits (`int32_tested_items`) and
## its fast slot given the `Integer`, the rest copied as they are, then the
## jump to the fast copy; a test that fails falls to the generic copy,
## whose slots the guard left as they were. A fast slot the walk demoted
## takes its slot's value as it is, untested.
guard_items : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	guard : LoweringBasics.Guard,
	demoted : List(U64),
} -> LoweringBasics.Lowered
guard_items = |site, { state, guard, demoted }| {
	failed = LoweringBasics.place_label(site.context, guard.generic)
	held = |slot| state.slots.get(slot) ?? crash "Lowering.guard_items: a slot of the frame"
	typed_at = |slot| LoweringBasics.integer_slot_range(site.context, slot)
	# A slot's value copied into its fast slot as `slot_copy_made` says: as it
	# is, but an `Integer` into a fast slot the walk demoted made a double,
	# and into an integer slot's twin made what that slot holds; and the fast
	# slot's kind after.
	copied = |{ from, to, kind }| {
		(made, fast_kind) = slot_copy_made({
			typed: typed_at(to),
			kind,
			doubled: demoted.contains(to),
		})
		{
			copy: {
				from: LoweringBasics.slot_place(from),
				to: LoweringBasics.slot_place(to),
				made,
			},
			kind: fast_kind,
		}
	}
	var $items = []
	var $slots = state.slots
	for { from, to } in guard.checked {
		kind = held(from)
		tested = match kind {
			Ready(Value) | Ready(Number) => !demoted.contains(to)
			_ => False
		}
		if tested {
			$items = $items.concat(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						GuardTested({
							from: LoweringBasics.slot_place(from),
							to: LoweringBasics.slot_place(to),
							failed,
						}),
					),
				),
			)
			$slots = $slots.set(
				to,
				Ready(LoweringBasics.int32_integer),
			) ?? crash "Lowering.guard_items: a fast slot"
		} else {
			copy = copied({ from, to, kind })
			$items = $items.concat(
				LoweringBasics.site_items(site, |_| Lowering.lowering_items(SlotCopied(copy.copy))),
			)
			$slots = $slots.set(to, copy.kind) ?? crash "Lowering.guard_items: a fast slot"
		}
	}
	for { from, to } in guard.arrays {
		kind = held(from)
		tagged = match kind {
			Ready(Value) => Ok(TagTested)
			Ready(Array(Boxed)) => Ok(TagKnown)
			_ => Err(Untested)
		}
		match tagged {
			Ok(tag) => {
				$items = $items.concat(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							GuardArrayTested({
								from: LoweringBasics.slot_place(from),
								tag,
								failed,
								to: LoweringBasics.slot_place(to),
							}),
						),
					),
				)
				$slots = $slots.set(
					to,
					Ready(Int32Items),
				) ?? crash "Lowering.guard_items: a fast slot"
			}
			Err(Untested) => {
				copy = copied({ from, to, kind })
				$items = $items.concat(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(SlotCopied(copy.copy)),
					),
				)
				$slots = $slots.set(to, copy.kind) ?? crash "Lowering.guard_items: a fast slot"
			}
		}
	}
	for { from, to } in guard.copied {
		copy = copied({ from, to, kind: held(from) })
		$items = $items.concat(
			LoweringBasics.site_items(site, |_| Lowering.lowering_items(SlotCopied(copy.copy))),
		)
		$slots = $slots.set(to, copy.kind) ?? crash "Lowering.guard_items: a fast slot"
	}
	# Each test and copy above asked for its own code, so an analysis walk's
	# `$items` is empty.
	{
		statements: $items,
		falls: Falls({ ..state, slots: $slots }),
		branch: Branch({ target: guard.generic, state }),
		result: GivesNothing,
	}
}

## The value at `from` tested for an array whose header says Int32, its
## bits left in `rax`; a jump to `failed` when it isn't one. `tagged` says
## whether its tag is tested (`TagTested`, a `Value`'s) or known
## (`TagKnown`, an `Array`'s). They change `rax`, `rcx` and `rdi`.
int32_array_tested_items : {
	from : X86.Mem,
	tagged : [TagTested, TagKnown],
	failed : Str,
} -> List(Assembly.Statement)
int32_array_tested_items = |{ from, tagged, failed }| {
	[Emit.load(Rax, from)]
		.concat(
			match tagged {
				TagTested => [
					Emit.mov(Rcx, Rax),
					Emit.shr(Rcx, Boxing.tag_shift),
					Emit.cmp_imm(Rcx, Boxing.array_tag),
					Emit.jcc(Ne, failed),
				]
				TagKnown => []
			},
		)
		.concat(int32_kind_tested_items(failed))
}

## The array whose bits are in `rax` tested for a header that says Int32,
## a jump to `failed` when it doesn't. They change `rcx` and `rdi`.
int32_kind_tested_items : Str -> List(Assembly.Statement)
int32_kind_tested_items = |failed|
	[Emit.mov(Rdi, Rax)]
		.concat(RuntimeBuilders.unboxed_items(Rdi))
		.concat([
			Emit.byte_load(Rcx, HeapElementKinds.element_kind_place),
			Emit.cmp_imm(Rcx, HeapElementKinds.element_code(Int32)),
			Emit.jcc(Ne, failed),
		])

## What a side exit of a versioned loop's fast copy leaves to: the label of
## its code, out of line; the stack's places whose `Integer`s it makes
## doubles and the fast slots it copies back to their own
## (`exit_copies`), which its code is written from (`side_exit_statements`);
## and the generic copy's place it jumps to, with the state it carries there.
SideExit : {
	label : Str,
	converted : List(X86.Mem),
	copies : List(PlaceCopy),
	target : U64,
	sent : LoweringBasics.State,
}

## A value at `from` copied to `to` as `made` says: as it is (`Moved`), its
## `Integer` made a double (`Doubled`), or a number made the integer an
## integer slot holds (`Truncated`). A side exit's copies are each a fast
## slot's back to its own.
PlaceCopy : {
	from : X86.Mem,
	to : X86.Mem,
	made : [Moved, Doubled, Truncated],
}

## The side exit from the instruction at the site to the generic copy's
## `target`, with the kinds `state` (`SideExit`).
side_exit : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	fast : LoweringBasics.Fast,
	target : U64,
	piece : Str,
} -> SideExit
side_exit = |site, { state, fast, target, piece }| {
	label = LoweringBasics.inner_label(site, piece)
	stacked = integers_met_state(site.code, { state, kept: [] })
	copied = exit_copies(site, { state: stacked.state, copies: fast.copies, generic_integers: [] })
	{
		label,
		converted: stacked.converted,
		copies: copied.copies,
		target,
		sent: arrays_retyped(copied.state),
	}
}

## A side exit's code, out of line (`SideExit`): its label, each `Integer`
## on the stack made a double, the fast slots copied back, and the jump to
## the generic copy.
side_exit_statements : ExitCode -> List(Assembly.Statement)
side_exit_statements = |exit|
	[Mark(exit.label)]
		.concat(integers_converted_items(exit.converted))
		.concat(exit_copies_items(exit.copies))
		.append(JmpTo(exit.target))

## What a side exit's code is written from (`side_exit_statements`), as
## plain data: its label, the stack's places whose `Integer`s it makes
## doubles, the fast slots it copies back, and the label of the generic
## copy's place it jumps to.
ExitCode : {
	label : Str,
	converted : List(X86.Mem),
	copies : List(PlaceCopy),
	target : Str,
}

## A side exit's `ExitCode`.
exit_code : LoweringBasics.Site, SideExit -> ExitCode
exit_code = |site, exit| {
	label: exit.label,
	converted: exit.converted,
	copies: exit.copies,
	target: LoweringBasics.place_label(site.context, exit.target),
}

## The fast slots copied back to their own (`copies`), each `Integer` made a
## double unless its own slot is among `generic_integers`, and each
## `Int32Items` an array: the copies' places (`exit_copies_items` writes
## their code) and the state after. A copy into an integer slot (the
## context's `integer_slots`) is made the kind that slot holds, as a store
## into it is (`LoweringBasics.integer_stored`): an `Integer` moved, a number
## made its integer (x86/INTEGERS.md, §4). Its twin is an integer slot too,
## so it holds an `Integer` already; the truncation is written all the same,
## so no copy depends on that.
exit_copies : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	copies : List(LoweringBasics.SlotCopy),
	generic_integers : List(U64),
} -> { copies : List(PlaceCopy), state : LoweringBasics.State }
exit_copies = |site, { state, copies, generic_integers }| {
	var $made = []
	var $slots = state.slots
	for { from, to } in copies {
		kind = state.slots.get(from) ?? crash "Lowering.exit_copies: a fast slot"
		(made, held) = slot_copy_made({
			typed: LoweringBasics.integer_slot_range(site.context, to),
			kind,
			doubled: !generic_integers.contains(to),
		})
		$made = $made.append({
			from: LoweringBasics.slot_place(from),
			to: LoweringBasics.slot_place(to),
			made,
		})
		$slots = $slots.set(to, held) ?? crash "Lowering.exit_copies: a slot"
	}
	{ copies: $made, state: arrays_retyped({ ..state, slots: $slots }) }
}

## How a slot's value of `kind` is copied into another slot, and the kind
## that slot holds after: into an integer slot of the type's range
## (`typed`), made what a store into it makes (`LoweringBasics.integer_stored`):
## an `Integer` moved, a number made its integer (`Truncated`); into any
## other, an `Integer` made a double where `doubled` says, the rest moved.
slot_copy_made : {
	typed : Try(IntegerSlots.TypeRange, [Plain]),
	kind : LoweringBasics.Slot,
	doubled : Bool,
} -> ([Moved, Doubled, Truncated], LoweringBasics.Slot)
slot_copy_made = |{ typed, kind, doubled }|
	match (typed, kind) {
		(Ok(range), Ready(given)) =>
			if LoweringBasics.is_integer(given) {
				(Moved, Ready(LoweringBasics.integer_stored(given, range)))
			} else if LoweringBasics.holds_double_bits(given) {
				(Truncated, Ready(Integer(range)))
			} else {
				(Moved, kind)
			}
		(_, Ready(Integer(_))) if doubled => (Doubled, Ready(Number))
		_ => (Moved, kind)
	}

## The code of one slot's copy into another, made as `slot_copy_made` says.
slot_copy_items : {
	from : X86.Mem,
	to : X86.Mem,
	made : [Moved, Doubled, Truncated],
} -> List(Assembly.Statement)
slot_copy_items = |{ from, to, made }|
	match made {
		Doubled => [
			Emit.load(Rax, from),
			Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
			Instruction(MovsdStore({ to, from: Xmm0 })),
		]
		Truncated => LoweringBasics.truncated_items({ from, to })
		Moved => LoweringBasics.copy_items({ from, to })
	}

## The code of a side exit's or a loop exit's copies (`exit_copies`).
exit_copies_items : List(PlaceCopy) -> List(Assembly.Statement)
exit_copies_items = |copies| {
	var $items = []
	for copy in copies {
		$items = $items.concat(slot_copy_items(copy))
	}
	$items
}

## A state with each `Int32Items` an array: past a fast copy, or where its
## facts may not hold. The bits are the same, so no code is needed.
arrays_retyped : LoweringBasics.State -> LoweringBasics.State
arrays_retyped = |state| {
	retyped = |kind|
		if kind == Int32Items {
			Array(Boxed)
		} else {
			kind
		}
	{
		slots: state.slots.map(
			|held|
				match held {
					Ready(Int32Items) => Ready(Array(Boxed))
					_ => held
				},
		),
		stack_kinds: state.stack_kinds.map(retyped),
	}
}

## A state with the top `count` places that hold `Int32Items` arrays.
top_arrays_retyped : LoweringBasics.State, U64 -> LoweringBasics.State
top_arrays_retyped = |state, count| {
	depth = state.stack_kinds.len()
	kept = depth - U64.min(count, depth)
	{
		..state,
		stack_kinds: state.stack_kinds.map_with_index(
			|kind, place|
				if place >= kept and kind == Int32Items {
					Array(Boxed)
				} else {
					kind
				},
		),
	}
}

## In js-x86's `guardsflip` mode (LoweringBasics.Versions' `flip`), the
## count of side exits' tests made one more, and a jump to `exit` at every
## eighth; nothing otherwise. They change `rax`.
flip_items : Flip, Str -> List(Assembly.Statement)
flip_items = |flip, exit|
	match flip {
		Flipped => [
			Emit.load(Rax, HeapState.spare_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(HeapState.spare_place, Rax),
			Emit.bit_and_imm(Rax, 7),
			Emit.jcc(E, exit),
		]
		Steady => []
	}

## Whether a fast copy's side exits are also taken at every eighth of their
## tests (`Flipped`, js-x86's `guardsflip` mode, LoweringBasics.Versions'
## `flip`), or only when a test fails (`Steady`).
Flip : [Flipped, Steady]

## The site's `Flip`.
flip_of : LoweringBasics.Site -> Flip
flip_of = |site|
	if site.context.versions.flip {
		Flipped
	} else {
		Steady
	}

## Before an instruction of a versioned loop's fast copy: the stack's
## `Int32Items` it doesn't take made arrays (`int32_items_taken`); and a
## store into a slot the fast copy keeps as one (`fast.arrays`) of a value
## not known to be one tested for an array whose header says Int32, the
## stored value then one, and a side exit to the generic copy's same
## instruction when it isn't.
fast_before : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	fast : LoweringBasics.Fast,
} -> FastBefore
fast_before = |site, { instruction, state, fast }| {
	taken = match int32_items_taken(instruction) {
		Top(count) => top_arrays_retyped(state, count)
		Every => top_arrays_retyped(state, state.stack_kinds.len())
	}
	stored = match instruction {
		StoreLocal(slot) | SetLocal(slot) if fast.arrays.contains(slot) => Ok(slot)
		_ => Err(NoSlot)
	}
	top_kind =
		if taken.stack_kinds.is_empty() {
			Undefined
		} else {
			LoweringBasics.kind_below(taken, 0)
		}
	tagged = match (stored, top_kind) {
		(Ok(_), Value) => Ok(TagTested)
		(Ok(_), Array(Boxed)) => Ok(TagKnown)
		_ => Err(Untested)
	}
	match tagged {
		Ok(tag) => {
			exit = side_exit(
				site,
				{
					state: taken,
					fast,
					target: fast.generic,
					piece: "store_exit",
				},
			)
			top = LoweringBasics.stack_place(site.code, taken.stack_kinds.len() - 1)
			{
				test: Tested({ top, tagged: tag, exit }),
				state: LoweringBasics.with_top(LoweringBasics.without_top(taken, 1), Int32Items),
			}
		}
		Err(Untested) => { test: Untested, state: taken }
	}
}

## The state transfer of `fast_before`: the state after, and the store it
## tests (`Tested`): the place of the value stored, whether its tag is
## tested (`TagTested`) or known (`TagKnown`), and the side exit taken
## when it isn't an Int32 array.
FastBefore : {
	test : [
		Tested(
			{
				top : X86.Mem,
				tagged : [TagTested, TagKnown],
				exit : SideExit,
			},
		),
		Untested,
	],
	state : LoweringBasics.State,
}

## How many of the stack's places on top an instruction takes that may hold
## an `Int32Items` it can't take as one (`Top`), or whether it may take any
## of them (`Every`). A load or a push takes none; a store takes its value
## into the slot as it is; an item read or write takes its receiver as one
## and its index (and value) as values.
int32_items_taken : Bytecode.Op -> [Top(U64), Every]
int32_items_taken = |instruction|
	match instruction {
		LoadLocal(_) | PushNumber(_) | PushText(_) | PushBoolean(_) => Top(0)
		PushNull | PushUndefined | LoadBoxed(_) | PeekBoxed(_) | LoadBuiltin(_) => Top(0)
		StoreLocal(_) | SetLocal(_) | UpdateLocal(_) | Pop | Duplicate => Top(0)
		Jump(_) | Loop(_) => Top(0)
		GetIndex(_) => Top(1)
		SetIndex(_) | Binary(_, _) | JumpIfSame(_) => Top(2)
		Unary(_, _) | GetProperty(_, _) | MethodLookup(_, _) | JumpIfFalse(_) => Top(1)
		SkipIfFalsy(_) | SkipIfTruthy(_) | SkipIfDefined(_) | SkipIfNotUndefined(_) => Top(1)
		ShortIfNullish(_) => Top(1)
		_ => Every
	}

## After an instruction of a versioned loop's fast copy: the side exit
## `fast_before` made, out of line; and after one that may lower an array's
## element kind (`keeps_element_kinds`), each slot that holds `Int32Items`
## tested again, a side exit to the generic copy's next instruction when
## one's header no longer says Int32. An instruction that both branches and
## needs a side exit is refused, which drops the versioned program.
fast_after : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	before : LoweringBasics.State,
	lowered : LoweringBasics.Lowered,
	fast : LoweringBasics.Fast,
	exit : [Exits(SideExit), NoExit],
} -> Try(LoweringBasics.Lowered, [Refused(Str)])
fast_after = |site, { instruction, before, lowered, fast, exit }| {
	tested = match lowered.falls {
		Falls(next) if !keeps_element_kinds(instruction, before) =>
			next.slots
				.map_with_index(|held, slot| (held, slot))
				.keep_if(|(held, _)| held == Ready(Int32Items))
				.map(|(_, slot)| slot)
		_ => []
	}
	after = match (lowered.falls, tested.is_empty()) {
		(Falls(next), False) => {
			made = side_exit(
				site,
				{
					state: next,
					fast,
					target: fast.generic + 1,
					piece: "kinds_exit",
				},
			)
			Ok({ slots: tested.map(LoweringBasics.slot_place), made })
		}
		_ => Err(NoExit)
	}
	exits = match (exit, after) {
		(Exits(stored), Ok(made_after)) => [stored, made_after.made]
		(Exits(stored), Err(_)) => [stored]
		(NoExit, Ok(made_after)) => [made_after.made]
		(NoExit, Err(_)) => []
	}
	if exits.is_empty() {
		return Ok(lowered)
	}
	if exits.len() > 1 or lowered.branch != NoBranch {
		return LoweringBasics.refusal(site, "a side exit beside another way out")
	}
	made_exit = exits.first() ?? crash "Lowering.fast_after: an exit"
	retested = match after {
		Ok({ slots, made }) => Retested({ label: made.label, slots })
		Err(_) => Untested
	}
	# The instruction's own code asked for itself, so an analysis walk's is
	# empty (`code_walk` holds it so).
	Ok({
		..lowered,
		statements: lowered.statements.concat(
			LoweringBasics.site_items(
				site,
				|_| Lowering.lowering_items(
					FastExited({
						retested,
						flip: flip_of(site),
						done: LoweringBasics.inner_label(site, "fast_done"),
						exit: exit_code(site, made_exit),
					}),
				),
			),
		),
		branch: Branch({ target: made_exit.target, state: made_exit.sent }),
	})
}

## Whether an instruction can't lower any array's element kind, so a fast
## copy's `Int32Items` hold past it: a load, a push, a store or step of a
## slot, an operator (none runs the program's code), a read of an item or a
## property, a jump, a write of an item of an `Int32Items` array, which
## exits before it would lower the kind, and a call of `Math`'s or of
## console.log. Any other call or method, or any other write (through
## another name for a guarded array, perhaps), may.
keeps_element_kinds : Bytecode.Op, LoweringBasics.State -> Bool
keeps_element_kinds = |instruction, before|
	match instruction {
		SetIndex(_) =>
			before.stack_kinds.len() >= 3 and LoweringBasics.kind_below(before, 2) == Int32Items
		# `Math`'s functions and console.log only read what they are given.
		CallMethod(
			{ name: _, site: { count, written: _, at: _ } },
		) if before.stack_kinds.len() > count =>
			match LoweringBasics.kind_below(before, count) {
				StaticMethod({ owner: "Math", name: _ }) | Log => True
				_ => False
			}
		LoadLocal(_) | PushNumber(_) | PushText(_) | PushBoolean(_) => True
		PushNull | PushUndefined | LoadBoxed(_) | PeekBoxed(_) | LoadBuiltin(_) => True
		StoreLocal(_) | SetLocal(_) | UpdateLocal(_) | Pop | Duplicate => True
		Binary(_, _) | Unary(_, _) | GetIndex(_) | GetProperty(_, _) | MethodLookup(_, _) => True
		Jump(_) | Loop(_) | JumpIfFalse(_) | JumpIfSame(_) | ShortIfNullish(_) => True
		SkipIfFalsy(_) | SkipIfTruthy(_) | SkipIfDefined(_) | SkipIfNotUndefined(_) => True
		_ => False
	}

## The value or number at `from` tested for a whole number of 32 bits, not
## -0, and stored at `to` as the integer it is; a jump to `failed` when it
## isn't one. The double made back from its 32-bit integer has its bits only
## then: a value that is no number is a NaN to `cvttsd2si`, which gives
## 0x80000000, and -0 comes back as 0.
int32_tested_items : {
	from : X86.Mem,
	to : X86.Mem,
	failed : Str,
} -> List(Assembly.Statement)
int32_tested_items = |{ from, to, failed }| [
	Emit.load(Rax, from),
	Emit.to_xmm(Xmm0, Rax),
	Instruction(Cvttsd2si32({ to: Rcx, from: Xmm0 })),
	Instruction(Cvtsi2sd32({ to: Xmm1, from: Rcx })),
	Instruction(MovqFromXmm({ to: Rdx, from: Xmm1 })),
	Emit.cmp(Rdx, Rax),
	Emit.jcc(Ne, failed),
	Instruction(Movsxd({ to: Rcx, from: Rcx })),
	Emit.store(to, Rcx),
]

## A versioned loop's exit: each slot the loop writes that is live where it
## leaves to copied back from its fast slot, then the jump there. An
## `Integer` stays one where the generic copy's way there (`waiting`) holds
## an `Integer` in that slot; anywhere else it is made a double, so the two
## ways' kinds meet with no slot demoted. Each slot it writes that is dead
## there keeps its old value and is held `Unsure`, so its old kind meets the
## generic copy's with no clash, and a read the liveness missed is refused.
exit_items : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	exit : LoweringBasics.Exit,
	demoted : List(U64),
	target : U64,
	waiting : Try(LoweringBasics.State, _),
} -> LoweringBasics.Lowered
exit_items = |site, { state, exit, demoted, target, waiting }| {
	copies = exit.copies
	generic_integers = match waiting {
		Ok(other) =>
			copies
				.map(|{ from: _, to }| to)
				.keep_if(
					|to|
						match other.slots.get(to) {
							Ok(Ready(Integer(_))) => !demoted.contains(to)
							_ => False
						},
				)
		Err(_) => []
	}
	copied = exit_copies(site, { state, copies, generic_integers })
	var $slots = copied.state.slots
	for slot in exit.dead_slots {
		$slots = $slots.set(slot, Unsure) ?? crash "Lowering.exit_items: a slot"
	}
	{
		statements: LoweringBasics.site_items(
			site,
			|_| Lowering.lowering_items(
				LoopExited({
					copies: copied.copies,
					target: LoweringBasics.place_label(site.context, target),
				}),
			),
		),
		falls: Ends,
		branch: Branch({ target, state: { ..copied.state, slots: $slots } }),
		result: GivesNothing,
	}
}

## Whether an instruction may call a function of the program.
calls_code : Bytecode.Op -> Bool
calls_code = |instruction|
	match instruction {
		Call(_) | CallSpread(_) | CallIndexed(_) | Construct(_) => True
		CallMethod(_) | CallMethodSpread(_) => True
		_ => False
	}

## The places a `Loop` of the code goes back to.
loop_targets : Bytecode.Code -> List(U64)
loop_targets = |code| {
	var $out = []
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		match instruction {
			Loop(back) => {
				$out = $out.append(at + 1 - back)
			}
			_ => {}
		}
	}
	$out
}

## An ordering of two values that may be numbers and the `JumpIfFalse` after
## it, lowered as one (`OperatorLowering.ordered_jump_items`), when no other
## way reaches the `JumpIfFalse` (`joined` says whether one does): then the
## walk passes the `JumpIfFalse` by.
##
## **A SELECT OF TWO KNOWN NUMBERS HAS NO JUMP.** An ordering of two known
## numbers that a conditional of two arms follows (`JumpIfFalse(2)`, one
## arm, `Jump(1)`, the other), each arm a number literal or a variable of
## the frame holding a known number, with no other way reaching any of the
## five places from the `JumpIfFalse` to the instruction after the second
## arm (`joined_at` says whether one does), is lowered as one
## (`OperatorLowering.selected_items`): both arms loaded, the `ucomisd`, and
## a `cmov` that keeps the first arm's bits when the ordering holds. The
## walk passes the four instructions after the ordering by, and the
## conditional's value is a known number. `c ? 1 : 0` is such a select.
##
## **A `&&` THAT AN `if` TESTS JUMPS ONCE.** `if (a && b)` compiles to
## `a`, a `SkipIfFalsy` that keeps a falsy `a` as the `&&`'s value and
## skips to the `JumpIfFalse` after `b`, which then drops it and jumps. Each
## code is lowered with every `SkipIfFalsy` whose skip comes to a
## `JumpIfFalse` (through any other `SkipIfFalsy`, as `a && b && c` does)
## made a `JumpIfFalse` to that one's target (SkipThreading.roc): the same
## value dropped, the same place reached. The `JumpIfFalse` after `b` is
## then reached by `b` alone, so a test before each jump is fused with it.
## x86/tests/equal-jumps.kava holds `&&`s of one, two and three tests to node.
##
## An ordering, a `===` or a `!==` of two `Integer`s and its `JumpIfFalse`
## are a `cmp` and a jump (`OperatorLowering.integer_jump_items`); with no
## such jump, a `cmp` and a `setcc` (`OperatorLowering.integer_compared_items`).
##
## **AN EQUALITY OF TWO KNOWN NUMBERS AND ITS `JumpIfFalse` ARE ONE.** A
## `===` or `!==` of two known numbers that a `JumpIfFalse` follows, with no
## other way reaching the `JumpIfFalse`, is lowered as one
## (`OperatorLowering.equal_jump_items`): a `ucomisd` and the jumps on its
## flags, with no boolean made and tested. So is one where either side is a
## `Value`: each `Value` tested for a number in line, the `ucomisd` when
## both are, and `runtime_strict_equal`'s answer tested when either isn't.
## x86/tests/equal-jumps.kava and equal-values.kava hold both operators, NaNs,
## -0, strings, objects and a near miss (a `JumpIfFalse` that another way
## reaches) to node.
##
## **`Math.floor(a / b)` OF TWO `Integer`S IS ONE INTEGER DIVISION.** A `/`
## of two `Integer`s that a call of `Math.floor` of one argument follows,
## with no other way reaching the call and the divisor at least 1
## (`integer_binary`), is lowered with the call as one
## (`OperatorLowering.integer_floor_items`): its floored quotient, an
## `Integer`, in the place of `Math`, and the walk passes the call by.
fused_jump : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	joined : Bool,
	joined_at : U64 -> Bool,
	state : LoweringBasics.State,
	checked : IndexLowering.Checked,
} -> [Fused({ done : LoweringBasics.Lowered, through : U64 }), Unfused]
fused_jump = |site, { instruction, joined, joined_at, state, checked }| {
	origins = checked.origins
	# Whether another way reaches any of the five places after the instruction.
	ahead = [1, 2, 3, 4, 5].any(|step| joined_at(site.at + step))
	following = |step| site.code.ops.get(site.at + step)
	# An item read of a `boolean[]` laid out as bytes.
	reads_bytes =
		state.stack_kinds.len() >= 2 and LoweringBasics.kind_below(state, 1) == Array(Bytes)
	match (instruction, following(1)) {
		# A `boolean[]`'s byte tested where it lies (IndexLowering's
		# `byte_test_items`); its slow way is the read's own, kava's trap.
		(GetIndex(_), Ok(JumpIfFalse(skip))) if !joined and reads_bytes => {
			target = site.at + 2 + skip
			depth = state.stack_kinds.len()
			access = item_access(state, { checked, instruction })
			statements = LoweringBasics.site_items(
				site,
				|_| Lowering.lowering_items(
					ByteTested({
						access,
						receiver: LoweringBasics.stack_place(site.code, depth - 2),
						index: LoweringBasics.stack_place(site.code, depth - 1),
						hoisted: hoisted_receiver(site, { state, down: 1 }),
						trap: TypedLowering.read_throw(site, { instruction, state }),
						target: LoweringBasics.place_label(site.context, target),
						way: LoweringBasics.slow_way(site, ""),
					}),
				),
			)
			# The read and the test take both places, on either way.
			after = LoweringBasics.without_top(state, 2)
			done = {
				statements,
				falls: Falls(after),
				branch: Branch({ target, state: after }),
				result: GivesNothing,
			}
			Fused({ done, through: 1 })
		}
		(
			Binary(operator, _),
			Ok(JumpIfFalse(skip)),
		) if !joined and is_integer_test(operator) and integers_on_top(state) =>
			match integer_select(site, { joined_at, state }) {
				Ok({ held, otherwise, kind, through }) => {
					done = OperatorLowering.integer_selected_items(
						site,
						{ state, operator, held, otherwise, kind },
					)
					Fused({ done, through })
				}
				_ => {
					jumped = { state, operator, skip, origins }
					done = OperatorLowering.integer_jump_items(site, jumped)
					Fused({ done, through: 1 })
				}
			}
		(Binary(operator, _), Ok(JumpIfFalse(skip))) if !joined and is_ordering(operator) => {
			kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
			arms = match (
				following(2),
				following(3),
				following(4),
			) {
				(
					Ok(chosen),
					Ok(Jump(1)),
					Ok(other),
				) if skip == 2 and !ahead and kinds == (Number, Number) =>
					match (
						number_arm(site, { arm: chosen, state }),
						number_arm(site, { arm: other, state }),
					) {
						(Ok(held), Ok(otherwise)) => Ok({ held, otherwise })
						_ => Err(NoSelect)
					}
				_ => Err(NoSelect)
			}
			match arms {
				Ok({ held, otherwise }) => {
					done = OperatorLowering.selected_items(
						site,
						{ state, operator, held, otherwise },
					)
					Fused({ done, through: 4 })
				}
				Err(NoSelect) =>
					if LoweringBasics.are_numeric(kinds) {
						done = OperatorLowering.ordered_jump_items(site, { state, operator, skip })
						Fused({ done, through: 1 })
					} else {
						Unfused
					}
			}
		}
		(Binary(Divide, _), Ok(CallMethod(_))) if !joined and integers_on_top(state) => {
			floored = integer_binary(
				site,
				{
					operator: Divide,
					left: LoweringBasics.kind_below(state, 1),
					right: LoweringBasics.kind_below(state, 0),
					callee: kind_under(state, 2),
					step: 1,
					joined,
				},
			)
			match floored {
				Ok(kind) => {
					done = OperatorLowering.integer_floor_items(site, { state, kind })
					Fused({ done, through: 1 })
				}
				Err(NotInteger) => Unfused
			}
		}
		(Binary(operator, _), Ok(JumpIfFalse(skip))) if !joined and is_equality(operator) =>
			if
				is_number_or_value(LoweringBasics.kind_below(state, 1))
					and is_number_or_value(LoweringBasics.kind_below(state, 0))
					{
						done = OperatorLowering.equal_jump_items(site, { state, operator, skip })
						Fused({ done, through: 1 })
					} else {
				Unfused
			}
		_ => Unfused
	}
}

## **AN INTEGER SELECT HAS NO JUMP.** An ordering, `===` or `!==` of two
## `Integer`s at `site`, with no other way reaching it, that a conditional
## of two arms follows (`JumpIfFalse(n)`, one arm, `Jump(m)`, the other),
## each arm one instruction or a negated literal's two and an integer
## (`integer_arm`), with no other way reaching any place from the
## `JumpIfFalse` to the instruction after the second arm (`joined_at`), is
## lowered as one (`OperatorLowering.integer_selected_items`), `through`
## the instructions after `site`: the conditional's value is an `Integer`
## of both arms' ranges, made with no jump, so a branch the values decide
## (fib's carry, `s >= BASE ? 1 : 0`) can't be mispredicted.
## `Err(NoShape)` where the instructions aren't a conditional of such
## short arms (an `if`, or an arm that calls or computes: its branch stays,
## and it gets no remark); `Err(Missed(_))` where they are and the select
## isn't made (`select_remarks`).
integer_select : LoweringBasics.Site,
{
	joined_at : U64 -> Bool,
	state : LoweringBasics.State,
} -> Try(
	{
		held : OperatorLowering.Arm,
		otherwise : OperatorLowering.Arm,
		kind : LoweringBasics.Kind,
		through : U64,
	},
	[NoShape, Missed(Remarks.SelectMissed)],
)
integer_select = |site, { joined_at, state }| {
	instructions = site.code.ops
	# The conditional's shape is IntegerSelect.roc's, js-to-wasm's too.
	shape = match IntegerSelect.conditional_after(instructions, site.at) {
		Ok(found) => found
		Err(NoShape) => return Err(NoShape)
	}
	chosen = shape.held_instructions
	other = shape.otherwise_instructions
	through = shape.through
	for step in 1..=through + 1 {
		if joined_at(site.at + step) {
			return Err(Missed(JoinedInside))
		}
	}
	held_arm = integer_arm(site, { taken: chosen, state })
	other_arm = integer_arm(site, { taken: other, state })
	match (held_arm, other_arm) {
		(Ok(held), Ok(otherwise)) => {
			form = OperatorLowering.integer_select_form(held.arm, otherwise.arm)
			# A `cmov` is made only for an answer stored, set or added into an
			# integer slot: where it goes on as a double, its conversion and the
			# `cmov`'s loads cost more than a branch that predicts well
			# (x86/kernels/select.js), so the branch and its literals stay.
			taken_whole = match instructions.get(site.at + through + 1) {
				Ok(StoreLocal(slot)) | Ok(SetLocal(slot)) | Ok(AppendLocal({ slot, at: _ })) =>
					LoweringBasics.integer_slot_range(site.context, slot).is_ok()
				_ => False
			}
			if form == Cmov and !taken_whole {
				return Err(Missed(DoubleDestination))
			}
			Ok({
				held: held.arm,
				otherwise: otherwise.arm,
				kind: LoweringBasics.integer_hull(held.kind, otherwise.kind),
				through,
			})
		}
		_ => Err(Missed(ArmNotInteger))
	}
}

## The remark of a typed integer's division at `site` (Remarks.roc's
## "DIVISIONS"), in a program with kava's traps and no `try`: one for a `%`
## of two `Integer`s, and for a `divTrunc` or `divFloor` call of two, but a
## `%` that takes a `divTrunc`'s remainder and a `divTrunc` by a constant
## (the magic multiply), which divide by nothing.
division_remarks : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
} -> List(Remarks.Remark)
division_remarks = |site, { instruction, state }| {
	if site.context.traps.is_empty() or site.context.trying {
		return []
	}
	remark = |made| [
		{
			place: {
				function: site.context.index,
				at: Instruction(site.at),
				source: Unknown,
				inlined: Direct,
			},
			act: Division({ outcome: made }),
			saved: 0,
			budget: NoBudget,
			count: Uncounted,
		},
	]
	outcome = match instruction {
		Binary(Remainder, _) => {
			left = LoweringBasics.kind_below(state, 1)
			right = LoweringBasics.kind_below(state, 0)
			shared = TypedLowering.shared_remainder(site, { at: site.at, left, right }).is_ok()
			if shared {
				Err(NoRemark)
			} else {
				remainder_outcome(left, right)
			}
		}
		Call({ count, written: _, at: _ }) if count == 2 =>
			match LoweringBasics.kind_below(state, 2) {
				Conversion({ name, at: _ }) if name == "divTrunc" or name == "divFloor" => {
					left = LoweringBasics.kind_below(state, 1)
					right = LoweringBasics.kind_below(state, 0)
					shared =
						name == "divTrunc"
							and TypedLowering.shared_remainder(
								site,
								{ at: site.at + 4, left, right },
							).is_ok()
					by_constant = MagicDivision.constant_size(right).is_ok()
					if name == "divTrunc" and !shared and by_constant {
						Err(NoRemark)
					} else {
						narrow_outcome(left, right)
					}
				}
				_ => Err(NoRemark)
			}
		_ => Err(NoRemark)
	}
	match outcome {
		Ok(made) => remark(made)
		Err(NoRemark) => []
	}
}

## A division remark's outcome.
DivisionOutcome : Remarks.Outcome(
	Remarks.DivisionApplied,
	Remarks.DivisionDeclined,
	Remarks.DivisionMissed,
)

## The outcome of `%` of two `Integer`s: by a constant (not 1), an `and`
## where the dividend is at least 0 and the divisor a power of two up to
## 2^31 (OperatorLowering's `integer_remainder_items`), else what kept the
## magic multiply; by any other divisor, `narrow_outcome`'s.
remainder_outcome : LoweringBasics.Kind, LoweringBasics.Kind -> Try(DivisionOutcome, [NoRemark])
remainder_outcome = |dividend, divisor|
	match (dividend, MagicDivision.constant_size(divisor)) {
		(Integer(_), Ok(1)) => Err(NoRemark)
		(Integer({ low, high: _ }), Ok(size)) =>
			if low < 0 {
				Ok(Missed(DividendSigned))
			} else if !is_power_way(ConstantDivisor.way_of(size)) {
				Ok(Missed(NotPowerOfTwo))
			} else if !X86.fits_imm32((size - 1).to_i64_wrap()) {
				Ok(Missed(MaskPastImmediate))
			} else {
				Ok(Applied(Mask))
			}
		_ => narrow_outcome(dividend, divisor)
	}

## Whether a constant divisor's way is a power of two's.
is_power_way : ConstantDivisor.DivisorWay -> Bool
is_power_way = |way| match way {
	Power(_) => True
	_ => False
}

## The outcome of a divide of two `Integer`s past kava's zero test: a
## 32-bit `div` where both ranges fit one (TypedLowering's `fits_div32`,
## the divisor's 0 ruled out), else the first range that doesn't. A
## divisor that can only be 0 always traps and gets none.
narrow_outcome : LoweringBasics.Kind, LoweringBasics.Kind -> Try(DivisionOutcome, [NoRemark])
narrow_outcome = |dividend, divisor| {
	most = 4294967295
	match (dividend, divisor) {
		(Integer(_), Integer({ low: 0, high: 0 })) => Err(NoRemark)
		(Integer(one), Integer(other)) =>
			if one.low < 0 {
				Ok(Missed(DividendSigned))
			} else if one.high > most {
				Ok(Missed(DividendPast32Bits))
			} else if other.low < 0 {
				Ok(Missed(DivisorSigned))
			} else if other.high > most {
				Ok(Missed(DivisorPast32Bits))
			} else {
				Ok(Applied(Div32))
			}
		_ => Err(NoRemark)
	}
}

## The remark of an integer select at `site` (Remarks.roc's "SELECTS"): one
## where an ordering, `===` or `!==` of two `Integer`s that no other way
## reaches is followed by a conditional of one-instruction arms, none
## elsewhere.
select_remarks : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	joined : Bool,
	joined_at : U64 -> Bool,
	state : LoweringBasics.State,
} -> List(Remarks.Remark)
select_remarks = |site, { instruction, joined, joined_at, state }| {
	tested = match instruction {
		Binary(operator, _) => is_integer_test(operator) and integers_on_top(state) and !joined
		_ => False
	}
	if !tested {
		return []
	}
	remark = |made, saved| [
		{
			place: {
				function: site.context.index,
				at: Instruction(site.at),
				source: Unknown,
				inlined: Direct,
			},
			act: Select({ outcome: made }),
			saved,
			budget: NoBudget,
			count: Uncounted,
		},
	]
	match integer_select(site, { joined_at, state }) {
		Ok(
			{
				held,
				otherwise,
				kind: _,
				through: _,
			},
		) =>
			match OperatorLowering.integer_select_form(held, otherwise) {
				Flag => remark(Applied(Flag), 2)
				Cmov => remark(Applied(Cmov), 2)
			}
		Err(Missed(why)) => remark(Missed(why), 0)
		Err(NoShape) => []
	}
}

## An integer select's arm (`integer_select`) and its `Integer`: a whole
## number literal within ±2^53 that isn't -0, negated or not (a negated 0
## is -0, so it is none), or a number held for good
## (`KnownFunctions.held_numbers`), as its int64; or a load of a slot of the
## frame (no cell) that holds an `Integer` here, as its place. Nothing else:
## an arm that reads anything else, calls or computes keeps the branch.
integer_arm : LoweringBasics.Site,
{
	taken : List(Bytecode.Op),
	state : LoweringBasics.State,
} -> Try({ arm : OperatorLowering.Arm, kind : LoweringBasics.Kind }, [NoArm])
integer_arm = |site, { taken, state }| {
	literal = |number|
		match LoweringBasics.integer_of_literal(number) {
			Ok(Integer(range)) => Ok({ arm: Bits(range.low), kind: Integer(range) })
			_ => Err(NoArm)
		}
	match taken {
		[PushNumber(number), Unary(Negate, _)] if number != 0.0 => literal(0.0 - number)
		[PushNumber(number)] => literal(number)
		[LoadBoxed({ slot, name: _, at: _ })] =>
			match site.context.numbers.get(slot) {
				Ok(number) => literal(number)
				Err(_) => Err(NoArm)
			}
		[LoadLocal(slot)] =>
			match state.slots.get(slot) {
				Ok(Ready(Integer(range))) if !site.context.cells.contains(slot) =>
					Ok({ arm: Place(LoweringBasics.slot_place(slot)), kind: Integer(range) })
				_ => Err(NoArm)
			}
		_ => Err(NoArm)
	}
}

## Where a select's arm (`fused_jump`) finds its known number: a literal's
## bits, or a variable's slot of the frame that holds a known number and no
## cell.
number_arm : LoweringBasics.Site,
{
	arm : Bytecode.Op,
	state : LoweringBasics.State,
} -> Try(OperatorLowering.Arm, [NoArm])
number_arm = |site, { arm, state }|
	match arm {
		PushNumber(number) => Ok(Bits(number.to_bits().to_i64_wrap()))
		LoadLocal(slot) =>
			if state.slots.get(slot) == Ok(Ready(Number)) and !site.context.cells.contains(slot) {
				Ok(Place(LoweringBasics.slot_place(slot)))
			} else {
				Err(NoArm)
			}
		_ => Err(NoArm)
	}

## Whether a kind is a known number or a `Value`: an equality of two such
## fuses with its jump (`OperatorLowering.equal_jump_items`).
is_number_or_value : LoweringBasics.Kind -> Bool
is_number_or_value = |kind|
	match kind {
		Number | Value => True
		_ => False
	}

## Whether an operator is `===` or `!==`.
is_equality : Ast.BinaryOperator -> Bool
is_equality = |operator|
	match operator {
		StrictEqual | StrictNotEqual => True
		_ => False
	}

## Whether an operator of two `Integer`s fuses with the `JumpIfFalse` after
## it as a `cmp` and a jump (`OperatorLowering.integer_jump_items`): an
## ordering, `===` or `!==`.
is_integer_test : Ast.BinaryOperator -> Bool
is_integer_test = |operator| is_ordering(operator) or is_equality(operator)

## Whether an operator is one of the four orderings.
is_ordering : Ast.BinaryOperator -> Bool
is_ordering = |operator|
	match operator {
		Less | LessOrEqual | Greater | GreaterOrEqual => True
		_ => False
	}

## The kinds of a call's arguments, when the instruction calls a declared
## function with as many arguments as it has parameters, each a value or an
## `Integer`. An `Integer` is the kind its parameter takes once every call
## passes one (x86/README.md, "An integer kind"), whether or not this pass
## passed it as one (`integer_arguments`).
call_kinds : LoweringBasics.Context,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
} -> Try(LoweringBasics.CallKinds, [NoCall])
call_kinds = |context, { instruction, state }|
	match instruction {
		Call({ count, written: _, at: _ }) =>
			match LoweringBasics.kind_below(state, count) {
				Function(made) | Closure(made) => {
					callee = context.program.codes.get(made) ?? crash "Lowering.call_kinds: a code"
					kinds = state.stack_kinds.take_last(count)
					pushed = kinds.all(LoweringBasics.is_argument_kind)
					if callee.arguments == Each(count) and pushed {
						Ok({ code: made, kinds })
					} else {
						Err(NoCall)
					}
				}
				_ => Err(NoCall)
			}
		_ => Err(NoCall)
	}

## A function's entries: `rbp` saved and set, its frame made below it,
## each cell it captures copied from its closure record (`rbx`) to its
## slot, and each parameter copied from where the caller pushed it to its
## slot. A function a value may hold has a second entry before it, for a
## call through the value, which takes as many arguments as `rcx` says: a
## parameter past them is `undefined`, an argument past the parameters
## unread. A function whose parameters have a pattern, a default or a rest
## takes its arguments as a call through a value passes them, by either
## entry, and packs them into an array in its slot. Both go on to make the
## cells of its own variables a closure captures.
##
## A class's method (`Bytecode.Code`'s `form`, `Method`) takes its first
## parameter, `this`, from `rdx` at the entry through a value, and each
## argument the caller pushed in the parameter after its own: every call
## through a value sets `rdx`, to a method call's receiver, or else to
## `undefined` (ClassDesugaring's doc). Its direct entry takes `this` as its
## first argument, as any function's first.
##
## A parameter `entered` lists takes an `Integer` from its calls, which the
## direct entry makes a double in its slot before the cells are made.
entry_items : LoweringBasics.Context,
{
	code : Bytecode.Code,
	frame_bytes : U64,
	entered : List(U64),
} -> List(Assembly.Statement)
entry_items = |context, { code, frame_bytes, entered }| {
	index = context.index
	parameters = parameter_count(code)
	prologue = [
		Instruction(Push(Rbp)),
		Instruction(MovRegReg({ to: Rbp, from: Rsp })),
		Instruction(
			AluImm({
				operation: Sub,
				to: Rsp,
				value: frame_bytes.to_i32_wrap(),
			}),
		),
		Emit.cmp(Rsp, R12),
		Emit.jcc(B, Runtime.stack_overflow),
	]
	argument = |slot| Emit.mem(Rbp, (16 + 8 * slot).to_i64_wrap())
	var $captured = []
	var $cells = []
	for step in code.entry {
		match step {
			# A number held for good is read as the number, so its cell is
			# never copied: a function known before the program runs has no
			# record to copy it from.
			CapturedBox({ slot, capture }) =>
				if context.cells.contains(slot) and !context.numbers.contains(slot) {
					$captured = $captured.concat([
						Emit.load(Rax, Emit.mem(Rbx, (24 + 8 * capture).to_i64_wrap())),
						Emit.store(LoweringBasics.slot_place(slot), Rax),
					])
				}
			FreshBox(slot) =>
				if context.cells.contains(slot) {
					$cells = $cells.concat([
						Emit.imm(Rsi, Boxing.undefined_bits),
						Emit.call(Runtime.new_cell),
						Emit.store(LoweringBasics.slot_place(slot), Rax),
					])
				}
			FilledBox(slot) =>
				if context.cells.contains(slot) {
					$cells = $cells.concat([
						Emit.load(Rsi, LoweringBasics.slot_place(slot)),
						Emit.call(Runtime.new_cell),
						Emit.store(LoweringBasics.slot_place(slot), Rax),
					])
				}
		}
	}
	packed = match code.arguments {
		Packed(slot) => [
			Emit.lea(Rdi, argument(0)),
			Emit.mov(Rsi, Rcx),
			Emit.call(Runtime.pack),
			Emit.store(LoweringBasics.slot_place(slot), Rax),
		]
		Each(_) => []
	}
	received = code.form == Method
	var $direct = packed
	var $counted = match code.arguments {
		Packed(slot) if received => [
			Emit.lea(Rdi, argument(0)),
			Emit.mov(Rsi, Rcx),
			Emit.mov(R8, Rdx),
			Emit.call(Runtime.pack_received),
			Emit.store(LoweringBasics.slot_place(slot), Rax),
		]
		_ => packed
	}
	for slot in 0..<parameters {
		missing = "${LoweringBasics.value_label(index)}_missing_${slot.to_str()}"
		got = "${LoweringBasics.value_label(index)}_got_${slot.to_str()}"
		$direct = $direct.concat([
			Emit.load(Rax, argument(slot)),
			Emit.store(LoweringBasics.slot_place(slot), Rax),
		])
		if entered.contains(slot) {
			place = LoweringBasics.slot_place(slot)
			$direct = $direct.concat(LoweringBasics.integer_converted_items(place))
		}
		# A method's arguments start at its second parameter.
		pushed = if received and slot > 0 {
			slot - 1
		} else {
			slot
		}
		$counted =
			if received and slot == 0 {
				$counted.append(Emit.store(LoweringBasics.slot_place(slot), Rdx))
			} else {
				$counted.concat([
					Emit.cmp_imm(Rcx, pushed.to_i64_wrap()),
					Emit.jcc(Be, missing),
					Emit.load(Rax, argument(pushed)),
					Emit.jmp(got),
					Emit.mark(missing),
					Emit.imm(Rax, Boxing.undefined_bits),
					Emit.mark(got),
					Emit.store(LoweringBasics.slot_place(slot), Rax),
				])
			}
	}
	# Each owned parameter copied into a buffer of its own (OwnedLowering).
	cells_and_owned = $cells.concat(
		OwnedLowering.entry_items(context.owned, { parameters, entered }),
	)
	through_value =
		if context.escaped_codes.contains(index) {
			[Mark(LoweringBasics.value_label(index))]
				.concat(prologue)
				.concat($captured)
				.concat($counted)
				.append(Emit.jmp(LoweringBasics.start_label(index)))
		} else {
			[]
		}
	through_value
		.append(Mark(LoweringBasics.code_label(index)))
		.concat(prologue)
		.concat($captured)
		.concat($direct)
		.append(Mark(LoweringBasics.start_label(index)))
		.concat(cells_and_owned)
}

## The functions known before the program runs among the values an
## instruction takes from the top of the stack, made values: each one's
## closure record, boxed, written in its place, which takes its kind.
values_made : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
} -> Valued
values_made = |site, { instruction, state }| {
	depth = state.stack_kinds.len()
	taken = U64.min(taken_count(instruction), depth)
	var $made = []
	var $kinds = state.stack_kinds
	for down in 0..<taken {
		place = depth - 1 - down
		match $kinds.get(place) {
			Ok(Function(made)) => {
				$made = $made.append({
					place: LoweringBasics.stack_place(site.code, place),
					code: made,
				})
				$kinds = $kinds.set(
					place,
					Closure(made),
				) ?? crash "Lowering.values_made: a place on the stack"
			}
			_ => {}
		}
	}
	{ values: $made, state: { ..state, stack_kinds: $kinds } }
}

## The state falling to a place a jump reaches with `waiting`, each place
## on its stack holding a function known by its code where the jump brings
## a value made that value: its closure record, boxed, as `values_made`
## makes one.
values_met : LoweringBasics.Context,
{
	state : LoweringBasics.State,
	waiting : LoweringBasics.State,
} -> Valued
values_met = |context, { state, waiting }| {
	code = context.program.codes.get(context.index) ?? crash "Lowering.values_met: a code's index"
	var $made = []
	var $kinds = state.stack_kinds
	for (place, (kind, other)) in List.map2(
		state.stack_kinds,
		waiting.stack_kinds,
		|a, b| (a, b),
	).map_with_index(|pair, place| (place, pair)) {
		match kind {
			Function(made) if LoweringBasics.is_value_kind(other) => {
				$made = $made.append({ place: LoweringBasics.stack_place(code, place), code: made })
				$kinds = $kinds.set(place, Closure(made)) ?? crash "Lowering.values_met: a place"
			}
			_ => {}
		}
	}
	{ values: $made, state: { ..state, stack_kinds: $kinds } }
}

## The emitter of `values_made` and `values_met`: each function `made` a
## value, its closure record boxed and written in its place.
values_made_items : List(ValueMade) -> List(Assembly.Statement)
values_made_items = |values| {
	var $items = []
	for { place, code } in values {
		$items = $items.concat([
			Emit.address_of(Rax, LoweringBasics.closure_label(code)),
			Emit.imm(Rcx, Boxing.tag_bits(Boxing.function_tag)),
			Emit.plus(Rax, Rcx),
			Emit.store(place, Rax),
		])
	}
	$items
}

## Whether the stack's two top places hold `Integer`s.
integers_on_top : LoweringBasics.State -> Bool
integers_on_top = |state|
	state.stack_kinds.len() >= 2
		and LoweringBasics.is_integer(LoweringBasics.kind_below(state, 1))
		and LoweringBasics.is_integer(LoweringBasics.kind_below(state, 0))

## The `Integer` a whole number literal pushes, and its integer, when the
## instruction after it takes one as it is (x86/README.md, "Where an
## `Integer` comes from"): a store or set of a slot that may hold one,
## `+ - * %` or a floored `/` with an `Integer` below that stays one
## (`integer_binary`), no other way reaching that call (`joined_at` says
## whether one does), an ordering, `===` or `!==` with an `Integer` below
## (a `cmp`, fused with its `JumpIfFalse` or not), an index of an array, or a
## unary `-` whose answer is taken so as a literal pushed in its place
## would be (`-1`, `negated_integer`). A literal is `PushNumber`, or a number held for good
## (`KnownFunctions.held_numbers`). Lowering asks only where no other
## way reaches the place after it, and a program with a `try` makes none (a
## throw lands with every variable a value).
integer_literal : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	demoted : List(U64),
	joined_at : U64 -> Bool,
} -> Try({ whole : I64, kind : LoweringBasics.Kind }, [NotInteger])
integer_literal = |site, { instruction, state, demoted, joined_at }| {
	if site.context.trying {
		return Err(NotInteger)
	}
	number = match instruction {
		PushNumber(pushed) => pushed
		LoadBoxed(
			{ slot, name: _, at: _ },
		) => site.context.numbers.get(slot) ?? return Err(NotInteger)
		_ => return Err(NotInteger)
	}
	kind = LoweringBasics.integer_of_literal(number)?
	beneath =
		if state.stack_kinds.is_empty() {
			Undefined
		} else {
			LoweringBasics.kind_below(state, 0)
		}
	following = |step| site.code.ops.get(site.at + step)
	jump_joined = joined_at(site.at + 2)
	taken = match following(1) {
		Ok(StoreLocal(slot)) | Ok(SetLocal(slot)) => integer_storable(site, { slot, demoted })
		Ok(SetBoxed(slot)) => is_integer_box(site, slot)
		Ok(
			StoreBoxed(
				{
					slot,
					name: _,
					kind: boxed,
					at: _,
				},
			),
		) =>
			boxed == Mutable and is_integer_box(site, slot)
		Ok(Binary(operator, _)) if is_integer_test(operator) => LoweringBasics.is_integer(beneath)
		Ok(Binary(operator, _)) =>
			integer_binary(
				site,
				{
					operator,
					left: beneath,
					right: kind,
					callee: kind_under(state, 1),
					step: 2,
					joined: jump_joined,
				},
			).is_ok()
		Ok(GetIndex(_)) => takes_integer_index(beneath)
		# The literal negated, taken where a literal pushed at the `-` would be,
		# no other way reaching the place after the `-`.
		Ok(Unary(Negate, at)) =>
			!jump_joined
				and negated_integer(site, { operand: kind, at }).is_ok()
				and integer_literal(
					{ ..site, at: site.at + 1 },
					{
						instruction: PushNumber(0.0 - number),
						state,
						demoted,
						joined_at,
					},
				).is_ok()
		Ok(AppendLocal({ slot, at })) => appended_integer(
			site,
			{ state, slot, at, right: kind },
		).is_ok()
		Ok(LoadLocal(slot)) =>
			integer_argument(site, state)
				or (!jump_joined and literal_on_left(site, { literal: kind, slot, state }))
		Ok(LoadBoxed(_)) | Ok(Call(_)) => integer_argument(site, state)
		Ok(PushNumber(_)) | Ok(MakeArray(_)) => {
			# An item of an array literal, as `IntegerItems` makes them
			# (`INTEGER ARRAYS` in the header): the instructions after it up to
			# the `MakeArray` push the other items (`pushed_after`), and the
			# `MakeArray` makes the array's kind from what the items were.
			{ step, pushed } = pushed_after(site, { loads: False })
			item = match site.code.ops.get(site.at + step) {
				Ok(MakeArray({ count, at: _ })) =>
					site.context.arrays == IntegerItems and pushed < count
				_ => False
			}
			integer_argument(site, state) or item
		}
		Ok(SetIndex(_)) =>
			match kind_under(state, 1) {
				Integers(_) | Int32Items => True
				_ => False
			}
		_ => False
	}
	if taken {
		Ok({ whole: LoweringBasics.whole_of_literal(number), kind })
	} else {
		Err(NotInteger)
	}
}

## Whether a literal pushed at the site is the left operand of `+ - * %`
## or a bitwise operator whose right is the `Integer` the next instruction
## loads from `slot`, and whose answer stays one (`2 * i`): the instruction
## after that load is the operator, and no other way reaches it.
literal_on_left : LoweringBasics.Site,
{
	literal : LoweringBasics.Kind,
	slot : U64,
	state : LoweringBasics.State,
} -> Bool
literal_on_left = |site, { literal, slot, state }| {
	right = match state.slots.get(slot) {
		Ok(Ready(Integer(range))) => Integer(range)
		_ => return False
	}
	match site.code.ops.get(site.at + 2) {
		Ok(Binary(operator, _)) if operator != Divide and !site.skipped.contains(site.at + 2) =>
			integer_binary(
				site,
				{
					operator,
					left: literal,
					right,
					callee: Undefined,
					step: 3,
					joined: True,
				},
			).is_ok()
		_ => False
	}
}

## Whether a literal pushed at the site, on `state`, is an argument of a
## direct call whose parameters may take `Integer`s (`integer_arguments`), or
## of a conversion kava reserves, which takes them all (`integers_kept`):
## each instruction after it up to the call pushes one more argument, a
## literal or a slot's or a box's value, and below the arguments is a function known
## by its code that no value may hold, with a parameter for each. Whether
## the call passes it as one is the parameter's settled kind's to say; the
## arguments after it may be negated (`pushed_after`); the
## call's kinds name it an `Integer` either way, so the parameter can become
## one.
integer_argument : LoweringBasics.Site, LoweringBasics.State -> Bool
integer_argument = |site, state| {
	context = site.context
	{ step, pushed: after } = pushed_after(site, { loads: True })
	match site.code.ops.get(site.at + step) {
		Ok(Call({ count, written: _, at: _ })) if after < count =>
			match kind_under(state, count - 1 - after) {
				# A conversion kava reserves takes every argument's `Integer`
				# (`integers_kept`).
				Conversion(_) => True
				Function(made) | Closure(made) if !context.escaped_codes.contains(made) =>
					match context.program.codes.get(made) {
						Ok(callee) => callee.arguments == Each(count)
						Err(_) => False
					}
				_ => False
			}
		_ => False
	}
}

## The instructions after a literal pushed at the site that each push one
## more value, a number literal or, with `loads`, a slot's or a box's value, each
## perhaps negated (`-1`, a literal and its `Unary(Negate)`): how many
## values they push, and the step past them, the instruction that takes
## them all (`integer_argument`, an array literal's in `integer_literal`).
pushed_after : LoweringBasics.Site, { loads : Bool } -> { step : U64, pushed : U64 }
pushed_after = |site, { loads }| {
	var $step = 1
	var $pushed = 0
	var $walking = True
	while $walking {
		match site.code.ops.get(site.at + $step) {
			Ok(PushNumber(_)) => {
				$pushed = $pushed + 1
				$step = $step + 1
			}
			Ok(LoadLocal(_)) | Ok(LoadBoxed(_)) if loads => {
				$pushed = $pushed + 1
				$step = $step + 1
			}
			Ok(Unary(Negate, _)) if $pushed > 0 => {
				$step = $step + 1
			}
			_ => {
				$walking = False
			}
		}
	}
	{ step: $step, pushed: $pushed }
}

## The `Integer` a binary operator of two kinds gives where the walk lowers
## it as integers: `+ - * %` (`LoweringBasics.integer_arithmetic`), and a
## `/` whose quotient the instruction `step` past the site, a call of
## `Math.floor` (`callee` the kind of what it calls), takes at once, with no
## other way reaching that call (`joined` says whether one does), as
## `Math.floor(a / b)` (`LoweringBasics.integer_floor_quotient`). `fused_jump`
## lowers that `/` and the call as one.
integer_binary : LoweringBasics.Site,
{
	operator : Ast.BinaryOperator,
	left : LoweringBasics.Kind,
	right : LoweringBasics.Kind,
	callee : LoweringBasics.Kind,
	step : U64,
	joined : Bool,
} -> Try(LoweringBasics.Kind, [NotInteger])
integer_binary = |
	site,
	{
		operator,
		left,
		right,
		callee,
		step,
		joined,
	},
|
	match operator {
		Divide if !joined and floor_call_at(site, { step, callee }) =>
			LoweringBasics.integer_floor_quotient(left, right)
		_ if LoweringBasics.is_bitwise(operator) =>
			if LoweringBasics.takes_bitwise(left) and LoweringBasics.takes_bitwise(right) {
				Ok(LoweringBasics.bitwise_kind({ operator, left, right }))
			} else {
				Err(NotInteger)
			}
		_ =>
			match LoweringBasics.integer_arithmetic({ operator, left, right }) {
				Ok(kind) => Ok(kind)
				# `+ - *` past ±2^53 is done in int64 where kava traps its answer
				# (`TypedLowering.trapped_integer`): the operator is the
				# instruction before `step`.
				Err(NotInteger) =>
					match site.code.ops.get(site.at + step - 1) {
						Ok(Binary(_, at)) =>
							TypedLowering.trapped_integer(
								site,
								{ operator, at, left, right },
							).map_ok(|answer| answer.kind)
						_ => Err(NotInteger)
					}
			}
	}

## The `Integer` unary `-` at `at` gives of `operand`
## (`LoweringBasics.integer_negation`), lowered as `neg`
## (OperatorLowering's `negated_items`): every negation the walk lowers as
## integers asks here, a literal's (`integer_literal`) and a held
## `Integer`'s (`integers_kept`). An operand that may be 0 may be negated
## only where kava traps the negation (`TypedLowering.is_arithmetic_trap`):
## its answer is then its type's, 0 for -0, as checked mode's is; anywhere
## else the -0 is JavaScript's, and only a double holds it. A program with
## a `try` makes no `Integer`.
negated_integer : LoweringBasics.Site,
{
	operand : LoweringBasics.Kind,
	at : Ast.Where,
} -> Try(LoweringBasics.Kind, [NotInteger])
negated_integer = |site, { operand, at }| {
	if site.context.trying {
		return Err(NotInteger)
	}
	zero = TypedLowering.is_arithmetic_trap(site, at)
	LoweringBasics.integer_negation({ operand, zero })
}

## Whether the instruction `step` past the site is a call of one argument
## of `Math.floor`, `callee` the kind of what it calls.
floor_call_at : LoweringBasics.Site, { step : U64, callee : LoweringBasics.Kind } -> Bool
floor_call_at = |site, { step, callee }|
	match site.code.ops.get(site.at + step) {
		Ok(CallMethod({ name: _, site: { count, written: _, at: _ } })) =>
			count == 1 and callee == StaticMethod({ owner: "Math", name: "floor" })
		_ => False
	}

## The kind `down` places below the stack's top, or `Undefined` where the
## stack isn't that deep.
kind_under : LoweringBasics.State, U64 -> LoweringBasics.Kind
kind_under = |state, down|
	if state.stack_kinds.len() > down {
		LoweringBasics.kind_below(state, down)
	} else {
		Undefined
	}

## Whether a slot may hold an `Integer`: not demoted (`Demoted`), and no
## cell, which closures share as a value.
integer_storable : LoweringBasics.Site, { slot : U64, demoted : List(U64) } -> Bool
integer_storable = |site, { slot, demoted }|
	!demoted.contains(slot) and !site.context.cells.contains(slot)

## Whether a boxed variable's slot holds an `Integer`: an integer slot (the
## context's `integer_slots`, which hold no cell), whose box no closure
## captures, so its value is in the frame
## (`slot_written`). Any other box takes values alone.
is_integer_box : LoweringBasics.Site, U64 -> Bool
is_integer_box = |site, slot| LoweringBasics.integer_slot_range(site.context, slot).is_ok()

## What `s += x` (`AppendLocal`) of an integer slot `slot` gives where it
## runs in int64 (TypedLowering's `trapped_integer`, kava's trap at `at`):
## the slot an integer slot holding an `Integer`, and `right`, the kind of
## what is added, an `Integer` too. Anything else is done as before, the
## slot made a double first (`integers_made`).
## Its four callers ask the one question: `integer_literal` (a literal
## added is pushed an `Integer`), `integers_kept` (the top stays one),
## `integers_made` (the slot stays one) and `plain_instruction_items` (the add).
appended_integer : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	slot : U64,
	at : Ast.Where,
	right : LoweringBasics.Kind,
} -> Try(TypedLowering.TrappedInteger, [NotInteger])
appended_integer = |site, { state, slot, at, right }| {
	if LoweringBasics.integer_slot_range(site.context, slot).is_err() {
		return Err(NotInteger)
	}
	left = match state.slots.get(slot) {
		Ok(Ready(Integer(range))) => Integer(range)
		_ => return Err(NotInteger)
	}
	TypedLowering.trapped_integer(site, { operator: Add, at, left, right })
}

## Whether an item read or write of a receiver of this kind takes an
## `Integer` index as it is: the in-line way of an array's, whose slow way
## makes it a double first.
takes_integer_index : LoweringBasics.Kind -> Bool
takes_integer_index = |receiver|
	match receiver {
		Array(_) | Numbers | Integers(_) | Int32Items | Value => True
		_ => False
	}

## Each `Integer` an instruction can't take made a double first (x86/README.md,
## "Where an `Integer` becomes a double"): the stack's places it doesn't
## keep (`integers_kept`), and the slot it steps in place (`UpdateLocal`,
## `AppendLocal`) when that slot holds one it can't step as one.
integers_made : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	demoted : List(U64),
	joined : Bool,
} -> {
	converted : List(X86.Mem),
	truncated : List(X86.Mem),
	state : LoweringBasics.State,
}
integers_made = |site, { instruction, state, demoted, joined }| {
	# With no `Integer` on the stack there is none to make a double, and
	# `integers_kept` need not be asked.
	met =
		if state.stack_kinds.any(LoweringBasics.is_integer) {
			kept = integers_kept(site, { instruction, state, demoted, joined })
			integers_met_state(site.code, { state, kept })
		} else {
			{ converted: [], state }
		}
	stacked = arguments_truncated(site, { instruction, met })
	stepped = match instruction {
		UpdateLocal({ slot, step }) => Ok({ slot, steps: integers_stepped(state, { slot, step }) })
		UpdateBoxed(
			{
				slot,
				name: _,
				kind: _,
				step,
			},
		) =>
			Ok({ slot, steps: integers_stepped(state, { slot, step }) })
		AppendLocal({ slot, at }) =>
			Ok({
				slot,
				steps: appended_integer(
					site,
					{
						state,
						slot,
						at,
						right: kind_under(state, 0),
					},
				).is_ok(),
			})
		_ => Err(NoSlot)
	}
	match stepped {
		Ok({ slot, steps }) =>
			match stacked.state.slots.get(slot) {
				Ok(Ready(Integer(_))) if !steps => {
					slots = stacked.state.slots.set(slot, Ready(Number))
						?? crash "Lowering.integers_made: a slot"
					{
						converted: stacked.converted.append(LoweringBasics.slot_place(slot)),
						truncated: stacked.truncated,
						state: { ..stacked.state, slots },
					}
				}
				_ => stacked
			}
		Err(NoSlot) => stacked
	}
}

## A direct call's arguments made `Integer`s where the callee's parameter
## holds one (`typed_arguments`): each number, a double's bits, made the
## integer it is (`cvttsd2si`, exact, since kava's types prove it whole and
## in range), in its place (`truncated`, which `integers_truncated_items`
## writes the code of). Any other instruction makes none.
arguments_truncated : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	met : { converted : List(X86.Mem), state : LoweringBasics.State },
} -> {
	converted : List(X86.Mem),
	truncated : List(X86.Mem),
	state : LoweringBasics.State,
}
arguments_truncated = |site, { instruction, met }| {
	count = match instruction {
		Call(
			{
				count: called,
				written: _,
				at: _,
			},
		) => called
		_ => return { converted: met.converted, truncated: [], state: met.state }
	}
	depth = met.state.stack_kinds.len()
	var $truncated = []
	var $kinds = met.state.stack_kinds
	for (range, at) in typed_arguments(
		site,
		{ state: met.state, count },
	).map_with_index(|range, at| (range, at)) {
		place = depth - count + at
		kind = $kinds.get(place) ?? crash "Lowering.arguments_truncated: an argument"
		match range {
			Ok(typed) if LoweringBasics.holds_double_bits(kind) => {
				$truncated = $truncated.append(LoweringBasics.stack_place(site.code, place))
				$kinds = $kinds.set(
					place,
					Integer(typed),
				) ?? crash "Lowering.arguments_truncated: a place"
			}
			_ => {}
		}
	}
	{
		converted: met.converted,
		truncated: $truncated,
		state: { ..met.state, stack_kinds: $kinds },
	}
}

## The emitter of `arguments_truncated`: each number at the places
## `truncated` made the integer it is, in order.
integers_truncated_items : List(X86.Mem) -> List(Assembly.Statement)
integers_truncated_items = |truncated| {
	var $items = []
	for place in truncated {
		$items = $items.concat(LoweringBasics.truncated_items({ from: place, to: place }))
	}
	$items
}

## Whether `++` or `--` of a slot keeps its `Integer` one: its range stepped
## stays within ±2^53.
integers_stepped : LoweringBasics.State, { slot : U64, step : Bytecode.Update } -> Bool
integers_stepped = |state, { slot, step }|
	match state.slots.get(slot) {
		Ok(Ready(kind)) => LoweringBasics.integer_stepped(kind, step.delta).is_ok()
		_ => False
	}

## Which of the stack's places, bottom first, an instruction keeps as
## `Integer`s; the rest are made doubles. An instruction that reads none of
## the stack (a push, a load, a builtin's load, a conversion's name, a step
## of a slot) keeps them
## all, and `Pop` drops its own. Of those that read the top, each keeps the
## places below what it reads (a property's read and a method's lookup
## among them, so an argument waiting under `Math.floor(...)` stays one),
## and keeps what it reads only where it takes an `Integer`: a store or set
## of a slot that may hold one, `+ - * %` of two whose result stays one
## and the `/` of `Math.floor(a / b)` (`integer_binary`), the
## argument of `Math.floor`, `ceil`, `round` or `trunc`, the arguments of
## a conversion kava reserves (`divTrunc`, `toI32`, ...), an item read's or
## write's index (its value written is made a double). An ordering, `===`
## or `!==` of two `Integer`s fused with its `JumpIfFalse` (`joined` says
## whether another way reaches the jump, which fuses none) keeps those two,
## and any ordering or equality a `JumpIfFalse` follows
## keeps nothing below them, since a jump carries no `Integer`. One whose
## answer is a value keeps both, and the places below
## (`OperatorLowering.integer_compared_items`). Any other instruction keeps
## none.
integers_kept : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	demoted : List(U64),
	joined : Bool,
} -> List(Bool)
integers_kept = |site, { instruction, state, demoted, joined }| {
	depth = state.stack_kinds.len()
	# The places below the `read` on top kept, and of those read, the ones
	# `taken` says, bottom first.
	keeping = |read, taken|
		if depth < read {
			List.repeat(False, depth)
		} else {
			List.repeat(True, depth - read).concat(taken)
		}
	below = |down| LoweringBasics.kind_below(state, down)
	jumps_next = match site.code.ops.get(site.at + 1) {
		Ok(JumpIfFalse(_)) => True
		_ => False
	}
	match instruction {
		LoadLocal(_) | PushNumber(_) | PushText(_) | PushBoolean(_) => keeping(0, [])
		PushNull | PushUndefined | LoadBoxed(_) | LoadBuiltin(_) | UpdateLocal(_) => keeping(0, [])
		# A conversion's name (`divTrunc`, one of TypedLowering's
		# `conversion_names`) pushes its `Conversion` and reads nothing, so an
		# argument waiting under `step(run, divTrunc(a, b))` stays an
		# `Integer`. Any other missing name keeps none.
		MissingName({ name, at: _ }) if TypedLowering.conversion_names.contains(name) =>
			keeping(0, [])
		Pop | Duplicate => keeping(0, [])
		StoreLocal(slot) | SetLocal(slot) => keeping(1, [integer_storable(site, { slot, demoted })])
		SetBoxed(slot) => keeping(1, [is_integer_box(site, slot)])
		StoreBoxed(
			{
				slot,
				name: _,
				kind,
				at: _,
			},
		) => keeping(1, [kind == Mutable and is_integer_box(site, slot)])
		# A bitwise operator takes its operands' `Integer`s as they are, and
		# fuses with no jump.
		Binary(operator, _) if LoweringBasics.is_bitwise(operator) and depth >= 2 => {
			takes = [below(1), below(0)].all(LoweringBasics.takes_bitwise)
			keeping(2, [takes, takes])
		}
		Unary(BitNot, _) if depth >= 1 => keeping(1, [True])
		Unary(Negate, at) if depth >= 1 =>
			keeping(1, [negated_integer(site, { operand: below(0), at }).is_ok()])
		Binary(operator, _) if jumps_next and !joined =>
			if is_integer_test(operator) and integers_on_top(state) {
				List.repeat(False, depth - 2).concat([True, True])
			} else {
				List.repeat(False, depth)
			}
		Binary(operator, _) if is_integer_test(operator) and integers_on_top(state) =>
			keeping(2, [True, True])
		Binary(operator, _) if depth >= 2 => {
			takes = integer_binary(
				site,
				{
					operator,
					left: below(1),
					right: below(0),
					callee: kind_under(state, 2),
					step: 1,
					joined,
				},
			).is_ok()
			keeping(2, [takes, takes])
		}
		CallMethod(
			{
				name: "push",
				site: {
					count: 1,
					written: _,
					at: _,
				},
			},
		) if depth >= 3 and RawArrays.holds_integers(below(2)) =>
			keeping(3, [False, False, True])
		CallMethod(
			{ name: _, site: { count, written: _, at: _ } },
		) if count == 1 and depth >= 3 and BuiltinLowering.keeps_integer(below(1)) =>
			keeping(3, [False, False, True])
		# A conversion kava reserves takes each argument's `Integer` as it is
		# (TypedLowering's `conversion_items`).
		Call({ count, written: _, at: _ }) if depth > count and is_conversion(below(count)) =>
			keeping(count + 1, [False].concat(List.repeat(True, count)))
		Call({ count, written: _, at: _ }) if depth > count =>
			keeping(count + 1, [False].concat(integer_arguments(site, { state, count })))
		AppendLocal({ slot, at }) if depth >= 1 =>
			keeping(
				1,
				[
					appended_integer(
						site,
						{
							state,
							slot,
							at,
							right: below(0),
						},
					).is_ok(),
				],
			)
		GetIndex(_) if depth >= 2 => keeping(2, [False, takes_integer_index(below(1))])
		# An array whose items are `Integer`s (RawArrays' `holds_integers`)
		# takes an `Integer` value as it is.
		SetIndex(_) if depth >= 3 =>
			keeping(
				3,
				[
					False,
					takes_integer_index(below(2)),
					RawArrays.holds_integers(below(2)),
				],
			)
		GetProperty(_, _) | MethodLookup(_, _) => keeping(1, [False])
		_ => List.repeat(False, depth)
	}
}

## Whether a kind is a conversion kava reserves, named and waiting for its
## call (TypedLowering's `conversion_way`).
is_conversion : LoweringBasics.Kind -> Bool
is_conversion = |kind|
	match kind {
		Conversion(_) => True
		_ => False
	}

## Which of a direct call's `count` arguments, the first first, it passes as
## the `Integer`s they are: each where the callee's parameter settled at an
## `Integer` whose range holds the argument's (x86/README.md, "An integer
## kind"). A function a value may hold takes values, and one that packs its
## arguments takes them as an array's items, so neither takes one.
integer_arguments : LoweringBasics.Site, { state : LoweringBasics.State, count : U64 } -> List(Bool)
integer_arguments = |site, { state, count }| {
	context = site.context
	covers = |range, given| range.low <= given.low and given.high <= range.high
	taken = match LoweringBasics.kind_below(state, count) {
		Function(made) | Closure(made) if !context.escaped_codes.contains(made) =>
			match context.program.codes.get(made) {
				Ok(callee) if callee.arguments == Each(count) => context.parameters.get(made) ?? []
				_ => []
			}
		_ => []
	}
	typed = typed_arguments(site, { state, count })
	state.stack_kinds.take_last(count).map_with_index(
		|kind, at|
			match (kind, taken.get(at), typed.get(at)) {
				(
					Integer(_),
					_,
					Ok(Ok(_)),
				) => True
				(
					Integer(given),
					Ok(Integer(range)),
					_,
				) => covers(range, given)
				_ => False
			},
	)
}

## For each of a call's `count` arguments, the first first, the type's range
## of the callee's parameter where it holds an `Integer`
## (`integer_parameter`): every such argument is passed as an `Integer`, a
## number made its integer at the call (`integers_made`).
typed_arguments : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	count : U64,
} -> List(Try(IntegerSlots.TypeRange, [NotInteger]))
typed_arguments = |site, { state, count }| {
	none = List.repeat(Err(NotInteger), count)
	if state.stack_kinds.len() <= count {
		return none
	}
	made = match LoweringBasics.kind_below(state, count) {
		Function(code) | Closure(code) => code
		_ => return none
	}
	ranges = List.repeat({}, count).map_with_index(
		|_, slot| integer_parameter(site.context, { code: made, slot }),
	)
	direct = match site.context.program.codes.get(made) {
		Ok(callee) => callee.arguments == Each(count)
		Err(_) => False
	}
	# A call with a count the callee doesn't take goes through a value, or is
	# refused, and makes the callee escape (`miscounted_callee`), so its
	# parameters take no `Integer`.
	if direct {
		ranges
	} else {
		none
	}
}

## The function with a parameter kava types an integer that a call passes
## a count of arguments it doesn't take (its `Each`), by its code. Such a
## call goes through the function as a value (CallLowering's
## `value_call_items`), or is refused, so the walk counts the function as
## escaped and its parameters, as every value's, take no `Integer`
## (`integer_parameter`): the caller and the callee agree. A function with
## no typed integer parameter is left as it was.
miscounted_callee : LoweringBasics.Context,
{
	state : LoweringBasics.State,
	instruction : Bytecode.Op,
} -> Try(U64, [Counted])
miscounted_callee = |context, { state, instruction }| {
	program = context.program
	count = match instruction {
		Call(
			{
				count: called,
				written: _,
				at: _,
			},
		) => called
		_ => return Err(Counted)
	}
	if state.stack_kinds.len() <= count {
		return Err(Counted)
	}
	made = match LoweringBasics.kind_below(state, count) {
		Function(code) | Closure(code) => code
		_ => return Err(Counted)
	}
	is_typed = (context.typed_codes.get(made) ?? []).any(LoweringBasics.is_integer)
	match program.codes.get(made) {
		Ok(callee) =>
			match callee.arguments {
				Each(parameters) if parameters != count and is_typed => Ok(made)
				_ => Err(Counted)
			}
		Err(_) => Err(Counted)
	}
}

## Each `Integer` on the stack made a double, in its place, but those
## `kept`: the state transfer, giving the state after and the places whose
## `Integer`s are made doubles, bottom first (`converted`), which
## `integers_converted_items` writes the code of.
integers_met_state : Bytecode.Code,
{ state : LoweringBasics.State, kept : List(Bool) } -> {
	converted : List(X86.Mem),
	state : LoweringBasics.State,
}
integers_met_state = |code, { state, kept }| {
	var $converted = []
	var $kinds = state.stack_kinds
	for (kind, place) in state.stack_kinds.map_with_index(|kind, place| (kind, place)) {
		if LoweringBasics.is_integer(kind) and kept.get(place) != Ok(True) {
			$converted = $converted.append(LoweringBasics.stack_place(code, place))
			$kinds = $kinds.set(place, Number) ?? crash "Lowering.integers_met_state: a place"
		}
	}
	{ converted: $converted, state: { ..state, stack_kinds: $kinds } }
}

## The emitter of `integers_met_state` and `integers_made`: each `Integer`
## at the places `converted` made a double, in order.
integers_converted_items : List(X86.Mem) -> List(Assembly.Statement)
integers_converted_items = |converted| {
	var $items = []
	for place in converted {
		$items = $items.concat(LoweringBasics.integer_converted_items(place))
	}
	$items
}

## The slots that hold an `Integer` on one of two ways that meet and anything
## else on the other, which the function is lowered again without
## (`Demoted`).
integer_clashes : LoweringBasics.State, LoweringBasics.State -> List(U64)
integer_clashes = |one, other| {
	# A clash needs an `Integer` on one of the two ways.
	holds_integer = |state| state.slots.any(
		|held| match held {
			Ready(Integer(_)) => True
			_ => False
		},
	)
	if !holds_integer(one) and !holds_integer(other) {
		return []
	}
	var $out = []
	pairs = List.map2(
		one.slots,
		other.slots,
		|one_slot, other_slot| (one_slot, other_slot),
	)
	for (pair, slot) in pairs.map_with_index(|pair, slot| (pair, slot)) {
		clash = match pair {
			(Ready(Integer(_)), Ready(Integer(_))) => False
			(Ready(Integer(_)), Ready(_)) | (Ready(_), Ready(Integer(_))) => True
			_ => False
		}
		if clash {
			$out = $out.append(slot)
		}
	}
	$out
}

## A loop's head met with a way back (`met`), each `Integer` slot's range
## widened on the side it grew: to the nearest of the function's thresholds
## past what it grew to (`integer_thresholds`), or to ±2^53 there when none
## is past it or `thresholds` is empty. So a counter that only climbs keeps its
## least (`i = 0`, `i++` stays at least 0), and `b = (a + b) % M` settles at
## 0 to M - 1, not at ±2^53, where `a + b` would no longer be an `Integer`.
## An integer slot (`ceilings`, the context's `integer_slots`) widens no
## further than its type's range (x86/INTEGERS.md, §2, "The ceiling"):
## every write to it is its type's (`LoweringBasics.written_slot`) or
## trapped, so it never leaves the range, and an `i32`'s product of two
## stays exact in 64 bits.
integers_widened : LoweringBasics.State,
{
	met : LoweringBasics.State,
	thresholds : List(I64),
	ceilings : List(IntegerSlots.Whole),
} -> LoweringBasics.State
integers_widened = |head, { met, thresholds, ceilings }| {
	limit = LoweringBasics.integer_limit
	whole = { low: 0 - limit, high: limit }
	slots = List.map2(
		head.slots,
		met.slots,
		|before, after| (before, after),
	).map_with_index(
		|(before, after), slot|
			match (before, after) {
				(Ready(Integer(was)), Ready(Integer(grown))) if before != after => {
					ceiling =
						ceilings.find_first(|typed| typed.slot == slot).map_ok(|typed| typed.range)
							?? whole
					# A side past its ceiling widens to ±2^53, as it would with none.
					low =
						if grown.low >= was.low {
							grown.low
						} else if grown.low < ceiling.low {
							0 - limit
						} else {
							bound = thresholds.keep_if(|threshold| threshold <= grown.low).last()
							I64.max(bound ?? ceiling.low, ceiling.low)
						}
					high =
						if grown.high <= was.high {
							grown.high
						} else if grown.high > ceiling.high {
							limit
						} else {
							bound = thresholds.keep_if(|threshold| threshold >= grown.high).first()
							I64.min(bound ?? ceiling.high, ceiling.high)
						}
					Ready(Integer({ low, high }))
				}
				_ => after
			},
	)
	{ ..met, slots }
}

## The thresholds a loop's head widens an `Integer` to before ±2^53
## (`integers_widened`), the classic widening with thresholds: the bounds the
## function's own code names, smallest first. They are 0; each `%` by a
## whole constant `m`'s ±(|m| - 1), the most a remainder can be; and each `&`
## by a whole constant at least 0, the most it leaves. An ordering's constant
## is none: the ordering narrows its counter already, and each threshold a
## counter climbs through costs a walk. A function with neither operator has
## 0 alone, so its heads widen as before but that a side falling to 0 or
## more stops at 0. A constant is the literal or the number held for good
## (`KnownFunctions.held_numbers`) just before the operator, its right
## side. At most `most_thresholds` of them are kept, the smallest in size,
## so a head widens a side at most that many times more than it did
## (x86/README.md, "A loop's head").
integer_thresholds : LoweringBasics.Context, Bytecode.Code -> List(I64)
integer_thresholds = |context, code| {
	constant = |instruction|
		match instruction {
			PushNumber(number) => LoweringBasics.integer_of_literal(number)
			LoadBoxed({ slot, name: _, at: _ }) =>
				match context.numbers.get(slot) {
					Ok(number) => LoweringBasics.integer_of_literal(number)
					Err(_) => Err(NotInteger)
				}
			_ => Err(NotInteger)
		}
	var $found = [0]
	# Each instruction beside the one before it.
	pairs = List.map2(
		code.ops.drop_last(1),
		code.ops.drop_first(1),
		|before, after| (before, after),
	)
	for (before, instruction) in pairs {
		bounds = match (instruction, constant(before)) {
			(Binary(operator, _), Ok(Integer({ low: number, high: _ }))) =>
				operator_bounds(operator, number)
			_ => []
		}
		$found = $found.concat(bounds)
	}
	limit = LoweringBasics.integer_limit
	var $distinct = []
	for bound in $found {
		if bound > 0 - limit and bound < limit and !$distinct.contains(bound) {
			$distinct = $distinct.append(bound)
		}
	}
	order = |one, other|
		if one < other {
			Before
		} else if one > other {
			After
		} else {
			Same
		}
	$distinct
		.sort_with(|one, other| order(magnitude(one), magnitude(other)))
		.take_first(most_thresholds)
		.sort_with(order)
}

## The thresholds an operator with the constant `number` on its right names
## (`integer_thresholds`).
operator_bounds : Ast.BinaryOperator, I64 -> List(I64)
operator_bounds = |operator, number|
	match operator {
		Remainder if number != 0 => {
			most = magnitude(number) - 1
			[most, 0 - most]
		}
		BitAnd if number >= 0 => [number]
		_ => []
	}

## A whole number's distance from 0.
magnitude : I64 -> I64
magnitude = |number|
	if number < 0 {
		0 - number
	} else {
		number
	}

## The most thresholds one function's loop heads widen through
## (`integer_thresholds`).
most_thresholds : U64
most_thresholds = 8

## The most walks of one function that widen one loop's head's `Integer`s
## alone through the thresholds (`code_items`); after them that head widens a
## grown side straight to ±2^53.
most_threshold_walks : U64
most_threshold_walks = 8

## An instruction's values made, the state transfer of `values_made` and
## `values_met`: each function made a value, by its place and code, which
## `values_made_items` writes the code of, and the state after. The codes
## made are the functions that escape.
Valued : { values : List(ValueMade), state : LoweringBasics.State }

## A function known by its code made a value in its place on the stack.
ValueMade : { place : X86.Mem, code : U64 }

## Whether the instruction may let an array of numbers (`Numbers`) reach
## code that could store something else in it, or read it as another kind:
## the rule of `NUMBER-ONLY ARRAYS`, in the module's header. An instruction
## that reaches no `Numbers` is never one.
numbers_escaping : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
} -> Bool
numbers_escaping = |site, { instruction, state }| {
	kinds = state.stack_kinds
	below = |down| LoweringBasics.kind_below(state, down)
	numbers = LoweringBasics.holds_numbers
	within = |reach| kinds.drop_first(kinds.len() - U64.min(reach, kinds.len())).any(numbers)
	held = |slot|
		match state.slots.get(slot) {
			Ok(Ready(kind)) => numbers(kind)
			_ => False
		}
	takes_each = |made, count|
		match site.context.program.codes.get(made) {
			Ok(callee) => callee.arguments == Each(count)
			Err(_) => False
		}
	match instruction {
		LoadLocal(_) | Pop | PushNumber(_) | PushText(_) | PushBoolean(_) => False
		PushNull | PushUndefined | LoadBoxed(_) | PeekBoxed(_) | LoadBuiltin(_) => False
		Jump(_) | Loop(_) => False
		StoreLocal(slot) | SetLocal(slot) =>
			numbers(below(0)) and site.context.cells.contains(slot)
		Binary(_, _) => within(2)
		Unary(_, _) | JumpIfFalse(_) => within(1)
		GetProperty(key, _) => numbers(below(0)) and key != "length"
		MethodLookup(name, _) => numbers(below(0)) and name != "push"
		GetIndex(_) => numbers(below(0)) or (numbers(below(1)) and !is_number_index(below(0)))
		SetIndex(_) =>
			if numbers(below(2)) {
				!is_number_index(below(1)) or !item_storable(below(2), below(0))
			} else {
				within(2)
			}
		# console.log only reads what it prints.
		CallMethod({ name: _, site: { count, written: _, at: _ } }) if below(count) == Log => False
		CallIndexed({ count, written: _, at: _ }) => within(count + 2)
		CallMethod({ name: _, site: { count, written: _, at: _ } }) =>
			if below(count) == Method("push") and numbers(below(count + 1)) {
				!kinds.take_last(count).all(|kind| item_storable(below(count + 1), kind))
			} else {
				within(count + 2)
			}
		# A direct call's arguments meet its parameters' kinds, which
		# `numbers_escape` holds once they settle.
		Call({ count, written: _, at: _ }) =>
			match below(count) {
				Function(made) | Closure(made) if takes_each(made, count) => False
				_ => within(count + 1)
			}
		UpdateLocal({ slot, step: _ }) | AppendLocal({ slot, at: _ }) => held(slot)
		# A walk only reads the items.
		IterStart(_) | IterNext(_) => False
		_ => within(kinds.len())
	}
}

## Whether a value of kind `item` may be stored into an array of numbers
## without escaping it: a number, or an `Integer` where the array's items
## are words, which take an `Integer` as it is (RawArrays' `holds_integers`).
item_storable : LoweringBasics.Kind, LoweringBasics.Kind -> Bool
item_storable = |array, item|
	item == Number or (LoweringBasics.is_integer(item) and RawArrays.holds_integers(array))

## Whether the value a `for ... of` walks, on top of the stack, is known to
## be an array or a string, which `IterStart` makes one.
is_walked_array : LoweringBasics.State -> Bool
is_walked_array = |state| CountedWalks.is_walked_kind(LoweringBasics.kind_below(state, 0))

## Whether the instruction may write into an array of whole numbers
## (`Integers`) a number outside its range, which its reads would take as an
## `Integer` within it (`INTEGER ARRAYS` in the header): an item written, or
## the items of a `push`, that wasn't an `Integer` within the range before
## the walk made it a double (`unconverted`).
integer_items_widened : {
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	unconverted : List(LoweringBasics.Kind),
} -> Bool
integer_items_widened = |{ instruction, state, unconverted }| {
	below = |down| LoweringBasics.kind_below(state, down)
	inside = |range, kind|
		match kind {
			Integer(given) => range.low <= given.low and given.high <= range.high
			_ => False
		}
	# Whether the `count` places on top held `Integer`s within `range`.
	within = |range, count| unconverted.take_last(count).all(|kind| inside(range, kind))
	depth = state.stack_kinds.len()
	match instruction {
		SetIndex(_) if depth >= 3 =>
			match below(2) {
				Integers(range) => !within(range, 1)
				_ => False
			}
		CallMethod({ name: _, site: { count, written: _, at: _ } }) if depth >= count + 2 =>
			match (below(count), below(count + 1)) {
				(Method("push"), Integers(range)) => !within(range, count)
				_ => False
			}
		_ => False
	}
}

## The kind an array literal makes of its items' kinds (`NUMBER-ONLY
## ARRAYS` and `INTEGER ARRAYS` in the header) under the lowering's `rule`:
## `Integers` within their `hull` when they were `Integer`s before they were
## made doubles (`literal_hull`); `Numbers` when they are known numbers, or
## none; else `Array`.
boxed_literal_kind : {
	hull : Try({ low : I64, high : I64 }, [NotWhole]),
	rule : LoweringBasics.ArrayRule,
	item_kinds : List(LoweringBasics.Kind),
} -> LoweringBasics.Kind
boxed_literal_kind = |{ hull, rule, item_kinds }|
	match hull {
		Ok({ low, high }) => Integers({ low, high, laid: Boxed })
		Err(NotWhole) =>
			if rule != AnyItems and item_kinds.all(|kind| kind == Number) {
				Numbers
			} else {
				Array(Boxed)
			}
	}

## The kind a literal laid out raw makes (`raw_made`) in `layout`: an
## `i64[]`'s words of whole-number literals take their `hull`.
raw_literal_kind : ItemLayouts.ItemLayout,
Try(
	{ low : I64, high : I64 },
	[NotWhole],
) -> LoweringBasics.Kind
raw_literal_kind = |layout, hull|
	match (layout, hull) {
		(Words64, Ok({ low, high })) => Integers({ low, high, laid: Words64 })
		_ => Array(layout)
	}

## **A LITERAL KEEPS THE LAYOUT KAVA PROVES IT.** `proved_after` reads
## MakeArray's proof, and a laid-out kind of another layout than the proof's
## would meet it as a `Value` (`LoweringBasics.proved_top`): for each layout
## kava proves an array literal (boxed values, or a type's on
## ItemLayouts' `laid_out_items`), every kind the lowering lays the literal
## out as, raw (`raw_literal_kind`) or boxed (`boxed_literal_kind`, under
## every rule), keeps it.
expect {
	hulls = [Ok({ low: 0, high: 1 }), Err(NotWhole)]
	boxed_kinds =
		[IntegerItems, NumberItems, AnyItems].join_map(
			|rule|
				hulls.join_map(
					|hull| [[Number], [Value]].map(
						|item_kinds| boxed_literal_kind({ hull, rule, item_kinds }),
					),
				),
		)
	proofs = [Boxed].concat(ItemLayouts.laid_out_items.map(ItemLayouts.stored_layout))
	proofs.all(
		|layout| {
			proved = Array(layout)
			laid = match RawArrays.of_kind(proved) {
				Ok(lowering) => hulls.map(|hull| raw_literal_kind(lowering.layout, hull))
				Err(NotRaw) => boxed_kinds
			}
			laid.all(|kind| LoweringBasics.proved_top(kind, proved) == Err(Kept))
		},
	)
}

## The hull of an array literal's items under the `IntegerItems` rule
## (`INTEGER ARRAYS` in the header, the one home of an array's item range),
## when each was an `Integer` before it was made a double (`unconverted`);
## `NotWhole` under any other rule or for any other items. A boxed literal
## (`boxed_literal_kind`) and an `i64[]`'s words (`raw_made`) take it.
literal_hull : LoweringBasics.Site,
List(LoweringBasics.Kind) -> Try(
	{ low : I64, high : I64 },
	[NotWhole],
)
literal_hull = |site, unconverted| {
	whole = !unconverted.is_empty() and unconverted.all(LoweringBasics.is_integer)
	match unconverted.first() {
		Ok(first) if site.context.arrays == IntegerItems and whole =>
			match unconverted.drop_first(1).fold(first, LoweringBasics.integer_hull) {
				Integer(range) => Ok(range)
				_ => crash "Lowering.literal_hull: a hull of Integers"
			}
		_ => Err(NotWhole)
	}
}

## The element kind an array literal starts at (`HeapElementKinds.ElementKind`): Numbers
## for an array of numbers the lowering knows (`made_kind`, `Numbers` or
## `Integers`), so every store into one, of a number, keeps it with no code
## (`item_stored`); else as far as its items' kinds say, Int32 when each was
## an `Integer` within 32 bits before it was made a double (`unconverted`),
## or there are none, Values when one is known to be no number, and else
## `Found`, as the program runs.
literal_element : {
	made_kind : LoweringBasics.Kind,
	item_kinds : List(LoweringBasics.Kind),
	unconverted : List(LoweringBasics.Kind),
} -> [Int32, Numbers, Values, Found]
literal_element = |{ made_kind, item_kinds, unconverted }| {
	if LoweringBasics.holds_numbers(made_kind) {
		return Numbers
	}
	may_be_number = |kind|
		match kind {
			Number | Integer(_) | Value => True
			_ => False
		}
	if unconverted.all(LoweringBasics.is_int32) {
		Int32
	} else if item_kinds.all(may_be_number) {
		Found
	} else {
		Values
	}
}

## Whether a kind is an array laid out raw whose layout takes the method
## (RawArrays' `methods`).
takes_raw_method : LoweringBasics.Kind, Str -> Bool
takes_raw_method = |kind, method|
	match RawArrays.of_kind(kind) {
		Ok(lowering) => lowering.methods.contains(method)
		Err(NotRaw) => False
	}

## A `boolean[]`'s bytes take `push` and `join` and no other method; an
## array of boxed items is no raw array.
expect {
	takes_raw_method(Array(Bytes), "push")
		and takes_raw_method(Array(Bytes), "join")
		and !takes_raw_method(Array(Bytes), "pop")
		and !takes_raw_method(Array(Boxed), "push")
}

## What a raw array's arm reads: its layout's lowering, the instruction, the
## kinds before it and what the run has proved of its indexes.
RawAccess : {
	lowering : RawArrays.RawLowering,
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	checked : IndexLowering.Checked,
}

## A literal kava types an array laid out raw (LaidOut.roc): made with room
## for its `count` items, each item's bits made its layout's. Its items lie
## on the stack, so the allocation's collection finds them. An `i64[]`'s
## words of whole-number literals take their hull (`literal_hull`), as a
## boxed literal does (x86/ARRAY_LAYOUTS.md, §4a); `unconverted` are the
## items' kinds before they were made doubles.
raw_made :
	LoweringBasics.Site,
	{
		lowering : RawArrays.RawLowering,
		state : LoweringBasics.State,
		count : U64,
		unconverted : List(LoweringBasics.Kind),
	} -> LoweringBasics.Lowered
raw_made = |site, { lowering, state, count, unconverted }| {
	made_kind = raw_literal_kind(lowering.layout, literal_hull(site, unconverted))
	base = state.stack_kinds.len() - count
	LoweringBasics.falling(
		LoweringBasics.site_items(
			site,
			|_| Lowering.lowering_items(
				RawMade({
					layout: lowering.layout,
					item_places: LoweringBasics.stack_places(site, { base, count }),
					item_kinds: state.stack_kinds.drop_first(base),
					place: LoweringBasics.stack_place(site.code, base),
				}),
			),
		),
		LoweringBasics.with_top(LoweringBasics.without_top(state, count), made_kind),
	)
}

## An item of an array laid out raw read in line, made a value of its
## item's kind. Where kava traps the read, its slow way is the trap's throw;
## anywhere else it stops by name, since only a checked program lays an
## array out (LaidOut.roc).
raw_read : LoweringBasics.Site, RawAccess -> LoweringBasics.Lowered
raw_read = |site, { lowering, instruction, state, checked }| {
	depth = state.stack_kinds.len()
	top_place = |down| LoweringBasics.stack_place(site.code, depth - 1 - down)
	access = item_access(state, { checked, instruction })
	item = raw_item_kind(LoweringBasics.kind_below(state, 1), lowering)
	LoweringBasics.falling(
		LoweringBasics.site_items(
			site,
			|_| Lowering.lowering_items(
				RawRead({
					layout: lowering.layout,
					access,
					receiver: top_place(1),
					index: top_place(0),
					hoisted: hoisted_receiver(site, { state, down: 1 }),
					trap: TypedLowering.read_throw(site, { instruction, state }),
					way: LoweringBasics.slow_way(site, ""),
				}),
			),
		),
		LoweringBasics.with_top(LoweringBasics.without_top(state, 2), item),
	)
}

## The kind of an item read from an array laid out raw: its layout's, or an
## `Integer` within the array's range where the lowering knows one
## (`Integers`, x86/ARRAY_LAYOUTS.md, §4a).
raw_item_kind : LoweringBasics.Kind, RawArrays.RawLowering -> LoweringBasics.Kind
raw_item_kind = |array, lowering|
	match array {
		Integers(_) => LoweringBasics.item_read_kind(array)
		_ => lowering.item_kind
	}

## An item of an array laid out raw written in line; at the length, an
## append (its layout's `stored_at_end_label`), after which a loop's kept
## facts are loaded again.
raw_written : LoweringBasics.Site, RawAccess -> LoweringBasics.Lowered
raw_written = |site, { lowering, instruction, state, checked }| {
	depth = state.stack_kinds.len()
	top_place = |down| LoweringBasics.stack_place(site.code, depth - 1 - down)
	value = LoweringBasics.kind_below(state, 0)
	access = item_access(state, { checked, instruction })
	LoweringBasics.falling(
		LoweringBasics.site_items(
			site,
			|_| Lowering.lowering_items(
				RawWritten({
					layout: lowering.layout,
					access,
					receiver: top_place(2),
					index: top_place(1),
					value_place: top_place(0),
					value_kind: value,
					hoisted: hoisted_receiver(site, { state, down: 2 }),
					trap: TypedLowering.store_test(site, { instruction, state }),
					conversion: index_conversion(site, { state, down: 1 }),
					refresh: LoopInvariants.refresh(site),
					way: LoweringBasics.slow_way(site, ""),
					item_label: LoweringBasics.inner_label(site, "item"),
				}),
			),
		),
		LoweringBasics.with_top(LoweringBasics.without_top(state, 3), value),
	)
}

## How an item just read from an array of numbers is made, and its kind:
## from an array of whole numbers, its double made the `Integer` it is
## (`MadeInteger`, exact: every item is a whole number within its range),
## else kept the known number it is (`KeptDouble`), a `Number`
## (LoweringBasics' `item_read_kind`).
item_made : LoweringBasics.Kind -> ([MadeInteger, KeptDouble], LoweringBasics.Kind)
item_made = |array| {
	made = match array {
		Integers(_) => MadeInteger
		_ => KeptDouble
	}
	(made, LoweringBasics.item_read_kind(array))
}

## Whether some code of the program makes an array literal of whole number
## literals alone, for which the lowering tries `IntegerItems` first.
has_integer_items : Bytecode.Program -> Bool
has_integer_items = |program|
	program.codes.any(
		|code|
			code.ops.map_with_index(|instruction, at| (instruction, at)).any(
				|(instruction, at)|
					match instruction {
						MakeArray({ count, at: _ }) if count > 0 and at >= count =>
							code.ops.sublist({ start: at - count, len: count }).all(
								|pushed|
									match pushed {
										PushNumber(number) => is_whole_literal(number)
										_ => False
									},
							)
						_ => False
					},
			),
	)

## Whether a number literal is an `Integer`'s: whole, within ±2^53, not -0.
is_whole_literal : F64 -> Bool
is_whole_literal = |number| LoweringBasics.integer_of_literal(number).is_ok()

## kava's test of an item store, for the store's slow way, where its fast way
## leaves the test there (TypedLowering's `store_test`); none for any other
## store, whose test `trap_lowering` puts in front.
kava_store_items : Try(TypedLowering.BoundsTest, [NoTrap]) -> List(Assembly.Statement)
kava_store_items = |trap|
	match trap {
		Ok(tested) => TypedLowering.bounds_items(tested)
		Err(NoTrap) => []
	}

## The plan that pushes a slot's value at `to`: its cell's, where a
## closure captures the slot (the context's `cells`), else its own.
slot_loaded : LoweringBasics.Site, { slot : U64, to : X86.Mem } -> Lowering.LoweringPlan
slot_loaded = |site, { slot, to }|
	if site.context.cells.contains(slot) {
		CellLoaded({ cell: LoweringBasics.slot_place(slot), to })
	} else {
		ValueCopied({ from: LoweringBasics.slot_place(slot), to })
	}

## The plan that stores the top into a frame's slot: a number stored in
## an integer slot made the integer it is (`Truncated`: `cvttsd2si`, exact,
## since kava's types prove it whole and in its type's range; a -0 becomes
## 0, as an integer holds no -0), anything else copied (`Moved`).
slot_stored : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	slot : U64,
} -> Lowering.LoweringPlan
slot_stored = |site, { state, slot }| {
	truncated =
		LoweringBasics.integer_slot_range(site.context, slot).is_ok()
			and LoweringBasics.holds_double_bits(LoweringBasics.kind_below(state, 0))
	SlotCopied({
		from: LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1),
		to: LoweringBasics.slot_place(slot),
		made: if truncated {
			Truncated
		} else {
			Moved
		},
	})
}

## The plan that stores the top into a slot: into its cell, where a closure
## captures the slot (the context's `cells`), else as `slot_stored` does.
slot_written : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	slot : U64,
} -> Lowering.LoweringPlan
slot_written = |site, { state, slot }|
	if site.context.cells.contains(slot) {
		CellStored({
			cell: LoweringBasics.slot_place(slot),
			from: LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1),
		})
	} else {
		slot_stored(site, { state, slot })
	}

## The item read's or write's access (`IndexLowering.access_of`), in an arm
## of `instruction_items` whose kinds take one.
item_access : LoweringBasics.State,
{
	checked : IndexLowering.Checked,
	instruction : Bytecode.Op,
} -> IndexLowering.ItemAccess
item_access = |state, { checked, instruction }|
	match IndexLowering.access_of(state, { checked, instruction }) {
		Ok(access) => access
		Err(_) => crash "Lowering.item_access: an arm whose kinds take an access"
	}

## What an item of the kind `stored`, written into an array of the kind
## `array`, is known to be, for the code that keeps the array's element kind
## true (`HeapElementKinds.ItemStored`). An array of numbers the lowering knows
## (`Numbers` or `Integers`) starts at Numbers (`literal_element`), and only
## numbers are written into one (the walk widens the program's kinds before
## it would store another, `numbers_escape` and `integer_items_widened`), so
## its kind, Numbers or lower, holds each of them.
item_stored : {
	array : LoweringBasics.Kind,
	stored : LoweringBasics.Kind,
} -> HeapElementKinds.ItemStored
item_stored = |{ array, stored }|
	match (array, stored) {
		(Numbers, _) | (Integers(_), _) => InKind
		(_, Number) | (_, Integer(_)) => Number
		(_, Value) => Value
		_ => NotNumber
	}

## How many values on top of the stack an instruction takes as values (a
## call its arguments, not what it calls).
taken_count : Bytecode.Op -> U64
taken_count = |instruction|
	match instruction {
		StoreLocal(_) | SetLocal(_) | SetBoxed(_) | Return | SetField(_) | TemplatePart(_, _) => 1
		StoreBoxed(_) | SetProperty(_, _) | SetIndex(_) | Unary(_, _) | Throw(_) => 1
		JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) => 1
		AppendItem | AppendSpread(_) | SpreadFields(_) | CallMethodSpread(_) => 1
		Binary(_, _) | CallSpread(_) => 2
		MakeArray({ count, at: _ }) => count
		Call({ count, written: _, at: _ }) => count
		CallMethod({ name: _, site: { count, written: _, at: _ } }) => count
		CallIndexed({ count, written: _, at: _ }) => count
		_ => 0
	}

## The state at a place two ways reach: the same stack, and each slot ready
## with one kind, or unready on either way.
meeting_state : LoweringBasics.Context,
{
	at : U64,
	one : LoweringBasics.State,
	other : LoweringBasics.State,
} -> Try(LoweringBasics.State, [Refused(Str)])
meeting_state = |context, { at, one, other }| {
	if one.stack_kinds.len() != other.stack_kinds.len() {
		return Err(code_refusal(context, TwoStacks(at)))
	}
	var $stack_kinds = []
	for (a, b) in List.map2(
		one.stack_kinds,
		other.stack_kinds,
		|a, b| (a, b),
	) {
		if (LoweringBasics.holds_numbers(a) or LoweringBasics.holds_numbers(b)) and a != b {
			return Err(code_refusal(context, TwoStacks(at)))
		}
		match LoweringBasics.met_kind(a, b) {
			Ok(kind) => {
				$stack_kinds = $stack_kinds.append(kind)
			}
			Err(Apart) => return Err(code_refusal(context, TwoStacks(at)))
		}
	}
	var $slots = []
	for (a, b) in List.map2(
		one.slots,
		other.slots,
		|a, b| (a, b),
	) {
		numbers = LoweringBasics.holds_numbers
		slot = match (a, b) {
			(Ready(left), Ready(right)) if left != right and (numbers(left) or numbers(right)) =>
				return Err(code_refusal(context, TwoSlotKinds(at)))
			(Ready(left), Ready(right)) =>
				match LoweringBasics.met_kind(left, right) {
					Ok(kind) => Ready(kind)
					Err(Apart) => return Err(code_refusal(context, TwoSlotKinds(at)))
				}
			(Unready, Unready) => Unready
			_ => Unsure
		}
		$slots = $slots.append(slot)
	}
	Ok({ slots: $slots, stack_kinds: $stack_kinds })
}

## A known array's or string's length (`GetProperty` of `length`), as an
## `Integer`: at most 2^32, since the heap is 2 GiB.
length_integer : LoweringBasics.Kind
length_integer = Integer({ low: 0, high: 4294967296 })

## Whether an index is a known number, a double or an `Integer`.
is_number_index : LoweringBasics.Kind -> Bool
is_number_index = |kind| kind == Number or LoweringBasics.is_integer(kind)

## Whether the index `down` places from the top is made a double, where it
## is an `Integer`, as an item read's or write's slow way begins: the
## runtime's routine takes values.
index_conversion : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	down : U64,
} -> IndexConversion
index_conversion = |site, { state, down }|
	if LoweringBasics.is_integer(LoweringBasics.kind_below(state, down)) {
		place = state.stack_kinds.len() - 1 - down
		Converted(LoweringBasics.stack_place(site.code, place))
	} else {
		Unconverted
	}

## Whether an item read's or write's index is made a double first, at its
## place (`Converted`), or is one already (`Unconverted`).
IndexConversion : [Converted(X86.Mem), Unconverted]

## The code of an `IndexConversion`.
index_conversion_items : IndexConversion -> List(Assembly.Statement)
index_conversion_items = |conversion|
	match conversion {
		Converted(place) => LoweringBasics.integer_converted_items(place)
		Unconverted => []
	}

## The machine code of one instruction, and the kinds after it. The stack's
## kinds before its `Integer`s were made doubles are `unconverted`: an
## array of whole numbers takes only `Integer`s within its range.
instruction_items : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	unconverted : List(LoweringBasics.Kind),
	checked : IndexLowering.Checked,
} -> Try(LoweringBasics.Lowered, [Refused(Str)])
instruction_items = |site, { instruction, state, unconverted, checked }| {
	# KavaScript's conversions first (TypedLowering.roc), then its owned
	# strings (OwnedLowering.roc), then its traps around what they lowered:
	# nothing for a code with none.
	match TypedLowering.conversion_way(site, { instruction, state })? {
		Lowered(lowered) => return Ok(lowered)
		Plain => {}
	}
	lowered = match OwnedLowering.lowering_way(site, { instruction, state })? {
		Lowered(owned) => owned
		Before(statements) => {
			plain = plain_instruction_items(site, { instruction, state, unconverted, checked })?
			{ ..plain, statements: List.concat(statements, plain.statements) }
		}
		Plain => plain_instruction_items(site, { instruction, state, unconverted, checked })?
	}
	TypedLowering.trap_lowering(site, { instruction, state, lowered })
}

## `instruction_items` for an instruction no owned string changes.
plain_instruction_items : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
	unconverted : List(LoweringBasics.Kind),
	checked : IndexLowering.Checked,
} -> Try(LoweringBasics.Lowered, [Refused(Str)])
plain_instruction_items = |site, { instruction, state, unconverted, checked }| {
	depth = state.stack_kinds.len()
	top_place = |down| LoweringBasics.stack_place(site.code, depth - 1 - down)
	next_place = LoweringBasics.stack_place(site.code, depth)
	if site.skipped.contains(site.at) {
		return Ok(LoweringBasics.falling([], state))
	}
	if numbers_escaping(site, { instruction, state }) {
		return LoweringBasics.refusal(site, "an array of numbers may escape here")
	}
	if integer_items_widened({ instruction, state, unconverted }) {
		return LoweringBasics.refusal(site, integers_widened_text)
	}
	# An array laid out raw (LaidOut.roc), made, read or written by its
	# layout's lowering (RawArrays' `of_kind`), ahead of every other arm.
	raw =
		match instruction {
			MakeArray({ count, at }) =>
				match site.context.proved_kinds.operations.get({ node: ArrayLit, at }) {
					Ok(kind) =>
						RawArrays.of_kind(kind).map_ok(
							|lowering| raw_made(
								site,
								{
									lowering,
									state,
									count,
									unconverted: unconverted.take_last(count),
								},
							),
						)
					Err(_) => Err(NotRaw)
				}
			GetIndex(_) =>
				RawArrays.of_kind(LoweringBasics.kind_below(state, 1)).map_ok(
					|lowering| raw_read(site, { lowering, instruction, state, checked }),
				)
			SetIndex(_) =>
				RawArrays.of_kind(LoweringBasics.kind_below(state, 2)).map_ok(
					|lowering| raw_written(site, { lowering, instruction, state, checked }),
				)
			_ => Err(NotRaw)
		}
	match raw {
		Ok(lowered) => return Ok(lowered)
		Err(NotRaw) => {}
	}
	match instruction {
		PushNumber(number) => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						ConstantPushed({ bits: number.to_bits(), place: next_place }),
					),
				),
				LoweringBasics.with_top(state, Number),
			),
		)
		PushBoolean(value) => {
			bits = match value {
				True => Boxing.true_bits.to_u64_wrap()
				False => Boxing.false_bits.to_u64_wrap()
			}
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(ConstantPushed({ bits, place: next_place })),
					),
					LoweringBasics.with_top(state, Boolean),
				),
			)
		}
		PushText(text) => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						TextPushed({
							label: LoweringBasics.text_label(site, text),
							place: next_place,
						}),
					),
				),
				LoweringBasics.with_top(state, String),
			),
		)
		PushNull => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						ConstantPushed({ bits: Boxing.null_bits.to_u64_wrap(), place: next_place }),
					),
				),
				LoweringBasics.with_top(state, Null),
			),
		)
		TemplatePart(piece, _) =>
			if LoweringBasics.kind_below(
				state,
				1,
			) == String and LoweringBasics.is_value_kind(LoweringBasics.kind_below(state, 0)) {
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(
							site,
							|_| Lowering.lowering_items(
								TemplateJoined({
									joined: top_place(1),
									part: top_place(0),
									piece_label: LoweringBasics.text_label(site, piece),
								}),
							),
						),
						LoweringBasics.with_top(LoweringBasics.without_top(state, 2), String),
					),
				)
			} else {
				phrase = LoweringBasics.kind_phrase(LoweringBasics.kind_below(state, 0))
				LoweringBasics.refusal(site, "a template's substitution of ${phrase}")
			}
		GetProperty("log", _) if LoweringBasics.kind_below(state, 0) == Console =>
			Ok(
				LoweringBasics.falling(
					[],
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Log),
				),
			)
		GetProperty(key, _) => {
			kind = LoweringBasics.kind_below(state, 0)
			# A known array's or string's length is an `Integer`: it can't pass
			# 2^32 in a heap of 2 GiB.
			known = IndexLowering.is_length_known(kind)
			given = match key {
				"length" if known =>
					if site.context.trying {
						Number
					} else {
						length_integer
					}
				_ => Value
			}
			# The key's hash, worked out here, saves hashing it as it runs
			# (ObjectTable's header); so do the write's and the method's below.
			# Of `undefined` or `null`, the runtime throws node's TypeError.
			match kind {
				String | Array(_) | Numbers | Integers(_) | Object | Value | Null | Undefined =>
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									PropertyRead({
										receiver: top_place(0),
										key_label: LoweringBasics.text_label(site, key),
										hash: ObjectTable.key_hash(key),
										reader: property_reader(site, key),
										read: property_reading(site, { key, kind, given, state }),
									}),
								),
							),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 1), given),
						),
					)
				Static(owner) => BuiltinLowering.static_property_items(site, { state, owner, key })
				_ => LoweringBasics.refusal(
					site,
					"the property `${key}` of ${LoweringBasics.kind_phrase(kind)}",
				)
			}
		}
		MakeArray({ count, at: _ }) => {
			base = depth - count
			item_kinds = state.stack_kinds.drop_first(base)
			made_of = { item_kinds, unconverted: unconverted.drop_first(base) }
			made_kind = boxed_literal_kind({
				hull: literal_hull(site, made_of.unconverted),
				rule: site.context.arrays,
				item_kinds,
			})
			# The array starts at the element kind its items hold (`Heap`'s
			# header): known here, or found from them as the program runs.
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							ArrayMade({
								item_places: LoweringBasics.stack_places(site, { base, count }),
								place: LoweringBasics.stack_place(site.code, base),
								element_kind: literal_element({
									made_kind,
									item_kinds,
									unconverted: made_of.unconverted,
								}),
							}),
						),
					),
					LoweringBasics.with_top(LoweringBasics.without_top(state, count), made_kind),
				),
			)
		}
		NewObject => {
			# A literal built in line has its entries' room made now
			# (ObjectLiterals).
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							ObjectMade({
								place: next_place,
								room: ObjectLiterals.plan_at(site.code.ops, site.at),
							}),
						),
					),
					LoweringBasics.with_top(state, Object),
				),
			)
		}
		# A class's instance, made from its class's table on top: an object
		# whose first key is the instance's mark, holding the table, where a
		# property the instance lacks is read (ObjectTable's
		# `runtime_get_inherited`), then a key for its class and each class
		# that class extends.
		NewInstance(classes) => {
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							InstanceMade({
								place: next_place,
								table: top_place(0),
								class_labels: classes.map(
									|name| LoweringBasics.text_label(site, class_key(name)),
								),
							}),
						),
					),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Object),
				),
			)
		}
		# The value, then the class read (which takes no bytes or is a value
		# left unread): a boolean in the value's place.
		InstanceOf(name) =>
			if !LoweringBasics.is_value_kind(LoweringBasics.kind_below(state, 1)) {
				phrase = LoweringBasics.kind_phrase(LoweringBasics.kind_below(state, 1))
				LoweringBasics.refusal(site, "`instanceof` of ${phrase}")
			} else {
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(
							site,
							|_| Lowering.lowering_items(
								InstanceTested({
									tested: top_place(1),
									class_label: LoweringBasics.text_label(site, class_key(name)),
								}),
							),
						),
						LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Boolean),
					),
				)
			}
		NewArray => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(EmptyArrayMade({ place: next_place })),
				),
				LoweringBasics.with_top(state, Array(Boxed)),
			),
		)
		AppendItem | AppendSpread(_) => CallLowering.spread_items(site, { state, instruction })
		SpreadFields(_) | PropertiesLeft(_) => CallLowering.spread_items(
			site,
			{ state, instruction },
		)
		CallSpread(_) | CallMethodSpread(_) => CallLowering.spread_items(
			site,
			{ state, instruction },
		)
		SetField(key) => {
			key_label = LoweringBasics.text_label(site, key)
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							FieldStored({
								object: top_place(1),
								value_place: top_place(0),
								key_label,
								room: ObjectLiterals.entry_at(site.code.ops, site.at),
							}),
						),
					),
					LoweringBasics.without_top(state, 1),
				),
			)
		}
		SetProperty(key, _) =>
			match LoweringBasics.kind_below(state, 1) {
				Object | Value | Null | Undefined => {
					value = LoweringBasics.kind_below(state, 0)
					# The runtime's write may add a key, so a loop's kept facts are
					# loaded again after it (LoopInvariants).
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									PropertyWritten({
										field: field_access(
											site,
											{
												kind: LoweringBasics.kind_below(state, 1),
												key,
												down: 1,
											},
										),
										key_label: LoweringBasics.text_label(site, key),
										hash: ObjectTable.key_hash(key),
										receiver: top_place(1),
										value_place: top_place(0),
										refresh: LoopInvariants.refresh(site),
									}),
								),
							),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 2), value),
						),
					)
				}
				kind => LoweringBasics.refusal(
					site,
					"the property `${key}` of ${LoweringBasics.kind_phrase(kind)} written",
				)
			}
		GetIndex(_) if LoweringBasics.kind_below(state, 1) == Int32Items => {
			fast = site.context.versions.fast.get(site.at) ?? crash "Lowering: a fast copy's place"
			exit = side_exit(
				site,
				{
					state,
					fast,
					target: fast.generic,
					piece: "read_exit",
				},
			)
			done = LoweringBasics.inner_label(site, "done")
			# Out of the plan, so `item_access`'s crash fires in an analysis walk too.
			access = item_access(state, { checked, instruction })
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						Int32ItemRead({
							access,
							receiver: top_place(1),
							index: top_place(0),
							hoisted: hoisted_receiver(site, { state, down: 1 }),
							flip: flip_of(site),
							exit: exit_code(site, exit),
							done,
						}),
					),
				),
				falls: Falls(
					LoweringBasics.with_top(
						LoweringBasics.without_top(state, 2),
						LoweringBasics.item_read_kind(Int32Items),
					),
				),
				branch: Branch({ target: exit.target, state: exit.sent }),
				result: GivesNothing,
			})
		}
		SetIndex(_) if LoweringBasics.kind_below(state, 2) == Int32Items => {
			fast = site.context.versions.fast.get(site.at) ?? crash "Lowering: a fast copy's place"
			exit = side_exit(
				site,
				{
					state,
					fast,
					target: fast.generic,
					piece: "write_exit",
				},
			)
			done = LoweringBasics.inner_label(site, "done")
			value = LoweringBasics.kind_below(state, 0)
			int32 = match unconverted.last() {
				Ok(kind) => LoweringBasics.is_int32(kind)
				Err(_) => False
			}
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						Int32ItemWritten({
							access: IndexLowering.access_of(
								state,
								{ checked, instruction },
							).map_err(|_| NoFastWay),
							receiver: top_place(2),
							index: top_place(1),
							value_place: top_place(0),
							int32,
							flip: flip_of(site),
							exit: exit_code(site, exit),
							done,
						}),
					),
				),
				falls: Falls(LoweringBasics.with_top(LoweringBasics.without_top(state, 3), value)),
				branch: Branch({ target: exit.target, state: exit.sent }),
				result: GivesNothing,
			})
		}
		GetIndex(_) if LoweringBasics.holds_numbers(LoweringBasics.kind_below(state, 1)) => {
			# Where kava traps the read and its tests are the trap's, its slow
			# way is the trap's throw (TypedLowering's `read_throw`).
			access = item_access(state, { checked, instruction })
			(made, item) = item_made(LoweringBasics.kind_below(state, 1))
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							NumbersItemRead({
								access,
								receiver: top_place(1),
								index: top_place(0),
								hoisted: hoisted_receiver(site, { state, down: 1 }),
								trap: TypedLowering.read_throw(site, { instruction, state }),
								made,
								way: LoweringBasics.slow_way(site, ""),
							}),
						),
					),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 2), item),
				),
			)
		}
		GetIndex(_) =>
			match LoweringBasics.kind_below(state, 1) {
				Array(Boxed) | String | Object | Value | Null | Undefined => {
					# Where kava traps the read and its tests are the trap's, its
					# slow way is the trap's throw (TypedLowering's `read_throw`).
					access = item_access(state, { checked, instruction })
					item = LoweringBasics.item_read_kind(LoweringBasics.kind_below(state, 1))
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									ItemRead({
										access,
										receiver: top_place(1),
										index: top_place(0),
										hoisted: hoisted_receiver(site, { state, down: 1 }),
										trap: TypedLowering.read_throw(
											site,
											{ instruction, state },
										),
										conversion: index_conversion(site, { state, down: 0 }),
										way: LoweringBasics.slow_way(site, ""),
									}),
								),
							),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 2), item),
						),
					)
				}
				kind => LoweringBasics.refusal(
					site,
					"an index of ${LoweringBasics.kind_phrase(kind)}",
				)
			}
		SetIndex(_) =>
			match LoweringBasics.kind_below(state, 2) {
				Array(Boxed) | Numbers | Integers(_) | Object | Value | Null | Undefined => {
					value = LoweringBasics.kind_below(state, 0)
					written = LoweringBasics.kind_below(state, 2)
					# The runtime's write may append or add a key, so a loop's kept
					# facts are loaded again after it (LoopInvariants). Where kava
					# traps the store, its test runs first (TypedLowering's
					# `store_test`).
					access = item_access(state, { checked, instruction })
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									ItemWritten({
										access,
										receiver: top_place(2),
										index: top_place(1),
										value_place: top_place(0),
										value_kind: value,
										stored: item_stored({ array: written, stored: value }),
										hoisted: hoisted_receiver(site, { state, down: 2 }),
										trap: TypedLowering.store_test(
											site,
											{ instruction, state },
										),
										conversion: index_conversion(site, { state, down: 1 }),
										refresh: LoopInvariants.refresh(site),
										way: LoweringBasics.slow_way(site, ""),
										item_label: LoweringBasics.inner_label(site, "item"),
									}),
								),
							),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 3), value),
						),
					)
				}
				kind => LoweringBasics.refusal(
					site,
					"an index of ${LoweringBasics.kind_phrase(kind)} written",
				)
			}
		# A walk of a Map, a Set or an iterator is live, so only a string is
		# made an array; a counted walk (CountedWalks) of anything else halts
		# the code walk before it is lowered (`is_uncounted_start`), and the
		# program is lowered with its walks as they were.
		IterStart(_) if is_uncounted_start(site, { instruction, state }) =>
			crash "Lowering: an uncounted walk's start is lowered; the code walk halts first"
		IterStart(_) =>
			match LoweringBasics.kind_below(state, 0) {
				Array(_) | Numbers | Integers(_) => Ok(LoweringBasics.falling([], state))
				String =>
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(ItemsListed({ place: top_place(0) })),
							),
							LoweringBasics.with_top(
								LoweringBasics.without_top(state, 1),
								Array(Boxed),
							),
						),
					)
				Value =>
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(WalkStarted({ place: top_place(0) })),
							),
							state,
						),
					)
				kind => {
					phrase = LoweringBasics.kind_phrase(kind)
					LoweringBasics.refusal(site, "a `for ... of` over ${phrase}")
				}
			}
		DestructureItems(_) =>
			match LoweringBasics.kind_below(state, 0) {
				Array(Boxed) => Ok(LoweringBasics.falling([], state))
				String | Value =>
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(ItemsListed({ place: top_place(0) })),
							),
							LoweringBasics.with_top(
								LoweringBasics.without_top(state, 1),
								Array(Boxed),
							),
						),
					)
				kind => {
					phrase = LoweringBasics.kind_phrase(kind)
					LoweringBasics.refusal(
						site,
						"a `for ... of` or an array pattern over ${phrase}",
					)
				}
			}
		ItemOf(position) =>
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(ItemTaken({ place: top_place(0), position })),
					),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Value),
				),
			)
		ItemsFrom(position) =>
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(ItemsSliced({ place: top_place(0), position })),
					),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Array(Boxed)),
				),
			)
		CheckDestructurable(_) =>
			match LoweringBasics.kind_below(state, 0) {
				Object | Array(Boxed) | String | Number | Boolean => Ok(
					LoweringBasics.falling([], state),
				)
				Value =>
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									DestructurableChecked({ place: top_place(0) }),
								),
							),
							state,
						),
					)
				kind => {
					phrase = LoweringBasics.kind_phrase(kind)
					LoweringBasics.refusal(
						site,
						"an object pattern of ${phrase}, which throws in node",
					)
				}
			}
		SkipIfDefined(skip) => OperatorLowering.defined_jump_items(
			site,
			{ state, skip, settles: Defined },
		)
		SkipIfNotUndefined(skip) => OperatorLowering.defined_jump_items(
			site,
			{ state, skip, settles: NotUndefined },
		)
		JumpIfSame(skip) => OperatorLowering.same_jump_items(site, { state, skip })
		ShortIfNullish(skip) => OperatorLowering.nullish_jump_items(site, { state, skip })
		IterNext({ slot, exit }) => {
			target = LoweringBasics.forward(site, exit)
			exit_label = LoweringBasics.place_label(site.context, target)
			walked = LoweringBasics.slot_kind(site, { state, slot, name: "a walk" })?
			# An array laid out raw: its item read by its layout's lowering, a
			# value of its item's kind (within the array's range where the
			# lowering knows one, `raw_item_kind`); a known array's item read
			# boxed, a value, or a number, made the `Integer` it is from an
			# array of whole numbers (`item_made`); any other walk the runtime's.
			walk = match RawArrays.of_kind(walked) {
				Ok(lowering) => {
					step: Raw(lowering.layout),
					item: raw_item_kind(walked, lowering),
				}
				Err(NotRaw) =>
					match walked {
						Array(Boxed) => {
							step: Boxed(KeptDouble),
							item: LoweringBasics.item_read_kind(walked),
						}
						Numbers | Integers(_) => {
							(made, item) = item_made(walked)
							{ step: Boxed(made), item }
						}
						_ => { step: Live, item: Value }
					}
			}
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						WalkStepped({
							slot,
							item_place: next_place,
							exit_label,
							step: walk.step,
						}),
					),
				),
				falls: Falls(LoweringBasics.with_top(state, walk.item)),
				branch: Branch({ target, state }),
				result: GivesNothing,
			})
		}
		PushUndefined => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						ConstantPushed({
							bits: Boxing.undefined_bits.to_u64_wrap(),
							place: next_place,
						}),
					),
				),
				LoweringBasics.with_top(state, Undefined),
			),
		)
		Pop => Ok(LoweringBasics.falling([], LoweringBasics.without_top(state, 1)))
		Duplicate => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						ValueCopied({ from: top_place(0), to: next_place }),
					),
				),
				LoweringBasics.with_top(state, LoweringBasics.kind_below(state, 0)),
			),
		)
		DuplicatePair => {
			second = LoweringBasics.with_top(state, LoweringBasics.kind_below(state, 1))
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							PairDuplicated({
								under: top_place(1),
								top: top_place(0),
								next: next_place,
								above: LoweringBasics.stack_place(site.code, depth + 1),
							}),
						),
					),
					LoweringBasics.with_top(second, LoweringBasics.kind_below(state, 0)),
				),
			)
		}
		Nip => Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						ValueCopied({ from: top_place(0), to: top_place(1) }),
					),
				),
				LoweringBasics.with_top(
					LoweringBasics.without_top(state, 2),
					LoweringBasics.kind_below(state, 0),
				),
			),
		)
		Swap => {
			first = LoweringBasics.with_top(
				LoweringBasics.without_top(state, 2),
				LoweringBasics.kind_below(state, 0),
			)
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							Swapped({ under: top_place(1), top: top_place(0) }),
						),
					),
					LoweringBasics.with_top(first, LoweringBasics.kind_below(state, 1)),
				),
			)
		}
		Rotate => {
			moved = [
				LoweringBasics.kind_below(state, 1),
				LoweringBasics.kind_below(state, 0),
				LoweringBasics.kind_below(state, 2),
			]
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							Rotated({
								third: top_place(2),
								second: top_place(1),
								top: top_place(0),
							}),
						),
					),
					{
						..state,
						stack_kinds: LoweringBasics.without_top(state, 3).stack_kinds.concat(moved),
					},
				),
			)
		}
		LoadLocal(slot) => {
			kind = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							ValueCopied({ from: LoweringBasics.slot_place(slot), to: next_place }),
						),
					),
					LoweringBasics.with_top(state, kind),
				),
			)
		}
		LoadBoxed({ slot, name, at: _ }) if state.slots.get(slot) == Ok(Unready) =>
			Ok(BuiltinLowering.unready_items(site, name))
		LoadBoxed({ slot, name, at: _ }) => {
			kind = LoweringBasics.slot_kind(site, { state, slot, name: "`${name}`" })?
			match site.context.numbers.get(slot) {
				Ok(number) =>
					return Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									ConstantPushed({ bits: number.to_bits(), place: next_place }),
								),
							),
							LoweringBasics.with_top(state, Number),
						),
					)
				Err(_) => {}
			}
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(slot_loaded(site, { slot, to: next_place })),
					),
					LoweringBasics.with_top(state, kind),
				),
			)
		}
		# An unready box's value is `undefined`, read before its check.
		PeekBoxed(slot) if state.slots.get(slot) == Ok(Unready) =>
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							ConstantPushed({
								bits: Boxing.undefined_bits.to_u64_wrap(),
								place: next_place,
							}),
						),
					),
					LoweringBasics.with_top(state, Undefined),
				),
			)
		PeekBoxed(slot) => {
			kind = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(slot_loaded(site, { slot, to: next_place })),
					),
					LoweringBasics.with_top(state, kind),
				),
			)
		}
		StoreLocal(slot) => {
			after = LoweringBasics.written_slot(site, { state, slot })?
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(slot_stored(site, { state, slot })),
					),
					after,
				),
			)
		}
		SetLocal(slot) | SetBoxed(slot) => {
			after = LoweringBasics.written_slot(site, { state, slot })?
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(slot_written(site, { state, slot })),
					),
					LoweringBasics.without_top(after, 1),
				),
			)
		}
		StoreBoxed({ slot, name, kind, at: _ }) => {
			throws = "which throws in node"
			unready = "may be assigned before its declaration has run"
			match kind {
				Fixed => Ok(BuiltinLowering.constant_assigned_items(site))
				SelfName => crash "Lowering: Compile refuses every write to a SelfName"
				Mutable if state.slots.get(slot) == Ok(Unready) =>
					Ok(BuiltinLowering.unready_items(site, name))
				Mutable if state.slots.get(slot) == Ok(Unsure) =>
					LoweringBasics.refusal(site, "`${name}` ${unready}, ${throws}")
				Mutable => {
					after = LoweringBasics.written_slot(site, { state, slot })?
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(slot_written(site, { state, slot })),
							),
							after,
						),
					)
				}
			}
		}
		NewBox(slot) =>
			match state.slots.get(slot) {
				Ok(Ready(Function(_))) => LoweringBasics.refusal(
					site,
					"a function's name is declared again",
				)
				_ => {
					slots = state.slots.set(
						slot,
						Unready,
					) ?? crash "Lowering.instruction_items: a slot of the frame"
					# A slot a closure captures holds a cell (the header).
					made =
						if site.context.cells.contains(slot) {
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									CellMade({ cell: LoweringBasics.slot_place(slot) }),
								),
							)
						} else {
							[]
						}
					Ok(LoweringBasics.falling(made, { ..state, slots }))
				}
			}
		CopyBox(slot) =>
			if site.context.cells.contains(slot) {
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(
							site,
							|_| Lowering.lowering_items(
								CellCopied({ cell: LoweringBasics.slot_place(slot) }),
							),
						),
						state,
					),
				)
			} else {
				Ok(LoweringBasics.falling([], state))
			}
		LoadBuiltin(place) => BuiltinLowering.builtin_items(site, { state, place })
		UpdateLocal({ slot, step }) =>
			match state.slots.get(slot) {
				Ok(Ready(Integer(range))) => {
					stepped = LoweringBasics.integer_stepped(Integer(range), step.delta)
						?? crash "Lowering.instruction_items: integers_made keeps it an Integer"
					Ok(OperatorLowering.integer_update_items(site, { state, slot, step, stepped }))
				}
				_ => LoweringBasics.update_items(site, { state, slot, step })
			}
		UpdateProperty({ key, step }) => LoweringBasics.property_update_items(
			site,
			{ state, key, step },
		)
		# `a[i]++`, `--o[k]` and their kin, the receiver and the key on top:
		# the runtime's read, step and write (`runtime_update_index`), its
		# answer, the old number or the new, in the receiver's place. An array
		# of numbers never reaches here (`numbers_escaping`).
		UpdateIndex(step) =>
			match LoweringBasics.kind_below(state, 1) {
				Array(Boxed) | Object | Value | Null | Undefined => {
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									IndexUpdated({
										receiver: top_place(1),
										index: top_place(0),
										delta: step.delta.to_bits().to_i64_wrap(),
										fixity: step.fixity,
										conversion: index_conversion(site, { state, down: 0 }),
									}),
								),
							),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Number),
						),
					)
				}
				kind => LoweringBasics.refusal(
					site,
					"`++` or `--` of an item of ${LoweringBasics.kind_phrase(kind)}",
				)
			}
		UpdateBoxed({ slot, name: _, kind, step }) =>
			match kind {
				Fixed => Ok(BuiltinLowering.constant_assigned_items(site))
				SelfName => crash "Lowering: Compile refuses every write to a SelfName"
				Mutable =>
					if site.context.cells.contains(slot) {
						CallLowering.cell_update_items(site, { state, slot, step })
					} else {
						# A box no closure captures is its frame slot, an integer
						# slot's `Integer` among them (`is_integer_box`).
						match state.slots.get(slot) {
							Ok(Ready(Integer(range))) => {
								stepped = LoweringBasics.integer_stepped(Integer(range), step.delta)
									?? crash "Lowering.instruction_items: a box's Integer stays one"
								Ok(
									OperatorLowering.integer_update_items(
										site,
										{ state, slot, step, stepped },
									),
								)
							}
							_ => LoweringBasics.update_items(site, { state, slot, step })
						}
					}
			}
		AppendLocal({ slot, at }) => {
			match appended_integer(
				site,
				{
					state,
					slot,
					at,
					right: kind_under(state, 0),
				},
			) {
				Ok(answer) => return Ok(
					TypedLowering.appended_integer_items(site, { state, slot, answer }),
				)
				Err(NotInteger) => {}
			}
			held = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
			if held != Number or LoweringBasics.kind_below(state, 0) != Number {
				return BuiltinLowering.appended_items(site, { state, slot, held })
			}
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| Lowering.lowering_items(
							NumberAddedToSlot({
								slot_place: LoweringBasics.slot_place(slot),
								top: top_place(0),
							}),
						),
					),
					state,
				),
			)
		}
		Unary(BitNot, _) => OperatorLowering.bitwise_not_items(site, state)
		# `-` of an `Integer` is `neg` in its place, exact within ±2^53; a trap
		# kava found at it is TypedLowering's `trap_lowering`'s, after.
		Unary(Negate, at) =>
			match negated_integer(site, { operand: LoweringBasics.kind_below(state, 0), at }) {
				Ok(kind) => {
					after = LoweringBasics.with_top(LoweringBasics.without_top(state, 1), kind)
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									IntegerNegated({ place: top_place(0) }),
								),
							),
							after,
						),
					)
				}
				Err(NotInteger) => OperatorLowering.unary_items(site, { state, operator: Negate })
			}
		Unary(operator, _) => OperatorLowering.unary_items(site, { state, operator })
		Binary(operator, _) if LoweringBasics.is_bitwise(operator) =>
			OperatorLowering.bitwise_items(site, { state, operator, checked })
		Binary(operator, _) if is_integer_test(operator) and integers_on_top(state) =>
			Ok(OperatorLowering.integer_compared_items(site, { state, operator }))
		Binary(operator, at) => {
			# An integer `**` is its type's power routine (TypedLowering's
			# `powered_items`, IntegerPower.roc's steps).
			if operator == Power {
				match TypedLowering.powered_items(site, { state, at }) {
					Ok(powered) => return Ok(powered)
					Err(NotPowered) => {}
				}
			}
			left = LoweringBasics.kind_below(state, 1)
			right = LoweringBasics.kind_below(state, 0)
			# A `%` that shares its `divTrunc`'s `idiv` takes the remainder the
			# call kept one place above the two operands, into the first's place.
			match TypedLowering.shared_remainder(site, { at: site.at, left, right }) {
				Ok(answer) => {
					kept = LoweringBasics.stack_place(site.code, depth)
					first = LoweringBasics.stack_place(site.code, depth - 2)
					after = LoweringBasics.with_top(
						LoweringBasics.without_top(state, 2),
						answer.kind,
					)
					return Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(RemainderMoved({ kept, first })),
							),
							after,
						),
					)
				}
				Err(NotShared) => {}
			}
			match LoweringBasics.integer_arithmetic({ operator, left, right }) {
				Ok(kind) => Ok(
					OperatorLowering.integer_arithmetic_items(
						site,
						{ state, operator, kind, checked },
					),
				)
				Err(NotInteger) =>
					match TypedLowering.trapped_integer(site, { operator, at, left, right }) {
						Ok(answer) => Ok(
							TypedLowering.trapped_integer_items(site, { state, operator, answer }),
						)
						Err(NotInteger) => OperatorLowering.binary_items(
							site,
							{ state, operator, checked },
						)
					}
			}
		}
		Jump(skip) => {
			target = LoweringBasics.forward(site, skip)
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						Jumped({ target: LoweringBasics.place_label(site.context, target) }),
					),
				),
				falls: Ends,
				branch: Branch({ target, state }),
				result: GivesNothing,
			})
		}
		Loop(back) => {
			target = site.at + 1 - back
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(
						Jumped({ target: LoweringBasics.place_label(site.context, target) }),
					),
				),
				falls: Ends,
				branch: Branch({ target, state }),
				result: GivesNothing,
			})
		}
		JumpIfFalse(skip) => OperatorLowering.test_jump_items(
			site,
			{
				state,
				skip,
				condition: E,
				kept: Dropped,
			},
		)
		SkipIfFalsy(skip) => OperatorLowering.test_jump_items(
			site,
			{
				state,
				skip,
				condition: E,
				kept: Kept,
			},
		)
		SkipIfTruthy(skip) => OperatorLowering.test_jump_items(
			site,
			{
				state,
				skip,
				condition: Ne,
				kept: Kept,
			},
		)
		MethodLookup(name, looked_at) =>
			match (LoweringBasics.kind_below(state, 0), name) {
				# KavaScript's `take`, a Map's or an Array's (BuiltinLowering's
				# `take_items`); JavaScript's own `o.take` is a method call.
				(_, "take") if site.context.takes.contains(looked_at) =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(Console, "log") => Ok(
					LoweringBasics.falling([], LoweringBasics.with_top(state, Log)),
				)
				(Numbers, "push") | (Integers(_), "push") =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				# A number's `toString` (BuiltinLowering's `NumberTexted`), and a
				# string's, the string itself.
				(Number, "toString") | (Integer(_), "toString") | (String, "toString") =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(held, method) if takes_raw_method(held, method) =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(Array(Boxed), _) if BuiltinLowering.array_methods.contains(name) =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(Value, _) if BuiltinLowering.array_methods.contains(name) =>
					Ok(deferred_lookup_items(site, { state, name }))
				(Array(Boxed), _) if BuiltinLowering.iterator_methods.contains(name) =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(Value, _) if BuiltinLowering.collection_methods.contains(name) =>
					Ok(deferred_lookup_items(site, { state, name }))
				(String, _) if BuiltinLowering.string_methods.contains(name) =>
					Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Method(name))))
				(Value, _) if BuiltinLowering.string_methods.contains(name) =>
					Ok(deferred_lookup_items(site, { state, name }))
				(Static(owner), _) if BuiltinLowering.is_looked_up(site, { owner, name }) =>
					Ok(
						LoweringBasics.falling(
							[],
							LoweringBasics.with_top(state, StaticMethod({ owner, name })),
						),
					)
				(Object, _) | (Value, _) | (Null, _) | (Undefined, _) => {
					kind = LoweringBasics.kind_below(state, 0)
					reader = property_reader(site, name)
					# A method's name read in line from the instance's class's table
					# (MethodTables' header), as the runtime's method read reads it.
					is_instance_kind = kind == Object or kind == Value
					reads_table = reader == ObjectTable.get_method_hashed and is_instance_kind
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									MethodRead({
										receiver: top_place(0),
										receiver_kind: kind,
										key_label: LoweringBasics.text_label(site, name),
										hash: ObjectTable.key_hash(name),
										reader,
										result: next_place,
										table: match site.context.methods.places.get(name) {
											Ok(places) if reads_table =>
												Table({
													guesses: FieldSlots.guesses_of(site, places),
													way: LoweringBasics.slow_way(site, "method"),
												})
											_ => NoTable
										},
									}),
								),
							),
							LoweringBasics.with_top(state, Value),
						),
					)
				}
				(kind, _) => {
					phrase = LoweringBasics.kind_phrase(kind)
					LoweringBasics.refusal(
						site,
						"the method `${name}` of ${phrase} is not compiled yet",
					)
				}
			}
		CallMethod({ name: key, site: { count, written: _, at: _ } }) =>
			match LoweringBasics.kind_below(state, count) {
				Log => BuiltinLowering.log_items(site, { state, count })
				Method(name) => BuiltinLowering.array_method_items(site, { state, name, count })
				StaticMethod({ owner, name }) =>
					BuiltinLowering.static_call_items(site, { state, count, owner, name })
				Value => CallLowering.method_call_items(site, { state, count, key })
				kind => LoweringBasics.refusal(
					site,
					"a method call of ${LoweringBasics.kind_phrase(kind)} is not compiled yet",
				)
			}
		Call({ count, written: _, at: _ }) => CallLowering.call_items(site, { state, count })
		# `o[k](...)`: what the key reads, called with `o` as the receiver.
		CallIndexed({ count, written: _, at: _ }) => {
			call = { state, count, taken: count + 2 }
			CallLowering.value_call_items(site, call)
		}
		Return => {
			kind = LoweringBasics.kind_below(state, 0)
			if !LoweringBasics.is_value_kind(kind) {
				return LoweringBasics.refusal(
					site,
					"a function returns ${LoweringBasics.kind_phrase(kind)}",
				)
			}
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(Returned({ place: top_place(0) })),
				),
				falls: Ends,
				branch: NoBranch,
				result: Gives(kind),
			})
		}
		# The timers run once the program's own code is done.
		Finish => {
			Ok({
				statements: LoweringBasics.site_items(site, |_| Lowering.lowering_items(Finished)),
				falls: Ends,
				branch: NoBranch,
				result: GivesNothing,
			})
		}
		MakeClosure({ code: made, captures, definition: _ }) =>
			if site.context.statics.contains(made) {
				Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Function(made))))
			} else {
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(
							site,
							|_| Lowering.lowering_items(
								ClosureMade({
									made,
									captures: captures.map(
										|slot|
											if site.context.cells.contains(slot) {
												Cell(slot)
											} else {
												NoCell
											},
									),
									place: next_place,
								}),
							),
						),
						LoweringBasics.with_top(state, Closure(made)),
					),
				)
			}
		# `parseInt` and `isNaN`, which the front end declares nowhere (the VM
		# has neither), are the functions BuiltinLowering's
		# `conversion_call_items` compiles.
		MissingName({ name, at: _ }) if name == "parseInt" or name == "isNaN" =>
			Ok(LoweringBasics.falling([], LoweringBasics.with_top(state, Static(name))))
		MissingName({ name, at: _ }) => BuiltinLowering.undeclared_items(site, { state, name })
		ThrowUnready({ name, at: _ }) => Ok(BuiltinLowering.unready_items(site, name))
		ThrowConstant(_) | UpdateFixed(_) => Ok(BuiltinLowering.constant_assigned_items(site))
		Refuse(why) => LoweringBasics.refusal(site, why)
		EnterTry({ handler, kind }) => CallLowering.try_items(
			site,
			{ state, skip: handler, handling: kind },
		)
		LeaveTry =>
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(site, |_| Lowering.lowering_items(TryLeft)),
					state,
				),
			)
		Throw(_) | Rethrow => {
			kind = LoweringBasics.kind_below(state, 0)
			if !LoweringBasics.is_value_kind(kind) {
				return LoweringBasics.refusal(
					site,
					"a throw of ${LoweringBasics.kind_phrase(kind)}",
				)
			}
			Ok({
				statements: LoweringBasics.site_items(
					site,
					|_| Lowering.lowering_items(Thrown({ place: top_place(0) })),
				),
				falls: Ends,
				branch: NoBranch,
				result: GivesNothing,
			})
		}
		Construct({ count, callee: _, at: _ }) =>
			match LoweringBasics.kind_below(state, count) {
				ErrorClass(name) if count <= 1 => BuiltinLowering.error_items(
					site,
					{ state, count, name },
				)
				CollectionClass(name) if count <= 1 => {
					given =
						if count == 0 {
							NoArgument
						} else if LoweringBasics.is_value_kind(
							LoweringBasics.kind_below(state, 0),
						) {
							Argument(top_place(0))
						} else {
							phrase = LoweringBasics.kind_phrase(LoweringBasics.kind_below(state, 0))
							return LoweringBasics.refusal(site, "`new ${name}` of ${phrase}")
						}
					collection = if name == "Map" {
						MapMade
					} else {
						SetMade
					}
					Ok(
						LoweringBasics.falling(
							LoweringBasics.site_items(
								site,
								|_| Lowering.lowering_items(
									CollectionMade({
										given,
										collection,
										place: LoweringBasics.stack_place(
											site.code,
											depth - count - 1,
										),
									}),
								),
							),
							LoweringBasics.with_top(
								LoweringBasics.without_top(state, count + 1),
								Value,
							),
						),
					)
				}
				kind => LoweringBasics.refusal(
					site,
					"`new` of ${LoweringBasics.kind_phrase(kind)} is not compiled yet",
				)
			}
	}
}

## Whether lowering a program keeps an array of numbers as `Numbers`: its
## code with them is longer or shorter than its code without, for the
## expects.
keeps_numbers : List(Str) -> Bool
keeps_numbers = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "Lowering.keeps_numbers: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Lowering.keeps_numbers: a program that compiles"
	}
	plain = items_with_numbers(
		program,
		{ arrays: AnyItems, versions: plain_versions_of(program) },
	) ?? crash "Lowering.keeps_numbers: it lowers"
	match items_with_numbers(
		program,
		{ arrays: NumberItems, versions: plain_versions_of(program) },
	) {
		Ok(items) => items.statements.len() != plain.statements.len()
		Err(_) => False
	}
}

## An array of number literals, pushed and written with numbers, passed to a
## function called directly and read there: kept.
expect keeps_numbers([
	"function sum(a) {",
	"  let t = 0; let i = 0;",
	"  while (i < a.length) { t = t + a[i]; i = i + 1; }",
	"  return t;",
	"}",
	"function main() {",
	"  const a = [1, 2]; a.push(3); a[0] = 5;",
	"  console.log(sum(a), a);",
	"}",
	"main();",
])

## An empty array grown by a function's pushes: kept.
expect keeps_numbers([
	"function grow(a) { a.push(1); a.push(2); }",
	"function main() { const a = []; grow(a); console.log(a[0] + a[1]); }",
	"main();",
])

## A string pushed: not kept.
expect !keeps_numbers(
	["function main() { const a = [1, 2]; a.push(\"x\"); console.log(a[0]); }", "main();"],
)

## A write of a value of unknown kind: not kept.
expect !keeps_numbers([
	"function main() {",
	"  const o = { k: 1 }; const a = [1]; a[0] = o.k;",
	"  console.log(a[0]);",
	"}",
	"main();",
])

## Stored in an object, where code could store anything in it: not kept.
expect !keeps_numbers([
	"function main() {",
	"  const a = [1]; const o = { a }; o.a.push(\"x\");",
	"  console.log(a[0]);",
	"}",
	"main();",
])

## Passed to a function that is also given an array of strings: not kept.
expect !keeps_numbers([
	"function first(a) { return a[0]; }",
	"function main() { console.log(first([1]), first([\"x\"])); }",
	"main();",
])

## Captured by a closure, which could write through its cell: not kept.
expect !keeps_numbers([
	"function main() {",
	"  const a = [1]; const f = () => a.push(\"x\"); f();",
	"  console.log(a[0]);",
	"}",
	"main();",
])

## Whether lowering a program keeps an array literal of whole numbers as
## `Integers`: it lowers with them, and its code is longer or shorter than
## its code with arrays of doubles, for the expects.
keeps_integers : List(Str) -> Bool
keeps_integers = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "Lowering.keeps_integers: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Lowering.keeps_integers: a program that compiles"
	}
	doubles = items_with_numbers(
		program,
		{ arrays: NumberItems, versions: plain_versions_of(program) },
	) ?? crash "Lowering.keeps_integers: it lowers"
	match items_with_numbers(
		program,
		{ arrays: IntegerItems, versions: plain_versions_of(program) },
	) {
		Ok(items) => items.statements.len() != doubles.statements.len()
		Err(_) => False
	}
}

## Read by index and walked, written and pushed with Integers within the
## literal's range, printed, and passed to a function called directly: kept.
expect keeps_integers([
	"function written(a) { a[0] = 3; a[1] = a[2]; a.push(a[0]); return a[0] + a[1]; }",
	"function main() {",
	"  const a = [1, 2, 3]; let s = 0;",
	"  for (const x of a) s = s + x % 2;",
	"  console.log(written(a), s, a);",
	"}",
	"main();",
])

## A write outside the literal's range: not kept.
expect !keeps_integers(
	["function main() { const a = [1, 2, 3]; a[1] = 100; console.log(a[1] % 7); }", "main();"],
)

## Two literals of different ranges given to one parameter: not kept.
expect !keeps_integers([
	"function first(a) { return a[0] % 3; }",
	"function main() { console.log(first([1, 2]), first([4, 5])); }",
	"main();",
])

## How many conversions between a double and an integer (`cvttsd2si`,
## `cvtsi2sd`) a program's own code holds, the runtime's routines left out,
## for the expects: a place's label, and every label of an instruction's
## pieces, starts with `code_`.
conversions_in_code : List(Str) -> U64
conversions_in_code = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(
		src,
		Core,
	) ?? crash "Lowering.conversions_in_code: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Lowering.conversions_in_code: a program that compiles"
	}
	statements = Lowering.program_items(program) ?? crash "Lowering.conversions_in_code: it lowers"
	var $in_code = False
	var $count = 0
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$in_code = label.starts_with("code_")
			}
			Instruction(Cvttsd2si(_)) | Instruction(Cvtsi2sd(_)) if $in_code => {
				$count = $count + 1
			}
			_ => {}
		}
	}
	$count
}

## A counter that a length bounds, stepped by 1, indexes an array of numbers
## with no conversion at all: the counter, the length and the index are
## integers, and the sum is a double.
expect conversions_in_code([
	"function sum(a) {",
	"  const n = a.length; let t = 0; let i = 0;",
	"  while (i < n) { t = t + a[i]; i = i + 1; }",
	"  return t;",
	"}",
	"function main() { const a = [1.5, 2]; console.log(sum(a)); }",
	"main();",
]) == 0

## How many calls of the runtime's routines a program's own code holds, as
## `conversions_in_code` counts, for the expects: the op of `nibble.js`
## walked over the places given.
places_walked : Str -> U64
places_walked = |places| {
	src = Str.join_with(
		[
			"function f(p, places) {",
			"  let s = 0;",
			"  for (const place of places) s = s + Math.floor(p / place) % 4;",
			"  return s;",
			"}",
			"function main() { const places = [${places}]; console.log(f(4095, places)); }",
			"main();",
		],
		"\n",
	)
	tree = Parser.program_of(src, Core) ?? crash "Lowering.places_walked: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Lowering.places_walked: a program that compiles"
	}
	statements = Lowering.program_items(program) ?? crash "Lowering.places_walked: it lowers"
	var $in_code = False
	var $count = 0
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$in_code = label.starts_with("code_")
			}
			CallTo(label) if $in_code and label.starts_with("runtime_") => {
				$count = $count + 1
			}
			_ => {}
		}
	}
	$count
}

## An array of whole numbers reads its items as `Integer`s, so the floored
## quotient and its remainder are integer arithmetic, with no call of
## `Math.floor`'s routine or `%`'s: fewer calls than when one item is a
## fraction and the array is of doubles.
expect places_walked("64, 16, 4, 1") < places_walked("64, 16, 4, 1.5")

## The same counter stepped by a half takes a fraction: it is demoted to a
## double, so the length is made one to be compared, and the index made an
## integer again.
expect conversions_in_code([
	"function sum(a) {",
	"  const n = a.length; let t = 0; let i = 0;",
	"  while (i < n) { t = t + a[i]; i = i + 0.5; }",
	"  return t;",
	"}",
	"function main() { const a = [1, 2]; console.log(sum(a)); }",
	"main();",
]) >= 2

## The conversions of a function that counts to its parameter `k`, called
## with `k` from each of the `calls`.
counted_to : Str -> U64
counted_to = |calls|
	conversions_in_code([
		"function steps(k) {",
		"  let t = 0;",
		"  for (let j = 0; j < k; j++) t = t + j % 3;",
		"  return t;",
		"}",
		"function main() { console.log(${calls}); }",
		"main();",
	])

## A parameter every call passes an `Integer` is one, so the counter tested
## against it stays one: fewer conversions than when a call passes a fraction,
## which leaves `k` a double and demotes the counter.
expect counted_to("steps(4), steps(9)") < counted_to("steps(4), steps(9.5)")

## The conversions of a loop that indexes an array of doubles by the result
## of an inlined leaf whose last return is `last`.
leaf_indexed : Str -> U64
leaf_indexed = |last|
	conversions_in_code([
		"function bucket(n) { if (n < 10) return 0; if (n < 100) return 1; return ${last}; }",
		"function main() {",
		"  const w = [1.5, 2.5, 3.5];",
		"  let t = 0;",
		"  for (let i = 0; i < 200; i++) t = t + w[bucket(i)];",
		"  console.log(t);",
		"}",
		"main();",
	])

## An inlined leaf's returns meet in a slot of their own (Inlining's
## `leaf_body`), so a leaf whose every return is an `Integer` gives one,
## and the index needs no conversion: fewer than when one return is a
## fraction, which makes the result a double.
expect leaf_indexed("2") < leaf_indexed("2.5")

## The conversions of a loop over `i` of 0 to 5 whose body is `line`, which
## may index an array of doubles by `(i - 1) % 2`.
apart_indexed : Str -> U64
apart_indexed = |line|
	conversions_in_code([
		"function f(w) {",
		"  let t = 0;",
		"  for (let i = 0; i < 6; i++) { ${line} }",
		"  return t;",
		"}",
		"function main() { console.log(f([1.5, 2.5])); }",
		"main();",
	])

## Where `i === 0` fails, `i` of 0 to 5 is 1 to 5 (OperatorLowering's
## `narrowed_apart`), so `(i - 1) % 2` is an `Integer` index; where
## `i === 3` fails nothing is dropped, `i - 1` may be -1, and `%` of it
## is a double.
expect
	apart_indexed("if (i === 0) t = t + 100; else t = t + w[(i - 1) % 2];")
		< apart_indexed("if (i === 3) t = t + 100; else t = t + w[(i - 1) % 2];")

## Where `i !== 0` holds, the same: `!==`'s true way narrows as `===`'s
## false way does.
expect
	apart_indexed("if (i !== 0) t = t + w[(i - 1) % 2]; else t = t + 100;")
		< apart_indexed("if (i !== 3) t = t + w[(i - 1) % 2]; else t = t + 100;")

## Where `i !== 3` fails, `i` is 3, as where `i === 3` holds: `i - 3` is 0
## and `%` of it an `Integer`, but `i - 4` is -1, whose `%` is a double.
expect
	apart_indexed("if (i !== 3) t = t + 1; else t = t + w[(i - 3) % 2];")
		< apart_indexed("if (i !== 3) t = t + 1; else t = t + w[(i - 4) % 2];")

## The conversions of a loop shaped as the Nibble machine's step, `op === 2
## && i === 0` and then `second`, whose way indexes an array of doubles by
## `(i - 1) % 2`.
threaded_indexed : Str -> U64
threaded_indexed = |second|
	conversions_in_code([
		"function f(w) {",
		"  let t = 0;",
		"  for (let i = 0; i < 4; i++) {",
		"    const op = (i + 2) % 3;",
		"    if (op === 2 && i === 0) t = t + 100;",
		"    else if (${second}) t = t + w[(i - 1) % 2];",
		"  }",
		"  return t;",
		"}",
		"function main() { console.log(f([1.5, 2.5])); }",
		"main();",
	])

## The first `op === 2`'s false way lands on the same test, so it is
## threaded past it (EqualityThreading.roc), and `(i - 1) % 2` is reached
## only from `i === 0`'s false way, where `i` is 1 to 3: an `Integer` index.
## Another constant keeps the join, where `i` may be 0, and `%` of `i - 1`
## is a double.
expect threaded_indexed("op === 2") < threaded_indexed("op === 3")

## The conversions of a loop that indexes an array of doubles by `i % 2`
## plus `term`, which is made while `i % 2` waits on the stack.
index_under : Str -> U64
index_under = |term|
	conversions_in_code([
		"function main() {",
		"  const w = [1.5, 2.5, 3.5, 4.5, 5.5];",
		"  let t = 0;",
		"  for (let i = 0; i < 8; i++) t = t + w[i % 2 + ${term}];",
		"  console.log(t);",
		"}",
		"main();",
	])

## A load of a builtin (`Math`) and a method's lookup (`.floor`) read
## nothing below them, so the `Integer` waiting under `Math.floor`'s call
## stays one, as under a shift: no more conversions than `i >> 2` makes.
expect index_under("Math.floor(i / 3)") == index_under("(i >> 2)")

## A recursion that steps its parameter settles, its range widened.
expect conversions_in_code([
	"function down(n) { if (n === 0) return 0; return 1 + down(n - 1); }",
	"console.log(down(10));",
]) < 10

## A refusal's words when an array of whole numbers may take a number
## outside its range (`integer_items_widened`).
integers_widened_text : Str
integers_widened_text = "an array of whole numbers may take another number here"

## A refusal's words when an array of numbers reaches a parameter that
## may hold another value.
numbers_escape_text : Str
numbers_escape_text = "an array of numbers is passed where a parameter may hold another value"

## A refusal's words when a counted walk (CountedWalks) is over a value not
## known to be an array.
uncounted_walk_text : Str
uncounted_walk_text = "a counted `for ... of` over a value not known to be an array"

## A refusal as a halt.
refusal_halt : [Refused(Str)] -> Halt
refusal_halt = |refused|
	match refused {
		Refused(why) => Refused(why)
	}

## Whether the instruction at `site` starts a counted walk (CountedWalks)
## of a value, on top of `state`, not known to be an array: the one
## decision, which halts the code walk there (`UncountedWalk`) before the
## instruction is lowered.
is_uncounted_start : LoweringBasics.Site,
{
	instruction : Bytecode.Op,
	state : LoweringBasics.State,
} -> Bool
is_uncounted_start = |site, { instruction, state }|
	match instruction {
		IterStart(_) if !site.skipped.contains(site.at) =>
			CountedWalks.is_counted_start(site.code, site.at) and !is_walked_array(state)
		_ => False
	}

## Whether js-x86 refuses a program's text and its analysis types it: a
## refusal of x86's own (LoweringBasics.Limits), for the expects.
x86_alone_refuses : Str -> Bool
x86_alone_refuses = |src| {
	tree = Parser.program_of(src, Core) ?? crash "Lowering.x86_alone_refuses: a program that parses"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "Lowering.x86_alone_refuses: a program that compiles"
	}
	Lowering.program_lowering(program).is_err() and Lowering.program_analysis(program).is_ok()
}

## A text that isn't ASCII, and `Math.random` and `Math.sin`, are x86's own
## refusals: the analysis types each program.
expect x86_alone_refuses("console.log(\"é\".length);")

## `Math.random` is x86's own refusal, not the analysis's.
expect x86_alone_refuses("let x = Math.random(); console.log(x < 1);")

## `Math.sin` is x86's own refusal, not the analysis's.
expect x86_alone_refuses("console.log(Math.sin(1) < 1);")

## A refusal of the analysis's is both's.
expect !x86_alone_refuses("let a = [1]; a.flat(); console.log(a[0]);")

## A code's context as `items_passes` holds a taken walk's two contexts
## equal (`Taken`): the program's codes left out, which versioning changes,
## and the versions' `flip`, which the unversioned lowering never sets.
context_compared : LoweringBasics.Context -> LoweringBasics.Context
context_compared = |context| {
	..context,
	program: { ..context.program, codes: [] },
	versions: { ..context.versions, flip: False },
}
