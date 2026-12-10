## This module holds what every part of the x86-64 lowering shares: the
## kinds it knows before the program runs (`Kind`, `Slot`, `State`), what
## lowering one function knows of the rest (`Context`, `Site`), what an
## instruction lowers to (`Lowered`), the labels of codes and texts, a
## refusal naming its function and place, and the frame and stack basics:
## a slot's and a stack place's address, the stack's top kinds, a copy, a
## constant, a slot read and written, a truth test, a number checked.
##
## It stands apart from Lowering because Lowering is being split into
## families of instructions (the closure analysis, the operators, the
## builtins, the calls), each a module of its own that Lowering imports and
## that uses these too: a module they all import, and that imports none of
## them, is the one place the basics can live without a cycle.
import js.Ast
import js.Bytecode
import kava.KavaProved
import kava.KavaTypingProved
import Assembly
import Boxing
import Emit
import IntegerSlots
import ItemLayouts
import ObjectTable
import Remarks
import Runtime
import X86

LoweringBasics :: [].{

	## The order of two places by number (a code's, a loop head's, a unit's):
	## the one comparator the lowering's sorts of numbers share.
	place_order : U64, U64 -> [Before, Same, After]
	place_order = |one, other|
		if one < other {
			Before
		} else if one > other {
			After
		} else {
			Same
		}

	## What a slot or a place on the stack holds, known before the program runs.
	## A value's kind (`Number` to `Value`, whose bits are a value's boxed bits,
	## `Boxing.roc`; `Closure(code)` a function value whose code is known), or
	## what takes no bytes: a function known before the program runs by its
	## code, `console`, its `log`, and a method looked up by name on a value.
	Kind : [
		Number,
		# A whole number kept as an integer, not a double, between `low` and
		# `high`, both within ±2^53 (x86/README.md, "An integer kind"): never
		# -0, NaN or an infinity, and exactly a double when converted.
		Integer({ low : I64, high : I64 }),
		Boolean,
		Undefined,
		Null,
		String,
		# An array, its items laid out as `ItemLayouts.ItemLayout` says: the layout
		# is part of the kind, so two arrays of different layouts are two kinds,
		# which meet as a `Value` (`met_kind`), and no code that reads an
		# array's items by one layout is handed an array of another.
		Array(ItemLayouts.ItemLayout),
		# An array that holds only numbers for good (`Lowering`'s
		# `NUMBER-ONLY ARRAYS`): its items read as numbers.
		Numbers,
		# An array of numbers whose items are whole numbers between `low` and
		# `high` for good (`Lowering`'s `INTEGER ARRAYS`, the one home of an
		# array's item range), its items `laid` as doubles in a boxed array
		# (`Boxed`) or as an `i64[]`'s words (`Words64`, x86/ARRAY_LAYOUTS.md,
		# §4a): its items read as `Integer`s.
		Integers(
			{
				low : I64,
				high : I64,
				laid : [Boxed, Words64],
			},
		),
		# An array, in a versioned loop's fast copy alone, whose header said
		# Int32 when the fast copy last tested it, and that nothing since could
		# have lowered (`Versioning`'s header): its items read as `Integer`s of
		# 32 bits, and a store of one keeps the kind with no code.
		Int32Items,
		Object,
		Value,
		Closure(U64),
		Function(U64),
		Console,
		Log,
		Method(Str),
		ErrorClass(Str),
		# `Map` or `Set`, which `new` makes one of.
		CollectionClass(Str),
		# `setTimeout`, `setInterval`, `clearTimeout` or `clearInterval`.
		TimerFunction(Str),
		Static(Str),
		StaticMethod({ owner : Str, name : Str }),
		# One of KavaScript's conversions (`toI32`, `divTrunc`, ...), by its
		# name and the place its trap is found by (TypedLowering.roc).
		Conversion({ name : Str, at : Ast.Where }),
	]

	## A slot holds a value of its kind once its declaration has run: on every
	## way here (`Ready`), on none (`Unready`, which a read or a write throws
	## node's ReferenceError for), or on some (`Unsure`, refused).
	Slot : [Unready, Unsure, Ready(LoweringBasics.Kind)]

	## The kinds at one instruction: each slot's, and the stack's, bottom first.
	State : { slots : List(LoweringBasics.Slot), stack_kinds : List(LoweringBasics.Kind) }

	## Where each function's code is made: the code that makes it and the slots
	## of that code's frame its closure captures, in order.
	Maker : {
		parent : U64,
		captures : List(U64),
		name : Str,
		form : Ast.Form,
		# Where the function is written, which names one that has no name.
		at : Ast.Where,
	}

	## What `held_function` reads: the program, where each code is made, and
	## the codes known before the program runs.
	Known : {
		program : Bytecode.Program,
		makers : Dict(U64, LoweringBasics.Maker),
		statics : List(U64),
	}

	## What lowering one function needs to know of the rest.
	Context : {
		program : Bytecode.Program,
		makers : Dict(U64, LoweringBasics.Maker),
		statics : List(U64),
		escaped_codes : List(U64),
		# The slots of this code's frame that hold a cell's address.
		cells : List(U64),
		# The cells that hold one number for good, captured or the code's own,
		# with the number (`KnownFunctions.held_numbers`).
		numbers : Dict(U64, F64),
		# The function known before the program runs that each captured slot
		# holds, the functions this code declares at its start (each with its
		# slot), and the places of those declarations, which make no code:
		# found once for every pass (`Lowering.held_slots`).
		held : Dict(U64, U64),
		declared : List((U64, U64)),
		skipped : List(U64),
		# Whether the program has a `try` anywhere, which keeps every value of
		# every frame in the frame (`Registers.roc`).
		trying : Bool,
		# Which array literals are made `Numbers` or `Integers`.
		arrays : LoweringBasics.ArrayRule,
		returns : Dict(U64, LoweringBasics.Kind),
		parameters : Dict(U64, List(LoweringBasics.Kind)),
		literals : Dict(Str, U64),
		# The places an instance's entries are expected to hold each field at
		# (`FieldSlots.field_slots`).
		field_slots : Dict(Str, List(U64)),
		# The places a class's table is expected to hold each key at, and the
		# codes it may hold there (`MethodTables.method_tables`).
		methods : LoweringBasics.MethodGuesses,
		# The loops of this code placed twice (`Versioning`).
		versions : LoweringBasics.Versions,
		index : U64,
		# Whether x86's own refusals are made (`Limits`).
		limits : LoweringBasics.Limits,
		# KavaScript's owned appends in this code and the slots they append
		# to (OwnedLowering.roc); none for JavaScript.
		owned : LoweringBasics.Owned,
		# KavaScript's traps, by their places in the program (TypedLowering.roc);
		# none for JavaScript.
		traps : List(LoweringBasics.Trap),
		# The slots of this code that keep a typed integer as an `Integer`,
		# each with its type's range (IntegerSlots.roc, `integer_slot_range`):
		# a versioned loop's twins of them among them (Versioning's `twins`);
		# none for JavaScript or in a program with a `try`. The walk never
		# demotes one (Lowering's `code_items` stops if it would).
		integer_slots : List(IntegerSlots.Whole),
		# The kinds kava's types prove each code's parameters hold, by the
		# code (`Signature`), `Value` for one they leave untyped; none for
		# JavaScript, or a code with no signature.
		typed_codes : List(List(LoweringBasics.Kind)),
		# Each code's parameters' intervals at entry that a proved `requires`
		# narrows (`Signature`'s `required_range`), by the code, as
		# `typed_codes`; `Err(TypeOnly)` for each other parameter.
		entry_codes : List(List(Try(IntegerSlots.TypeRange, [TypeOnly]))),
		# The kinds kava's types prove of the values operations, cells and
		# `for ... of` items give (`ProvedKinds`); none for JavaScript.
		proved_kinds : LoweringBasics.ProvedKinds,
		# KavaScript's `take` calls, by their call's place; none for
		# JavaScript, whose `o.take(...)` is an ordinary method call.
		takes : List(Ast.Where),
		# The index sums whose range test moves into their item read's cold
		# way, each by its operator's place, and the hoisted products whose
		# range test moves there too, each by its `*`'s place
		# (TypedLowering's `index_sums_of`); none for JavaScript.
		index_sums : Set(U64),
		product_sums : Set(U64),
		# The chains of sums whose range tests move to the length compare that
		# ends them, each operator's place to the compare's (the same).
		compared : Dict(U64, U64),
		# The `%`s that share a `divTrunc`'s `idiv`, each by its place, with the
		# place its trap names (TypedLowering's `remainder_pairs_of`).
		remainder_pairs : Dict(U64, Ast.Where),
		# Whether this walk writes code (Lowering's `Emitting`): an analysis
		# walk runs the state transfers alone, and asks no emitter
		# (`site_items`).
		emitting : Bool,
	}

	## What KavaScript's rules proved, for the lowering: each owned append's
	## `+` (OwnedLowering.roc), each trap (TypedLowering.roc), each typed
	## function's parameters (`Signature`), the kinds of the values its
	## operations, cells and items give (`ProvedKinds`), and the declaration
	## places kava proves an integer, each with its type's range
	## (`kava_integers`; IntegerSlots.roc reads them); and the slots inlined
	## bodies' parameters took (`InlinedParameter`), which Inlining.roc
	## finds, for the lowering to give each its proved integer type.
	Proved : {
		appends : List(Ast.Where),
		takes : List(Ast.Where),
		traps : List(LoweringBasics.Trap),
		signatures : List(LoweringBasics.Signature),
		kinds : LoweringBasics.ProvedKinds,
		integers : Dict(Ast.Where, IntegerSlots.TypeRange),
		inlined_parameters : List(LoweringBasics.InlinedParameter),
	}

	## A slot of a caller's frame that an inlined body's parameter took
	## (Inlining.roc): the caller's code, the slot, the callee's code and
	## which of its parameters. The lowering makes it an integer slot of
	## the parameter's type when kava proves one (Lowering's
	## `inlined_integers`): the argument set into it is one kava held to
	## that type, as a direct call's is.
	InlinedParameter : {
		code : U64,
		slot : U64,
		callee : U64,
		parameter : U64,
	}

	## A program's facts when it is JavaScript.
	unannotated : LoweringBasics.Proved
	unannotated = {
		appends: [],
		takes: [],
		traps: [],
		signatures: [],
		kinds: LoweringBasics.nothing_proved,
		integers: Dict.empty(),
		inlined_parameters: [],
	}

	## The kinds of values kava's types prove (kava/README.md's "What the
	## type rules hand on"), each a value's kind, never `Value`:
	##
	##   - `operations`: what an operation gives, by its node and the place
	##     its instruction carries (kava's `KavaTypingProved.Site`): a
	##     `Binary`'s, a `Unary`'s, a step's (`UpdateLocal` and its kin, at
	##     `step.at`), a call's (`Call`, `CallMethod`, at the call's `(`), a
	##     property read's (`GetProperty`, at its `.`) and an item read's
	##     (`GetIndex`, at its `[`);
	##   - `bindings`: what a `let`, a `const` or a `for ... of`'s item
	##     holds, by its name's place, which is a walk's `IterStart`'s `at`
	##     too when its item is a plain name (the parser places the loop at
	##     its pattern);
	##   - `cells`: what a captured variable's box holds, by its name, for a
	##     name the program declares once (so every read of it is of that
	##     declaration).
	##
	## **A PROVED KIND ONLY NARROWS A VALUE**, as `Signature`'s does: the
	## walk's kind stands wherever it knows one, and a `Value` the walk leaves
	## on top after one of those instructions becomes the proved kind, whose
	## bits are a value's bits too, so nothing is converted and no guard is
	## made where kava's rules proved what it would test (Lowering's
	## `proved_after`). An array the walk knows in one layout that kava's
	## types prove is in another becomes a `Value`: neither layout is
	## trusted, and its tag is tested (`proved_top`). The one exception is
	## an integer type's `Integer`: a double's bits the walk leaves are made
	## that integer, by one `cvttsd2si` (x86/INTEGERS.md, §2).
	ProvedKinds : {
		operations : Dict(LoweringBasics.Operation, LoweringBasics.Kind),
		bindings : Dict(Ast.Where, LoweringBasics.Kind),
		cells : Dict(Str, LoweringBasics.Kind),
	}

	## An operation's site: kava's `KavaTypingProved.Site`, the operation's
	## node and the place its instruction carries.
	Operation : KavaTypingProved.Site

	## Nothing proved: JavaScript's.
	nothing_proved : LoweringBasics.ProvedKinds
	nothing_proved = {
		operations: Dict.empty(),
		bindings: Dict.empty(),
		cells: Dict.empty(),
	}

	## A kind a type kava proves names: kava's `KavaProved.Kind`, whose one
	## home is kava's package.
	KavaKind : KavaProved.Kind

	## The kinds kava proved of a program's values (kava's
	## `KavaProved.kinds`), as the lowering reads them.
	kava_kinds : {
		operations : Dict(LoweringBasics.Operation, LoweringBasics.KavaKind),
		bindings : Dict(Ast.Where, LoweringBasics.KavaKind),
		cells : Dict(Str, LoweringBasics.KavaKind),
	} -> LoweringBasics.ProvedKinds
	kava_kinds = |{ operations, bindings, cells }| {
		operations: operations.map(|_, kind| kava_kind(kind)),
		bindings: bindings.map(|_, kind| kava_kind(kind)),
		cells: cells.map(|_, kind| kava_kind(kind)),
	}

	## The declaration places kava proves an integer, each with its type's
	## range (`Whole`), from the bindings' kinds kava proved (kava's
	## `KavaProved.kinds`).
	kava_integers : Dict(
		Ast.Where,
		LoweringBasics.KavaKind,
	) -> Dict(Ast.Where, IntegerSlots.TypeRange)
	kava_integers = |bindings| {
		var $integers = Dict.empty()
		for (at, kind) in bindings.to_list() {
			match kind {
				Whole(range) => {
					$integers = $integers.insert(at, range)
				}
				_ => {}
			}
		}
		$integers
	}

	## The functions' signatures kava proved (kava's
	## `KavaProved.signatures`), as the lowering reads them: a parameter
	## kava proved no kind of is a `Value`.
	kava_signatures : List(KavaProved.KindedSignature) -> List(LoweringBasics.Signature)
	kava_signatures = |signatures|
		signatures.map(
			|{ at, parameters }| {
				at,
				parameters: parameters.map(
					|{ name, kind, required_range }| {
						name,
						kind: match kind {
							Ok(Whole(range)) => Integer(range)
							Ok(named) => kava_kind(named)
							Err(NoKind) => Value
						},
						required_range,
					},
				),
			},
		)

	## A function's parameters as kava's types prove them (kava's
	## `KavaState.TypedFunction`), by the place its definition starts
	## (`Ast.FunctionDefinition`'s `at`): each parameter's name and the kind
	## its type proves: an `i32`'s or an `i64`'s `Integer` of its type's range,
	## a value's kind (`Number` for a `number`, `String`, `Boolean`, `Array`,
	## `Object`), or `Value` for one untyped.
	##
	## **AN INTEGER TYPE FIXES ITS PARAMETER** where the function takes
	## Integer parameters (Lowering's `integer_parameter`, x86/INTEGERS.md,
	## §4): it holds its type's `Integer`, and every direct call passes one.
	## Where it doesn't, the `Integer` narrows a `Value` to a `Number`, as
	## any other proved kind does.
	##
	## **ANY OTHER PROVED KIND ONLY NARROWS A VALUE.** Where the walk already knows a
	## parameter's kind (what its calls pass), that kind stands, its
	## representation with it (an `Integer` is kept as an integer); only a
	## parameter the walk knows as a `Value` (a function a value may hold, or
	## calls that pass values of several kinds) takes the proved kind, whose
	## bits are a value's bits too, so no call changes and no guard is needed
	## where kava's rules proved what a guard would test (Lowering's
	## `parameter_kind`).
	##
	## **A PROVED `requires` NARROWS ITS PARAMETER AT ENTRY** (`required_range`, kava's
	## KavaContracts' `entry_ranges`): where the parameter holds an
	## `Integer`, the walk starts it at that interval met with what its calls
	## pass (Lowering's `parameter_kind`). Its type's range stays the slot's,
	## so a write in the body and the callers' conversions take the type's.
	Signature : {
		at : Ast.Where,
		parameters : List(
			{
				name : Str,
				kind : LoweringBasics.Kind,
				required_range : Try(IntegerSlots.TypeRange, [TypeOnly]),
			},
		),
	}

	## A place where an integer's operation traps, as kava's type rules found
	## it (kava's `KavaProved.LoweredTrap`): the operation's place (a `Binary`'s, a
	## `Unary`'s, a step's, a call's or an item read's `at`), its type and the
	## type's range, what it checks, and the message checked mode throws when
	## it fails
	## (`overflow` past the range, or an item read's outside its array;
	## `zero` a divisor's; `negative` a power's negative exponent; `before`
	## and `after` a conversion's value).
	Trap : {
		at : Ast.Where,
		scalar : [Whole32, Whole64],
		range : IntegerSlots.TypeRange,
		kind : [Arithmetic, Remainder, Divided, Powered, Converted, Kept, Indexed, Stored, Missing],
		overflow : Str,
		zero : Str,
		negative : Str,
		before : Str,
		after : Str,
	}

	## A code's owned appends, by the place of each one's `+` (kava's
	## `KavaOwnershipTypes.Append`'s `operator`), and the slots they store to: each
	## holds a string only its variable holds, with room past its bytes, so
	## an append there writes in place (OwnedLowering.roc).
	Owned : { appends : List(Ast.Where), slots : List(U64) }

	## Which refusals a lowering makes. `X86Limits` is js-x86's: the
	## analysis's and its backend's, whose emission and runtime refuse what
	## the analysis types well (a text that isn't ASCII, `Math.random`,
	## `Math.sin` and its kin, a frame over a megabyte; wasm/SPLIT.md, "The
	## refusals"). `AnalysisLimits` makes the analysis's alone, for a backend
	## that reads the facts (`Lowering.program_analysis`): its statements are
	## never assembled, so where x86 would refuse it emits nothing and goes on
	## with the kinds the instruction gives.
	Limits : [X86Limits, AnalysisLimits]

	## The loops `Versioning` placed twice in one code: at each guard's place,
	## what the guard tests and copies; at each exit's place, the fast copy's
	## slots copied back to their own and those left (`Exit`); at each place
	## of a fast copy, where its side exits go (`Fast`); and each slot a fast
	## copy renames, with the slot of its own it names in its place
	## (`twins`, the loop's slot first), so a twin keeps its slot's facts (an
	## integer slot's twin is one, x86/INTEGERS.md, §4). `flip` is js-x86's
	## `guardsflip` mode: every side exit's test is also taken at every
	## eighth test the program makes.
	Versions : {
		guards : Dict(U64, LoweringBasics.Guard),
		exits : Dict(U64, LoweringBasics.Exit),
		fast : Dict(U64, LoweringBasics.Fast),
		twins : List(LoweringBasics.SlotCopy),
		flip : Bool,
	}

	## A versioned loop's guard: the slots it tests for whole numbers of 32
	## bits (`checked`, each made an `Integer` in its fast slot), the slots it
	## tests for arrays whose header says Int32 (`arrays`, each made
	## `Int32Items` in its fast slot), the slots it copies as they are, and
	## the place the generic copy starts at, where a failed test goes.
	Guard : {
		checked : List(LoweringBasics.SlotCopy),
		arrays : List(LoweringBasics.SlotCopy),
		copied : List(LoweringBasics.SlotCopy),
		generic : U64,
	}

	## An instruction of a versioned loop's fast copy: the generic copy's
	## place for the same instruction, where a side exit goes, the fast
	## slots copied back to their own on the way (the slots the loop
	## writes), and the fast slots that hold `Int32Items` while their tests
	## hold.
	Fast : {
		generic : U64,
		copies : List(LoweringBasics.SlotCopy),
		arrays : List(U64),
	}

	## A versioned loop's exit to one place past it: the fast slots copied
	## back to their own (those the loop writes that are live there), and the
	## slots the loop writes that are dead there (`dead_slots`), left as they were
	## and held unsure, since no way from there reads one before it is set.
	Exit : { copies : List(LoweringBasics.SlotCopy), dead_slots : List(U64) }

	## A slot's value moved to another slot.
	SlotCopy : { from : U64, to : U64 }

	## A code with no loop placed twice.
	plain_versions : LoweringBasics.Versions
	plain_versions = {
		guards: Dict.empty(),
		exits: Dict.empty(),
		fast: Dict.empty(),
		twins: [],
		flip: False,
	}

	## For each key some class's table holds, the places among a table's
	## entries it is expected at, and the codes of the methods it may hold.
	MethodGuesses : { places : Dict(Str, List(U64)), codes : Dict(Str, List(U64)) }

	## Which array literals a lowering keeps as arrays of numbers: none
	## (`AnyItems`), those of known numbers (`NumberItems`, `Numbers`), and
	## those too whose items are `Integer`s (`IntegerItems`, `Integers`).
	ArrayRule : [AnyItems, NumberItems, IntegerItems]

	## Whether a kind is an array that holds only numbers for good, its items
	## doubles or whole numbers: `Numbers` or `Integers`.
	holds_numbers : LoweringBasics.Kind -> Bool
	holds_numbers = |kind|
		match kind {
			Numbers | Integers(_) => True
			_ => False
		}

	## The layout of an array whose items are laid out raw (any layout but
	## `Boxed`, x86/ARRAY_LAYOUTS.md), or `NotRaw` for any other kind: which
	## of RawArrays' `lowering_of` makes, reads, stores and grows its items.
	raw_layout : LoweringBasics.Kind -> Try(ItemLayouts.ItemLayout, [NotRaw])
	raw_layout = |kind|
		match kind {
			Array(Boxed) => Err(NotRaw)
			Array(layout) => Ok(layout)
			Integers(
				{
					low: _,
					high: _,
					laid: Words64,
				},
			) => Ok(Words64)
			_ => Err(NotRaw)
		}

	## Each code's parameters' proved kinds (LoweringBasics.Signature), by the
	## definition each `MakeClosure` makes it from: a signature at the
	## definition's place whose names are the definition's parameters', in
	## order, for an ordinary function whose arguments are its plain
	## parameters; none for any other code, nor for JavaScript. The one home
	## of which parameters are typed: the lowering and LaidOut.roc read it.
	typed_parameters_of :
		Bytecode.Program, List(LoweringBasics.Signature) -> List(List(LoweringBasics.Kind))
	typed_parameters_of = |program, signatures|
		LoweringBasics.signatures_by_code(program, signatures).map(
			|parameters| parameters.map(|parameter| parameter.kind),
		)

	## Each code's signature's parameters, as `typed_parameters_of` says
	## which code a signature is; none for a code with none.
	signatures_by_code : Bytecode.Program,
	List(LoweringBasics.Signature) -> List(
		List(
			{
				name : Str,
				kind : LoweringBasics.Kind,
				required_range : Try(IntegerSlots.TypeRange, [TypeOnly]),
			},
		),
	)
	signatures_by_code = |program, signatures| {
		var $typed = List.repeat([], program.codes.len())
		if signatures.is_empty() {
			return $typed
		}
		for code in program.codes {
			for instruction in code.ops {
				match instruction {
					MakeClosure({ code: made, captures: _, definition }) => {
						defined = Box.unbox(definition)
						plain = match (defined.binding, defined.form) {
							(Plain, Ordinary) => True
							_ => False
						}
						same_names = |typed| typed.parameters.map(|p| p.name) == defined.parameters
						if plain {
							match signatures.find_first(|signature| signature.at == defined.at) {
								Ok(signature) if same_names(signature) => {
									$typed = $typed.set(made, signature.parameters)
										?? crash "LoweringBasics.signatures_by_code: a code"
								}
								_ => {}
							}
						}
					}
					_ => {}
				}
			}
		}
		$typed
	}

	## The kind kava's types prove of each `for ... of`'s items in a code
	## (its item's binding, by the loop's place), by the hidden slot its walk
	## keeps its array in: the slot its `IterStart` sets next, as Compile lays
	## a walk out (`IterStart`, `SetLocal(hidden)`). `proved_given` reads it.
	proved_items : LoweringBasics.ProvedKinds, Bytecode.Code -> Dict(U64, LoweringBasics.Kind)
	proved_items = |proved_kinds, code| {
		var $items = Dict.empty()
		if proved_kinds.bindings.is_empty() {
			return $items
		}
		for at in 0..<code.ops.len() {
			match (code.ops.get(at), code.ops.get(at + 1)) {
				(Ok(IterStart({ source: _, at: place })), Ok(SetLocal(hidden))) =>
					match proved_kinds.bindings.get(place) {
						Ok(kind) => {
							$items = $items.insert(hidden, kind)
						}
						Err(_) => {}
					}
				_ => {}
			}
		}
		$items
	}

	## **THE KIND KAVA PROVES AN INSTRUCTION GIVES, ITS ONE HOME**, or none:
	## `walked_items` are the kinds of the code's walked items
	## (`proved_items`), which a `for ... of`'s step gives. Lowering's
	## `proved_after` narrows the lowering's top by it, LaidOut.roc finds a
	## layout's sources by it, and CountedWalks' `never_arrays` its values
	## certainly not arrays.
	proved_given :
		LoweringBasics.ProvedKinds,
		{
			instruction : Bytecode.Op,
			walked_items : Dict(U64, LoweringBasics.Kind),
		} -> Try(LoweringBasics.Kind, [None])
	proved_given = |proved, { instruction, walked_items }| {
		operation = |node, at| proved.operations.get({ node, at }).map_err(|_| None)
		match instruction {
			Binary(_, at) => operation(Binary, at)
			Unary(_, at) => operation(Unary, at)
			UpdateLocal({ slot: _, step }) => operation(Step, step.at)
			UpdateBoxed(boxed) => operation(Step, boxed.step.at)
			UpdateProperty({ key: _, step }) => operation(Step, step.at)
			UpdateIndex(step) => operation(Step, step.at)
			MakeArray({ count: _, at }) => operation(ArrayLit, at)
			Call(call) => operation(Call, call.at)
			CallMethod({ name: _, site: call }) => operation(Call, call.at)
			GetProperty(_, at) => operation(Member, at)
			GetIndex(at) => operation(Index, at)
			LoadBoxed({ slot: _, name, at: _ }) => proved.cells.get(name).map_err(|_| None)
			IterNext({ slot, exit: _ }) => walked_items.get(slot).map_err(|_| None)
			_ => Err(None)
		}
	}

	## **WHAT AN ITEM READ GIVES, ITS ONE HOME**: the kind the lowering knows
	## of an item it reads, at an index or by a walk's step, from a value of
	## `kind` not laid out raw (a raw layout's item is its RawArrays
	## `item_kind`): an `Integer` within the range of an array of whole
	## numbers, or of an `i32`'s from `Int32Items`, a `Number` from an array
	## of numbers, else a `Value`. CountedWalks reads it to know an item
	## read without a proof is no array (its `item_may_be_walked`), through
	## `item_read_receivers`.
	item_read_kind : LoweringBasics.Kind -> LoweringBasics.Kind
	item_read_kind = |kind|
		match kind {
			Integers({ low, high, laid: _ }) => Integer({ low, high })
			Int32Items => LoweringBasics.int32_integer
			Numbers => Number
			_ => Value
		}

	## **ONE RECEIVER FOR EACH ARM OF `item_read_kind`, ITS ONE HOME**, the
	## last its `_`: what CountedWalks' `item_may_be_walked` reads, so every
	## kind an item read gives is weighed there. The expect below pins each
	## receiver's answer, so an arm whose answer changes fails it. **IT CAN'T
	## SEE AN ARM ADDED WITH NO RECEIVER**: Roc can't enumerate a match's arms
	## or a union's tags, so nothing fails then; an arm added to
	## `item_read_kind` must add its receiver here by hand.
	item_read_receivers : List(LoweringBasics.Kind)
	item_read_receivers = [
		Integers({
			low: 0,
			high: 0,
			laid: Boxed,
		}),
		Int32Items,
		Numbers,
		Value,
	]

	## **EVERY SIGNED 32-BIT INTEGER, ITS ONE HOME**: an `i32`'s range.
	int32_range : { low : I64, high : I64 }
	int32_range = { low: -2147483648, high: 2147483647 }

	## An `Integer` of 32 bits, signed (`int32_range`): what a guard proves of
	## a slot and an `Int32Items` array's item.
	int32_integer : LoweringBasics.Kind
	int32_integer = Integer(LoweringBasics.int32_range)

	## Whether a kind is an `Integer` within `int32_range`.
	is_int32 : LoweringBasics.Kind -> Bool
	is_int32 = |kind|
		match kind {
			Integer({ low, high }) => {
				i32 = LoweringBasics.int32_range
				low >= i32.low and high <= i32.high
			}
			_ => False
		}

	## A call of a function by its code, with its arguments' kinds.
	CallKinds : { code : U64, kinds : List(LoweringBasics.Kind) }

	## Whether a kind is a value's, with boxed bits: an `Integer`'s bits are an
	## integer's, so it isn't one until it is converted.
	is_value_kind : LoweringBasics.Kind -> Bool
	is_value_kind = |kind|
		match kind {
			Integer(_) => False
			Number | Boolean | Undefined | Null => True
			String | Array(_) | Numbers | Integers(_) | Object | Value | Closure(_) => True
			Int32Items => True
			Function(_) | Console | Log | Method(_) => False
			ErrorClass(_) | CollectionClass(_) | TimerFunction(_) => False
			Static(_) | StaticMethod(_) | Conversion(_) => False
		}

	## Whether a direct call may push an argument of this kind: a value's, or
	## an `Integer`, which the walk leaves only where the callee's parameter
	## takes one (Lowering's `integer_arguments`).
	is_argument_kind : LoweringBasics.Kind -> Bool
	is_argument_kind = |kind| LoweringBasics.is_value_kind(kind) or LoweringBasics.is_integer(kind)

	## The kind two ways give a place: their own when they agree, `Value` when
	## both are values, and none for anything else. An `Integer` meets a value
	## as the number it is (`Integer ⊑ Number`), as two calls' arguments meet
	## at a parameter.
	met_kind : LoweringBasics.Kind, LoweringBasics.Kind -> Try(LoweringBasics.Kind, [Apart])
	met_kind = |one, other|
		if one == other {
			Ok(one)
		} else if LoweringBasics.is_integer(one) and LoweringBasics.is_integer(other) {
			Ok(LoweringBasics.integer_hull(one, other))
		} else if LoweringBasics.is_integer(one) and LoweringBasics.is_value_kind(other) {
			LoweringBasics.met_kind(Number, other)
		} else if LoweringBasics.is_value_kind(one) and LoweringBasics.is_integer(other) {
			LoweringBasics.met_kind(one, Number)
		} else if LoweringBasics.is_value_kind(one) and LoweringBasics.is_value_kind(other) {
			Ok(Value)
		} else {
			Err(Apart)
		}

	## The kind a value the walk knows takes from the one kava's types prove
	## of it (`ProvedKinds`, a typed parameter's signature): a `Value`
	## becomes the proved kind; an array the walk knows in one layout and
	## kava proves in another becomes a `Value`, as two layouts meet; any
	## other kind the walk knows stands (`Kept`). Every place a proved kind
	## is applied asks this (Lowering's `proved_after` and
	## `parameter_kind`), except an integer type's `Integer`, whose bits
	## aren't a value's: those two convert or fix it before they ask.
	proved_top : LoweringBasics.Kind, LoweringBasics.Kind -> Try(LoweringBasics.Kind, [Kept])
	proved_top = |walked, proved|
		match (walked, LoweringBasics.array_layout(walked), LoweringBasics.array_layout(proved)) {
			(Value, _, _) => Ok(proved)
			(_, Ok(walked_layout), Ok(proved_layout)) if walked_layout != proved_layout => Ok(Value)
			_ => Err(Kept)
		}

	## The layout an array kind's items are in: an `Array`'s own, and boxed
	## values for the untyped walk's refinements (`Numbers`, `Integers`,
	## `Int32Items`), whose items are values' bits; none for any other kind.
	array_layout : LoweringBasics.Kind -> Try(ItemLayouts.ItemLayout, [NotAnArray])
	array_layout = |kind|
		match kind {
			Array(layout) => Ok(layout)
			Integers(
				{
					low: _,
					high: _,
					laid: Words64,
				},
			) => Ok(Words64)
			Numbers | Integers(_) | Int32Items => Ok(Boxed)
			_ => Err(NotAnArray)
		}

	## The kind of what an in-place array method (`sort`, `reverse`) gives:
	## its receiver, so an array keeps its layout, the walk's refinements
	## widen to `Array(Boxed)` (a sort may store any item), and a receiver
	## that isn't known to be an array gives a `Value`, never an array of a
	## layout it doesn't know.
	kept_receiver_kind : LoweringBasics.Kind -> LoweringBasics.Kind
	kept_receiver_kind = |receiver|
		match LoweringBasics.array_layout(receiver) {
			Ok(layout) => Array(layout)
			Err(NotAnArray) => Value
		}

	## A typed parameter's kind: what its calls pass (`found`), met with the
	## kind kava proves of it, as `proved_top` meets them.
	proved_parameter : LoweringBasics.Kind,
	Try(
		LoweringBasics.Kind,
		[NoKind],
	) -> LoweringBasics.Kind
	proved_parameter = |found, proved|
		match proved {
			Ok(kind) if LoweringBasics.is_value_kind(kind) => LoweringBasics.proved_top(
				found,
				kind,
			) ?? found
			_ => found
		}

	## Whether a kind is an `Integer`.
	is_integer : LoweringBasics.Kind -> Bool
	is_integer = |kind|
		match kind {
			Integer(_) => True
			_ => False
		}

	## The `Integer` of both of two `Integer`s' ranges, where two ways meet.
	integer_hull : LoweringBasics.Kind, LoweringBasics.Kind -> LoweringBasics.Kind
	integer_hull = |one, other|
		match (one, other) {
			(Integer(one_range), Integer(other_range)) =>
				Integer({
					low: I64.min(one_range.low, other_range.low),
					high: I64.max(one_range.high, other_range.high),
				})
			_ => crash "LoweringBasics.integer_hull: two Integers"
		}

	## The most an `Integer` may hold either side of 0, 2^53: every whole number
	## up to it is exactly a double.
	integer_limit : I64
	integer_limit = 9007199254740992

	## An `Integer` of the whole range, as a loop's head widens one whose range
	## grows on the way back.
	any_integer : LoweringBasics.Kind
	any_integer = Integer({
		low: 0 - LoweringBasics.integer_limit,
		high: LoweringBasics.integer_limit,
	})

	## The `Integer` at `place` made the double it is, in place: exact, since an
	## `Integer` is within ±2^53.
	integer_converted_items : X86.Mem -> List(Assembly.Statement)
	integer_converted_items = |place| [
		Emit.load(Rax, place),
		Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
		Instruction(MovsdStore({ to: place, from: Xmm0 })),
	]

	## The `Integer` a number literal is: a whole number within ±2^53 that
	## isn't -0.
	integer_of_literal : F64 -> Try(LoweringBasics.Kind, [NotInteger])
	integer_of_literal = |number| {
		limit = LoweringBasics.integer_limit.to_f64()
		if number.is_nan() or number.is_infinite() or number < 0 - limit or number > limit {
			return Err(NotInteger)
		}
		if number.to_bits() == negative_zero_bits or number.div_trunc_by(1.0) != number {
			return Err(NotInteger)
		}
		whole = LoweringBasics.whole_of_literal(number)
		Ok(Integer({ low: whole, high: whole }))
	}

	## A whole number literal within ±2^53, as an integer.
	whole_of_literal : F64 -> I64
	whole_of_literal = |number|
		match number.floor_to_i64_try() {
			Ok(whole) => whole
			Err(_) => crash "LoweringBasics.whole_of_literal: a whole number within ±2^53"
		}

	## The `Integer` that `+`, `-`, `*` or `%` of two kinds gives
	## (x86/README.md, "An integer kind"): both `Integer`s, and the result's
	## bounds within ±2^53. A product that may be -0 (a factor that may be 0
	## times one that may be negative) is no `Integer`, nor is a remainder
	## that may be NaN or -0 (`integer_remainder`).
	integer_arithmetic : {
		operator : Ast.BinaryOperator,
		left : LoweringBasics.Kind,
		right : LoweringBasics.Kind,
	} -> Try(LoweringBasics.Kind, [NotInteger])
	integer_arithmetic = |{ operator, left, right }|
		match (left, right) {
			(Integer(one), Integer(other)) =>
				match operator {
					Add => integer_within(one.low + other.low, one.high + other.high)
					Subtract => integer_within(one.low - other.high, one.high - other.low)
					Multiply => integer_product(one, other)
					Remainder => integer_remainder(one, other)
					_ => Err(NotInteger)
				}
			_ => Err(NotInteger)
		}

	## The `Integer` that unary `-` of a kind gives: an `Integer` within
	## ±2^53, its range turned over, exact. One whose range holds 0 may be -0
	## in doubles, which no `Integer` is, so it is one only where the answer
	## can't be -0 by its meaning (`zero`: Lowering's `negated_integer`).
	integer_negation : {
		operand : LoweringBasics.Kind,
		zero : Bool,
	} -> Try(LoweringBasics.Kind, [NotInteger])
	integer_negation = |{ operand, zero }|
		match operand {
			Integer({ low, high }) => {
				limit = LoweringBasics.integer_limit
				within = low >= 0 - limit and high <= limit
				if within and (zero or low > 0 or high < 0) {
					Ok(Integer({ low: 0 - high, high: 0 - low }))
				} else {
					Err(NotInteger)
				}
			}
			_ => Err(NotInteger)
		}

	## The `Integer` that `Math.floor(a / b)` of two kinds gives: both
	## `Integer`s and the divisor at least 1, so the quotient is never NaN, an
	## infinity or -0 (a dividend of 0 over a positive divisor is 0). Its
	## bounds are the least and the most of the four corners' floored
	## quotients, within the dividend's own.
	integer_floor_quotient : LoweringBasics.Kind,
	LoweringBasics.Kind -> Try(
		LoweringBasics.Kind,
		[NotInteger],
	)
	integer_floor_quotient = |left, right|
		match (left, right) {
			(Integer(dividend), Integer(divisor)) if divisor.low >= 1 => {
				first = floor_of_quotient(dividend.low, divisor.low)
				corners = [
					floor_of_quotient(dividend.low, divisor.high),
					floor_of_quotient(dividend.high, divisor.low),
					floor_of_quotient(dividend.high, divisor.high),
				]
				low = corners.fold(first, I64.min)
				high = corners.fold(first, I64.max)
				integer_within(low, high)
			}
			_ => Err(NotInteger)
		}

	## Whether an operator is a bitwise one: `&`, `|`, `^`, `<<`, `>>` or
	## `>>>`.
	is_bitwise : Ast.BinaryOperator -> Bool
	is_bitwise = |operator|
		match operator {
			BitAnd | BitOr | BitExclusiveOr => True
			ShiftLeft | ShiftRight | ShiftRightUnsigned => True
			_ => False
		}

	## Whether a bitwise operator takes an operand of this kind: an `Integer`
	## as it is, a number or a value made its 32-bit integer as it runs (a
	## value that isn't a number stops the program). Any other kind is a
	## coercion, refused.
	takes_bitwise : LoweringBasics.Kind -> Bool
	takes_bitwise = |kind|
		match kind {
			Integer(_) | Number | Value => True
			_ => False
		}

	## The `Integer` a bitwise operator gives, whatever its operands' kinds:
	## a signed 32-bit integer, or an unsigned one for `>>>`, its range
	## narrowed where the operands' ranges say (x86/README.md, "The bitwise
	## operators"). An operand's range counts only when it lies within 32
	## bits, signed (or unsigned, for `>>>`'s first): any other wraps.
	bitwise_kind : {
		operator : Ast.BinaryOperator,
		left : LoweringBasics.Kind,
		right : LoweringBasics.Kind,
	} -> LoweringBasics.Kind
	bitwise_kind = |{ operator, left, right }| {
		one = signed_range(left)
		other = signed_range(right)
		count = shift_count_of(right)
		range = match operator {
			BitAnd => anded_range(one, other)
			BitOr | BitExclusiveOr => united_range(one, other)
			ShiftLeft => left_shifted_range(one, count)
			ShiftRight => right_shifted_range(one, count)
			_ => unsigned_shifted_range(unsigned_range(left), count)
		}
		Integer(range)
	}

	## The `Integer` `~` gives: the operand's 32 bits turned over, so a range
	## within 32 bits, signed, is its mirror less 1.
	bitwise_not_kind : LoweringBasics.Kind -> LoweringBasics.Kind
	bitwise_not_kind = |kind| {
		range = signed_range(kind)
		Integer({ low: -1 - range.high, high: -1 - range.low })
	}

	## The `Integer` a slot holding `kind` holds after `++` or `--` steps it
	## by `delta`.
	integer_stepped : LoweringBasics.Kind, F64 -> Try(LoweringBasics.Kind, [NotInteger])
	integer_stepped = |kind, delta|
		match LoweringBasics.integer_of_literal(delta) {
			Ok(step) => LoweringBasics.integer_arithmetic({
				operator: Add,
				left: kind,
				right: step,
			})
			Err(NotInteger) => Err(NotInteger)
		}

	literal_label : U64 -> Str
	literal_label = |number| "literal_${number.to_str()}"

	## The label of a text the program names.
	text_label : LoweringBasics.Site, Str -> Str
	text_label = |site, text| {
		number = match site.context.literals.get(text) {
			Ok(numbered) => numbered
			Err(_) => crash "LoweringBasics.text_label: every text is numbered"
		}
		LoweringBasics.literal_label(number)
	}

	## One instruction's place, for the code it lowers to and its messages.
	Site : {
		context : LoweringBasics.Context,
		code : Bytecode.Code,
		at : U64,
		skipped : List(U64),
		# Where each stack place, from the bottom, came from, and the facts
		# the loops around this instruction keep (LoopInvariants).
		origins : List(LoweringBasics.StackOrigin),
		kept : LoweringBasics.Kept,
	}

	## An emitter's code at a site, asked only by a walk that writes code
	## (the context's `emitting`); an analysis walk runs the state transfer
	## beside it alone, and gets none.
	site_items : LoweringBasics.Site, ({} -> List(Assembly.Statement)) -> List(Assembly.Statement)
	site_items = |site, items|
		if site.context.emitting {
			items({})
		} else {
			[]
		}

	## Where a stack place's value came from: a slot, by `LoadLocal`, or not
	## known.
	StackOrigin : [Slot(U64), Unknown]

	## What the loops around an instruction keep of their arrays and objects
	## (LoopInvariants), each true at every instruction of the loop, and the
	## objects whose shape the function keeps (ShapeGuards), whose fields are
	## among `fields` too.
	Kept : {
		arrays : List(LoweringBasics.KeptArray),
		fields : List(LoweringBasics.KeptField),
		shapes : List(LoweringBasics.KeptShape),
		products : List(LoweringBasics.KeptProduct),
	}

	## A product a loop makes once, before its head (LoopInvariants): the
	## place of its `*`, the slots of its two factors, and the slot past the
	## frame that holds their int64 product.
	KeptProduct : {
		at : U64,
		left : U64,
		right : U64,
		slot : U64,
	}

	## An object whose shape a function keeps (ShapeGuards): its slot, the
	## slots holding its entries' address when it was guarded (0 when the
	## guard missed) and their count then, and its fields.
	KeptShape : {
		slot : U64,
		entries_seen : U64,
		count_seen : U64,
		fields : List(LoweringBasics.KeptField),
	}

	## An array a loop keeps: its slot, and the slots holding its untagged
	## record's address, its length and its items' address.
	KeptArray : {
		slot : U64,
		record : U64,
		length : U64,
		items : U64,
	}

	## A field a loop keeps: the object's slot, the key, the places its
	## entries are expected to hold it at (FieldSlots), and the slot holding
	## the address of its value there, or 0 when the guard missed.
	KeptField : {
		slot : U64,
		key : Str,
		guesses : List(U64),
		value_address : U64,
	}

	## A kept array's places.
	HoistedArray : {
		record : X86.Mem,
		length : X86.Mem,
		items_address : X86.Mem,
	}

	## The slot the stack place `down` below the top, `depth` deep, came from.
	origin_below : LoweringBasics.Site, { depth : U64, down : U64 } -> Try(U64, [NotHoisted])
	origin_below = |site, { depth, down }| {
		if depth <= down or site.origins.len() != depth {
			return Err(NotHoisted)
		}
		match site.origins.get(depth - 1 - down) {
			Ok(Slot(slot)) => Ok(slot)
			_ => Err(NotHoisted)
		}
	}

	## The places of the array `down` places below the stack's top, `depth`
	## deep, when a loop keeps it.
	hoisted_below : LoweringBasics.Site,
	{ depth : U64, down : U64 } -> Try(
		LoweringBasics.HoistedArray,
		[NotHoisted],
	)
	hoisted_below = |site, { depth, down }| {
		slot = LoweringBasics.origin_below(site, { depth, down })?
		match site.kept.arrays.find_first(|kept| kept.slot == slot) {
			Ok(kept) =>
				Ok({
					record: LoweringBasics.slot_place(kept.record),
					length: LoweringBasics.slot_place(kept.length),
					items_address: LoweringBasics.slot_place(kept.items),
				})
			Err(_) => Err(NotHoisted)
		}
	}

	## What an instruction lowers to: its machine code, the state after it when
	## the next instruction follows, and the state at a jump's target.
	Lowered : {
		statements : List(Assembly.Statement),
		falls : [Falls(LoweringBasics.State), Ends],
		branch : [Branch({ target : U64, state : LoweringBasics.State }), NoBranch],
		result : [Gives(LoweringBasics.Kind), GivesNothing],
	}

	function_name : LoweringBasics.Context -> Str
	function_name = |context|
		if context.index == context.program.main {
			"the program"
		} else {
			match context.makers.get(context.index) {
				Ok(maker) if maker.name == "" => {
					line = maker.at.line.to_str()
					column = maker.at.column.to_str()
					"the function written at line ${line}, column ${column}"
				}
				Ok(maker) => "the function `${maker.name}`"
				Err(_) => "a function made nowhere"
			}
		}

	## A function's label, the counter's too (`Remarks.function_label`).
	code_label : U64 -> Str
	code_label = |index| Remarks.function_label(index)

	## The entry of a call through a value, whose count of arguments is in `rcx`.
	value_label : U64 -> Str
	value_label = |index| "${LoweringBasics.code_label(index)}_value"

	## Where both entries meet, once the parameters are in their slots.
	start_label : U64 -> Str
	start_label = |index| "${LoweringBasics.code_label(index)}_start"

	## The closure record of a function known before the program runs.
	closure_label : U64 -> Str
	closure_label = |index| "closure_${index.to_str()}"

	## The text console.log writes for a function.
	function_text_label : U64 -> Str
	function_text_label = |index| "function_text_${index.to_str()}"

	## The label of an instruction of the code being lowered, the counter's
	## too (`Remarks.instruction_label`).
	place_label : LoweringBasics.Context, U64 -> Str
	place_label = |context, at| Remarks.instruction_label(context.index, at)

	slot_place : U64 -> X86.Mem
	slot_place = |slot| Based({
		base: Rbp,
		index: NoIndex,
		displacement: (0 - 8 * (slot.to_i64_wrap() + 1)).to_i32_wrap(),
	})

	## The place of the value `depth` places up the stack of a code.
	stack_place : Bytecode.Code, U64 -> X86.Mem
	stack_place = |code, depth| LoweringBasics.slot_place(code.frame_size + depth)

	## The instruction's refusal, naming its function and place.
	refusal : LoweringBasics.Site, Str -> Try(a, [Refused(Str)])
	refusal = |site, why| {
		named = LoweringBasics.function_name(site.context)
		Err(Refused(LoweringBasics.refusal_words(named, { at: site.at, why })))
	}

	## A refusal's words: its function's name, its place and why.
	refusal_words : Str, { at : U64, why : Str } -> Str
	refusal_words = |named, { at, why }| "${named}, instruction ${at.to_str()}: ${why}"

	## An instruction that falls through to the next with `state`.
	falling : List(Assembly.Statement), LoweringBasics.State -> LoweringBasics.Lowered
	falling = |items, state| {
		statements: items,
		falls: Falls(state),
		branch: NoBranch,
		result: GivesNothing,
	}

	## The value `down` places down from the top of the stack (0 is the top).
	kind_below : LoweringBasics.State, U64 -> LoweringBasics.Kind
	kind_below = |state, down| {
		kinds = state.stack_kinds
		match kinds.get(kinds.len() - 1 - down) {
			Ok(kind) => kind
			Err(_) => crash "LoweringBasics.kind_below: a value the stack holds"
		}
	}

	## The stack with its top `count` values gone.
	without_top : LoweringBasics.State, U64 -> LoweringBasics.State
	without_top = |state, count| {
		..state,
		stack_kinds: state.stack_kinds.take_first(state.stack_kinds.len() - count),
	}

	with_top : LoweringBasics.State, LoweringBasics.Kind -> LoweringBasics.State
	with_top = |state, kind| { ..state, stack_kinds: state.stack_kinds.append(kind) }

	## A copy of 8 bytes from one place to another, through `rax`.
	copy_items : { from : X86.Mem, to : X86.Mem } -> List(Assembly.Statement)
	copy_items = |{ from, to }| [
		Instruction(MovRegMem({ to: Rax, from })),
		Instruction(MovMemReg({ to, from: Rax })),
	]

	## The bits of a constant stored at a place.
	constant_items : { bits : U64, to : X86.Mem } -> List(Assembly.Statement)
	constant_items = |{ bits, to }| [
		Instruction(MovRegImm({ to: Rax, value: bits.to_i64_wrap() })),
		Instruction(MovMemReg({ to, from: Rax })),
	]

	## A slot read: refused while it is unready, or when it is no slot.
	slot_kind : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		name : Str,
	} -> Try(LoweringBasics.Kind, [Refused(Str)])
	slot_kind = |site, { state, slot, name }|
		match state.slots.get(slot) {
			Ok(Ready(kind)) => Ok(kind)
			Ok(Unready) | Ok(Unsure) => LoweringBasics.refusal(
				site,
				"${name} is read before its declaration has run, which throws in node",
			)
			Err(_) => crash "LoweringBasics.slot_kind: a slot of the frame"
		}

	## A slot written with the value on top of the stack: refused for a
	## function's name, and for a value that isn't a number, a boolean or
	## `undefined`.
	written_slot : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
	} -> Try(LoweringBasics.State, [Refused(Str)])
	written_slot = |site, { state, slot }| {
		match state.slots.get(slot) {
			Ok(Ready(Function(_))) => return LoweringBasics.refusal(
				site,
				"a function's name is assigned",
			)
			_ => {}
		}
		given = LoweringBasics.kind_below(state, 0)
		if !LoweringBasics.is_value_kind(given) and !LoweringBasics.is_integer(given) {
			return LoweringBasics.refusal(
				site,
				"a variable is given a function, `console` or a method",
			)
		}
		# An `Integer`'s bits are no value's, so one reaches a cell made a
		# double (Lowering's `integers_made`).
		if LoweringBasics.is_integer(given) and site.context.cells.contains(slot) {
			crash "LoweringBasics.written_slot: an Integer reaches no cell"
		}
		# A cell is shared with the closures that capture it, whose writes no
		# walk of this code sees. An integer slot holds its type's integer
		# (`integer_stored`).
		kind =
			if site.context.cells.contains(slot) {
				Value
			} else {
				match LoweringBasics.integer_slot_range(site.context, slot) {
					Ok(range) => LoweringBasics.integer_stored(given, range)
					Err(Plain) => given
				}
			}
		slots = state.slots.set(
			slot,
			Ready(kind),
		) ?? crash "LoweringBasics.written_slot: a slot of the frame"
		Ok({ ..state, slots })
	}

	## The kind an integer slot of the type's `range` holds once `given` is
	## written to it (x86/INTEGERS.md, §2): an `Integer` stays one, its range
	## cut to the type's; a number, a double's bits, is made the integer it is
	## (Lowering's `slot_stored`); any other kind is held as it is, and the walk demotes the
	## slot where it meets an `Integer`.
	integer_stored : LoweringBasics.Kind, IntegerSlots.TypeRange -> LoweringBasics.Kind
	integer_stored = |given, range|
		match given {
			Integer(held) => LoweringBasics.integer_within_type(held, range)
			_ if LoweringBasics.holds_double_bits(given) => Integer(range)
			_ => given
		}

	## The `Integer` of what lies both within `held` and within the type's
	## `range`. Where nothing does, the way is never taken (a trap's test or
	## kava's types rule every value out), and the type's range is as true
	## there as any: the one rule for an empty cut.
	integer_within_type : { low : I64, high : I64 }, IntegerSlots.TypeRange -> LoweringBasics.Kind
	integer_within_type = |held, range| {
		cut = { low: I64.max(held.low, range.low), high: I64.min(held.high, range.high) }
		if cut.low > cut.high {
			Integer(range)
		} else {
			Integer(cut)
		}
	}

	## Whether a kind's bits are a double's where kava's types prove it a
	## number: a double's, or a value's, whose bits are the double itself.
	## The one home of the question every truncation to an integer asks
	## (`truncated_items`).
	holds_double_bits : LoweringBasics.Kind -> Bool
	holds_double_bits = |kind|
		match kind {
			Number | Value => True
			_ => False
		}

	## The double at `from`, a whole number, made the integer it is at `to`
	## (`cvttsd2si`, exact below 2^63; a -0 becomes 0).
	truncated_items : { from : X86.Mem, to : X86.Mem } -> List(Assembly.Statement)
	truncated_items = |{ from, to }| [
		Instruction(MovsdLoad({ to: Xmm0, from })),
		Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
		Emit.store(to, Rax),
	]

	## The range of the type of a slot that keeps a typed integer as an
	## `Integer` (the context's `integer_slots`), or `Plain` for any other.
	integer_slot_range : LoweringBasics.Context, U64 -> Try(IntegerSlots.TypeRange, [Plain])
	integer_slot_range = |context, slot|
		match context.integer_slots.find_first(|whole| whole.slot == slot) {
			Ok(whole) => Ok(whole.range)
			Err(_) => Err(Plain)
		}

	## A jump's target: `skip` instructions on from the next, or back.
	forward : LoweringBasics.Site, U64 -> U64
	forward = |site, skip| site.at + 1 + skip

	## `++` or `--` of a slot holding a number: the slot stepped, and the old
	## value (postfix) or the new (prefix) pushed.
	update_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		step : Bytecode.Update,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	update_items = |site, { state, slot, step }| {
		kind = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
		if !LoweringBasics.is_numeric(kind) {
			return LoweringBasics.refusal(site, "`++` or `--` of a value that is not a number")
		}
		pushed = LoweringBasics.stack_place(site.code, state.stack_kinds.len())
		numbered = {
			..state,
			slots: state.slots.set(
				slot,
				Ready(Number),
			) ?? crash "LoweringBasics.update_items: a slot",
		}
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| LoweringBasics.step_items(SlotStepped({ kind, slot, step, pushed })),
				),
				LoweringBasics.with_top(numbered, Number),
			),
		)
	}

	## `o.k++`, `--o.k` and their kin, the receiver on top: the runtime's
	## read, step and write (`runtime_update_property_hashed`), its answer, the
	## old number or the new, in the receiver's place. A receiver that is
	## `undefined` or `null` throws node's TypeError in the read.
	property_update_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		key : Str,
		step : Bytecode.Update,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	property_update_items = |site, { state, key, step }| {
		kind = LoweringBasics.kind_below(state, 0)
		match kind {
			Object | Value | Null | Undefined => {}
			_ => return LoweringBasics.refusal(
				site,
				"`++` or `--` of the property `${key}` of ${LoweringBasics.kind_phrase(kind)}",
			)
		}
		receiver = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		fixity = match step.fixity {
			Postfix => 0
			Prefix => 1
		}
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(
					site,
					|_| LoweringBasics.step_items(
						PropertyStepped({
							receiver,
							key_label: LoweringBasics.text_label(site, key),
							hash: ObjectTable.key_hash(key),
							delta: step.delta,
							fixity,
						}),
					),
				),
				LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Number),
			),
		)
	}

	## What `update_items` and `property_update_items` decided to emit for
	## `++` or `--`.
	StepPlan : [
		## A slot's number checked and stepped, and its old value (postfix) or
		## its new (prefix) pushed at `pushed`.
		SlotStepped(
			{
				kind : LoweringBasics.Kind,
				slot : U64,
				step : Bytecode.Update,
				pushed : X86.Mem,
			},
		),

		## A property of the receiver at `receiver`, its key's literal at
		## `key_label` and its `hash`, stepped by `delta` in the runtime, its
		## old number (`fixity` 0) or its new (1) in the receiver's place.
		PropertyStepped(
			{
				receiver : X86.Mem,
				key_label : Str,
				hash : I64,
				delta : F64,
				fixity : I64,
			},
		),
	]

	## The statements that carry out a step plan.
	step_items : LoweringBasics.StepPlan -> List(Assembly.Statement)
	step_items = |plan|
		match plan {
			SlotStepped({ kind, slot, step, pushed }) => {
				checked = LoweringBasics.number_check_items({
					kind,
					place: LoweringBasics.slot_place(slot),
				})
				stepped = [
					Instruction(MovsdLoad({ to: Xmm0, from: LoweringBasics.slot_place(slot) })),
					Instruction(MovRegImm({ to: Rax, value: step.delta.to_bits().to_i64_wrap() })),
					Instruction(MovqToXmm({ to: Xmm1, from: Rax })),
					Instruction(
						Sse({
							operation: Addsd,
							to: Xmm0,
							from: Xmm1,
						}),
					),
					Instruction(MovsdStore({ to: LoweringBasics.slot_place(slot), from: Xmm0 })),
				]
				pushing = match step.fixity {
					Postfix => LoweringBasics.copy_items({
						from: LoweringBasics.slot_place(slot),
						to: pushed,
					}).concat(stepped)
					Prefix => stepped.append(Instruction(MovsdStore({ to: pushed, from: Xmm0 })))
				}
				checked.concat(pushing)
			}
			PropertyStepped({ receiver, key_label, hash, delta, fixity }) => [
				Emit.load(Rdi, receiver),
				Emit.address_of(Rsi, key_label),
				Emit.imm(R8, hash),
				Emit.imm(Rdx, delta.to_bits().to_i64_wrap()),
				Emit.imm(Rcx, fixity),
				Emit.call(ObjectTable.update_property_hashed),
				Emit.store(receiver, Rax),
			]
		}

	## Whether a kind may be a number: arithmetic on it is checked or free.
	is_numeric : LoweringBasics.Kind -> Bool
	is_numeric = |kind|
		match kind {
			Number | Value => True
			_ => False
		}

	## Whether two kinds may each be a number.
	are_numeric : (LoweringBasics.Kind, LoweringBasics.Kind) -> Bool
	are_numeric = |(one, other)| LoweringBasics.is_numeric(one) and LoweringBasics.is_numeric(other)

	## Whether two kinds may be ordered by `runtime_compare`: two numbers or two
	## strings, as far as is known.
	is_ordered : (LoweringBasics.Kind, LoweringBasics.Kind) -> Bool
	is_ordered = |kinds|
		match kinds {
			(Number, Number) | (Number, Value) | (Value, Number) | (Value, Value) => True
			(String, String) | (String, Value) | (Value, String) => True
			_ => False
		}

	## The kind `+` gives: a string when either is one, a number of two, and an
	## unknown value when either is unknown. Anything else isn't compiled.
	added_kind : (LoweringBasics.Kind, LoweringBasics.Kind) -> Try(LoweringBasics.Kind, [Unadded])
	added_kind = |kinds|
		match kinds {
			(Number, Number) => Ok(Number)
			(String, other) | (other, String) if LoweringBasics.is_value_kind(other) => Ok(String)
			(Value, other) | (other, Value) if LoweringBasics.is_value_kind(other) => Ok(Value)
			# An array or an object is made a string, so `+` joins.
			(Array(Boxed), other)
			| (other, Array(Boxed)) if LoweringBasics.is_value_kind(other) => Ok(String)
			(Object, other) | (other, Object) if LoweringBasics.is_value_kind(other) => Ok(String)
			# `undefined`, `null` and the booleans are made numbers.
			(one, other) if [one, other].all(LoweringBasics.is_primitive_number) => Ok(Number)
			_ => Err(Unadded)
		}

	## Whether `+` makes a kind a number: a number, `undefined`, `null` or a
	## boolean.
	is_primitive_number : LoweringBasics.Kind -> Bool
	is_primitive_number = |kind|
		match kind {
			Number | Boolean | Undefined | Null => True
			_ => False
		}

	## The statements that stop the program unless the value at `place` is a
	## number, for a kind that may not be one: the tag tested in line, no call.
	number_check_items : { kind : LoweringBasics.Kind, place : X86.Mem } -> List(Assembly.Statement)
	number_check_items = |{ kind, place }|
		LoweringBasics.unless_number_items({ kind, place, label: Runtime.not_a_number_stop })

	## The statements that jump to `label` unless the value at `place` is a
	## number, for a kind that may not be one; none for a number: the value
	## compared, unsigned, with the least tag's bits, as
	## `OperatorLowering.numbers_tested_items` tests two, 4 instructions where
	## the tag shifted down and compared took 5. They change `rax` (the value)
	## and `rcx` (the least tag's bits).
	unless_number_items : {
		kind : LoweringBasics.Kind,
		place : X86.Mem,
		label : Str,
	} -> List(Assembly.Statement)
	unless_number_items = |{ kind, place, label }|
		match kind {
			Number => []
			_ => [
				Emit.imm(Rcx, Boxing.tag_bits(Boxing.first_tag)),
				Emit.load(Rax, place),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(Ae, label),
			]
		}

	## The label of a piece of the code one instruction lowers to, past its
	## own place: its slow way, where a fast way's test fails, or its end.
	inner_label : LoweringBasics.Site, Str -> Str
	inner_label = |site, piece| "${LoweringBasics.place_label(site.context, site.at)}_${piece}"

	## A slow way's two labels: `slow`, where a fast way's failed test goes,
	## marked by `Emit.slow_mark`, and `done`, where the two ways meet
	## (`<kind>_slow` and `<kind>_done`, or `slow` and `done` for an empty
	## kind). Every slow way the lowering makes is named here, so ColdPaths
	## and Registers read it from its `SlowMark` and never from a name.
	slow_way : LoweringBasics.Site, Str -> { slow : Str, done : Str }
	slow_way = |site, kind|
		slow_way_at(LoweringBasics.place_label(site.context, site.at), kind)

	## Whether the answer the instruction at the site leaves on top is
	## dropped unread: the next instruction is a `Pop`, which reads nothing,
	## so on the way from this instruction no instruction sees the answer,
	## whatever other ways reach the `Pop`. Such an answer need not be made
	## (BuiltinLowering's `byte_push_items`, Lowering's `proved_after`).
	is_answer_dropped : LoweringBasics.Site -> Bool
	is_answer_dropped = |site|
		match site.code.ops.get(site.at + 1) {
			Ok(Pop) => True
			_ => False
		}

	## The flag in `al` (0 or 1) made a boolean's bits in `rax`.
	boolean_items : List(Assembly.Statement)
	boolean_items = [
		Instruction(MovzxByte({ to: Rax, from: Al })),
		Emit.imm(Rcx, Boxing.false_bits),
		Emit.plus(Rax, Rcx),
	]

	## A count and its noun, singular for one: `1 argument`, `2 arguments`.
	count_text : U64, Str -> Str
	count_text = |count, noun|
		if count == 1 {
			"1 ${noun}"
		} else {
			"${count.to_str()} ${noun}s"
		}

	## Whether the lowering refuses an `Integer` as the operand of the
	## instruction `depth` places below the top: the receiver of a property
	## read, write or step, of a method's lookup, or of an item read, write or
	## step. Each of Lowering's arms for them lowers a list of kinds that
	## leaves `Integer` out (`GetProperty`'s "the property of", `SetProperty`'s
	## "written", `property_update_items`, `MethodLookup`'s "the method of",
	## `GetIndex`'s "an index of", `SetIndex`'s "written", `UpdateIndex`'s "of
	## an item of"); this is the one list of where, which Versioning reads to
	## leave unguarded an array whose items a loop takes so (its
	## `has_object_item`). An arm that comes to take an `Integer` changes it.
	integer_operand_refused : Bytecode.Op, U64 -> Bool
	integer_operand_refused = |instruction, depth|
		match instruction {
			GetProperty(_, _) | UpdateProperty(_) | MethodLookup(_, _) => depth == 0
			SetProperty(_, _) | GetIndex(_) | UpdateIndex(_) => depth == 1
			SetIndex(_) => depth == 2
			_ => False
		}

	## A kind's words with their article: `a number`, `an array`.
	kind_phrase : LoweringBasics.Kind -> Str
	kind_phrase = |kind| {
		noun = LoweringBasics.kind_noun(kind)
		match kind {
			Array(_) | Numbers | Integers(_) | Int32Items | Object | Undefined => "an ${noun}"
			_ => "a ${noun}"
		}
	}

	## What a slot holds, in words: a kind's (`kind_phrase`), or that its
	## declaration hasn't run on every way here.
	slot_phrase : LoweringBasics.Slot -> Str
	slot_phrase = |slot|
		match slot {
			Ready(kind) => LoweringBasics.kind_phrase(kind)
			Unready => "nothing, its declaration not yet run"
			Unsure => "nothing on some ways, its declaration not run on all"
		}

	## A kind's words with no article: `number`, `array`.
	kind_noun : LoweringBasics.Kind -> Str
	kind_noun = |kind|
		match kind {
			Number => "number"
			Integer(_) => "number kept as an integer"
			Boolean => "boolean"
			Undefined => "undefined"
			Null => "null"
			String => "string"
			Array(_) => "array"
			Numbers => "array of numbers"
			Integers(_) => "array of whole numbers"
			Int32Items => "array of whole numbers of 32 bits"
			Object => "object"
			Value => "value of a kind not known before it runs"
			Method(name) => "method `${name}`"
			Function(_) | Closure(_) => "function"
			Console => "console"
			Log => "console.log"
			ErrorClass(name) | CollectionClass(name) | TimerFunction(name) => "`${name}`"
			Static(name) => "`${name}`"
			StaticMethod({ owner, name }) => "`${owner}.${name}`"
			Conversion({ name, at: _ }) => "`${name}`"
		}

	## The places of the `count` values on the stack from its place `base`:
	## a call's arguments, or a literal's items.
	stack_places : LoweringBasics.Site, { base : U64, count : U64 } -> List(X86.Mem)
	stack_places = |site, { base, count }| {
		var $places = []
		for at in 0..<count {
			$places = $places.append(LoweringBasics.stack_place(site.code, base + at))
		}
		$places
	}

	## The statements that put an array of the values at `places`, in order,
	## in `rax`: a call's arguments, for a routine that takes any count of
	## them.
	arguments_array_items : List(X86.Mem) -> List(Assembly.Statement)
	arguments_array_items = |places|
		LoweringBasics.array_made_items({ places, made_by: Runtime.new_array })

	## The same, the array made by the routine `made_by`, `Runtime.new_array`
	## or another of its shape.
	array_made_items : { places : List(X86.Mem), made_by : Str } -> List(Assembly.Statement)
	array_made_items = |{ places, made_by }| {
		var $filled = [Emit.imm(Rdi, places.len().to_i64_wrap()), Emit.call(made_by)]
		for (place, item) in places.map_with_index(|place, item| (place, item)) {
			$filled = $filled.concat([
				Emit.load(Rcx, place),
				Emit.store(Emit.mem(Rdx, (8 * item).to_i64_wrap()), Rcx),
			])
		}
		$filled
	}
}

## The bits of -0.
negative_zero_bits : U64
negative_zero_bits = 0x8000000000000000

## The `Integer` between two bounds, or `NotInteger` when either leaves
## ±2^53.
integer_within : I64, I64 -> Try(LoweringBasics.Kind, [NotInteger])
integer_within = |low, high|
	if low < 0 - LoweringBasics.integer_limit or high > LoweringBasics.integer_limit {
		Err(NotInteger)
	} else {
		Ok(Integer({ low, high }))
	}

## The `Integer` of a product of two ranges: its bounds are the least and the
## most of the four corners' products, each first checked as a double, so the
## integers' products can't overflow 64 bits. A range that holds 0 times one
## that holds a negative may give -0, and gives `NotInteger`.
integer_product : { low : I64, high : I64 },
{ low : I64, high : I64 } -> Try(
	LoweringBasics.Kind,
	[NotInteger],
)
integer_product = |one, other| {
	holds_zero = |range| range.low <= 0 and range.high >= 0
	if (holds_zero(one) and other.low < 0) or (holds_zero(other) and one.low < 0) {
		return Err(NotInteger)
	}
	corners = [
		(one.low, other.low),
		(one.low, other.high),
		(one.high, other.low),
		(one.high, other.high),
	]
	far = 2.0 * LoweringBasics.integer_limit.to_f64()
	if corners.any(|(a, b)| a.to_f64() * b.to_f64() > far or a.to_f64() * b.to_f64() < 0 - far) {
		return Err(NotInteger)
	}
	var $low = one.low * other.low
	var $high = $low
	for (a, b) in corners {
		$low = I64.min($low, a * b)
		$high = I64.max($high, a * b)
	}
	integer_within($low, $high)
}

## The `Integer` of a remainder of two ranges. The divisor's range must hold
## no 0 (`x % 0` is NaN), and the dividend's no negative: the remainder's
## sign is the dividend's, so a negative one that divides evenly gives -0. A
## divisor's sign is dropped, as JavaScript's `n % -d` is `n % d`. The
## remainder is at most the dividend and less than the divisor's largest
## size, and a dividend below the divisor's least size is its own remainder.
integer_remainder : { low : I64, high : I64 },
{ low : I64, high : I64 } -> Try(
	LoweringBasics.Kind,
	[NotInteger],
)
integer_remainder = |dividend, divisor| {
	if dividend.low < 0 or (divisor.low <= 0 and divisor.high >= 0) {
		return Err(NotInteger)
	}
	(least, most) =
		if divisor.low > 0 {
			(divisor.low, divisor.high)
		} else {
			(0 - divisor.high, 0 - divisor.low)
		}
	if dividend.high < least {
		Ok(Integer(dividend))
	} else {
		Ok(Integer({ low: 0, high: I64.min(dividend.high, most - 1) }))
	}
}

## A range of integers, as an `Integer` holds one.
WordRange : { low : I64, high : I64 }

## Every unsigned 32-bit integer.
every_unsigned : WordRange
every_unsigned = { low: 0, high: 4294967295 }

## The signed 32-bit integers an operand of this kind is made: its own
## range when it is an `Integer` within them, else any.
signed_range : LoweringBasics.Kind -> WordRange
signed_range = |kind|
	match kind {
		Integer(range) if LoweringBasics.is_int32(kind) => range
		_ => LoweringBasics.int32_range
	}

## The unsigned 32-bit integers `>>>`'s first operand of this kind is made:
## its own range when it is an `Integer` within them, else any.
unsigned_range : LoweringBasics.Kind -> WordRange
unsigned_range = |kind|
	match kind {
		Integer(range) if range.low >= 0 and range.high <= every_unsigned.high => range
		_ => every_unsigned
	}

## A shift's count, 0 to 31, when its operand is one known integer.
shift_count_of : LoweringBasics.Kind -> Try(U8, [Unknown])
shift_count_of = |kind|
	match kind {
		Integer({ low, high }) if low == high => Ok(I64.bitwise_and(low, 31).to_u8_wrap())
		_ => Err(Unknown)
	}

## `&` of two ranges: at most a side that can't be negative, whose bits the
## answer is among.
anded_range : WordRange, WordRange -> WordRange
anded_range = |one, other|
	if one.low >= 0 and other.low >= 0 {
		{ low: 0, high: I64.min(one.high, other.high) }
	} else if one.low >= 0 {
		{ low: 0, high: one.high }
	} else if other.low >= 0 {
		{ low: 0, high: other.high }
	} else {
		LoweringBasics.int32_range
	}

## `|` or `^` of two ranges: two sides that can't be negative give an answer
## among the bits of the larger one's highest.
united_range : WordRange, WordRange -> WordRange
united_range = |one, other|
	if one.low >= 0 and other.low >= 0 {
		{ low: 0, high: ones_through(I64.max(one.high, other.high)) }
	} else {
		LoweringBasics.int32_range
	}

## The least `2^k - 1` at least `most`, at least 0: every bit up to
## `most`'s highest set.
ones_through : I64 -> I64
ones_through = |most| {
	var $ones = 0
	while $ones < most {
		$ones = $ones * 2 + 1
	}
	$ones
}

## `<<` of a range by a known count: each end shifted, when both stay
## within 32 bits, signed; any other gives any.
left_shifted_range : WordRange, Try(U8, [Unknown]) -> WordRange
left_shifted_range = |range, count|
	match count {
		Ok(by) => {
			low = range.low.shl_wrap(by)
			high = range.high.shl_wrap(by)
			if LoweringBasics.is_int32(Integer({ low, high })) {
				{ low, high }
			} else {
				LoweringBasics.int32_range
			}
		}
		Err(Unknown) => LoweringBasics.int32_range
	}

## `>>` of a range: each end shifted by a known count (rounding down, as
## the arithmetic shift does); by any count, the range with 0, or -1 for one
## all below it, taken in.
right_shifted_range : WordRange, Try(U8, [Unknown]) -> WordRange
right_shifted_range = |range, count|
	match count {
		Ok(by) => { low: range.low.shr_wrap(by), high: range.high.shr_wrap(by) }
		Err(Unknown) => {
			low: I64.min(range.low, 0),
			high: if range.high >= 0 {
				range.high
			} else {
				-1
			},
		}
	}

## `>>>` of an unsigned range: each end shifted by a known count; by any
## count, from 0 to its most.
unsigned_shifted_range : WordRange, Try(U8, [Unknown]) -> WordRange
unsigned_shifted_range = |range, count|
	match count {
		Ok(by) => { low: range.low.shr_wrap(by), high: range.high.shr_wrap(by) }
		Err(Unknown) => { low: 0, high: range.high }
	}

## `dividend` over `divisor`, at least 1, rounded down.
floor_of_quotient : I64, I64 -> I64
floor_of_quotient = |dividend, divisor| {
	truncated = dividend // divisor
	if dividend < 0 and truncated * divisor != dividend {
		truncated - 1
	} else {
		truncated
	}
}

## A range's least and most, for the expects.
Bounds : (I64, I64)

## An `Integer`, or none, for the expects.
IntegerAnswer : Try(LoweringBasics.Kind, [NotInteger])

## `+`, `-` or `*` of two ranges, for the expects.
arithmetic_of_ranges : Ast.BinaryOperator -> (Bounds, Bounds -> IntegerAnswer)
arithmetic_of_ranges = |operator| |(one_low, one_high), (other_low, other_high)| {
	left = Integer({ low: one_low, high: one_high })
	right = Integer({ low: other_low, high: other_high })
	LoweringBasics.integer_arithmetic({ operator, left, right })
}

## The `Integer` between two bounds, for the expects.
between : I64, I64 -> IntegerAnswer
between = |low, high| Ok(Integer({ low, high }))

## A sum or a difference stays an `Integer` up to ±2^53 exactly, and is none
## one past it either way.
expect {
	limit = LoweringBasics.integer_limit
	sum = arithmetic_of_ranges(Add)
	difference = arithmetic_of_ranges(Subtract)
	sum((0, limit - 1), (1, 1)) == between(1, limit)
		and sum((0, limit), (1, 1)) == Err(NotInteger)
		and difference((0 - limit + 1, 0), (1, 1)) == between(0 - limit, -1)
		and difference((0 - limit, 0), (1, 1)) == Err(NotInteger)
		and difference((0, 10), (0, 4)) == between(-4, 10)
}

## A product that may be -0 (a range holding 0 times one holding a negative,
## either way round) is no `Integer`; one of factors that can't be is, with
## its corners' bounds; one past 2^53 is none.
expect {
	product = arithmetic_of_ranges(Multiply)
	product((0, 5), (-1, -1)) == Err(NotInteger)
		and product((-3, 2), (0, 0)) == Err(NotInteger)
		and product((1, 5), (-3, -1)) == between(-15, -1)
		and product((-2, 3), (2, 4)) == between(-8, 12)
		and product((0, 5), (2, 3)) == between(0, 15)
		and product((0, 94906265), (0, 94906265)) == between(0, 9007199136250225)
		and product((0, 94906267), (0, 94906267)) == Err(NotInteger)
		and product((0, 4294967296), (0, 4294967296)) == Err(NotInteger)
}

## A remainder is an `Integer` when its divisor can't be 0 and its dividend
## can't be negative, between 0 and one less than the divisor's largest size
## (or the dividend's most), a dividend below the divisor its own; one that
## may be NaN or -0 is none.
expect {
	remainder = arithmetic_of_ranges(Remainder)
	limit = LoweringBasics.integer_limit
	remainder((0, limit), (4, 4)) == between(0, 3)
		and remainder((0, 2), (4, 4)) == between(0, 2)
		and remainder((5, 9), (16, 16)) == between(5, 9)
		and remainder((0, 100), (1, 4294967297)) == between(0, 100)
		and remainder((0, limit), (-3, -3)) == between(0, 2)
		and remainder((-1, 10), (4, 4)) == Err(NotInteger)
		and remainder((0, 10), (0, 4)) == Err(NotInteger)
		and remainder((0, 10), (-2, 3)) == Err(NotInteger)
}

## `Math.floor(a / b)` is an `Integer` when `b` is at least 1, rounded down
## for a negative dividend, its bounds the corners'; a divisor that may be 0
## or negative gives none.
expect {
	quotient = |(one_low, one_high), (other_low, other_high)|
		LoweringBasics.integer_floor_quotient(
			Integer({ low: one_low, high: one_high }),
			Integer({ low: other_low, high: other_high }),
		)
	quotient((0, 199999), (16, 16)) == between(0, 12499)
		and quotient((-7, 7), (4, 4)) == between(-2, 1)
		and quotient((-7, 7), (2, 5)) == between(-4, 3)
		and quotient((-9, -5), (2, 3)) == between(-5, -2)
		and quotient((0, 10), (0, 4)) == Err(NotInteger)
		and quotient((0, 10), (-3, -1)) == Err(NotInteger)
}

## A bitwise operator's answer is a 32-bit integer whatever its operands, its
## range narrowed by theirs: `x & 255` is 0 to 255 of any `x`, `>>> 0` 0 to
## 2^32 - 1, `>> k` shrinks a range by 2^k, `|` of two that can't be negative
## fills the larger one's bits, and an operand past 32 bits narrows nothing.
expect {
	given = |(low, high)| Integer({ low, high })
	whole = |low, high| Integer({ low, high })
	ranged = |operator| |left, right|
		LoweringBasics.bitwise_kind({
			operator,
			left: given(left),
			right: given(right),
		})
	numbered = |operator| |right|
		LoweringBasics.bitwise_kind({
			operator,
			left: Number,
			right: given(right),
		})
	anded = ranged(BitAnd)
	unsigned = ranged(ShiftRightUnsigned)
	signed = ranged(ShiftRight)
	shifted = ranged(ShiftLeft)
	i32 = LoweringBasics.int32_range
	every = whole(i32.low, i32.high)
	numbered(BitAnd)((255, 255)) == whole(0, 255)
		and anded((0, 1000), (0, 15)) == whole(0, 15)
		and anded((0, 4294967295), (255, 255)) == whole(0, 255)
		and ranged(BitOr)((0, 5), (0, 9)) == whole(0, 15)
		and ranged(BitExclusiveOr)((0, 6), (1, 1)) == whole(0, 7)
		and ranged(BitOr)((-1, 5), (1, 1)) == every
		and numbered(ShiftRightUnsigned)((0, 0)) == whole(0, 4294967295)
		and numbered(ShiftRightUnsigned)((28, 28)) == whole(0, 15)
		and unsigned((0, 1000), (0, 31)) == whole(0, 1000)
		and signed((-1000, 1000), (3, 3)) == whole(-125, 125)
		and signed((-1000, 1000), (35, 35)) == whole(-125, 125)
		and signed((-9, -3), (0, 31)) == whole(-9, -1)
		and numbered(ShiftRight)((16, 16)) == whole(-32768, 32767)
		and shifted((0, 255), (8, 8)) == whole(0, 65280)
		and shifted((0, 255), (24, 24)) == every
		and shifted((0, 4294967296), (1, 1)) == every
		and LoweringBasics.bitwise_not_kind(whole(0, 255)) == whole(-256, -1)
		and LoweringBasics.bitwise_not_kind(Value) == every
}

## A literal is an `Integer` when it is whole, within ±2^53 and not -0; a
## step that would pass 2^53 gives none.
expect {
	limit = LoweringBasics.integer_limit
	literal = LoweringBasics.integer_of_literal
	literal(7.0) == between(7, 7)
		and literal(-9007199254740992.0) == between(0 - limit, 0 - limit)
		and literal(9007199254740994.0) == Err(NotInteger)
		and literal(-0.0) == Err(NotInteger)
		and literal(2.5) == Err(NotInteger)
		and LoweringBasics.integer_stepped(Integer({ low: 0, high: limit }), 1.0) == Err(NotInteger)
}

## `-` of an `Integer` turns its range over; one that may be 0 is an
## `Integer` only where its answer can't be -0, and none past ±2^53 is one.
expect {
	limit = LoweringBasics.integer_limit
	i32 = LoweringBasics.int32_range
	negated = |low, high, zero|
		LoweringBasics.integer_negation({ operand: Integer({ low, high }), zero })
	negated(1, 1, False) == between(-1, -1)
		and negated(-5, -2, False) == between(2, 5)
		and negated(0, 3, False) == Err(NotInteger)
		and negated(-3, 0, False) == Err(NotInteger)
		and negated(0, 3, True) == between(-3, 0)
		and negated(i32.low, i32.high, True) == between(0 - i32.high, 0 - i32.low)
		and negated(0 - limit, limit, True) == between(0 - limit, limit)
		and negated(0 - limit - 1, 5, True) == Err(NotInteger)
		and LoweringBasics.integer_negation({ operand: Number, zero: True }) == Err(NotInteger)
}

## A kind kava's types name, as a lowering's kind.
kava_kind : LoweringBasics.KavaKind -> LoweringBasics.Kind
kava_kind = |kind|
	match kind {
		# An integer type's value is an `Integer` of its type's range, which
		# Lowering's `proved_after` makes of a double's bits.
		Whole(range) => Integer(range)
		Number => Number
		String => String
		Boolean => Boolean
		# The layout its item type is stored in (ItemLayouts' `stored_layout`).
		Array(item) => Array(ItemLayouts.stored_layout(item))
		Object => Object
	}

## Two arrays of different layouts are two kinds: where two ways meet they
## give a `Value`, whose tag is tested, as does a walk's array that kava's
## types prove is in another layout; arrays of one layout meet as that
## array, and a proved array of the walk's own layout leaves the walk's.
expect {
	boxed = Array(Boxed)
	bytes = Array(Bytes)
	LoweringBasics.met_kind(boxed, bytes) == Ok(Value)
		and LoweringBasics.met_kind(bytes, bytes) == Ok(bytes)
		and LoweringBasics.proved_top(boxed, bytes) == Ok(Value)
		and LoweringBasics.proved_top(boxed, boxed) == Err(Kept)
		and LoweringBasics.proved_top(Value, bytes) == Ok(bytes)
		and LoweringBasics.proved_top(String, bytes) == Err(Kept)
		and LoweringBasics.proved_top(Numbers, Array(Words32)) == Ok(Value)
		and LoweringBasics.proved_top(
			Integers({
				low: 0,
				high: 9,
				laid: Boxed,
			}),
			bytes,
		) == Ok(Value)
		and LoweringBasics.proved_top(Int32Items, bytes) == Ok(Value)
		and LoweringBasics.proved_top(Numbers, boxed) == Err(Kept)
}

## A typed parameter meets its proved kind as a value on top does: a
## `Value` takes it, an array of another layout becomes a `Value`, and an
## array of the same layout, or a kind proved of nothing, stands.
expect {
	parameter = LoweringBasics.proved_parameter
	parameter(Value, Ok(Array(Bytes))) == Array(Bytes)
		and parameter(Array(Boxed), Ok(Array(Bytes))) == Value
		and parameter(Array(Boxed), Ok(Array(Boxed))) == Array(Boxed)
		and parameter(Array(Boxed), Err(NoKind)) == Array(Boxed)
}

## `sort` and `reverse` give their receiver: an array in its layout, the
## walk's refinements as `Array(Boxed)`, and a `Value` as a `Value`.
expect {
	LoweringBasics.kept_receiver_kind(Array(Bytes)) == Array(Bytes)
		and LoweringBasics.kept_receiver_kind(Numbers) == Array(Boxed)
		and LoweringBasics.kept_receiver_kind(Value) == Value
}

## A kava array's kind takes the layout its item type is stored in: bytes
## for a `boolean[]`, words for an `i64[]` (LaidOut.roc may keep a
## program's boxed), boxed values for every other type today.
expect {
	kava_kind(Array(Boolean)) == Array(Bytes)
		and kava_kind(Array(Whole64)) == Array(Words64)
		and kava_kind(Array(Number)) == Array(Boxed)
		and kava_kind(Array(Array)) == Array(Boxed)
}

## `slow_way`'s labels past the instruction's place label `place`.
slow_way_at : Str, Str -> { slow : Str, done : Str }
slow_way_at = |place, kind| {
	named = |piece| if (kind == "") "${place}_${piece}" else "${place}_${kind}_${piece}"
	{ slow: named("slow"), done: named("done") }
}

## A slow way's labels, and the `SlowMark` that starts it naming its `done`.
expect {
	field = slow_way_at("code_0_7", "field")
	plain = slow_way_at("code_0_7", "")
	field == { slow: "code_0_7_field_slow", done: "code_0_7_field_done" }
		and plain == { slow: "code_0_7_slow", done: "code_0_7_done" }
		and (
			match Emit.slow_mark(field) {
				SlowMark({ label, done }) => label == field.slow and done == field.done
				_ => False
			}
		)
}

## Each of `item_read_receivers` gives its arm's answer of `item_read_kind`,
## the last the `_` arm's `Value` (an arm with no receiver is not seen).
expect {
	answers = LoweringBasics.item_read_receivers.map(LoweringBasics.item_read_kind)
	answers == [
		Integer({ low: 0, high: 0 }),
		LoweringBasics.int32_integer,
		Number,
		Value,
	]
}
