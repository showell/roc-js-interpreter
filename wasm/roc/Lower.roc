## This module lowers a program's bytecode to a WebAssembly module, for
## programs of numbers and strings: a JavaScript number held as an `f64` (a
## parameter, a variable, an argument, a function's result), the arithmetic
## `+ - * / %`, the comparisons, whose booleans are `i32`s, 0 or 1, that
## variables hold, functions take and return and console.log prints, `if`,
## the loops with `break` and `continue`, calls between the program's
## function declarations, `return`, and `console.log` of numbers, strings
## and booleans, which the module prints itself
## through WASI (wasm/roc/Printing.roc, NumberText.roc), the methods of
## `Math` that are wasm instructions (wasm/roc/Math.roc), and top-level
## variables that functions read and nothing changes (`TopConstant`).
## Arrays (wasm/roc/Arrays.roc) and plain objects
## (wasm/roc/Objects.roc) are their own kinds. Anything else (a closure over
## a variable that changes, a `try`, a class) is refused with a line naming
## the construct, never compiled to a wrong answer.
##
## **A string is a NaN-boxed `i64`** (wasm/roc/Strings.roc, js-x86's tag;
## wasm/roc/StringLayout.roc's layout, js-x86's and a word of its UTF-16
## units): a literal, `+` of two strings or of a string and a number (the
## runtime spells the number), a template literal, `===` and `!==`, the
## orderings by UTF-16's code units (Strings.roc's `compare`), `.length`, a
## test, a variable that holds strings, a parameter and a result, and
## console.log. Every value's kind is known before
## the module is made, so a number is never boxed: its local is an `f64` and
## its code what it was before strings, and a string's local is an `i64`. A
## variable holds one kind in all its function, so a variable holding a
## number at one place and a string at another is refused.
##
## **The bytecode's stack is wasm's own where it maps directly.** Inside a
## run of instructions with no control between them, a value is left on
## wasm's stack for the instruction that takes it. Before each `block`,
## `loop`, `if`, `br` and test the values left are set into locals, one a
## depth of the stack and a kind, and the code after the control gets them
## back from there. So the two arms of a `Skip*`-style jump, one keeping
## its value and one dropping it (wasm/roc/Structure.roc), both find the
## values below it where they were, and a dropped one is never read.
##
## **Before any code is made, a pass over each function's places** finds
## the kinds on the stack at each place and the variables certainly
## assigned there, and refuses what isn't compiled: a read of a variable
## that may not be assigned yet, two kinds meeting at one place, or any
## instruction outside the subset. The control's shape is Structure.roc's.
##
## **An object that never leaves its function is never allocated.** Each
## object literal js-x86's escape facts prove `Local` (x86/roc/Escapes.roc:
## no value it makes is returned, stored into the heap or a cell, passed to
## a call or thrown) is scalar replaced: its object is a `Scalar`, a kind
## with no wasm value, and each of its fields a wasm local of the field's
## type. The lowering takes such an object only where a heap object's place
## would make no difference: a literal's field, a get, a set, `+=`, `++` and
## `--` of a key its literal wrote (each a `local.get` or `local.set`), a
## plain variable naming it, and the stack's moves (`Duplicate`, `Swap`,
## `Pop` and their kin). Any other use (`===`, which asks which object it
## is; a test; a call; printing) is refused for it, and the code is lowered
## with its objects allocated (`code_lowered`), so the facts' `Local` is
## the escape proof and this lowering adds only which uses it can take. One
## site's objects share its locals, so a literal made again while its last
## object is still reachable is refused the same way (`scalar_made`).
##
## **A call names its function statically.** A function declaration is
## made at the start of its code (`MakeClosure` then `SetBoxed`, hoisted),
## and a box set so, or one a closure captures from such a box, holds that
## function for good; reading it names the function, and a call of it is a
## wasm `call`. Code k is function 2 + k: WASI's `fd_write` and
## `proc_exit` come first, and the runtime's routines (Printing.roc's list)
## after the codes.
##
## **Each trap kava found is checked mode's** (KavaProgram.Read's `traps`):
## an integer's answer past its type's range after its operation
## (`range_guarded`), a zero divisor before `%` (`zero_guarded`), an item
## read outside its array before it lands (`item_guarded`), and a
## conversion's and `divTrunc`'s in their calls (`conversion_called`), each a
## call of Printing.roc's `kava_trap` with checked mode's message, which
## ends the run with exit 1.
import js.Ast
import js.Bytecode
import js.Compile
import js.Successors
import js.InstructionSamples
import js.Parser
import Arguments
import Arrays
import Classes
import Kinds
import Math
import Objects
import PassReset
import RemadeDead
import Printing
import SlotEffects
import StringLayout
import Strings
import Structure
import Wasm
import kava.KavaTypes
import kava.KavaTyping
import x86.Intermediate
import x86.LoweringBasics

Lower :: [].{

	## The module a program's text compiles to, or the line that says why it
	## has none: the parser's fault, the bytecode compiler's, the analysis's
	## refusal (`refused: <x86's text>`, Kinds.roc), or this lowering's
	## (`refused: <what> (code <k>, instruction <place>)`).
	module_of : Str -> Try(Wasm.Module, Str)
	module_of = |src| {
		tree = match Parser.program_of(src, Core) {
			Ok(parsed) => parsed
			Err(fault) => {
				place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
				return Err("${fault.why} (${place})")
			}
		}
		Lower.tree_module(
			tree,
			{
				proved: LoweringBasics.unannotated,
				signatures: Dict.empty(),
				bindings: Dict.empty(),
				operations: Dict.empty(),
				exports: [],
			},
		)
	}

	## The module a program's tree compiles to (a KavaScript program's, as
	## kava's front end hands it on, wasm/roc/JsToWasm.roc), or the line that
	## says why it has none. `exports` names top-level functions the host
	## calls (wasm/README.md, "The browser's calling convention").
	tree_module : Ast.Program,
	{
		proved : LoweringBasics.Proved,
		signatures : Dict(Ast.Where, KavaTyping.Signature),
		bindings : Dict(Ast.Where, KavaTypes.Shape),
		operations : Dict(KavaTyping.Site, KavaTypes.Shape),
		exports : List(Str),
	} -> Try(Wasm.Module, Str)
	tree_module = |tree, { proved, signatures, bindings, operations, exports }| {
		program = match Compile.program(tree) {
			Ok(compiled) => compiled
			Err(Unsupported(why)) => return Err(why)
		}
		# The program the analysis lowered (Kinds.roc), so each place here is
		# the place its facts name. No program is lowered without facts: one
		# the analysis refuses is refused here with its reason, whose rules
		# have one home.
		match Kinds.facts_of(program) {
			Ok(facts) => {
				code_types = typed_signatures(facts.program, signatures)
				whole_locals = whole_locals_of(facts.program, bindings)
				top_scope = scope_size(tree)
				program_module(
					facts,
					{
						code_types,
						whole_locals,
						traps: proved.traps,
						operations,
						exports,
						top_scope,
					},
				)
			}
			Err(why) => Err("refused: ${why}")
		}
	}

	## The refusal's line for a program's text, or `compiled` when it
	## compiles: what the expects hold.
	refusal_text : Str -> Str
	refusal_text = |src| match module_of(src) {
		Ok(_) => "compiled"
		Err(why) => why
	}
}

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
	# An array (wasm/roc/Arrays.roc), a NaN-boxed `i64`, by its items' mark.
	Array(Str),
	# An array's `push`, which a method lookup on it finds.
	ArrayPush,
	# A plain object (wasm/roc/Objects.roc), a NaN-boxed `i64`, by its shape:
	# the keys its literal writes and what each holds.
	Object(Str),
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
	HoldsArray(Str),
	HoldsObject(Str),
	HoldsScalar(Replaced),
]

## A scalar replaced object's site, by its `NewObject`'s place, and its
## shape so far.
Replaced : { site : U64, shape : Str }

## Where the fields of the scalar replaced objects of a code are: unplaced
## while the pass over its places finds their shapes (`states_of`, whose
## instructions are dropped), then the first local of each site's, its fields
## after it in their shape's order.
Placement : [Unplaced, Placed(List({ site : U64, first : U64 }))]

## An empty array literal's items' mark, by its site (Arrays.pending_mark):
## the kind of what a push or a store onto it puts in, gathered as the
## signatures are.
Hint : { site : Str, mark : Str }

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
## before any read of it can run, whatever calls come first. The program's own code keeps it in its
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
	# gathered, each site's mark (empty while gathering).
	hints : List(Hint),
	hint_marks : Dict(Str, Str),
	# Each string constant's address in memory, by its text.
	constants : Dict(Str, U64),
	routines : U64,
	imported : U64,
	# The top-level constants, by slot.
	top_constants : Dict(U64, TopConstant),
	# The program's classes, their instances' shapes by the class's name, and
	# the address of an instance's mark.
	classes : List(Classes.Class),
	instances : Dict(Str, Str),
	mark_at : U64,
	# Every code's signature, this one's among them.
	signatures : List(Signature),
	signature : Signature,
	# While the signatures are gathered, a call's arguments and a return's
	# value aren't held to them.
	gathering : Bool,
	# What kava's types prove each operation answers (KavaTyping.Proved's
	# `expressions`), and the plain variables they prove integers, each an
	# `i64` local.
	operations : Dict(KavaTyping.Site, KavaTypes.Shape),
	integer_slots : Set(U64),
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
}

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

## The two imports every module has, WASI's `fd_write` (function 0) and
## `proc_exit` (function 1, a trap's exit); a module whose program reads
## `process.argv` has Arguments.roc's two after them (`program_module`'s
## `imported`).
imports_count : U64
imports_count = 2

## What of Arguments.roc a program uses: `process.argv` where a code names
## `process`, `Number` where a code loads it.
arguments_uses : Bytecode.Program -> Arguments.Uses
arguments_uses = |program| {
	missing = "Lower.arguments_uses: `Number` is a core builtin"
	core = Ast.global_names_of(Core)
	number_place = core.find_first_index(|name| name == "Number") ?? crash missing
	var $uses = { arguments: False, numbers: False }
	for code in program.codes {
		for instruction in code.ops {
			match instruction {
				MissingName({ name: "process", .. }) => {
					$uses = { ..$uses, arguments: True }
				}
				LoadBuiltin(place) if place == number_place => {
					$uses = { ..$uses, numbers: True }
				}
				_ => {}
			}
		}
	}
	$uses
}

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

## A refusal of a variable that holds both kinds.
mixed_slot : Str
mixed_slot = "a variable holding a number and a string"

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

## A value kind's wasm type: a number's `f64`, a boolean's `i32`, a string's
## or an array's NaN-boxed `i64`.
value_type : Kind -> Wasm.ValueType
value_type = |kind| match kind {
	Boolean => I32
	Text | Array(_) | Object(_) | Integer => I64
	_ => F64
}

## A number for each of `value_type`'s types, to compare them by.
value_code : Kind -> U8
value_code = |kind| match kind {
	Boolean => 1
	Text | Array(_) | Object(_) => 2
	Undefined => 3
	Integer => 4
	_ => 0
}

## The largest double up to which every integer is exact, 2^53.
exact_limit : F64
exact_limit = 9007199254740992.0

## The item at an index every caller knows is inside the list.
item_at : List(item), U64 -> item
item_at = |items, index| items.get(index) ?? crash "Lower.item_at: an index inside its list"

## The list with the item at an index every caller knows is inside it set.
item_set : List(item), { index : U64, replacement : item } -> List(item)
item_set = |items, { index, replacement }|
	items.set(index, replacement) ?? crash "Lower.item_set: an index inside its list"

## The module of a compiled program: the import, a type for `main`, one for
## each arity, and every code a function, then the runtime's routines, a
## memory exported as `memory`, the string constants and the runtime's area
## in data segments, and the heap's next address in global 0. `main` is
## exported as `_start` too, the name a WASI host calls. Each function
## `exports` names is exported by its name, lowered though the program never
## calls it, and with any, global 0 as `heap`.
program_module : Kinds.Facts,
{
	code_types : List(Typed),
	whole_locals : List(List(U64)),
	traps : List(LoweringBasics.Trap),
	operations : Dict(KavaTyping.Site, KavaTypes.Shape),
	exports : List(Str),
	top_scope : U64,
} -> Try(Wasm.Module, Str)
program_module = |facts, given| {
	{
		code_types,
		whole_locals,
		traps,
		operations,
		exports,
		top_scope,
	} = given
	program = facts.program
	exported = exported_codes(program, exports)?
	classes = Classes.classes_of(program).map_err(|why| "refused: ${why}")?
	uses = arguments_uses(program)
	# The imports' count: the two every module has, then Arguments.roc's.
	imported = imports_count + Arguments.argument_imports(uses).len()
	# `Number` of a string stops with a text of its own (Arguments.roc).
	texts = if uses.numbers {
		with_trap_texts(program_texts(program), traps).append(Arguments.number_text)
	} else {
		with_trap_texts(program_texts(program), traps)
	}
	constants = Strings.constants(texts)
	# An instance's mark (Classes.roc), after the constants, where the
	# program has a class.
	mark_at = Strings.data_start + constants.bytes.len()
	constant_bytes = if classes.is_empty() {
		constants.bytes
	} else {
		constants.bytes.concat(Classes.mark_bytes)
	}
	routines = imported + program.codes.len()
	heap = !constants.places.is_empty() or makes_blocks(program) or uses.arguments
	# The traps by place, each place's in kava's order, so an instruction's
	# traps are a lookup, not a scan of every trap (QUADRATIC.md, entry 14).
	var $by_place = Dict.empty()
	for trap in traps {
		# Taken out before it grows (QUADRATIC.md's class B).
		earlier = $by_place.get(trap.at) ?? []
		$by_place = $by_place.insert(trap.at, [])
		$by_place = $by_place.insert(trap.at, earlier.append(trap))
	}
	unknown = {
		constants: first_by_key(constants.places, { key: |each| each.text, value: |each| each.at }),
		routines,
		imported,
		heap,
		top_constants: [],
		operations,
		hints: [],
		classes,
		mark_at,
		replaceable_sites: facts.replaceable_sites,
		owned_sites: facts.owned_sites,
		owned_strings: [],
		frees: exported.is_empty(),
		whole_locals,
		traps: $by_place,
		top_scope,
		slot_uses: [],
		clean_codes: Set.empty(),
		allocating_codes: Set.empty(),
	}
	top_constants = top_constants_of(program, { unknown, code_types })
	slot_uses = slot_uses_of(program, { top_slots: top_constants.map(|each| each.slot), classes })
	gathered = signatures_of(
		program,
		{ shared: { ..unknown, top_constants, slot_uses }, code_types },
	)?
	hints = settled_hints(program, gathered.hints)
	resolved = gathered.signatures.map(
		|each| {
			parameters: each.parameters.map(|kind| resolved_kind(kind, hints)),
			result: resolved_kind(each.result, hints),
		},
	)
	gathered_shared = {
		..unknown,
		top_constants: top_constants.map(|each| { ..each, kind: resolved_kind(each.kind, hints) }),
		hints,
		slot_uses,
	}
	signatures = integer_signatures(
		program,
		{ gathered: resolved, code_types, shared: gathered_shared },
	)
	# The gathering's walks, for the last lowering to take where they are its
	# own (`settled_states`).
	settled = {
		signatures: gathered.signatures,
		walks: gathered.walks,
		constants_kept: top_constants == gathered_shared.top_constants
			and !top_constants.any(|each| is_pending_kind(each.kind)),
	}
	# The codes as the heap's hand back reads them (wasm/roc/PassReset.roc),
	# from the states their last lowering finds (`reset_states`); a code with
	# none is never clean, and may allocate.
	walked_codes = program.codes.map_with_index(
		|_, index|
			if Kinds.is_unreached(facts, index) {
				Err(Unreached)
			} else {
				reset_states(
					program,
					{ index, shared: gathered_shared, signatures, settled },
				).map_err(|_| Unreached)
			},
	)
	reset_codes = program.codes.map_with_index(
		|code, index|
			match walked_codes.get(index) {
				Ok(Ok(states)) =>
					match reset_code(
						code,
						{
							states,
							slots: item_at(slot_uses, index),
							presized: [],
						},
					) {
						Ok(made) => Walked(made)
						Err(_) => Unwalked
					}
				_ => Unwalked
			},
	)
	# The strings' facts, read only where a code may free one.
	owned_strings =
		if gathered_shared.frees and heap {
			places = program.codes.map_with_index(
				|code, index|
					match walked_codes.get(index) {
						Ok(Ok(states)) => string_places(code, states)
						_ => []
					},
			)
			if places.any(|each| !each.is_empty()) or program.codes.any(has_template) {
				Kinds.owned_strings(facts, places)
			} else {
				[]
			}
		} else {
			[]
		}
	shared = {
		..gathered_shared,
		owned_strings,
		clean_codes: PassReset.clean_codes(reset_codes),
		allocating_codes: PassReset.allocating_codes(reset_codes),
	}
	constant_globals = shared.top_constants.keep_oks(
		|each|
			match each.read_as {
				Global(_) => Ok({
					value_type: value_type(each.kind),
					mutability: Mutable,
					init: zero_of(each.kind),
				})
				Literal(_) => Err(NoGlobal)
			},
	)
	var $types = [
		{ parameters: [F64], results: [] },
		{ parameters: [F64, F64], results: [F64] },
		{ parameters: [], results: [] },
	]
	# Each code's IR (Intermediate.roc), its function written beside it.
	var $settled_codes = []
	# Each code type made so far, by its kinds' wasm types, as `value_type`
	# names them, its result's last.
	var $made = []
	for index in 0..<program.codes.len() {
		signature = item_at(signatures, index)
		type_index = if index == program.main {
			2
		} else {
			key = signature.parameters.append(signature.result).map(value_code)
			match $made.find_first(|each| each.key == key) {
				Ok(found) => found.type_index
				Err(_) => {
					results = if signature.result == Undefined {
						[]
					} else {
						[value_type(signature.result)]
					}
					wanted = { parameters: signature.parameters.map(value_type), results }
					made_index = $types.len()
					$types = $types.append(wanted)
					$made = $made.append({ key, type_index: made_index })
					made_index
				}
			}
		}
		# A code js-x86's lowered program never runs is a stub (Kinds.roc).
		function =
			if Kinds.is_unreached(facts, index) and !exported.any(|each| each.code == index) {
				{ type_index, locals: [], instructions: [Unreachable] }
			} else {
				code_lowered(program, { index, shared, signatures, type_index, settled })?
			}
		# Its IR: every op `Legacy`, at the bytecode's own place, with none of
		# x86's facts (no widening, doubt, demotion or thresholds).
		lines = item_at(program.codes, index).ops.map_with_index(
			|instruction, at| {
				at,
				command: Legacy(instruction),
				widened: Unwidened,
				doubted: [],
				spent: False,
			},
		)
		$settled_codes = $settled_codes.append({
			index,
			lines,
			variables: [],
			demoted: [],
			thresholds: [],
			backend: { function },
		})
	}
	# wasm refuses a `try` (`instruction_made`).
	written : Intermediate.Program(WrittenWith)
	written = { codes: $settled_codes, trying: False }
	lowered_functions = written.codes.map(|each| each.backend.function)
	# The program's own code makes `process.argv` before anything else
	# (Arguments.roc), so no loop's heap handed back holds it.
	made_first = [Call(arguments_routine(routines, Arguments.array_routine)), Drop]
	var $functions = if uses.arguments {
		lowered_functions.map_with_index(
			|function, index|
				if index == program.main {
					{ ..function, instructions: made_first.concat(function.instructions) }
				} else {
					function
				},
		)
	} else {
		lowered_functions
	}
	arguments_imports = Arguments.argument_imports(uses)
	write_imports = [
		{
			module_name: Printing.write_import.module_name,
			name: Printing.write_import.name,
			type_index: $types.len(),
		},
		{
			module_name: Printing.exit_import.module_name,
			name: Printing.exit_import.name,
			type_index: $types.len() + 1,
		},
	].concat(
		arguments_imports.map_with_index(
			|each, index| {
				module_name: each.module_name,
				name: each.name,
				type_index: $types.len() + imports_count + index,
			},
		),
	)
	$types = $types
		.append(Printing.write_import.signature)
		.append(Printing.exit_import.signature)
		.concat(arguments_imports.map(|each| each.signature))
	# `process.argv`'s global, after the top-level constants' (Arguments.roc).
	arguments_globals = if uses.arguments {
		[
			{
				value_type: I64,
				mutability: Mutable,
				init: I64Const(0),
			},
		]
	} else {
		[]
	}
	arguments_routines = Arguments.routines({
		uses,
		allocate: routines + Strings.allocate_routine,
		new_array: routines + Strings.routines_count + Arrays.new_routine,
		value_push: routines + Strings.routines_count + Arrays.value_push_routine,
		sizes_import: imports_count,
		values_import: imports_count + 1,
		global: 1 + constant_globals.len(),
		trap: printing_routine(routines, Printing.trap_routine),
		constants: shared.constants,
	})
	area = Strings.data_start + constant_bytes.len()
	runtime = Printing.runtime({
		first: routines,
		area,
		heap,
		frees: shared.frees,
		calls: Printing.calls_of(
			$functions.concat(
				arguments_routines.map(
					|routine| {
						type_index: 0,
						locals: routine.locals,
						instructions: routine.instructions,
					},
				),
			),
		),
	})
	for routine in runtime.routines.concat(arguments_routines) {
		made = {
			type_index: $types.len(),
			locals: routine.locals,
			instructions: routine.instructions,
		}
		$functions = $functions.append(made)
		$types = $types.append(routine.signature)
	}
	heap_start = area + runtime.area_bytes.len()
	area_segment = { offset: area.to_i32_wrap(), bytes: runtime.area_bytes }
	data_segments = if constants.places.is_empty() {
		[area_segment]
	} else {
		[{ offset: Strings.data_start.to_i32_wrap(), bytes: constant_bytes }, area_segment]
	}
	main = Function(code_function(imported, program.main))
	# With any function exported, the heap's next address too: the page sets
	# it back before each frame (wasm/README.md).
	host_exports = if exported.is_empty() {
		[]
	} else {
		exported
			.map(|{ name, code }| { name, target: Function(code_function(imported, code)) })
			.append({ name: "heap", target: Global(0) })
	}
	Ok({
		types: $types,
		function_imports: write_imports,
		functions: $functions,
		tables: [],
		element_segments: [],
		memories: [{ min_pages: heap_start // 65536 + 1 }],
		globals: List.join([
			[
				{
					value_type: I32,
					mutability: Mutable,
					init: I32Const(heap_start.to_i32_wrap()),
				},
			],
			constant_globals,
			arguments_globals,
		]),
		exports: [
			{ name: "main", target: main },
			{ name: "_start", target: main },
			{ name: "memory", target: Memory(0) },
		].concat(host_exports),
		data_segments,
	})
}

## The codes of the top-level functions `names` names, each by its name, or
## the refusal of a name no top-level function declaration has.
exported_codes : Bytecode.Program, List(Str) -> Try(List({ name : Str, code : U64 }), Str)
exported_codes = |program, names| {
	declared = item_at(program.codes, program.main).ops.keep_oks(
		|instruction|
			match instruction {
				MakeClosure({ code, definition, .. }) => Ok({ name: definition.unbox().name, code })
				_ => Err(NotAFunction)
			},
	)
	names.map_try(
		|name|
			match declared.find_first(|each| each.name == name) {
				Ok(found) => Ok(found)
				Err(_) => Err("refused: `${name}` is no top-level function to export")
			},
	)
}

## Each text the program pushes, each key an object literal writes and each
## template literal's piece after a substitution, once, in the order first
## met; and with a template literal, `true` and `false`, a boolean's texts.
program_texts : Bytecode.Program -> List(Str)
program_texts = |program| {
	var $texts = []
	# The same texts as a set, so each occurrence's test is constant.
	var $met = Set.empty()
	var $templates = False
	# An instance's keys are made with it, so each key a constructor may set is
	# a constant.
	instancing = program.codes.any(
		|code| code.ops.any(
			|instruction| match instruction {
				NewInstance(_) => True
				_ => False
			},
		),
	)
	for code in program.codes {
		for instruction in code.ops {
			found = match instruction {
				PushText(text) | SetField(text) => [text]
				NewInstance(names) => names.map(Classes.class_key)
				SetProperty(key, _) if instancing => [key]
				TemplatePart(piece) => {
					$templates = True
					[piece]
				}
				_ => []
			}
			for text in found {
				if !$met.contains(text) {
					$texts = $texts.append(text)
					$met = $met.insert(text)
				}
			}
		}
	}
	if $templates {
		for text in ["true", "false"] {
			if !$met.contains(text) {
				$texts = $texts.append(text)
				$met = $met.insert(text)
			}
		}
	}
	$texts
}

## Whether the program makes an array or an object.
makes_blocks : Bytecode.Program -> Bool
makes_blocks = |program|
	program.codes.any(
		|code|
			code.ops.any(
				|instruction|
					match instruction {
						MakeArray(_) | NewObject => True
						_ => False
					},
			),
	)

## What every code's lowering shares: the string constants, the first
## routine's function index, whether the module has a heap, and the
## program's top-level constants.
Shared : {
	# Each string constant's address, by its text.
	constants : Dict(Str, U64),
	routines : U64,
	# The module's imports' count (`program_module`'s): code k is function
	# `imported` + k.
	imported : U64,
	heap : Bool,
	top_constants : List(TopConstant),
	# What kava's types prove each operation answers.
	operations : Dict(KavaTyping.Site, KavaTypes.Shape),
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
	# (`whole_locals_of`).
	whole_locals : List(List(U64)),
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
}

## A kind with every pending mark in it put as its hint's.
resolved_kind : Kind, List(Hint) -> Kind
resolved_kind = |kind, hints| match kind {
	Array(items) => Array(Arrays.marks_resolved(items, hints))
	Object(shape) => Object(Arrays.marks_resolved(shape, hints))
	_ => kind
}

## The hints gathered, with an array of numbers for every empty literal no
## push or store names, each mark resolved by the others: an array of
## arrays' mark names its inner literal's site until then.
settled_hints : Bytecode.Program, List(Hint) -> List(Hint)
settled_hints = |program, gathered_hints| {
	var $hints = gathered_hints
	for index in 0..<program.codes.len() {
		ops = item_at(program.codes, index).ops
		for at in 0..<ops.len() {
			match item_at(ops, at) {
				MakeArray(0) => {
					site = Arrays.pending_mark({ code: index, at })
					if !$hints.any(|each| each.site == site) {
						$hints = $hints.append({ site, mark: Arrays.numbers_mark })
					}
				}
				_ => {}
			}
		}
	}
	for _ in 0..<($hints.len() + 1) {
		now = $hints
		$hints = now.map(|each| { ..each, mark: Arrays.marks_resolved(each.mark, now) })
	}
	$hints
}

## The hints a code's pushes and stores onto an empty literal's array give,
## added to those found: the mark of what is put in, the first that isn't
## a number's winning, as a signature's kind does.
found_hints : Context, { states : States, earlier_hints : List(Hint) } -> List(Hint)
found_hints = |context, { states, earlier_hints }| {
	var $found = earlier_hints
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		put = match (item_at(states, $at), item_at(context.code.ops, $at)) {
			(Seen(state), CallMethod({ name, site })) if name == "push" and site.count == 1 =>
				state.kinds.take_last(3)
			(Seen(state), SetIndex(_)) => state.kinds.take_last(3)
			_ => []
		}
		match put {
			[Array(items), _, given] if items.starts_with("?") =>
				match field_of_kind(given) {
					Ok(field) => {
						mark = Objects.mark_of(field)
						match $found.find_first(|each| each.site == items) {
							Ok(had) if had.mark == Arrays.numbers_mark and mark != had.mark => {
								others = $found.drop_if(|each| each.site == items)
								$found = others.append({ site: items, mark })
							}
							Ok(_) => {}
							Err(_) => {
								$found = $found.append({ site: items, mark })
							}
						}
					}
					Err(_) => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## A code's parameters' and result's kinds as kava's types prove them, by
## its code's index: `Untyped` where a type has no kind here (a class's
## instance) or the code has no signature.
Typed : {
	parameters : List([Typed(Kind), Untyped]),
	result : [Typed(Kind), Untyped],
	# The parameters typed an `i32` or an `i64`, by slot.
	wholes : List(U64),
}

## Each code's kinds from kava's signatures (KavaTyping.Proved's
## `signatures`, by each function's definition, which the `MakeClosure`
## that makes its code carries).
typed_signatures : Bytecode.Program, Dict(Ast.Where, KavaTyping.Signature) -> List(Typed)
typed_signatures = |program, signatures| {
	var $places = Dict.empty()
	for code in program.codes {
		for instruction in code.ops {
			match instruction {
				MakeClosure({ code: made, definition, .. }) => {
					$places = $places.insert(made, definition.unbox().at)
				}
				_ => {}
			}
		}
	}
	program.codes.map_with_index(
		|code, index| {
			count = parameter_count(code)
			untyped = {
				parameters: List.repeat(Untyped, count),
				result: Untyped,
				wholes: [],
			}
			match $places.get(index) {
				Ok(at) =>
					match signatures.get(at) {
						Ok(signature) if signature.parameters.len() == count => {
							parameters: signature.parameters.map(
								|parameter| proof_kind(parameter.proof),
							),
							result: proof_kind(signature.result),
							wholes: signature.parameters
								.map_with_index(|parameter, slot| (parameter.proof, slot))
								.keep_if(|(proof, _)| is_whole(proof))
								.map(|(_, slot)| slot),
						}
						_ => untyped
					}
				Err(_) => untyped
			}
		},
	)
}

## Whether a proof is of an integer type, `i32` or `i64`.
is_whole : KavaTyping.Proof -> Bool
is_whole = |proof| match proof {
	Proved(Whole32) | Proved(Whole64) => True
	_ => False
}

## Each code's locals kava's types prove an `i32` or an `i64`
## (KavaTyping.Proved's `bindings`), by the slot js's compiler put each
## declaration in (Bytecode.Code's `declarations`): the slots an `i64`
## local holds.
whole_locals_of : Bytecode.Program, Dict(Ast.Where, KavaTypes.Shape) -> List(List(U64))
whole_locals_of = |program, bindings| {
	is_whole_at = |at| is_whole(bindings.get(at).map_ok(|shape| Proved(shape)) ?? Unknown)
	program.codes.map(
		|code| code.declarations.keep_if(|{ at, .. }| is_whole_at(at)).map(|{ slot, .. }| slot),
	)
}

## A `let` kava proves an i32 holds an `i64` local, by the slot js's
## compiler gave it; one it proves a number holds none.
expect {
	tree = Parser.program_of(
		"let i = 0; let x = 1.5;",
		Core,
	) ?? crash "Lower: a program that parses"
	program = Compile.program(tree) ?? crash "Lower: a program that compiles"
	bindings : Dict(Ast.Where, KavaTypes.Shape)
	bindings = Dict.empty().insert(
		{ line: 1, column: 5 },
		Whole32,
	).insert({ line: 1, column: 16 }, Number)
	whole_locals_of(program, bindings) == [[0]]
}

## How many slots the program's own scope has: its top-level names, which
## js's compiler puts first in the program's frame.
scope_size : Ast.Program -> U64
scope_size = |tree| match tree.scoping {
	Scoped(names) => names.len()
	Unscoped => 0
}

## The kind of a value of a proved type.
proof_kind : KavaTyping.Proof -> [Typed(Kind), Untyped]
proof_kind = |proof| match proof {
	Proved(shape) =>
		match shape_field(shape) {
			Ok(Number) => Typed(Number)
			Ok(Text) => Typed(Text)
			Ok(Boolean) => Typed(Boolean)
			Ok(Array(items)) => Typed(Array(items))
			Ok(Object(fields)) => Typed(Object(fields))
			Err(Untyped) => Untyped
		}
	Unknown => Untyped
}

## A type as an object's field holds it (Objects.roc): every number type a
## number, a record its fields in its type's order.
shape_field : KavaTypes.Shape -> Try(Objects.Field, [Untyped])
shape_field = |shape| match shape {
	Number | Whole32 | Whole64 => Ok(Number)
	Text => Ok(Text)
	Boolean => Ok(Boolean)
	Items(item) => Ok(Array(Objects.mark_of(shape_field(item)?)))
	Record(fields) => {
		var $shape = ""
		for (key, field) in fields {
			$shape = Objects.shape_with($shape, { key, field: shape_field(field)? })
		}
		Ok(Object($shape))
	}
	_ => Err(Untyped)
}

## The signatures with each kind kava's types prove in place of the one
## gathered.
typed_over : List(Signature), List(Typed) -> List(Signature)
typed_over = |signatures, code_types|
	signatures.map_with_index(
		|signature, index|
			match code_types.get(index) {
				Ok(types) => {
					parameters: signature.parameters.map_with_index(
						|kind, slot|
							match types.parameters.get(slot) {
								Ok(Typed(proved)) => proved
								_ => kind
							},
					),
					result: match types.result {
						Typed(proved) => proved
						Untyped => signature.result
					},
				}
				Err(_) => signature
			},
	)

## The hints an empty literal's site takes from the typed place its value
## reaches (a return or a call's argument): each pending mark in `found`
## put as the mark `wanted` has there. A literal's type is its consumer's.
consumer_hints : Kind, Kind -> List(Hint)
consumer_hints = |found, wanted| match (found, wanted) {
	(Array(had), Array(typed)) => mark_hints(had, typed)
	(Object(had), Object(typed)) => shape_hints(had, typed)
	_ => []
}

mark_hints : Str, Str -> List(Hint)
mark_hints = |had, typed|
	if had.starts_with("?") {
		[{ site: had, mark: typed }]
	} else {
		match (Objects.field_of_mark(had), Objects.field_of_mark(typed)) {
			(Array(inner), Array(typed_inner)) => mark_hints(inner, typed_inner)
			(Object(inner), Object(typed_inner)) => shape_hints(inner, typed_inner)
			_ => []
		}
	}

shape_hints : Str, Str -> List(Hint)
shape_hints = |had, typed| {
	wanted = Objects.fields_of(typed)
	Objects.fields_of(had).join_map(
		|{ key, field }|
			match wanted.find_first(|each| each.key == key) {
				Ok(typed_field) => {
					wanted_mark = Objects.mark_of(typed_field.field)
					mark_hints(Objects.mark_of(field), wanted_mark)
				}
				Err(_) => []
			},
	)
}

## The hints a code's returns and calls give its empty literals, from the
## typed signatures (`consumer_hints`), added to those found where their
## sites have none.
typed_hints : Context, { states : States, earlier_hints : List(Hint) } -> List(Hint)
typed_hints = |context, { states, earlier_hints }| {
	var $found = earlier_hints
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		given = match (item_at(states, $at), item_at(context.code.ops, $at)) {
			(Seen(state), Return) if !context.is_main =>
				match state.kinds.last() {
					Ok(kind) => consumer_hints(kind, context.signature.result)
					Err(_) => []
				}
			(Seen(state), Call({ count, .. })) => {
				size = state.kinds.len()
				match state.kinds.get(size - 1 - count) {
					Ok(Function(callee)) =>
						match context.signatures.get(callee) {
							Ok(signature) =>
								state.kinds.drop_first(size - count).map_with_index(
									|
										kind,
										place,
									| (kind, place),
								).join_map(
									|(kind, place)|
										match signature.parameters.get(place) {
											Ok(wanted) => consumer_hints(kind, wanted)
											Err(_) => []
										},
								)
							Err(_) => []
						}
					_ => []
				}
			}
			_ => []
		}
		for hint in given {
			if !$found.any(|each| each.site == hint.site) {
				$found = $found.append(hint)
			}
		}
		$at = $at + 1
	}
	$found
}

## A wasm global's first value, for a kind's type, before the program's own
## code sets it.
zero_of : Kind -> Wasm.Instruction
zero_of = |kind| match value_type(kind) {
	F64 => F64Const(0.0)
	I32 => I32Const(0)
	_ => I64Const(0)
}

## The top-level constants of a program (`TopConstant`), each with the kind
## the program's own code sets in it, from a pass over that code: its sets
## come before any call, so the kinds there need no signature. A constant
## holding anything but a value (`is_value`) is left out, and a
## function reading it is refused as a closure. Each that isn't a literal
## number gets a wasm global, after the heap's.
top_constants_of : Bytecode.Program,
{
	unknown : Shared,
	code_types : List(Typed),
} -> List(TopConstant)
top_constants_of = |program, { unknown, code_types }| {
	candidates = top_candidates(program, unknown.top_scope)
	if candidates.is_empty() {
		return []
	}
	guessed = candidates.map(
		|each| {
			slot: each.slot,
			kind: Number,
			read_as: Global(0),
		},
	)
	# Kava's signatures, so a constant a call sets has its result's kind.
	first = typed_over(
		program.codes.map(
			|code| { parameters: List.repeat(Number, parameter_count(code)), result: Number },
		),
		code_types,
	)
	made = context_of(
		program,
		{
			index: program.main,
			shared: {
				..unknown,
				top_constants: guessed,
				slot_uses: slot_uses_of(
					program,
					{ top_slots: guessed.map(|each| each.slot), classes: unknown.classes },
				),
			},
			signatures: first,
			gathering: True,
		},
	)
	states = match made {
		Ok({ context, parameters }) =>
			match states_of(context, parameters) {
				Ok(found) => found
				Err(_) => return []
			}
		Err(_) => return []
	}
	var $found = []
	# Global 0 is the heap's next address in every module (the runtime's
	# area is in every memory), so the constants' globals start at 1.
	var $global = 1
	for each in candidates {
		kind = match states.get(each.at) {
			Ok(Seen(state)) => state.kinds.last() ?? Undefined
			_ => Undefined
		}
		if is_value(kind) {
			match each.literal {
				Literal(x) => {
					$found = $found.append({
						slot: each.slot,
						kind,
						read_as: Literal(x),
					})
				}
				Computed => {
					$found = $found.append({
						slot: each.slot,
						kind,
						read_as: Global($global),
					})
					$global = $global + 1
				}
			}
		}
	}
	$found
}

## The slots of the program's own code that may be top-level constants:
## each of the program's own scope (its first `scope` slots, as js's
## compiler lays them out), set by one `SetBoxed`, written nowhere else in
## that code, captured by a function, and not a function declaration's.
## Each with its set's place, and the number it sets when the instruction
## before is a literal.
top_candidates : Bytecode.Program,
U64 -> List(
	{
		slot : U64,
		at : U64,
		literal : [Literal(F64), Computed],
	},
)
top_candidates = |program, scope| {
	code = item_at(program.codes, program.main)
	class_slots = (Classes.classes_of(program) ?? []).join_map(
		|class| [class.table_slot, class.construct_slot, class.class_slot],
	)
	declared = declarations(code.ops).map(|each| each.slot).concat(class_slots)
	var $captured = []
	var $writes = List.repeat(0, code.frame_size)
	var $sets = []
	for at in 0..<code.ops.len() {
		instruction = item_at(code.ops, at)
		match instruction {
			MakeClosure({ captures, .. }) => {
				$captured = $captured.concat(captures)
			}
			_ => {}
		}
		# An instruction SlotEffects.roc doesn't name: no constants.
		written = match SlotEffects.of(instruction) {
			Ok(effect) => effect.writes
			Err(Unnamed) => return []
		}
		for slot in written {
			if slot < code.frame_size {
				$writes = item_set(
					$writes,
					{ index: slot, replacement: item_at($writes, slot) + 1 },
				)
			}
		}
		match instruction {
			SetBoxed(slot) if slot < scope => {
				literal = if at == 0 {
					Computed
				} else {
					match item_at(code.ops, at - 1) {
						PushNumber(x) => Literal(x)
						_ => Computed
					}
				}
				$sets = $sets.append({ slot, at, literal })
			}
			_ => {}
		}
	}
	captured = $captured
	writes = $writes
	$sets.keep_if(
		|each|
			!declared.contains(each.slot)
				and captured.contains(each.slot)
				and item_at(writes, each.slot) == 1,
	)
}

## The count of a code's parameters, or none for packed ones.
parameter_count : Bytecode.Code -> U64
parameter_count = |code| match code.arguments {
	Each(count) => count
	Packed(_) => 0
}

## The context of the code at `index`, and its parameters' count, or the
## refusal's line of a code whose parameters aren't compiled.
context_of : Bytecode.Program,
{
	index : U64,
	shared : Shared,
	signatures : List(Signature),
	gathering : Bool,
} -> Try({ context : Context, parameters : U64 }, Str)
context_of = |program, { index, shared, signatures, gathering }| {
	code = item_at(program.codes, index)
	is_main = index == program.main
	placed = |at| "code ${index.to_str()}, instruction ${at.to_str()}"
	parameters = match code.arguments {
		Each(count) => count
		Packed(_) => return Err("refused: default, rest or patterned parameters (${placed(0)})")
	}
	if is_main and parameters > 0 {
		return Err("refused: a program with parameters (${placed(0)})")
	}
	slots = item_at(shared.slot_uses, index)
	signature = item_at(signatures, index)
	# A parameter whose signature is an `Integer` is an `i64` parameter, read
	# and written as the integer locals are.
	integer_parameters = signature.parameters
		.map_with_index(|kind, slot| (kind, slot))
		.keep_if(|(kind, _)| kind == Integer)
		.map(|(_, slot)| slot)
	# Each class's instances' shape, from its constructor's parameters as the
	# signatures have them so far.
	instances = shared.classes.map_try(
		|class| {
			kinds = item_at(signatures, class.construct).parameters
			fields = kinds.map(
				|kind| if kind == Integer {
					Ok(Number)
				} else {
					field_of_kind(kind)
				},
			)
			made = Classes.instance_shape(program, { class, parameters: fields })
			shape = made.map_err(|why| "refused: ${why} (code ${class.construct.to_str()})")?
			Ok({ name: class.name, shape })
		},
	)?
	class_places = if is_main {
		shared.classes.join_map(|class| class.places)
	} else {
		[]
	}
	integer_slots = integer_parameters.concat(
		integer_locals(code, { wholes: shared.whole_locals.get(index) ?? [], slots, parameters }),
	)
	context = {
		program,
		code,
		slots,
		declared: Set.from_list(declarations(code.ops).map(|each| each.place).concat(class_places)),
		classes: shared.classes,
		instances: first_by_key(instances, { key: |each| each.name, value: |each| each.shape }),
		mark_at: shared.mark_at,
		is_main,
		index,
		hints: shared.hints,
		# Read only once gathered (`array_made`).
		hint_marks: if gathering {
			Dict.empty()
		} else {
			first_by_key(shared.hints, { key: |each| each.site, value: |each| each.mark })
		},
		constants: shared.constants,
		routines: shared.routines,
		imported: shared.imported,
		top_constants: first_by_key(
			shared.top_constants,
			{ key: |each| each.slot, value: |each| each },
		),
		signatures,
		signature,
		gathering,
		operations: shared.operations,
		integer_slots: Set.from_list(integer_slots),
		scalar_sites: [],
		traps: shared.traps,
		bounded_steps: bounded_steps(code.ops, Set.from_list(integer_slots)),
		presized: presized_loops(code.ops, Set.from_list(integer_slots)),
		unchecked: Set.empty(),
		branch_free: Dict.empty(),
		invariants: invariant_products(code.ops, Set.from_list(integer_slots)),
		hoisted: Dict.empty(),
		hoists: Dict.empty(),
		resets: Dict.empty(),
		owned: Dict.empty(),
		remade: Set.empty(),
	}
	Ok({ context, parameters })
}

## The steps an `i64` counter's range trap can't fire at, each the place of
## an `UpdateLocal` that adds 1: a C-form loop's update, by its `Loop` back
## to the test (`bounded_step`). The test is `counter < bound`, and nothing
## from the test to the update writes the counter, so the counter at the
## update is below the bound, which is at most 2^53 - 1 (an `i64`'s, or an
## array's length), and one more is still at most 2^53 - 1. Each loop's
## span is read once for each loop around it.
bounded_steps : List(Bytecode.Op), Set(U64) -> Set(U64)
bounded_steps = |ops, integer_slots| {
	# An instruction SlotEffects.roc doesn't name: no step is bounded.
	writes = match slot_writes(ops) {
		Ok(found) => found
		Err(Unnamed) => return Set.empty()
	}
	var $found = Set.empty()
	var $at = 0
	count = ops.len()
	while $at < count {
		match ops.get($at) {
			Ok(Loop(back)) if back <= $at + 1 =>
				match bounded_step(
					ops,
					{
						head: $at + 1 - back,
						back_edge: $at,
						integer_slots,
						writes,
					},
				) {
					Ok(loop) => {
						$found = $found.insert(loop.step)
					}
					Err(NotBounded) => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## The place of the bounded step of the loop from `head` to its `Loop` at
## `back_edge`, held to an allow-list of shapes: at the head the counter
## (an `Integer` local), then the bound, one value made of `Integer`
## locals, whole literals within 2^53, an array's `.length`, and `+`, `-`
## and `*` of them (each with its own range trap); then `<` and the
## `JumpIfFalse` out past the loop; the last instruction before the `Loop`
## (or before its `Pop`) the counter's `UpdateLocal` of 1; and no write of
## the counter in between. Any other shape is `NotBounded`. A `.length` here
## is an integer within 2^53 whatever holds it: kava refuses a `<` of an
## `i64` and a number (wasm/tests/refused/loop-bound-number-length.js).
bounded_step :
	List(Bytecode.Op),
	{
		head : U64,
		back_edge : U64,
		integer_slots : Set(U64),
		writes : Dict(U64, List(U64)),
	} -> Try(BoundedLoop, [NotBounded])
bounded_step = |ops, { head, back_edge, integer_slots, writes }| {
	counter = match ops.get(head) {
		Ok(LoadLocal(slot)) if integer_slots.contains(slot) => slot
		_ => return Err(NotBounded)
	}
	arithmetic = [Add, Subtract, Multiply]
	var $i = head + 1
	var $depth = 0
	var $compared = 0
	while $compared == 0 {
		match ops.get($i) {
			Ok(LoadLocal(slot)) if integer_slots.contains(slot) => {
				$depth = $depth + 1
				$i = $i + 1
			}
			Ok(LoadLocal(_)) =>
				match ops.get($i + 1) {
					Ok(GetProperty("length", _)) => {
						$depth = $depth + 1
						$i = $i + 2
					}
					_ => return Err(NotBounded)
				}
			Ok(PushNumber(x)) if is_safe_whole(x) => {
				$depth = $depth + 1
				$i = $i + 1
			}
			Ok(Binary(operator, _)) if $depth >= 2 and arithmetic.contains(operator) => {
				$depth = $depth - 1
				$i = $i + 1
			}
			Ok(Binary(Less, _)) if $depth == 1 => {
				$compared = $i
			}
			_ => return Err(NotBounded)
		}
	}
	exits = match ops.get($compared + 1) {
		Ok(JumpIfFalse(skip)) => $compared + 2 + skip > back_edge
		_ => False
	}
	step = match ops.get(back_edge - 1) {
		Ok(Pop) => back_edge - 2
		_ => back_edge - 1
	}
	steps_counter = match ops.get(step) {
		Ok(UpdateLocal({ slot, step: update })) => slot == counter and update.delta == 1.0
		_ => False
	}
	if !steps_counter {
		return Err(NotBounded)
	}
	written = is_written_between(writes.get(counter) ?? [], { from: head, to: step })
	if exits and !written {
		Ok({ step, counter, compared: $compared })
	} else {
		Err(NotBounded)
	}
}

## A loop `bounded_step` proved: its step's place, its counter's slot, and
## the place of its test's `<`, after the bound's instructions.
BoundedLoop : {
	step : U64,
	counter : U64,
	compared : U64,
}

## A loop whose every pass pushes one item onto an array local: the array's
## slot, the counter's, and the bound's instructions, between the head's
## counter and its `<`.
Presized : {
	array : U64,
	counter : U64,
	bound_ops : List(Bytecode.Op),
}

## The bounded loops (`bounded_step`) whose every pass pushes exactly one
## item onto one array local, so the loop pushes (bound - counter) items,
## by the place of the instruction before the loop (`presized_of` holds
## the shape). Any other loop keeps the array's growth as it is.
presized_loops : List(Bytecode.Op), Set(U64) -> Dict(U64, Presized)
presized_loops = |ops, integer_slots| {
	# An instruction SlotEffects.roc doesn't name: no loop is presized.
	writes = match slot_writes(ops) {
		Ok(found) => found
		Err(Unnamed) => return Dict.empty()
	}
	var $found = Dict.empty()
	var $at = 0
	count = ops.len()
	while $at < count {
		match ops.get($at) {
			Ok(Loop(back)) if back <= $at and back >= 1 => {
				head = $at + 1 - back
				bounded = bounded_step(ops, { head, back_edge: $at, integer_slots, writes })
				match bounded {
					Ok(loop) =>
						match presized_of(ops, { head, loop, writes }) {
							Ok(made) => {
								$found = $found.insert(head - 1, made)
							}
							Err(NotPresized) => {}
						}
					Err(NotBounded) => {}
				}
			}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## The presize of one bounded loop, or `NotPresized`. The instruction before
## the loop is a set or a `Pop`, which falls into the loop. The body, from
## the test's `JumpIfFalse` to the step, is held to an allow-list
## (`is_presize_safe`) and one `push` of one item whose receiver is an
## array local the loop writes nowhere: no jump, return or other call, so
## every pass runs the push once and the loop leaves only at its test.
presized_of :
	List(Bytecode.Op),
	{
		head : U64,
		loop : BoundedLoop,
		writes : Dict(U64, List(U64)),
	} -> Try(Presized, [NotPresized])
presized_of = |ops, { head, loop, writes }| {
	falls_in = match ops.get(head - 1) {
		Ok(SetLocal(_)) | Ok(StoreLocal(_)) | Ok(Pop) => True
		_ => False
	}
	if !falls_in {
		return Err(NotPresized)
	}
	start = loop.compared + 2
	var $receivers = []
	var $i = start
	while $i < loop.step {
		match ops.get($i) {
			Ok(MethodLookup("push", _)) =>
				match ops.get($i - 1) {
					Ok(LoadLocal(slot)) if $i > start => {
						$receivers = $receivers.append(slot)
					}
					_ => return Err(NotPresized)
				}
			Ok(CallMethod({ name: "push", site })) if site.count == 1 => {}
			Ok(instruction) if is_presize_safe(instruction) => {}
			_ => return Err(NotPresized)
		}
		$i = $i + 1
	}
	array = match $receivers {
		[slot] => slot
		_ => return Err(NotPresized)
	}
	if is_written_between(writes.get(array) ?? [], { from: head, to: loop.step + 1 }) {
		return Err(NotPresized)
	}
	bound_ops = ops.sublist({ start: head + 1, len: loop.compared - head - 1 })
	Ok({ array, counter: loop.counter, bound_ops })
}

## Whether an instruction may be in a presized loop's body, an allow-list:
## loads and sets of locals, literals, operators, `.length`, item reads and
## a local's step. None jumps, returns or calls.
is_presize_safe : Bytecode.Op -> Bool
is_presize_safe = |instruction| match instruction {
	PushNumber(_) | PushBoolean(_) | LoadLocal(_) | StoreLocal(_) | SetLocal(_) | Pop => True
	Binary(_, _) | Unary(_, _) | GetProperty("length", _) | GetIndex(_) | UpdateLocal(_) => True
	_ => False
}

## The bound's instructions remade as `i64` code on `Integer` locals,
## literals and an array local's `.length` (`bounded_step` allows no other),
## or `NotPresized`.
bound_instructions : List(Bytecode.Op) -> Try(List(Wasm.Instruction), [NotPresized])
bound_instructions = |bound_ops| {
	var $code = []
	var $i = 0
	while $i < bound_ops.len() {
		match (bound_ops.get($i), bound_ops.get($i + 1)) {
			(Ok(LoadLocal(slot)), Ok(GetProperty("length", _))) => {
				$code = $code.concat([LocalGet(slot), I32WrapI64, I64Load(Arrays.length_place)])
				$i = $i + 2
			}
			(Ok(LoadLocal(slot)), _) => {
				$code = $code.append(LocalGet(slot))
				$i = $i + 1
			}
			(Ok(PushNumber(x)), _) =>
				match x.to_i64_try() {
					Ok(whole) => {
						$code = $code.append(I64Const(whole))
						$i = $i + 1
					}
					Err(_) => return Err(NotPresized)
				}
			(Ok(Binary(operator, _)), _) => {
				code = match operator {
					Add => I64Add
					Subtract => I64Sub
					Multiply => I64Mul
					_ => return Err(NotPresized)
				}
				$code = $code.append(code)
				$i = $i + 1
			}
			_ => return Err(NotPresized)
		}
	}
	Ok($code)
}

## The run with a presized loop's room reserved after the instruction at
## `at`, the one before the loop (`presized_loops`): the bound less the
## counter, as an `i64` count, and when it is 1 to 2^20 items, the routine
## `reserve` makes the array's room at least its length and that many, by
## its items' size. A larger count reserves nothing, so a loop that a trap
## would end early never asks for more than a few MiB first; the pushes
## grow the array as before. Any array the run doesn't hold in its local,
## or a bound it can't remake, is left alone.
presize_added : Context, { at : U64, low : Low } -> Low
presize_added = |context, { at, low }| {
	presized = match context.presized.get(at) {
		Ok(found) => found
		Err(_) => return low
	}
	mark = match held_by(low, presized.array) {
		HoldsArray(items) => items
		_ => return low
	}
	bound = match bound_instructions(presized.bound_ops) {
		Ok(code) => code
		Err(NotPresized) => return low
	}
	scratch = low.texts
	reserve = low.routines + Strings.routines_count + Arrays.reserve_routine
	code = List.join([
		bound,
		[
			LocalGet(presized.counter),
			I64Sub,
			LocalTee(scratch),
			I64Const(1),
			I64Sub,
			I64Const(1048576),
			I64LtU,
			If(Empty),
		],
		[
			LocalGet(presized.array),
			LocalGet(scratch),
			I32Const(Arrays.item_shift(Arrays.marks_resolved(mark, context.hints))),
			Call(reserve),
			End,
		],
	])
	{ ..low, out: low.out.concat(code) }
}

## The products of a loop's body worth making once before the loop, held
## to an allow-list: a `*` of two operands, each an `Integer` local the loop
## writes nowhere or a whole literal within 2^53, in the innermost loop
## around it, no jump landing on either operand's end or on the `*` (so its
## operands are those two), and a loop entered only by falling in from a
## set or a `Pop` before its head, where the product is made. Each loop's span is read once:
## the loops open and close as one walk passes them.
##
## The product is made by `checked_product_instructions`, which never traps
## (a product past 2^53 saturates), so making it before a loop that runs no
## pass, or before a pass that never reaches the `*`, changes nothing. Its
## range trap stays at the `*` (`range_guarded`, on the local read there):
## the operands are the same values at every pass, so the local holds what
## the `*` would make, and the trap fires where and when it fired before.
invariant_products : List(Bytecode.Op), Set(U64) -> List(Invariant)
invariant_products = |ops, integer_slots| {
	# An instruction SlotEffects.roc doesn't name: no product is hoisted.
	writes = match slot_writes(ops) {
		Ok(found) => found
		Err(Unnamed) => return []
	}
	count = ops.len()
	var $ends = Dict.empty()
	var $landings = Set.empty()
	var $at = 0
	while $at < count {
		match ops.get($at) {
			Ok(Loop(back)) if back <= $at and back >= 1 => {
				$ends = $ends.insert($at + 1 - back, $at)
			}
			# The kinds that may jump, as `jump_targets` names them: only these ask
			# Successors (`jump_targets`' doc says why).
			Ok(Jump(_))
			| Ok(Loop(_))
			| Ok(JumpIfFalse(_))
			| Ok(SkipIfFalsy(_))
			| Ok(SkipIfTruthy(_))
			| Ok(SkipIfDefined(_))
			| Ok(SkipIfNotUndefined(_))
			| Ok(JumpIfSame(_))
			| Ok(ShortIfNullish(_))
			| Ok(IterNext(_)) =>
				match Successors.forward_landing(Successors.of(item_at(ops, $at), $at)) {
					Ok(landing) => {
						$landings = $landings.insert(landing)
					}
					Err(NoJump) => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	landings = $landings
	var $open = []
	var $found = []
	$at = 0
	while $at < count {
		while ($open.last() ?? { head: 0, back_edge: count }).back_edge < $at {
			$open = $open.drop_last(1)
		}
		match $ends.get($at) {
			Ok(back_edge) => {
				$open = $open.append({ head: $at, back_edge })
			}
			Err(_) => {}
		}
		match (ops.get($at), $open.last()) {
			(Ok(Binary(Multiply, _)), Ok(loop)) if $at >= loop.head + 2 => {
				invariant = |operand| match operand {
					Ok(LoadLocal(slot)) if integer_slots.contains(slot) =>
						!is_written_between(
							writes.get(slot) ?? [],
							{ from: loop.head, to: loop.back_edge + 1 },
						)
					Ok(PushNumber(x)) => is_safe_whole(x)
					_ => False
				}
				falls_in = if loop.head == 0 {
					False
				} else {
					match ops.get(loop.head - 1) {
						Ok(SetLocal(_)) | Ok(StoreLocal(_)) | Ok(Pop) => True
						_ => False
					}
				}
				left = ops.get($at - 2)
				right = ops.get($at - 1)
				entered = falls_in and !landings.contains(loop.head)
				straight = !landings.contains($at - 1) and !landings.contains($at)
				if entered and straight and invariant(left) and invariant(right) {
					$found = $found.append({
						at: $at,
						before: loop.head - 1,
						left: left ?? Pop,
						right: right ?? Pop,
					})
				}
			}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## A product of two locals the inner loop never writes is made before it;
## one whose operand the loop writes, and one outside every loop, aren't.
expect {
	found = |text| {
		tree = Parser.program_of(text, Core) ?? crash "Lower: a program that parses"
		program = Compile.program(tree) ?? crash "Lower: a program that compiles"
		all = Set.from_list([0, 1, 2, 3, 4, 5, 6, 7])
		program.codes.join_map(|code| invariant_products(code.ops, all)).len()
	}
	hoisted = found("function f(a,b,n){let s=0;for(let i=0;i<n;i++)s=s+a*b+i;return s}")
	written = found("function f(a,b,n){let s=0;for(let i=0;i<n;i++){s=s+a*b+i;a=a+1}return s}")
	outside = found("function f(a,b){let s=0;s=s+a*b;return s}")
	hoisted == 1 and written == 0 and outside == 0
}

## `invariant_products`' scan finds a forward jump's landing on a loop's
## head, for each kind of jump SlotEffects.roc names (one it doesn't name
## stops the scan before it reads a landing): with such a jump put before
## the code, aimed at the head, the product stays in the loop. An
## `IterNext`'s exit lands on no forward landing, nor does a `Pop` aim
## anywhere, so with either the product is made before the loop still.
expect {
	text = "function f(a,b,n){let s=0;for(let i=0;i<n;i++)s=s+a*b+i;return s}"
	tree = Parser.program_of(text, Core) ?? crash "Lower: a program that parses"
	program = Compile.program(tree) ?? crash "Lower: a program that compiles"
	all = Set.from_list([0, 1, 2, 3, 4, 5, 6, 7])
	products_with = |first|
		program.codes.join_map(
			|code| {
				heads = code.ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
					|(instruction, at)|
						match instruction {
							Loop(back) if back >= 1 and back <= at => Ok(at + 1 - back)
							_ => Err(NoLoop)
						},
				)
				match heads.first() {
					Ok(head) => invariant_products([first(head)].concat(code.ops), all)
					Err(_) => []
				}
			},
		).len()
	landing = [
		|head| Jump(head),
		|head| JumpIfFalse(head),
		|head| SkipIfFalsy(head),
		|head| SkipIfTruthy(head),
		|head| JumpIfSame(head),
	]
	landing.all(|first| products_with(first) == 0)
		and products_with(|head| IterNext({ slot: 40, exit: head })) == 1
		and products_with(|_| Pop) == 1
}

## A hoisted product's operand as `i64` code: its local, or its literal.
operand_instructions : Bytecode.Op -> List(Wasm.Instruction)
operand_instructions = |operand| match operand {
	LoadLocal(slot) => [LocalGet(slot)]
	PushNumber(x) => {
		whole = x.to_i64_try() ?? crash "Lower.operand_instructions: a whole literal"
		[I64Const(whole)]
	}
	_ => crash "Lower.operand_instructions: a local or a literal"
}

## Each slot's writes, the places of the instructions that write it, in
## order: one pass, so each loop's test of its counter is a search, and the
## loops' spans are never read again for each loop around them.
slot_writes : List(Bytecode.Op) -> Try(Dict(U64, List(U64)), [Unnamed])
slot_writes = |ops| {
	var $writes = Dict.empty()
	var $at = 0
	count = ops.len()
	while $at < count {
		effect = SlotEffects.of(item_at(ops, $at))?
		for slot in effect.writes {
			# Taken out before it grows (QUADRATIC.md's class B).
			earlier = $writes.get(slot) ?? []
			$writes = $writes.insert(slot, [])
			$writes = $writes.insert(slot, earlier.append($at))
		}
		$at = $at + 1
	}
	Ok($writes)
}

## Whether a slot's writes, in order, hold one at a place from `from` up to
## but not at `to`: a binary search for the first at `from` or later.
is_written_between : List(U64), { from : U64, to : U64 } -> Bool
is_written_between = |places, { from, to }| {
	var $low = 0
	var $high = places.len()
	while $low < $high {
		middle = ($low + $high) // 2
		match places.get(middle) {
			Ok(place) if place < from => {
				$low = middle + 1
			}
			_ => {
				$high = middle
			}
		}
	}
	match places.get($low) {
		Ok(place) => place < to
		Err(_) => False
	}
}

## A write before the span, one in it and one at its end: only the one in
## it counts.
expect {
	inside = is_written_between([2, 7, 12], { from: 5, to: 12 })
	at_end = is_written_between([2, 12], { from: 5, to: 12 })
	inside and !at_end and !is_written_between([], { from: 0, to: 9 })
}

## Whether a literal is whole and within 2^53 - 1, an `i64`'s.
is_safe_whole : F64 -> Bool
is_safe_whole = |x| match x.to_i64_try() {
	Ok(whole) => whole.to_f64() == x and whole <= 9007199254740991 and whole >= -9007199254740991
	Err(_) => False
}

## 2^53 - 1 is a safe whole literal; 2^53 and a fraction aren't.
expect {
	largest = is_safe_whole(9007199254740991.0)
	largest and !is_safe_whole(9007199254740992.0) and !is_safe_whole(0.5)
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

## The slots of a code an `i64` local holds: those kava's types prove an
## `i32` or an `i64` (`whole_locals_of`), of the plain variables that are no
## parameter (a parameter's type is its signature's) and no `for ... of`'s
## array or place (its step's code is a double's).
integer_locals : Bytecode.Code,
{
	wholes : List(U64),
	slots : List(SlotUse),
	parameters : U64,
} -> List(U64)
integer_locals = |code, { wholes, slots, parameters }|
	wholes.keep_if(|slot| slot >= parameters and is_plain_integer(code, { slots, slot }))

## Whether an `i64` local may hold a slot the facts keep an `Integer` in: a
## plain variable of the frame, no `for ... of`'s array or place (its step's
## code is a double's).
is_plain_integer : Bytecode.Code, { slots : List(SlotUse), slot : U64 } -> Bool
is_plain_integer = |code, { slots, slot }| {
	walked = code.ops.any(
		|instruction|
			match instruction {
				IterNext({ slot: walk, .. }) => slot == walk or slot == walk + 1
				_ => False
			},
	)
	slot < code.frame_size and slots.get(slot) == Ok(Plain) and !walked
}

## The signatures gathered (`signatures_of`), each parameter kava's types
## prove an `i32` or an `i64` (`Typed`'s `wholes`) made an `Integer` where
## the slot is a plain variable: its wasm type is an `i64`, and every call
## passes the raw integer. A result stays a number (a double) for now.
integer_signatures : Bytecode.Program,
{
	gathered : List(Signature),
	code_types : List(Typed),
	shared : Shared,
} -> List(Signature)
integer_signatures = |program, { gathered, code_types, shared }|
	gathered.map_with_index(
		|signature, index| {
			if index == program.main {
				return signature
			}
			code = item_at(program.codes, index)
			integers = match code_types.get(index) {
				Ok(types) => types.wholes
				Err(_) => []
			}
			slots = item_at(shared.slot_uses, index)
			parameters = signature.parameters.map_with_index(
				|kind, slot| {
					plain = is_plain_integer(code, { slots, slot })
					if kind == Number and integers.contains(slot) and plain {
						Integer
					} else {
						kind
					}
				},
			)
			{ ..signature, parameters }
		},
	)

## Each code's signature, from the kinds its calls pass and its returns
## answer: every parameter and result a number at first, then passes over
## every code, each finding the kinds at its calls and its returns, until
## no signature changes. A code that is refused in a pass, as one whose
## parameter is still taken for a number may be, adds nothing to it; the
## last lowering holds every call and return to the signatures, so a pass
## bound that ends early never compiles a wrong one. The hints of empty
## array literals (`found_hints`) are gathered beside them, an array's kind
## naming its literal's site while they are, so a kind stays the same from
## pass to pass as its literal's items are found.
signatures_of : Bytecode.Program,
{
	shared : Shared,
	code_types : List(Typed),
} -> Try(Gathered, Str)
signatures_of = |program, { shared, code_types }| {
	first = typed_over(
		program.codes.map(
			|code| { parameters: List.repeat(Number, parameter_count(code)), result: Number },
		),
		code_types,
	)
	var $signatures = first
	var $hints = []
	# The last pass's signatures, hints and each code's states. Of what a pass
	# changes, a code's walk reads its own parameters (`states_of`'s frame,
	# `integer_slots`), the class constructors' (`instances`), the hints
	# (`array_made`) and the signatures of the codes it calls
	# (`called_codes`); with all of those the last pass's, every read is the
	# same, and so every step and the states, which it keeps.
	var $last = {
		signatures: first,
		hints: [],
		states: List.repeat(Unwalked, program.codes.len()),
	}
	for _ in 0..<(2 * program.codes.len() + 4) {
		constructors_kept = shared.classes.all(
			|class| {
				was = item_at($last.signatures, class.construct).parameters
				was == item_at($signatures, class.construct).parameters
			},
		)
		unchanged = constructors_kept and $last.hints == $hints
		last_signatures = $last.signatures
		var $found = first.map(
			|each| { parameters: each.parameters.map(|_| Unseen), result: Unseen },
		)
		var $found_hints = []
		var $walks = List.with_capacity(program.codes.len())
		for index in 0..<program.codes.len() {
			made = context_of(
				program,
				{
					index,
					shared: { ..shared, hints: $hints },
					signatures: $signatures,
					gathering: True,
				},
			)
			match made {
				Ok({ context, parameters }) => {
					had = item_at(last_signatures, index).parameters
					own = had == context.signature.parameters
					walked = match item_at($last.states, index) {
						Walked(earlier) if unchanged and own => {
							callees = called_codes(context.code, earlier.states)
							same = callees.all(
								|callee| {
									was = item_at(last_signatures, callee)
									was == item_at(context.signatures, callee)
								},
							)
							if same {
								Ok(earlier)
							} else {
								walked_states(context, parameters)
							}
						}
						_ => walked_states(context, parameters)
					}
					$walks = match walked {
						Ok(walk) => $walks.append(Walked(walk))
						Err(_) => $walks.append(Unwalked)
					}
					match walked {
						Ok({ states, .. }) => {
							$found = found_signatures(
								context,
								{ index, states, earlier_finds: $found },
							)?
							$found_hints = typed_hints(
								context,
								{
									states,
									earlier_hints: found_hints(
										context,
										{ states, earlier_hints: $found_hints },
									),
								},
							)
						}
						Err(_) => {}
					}
				}
				Err(_) => {
					$walks = $walks.append(Unwalked)
				}
			}
		}
		found = $found.map(
			|each| {
				parameters: each.parameters.map(|seen| seen_or_number(seen)),
				result: seen_or_number(each.result),
			},
		)
		next = typed_over(found, code_types)
		if next == $signatures and $found_hints == $hints {
			return Ok({
				signatures: $signatures,
				hints: $hints,
				walks: $walks,
			})
		}
		$last = {
			signatures: $signatures,
			hints: $hints,
			states: $walks,
		}
		$signatures = next
		$hints = $found_hints
	}
	Ok({
		signatures: $signatures,
		hints: $hints,
		walks: List.repeat(Unwalked, program.codes.len()),
	})
}

## The codes whose signatures a walk that found `states` read: a lowering
## reads another code's signature only at a `Call` of a `Function` and a
## `CallMethod` of a `MethodOf` (`call_declaration`, `method_called` and
## `instruction_lowered`'s `Call`), that kind under the arguments, and a
## place's kinds are the same at every visit (`merged_state` keeps them), so
## its state's are those the lowering met there.
called_codes : Bytecode.Code, States -> List(U64)
called_codes = |code, states| {
	var $callees = []
	var $at = 0
	while $at < states.len() {
		callee = match (item_at(states, $at), item_at(code.ops, $at)) {
			(Seen(state), Call({ count, .. })) if state.kinds.len() > count =>
				match state.kinds.get(state.kinds.len() - 1 - count) {
					Ok(Function(found)) => Ok(found)
					_ => Err(NoCallee)
				}
			(Seen(state), CallMethod({ site, .. })) if state.kinds.len() >= site.count + 2 =>
				match state.kinds.get(state.kinds.len() - 1 - site.count) {
					Ok(MethodOf(found)) => Ok(found)
					_ => Err(NoCallee)
				}
			_ => Err(NoCallee)
		}
		match callee {
			Ok(found) => {
				$callees = $callees.append(found)
			}
			Err(NoCallee) => {}
		}
		$at = $at + 1
	}
	$callees
}

## A kind found, or a number where none was.
seen_or_number : [Unseen, Seen(Kind)] -> Kind
seen_or_number = |seen| match seen {
	Seen(kind) => kind
	Unseen => Number
}

## A kind met at one more place. A number is every kind's first guess, so
## a pass may find one where a later pass finds another kind: any other
## kind wins over it, and of two others the first stays. The last lowering
## refuses a call or a return that still differs from its signature.
seen_with : [Unseen, Seen(Kind)], Kind -> [Unseen, Seen(Kind)]
seen_with = |seen, kind| match seen {
	Unseen => Seen(kind)
	Seen(Number) => Seen(kind)
	Seen(_) => seen
}

## The kinds a code's calls pass to each function and its returns answer,
## added to those found.
found_signatures : Context,
{
	index : U64,
	states : States,
	earlier_finds : List(
		{ parameters : List([Unseen, Seen(Kind)]), result : [Unseen, Seen(Kind)] },
	),
} -> Try(List({ parameters : List([Unseen, Seen(Kind)]), result : [Unseen, Seen(Kind)] }), Str)
found_signatures = |context, { index, states, earlier_finds }| {
	var $found = earlier_finds
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		match (item_at(states, $at), item_at(context.code.ops, $at)) {
			(Seen(state), Call({ count, .. })) => {
				size = state.kinds.len()
				match state.kinds.get(size - 1 - count) {
					Ok(Function(callee)) => {
						had = item_at($found, callee)
						if had.parameters.len() == count {
							var $parameters = had.parameters
							for j in 0..<count {
								kind = item_at(state.kinds, size - count + j)
								seen = seen_with(item_at($parameters, j), kind)
								$parameters = item_set($parameters, { index: j, replacement: seen })
							}
							$found = item_set(
								$found,
								{ index: callee, replacement: { ..had, parameters: $parameters } },
							)
						}
					}
					_ => {}
				}
			}
			# A method's call: the receiver its first parameter, then the arguments.
			(Seen(state), CallMethod({ site, .. })) => {
				count = site.count
				size = state.kinds.len()
				# A floored quotient's `Math.floor` has left the stack already.
				callee_kind = if size >= count + 2 {
					state.kinds.get(size - 1 - count)
				} else {
					Err(OutOfBounds)
				}
				match callee_kind {
					Ok(MethodOf(callee)) => {
						had = item_at($found, callee)
						if had.parameters.len() == count + 1 {
							given = [
								item_at(state.kinds, size - 2 - count),
							].concat(state.kinds.drop_first(size - count))
							var $parameters = had.parameters
							for j in 0..<(count + 1) {
								seen = seen_with(item_at($parameters, j), item_at(given, j))
								$parameters = item_set($parameters, { index: j, replacement: seen })
							}
							$found = item_set(
								$found,
								{ index: callee, replacement: { ..had, parameters: $parameters } },
							)
						}
					}
					_ => {}
				}
			}
			(Seen(state), Return) =>
				match state.kinds.last() {
					Ok(kind) if !context.is_main => {
						had = item_at($found, index)
						result = seen_with(had.result, kind)
						$found = item_set($found, { index, replacement: { ..had, result } })
					}
					_ => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	Ok($found)
}

## The function of the code at `index`, or its refusal's line: its object
## literals scalar replaced where each is replaceable (`replaceable_alone`),
## or, when the code with them all replaced is refused, none of them, so a
## replacement never refuses a program.
code_lowered : Bytecode.Program,
{
	index : U64,
	shared : Shared,
	signatures : List(Signature),
	type_index : U64,
	settled : Settled,
} -> Try(Wasm.Function, Str)
code_lowered = |program, { index, shared, signatures, type_index, settled }| {
	{ context, parameters } = context_of(program, { index, shared, signatures, gathering: False })?
	candidates = shared.replaceable_sites.get(index) ?? []
	accepted = candidates.keep_if(
		|site| replaceable_alone({ ..context, scalar_sites: [site] }, parameters),
	)
	plain = { context, parameters, shared, type_index, settled }
	if accepted.is_empty() {
		return function_lowered(plain)
	}
	match function_lowered({ ..plain, context: { ..context, scalar_sites: accepted } }) {
		Ok(function) => Ok(function)
		Err(_) => function_lowered(plain)
	}
}

## Whether the code lowers with its context's object literals scalar
## replaced, as far as its pass over the places can tell: each instruction
## takes the replaced objects (`Scalar`) as it would take an object, or
## refuses them, and each slot holds one kind.
replaceable_alone : Context, U64 -> Bool
replaceable_alone = |context, parameters|
	match states_of(context, parameters) {
		Ok(states) => slot_holds(states, context.code.frame_size).is_ok()
		Err(_) => False
	}

## The shape a scalar replaced site's objects have once their literal is
## made: the one of most keys the pass met, since a literal's keys only add.
replaced_shape : States, U64 -> Str
replaced_shape = |states, site| {
	var $shape = ""
	for state in states {
		match state {
			Seen(seen) => {
				found = seen.kinds.keep_oks(
					|kind|
						match kind {
							Scalar(replaced) if replaced.site == site => Ok(replaced.shape)
							_ => Err(Other)
						},
				).concat(
					seen.holds.keep_oks(
						|held|
							match held {
								HoldsScalar(replaced) if replaced.site == site => Ok(replaced.shape)
								_ => Err(Other)
							},
					),
				)
				for shape in found {
					if Objects.fields_of(shape).len() > Objects.fields_of($shape).len() {
						$shape = shape
					}
				}
			}
			Unseen => {}
		}
	}
	$shape
}

## What wasm writes a settled code with beside its IR (`Intermediate.Code`'s
## `backend`): for now its whole function, lowered from the bytecode.
WrittenWith : { function : Wasm.Function }

## What the gathering's walks settled, for the last lowering: the
## signatures they read (`signatures_of`'s), each code's walk in the pass
## that settled them, and whether the top-level constants are those the
## walks read, with no pending mark.
Settled : {
	signatures : List(Signature),
	walks : List([Unwalked, Walked(StatesWalk)]),
	constants_kept : Bool,
}

## The states of a code's last lowering, as `states_of` finds them: its
## walk in the pass that settled the signatures where that walk is the same
## computation (`reads_kept`), and a walk of its own otherwise.
settled_states : Context, { parameters : U64, settled : Settled } -> Try(States, Refusal)
settled_states = |context, { parameters, settled }|
	match settled.walks.get(context.index) {
		Ok(Walked(walk)) if walk.clean and reads_kept(context, { walk, settled }) => Ok(walk.states)
		_ => states_of(context, parameters)
	}

## Whether the last lowering's walk of a code would take every step its
## gathering walk took (`walk`, which passed by no refusal), and so find
## its states. The two contexts differ in the signatures (resolved and made
## `Integer`s, `integer_signatures`), the hints, the top-level constants'
## kinds and `gathering`; each read of those is the same here:
## - its own parameters, rested (`resting_kind`): a walk reads them as the
##   first state's holds (`holds_of`, a number's for an `Integer` too) and
##   as `integer_slots`, which makes a read, a write, a `++` or a `+=` of
##   the slot (`plain_read`, `variable_written`, `update_slot`, `slot_sum`)
##   answer an `Integer` where it answered a number, with the same holds and
##   no refusal either way; a state's kinds are rested, and each place a run
##   of its own, so no other instruction meets that `Integer`;
## - the class constructors' parameters, rested (`instances` takes an
##   `Integer` as a number);
## - the results of the codes it calls (`called_codes`); a call reads their
##   parameters only to make its arguments `Integer`s or numbers, which
##   it then takes off, and in the check below;
## - the top-level constants, the same (`constants_kept`);
## - no pending mark anywhere: none in what it reads and no empty array
##   literal (the one maker of one, `array_made`), so `hint_marks`, the
##   hints (`item_kind`) and the pending exceptions of `array_made` and
##   `item_fits` are never read;
## - the checks a gathering walk skips (`gathering`): a `return`'s result
##   and a call's arguments against the signature, each reading the kinds
##   at its place alone, which a walk without a clash sets once, so each is
##   tried once, at its state.
## The bound and the rest of the context are the same in both.
reads_kept : Context, { walk : StatesWalk, settled : Settled } -> Bool
reads_kept = |context, { walk, settled }| {
	plain = context.scalar_sites.is_empty() and context.unchecked.is_empty()
	if !plain or !settled.constants_kept {
		return False
	}
	rested = |kinds| kinds.map(resting_kind)
	clear = |kinds| !kinds.any(is_pending_kind)
	gathered_own = item_at(settled.signatures, context.index).parameters
	own_kept = rested(gathered_own) == rested(context.signature.parameters) and clear(gathered_own)
	constructors_kept = context.classes.all(
		|class| {
			was = item_at(settled.signatures, class.construct).parameters
			clear(was) and rested(was) == rested(
				item_at(context.signatures, class.construct).parameters,
			)
		},
	)
	results_kept = called_codes(context.code, walk.states).all(
		|callee| {
			was = item_at(settled.signatures, callee).result
			!is_pending_kind(was) and was == item_at(context.signatures, callee).result
		},
	)
	empty_literal = context.code.ops.any(
		|instruction|
			match instruction {
				MakeArray(0) => True
				_ => False
			},
	)
	if !own_kept or !constructors_kept or !results_kept or empty_literal {
		return False
	}
	# Each `return` and call passes the last lowering's checks at its place's
	# state.
	states = walk.states
	var $at = 0
	while $at < states.len() {
		checked = match (item_at(states, $at), item_at(context.code.ops, $at)) {
			(Seen(state), Return) | (Seen(state), Call(_)) | (Seen(state), CallMethod(_)) =>
				successors(context, { at: $at, state }).is_ok()
			_ => True
		}
		if !checked {
			return False
		}
		$at = $at + 1
	}
	True
}

## Whether a kind names an array or an object of a pending mark
## (Arrays.is_pending).
is_pending_kind : Kind -> Bool
is_pending_kind = |kind| match kind {
	Array(mark) | Object(mark) => Arrays.is_pending(mark)
	_ => False
}

## The function of one code, as its context says to lower it.
function_lowered : {
	context : Context,
	parameters : U64,
	shared : Shared,
	type_index : U64,
	settled : Settled,
} -> Try(Wasm.Function, Str)
function_lowered = |{ context, parameters, shared, type_index, settled }| {
	code = context.code
	index = context.index
	placed = |at| "code ${index.to_str()}, instruction ${at.to_str()}"
	refused = |{ at, why }| "refused: ${why} (${placed(at)})"
	states = settled_states(context, { parameters, settled }).map_err(refused)?
	structured_items = match Structure.structured_items(code.ops) {
		Ok(structured) => structured
		Err(fault) => {
			said = Structure.refusal_or_text(Err(fault))
			return Err("refused: ${said} (code ${index.to_str()})")
		}
	}
	# Each branch-free `if`'s jumps are straight code to the structure, its
	# places lowered as one (`branch_free_lowered`); the structure of the
	# code as it was decides any refusal first.
	tests = branch_free_tests(context, states)
	items = if tests.is_empty() {
		structured_items
	} else {
		jumps = Set.from_list(tests.join_map(|test| test.jumps))
		straight = code.ops.map_with_index(
			|instruction, at|
				if jumps.contains(at) {
					Pop
				} else {
					instruction
				},
		)
		Structure.structured_items(straight) ?? crash "Lower.function_lowered: fewer jumps"
	}
	holds = slot_holds(states, code.frame_size).map_err(refused)?
	var $depths = 0
	for state in states {
		match state {
			Seen(seen) =>
				if seen.kinds.len() > $depths {
					$depths = seen.kinds.len()
				}
			Unseen => {}
		}
	}
	pairs = $depths + 3
	texts = code.frame_size + 2 + 2 * pairs
	integers = if shared.heap {
		texts + pairs + 1
	} else {
		texts
	}
	var $locals = []
	for slot in parameters..<code.frame_size {
		local = match item_at(holds, slot) {
			HoldsText | HoldsArray(_) | HoldsObject(_) => I64
			HoldsBoolean => I32
			_ if context.integer_slots.contains(slot) => I64
			_ => F64
		}
		$locals = $locals.append(local)
	}
	$locals = $locals.concat([F64, F64])
	for _ in 0..<pairs {
		$locals = $locals.concat([F64, I32])
	}
	if shared.heap {
		$locals = $locals.concat(List.repeat(I64, pairs + 1))
	}
	$locals = $locals.concat(List.repeat(I64, pairs))
	# Each scalar replaced site's fields, a local each, after the others.
	var $places = []
	for site in context.scalar_sites {
		first = parameters + $locals.len()
		$places = $places.append({ site, first })
		fields = Objects.fields_of(replaced_shape(states, site))
		$locals = $locals.concat(fields.map(|keyed| value_type(kind_of_field(keyed.field))))
	}
	layout = {
		frame: code.frame_size,
		texts,
		routines: shared.routines,
		integers,
		scalars: Placed($places),
	}
	# Each loop-invariant product's local, after the others; none before a
	# loop whose instruction before it a branch-free `if` lowers, which
	# `hoists_added` never sees.
	in_free = |place| tests.any(|test| place >= test.first and place <= test.last)
	var $hoisted = Dict.empty()
	var $hoists = Dict.empty()
	for invariant in context.invariants {
		if !in_free(invariant.before) {
			local = parameters + $locals.len()
			$locals = $locals.append(I64)
			$hoisted = $hoisted.insert(invariant.at, local)
			earlier = $hoists.get(invariant.before) ?? []
			$hoists = $hoists.insert(invariant.before, [])
			$hoists = $hoists.insert(
				invariant.before,
				earlier.append({ local, left: invariant.left, right: invariant.right }),
			)
		}
	}
	# Each loop whose passes hand the heap back, a local for its mark
	# (wasm/roc/PassReset.roc), after the others.
	presized = context.presized.to_list().map(|(before, made)| { before, array: made.array })
	reset = if shared.heap {
		match reset_code(code, { states, slots: context.slots, presized }) {
			Ok(made) => Ok(made)
			Err(_) => Err(Unwalked)
		}
	} else {
		Err(Unwalked)
	}
	heads = match reset {
		Ok(made) =>
			PassReset.proven_heads(
				made,
				{ clean: shared.clean_codes, allocating: shared.allocating_codes },
			)
		Err(_) => []
	}
	var $resets = Dict.empty()
	for head in heads {
		$resets = $resets.insert(head, parameters + $locals.len())
		$locals = $locals.append(I32)
	}
	# Each literal rules O1 and O2 free, an `i64` local for its value, after
	# the others.
	owned = owned_sites(context, { shared, heads, reset })
	var $owned = Dict.empty()
	for site in owned.sites {
		$owned = $owned.insert(site, parameters + $locals.len())
		$locals = $locals.append(I64)
	}
	branch_free = first_by_key(tests, { key: |test| test.first, value: |test| test })
	lowering = {
		..context,
		branch_free,
		hoisted: $hoisted,
		hoists: $hoists,
		resets: $resets,
		owned: $owned,
		remade: owned.remade,
	}
	body = body_instructions(lowering, { states, items, layout }).map_err(refused)?
	Ok({ type_index, locals: $locals, instructions: body })
}

## **RULE O1, OWNERSHIP'S FREE AT A RETURN.** The literals of a code whose
## values die when its call returns, each freed at every `return` of the
## code (`instruction_made`'s `Return`, by Arrays.roc's
## `owned_freed_instructions`). The rule is an allow-list; a site is freed
## only when
## each of these holds:
## - the escape facts prove its values never outlive the call that made them
##   (Kinds.roc's `is_owned`: an object or an array literal, `Local` or
##   `PassedDown` to callees that keep nothing);
## - the module frees at all (no exports: a page may hold a view);
## - the code isn't the program's own (its end is the program's, and its
##   slots may be top-level constants' globals);
## - the site is in no loop of the code as it is lowered (Kinds.roc's
##   program, inlined), so it runs at most once a call, and the local that
##   keeps its value is 0 until it runs, as wasm starts every local; or it
##   is in loops, and rule O2 proves it;
## - it is allocated: a scalar replaced literal makes no block.
## A free at a return inside a pass of a caller's proved loop is above that
## loop's floor, so the jump back drops it from the lists with the pass's
## heap; one below the floor is no free at all (Strings.roc's `free`).
##
## **RULE O2, OWNERSHIP'S FREE WHEN A SITE RUNS AGAIN.** A site of rule O1's
## facts inside a loop keeps its latest value in its local, freed at each
## `return` as O1's are, and frees the value it made before just ahead of
## making the next (`remade`, the code before the allocation, the local's
## 0 skipping the first), when both hold:
## - no loop whose passes hand the heap back (PassReset.roc's proved heads,
##   `heads`) holds the site: the reset owns those blocks, and the next pass
##   makes its own over them;
## - RemadeDead.roc's `remade_dead` proves the earlier value dead there: no
##   slot live at the site, and no stack place, may hold a value the site
##   made, by that module's walk of the whole code.
## Anything else in a loop is left, as before.
owned_sites : Context,
{
	shared : Shared,
	heads : List(U64),
	reset : Try(PassReset.Code, [Unwalked]),
} -> { sites : List(U64), remade : Set(U64) }
owned_sites = |context, { shared, heads, reset }| {
	none = { sites: [], remade: Set.empty() }
	if !shared.frees or !shared.heap or context.is_main {
		return none
	}
	ops = context.code.ops
	loops = ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
		|(instruction, at)|
			match instruction {
				Loop(back) if back >= 1 and back <= at + 1 => Ok({ head: at + 1 - back, back: at })
				_ => Err(NoLoop)
			},
	)
	inside = |site, each| site >= each.head and site <= each.back
	made_sites = (shared.owned_sites.get(context.index) ?? []).keep_if(
		|site| {
			made = match ops.get(site) {
				Ok(NewObject) | Ok(MakeArray(_)) => True
				_ => False
			}
			made and !context.scalar_sites.contains(site)
		},
	)
	# The string sites (`is_string_site`), from the strings' own facts.
	string_sites = (shared.owned_strings.get(context.index) ?? []).keep_if(
		|site| is_string_site(ops.get(site) ?? Finish),
	)
	in_loop = |site| loops.any(|each| inside(site, each))
	once = made_sites.concat(string_sites).keep_if(|site| !in_loop(site))
	# Every jump back to a proved head bounds its loop.
	reset_loops = loops.keep_if(|each| heads.contains(each.head))
	looped_of = |sites| sites.keep_if(
		|site| in_loop(site) and !reset_loops.any(|each| inside(site, each)),
	)
	looped = looped_of(made_sites)
	looped_strings = looped_of(string_sites)
	remade = match reset {
		Ok(code) =>
			RemadeDead.remade_dead(code, looped)
				.union(RemadeDead.remade_after(code, looped_strings))
		Err(_) => Set.empty()
	}
	{
		sites: once.concat(looped.concat(looped_strings).keep_if(|site| remade.contains(site))),
		remade,
	}
}

## Rule O2's free before the owned literal at `at` makes its next value:
## the value it made before, when `owned_sites` proved it dead there, else
## nothing.
remade_freed : Context, { routines : U64, at : U64 } -> List(Wasm.Instruction)
remade_freed = |context, { routines, at }| {
	# A string site frees after its make (`string_kept`), never before.
	before = context.remade.contains(at) and !is_string_site(context.code.ops.get(at) ?? Finish)
	match context.owned.get(at) {
		Ok(local) if before => {
			inline = match context.code.ops.get(at) {
				Ok(NewObject) => Objects.inline_room
				_ => Arrays.inline_room
			}
			free = routines + Strings.free_routine
			Arrays.owned_freed_instructions({ free, value: local, inline })
		}
		_ => []
	}
}

## A code's places where its kinds make a string by a `+` or a `+=`
## (Kinds.roc's `StringPlace`), for the strings' facts.
string_places : Bytecode.Code, States -> List(Kinds.StringPlace)
string_places = |code, states|
	code.ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
		|(instruction, at)|
			match (instruction, states.get(at)) {
				(
					Binary(Add, _),
					Ok(Seen(seen)),
				) if seen.kinds.take_last(2).contains(Text) => Ok(Joined(at))
				(AppendLocal({ slot, .. }), Ok(Seen(seen))) =>
					match seen.holds.get(slot) {
						Ok(HoldsText) => Ok(Appended(at, slot))
						_ => Err(NoString)
					}
				_ => Err(NoString)
			},
	)

## Whether a code has a template literal's part, a string site always.
has_template : Bytecode.Code -> Bool
has_template = |code|
	code.ops.any(
		|instruction|
			match instruction {
				TemplatePart(_) => True
				_ => False
			},
	)

## Whether an instruction is a string site rules O1 and O2 may free: a `+`,
## a `+=` or a template's part (the strings' facts, Kinds.roc's
## `owned_strings`, name only those of strings).
is_string_site : Bytecode.Op -> Bool
is_string_site = |instruction|
	match instruction {
		Binary(Add, _) | AppendLocal(_) | TemplatePart(_) => True
		_ => False
	}

## A string site's new string kept for rules O1 and O2 (`owned_sites`): the
## value it made before freed first when rule O2 proved it dead once the
## site has made its next (RemadeDead.roc's `remade_after`), then the new
## one kept in the site's local. A site no rule owns is as it was.
string_kept : Context, { made : Try(Low, Str), at : U64 } -> Try(Low, Str)
string_kept = |context, { made, at }| {
	low = made?
	match context.owned.get(at) {
		Ok(local) => {
			freed =
				if context.remade.contains(at) {
					free = low.routines + Strings.free_routine
					Strings.owned_freed_instructions({ free, value: local })
				} else {
					[]
				}
			Ok({ ..low, out: low.out.concat(freed).append(LocalTee(local)) })
		}
		Err(_) => Ok(low)
	}
}

## A code as the heap's hand back reads it (wasm/roc/PassReset.roc): each
## place's stack as views, its slots of strings, arrays and objects, its
## top-level constants' slots, and its presized loops.
reset_code : Bytecode.Code,
{
	states : States,
	slots : List(SlotUse),
	presized : List({ before : U64, array : U64 }),
} -> Try(PassReset.Code, Refusal)
reset_code = |code, { states, slots, presized }| {
	holds = slot_holds(states, code.frame_size)?
	pointer_slots = holds.map_with_index(|held, slot| (held, slot)).keep_oks(
		|(held, slot)|
			match held {
				HoldsText | HoldsArray(_) | HoldsObject(_) | HoldsScalar(_) => Ok(slot)
				_ => Err(NoPointer)
			},
	)
	global_slots = slots.map_with_index(|used, slot| (used, slot)).keep_oks(
		|(used, slot)|
			match used {
				Constant(_) => Ok(slot)
				_ => Err(NoGlobal)
			},
	)
	places = states.map(
		|state|
			match state {
				Seen(seen) => Reached(seen.kinds.map(reset_view))
				Unseen => Unreached
			},
	)
	Ok({
		ops: code.ops,
		places,
		pointer_slots: Set.from_list(pointer_slots),
		global_slots: Set.from_list(global_slots),
		presized,
		frame_size: code.frame_size,
	})
}

## A code's states as its last lowering finds them, for the heap's hand back:
## `code_lowered`'s context and `settled_states`, with no object scalar
## replaced. A scalar replaced object's `Scalar` stands where its `Object`
## would, one stack place for one, and both are pointers to the proof
## (`reset_view`), so the depths and the pointers are the lowering's either way.
reset_states : Bytecode.Program,
{
	index : U64,
	shared : Shared,
	signatures : List(Signature),
	settled : Settled,
} -> Try(States, [NoStates])
reset_states = |program, { index, shared, signatures, settled }|
	match context_of(program, { index, shared, signatures, gathering: False }) {
		Ok({ context, parameters }) =>
			match settled_states(context, { parameters, settled }) {
				Ok(states) => Ok(states)
				Err(_) => Err(NoStates)
			}
		Err(_) => Err(NoStates)
	}

## A kind as the heap's hand back reads it: a string, an array or an object
## a `Pointer`; a number or a boolean a `Value`; a code a call calls; an
## array's `push`; anything else, with no value at run time, `Inert`.
reset_view : Kind -> PassReset.View
reset_view = |kind| match kind {
	Text | Array(_) | Object(_) | Scalar(_) => Pointer
	Number | Integer | Boolean => Value
	Function(code) | MethodOf(code) => Callee(code)
	ArrayPush => Pusher
	_ => Inert
}

## What the body's lowering adds at a planned item for the heap's hand back
## (wasm/roc/PassReset.roc), by the item's index: the mark saved before a
## proved loop's head's first code, set back before a `br` to that loop, and
## set back inside an `if` around a `br_if` to it. A loop with a branch table
## inside it gets none, nor does any loop around that table.
ResetAction : [
	Save(U64),
	Restore(U64),
	RestoreIf(U64),
]

reset_actions : List(Planned), Dict(U64, U64) -> Dict(U64, ResetAction)
reset_actions = |planned_items, resets| {
	if resets.is_empty() {
		return Dict.empty()
	}
	# The labels open, innermost last: a loop's head place once found.
	var $labels = []
	var $actions = Dict.empty()
	var $tabled = []
	for (entry, index) in planned_items.map_with_index(|entry, index| (entry, index)) {
		match entry.structured {
			Wasm(Loop(_)) => {
				$labels = $labels.append(Headed(Pending))
			}
			Wasm(Block(_)) | Wasm(If(_)) => {
				$labels = $labels.append(Plain)
			}
			Wasm(End) => {
				$labels = $labels.drop_last(1)
			}
			Wasm(Br(depth)) | Wasm(BrIf(depth)) => {
				target = if depth < $labels.len() {
					$labels.get($labels.len() - 1 - depth) ?? Plain
				} else {
					Plain
				}
				match target {
					Headed(Head(head)) =>
						match resets.get(head) {
							Ok(mark) => {
								action = match entry.structured {
									Wasm(BrIf(_)) => RestoreIf(mark)
									_ => Restore(mark)
								}
								$actions = $actions.insert(index, action)
							}
							Err(_) => {}
						}
					_ => {}
				}
			}
			Wasm(BrTable(_)) => {
				for label in $labels {
					match label {
						Headed(Head(head)) => {
							$tabled = $tabled.append(head)
						}
						_ => {}
					}
				}
			}
			Code(at) | Taken(at) => {
				pending = $labels.any(|label| label == Headed(Pending))
				$labels = $labels.map(
					|label|
						match label {
							Headed(Pending) => Headed(Head(at))
							other => other
						},
				)
				match resets.get(at) {
					Ok(mark) if pending => {
						$actions = $actions.insert(index, Save(mark))
					}
					_ => {}
				}
			}
			_ => {}
		}
	}
	# A head a branch table may reach keeps no action at all.
	tabled = $tabled.map(|head| resets.get(head) ?? crash "Lower.reset_actions: a tabled mark")
	var $kept = Dict.empty()
	for (index, action) in $actions.to_list() {
		mark = match action {
			Save(saved) | Restore(saved) | RestoreIf(saved) => saved
		}
		if !tabled.contains(mark) {
			$kept = $kept.insert(index, action)
		}
	}
	$kept
}

## The function declarations at the start of a code: each `MakeClosure`
## followed by the `SetBoxed` of its box, their place, the box's slot and
## the code made.
declarations : List(Bytecode.Op) -> List(
	{
		place : U64,
		slot : U64,
		made : U64,
	},
)
declarations = |instructions| {
	var $found = []
	var $at = 0
	# A while loop, not a `for` over a range, whose every step cost the dev
	# build thousands of instructions, at every code's context: each pair
	# read moves on two, so it ends by the code's end.
	var $more = True
	while $more {
		match (instructions.get($at), instructions.get($at + 1)) {
			(Ok(MakeClosure({ code, .. })), Ok(SetBoxed(slot))) => {
				$found = $found.append({ place: $at, slot, made: code })
				$at = $at + 2
			}
			_ => {
				$more = False
			}
		}
	}
	$found
}

## How each code uses each slot (`slot_uses`), by the code's index, worked
## out once for the program. Each code's `Maker` is found first, the
## program's codes and their instructions read in order once.
slot_uses_of : Bytecode.Program,
{
	top_slots : List(U64),
	classes : List(Classes.Class),
} -> List(List(SlotUse))
slot_uses_of = |program, { top_slots, classes }| {
	var $makers = List.repeat(Err(NoMaker), program.codes.len())
	for maker in 0..<program.codes.len() {
		for instruction in item_at(program.codes, maker).ops {
			match instruction {
				MakeClosure({ code, captures, .. }) =>
					if $makers.get(code) == Ok(Err(NoMaker)) {
						$makers = item_set(
							$makers,
							{ index: code, replacement: Ok({ maker, captures }) },
						)
					}
				_ => {}
			}
		}
	}
	makers = $makers
	fuel = program.codes.len()
	program.codes.map_with_index(
		|_, index| slot_uses(program, { index, fuel, top_slots, classes, makers }),
	)
}

## The closure that first makes a code: the code whose instruction makes
## it and the boxes it captures.
Maker : Try({ maker : U64, captures : List(U64) }, [NoMaker])

## How the code at `index` uses each slot, `top_slots` the slots of the
## program's own code that hold top-level constants. A captured box is
## followed to the code that made the closure (`makers`), `fuel` codes deep
## at most.
slot_uses : Bytecode.Program,
{
	index : U64,
	fuel : U64,
	top_slots : List(U64),
	classes : List(Classes.Class),
	makers : List(Maker),
} -> List(SlotUse)
slot_uses = |program, { index, fuel, top_slots, classes, makers }| {
	code = item_at(program.codes, index)
	var $uses = List.repeat(Plain, code.frame_size)
	for each in declarations(code.ops) {
		if each.slot < code.frame_size {
			$uses = item_set($uses, { index: each.slot, replacement: Known(each.made) })
		}
	}
	if index == program.main {
		for slot in top_slots {
			if slot < code.frame_size {
				$uses = item_set($uses, { index: slot, replacement: Constant(slot) })
			}
		}
		# A class's boxes, each set once before the first call (Classes.roc).
		for class in classes {
			for (slot, held) in [
				(class.table_slot, Table(class.name)),
				(class.construct_slot, Known(class.construct)),
				(class.class_slot, Known(class.maker)),
			] {
				if slot < code.frame_size {
					$uses = item_set($uses, { index: slot, replacement: held })
				}
			}
		}
	}
	for entry in code.entry {
		match entry {
			CapturedBox({ slot, capture }) =>
				if slot < code.frame_size {
					found = captured_use(
						program,
						{
							index,
							capture,
							fuel,
							top_slots,
							classes,
							makers,
						},
					)
					$uses = item_set($uses, { index: slot, replacement: found })
				}
			_ => {}
		}
	}
	$uses
}

## What a closure's captured box holds: the function its maker's box holds
## for good, the top-level constant it holds, or `Captured`.
captured_use : Bytecode.Program,
{
	index : U64,
	capture : U64,
	fuel : U64,
	top_slots : List(U64),
	classes : List(Classes.Class),
	makers : List(Maker),
} -> SlotUse
captured_use = |
	program,
	{
		index,
		capture,
		fuel,
		top_slots,
		classes,
		makers,
	},
| {
	if fuel == 0 {
		return Captured
	}
	match makers.get(index) {
		Ok(Ok({ maker, captures })) =>
			match captures.get(capture) {
				Ok(slot) =>
					match slot_uses(
						program,
						{
							index: maker,
							fuel: fuel - 1,
							top_slots,
							classes,
							makers,
						},
					).get(slot) {
						Ok(Known(made)) => Known(made)
						Ok(Constant(held)) => Constant(held)
						Ok(Table(name)) => Table(name)
						_ => Captured
					}
				Err(_) => Captured
			}
		_ => Captured
	}
}

## What each slot holds in all the function, from every place's state, or
## the refusal where one holds a number at one place and a string at
## another, which no join of the two ways met. A slot that holds nothing
## at a place is passed by: it neither sets nor clashes. A place whose holds
## are the last place read's is passed by whole: once a place's holds are
## read, each slot it holds something in holds that here for good, so a
## second reading changes nothing and finds no clash. Most places hold what
## the place before held, so a large frame is read at the few places where
## what its slots hold changes (QUADRATIC.md, entry 14).
slot_holds : States, U64 -> Try(List(Holds), Refusal)
slot_holds = |states, frame| {
	var $holds = List.repeat(Unset, frame)
	var $last = []
	for at in 0..<states.len() {
		match item_at(states, at) {
			Seen(seen) =>
				if seen.holds != $last {
					var $slot = 0
					for held in seen.holds {
						if held != Unset {
							had = item_at($holds, $slot)
							if had == Unset {
								$holds = item_set($holds, { index: $slot, replacement: held })
							} else if held != had {
								return Err({ at, why: mixed_said(had, held) })
							}
						}
						$slot = $slot + 1
					}
					$last = seen.holds
				}
			Unseen => {}
		}
	}
	Ok($holds)
}

## The state at each place of the code, or the first refusal: a worklist
## over the places until no state changes.
states_of : Context, U64 -> Try(States, Refusal)
states_of = |context, parameters| walked_states(context, parameters).map_ok(|walk| walk.states)

## `states_of`'s walk, and whether it passed by no refusal: while the
## signatures are gathered a refused instruction or a clash ends its way
## and the walk goes on (`clean` false); otherwise either ends the walk.
walked_states : Context, U64 -> Try(StatesWalk, Refusal)
walked_states = |context, parameters| {
	size = context.code.ops.len()
	frame = context.code.frame_size
	var $assigned = List.repeat(False, frame)
	var $holds = List.repeat(Unset, frame)
	for slot in 0..<parameters {
		if slot < frame {
			$assigned = item_set($assigned, { index: slot, replacement: True })
			held = match context.signature.parameters.get(slot) {
				Ok(kind) =>
					match holds_of(kind) {
						Holding(found) => found
						NotHeld => HoldsNumber
					}
				Err(_) => HoldsNumber
			}
			$holds = item_set($holds, { index: slot, replacement: held })
		}
	}
	var $states = List.repeat(Unseen, size)
	if size == 0 {
		return Ok({ states: $states, clean: True })
	}
	var $clean = True
	first = Seen({ kinds: [], assigned: $assigned, holds: $holds })
	$states = item_set($states, { index: 0, replacement: first })
	var $work = [0]
	# Each pass of a place can only take slots out of its assigned ones and
	# give a slot that held nothing a kind, so the work ends; the bound is
	# that many passes over every place. A while loop counts them, not a
	# `for` over a range, whose every step cost the dev build thousands of
	# instructions, one a place visited.
	bound = size * (2 * frame + 2) + 1
	var $passes = 0
	while $passes < bound {
		$passes = $passes + 1
		match $work.last() {
			Err(_) => return Ok({ states: $states, clean: $clean })
			Ok(at) => {
				$work = $work.drop_last(1)
				state = state_at($states, at)
				# While signatures are gathered, a refused instruction ends its
				# way and the rest of the code is still walked, so a kind the
				# next pass corrects never hides the calls past it.
				nexts = match successors(context, { at, state }) {
					Ok(found) => found
					Err(_) if context.gathering => {
						$clean = False
						[]
					}
					Err(why) => return Err({ at, why })
				}
				for next in nexts {
					if next.to >= size {
						return Err({ at, why: "code that runs past its end" })
					}
					merged = merged_state(item_at($states, next.to), next.state)
					match merged {
						Same => {}
						Changed(made) => {
							$states = item_set($states, { index: next.to, replacement: Seen(made) })
							$work = $work.append(next.to)
						}
						Clash(_) if context.gathering => {
							$clean = False
						}
						Clash(why) => return Err({ at: next.to, why })
					}
				}
			}
		}
	}
	Ok({ states: $states, clean: $clean })
}

## A state arriving at a place merged with what the place had: the slots
## assigned on both ways, each slot's kind from either, and the same kinds
## on the stack, or a clash and why.
merged_state : [Unseen, Seen(State)], State -> [Same, Changed(State), Clash(Str)]
merged_state = |old, arriving_integers| match old {
	Unseen => Changed(arriving_integers)
	Seen(seen) =>
		if seen.kinds != arriving_integers.kinds {
			Clash("values of different kinds meeting at one place")
		} else {
			# A read first, so a meeting that changes nothing (most of them, a
			# loop's head met again) copies neither of a large frame's lists.
			var $changes = False
			for slot in 0..<seen.assigned.len() {
				had = item_at(seen.holds, slot)
				held = item_at(arriving_integers.holds, slot)
				if had != Unset and held != Unset and held != had {
					return Clash(mixed_said(had, held))
				}
				dropped = item_at(seen.assigned, slot) and !item_at(
					arriving_integers.assigned,
					slot,
				)
				if dropped or (had == Unset and held != Unset) {
					$changes = True
				}
			}
			if !$changes {
				Same
			} else {
				var $merged = seen.assigned
				var $holds = seen.holds
				for slot in 0..<seen.assigned.len() {
					both = item_at(seen.assigned, slot) and item_at(
						arriving_integers.assigned,
						slot,
					)
					$merged = item_set($merged, { index: slot, replacement: both })
					if item_at(seen.holds, slot) == Unset {
						held = item_at(arriving_integers.holds, slot)
						$holds = item_set($holds, { index: slot, replacement: held })
					}
				}
				Changed({
					kinds: seen.kinds,
					assigned: $merged,
					holds: $holds,
				})
			}
		}
}

## The places an instruction goes on to, each with the state there.
successors : Context, { at : U64, state : State } -> Try(List({ to : U64, state : State }), Str)
successors = |context, { at, state }| {
	layout = {
		frame: context.code.frame_size,
		texts: 0,
		routines: context.routines,
		integers: 0,
		scalars: Unplaced,
	}
	low = run_start(state, { layout, out: [] })
	instruction = item_at(context.code.ops, at)
	match instruction {
		Jump(_) | Loop(_) =>
			match Successors.of(instruction, at) {
				Jumps(to) | Loops(At(to)) => Ok([{ to, state }])
				Loops(BeforeStart) => Err("a jump before the code's start")
				Falls | Branches(_) | Steps(_) | Guards(_) | Returns | Throws | Faults =>
					crash "Lower.successors: a Jump or a Loop goes"
			}
		JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) | IterNext(_) =>
			match Successors.of(instruction, at) {
				Branches(target) | Steps(target) =>
					branch_successors(context, { low, instruction, at, target, state })
				Falls | Jumps(_) | Loops(_) | Guards(_) | Returns | Throws | Faults =>
					crash "Lower.successors: a conditional jump branches"
			}
		Return | Finish => {
			_ = instruction_lowered(context, { at, instruction, low })?
			Ok([])
		}
		_ => {
			after = instruction_lowered(context, { at, instruction, low })?
			# A place's kinds are those its run starts with, where every
			# `Integer` rests as a number (`settled_run`), so two ways that meet
			# there hold the same kinds.
			kinds = after.stack_entries.map(|entry| resting_kind(entry.kind))
			Ok([{ to: at + 1, state: { kinds, assigned: after.assigned, holds: after.holds } }])
		}
	}
}

## A conditional jump's two ways: its target, with the kinds the jump
## keeps, and the next place, with those that fall through.
branch_successors : Context,
{
	low : Low,
	instruction : Bytecode.Op,
	at : U64,
	target : U64,
	state : State,
} -> Try(List({ to : U64, state : State }), Str)
branch_successors = |context, { low, instruction, at, target, state }| {
	jumped = jump_lowered(context, { low, instruction })?
	Ok([
		{ to: target, state: { ..state, kinds: jumped.taken_kinds } },
		{ to: at + 1, state: { ..state, kinds: jumped.fall_kinds } },
	])
}

## The function's body: the structure's items, each `Code` lowered, each
## `Taken` its test, the values left set into locals before each control.
## A function with a result ends in `unreachable`, since every way out of
## it is a `return`.
##
## The run's instructions are its last one alone: the rest are moved to
## `$done` before each item. A lowering only adds to the run's instructions,
## reads the last (`is_safe_divisor`) and puts another in its place
## (`kind_converted`'s literal), so it makes the same code from the last one
## as from all; and the run's list, copied where a lowering shares it, stays
## short instead of the function's whole code (QUADRATIC.md, entry 14).
body_instructions : Context,
{
	states : States,
	items : List(Structure.Item),
	layout : Layout,
} -> Try(List(Wasm.Instruction), Refusal)
body_instructions = |context, { states, items, layout }| {
	var $low = {
		frame: layout.frame,
		texts: layout.texts,
		routines: layout.routines,
		integers: layout.integers,
		scalars: layout.scalars,
		stack_entries: [],
		assigned: [],
		holds: [],
		out: [],
	}
	var $done = []
	var $running = False
	# The places of the branch-free `if` last lowered, past its first.
	var $free_first = 0
	var $free_last = 0
	planned = items_hoisted(context, { states, items })
	fast = { ..context, unchecked: Set.from_list(planned.sites) }
	actions = reset_actions(planned.items, context.resets)
	for (entry, index) in planned.items.map_with_index(|entry, index| (entry, index)) {
		action = actions.get(index)
		# A proved loop's mark, saved before its head's code, and the free
		# lists' floor set to it (Strings.roc's `floor`): instructions that
		# leave wasm's stack as it was, so a run may go on over them.
		match action {
			Ok(Save(mark)) => {
				floor = Call($low.routines + Strings.floor_routine)
				$low = { ..$low, out: $low.out.concat([GlobalGet(0), LocalTee(mark), floor]) }
			}
			_ => {}
		}
		context_here = if entry.fast {
			fast
		} else {
			context
		}
		made = $low.out.len()
		if made > 1 {
			$done = $done.concat($low.out.take_first(made - 1))
			$low = { ..$low, out: $low.out.drop_first(made - 1) }
		}
		match entry.structured {
			# A branch-free `if`'s later places, lowered with its first.
			Code(at) if at > $free_first and at <= $free_last => {}
			Code(at) => {
				low = if $running {
					$low
				} else {
					run_start(state_at(states, at), { layout, out: $low.out })
				}
				instruction = item_at(context.code.ops, at)
				lowered = match context.branch_free.get(at) {
					Ok(test) => {
						$free_first = at
						$free_last = test.last
						Ok(branch_free_lowered(context_here, { low, test }))
					}
					Err(_) => instruction_lowered(context_here, { at, instruction, low })
				}
				$low = lowered.map_err(|why| { at, why })?
				$running = True
			}
			Taken(at) => {
				low = if $running {
					$low
				} else {
					run_start(state_at(states, at), { layout, out: $low.out })
				}
				jumped = jump_lowered(
					context,
					{ low, instruction: item_at(context.code.ops, at) },
				).map_err(|why| { at, why })?
				$low = jumped.low
				$running = False
			}
			Wasm(instruction) => {
				ready = if $running {
					settled_run($low)
				} else {
					$low
				}
				# A jump back to a proved loop sets the heap's mark back first,
				# and drops the blocks the free lists hold above it
				# (Strings.roc's `lists_reset_routine`).
				reset = |mark| [
					LocalGet(mark),
					GlobalSet(0),
					LocalGet(mark),
					Call(ready.routines + Strings.lists_reset_routine),
				]
				made_here = match (action, instruction) {
					(Ok(Restore(mark)), _) => reset(mark).append(instruction)
					(Ok(RestoreIf(mark)), BrIf(depth)) =>
						List.join([
							[If(Empty)],
							reset(mark),
							[Br(depth + 1), End],
						])
					_ => [instruction]
				}
				$low = { ..ready, out: ready.out.concat(made_here) }
				$running = False
			}
		}
	}
	finished = if $running {
		settled_run($low)
	} else {
		$low
	}
	body = $done.concat(finished.out)
	if context.is_main {
		Ok(body)
	} else {
		Ok(body.append(Unreachable))
	}
}

## A loop whose reads and stores `a[b + x]` (or `a[x]`) are tested once,
## before it: its head's place, the test, nonzero when every such index the
## loop makes is inside its array, and the sites it proves.
Hoisted : {
	head : U64,
	test_instructions : List(Wasm.Instruction),
	sites : List(Ast.Where),
}

## A structure's item to lower, and whether it is in a hoisted loop's
## tested copy, whose sites have no test of their own.
Planned : { structured : Structure.Item, fast : Bool }

## The structure's items with each hoisted loop made two (`loop_hoisting`):
## `if` the test passes, a copy whose sites are lowered with no test of their
## own (`fast`), `else` the loop as it was, so a span that leaves its array
## traps as checked mode does, at the same item. Each copy is inside one
## `if` more, so a branch out of the loop goes one label further.
items_hoisted : Context,
{
	states : States,
	items : List(Structure.Item),
} -> { items : List(Planned), sites : List(Ast.Where) }
items_hoisted = |context, { states, items }| {
	ops = context.code.ops
	loops = ops.map_with_index(|_, back| back).keep_oks(
		|back| loop_hoisting(context, { states, back }),
	)
	plain = items.map(|structured| { structured, fast: False })
	if loops.is_empty() {
		return { items: plain, sites: [] }
	}
	var $out = []
	var $region_items = []
	var $open = 0
	var $test_instructions = []
	for structured in items {
		if $open > 0 {
			$region_items = $region_items.append(structured)
			match structured {
				Wasm(Block(_)) | Wasm(Loop(_)) | Wasm(If(_)) => {
					$open = $open + 1
				}
				Wasm(End) => {
					$open = $open - 1
				}
				_ => {}
			}
			if $open == 0 {
				versioned = region_versioned({
					region_items: $region_items,
					test_instructions: $test_instructions,
				})
				$out = $out.concat(versioned)
				$region_items = []
			}
		} else {
			# A loop's head is the first code inside its `loop`, after the
			# `block`s of the merges it dominates. Only a hoisted head's item
			# looks back, so the walk stays linear.
			headed = match structured {
				Code(at) => loops.find_first(|each| each.head == at)
				_ => Err(NotFound)
			}
			blocks = match headed {
				Ok(_) => trailing_blocks($out)
				Err(_) => 0
			}
			before = if $out.len() > blocks {
				$out.get($out.len() - 1 - blocks)
			} else {
				Err(OutOfBounds)
			}
			began = match (before, headed) {
				(Ok({ structured: Wasm(Loop(_)), .. }), Ok(found)) => Ok(found)
				_ => Err(NotFound)
			}
			match began {
				Ok(found) => {
					opened = $out.take_last(blocks + 1).map(|each| each.structured)
					$out = $out.drop_last(blocks + 1)
					$region_items = opened.append(structured)
					$open = blocks + 1
					$test_instructions = found.test_instructions
				}
				Err(_) => {
					$out = $out.append({ structured, fast: False })
				}
			}
		}
	}
	if $open > 0 {
		crash "Lower.items_hoisted: a loop's `loop` is closed"
	}
	{ items: $out, sites: loops.join_map(|each| each.sites) }
}

## How many `block`s end the items so far.
trailing_blocks : List(Planned) -> U64
trailing_blocks = |planned_items| {
	var $count = 0
	for entry in planned_items {
		match entry.structured {
			Wasm(Block(_)) => {
				$count = $count + 1
			}
			_ => {
				$count = 0
			}
		}
	}
	$count
}

## Only the `block`s after the last other item count.
expect {
	planned = [
		Wasm(Loop(Empty)),
		Wasm(Block(Empty)),
		Wasm(Block(Empty)),
	]
	trailing_blocks(planned.map(|structured| { structured, fast: False })) == 2
}

## A loop's items as the test, `if`, the fast copy, `else`, the loop as it
## was, and `end`; or as they were, when a branch table in it can't be
## moved a label further.
region_versioned : {
	region_items : List(Structure.Item),
	test_instructions : List(Wasm.Instruction),
} -> List(Planned)
region_versioned = |{ region_items, test_instructions }| {
	as_was = region_items.map(|structured| { structured, fast: False })
	match region_deepened(region_items) {
		Ok(deeper) => {
			tested = test_instructions.append(If(Empty)).map(
				|instruction| { structured: Wasm(instruction), fast: False },
			)
			List.join([
				tested,
				deeper.map(|structured| { structured, fast: True }),
				[{ structured: Wasm(Else), fast: False }],
				deeper.map(|structured| { structured, fast: False }),
				[{ structured: Wasm(End), fast: False }],
			])
		}
		Err(_) => as_was
	}
}

## A loop's back branch stays; its exit, past the loop, goes one label
## further, in both copies.
expect {
	versioned = region_versioned({
		region_items: [
			Wasm(Loop(Empty)),
			Wasm(BrIf(1)),
			Wasm(Br(0)),
			Wasm(End),
		],
		test_instructions: [I32Const(1)],
	})
	fast = versioned.keep_if(|each| each.fast).len()
	branched = versioned.keep_if(
		|each|
			match each.structured {
				Wasm(BrIf(2)) => True
				_ => False
			},
	).len()
	versioned.len() == 12 and fast == 4 and branched == 2
}

## A loop's items with each branch past the loop one label further, for the
## `if` around it.
region_deepened : List(Structure.Item) -> Try(List(Structure.Item), [BranchTable])
region_deepened = |region_items| {
	var $open = 0
	var $out = []
	for structured in region_items {
		made = match structured {
			Wasm(Block(_)) | Wasm(Loop(_)) | Wasm(If(_)) => {
				$open = $open + 1
				structured
			}
			Wasm(End) => {
				$open = $open - 1
				structured
			}
			Wasm(Br(label)) if label >= $open => Wasm(Br(label + 1))
			Wasm(BrIf(label)) if label >= $open => Wasm(BrIf(label + 1))
			Wasm(BrTable(_)) => return Err(BranchTable)
			_ => structured
		}
		$out = $out.append(made)
	}
	Ok($out)
}

## The loop whose back jump is at `back`, if its reads and stores of `a[b +
## x]` and `a[x]` can be tested once before it. The loop is a C-form `for`
## whose head tests `x < t` and whose update alone writes `x`, a step up;
## `x`, `t` and `b` are integer locals and `a` an array local, none captured
## and none but `x` written in the loop, which holds no loop of its own.
## Then inside the loop `x0 <= x < t`, with `x0` its value at the loop's
## entry, so with `0 <= x0`, `0 <= b` and `t <= a.length - b`, each index
## `b + x` lies in `0..<a.length`. No array shrinks (an array's length only
## grows, by a push), so the length at the entry bounds every pass's: every
## array method but `push` is refused (`the method `<name>` of an array`),
## and kava refuses every `length` write. wasm/tests/refused/
## array-pop-proved-loop.js pins the refusal this rests on, and the
## array-span port holds a proved store to node; `store_guarded` (R1) leans on
## the same proof.
loop_hoisting : Context, { states : States, back : U64 } -> Try(Hoisted, [NotHoisted])
loop_hoisting = |context, { states, back }| {
	ops = context.code.ops
	count = match ops.get(back) {
		Ok(Loop(jump)) if jump >= 6 and jump <= back + 1 => jump
		_ => return Err(NotHoisted)
	}
	head = back + 1 - count
	tested = (
		ops.get(head),
		ops.get(head + 1),
		ops.get(head + 2),
		ops.get(head + 3),
	)
	(x, bound) = match tested {
		(
			Ok(LoadLocal(walked)),
			Ok(LoadLocal(limit)),
			Ok(Binary(Less, _)),
			Ok(JumpIfFalse(_)),
		) if walked != limit => (walked, limit)
		_ => return Err(NotHoisted)
	}
	stepped = match (ops.get(back - 2), ops.get(back - 1)) {
		(Ok(UpdateLocal({ slot, step })), Ok(Pop)) => slot == x and step.delta > 0.0
		_ => False
	}
	if !stepped {
		return Err(NotHoisted)
	}
	var $written = []
	var $inner = False
	for at in head..<back {
		instruction = item_at(ops, at)
		# An instruction SlotEffects.roc doesn't name: nothing hoisted.
		match SlotEffects.of(instruction) {
			Ok(effect) if at != back - 2 => {
				$written = $written.concat(effect.writes)
			}
			Ok(_) => {}
			Err(Unnamed) => return Err(NotHoisted)
		}
		match instruction {
			Loop(_) => {
				$inner = True
			}
			_ => {}
		}
	}
	written = $written
	if $inner or written.contains(x) {
		return Err(NotHoisted)
	}
	state = match states.get(head) {
		Ok(Seen(seen)) => seen
		_ => return Err(NotHoisted)
	}
	steady = |slot|
		slot_use(context, slot) == Plain
			and !written.contains(slot)
			and (state.assigned.get(slot) ?? False)
	integer = |slot| steady(slot) and context.integer_slots.contains(slot)
	walked_integer = slot_use(context, x) == Plain and context.integer_slots.contains(x)
	if !(integer(bound) and walked_integer) {
		return Err(NotHoisted)
	}
	landings = jump_targets(ops)
	var $sites = []
	var $spans = []
	for at in (head + 4)..<back {
		loaded = (
			ops.get(at),
			ops.get(at + 1),
			ops.get(at + 2),
			ops.get(at + 3),
		)
		pattern = match loaded {
			(
				Ok(LoadLocal(array_slot)),
				Ok(LoadLocal(base_slot)),
				Ok(LoadLocal(walked)),
				Ok(Binary(Add, _)),
			) if walked == x and base_slot != x =>
				Ok({
					array: array_slot,
					base: Based(base_slot),
					last: at + 3,
				})
			(
				Ok(LoadLocal(array_slot)),
				Ok(LoadLocal(walked)),
				_,
				_,
			) if walked == x =>
				Ok({
					array: array_slot,
					base: Unbased,
					last: at + 1,
				})
			_ => Err(NoSite)
		}
		match pattern {
			Ok({ array, base, last }) => {
				based_ok = match base {
					Based(base_slot) => integer(base_slot)
					Unbased => True
				}
				holds_array = match state.holds.get(array) {
					Ok(HoldsArray(_)) => True
					_ => False
				}
				depth = match states.get(last + 1) {
					Ok(Seen(seen)) => seen.kinds.len()
					_ => 0
				}
				if based_ok and holds_array and steady(array) and depth >= 2 {
					walk = {
						states,
						landings,
						at: last + 1,
						depth,
						back,
						begun: at,
					}
					match site_consumer(ops, walk) {
						Ok(site) => {
							$sites = $sites.append(site)
							if !$spans.contains({ array, base }) {
								$spans = $spans.append({ array, base })
							}
						}
						Err(_) => {}
					}
				}
			}
			Err(_) => {}
		}
	}
	if $sites.is_empty() {
		return Err(NotHoisted)
	}
	tests = $spans.map(|{ array, base }| span_test_instructions({ x, bound, array, base }))
	first = tests.first() ?? crash "Lower.loop_hoisting: a site's test"
	rest = tests.drop_first(1).join_map(|next| next.append(I32And))
	Ok({
		head,
		test_instructions: first.concat(rest),
		sites: $sites,
	})
}

## The test before a loop that a site `a[b + x]` (or `a[x]`) is inside its
## array on every pass: `0 <= x`, `0 <= b` and `t <= a.length - b`, an
## `i32` that is nonzero when all three hold. None overflows: `b` and the
## length are at least 0.
span_test_instructions : {
	x : U64,
	bound : U64,
	array : U64,
	base : [Based(U64), Unbased],
} -> List(Wasm.Instruction)
span_test_instructions = |{ x, bound, array, base }| {
	length = [LocalGet(array), I32WrapI64, I64Load(Arrays.length_place)]
	lowest = [LocalGet(x), I64Const(0), I64GeS]
	match base {
		Based(base_slot) =>
			List.join([
				lowest,
				[
					LocalGet(base_slot),
					I64Const(0),
					I64GeS,
					I32And,
					LocalGet(bound),
				],
				length,
				[LocalGet(base_slot), I64Sub, I64LeS, I32And],
			])
		Unbased =>
			List.join([
				lowest,
				[LocalGet(bound)],
				length,
				[I64LeS, I32And],
			])
	}
}

## A span's test with a base tests three things, and without one two.
expect {
	based = span_test_instructions({
		x: 1,
		bound: 2,
		array: 3,
		base: Based(4),
	})
	unbased = span_test_instructions({
		x: 1,
		bound: 2,
		array: 3,
		base: Unbased,
	})
	based.len() == 15 and unbased.len() == 9
}

## Where the index made by the instructions ending before `at` is taken: an
## item read or store at `at` or after, in straight code (no jump from
## anywhere lands between `begun` and it, and none leaves), that takes the
## array and the index at `depth`'s top two, with nothing between reaching
## below them.
site_consumer : List(Bytecode.Op),
{
	states : States,
	landings : List(U64),
	at : U64,
	depth : U64,
	back : U64,
	begun : U64,
} -> Try(Ast.Where, [NoSite])
site_consumer = |
	ops,
	{
		states,
		landings,
		at,
		depth,
		back,
		begun,
	},
| {
	if at >= back or landings.any(|target| target > begun and target <= at) {
		return Err(NoSite)
	}
	size = match states.get(at) {
		Ok(Seen(seen)) => seen.kinds.len()
		_ => return Err(NoSite)
	}
	match item_at(ops, at) {
		GetIndex(site) if size == depth => Ok(site)
		SetIndex(site) if size == depth + 1 => Ok(site)
		Return => Err(NoSite)
		instruction =>
			match operand_count(instruction) {
				Takes(taken) if size >= taken and size - taken >= depth => {
					next = {
						states,
						landings,
						at: at + 1,
						depth,
						back,
						begun,
					}
					site_consumer(ops, next)
				}
				_ => Err(NoSite)
			}
	}
}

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

## The `if`s of a code whose test is a value `a` and then `&&` of reads on
## the allow-list (`free_operand`), and whose one statement steps an
## `Integer` local by 1: `a`, then before each read a `SkipIfFalsy` to the
## next jump or a `JumpIfFalse` past the step, the last `JumpIfFalse`, the
## `UpdateLocal` and its `Pop`. `a` is a boolean alone on the stack, made by
## reads with no effect (loads, literals, operators, items, `.length`), and
## no jump from elsewhere lands inside. Any other `if` keeps its branches.
## Each `JumpIfFalse(2)` reads back over its statement once.
branch_free_tests : Context, States -> List(BranchFree)
branch_free_tests = |context, states| {
	ops = context.code.ops
	var $landed = Dict.empty()
	for target in jump_targets(ops) {
		# Taken out before it grows (QUADRATIC.md's class B).
		earlier = $landed.get(target) ?? []
		$landed = $landed.insert(target, [])
		$landed = $landed.insert(target, earlier.append(target))
	}
	landed = $landed
	var $found = []
	var $at = 0
	count = ops.len()
	while $at + 2 < count {
		match (
			item_at(ops, $at),
			item_at(ops, $at + 1),
			item_at(ops, $at + 2),
		) {
			(
				JumpIfFalse(2),
				UpdateLocal({ slot, step }),
				Pop,
			) if step.delta == 1.0 or step.delta == -1.0 =>
				if slot_use(context, slot) == Plain and context.integer_slots.contains(slot) {
					made = branch_free_test(
						context,
						{
							states,
							landed,
							jump: $at,
							counter: slot,
						},
					)
					match made {
						Ok(test) => {
							$found = $found.append(test)
						}
						Err(NotFree) => {}
					}
				}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## The branch-free `if` whose `JumpIfFalse(2)` is at `jump`, read back from
## it, or `NotFree`.
branch_free_test : Context,
{
	states : States,
	landed : Dict(U64, List(U64)),
	jump : U64,
	counter : U64,
} -> Try(BranchFree, [NotFree])
branch_free_test = |context, { states, landed, jump, counter }| {
	ops = context.code.ops
	var $operands = []
	var $jumps = [jump]
	# Where the test's `SkipIfFalsy`s land: each on the next jump.
	var $own = []
	var $next = jump
	var $more = True
	while $more {
		match free_operand(context, { states, end: $next }) {
			Ok({ operand, start }) if start >= 1 =>
				match ops.get(start - 1) {
					# Read back, so each goes before those found.
					Ok(SkipIfFalsy(skip)) if start + skip == $next => {
						$operands = [operand].concat($operands)
						$jumps = $jumps.append(start - 1)
						$own = $own.append($next)
						$next = start - 1
					}
					# Or a test's own jump past the step.
					Ok(JumpIfFalse(skip)) if start + skip == jump + 3 => {
						$operands = [operand].concat($operands)
						$jumps = $jumps.append(start - 1)
						$next = start - 1
					}
					_ => {
						$more = False
					}
				}
			_ => {
				$more = False
			}
		}
	}
	first = $next
	last = jump + 2
	# `a` reads alone too: back from the first jump to the statement's start,
	# where the stack is empty, each instruction a read with no effect, and
	# no jump landing between.
	var $start = first
	var $reading = True
	while $reading and $start > 0 {
		empty = match states.get($start) {
			Ok(Seen(seen)) => seen.kinds.is_empty()
			_ => False
		}
		if empty {
			$reading = False
		} else {
			$start = $start - 1
			read_alone = match item_at(ops, $start) {
				LoadLocal(_) | PushNumber(_) | PushBoolean(_) | GetIndex(_) => True
				Binary(_, _) | Unary(_, _) | GetProperty("length", _) => True
				_ => False
			}
			landed_inside = $start + 1 < first and landed.get($start + 1).is_ok()
			if !read_alone or landed_inside {
				return Err(NotFree)
			}
		}
	}
	alone = match states.get(first) {
		Ok(Seen(seen)) => seen.kinds == [Boolean]
		_ => False
	}
	# Past the first, a place is landed on by the test's own jumps alone.
	own = Set.from_list($own)
	var $foreign = False
	for at in (first + 1)..<(last + 1) {
		expected = if own.contains(at) {
			1
		} else {
			0
		}
		if (landed.get(at) ?? []).len() != expected {
			$foreign = True
		}
	}
	if !alone or $foreign {
		return Err(NotFree)
	}
	Ok({
		first,
		last,
		jumps: $jumps,
		operands: $operands,
		counter,
		step_at: jump + 1,
		step: item_at(ops, jump + 1),
	})
}

## The read on the allow-list whose instructions end just before `end`, and
## the place it starts, or `NotFree`.
free_operand : Context,
{
	states : States,
	end : U64,
} -> Try({ operand : FreeOperand, start : U64 }, [NotFree])
free_operand = |context, { states, end }| {
	ops = context.code.ops
	at = |back| if end >= back {
		ops.get(end - back)
	} else {
		Err(OutOfBounds)
	}
	holds_at = |slot, place|
		match states.get(place) {
			Ok(Seen(seen)) => seen.holds.get(slot) ?? Unset
			_ => Unset
		}
	plain = |slot| slot_use(context, slot) == Plain
	integer = |slot| plain(slot) and context.integer_slots.contains(slot)
	leaf = |instruction|
		match instruction {
			Ok(LoadLocal(slot)) if integer(slot) => Ok(Slot(slot))
			Ok(PushNumber(x)) if is_safe_whole(x) =>
				match x.to_i64_try() {
					Ok(whole) => Ok(Whole(whole))
					Err(_) => Err(NotFree)
				}
			_ => Err(NotFree)
		}
	match (
		at(3),
		at(2),
		at(1),
	) {
		(
			Ok(LoadLocal(array)),
			Ok(LoadLocal(index)),
			Ok(GetIndex(site)),
		) if plain(array) and integer(index) =>
			if holds_at(array, end - 3) == HoldsArray(Arrays.booleans_mark) {
				Ok({ operand: Item({ array, index, site }), start: end - 3 })
			} else {
				Err(NotFree)
			}
		(
			left,
			right,
			Ok(Binary(operator, _)),
		) if is_comparison(operator) =>
			match (leaf(left), leaf(right)) {
				(Ok(one), Ok(other)) =>
					Ok({ operand: Compared({ left: one, right: other, operator }), start: end - 3 })
				_ => Err(NotFree)
			}
		(_, _, Ok(LoadLocal(slot))) if plain(slot) and holds_at(slot, end - 1) == HoldsBoolean =>
			Ok({ operand: Flag(slot), start: end - 1 })
		_ => Err(NotFree)
	}
}

## Where a branch-free test's item read outside its array loads from: byte
## 0, in the memory's first page, which every module has, and before the
## constants, which start at 8 (README.md, "Memory"). Nothing is written
## there, and what is read is and-ed with a test of 0.
free_scratch_address : I32
free_scratch_address = 0

## A branch-free `if`'s code, from its first jump, `a` on the stack, to its
## step's end: the test made an `i32` in `a`'s local, each read after `a`
## and-ed into it, and the counter stepped by it. An item's read outside its
## array still traps, with checked mode's message, where the test would have
## read it: when every read before it was true. An index outside the array
## loads from `free_scratch_address` instead, whatever room the array has,
## and the test is 0 then. The step's range trap is the step's, after it:
## the counter passes its range only where the step would have run.
branch_free_lowered : Context, { low : Low, test : BranchFree } -> Low
branch_free_lowered = |context, { low, test }| {
	ready = spill(low)
	tested = depth_local(ready, { depth: 0, kind: Boolean })
	inside = depth_local(ready, { depth: 1, kind: Boolean })
	and_in = [LocalGet(tested), I32And, LocalSet(tested)]
	leaf_code = |side|
		match side {
			Slot(slot) => LocalGet(slot)
			Whole(whole) => I64Const(whole)
		}
	var $out = ready.out
	rest = { ..ready, out: [] }
	for operand in test.operands {
		code = match operand {
			Flag(slot) => [LocalGet(slot)].concat(and_in)
			Compared({ left, right, operator }) => {
				compared = match operator {
					Less => I64LtS
					LessOrEqual => I64LeS
					Greater => I64GtS
					GreaterOrEqual => I64GeS
					StrictEqual => I64Eq
					_ => I64Ne
				}
				[leaf_code(left), leaf_code(right), compared].concat(and_in)
			}
			Item({ array, index, site }) => {
				bounds = [
					LocalGet(index),
					LocalGet(array),
					I32WrapI64,
					I64Load(Arrays.length_place),
					I64LtU,
					LocalSet(inside),
				]
				trapped = match traps_at(context, site).find_first(|each| each.kind == Indexed) {
					Ok(found) =>
						List.join([
							[
								LocalGet(tested),
								LocalGet(inside),
								I32Eqz,
								I32And,
								If(Empty),
							],
							trap_call_instructions(context, { low: rest, message: found.overflow }),
							[End],
						])
					Err(_) => []
				}
				List.join([
					bounds,
					trapped,
					[
						LocalGet(array),
						I32WrapI64,
						I32Load(Arrays.items_place),
						LocalGet(index),
						I32WrapI64,
						I32Add,
						I32Const(free_scratch_address),
						LocalGet(inside),
						Select,
					],
					Arrays.item_load_instructions(Arrays.booleans_mark),
					and_in,
				])
			}
		}
		$out = $out.concat(code)
	}
	stepped = match test.step {
		UpdateLocal({ step, .. }) if step.delta < 0.0 => I64Sub
		_ => I64Add
	}
	$out = $out.concat([
		LocalGet(test.counter),
		LocalGet(tested),
		I64ExtendI32U,
		stepped,
		LocalSet(test.counter),
	])
	done = { ..rest, stack_entries: [], out: $out }
	trap = trap_of(context, test.step)
	bounded = match trap {
		Ok(found) => found.scalar == Whole64 and context.bounded_steps.contains(test.step_at)
		Err(_) => False
	}
	if bounded {
		done
	} else {
		range_guarded(context, { low: done, trap, instruction: test.step })
	}
}

## Every place a jump of the code lands. Only the kinds that may jump ask
## Successors: a call of `Successors.of` for each instruction costs the dev build
## more than the scan it serves, here and in `invariant_products`, which
## asks for the same kinds.
jump_targets : List(Bytecode.Op) -> List(U64)
jump_targets = |ops|
	ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
		|(instruction, at)|
			match instruction {
				Jump(_)
				| Loop(_)
				| JumpIfFalse(_)
				| SkipIfFalsy(_)
				| SkipIfTruthy(_)
				| SkipIfDefined(_)
				| SkipIfNotUndefined(_)
				| JumpIfSame(_)
				| ShortIfNullish(_)
				| IterNext(_) =>
					Successors.jump_landing(Successors.of(instruction, at))
				_ => Err(NoJump)
			},
	)

## `jump_targets`' fast way past the kinds that land nowhere loses nothing:
## it gives what Successors gives over every kind of instruction, where each kind
## sits at a place of its own, and so does `invariant_products`' scan, which
## asks Successors for the same kinds.
expect {
	ops = InstructionSamples.sample_instructions
	slow = ops.map_with_index(|instruction, at| Successors.of(instruction, at))
	jump_targets(ops) == slow.keep_oks(Successors.jump_landing)
}

## The state the pass found at a place the structure reaches.
state_at : States, U64 -> State
state_at = |states, at| match item_at(states, at) {
	Seen(seen) => seen
	Unseen => crash "Lower.state_at: the structure reaches only places the pass reached"
}

## A run's start at a place: every value in its depth's local.
run_start : State, { layout : Layout, out : List(Wasm.Instruction) } -> Low
run_start = |state, { layout, out }| {
	stack = state.kinds.map(|kind| { kind, held: resting(kind) })
	{
		frame: layout.frame,
		texts: layout.texts,
		routines: layout.routines,
		integers: layout.integers,
		scalars: layout.scalars,
		stack_entries: stack,
		assigned: state.assigned,
		holds: state.holds,
		out,
	}
}

## Where a value of a kind rests between runs: in its local, or nowhere.
resting : Kind -> Held
resting = |kind| match kind {
	Number | Integer | Text | Boolean | Array(_) | Object(_) => InLocal
	_ => Virtual
}

## The kind a value of `kind` rests as between runs: an `Integer` as a
## number, its double's `f64` local, so each place's kinds are one.
resting_kind : Kind -> Kind
resting_kind = |kind| match kind {
	Integer => Number
	other => other
}

## A kind's name, for a refusal.
kind_said : Kind -> Str
kind_said = |kind| match kind {
	Number | Integer => "a number"
	Text => "a string"
	Boolean => "a boolean"
	Array(_) => "an array"
	ArrayPush => "an array's `push`"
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
}

## The local holding the value of a kind at a depth of the stack: past the
## frame's slots and the two scratch `f64`s, an `f64` and an `i32` a depth;
## a string's past the scratch `i64`, an `i64` a depth.
depth_local : Low, { depth : U64, kind : Kind } -> U64
depth_local = |low, { depth, kind }| match kind {
	Boolean => low.frame + 3 + 2 * depth
	Text | Array(_) | Object(_) => low.texts + 1 + depth
	Integer => low.integers + depth
	_ => low.frame + 2 + 2 * depth
}

## The code that reads the entry at a depth back from its local, or none
## for a kind with no wasm value.
read_instructions : Low, U64 -> List(Wasm.Instruction)
read_instructions = |low, depth| {
	entry = item_at(low.stack_entries, depth)
	match entry.held {
		Virtual => []
		_ => [LocalGet(depth_local(low, { depth, kind: entry.kind }))]
	}
}

## The run with every value on wasm's stack set into its depth's local, the
## top first. Its stack and code are taken out of the run before they grow,
## and the run read without them: a run still holding its code while a var
## grows the same list copies the whole list at the first append
## (QUADRATIC.md, entry 14). `kind_converted` and `operands` do the same.
spill : Low -> Low
spill = |given| {
	var $stack = given.stack_entries
	var $out = given.out
	low = { ..given, stack_entries: [], out: [] }
	count = $stack.len()
	for back in 0..<count {
		depth = count - 1 - back
		entry = item_at($stack, depth)
		match entry.held {
			OnStack => {
				$out = $out.append(LocalSet(depth_local(low, { depth, kind: entry.kind })))
				$stack = item_set(
					$stack,
					{ index: depth, replacement: { kind: entry.kind, held: InLocal } },
				)
			}
			_ => {}
		}
	}
	{ ..low, stack_entries: $stack, out: $out }
}

## The run with every value set into its depth's local as `spill` sets it,
## and each `Integer` then made a number, as every run's start reads it
## (`run_start`): before a control, whose way on may be met by another.
settled_run : Low -> Low
settled_run = |low| {
	var $low = spill(low)
	for depth in 0..<$low.stack_entries.len() {
		$low = number_at($low, depth)
	}
	$low
}

## The run with the `Integer` at a depth made a number (exactly: js-x86's
## `Integer`s are within 2^53, `kind_converted`). Any other kind is left.
number_at : Low, U64 -> Low
number_at = |low, depth| kind_converted(low, { depth, from: Integer, to: Number })

## The run with the number on top made an `Integer` (`integer_at`).
integer_top : Low -> Low
integer_top = |low| integer_at(low, low.stack_entries.len() - 1)

## The run with the number at a depth made an `Integer`, where js-x86's
## facts prove it one, so `i64.trunc_f64_s` is exact and never traps
## (`kind_converted`). Any other kind is left.
integer_at : Low, U64 -> Low
integer_at = |low, depth| kind_converted(low, { depth, from: Number, to: Integer })

## The run with the value at a depth, of kind `from`, made one of `to`, a
## number and an `Integer` either way. In its local, it goes from its depth's
## local of the one kind to the other's. On wasm's stack, the values over it
## are set into their locals first, so it is the top, and it is converted
## there; a literal is made the other kind's literal.
kind_converted : Low,
{
	depth : U64,
	from : Kind,
	to : Kind,
} -> Low
kind_converted = |low, { depth, from, to }| {
	entry = item_at(low.stack_entries, depth)
	if entry.kind != from {
		return low
	}
	conversion = if to == Integer {
		I64TruncF64S
	} else {
		F64ConvertI64S
	}
	match entry.held {
		InLocal => {
			code = [
				LocalGet(depth_local(low, { depth, kind: from })),
				conversion,
				LocalSet(depth_local(low, { depth, kind: to })),
			]
			stack = item_set(
				low.stack_entries,
				{ index: depth, replacement: { kind: to, held: InLocal } },
			)
			{
				..low,
				stack_entries: stack,
				out: low.out.concat(code),
			}
		}
		OnStack => {
			var $stack = low.stack_entries
			var $out = low.out
			rest = { ..low, stack_entries: [], out: [] }
			count = $stack.len()
			for back in 0..<(count - 1 - depth) {
				above = count - 1 - back
				over = item_at($stack, above)
				if over.held == OnStack {
					$out = $out.append(
						LocalSet(depth_local(rest, { depth: above, kind: over.kind })),
					)
					$stack = item_set(
						$stack,
						{ index: above, replacement: { ..over, held: InLocal } },
					)
				}
			}
			converted = match ($out.last(), to) {
				(Ok(F64Const(x)), Integer) =>
					match x.to_i64_try() {
						Ok(whole) if whole.to_f64() == x =>
							$out.drop_last(1).append(I64Const(whole))
						_ => $out.append(conversion)
					}
				(Ok(I64Const(whole)), Number) => $out.drop_last(1).append(F64Const(whole.to_f64()))
				_ => $out.append(conversion)
			}
			stack = item_set($stack, { index: depth, replacement: { kind: to, held: OnStack } })
			{ ..rest, stack_entries: stack, out: converted }
		}
		Virtual => low
	}
}

## The top `count` values' kinds, bottom first, taken off the stack with
## their values on wasm's stack in that picks.
operands : Low, U64 -> { low : Low, kinds : List(Kind) }
operands = |low, count| {
	size = low.stack_entries.len()
	if count > size {
		crash "Lower.operands: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = low.stack_entries.drop_first(base)
	# The values on wasm's stack stay there when none in a local is under
	# one of them: those in locals are read on top of them.
	# While loops, not `for`s, whose every step cost the dev build a thousand
	# instructions and more, at every instruction's operands.
	var $local = False
	var $ordered = True
	var $at = base
	while $at < size {
		match item_at(low.stack_entries, $at).held {
			InLocal => {
				$local = True
			}
			OnStack if $local => {
				$ordered = False
			}
			_ => {}
		}
		$at = $at + 1
	}
	ready = if $ordered {
		low
	} else {
		spill(low)
	}
	var $out = ready.out
	rest = { ..ready, out: [] }
	var $i = 0
	while $i < count {
		if item_at(rest.stack_entries, base + $i).held == InLocal {
			$out = $out.concat(read_instructions(rest, base + $i))
		}
		$i = $i + 1
	}
	kinds = top.map(|entry| entry.kind)
	{
		low: {
			..rest,
			stack_entries: rest.stack_entries.take_first(base),
			out: $out,
		},
		kinds,
	}
}

## The run with a value of `kind` push, its code `code`.
push : Low, { kind : Kind, instructions : List(Wasm.Instruction) } -> Low
push = |low, { kind, instructions }| {
	held = match resting(kind) {
		Virtual => Virtual
		_ => OnStack
	}
	{
		..low,
		stack_entries: low.stack_entries.append({ kind, held }),
		out: low.out.concat(instructions),
	}
}

## The top `count` values replaced by those `picks` picks of them, by their
## places from the lowest: `Duplicate` and its kin, through the locals.
shuffle : Low, { count : U64, picks : List(U64) } -> Low
shuffle = |low, { count, picks }| {
	ready = spill(low)
	size = ready.stack_entries.len()
	if count > size {
		crash "Lower.shuffle: an instruction takes no more values than the stack holds"
	}
	base = size - count
	top = ready.stack_entries.drop_first(base)
	var $out = ready.out
	rest = { ..ready, out: [] }
	for i in picks {
		$out = $out.concat(read_instructions(rest, base + i))
	}
	made = picks.map(|i| item_at(top, i))
	for back in 0..<made.len() {
		place = made.len() - 1 - back
		entry = item_at(made, place)
		if entry.held != Virtual {
			$out = $out.append(
				LocalSet(depth_local(rest, { depth: base + place, kind: entry.kind })),
			)
		}
	}
	{
		..rest,
		stack_entries: rest.stack_entries.take_first(base).concat(made),
		out: $out,
	}
}

## The run with a slot marked assigned or not.
with_assigned : Low, { slot : U64, assigned : Bool } -> Low
with_assigned = |low, { slot, assigned }|
	if slot < low.assigned.len() {
		{ ..low, assigned: item_set(low.assigned, { index: slot, replacement: assigned }) }
	} else {
		low
	}

## The run with what a slot holds set.
with_held : Low, { slot : U64, held : Holds } -> Low
with_held = |low, { slot, held }|
	if slot < low.holds.len() {
		{ ..low, holds: item_set(low.holds, { index: slot, replacement: held }) }
	} else {
		low
	}

## What a slot of the run holds.
held_by : Low, U64 -> Holds
held_by = |low, slot| low.holds.get(slot) ?? Unset

## How the code uses a slot.
slot_use : Context, U64 -> SlotUse
slot_use = |context, slot| context.slots.get(slot) ?? Plain

## Whether a slot of the run is certainly assigned.
is_assigned : Low, U64 -> Bool
is_assigned = |low, slot| low.assigned.get(slot) ?? False

## A read of a slot: a plain variable's value, a top-level constant's, or
## the function a box holds.
slot_read : Context, { low : Low, slot : U64 } -> Try(Low, Str)
slot_read = |context, { low, slot }| match slot_use(context, slot) {
	Plain => plain_read(context, { low, slot })
	Constant(_) if context.is_main => plain_read(context, { low, slot })
	Constant(held) => {
		constant = top_constant(context, held)
		code = match constant.read_as {
			Literal(x) => [F64Const(x)]
			Global(index) => [GlobalGet(index)]
		}
		Ok(push(low, { kind: constant.kind, instructions: code }))
	}
	Known(made) => Ok(push(low, { kind: Function(made), instructions: [] }))
	Table(name) => Ok(push(low, { kind: ClassTable(name), instructions: [] }))
	Captured => Err("a variable a closure captures")
}

## A plain variable's value, where it is certainly assigned: an `Integer`
## from an integer local (`integer_locals`).
plain_read : Context, { low : Low, slot : U64 } -> Try(Low, Str)
plain_read = |context, { low, slot }|
	if is_assigned(low, slot) {
		kind = match held_by(low, slot) {
			HoldsText => Text
			HoldsBoolean => Boolean
			HoldsArray(items) => Array(items)
			HoldsObject(shape) => Object(shape)
			HoldsScalar(replaced) => {
				return Ok(push(low, { kind: Scalar(replaced), instructions: [] }))
			}
			_ if context.integer_slots.contains(slot) => Integer
			_ => Number
		}
		Ok(push(low, { kind, instructions: [LocalGet(slot)] }))
	} else {
		Err("a variable read where it may not be assigned yet")
	}

## The top-level constant the program's own code keeps in `slot`.
top_constant : Context, U64 -> TopConstant
top_constant = |context, slot|
	context.top_constants.get(slot)
		?? crash "Lower.top_constant: a constant's slot is one of top_constants"

## How a code uses a slot it writes: a top-level constant is a plain
## variable in the program's own code, which sets it, and refused as a
## closure's in a function, which may not.
written_use : Context, U64 -> SlotUse
written_use = |context, slot| match slot_use(context, slot) {
	Constant(_) if context.is_main => Plain
	Constant(_) => Captured
	other => other
}

## A write of the top value to a slot, kept on the stack when `keep`; a
## top-level constant's value is set in its global too.
slot_written : Context,
{
	low : Low,
	slot : U64,
	keep : Bool,
} -> Try(Low, Str)
slot_written = |context, { low, slot, keep }| {
	written = variable_written(context, { low, slot, keep })?
	match slot_use(context, slot) {
		Constant(held) if context.is_main =>
			match top_constant(context, held).read_as {
				Global(index) => Ok({
					..written,
					out: written.out.concat([LocalGet(slot), GlobalSet(index)]),
				})
				Literal(_) => Ok(written)
			}
		_ => Ok(written)
	}
}

## A write of the top value to a variable's slot, kept on the stack when
## `keep`.
variable_written : Context,
{
	low : Low,
	slot : U64,
	keep : Bool,
} -> Try(Low, Str)
variable_written = |context, { low, slot, keep }| {
	# An integer local takes an `Integer` (a number the facts prove one there
	# made one); any other local a number.
	given = if low.stack_entries.is_empty() {
		low
	} else if context.integer_slots.contains(slot) {
		integer_top(low)
	} else {
		number_at(low, low.stack_entries.len() - 1)
	}
	taken = operands(given, 1)
	kind = taken.kinds.first() ?? Undefined
	match (written_use(context, slot), kind) {
		# A scalar replaced object has no wasm value: the slot only names it.
		(Plain, Scalar(replaced)) => {
			had = held_by(taken.low, slot)
			if had != Unset and had != HoldsScalar(replaced) {
				return Err(mixed_said(had, HoldsScalar(replaced)))
			}
			written = if keep {
				push(taken.low, { kind, instructions: [] })
			} else {
				taken.low
			}
			assigned = with_assigned(written, { slot, assigned: True })
			Ok(with_held(assigned, { slot, held: HoldsScalar(replaced) }))
		}
		(Plain, value) if is_value(value) => {
			held = match holds_of(kind) {
				Holding(found) => found
				NotHeld => crash "Lower.slot_written: a value of these kinds is held"
			}
			had = held_by(taken.low, slot)
			if had != Unset and had != held {
				return Err(mixed_said(had, held))
			}
			written = if keep {
				push(taken.low, { kind, instructions: [LocalTee(slot)] })
			} else {
				{ ..taken.low, out: taken.low.out.append(LocalSet(slot)) }
			}
			assigned = with_assigned(written, { slot, assigned: True })
			Ok(with_held(assigned, { slot, held }))
		}
		(Plain, Function(_)) => Err("a function used as a value")
		(Plain, other) => Err("a variable holding ${kind_said(other)}")
		(Known(made), Function(written)) if made == written and !keep =>
			Ok(with_assigned(taken.low, { slot, assigned: True }))
		(Known(_), _) => Err("a function declaration's name assigned")
		(Table(name), ClassTable(made)) if name == made and !keep =>
			Ok(with_assigned(taken.low, { slot, assigned: True }))
		(Table(_), _) => Err("a class's table assigned")
		(Constant(_), _) | (Captured, _) => Err("a variable a closure captures")
	}
}

## A plain variable a `++`, `--` or `+=` changes, or why it can't be.
changed_slot : Context, { low : Low, slot : U64 } -> Try(U64, Str)
changed_slot = |context, { low, slot }| match written_use(context, slot) {
	Plain =>
		if is_assigned(low, slot) {
			Ok(slot)
		} else {
			Err("a variable updated where it may not be assigned yet")
		}
	Known(_) => Err("a function declaration's name updated")
	Table(_) => Err("a class's table updated")
	Constant(_) | Captured => Err("a variable a closure captures")
}

## `++` or `--` of a plain variable, the value it answers left.
update_slot : Context,
{
	low : Low,
	slot : U64,
	step : Bytecode.Update,
} -> Try(Low, Str)
update_slot = |context, { low, slot, step }| {
	changed = changed_slot(context, { low, slot })?
	match held_by(low, changed) {
		HoldsText => return Err("`++` or `--` of a string")
		HoldsBoolean => return Err("`++` or `--` of a boolean")
		HoldsArray(_) => return Err("`++` or `--` of an array")
		HoldsObject(_) | HoldsScalar(_) => return Err("`++` or `--` of an object")
		_ => {}
	}
	if context.integer_slots.contains(changed) {
		# The facts keep an `Integer` in the slot, stepped or not.
		delta = I64Const(step.delta.to_i64_try() ?? crash "Lower.update_slot: a step of 1 or -1")
		stepped = match step.fixity {
			Postfix => [
				LocalGet(changed),
				LocalGet(changed),
				delta,
				I64Add,
				LocalSet(changed),
			]
			Prefix => [
				LocalGet(changed),
				delta,
				I64Add,
				LocalTee(changed),
			]
		}
		return Ok(push(low, { kind: Integer, instructions: stepped }))
	}
	code = match step.fixity {
		Postfix => [
			LocalGet(changed),
			LocalGet(changed),
			F64Const(step.delta),
			F64Add,
			LocalSet(changed),
		]
		Prefix => [
			LocalGet(changed),
			F64Const(step.delta),
			F64Add,
			LocalTee(changed),
		]
	}
	Ok(push(low, { kind: Number, instructions: code }))
}

## `+=` of a plain variable: the sum set and left. A double's `+` is
## commutative, so the variable's value can go second; a string's is not,
## so the value added waits in the scratch `i64` (a number made its string
## first) while the variable's goes under it.
slot_sum : Context, { low : Low, slot : U64 } -> Try(Low, Str)
slot_sum = |context, { low, slot }| {
	changed = changed_slot(context, { low, slot })?
	size = low.stack_entries.len()
	if context.integer_slots.contains(changed) {
		# The facts keep an `Integer` in the slot, so the sum is one.
		summed = operands(integer_top(low), 1)
		if summed.kinds == [Integer] {
			code = [LocalGet(changed), I64Add, LocalTee(changed)]
			return Ok(push(summed.low, { kind: Integer, instructions: code }))
		}
	}
	taken = operands(number_at(low, size - 1), 1)
	operand = taken.kinds.first() ?? Undefined
	concat = [
		LocalSet(low.texts),
		LocalGet(changed),
		LocalGet(low.texts),
		Call(low.routines + Strings.concat_routine),
		LocalTee(changed),
	]
	match (held_by(low, changed), operand) {
		(HoldsText, Text) => Ok(push(taken.low, { kind: Text, instructions: concat }))
		(HoldsText, Number) => {
			code = [
				LocalGet(changed),
				I64Const(0),
				Call(low.routines + Strings.number_joined_routine),
				LocalTee(changed),
			]
			Ok(push(taken.low, { kind: Text, instructions: code }))
		}
		(HoldsText, other) => Err("`+=` of ${kind_said(other)} to a string")
		(HoldsBoolean, _) => Err("`+=` to a boolean")
		(HoldsArray(_), _) => Err("`+=` to an array")
		(HoldsObject(_), _) | (HoldsScalar(_), _) => Err("`+=` to an object")
		(_, Text) => Err(mixed_slot)
		(_, Number) => Ok(
			push(
				taken.low,
				{ kind: Number, instructions: [LocalGet(changed), F64Add, LocalTee(changed)] },
			),
		)
		(_, other) => Err("`+=` of ${kind_said(other)}")
	}
}

## The code that leaves 1 when the number on top is truthy (neither 0, -0
## nor NaN), through the first scratch local.
truthy_instructions : U64 -> List(Wasm.Instruction)
truthy_instructions = |frame| [
	LocalTee(frame),
	F64Const(0.0),
	F64Ne,
	LocalGet(frame),
	LocalGet(frame),
	F64Eq,
	I32And,
]

## The code that turns the value on top into an `i32`, 1 when it is truthy,
## or 1 when it is falsy with `falsy`.
test_instructions : U64, { kind : Kind, falsy : Bool } -> Try(List(Wasm.Instruction), Str)
test_instructions = |frame, { kind, falsy }| {
	truthy = match kind {
		Number => truthy_instructions(frame)
		# A string is truthy when its length word isn't 0.
		Text => [
			I32WrapI64,
			I32Load({ align: 2, offset: 0 }),
			I32Const(0),
			I32Ne,
		]
		Boolean => []
		# An array and an object are always truthy.
		Array(_) | Object(_) => [Drop, I32Const(1)]
		other => return Err("a test of ${kind_said(other)}")
	}
	if falsy {
		Ok(truthy.append(I32Eqz))
	} else {
		Ok(truthy)
	}
}

## The code that leaves 1 when the double in `local` is an integer no
## larger than 2^53 (so never NaN or infinite).
whole_instructions : U64 -> List(Wasm.Instruction)
whole_instructions = |local| [
	LocalGet(local),
	F64Trunc,
	LocalGet(local),
	F64Eq,
	LocalGet(local),
	F64Abs,
	F64Const(exact_limit),
	F64Le,
	I32And,
]

## JavaScript's `%` of the two numbers on top. When both are integers no
## larger than 2^53 and the divisor isn't 0, it is i64's `rem_s`, exact; the
## result takes the dividend's sign, so a zero is -0 after a negative one,
## as in JavaScript. Any other pair goes to the runtime's `remainder`
## (wasm/roc/Remainder.roc), function `remainder`.
remainder_instructions : U64, U64 -> List(Wasm.Instruction)
remainder_instructions = |frame, remainder| {
	dividend = frame
	divisor = frame + 1
	tested = [LocalSet(divisor), LocalSet(dividend)]
		.concat(whole_instructions(dividend))
		.concat(whole_instructions(divisor))
		.concat([
			I32And,
			LocalGet(divisor),
			F64Const(0.0),
			F64Ne,
			I32And,
			If(Value(F64)),
		])
	exact = [
		LocalGet(dividend),
		I64TruncF64S,
		LocalGet(divisor),
		I64TruncF64S,
		I64RemS,
		F64ConvertI64S,
		LocalGet(dividend),
		F64Copysign,
	]
	tested.concat(exact).concat([
		Else,
		LocalGet(dividend),
		LocalGet(divisor),
		Call(remainder),
		End,
	])
}

## JavaScript's `%` of two `Integer`s, each read by its code: both are whole
## and within 2^53 already, so `remainder_instructions`' tests come to the
## divisor's alone. A divisor that isn't 0 is i64's `rem_s` (never a trap:
## -1 can't meet -2^63 here), its zero after a negative dividend -0, as the
## double's path makes it; a 0 divisor goes to the runtime's `remainder`, NaN.
integer_remainder_instructions :
	{
		dividend_instructions : List(Wasm.Instruction),
		divisor_instructions : List(Wasm.Instruction),
		remainder : U64,
	} -> List(Wasm.Instruction)
integer_remainder_instructions = |remainder_operands| {
	{ dividend_instructions, divisor_instructions, remainder } = remainder_operands
	List.join([
		divisor_instructions,
		[I64Eqz, If(Value(F64))],
		dividend_instructions,
		[F64ConvertI64S],
		divisor_instructions,
		[F64ConvertI64S, Call(remainder), Else],
		dividend_instructions,
		divisor_instructions,
		[I64RemS, F64ConvertI64S],
		dividend_instructions,
		[F64ConvertI64S, F64Copysign, End],

	])
}

## The product of two `Integer`s within 2^53, each read by its code, as an
## `Integer` that is exact wherever it is within 2^53, never wrapped:
## `i64.mul` when both are at most 2^26 in size (x + 2^26 below 2^27
## unsigned, one test for the two by their `or`), so the product is at most
## 2^52; else the doubles' product, exact within 2^53 and past it at least
## 2^53 in size, made an `Integer` by the saturating truncation, still past
## 2^53, so the range trap after it (`range_guarded`) fires as the double's
## would. kava's checked mode traps the same products.
checked_product_instructions :
	{
		left_instructions : List(Wasm.Instruction),
		right_instructions : List(Wasm.Instruction),
	} -> List(Wasm.Instruction)
checked_product_instructions = |{ left_instructions, right_instructions }| List.join([
	left_instructions,
	[I64Const(product_half_limit), I64Add],
	right_instructions,
	[
		I64Const(product_half_limit),
		I64Add,
		I64Or,
		I64Const(2 * product_half_limit),
		I64LtU,
		If(Value(I64)),
	],
	left_instructions,
	right_instructions,
	[I64Mul, Else],
	left_instructions,
	[F64ConvertI64S],
	right_instructions,
	[F64ConvertI64S, F64Mul, I64TruncSatF64S, End],
])

## The product's test reads each operand twice and keeps both ways: i64's
## product under the test, the doubles' saturated one past it.
expect {
	code = checked_product_instructions(
		{ left_instructions: [LocalGet(1)], right_instructions: [LocalGet(2)] },
	)
	reads = code.keep_if(
		|each|
			match each {
				LocalGet(_) => True
				_ => False
			},
	)
	ways = code.keep_if(
		|each|
			match each {
				I64Mul | I64TruncSatF64S | I64LtU => True
				_ => False
			},
	)
	reads.len() == 6 and ways.len() == 3
}

## A remainder by a divisor that may be 0 calls the runtime's routine on
## that way alone, and copies the dividend's sign onto i64's `rem_s`.
expect {
	code = integer_remainder_instructions({
		dividend_instructions: [LocalGet(1)],
		divisor_instructions: [LocalGet(2)],
		remainder: 9,
	})
	found = code.keep_if(
		|each|
			match each {
				Call(9) | I64RemS | F64Copysign => True
				_ => False
			},
	)
	found.len() == 3
}

## 2^26: two `Integer`s no larger make a product of at most 2^52.
product_half_limit : I64
product_half_limit = 67108864

## An operator as the program writes it, for a refusal.
operator_said : Ast.BinaryOperator -> Str
operator_said = |operator| match operator {
	Add => "+"
	Subtract => "-"
	Multiply => "*"
	Divide => "/"
	Remainder => "%"
	Power => "**"
	StrictEqual => "==="
	StrictNotEqual => "!=="
	Less => "<"
	LessOrEqual => "<="
	Greater => ">"
	GreaterOrEqual => ">="
	BitAnd => "&"
	BitOr => "|"
	BitExclusiveOr => "^"
	ShiftLeft => "<<"
	ShiftRight => ">>"
	ShiftRightUnsigned => ">>>"
}

## Whether an operator of two `Integer`s is `i64`'s (`binary_lowered`). A
## `*` has two `Integer`s only where its product is kept one
## (`integer_product`).
exact_in_integers : Ast.BinaryOperator -> Bool
exact_in_integers = |operator| match operator {
	Add | Subtract | Multiply => True
	Less | LessOrEqual | Greater | GreaterOrEqual => True
	StrictEqual | StrictNotEqual => True
	_ => False
}

## A bitwise operator's `i32` instruction and the widening of its answer
## back to an `Integer` (`>>>`'s is unsigned).
integer_bitwise : Ast.BinaryOperator -> Try((Wasm.Instruction, Wasm.Instruction), [NotBitwise])
integer_bitwise = |operator| match operator {
	BitAnd => Ok((I32And, I64ExtendI32S))
	BitOr => Ok((I32Or, I64ExtendI32S))
	BitExclusiveOr => Ok((I32Xor, I64ExtendI32S))
	ShiftLeft => Ok((I32Shl, I64ExtendI32S))
	ShiftRight => Ok((I32ShrS, I64ExtendI32S))
	ShiftRightUnsigned => Ok((I32ShrU, I64ExtendI32U))
	_ => Err(NotBitwise)
}

## A binary operator of the two values on top. Of two `Integer`s, `+`, `-`
## and the comparisons are `i64`'s, exact within 2^53, the answer's range
## trapped (`range_guarded`), and the bitwise operators `i32`'s. A `*` is
## `i64`'s where its product is kept an `Integer` (`integer_product`).
## Otherwise `*` and `%` are a double's (their operands are made numbers,
## `instruction_lowered`), which keeps JavaScript's -0;
## a double's product of two integers is exact up to 2^53, and past it the
## range trap fires as it must. Any other pair is numbers.
binary_lowered : Low, { operator : Ast.BinaryOperator, checked : Bool } -> Try(Low, Str)
binary_lowered = |given, { operator, checked }| {
	# Read before `operands` takes the run, so the run is its alone
	# (QUADRATIC.md, entry 15).
	frame = given.frame
	texts = given.texts
	routines = given.routines
	size = given.stack_entries.len()
	both = given.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
	if both and checked {
		ready = spill(given)
		code = checked_product_instructions({
			left_instructions: read_instructions(ready, size - 2),
			right_instructions: read_instructions(ready, size - 1),
		})
		rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
		return Ok(push(rest, { kind: Integer, instructions: code }))
	}
	if both and operator == Remainder {
		ready = spill(given)
		code = integer_remainder_instructions({
			dividend_instructions: read_instructions(ready, size - 2),
			divisor_instructions: read_instructions(ready, size - 1),
			remainder: printing_routine(routines, Printing.remainder_routine),
		})
		rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
		return Ok(push(rest, { kind: Number, instructions: code }))
	}
	if both and exact_in_integers(operator) {
		taken = operands(given, 2)
		(kind, code) = match operator {
			Add => (Integer, I64Add)
			Subtract => (Integer, I64Sub)
			Multiply => (Integer, I64Mul)
			Less => (Boolean, I64LtS)
			LessOrEqual => (Boolean, I64LeS)
			Greater => (Boolean, I64GtS)
			GreaterOrEqual => (Boolean, I64GeS)
			StrictEqual => (Boolean, I64Eq)
			_ => (Boolean, I64Ne)
		}
		return Ok(push(taken.low, { kind, instructions: [code] }))
	}
	if both {
		match integer_bitwise(operator) {
			Ok((code, widened)) => {
				taken = operands(given, 2)
				# kava's bitwise operators take `i32`s alone, so each `Integer`
				# wraps to its `i32` exactly; the right one waits in the scratch
				# `i64` while the left is wrapped.
				wrapped = [
					LocalSet(texts),
					I32WrapI64,
					LocalGet(texts),
					I32WrapI64,
					code,
					widened,
				]
				return Ok(push(taken.low, { kind: Integer, instructions: wrapped }))
			}
			Err(NotBitwise) => {}
		}
	}
	low = number_at(number_at(given, size - 2), size - 1)
	taken = operands(low, 2)
	(left, right) = match taken.kinds {
		[first_kind, second_kind] => (first_kind, second_kind)
		_ => crash "Lower.binary_lowered: two operands"
	}
	said = operator_said(operator)
	numbers = |code, kind|
		match (left, right) {
			(Number, Number) => Ok(push(taken.low, { kind, instructions: code }))
			(Number, other) | (other, _) => Err("`${said}` of ${kind_said(other)}")
		}
	concat = Call(routines + Strings.concat_routine)
	joined = Call(routines + Strings.number_joined_routine)
	match operator {
		Add =>
			match (left, right) {
				(Text, Text) => Ok(push(taken.low, { kind: Text, instructions: [concat] }))
				(Text, Number) => {
					# `number_joined(x, a, 0)`: the number waits in the scratch
					# `f64`, the string in the scratch `i64`.
					code = [
						LocalSet(taken.low.frame),
						LocalSet(texts),
						LocalGet(taken.low.frame),
						LocalGet(texts),
						I64Const(0),
						joined,
					]
					Ok(push(taken.low, { kind: Text, instructions: code }))
				}
				(Number, Text) => {
					# `number_joined(x, 0, b)`: the string waits in the scratch
					# `i64`.
					code = [
						LocalSet(texts),
						I64Const(0),
						LocalGet(texts),
						joined,
					]
					Ok(push(taken.low, { kind: Text, instructions: code }))
				}
				_ => numbers([F64Add], Number)
			}
		Subtract => numbers([F64Sub], Number)
		Multiply => numbers([F64Mul], Number)
		Divide => numbers([F64Div], Number)
		Remainder => numbers(
			remainder_instructions(frame, printing_routine(routines, Printing.remainder_routine)),
			Number,
		)
		Less => ordering_lowered(
			{ low: taken.low, left, right, said },
			{ number: F64Lt, sign: (0, I32LtS) },
		)
		LessOrEqual => ordering_lowered(
			{ low: taken.low, left, right, said },
			{ number: F64Le, sign: (1, I32LtS) },
		)
		Greater => ordering_lowered(
			{ low: taken.low, left, right, said },
			{ number: F64Gt, sign: (0, I32GtS) },
		)
		GreaterOrEqual => ordering_lowered(
			{ low: taken.low, left, right, said },
			{ number: F64Ge, sign: (-1, I32GtS) },
		)
		StrictEqual | StrictNotEqual => {
			same = operator == StrictEqual
			equal = Call(routines + Strings.equal_routine)
			compared = match (left, right) {
				(Number, Number) => if same {
					[F64Eq]
				} else {
					[F64Ne]
				}
				(Boolean, Boolean) => if same {
					[I32Eq]
				} else {
					[I32Ne]
				}
				(Text, Text) => if same {
					[equal]
				} else {
					[equal, I32Eqz]
				}
				# Two arrays or two objects are the same when they are one.
				(Array(_), Array(_)) | (Object(_), Object(_)) => if same {
					[I64Eq]
				} else {
					[I64Ne]
				}
				# Two values of different kinds are never the same.
				_ if is_value(left) and is_value(right) => if same {
					[Drop, Drop, I32Const(0)]
				} else {
					[Drop, Drop, I32Const(1)]
				}
				_ => return Err("`${said}` of ${kind_said(left)} and ${kind_said(right)}")
			}
			Ok(push(taken.low, { kind: Boolean, instructions: compared }))
		}
		Power => Err("`**`")
		BitAnd => numbers(
			bitwise_instructions(frame, { operator: I32And, unsigned: False }),
			Number,
		)
		BitOr => numbers(bitwise_instructions(frame, { operator: I32Or, unsigned: False }), Number)
		BitExclusiveOr => numbers(
			bitwise_instructions(frame, { operator: I32Xor, unsigned: False }),
			Number,
		)
		ShiftLeft => numbers(
			bitwise_instructions(frame, { operator: I32Shl, unsigned: False }),
			Number,
		)
		ShiftRight => numbers(
			bitwise_instructions(frame, { operator: I32ShrS, unsigned: False }),
			Number,
		)
		ShiftRightUnsigned => numbers(
			bitwise_instructions(frame, { operator: I32ShrU, unsigned: True }),
			Number,
		)
	}
}

## ToInt32 of the `f64` in the local `place`, as an `i32`: the number less
## its whole multiples of 2^32 (each step exact in doubles: the scalings are
## by powers of two, and what is left is below 2^32 in size), then i64's
## saturating truncation, wrapped. A NaN, an infinity (whose remainder is
## NaN) and -0 come to 0, a fraction is truncated toward 0, as JavaScript's
## ToInt32 has them; ToUint32 is the same bits.
integer_instructions : U64 -> List(Wasm.Instruction)
integer_instructions = |place| [
	LocalGet(place),
	LocalGet(place),
	F64Const(1.0 / 4294967296.0),
	F64Mul,
	F64Trunc,
	F64Const(4294967296.0),
	F64Mul,
	F64Sub,
	I64TruncSatF64S,
	I32WrapI64,
]

## A bitwise operator of the two numbers on top, by the scratch `f64`s at
## `frame`: each made ToInt32's, `operator` of the two `i32`s (a shift's
## count is taken modulo 32 by wasm, as JavaScript takes it), and the result
## a number again, read unsigned for `>>>`.
bitwise_instructions :
	U64, { operator : Wasm.Instruction, unsigned : Bool } -> List(Wasm.Instruction)
bitwise_instructions = |frame, { operator, unsigned }| {
	converted = if unsigned {
		F64ConvertI32U
	} else {
		F64ConvertI32S
	}
	List.join([
		[LocalSet(frame + 1), LocalSet(frame)],
		integer_instructions(frame),
		integer_instructions(frame + 1),
		[operator, converted],
	])
}

## An ordering, `<` and its kin, of the two values taken: two numbers by
## the `f64` comparison, two strings by the runtime's `compare`, its -1, 0
## or 1 held to a bound by `sign` (`<` is `compare(a, b) < 0`).
ordering_lowered : {
	low : Low,
	left : Kind,
	right : Kind,
	said : Str,
},
{ number : Wasm.Instruction, sign : (I32, Wasm.Instruction) } -> Try(Low, Str)
ordering_lowered = |{ low, left, right, said }, { number, sign }| {
	(bound, test) = sign
	code = match (left, right) {
		(Number, Number) => [number]
		(Text, Text) => [
			Call(low.routines + Strings.compare_routine),
			I32Const(bound),
			test,
		]
		(Number, other) | (other, _) => return Err("`${said}` of ${kind_said(other)}")
	}
	Ok(push(low, { kind: Boolean, instructions: code }))
}

## A template literal's substitution and the piece after it: the value on
## top made a string (a number by the runtime's `number_text`, a boolean
## `true` or `false`) and added to the string under it, then the piece.
template_part : Context, { low : Low, piece : Str } -> Try(Low, Str)
template_part = |context, { low, piece }| {
	routines = low.routines
	taken = operands(low, 2)
	# The piece, or 0 for none, as `concat3` and `number_joined` take it.
	after = if piece == "" {
		I64Const(0)
	} else {
		I64Const(text_bits(context, piece))
	}
	joined = |substitution| {
		if piece == "" {
			substitution.append(Call(routines + Strings.concat_routine))
		} else {
			substitution.concat([after, Call(routines + Strings.concat3_routine)])
		}
	}
	made = match taken.kinds {
		[Text, Text] => joined([])
		[Text, Number] => [
			LocalSet(taken.low.frame),
			LocalSet(taken.low.texts),
			LocalGet(taken.low.frame),
			LocalGet(taken.low.texts),
			after,
			Call(routines + Strings.number_joined_routine),
		]
		[Text, Boolean] =>
			joined([
				If(Value(I64)),
				I64Const(text_bits(context, "true")),
				Else,
				I64Const(text_bits(context, "false")),
				End,
			])
		[Text, other] => return Err("a template literal's substitution of ${kind_said(other)}")
		_ => crash "Lower.template_part: a template's string under its substitution"
	}
	Ok(push(taken.low, { kind: Text, instructions: made }))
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
text_address = |context, text|
	context.constants.get(text)
		?? crash "Lower.text_address: every text pushed and every key written is a constant"

## The traps kava found at a place, in kava's order.
traps_at : Context, Ast.Where -> List(LoweringBasics.Trap)
traps_at = |context, place| context.traps.get(place) ?? []

## One instruction at a place that isn't a jump, lowered onto the run, its
## `Integer`s as kava's types have them. An operator's operands are each
## made `Integer`s where kava proves its answer an `i32` or an `i64`, or
## where it compares an `Integer` (kava's types never compare one with a
## `number`), and numbers otherwise; a move, a write or a drop takes its
## values as they are; any other instruction takes numbers, so each
## `Integer` among its operands (`operand_count`) is made one first. A value
## is made an `Integer` or a number only where an instruction takes it so,
## never at the place it is made; the types prove it whole and in range, so
## the conversion is exact. Its loops over the operands are while loops: a
## `for` over a range cost the dev build thousands of instructions a step,
## at every instruction lowered.
instruction_lowered : Context,
{
	at : U64,
	instruction : Bytecode.Op,
	low : Low,
} -> Try(Low, Str)
instruction_lowered = |context, { at, instruction, low }| {
	size = low.stack_entries.len()
	var $low = low
	match instruction {
		Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => {}
		StoreLocal(_) | StoreBoxed(_) | SetLocal(_) | SetBoxed(_) | AppendLocal(_) => {}
		Binary(operator, place) if size >= 2 => {
			compared = is_comparison(operator)
				and low.stack_entries.drop_first(size - 2).any(|entry| entry.kind == Integer)
			# `*` and `%` stay a double's: JavaScript's -0 (`-5 * 0`, `-5 % 5`)
			# has no `i64`, and kava's integer types hold it as checked mode does;
			# a `*` whose -0 nothing sees is `i64`'s (`integer_product`).
			product = operator == Multiply and integer_product(context, { at, place })
			keeps_sign = (operator == Multiply and !product) or operator == Remainder
			integers = (is_whole_answer(context, place) and !keeps_sign) or compared
			# A `%` of two `Integer`s takes them as they are, its answer a
			# double with its sign (`integer_remainder_instructions`).
			whole_remainder = operator == Remainder
				and low.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
			if whole_remainder {
				{}
			} else if integers {
				$low = integer_at(integer_at($low, size - 2), size - 1)
			} else {
				$low = number_at(number_at($low, size - 2), size - 1)
			}
		}
		# A direct call's argument is an `Integer` where the callee's parameter
		# is one (`integer_signatures`): a number is made one at the call, exact
		# since kava's types prove it whole and in range.
		Call({ count, .. }) if size > count => {
			wanted = match low.stack_entries.get(size - 1 - count) {
				Ok({ kind: Function(callee), .. }) =>
					match context.signatures.get(callee) {
						Ok(signature) => signature.parameters
						Err(_) => []
					}
				_ => []
			}
			# A division's whole dividend over a literal that can't trap it
			# stays an `Integer` (`conversion_called`).
			divided = match low.stack_entries.get(size - 1 - count) {
				Ok({ kind: Conversion({ name, .. }), .. }) =>
					["divTrunc", "divFloor"].contains(name)
				_ => False
			}
			kept = divided
				and count == 2
				and item_at(low.stack_entries, size - 2).kind == Integer
				and is_safe_divisor(low)
			# A division of two `Integer`s takes them as they are
			# (`integer_division_instructions`).
			whole = divided
				and count == 2
				and item_at(low.stack_entries, size - 2).kind == Integer
				and item_at(low.stack_entries, size - 1).kind == Integer
			var $j = 0
			while $j < count {
				depth = size - count + $j
				if whole or (kept and $j == 0) {
					{}
				} else if wanted.get($j) == Ok(Integer) {
					$low = integer_at($low, depth)
				} else {
					$low = number_at($low, depth)
				}
				$j = $j + 1
			}
		}
		# An index that is an `Integer` stays one (`item_read`), as does a
		# store's into an array of numbers (`item_put`): its test against the
		# length is one unsigned compare, with no double.
		GetIndex(_) if size >= 2 => {}
		SetIndex(_) if size >= 3 and is_numbers_array(item_at(low.stack_entries, size - 3)) => {
			$low = number_at($low, size - 1)
		}
		_ => {
			first = match operand_count(instruction) {
				Takes(count) if count <= size => size - count
				_ => 0
			}
			var $depth = first
			while $depth < size {
				$low = number_at($low, $depth)
				$depth = $depth + 1
			}
		}
	}
	trap = trap_of(context, instruction)
	guarded = store_guarded(
		context,
		{
			low: item_guarded(
				context,
				{
					low: zero_guarded(context, { low: $low, trap }),
					step: at,
					instruction,
				},
			),
			instruction,
		},
	)
	presized = presize_added(
		context,
		{ at, low: instruction_made(context, { at, instruction, low: guarded })? },
	)
	# Each loop-invariant product of the loop after this instruction, made
	# into its local (`invariant_products`).
	hoisted = (context.hoists.get(at) ?? []).join_map(
		|hoist|
			checked_product_instructions({
				left_instructions: operand_instructions(hoist.left),
				right_instructions: operand_instructions(hoist.right),
			}).append(LocalSet(hoist.local)),
	)
	made = { ..presized, out: presized.out.concat(hoisted) }
	bounded = match trap {
		Ok(found) => found.scalar == Whole64 and context.bounded_steps.contains(at)
		Err(_) => False
	}
	if bounded or index_sum_trap(context, { at, low: made }).is_ok() {
		Ok(made)
	} else {
		Ok(range_guarded(context, { low: made, trap, instruction }))
	}
}

## The trap kava found at an instruction's place (`Arithmetic`, `Kept` and
## `Remainder`; a conversion's and `divTrunc`'s are `conversion_called`'s,
## an item read's `item_guarded`'s), or none.
trap_of : Context, Bytecode.Op -> Try(LoweringBasics.Trap, [NoTrap])
trap_of = |context, instruction| {
	place = match instruction {
		Binary(_, at) | Unary(_, at) => at
		UpdateLocal({ step, .. }) => step.at
		_ => return Err(NoTrap)
	}
	match traps_at(context, place).first() {
		Ok(found) if [Arithmetic, Kept, Remainder].contains(found.kind) => Ok(found)
		_ => Err(NoTrap)
	}
}

## A trap's message as `kava_trap` takes it: its constant's bytes and their
## count, and no value.
trap_call_instructions : Context, { low : Low, message : Str } -> List(Wasm.Instruction)
trap_call_instructions = |context, { low, message }| {
	bytes = (text_address(context, message) + StringLayout.text_offset).to_i32_wrap()
	count = message.count_utf8_bytes().to_i32_wrap()
	[
		I32Const(bytes),
		I32Const(count),
		F64Const(0.0),
		I32Const(0),
		I32Const(0),
		I32Const(0),
		Call(printing_routine(low.routines, Printing.trap_routine)),
	]
}

## The value at a depth of the stack, read from its local, as a double.
number_read_instructions : Low, U64 -> List(Wasm.Instruction)
number_read_instructions = |low, depth| {
	read = read_instructions(low, depth)
	match item_at(low.stack_entries, depth).kind {
		Integer => read.append(F64ConvertI64S)
		_ => read
	}
}

## An item store outside its array trapped as it lands, with checked mode's
## message, where kava found the trap (`Stored`, R1): a whole index past the
## array's length, or below 0, which is past it unsigned; at the length it is
## a push. The value is on the stack already, so the test sees the length
## the value's walk left, as JavaScript's store does. A store `loop_hoisting`
## proved inside the array (`unchecked`) has none: that proof holds because
## no array shrinks here (every array method but `push` is refused,
## `method_called`'s "the method `<name>` of an array", and kava refuses
## every `length` write). An index wasm holds as a double (a literal, an
## item read) is tested whole first, as a read's is.
store_guarded : Context, { low : Low, instruction : Bytecode.Op } -> Low
store_guarded = |context, { low, instruction }| {
	place = match instruction {
		SetIndex(at) => at
		_ => return low
	}
	if context.unchecked.contains(place) {
		return low
	}
	found = match traps_at(context, place).find_first(|each| each.kind == Stored) {
		Ok(trap) => trap
		Err(_) => return low
	}
	size = low.stack_entries.len()
	if size < 3 {
		return low
	}
	ready = spill(low)
	if item_at(ready.stack_entries, size - 2).kind != Integer {
		# An index wasm holds as a double (a literal, an item read): the
		# trap unless it is whole, not below 0 and not past the length, as
		# `item_guarded`'s double path tests a read's (P4-M2).
		index = number_read_instructions(ready, size - 2)
		length = read_instructions(ready, size - 3).concat([
			I32WrapI64,
			I64Load(Arrays.length_place),
			F64ConvertI64S,
		])
		test = List.join([
			index,
			index,
			[F64Trunc, F64Ne],
			index,
			[F64Const(0.0), F64Lt, I32Or],
			index,
			length,
			[F64Gt, I32Or, If(Empty)],
		])
		doubled = test.concat(
			trap_call_instructions(context, { low: ready, message: found.overflow }),
		).append(End)
		return { ..ready, out: ready.out.concat(doubled) }
	}
	code = List.join([
		read_instructions(ready, size - 2),
		read_instructions(ready, size - 3),
		[
			I32WrapI64,
			I64Load(Arrays.length_place),
			I64GtU,
			If(Empty),
		],
		trap_call_instructions(context, { low: ready, message: found.overflow }),
		[End],
	])
	{ ..ready, out: ready.out.concat(code) }
}

## An item read outside its array trapped before it lands, with checked
## mode's message, where kava found the trap (`Indexed`): an index that
## isn't whole, is below 0, or isn't below the array's length.
item_guarded : Context,
{
	low : Low,
	step : U64,
	instruction : Bytecode.Op,
} -> Low
item_guarded = |context, { low, step, instruction }| {
	place = match instruction {
		GetIndex(at) => at
		_ => return low
	}
	if context.unchecked.contains(place) {
		return low
	}
	found = match traps_at(context, place).find_first(|each| each.kind == Indexed) {
		Ok(trap) => trap
		Err(_) => return low
	}
	size = low.stack_entries.len()
	if size < 2 {
		return low
	}
	ready = spill(low)
	if item_at(ready.stack_entries, size - 1).kind == Integer {
		# A whole index: below 0 is past the length unsigned.
		whole_test = List.join([
			read_instructions(ready, size - 1),
			read_instructions(ready, size - 2),
			[
				I32WrapI64,
				I64Load(Arrays.length_place),
				I64GeU,
				If(Empty),
			],
		])
		# An index summed just before keeps its range trap on this way alone
		# (`index_sum_trap`), first, as it fired before the read.
		summed = if step == 0 {
			Err(NotIndex)
		} else {
			index_sum_trap(context, { at: step - 1, low: ready })
		}
		(lowest, highest) = whole_integer_range(Whole64)
		sum_test = match summed {
			Ok(sum) =>
				List.join([
					read_instructions(ready, size - 1),
					[
						I64Const(lowest),
						I64Sub,
						I64Const(highest - lowest),
						I64GtU,
						If(Empty),
					],
					trap_call_instructions(context, { low: ready, message: sum.overflow }),
					[End],
				])
			_ => []
		}
		whole_code = List.join([
			whole_test,
			sum_test,
			trap_call_instructions(context, { low: ready, message: found.overflow }),
			[End],
		])
		return { ..ready, out: ready.out.concat(whole_code) }
	}
	index = number_read_instructions(ready, size - 1)
	length = read_instructions(ready, size - 2).concat([
		I32WrapI64,
		I64Load(Arrays.length_place),
		F64ConvertI64S,
	])
	test = List.join([
		index,
		index,
		[F64Trunc, F64Ne],
		index,
		[F64Const(0.0), F64Lt, I32Or],
		index,
		length,
		[F64Ge, I32Or, If(Empty)],
	])
	code = test.concat(
		trap_call_instructions(context, { low: ready, message: found.overflow }),
	).append(End)
	{ ..ready, out: ready.out.concat(code) }
}

## A `%`'s zero divisor trapped before it, with checked mode's message.
zero_guarded : Context, { low : Low, trap : Try(LoweringBasics.Trap, [NoTrap]) } -> Low
zero_guarded = |context, { low, trap }| match trap {
	Ok(found) if found.kind == Remainder and found.zero != "" and !low.stack_entries.is_empty() => {
		ready = spill(low)
		top = ready.stack_entries.len() - 1
		test = number_read_instructions(ready, top).concat([F64Const(0.0), F64Eq, If(Empty)])
		code = test.concat(
			trap_call_instructions(context, { low: ready, message: found.zero }),
		).append(End)
		{ ..ready, out: ready.out.concat(code) }
	}
	_ => low
}

## An operation's answer past its type's range trapped after it, with
## checked mode's message: an `i32` from -2^31 to 2^31 - 1, an `i64` within
## ±(2^53 - 1). A step's answer is its variable's.
range_guarded : Context,
{
	low : Low,
	trap : Try(LoweringBasics.Trap, [NoTrap]),
	instruction : Bytecode.Op,
} -> Low
range_guarded = |context, { low, trap, instruction }| match trap {
	Ok(found) if found.overflow != "" => {
		ready = spill(low)
		# An `Integer`'s range is one unsigned compare in i64: x less the
		# lowest is past the width when x is outside. A sum of two within
		# 2^53 and an `i32`'s product never wrap there; a saturated product
		# (`checked_product_instructions`) wraps to 2^63 or more unsigned,
		# still past the width.
		integer_read = match instruction {
			UpdateLocal({ slot, .. }) if context.integer_slots.contains(slot) => [LocalGet(slot)]
			UpdateLocal(_) => []
			_ if ready.stack_entries.is_empty() => []
			_ =>
				if item_at(ready.stack_entries, ready.stack_entries.len() - 1).kind == Integer {
					read_instructions(ready, ready.stack_entries.len() - 1)
				} else {
					[]
				}
		}
		if !integer_read.is_empty() {
			(lowest, highest) = whole_integer_range(found.scalar)
			test = integer_read.concat([
				I64Const(lowest),
				I64Sub,
				I64Const(highest - lowest),
				I64GtU,
				If(Empty),
			])
			code = test.concat(
				trap_call_instructions(context, { low: ready, message: found.overflow }),
			).append(End)
			return { ..ready, out: ready.out.concat(code) }
		}
		read = match instruction {
			UpdateLocal({ slot, .. }) if context.integer_slots.contains(slot) => [
				LocalGet(slot),
				F64ConvertI64S,
			]
			UpdateLocal({ slot, .. }) => [LocalGet(slot)]
			_ if ready.stack_entries.is_empty() => []
			_ => number_read_instructions(ready, ready.stack_entries.len() - 1)
		}
		if read.is_empty() {
			return low
		}
		(lowest, highest) = whole_range(found.scalar)
		test = List.join([
			read,
			[F64Const(lowest), F64Lt],
			read,
			[
				F64Const(highest),
				F64Gt,
				I32Or,
				If(Empty),
			],
		])
		code = test.concat(
			trap_call_instructions(context, { low: ready, message: found.overflow }),
		).append(End)
		{ ..ready, out: ready.out.concat(code) }
	}
	_ => low
}

## An integer type's range, as doubles.
whole_range : [Whole32, Whole64] -> (F64, F64)
whole_range = |scalar| {
	(lowest, highest) = whole_integer_range(scalar)
	(lowest.to_f64(), highest.to_f64())
}

## An integer type's range, as `i64`s: the ranges' one home, which
## `whole_range` gives as doubles.
whole_integer_range : [Whole32, Whole64] -> (I64, I64)
whole_integer_range = |scalar|
	if scalar == Whole32 {
		(-2147483648, 2147483647)
	} else {
		(-9007199254740991, 9007199254740991)
	}

## The program's texts with each trap's messages after them, once.
with_trap_texts : List(Str), List(LoweringBasics.Trap) -> List(Str)
with_trap_texts = |texts, traps| {
	var $texts = texts
	for trap in traps {
		for message in [trap.overflow, trap.zero, trap.before, trap.after] {
			if message != "" and !$texts.contains(message) {
				$texts = $texts.append(message)
			}
		}
	}
	$texts
}

## A trap's messages join the program's texts once each, a blank one never.
expect {
	trap = {
		at: { line: 1, column: 1 },
		scalar: Whole32,
		kind: Divided,
		overflow: "o",
		zero: "z",
		before: "",
		after: "",
	}
	with_trap_texts(["z"], [trap, trap]) == ["z", "o"]
}

## Whether the `*` at `at` (its place `place`) is `i64`'s, its product an
## `Integer`. Its product must be exact in `i64`: kava proves it an `i32`'s,
## so both operands are `i32`s (an `i64` never narrows unasked) and the
## product is below 2^62 in size, never wrapping, its range trapped after
## (`range_guarded`); or it is an `i64`'s, both operands within 2^53, which
## `checked_product_instructions` multiplies without wrapping where kava
## found its range trap. And its -0 must go unseen: the instruction that
## takes it is a `+` or a `-` whose answer kava proves whole, which takes
## both operands as `Integer`s, so a double's -0 would be its 0 there too
## (`integer_at`). That is the next instruction, or the one after a single
## local or literal pushed over the product (`row * width + right`), which
## the `+` takes with it. Any other `*` keeps its double, and JavaScript's
## -0 with it.
integer_product : Context, { at : U64, place : Ast.Where } -> Bool
integer_product = |context, { at, place }| {
	exact = match context.operations.get({ node: Binary, at: place }) {
		Ok(Whole32) | Ok(Whole64) => True
		_ => False
	}
	taker = match context.code.ops.get(at + 1) {
		Ok(LoadLocal(_)) | Ok(PushNumber(_)) => context.code.ops.get(at + 2)
		other => other
	}
	taken = match taker {
		Ok(Binary(Add, next)) | Ok(Binary(Subtract, next)) => is_whole_answer(context, next)
		_ => False
	}
	exact and taken
}

## The range trap of the `+` or `-` at `at` whose `Integer` answer, on top
## of `low`'s stack over its array, is at once read as an item
## (`item_guarded`), or `NotIndex`. Its trap moves into the read's test of
## its index: an index below the array's length is below 2^32, so the sum
## was within 2^53 and its trap couldn't fire; past the length, the sum's
## range is tested first, with its own message, then the read's trap fires.
## Nothing runs between the sum and the read. Its operands are `Integer`s
## within 2^53, so the `i64` sum never wraps into the length's window.
## Only the last operation is moved: an earlier one out of range could be
## brought back below the length by the next (2^53 + 1 then - 2^53), so
## each earlier one keeps its trap.
index_sum_trap : Context, { at : U64, low : Low } -> Try(LoweringBasics.Trap, [NotIndex])
index_sum_trap = |context, { at, low }| {
	read_at = match (context.code.ops.get(at), context.code.ops.get(at + 1)) {
		(Ok(Binary(Add, _)), Ok(GetIndex(place)))
		| (Ok(Binary(Subtract, _)), Ok(GetIndex(place))) => place
		_ => return Err(NotIndex)
	}
	checked = traps_at(context, read_at).any(|each| each.kind == Indexed)
	size = low.stack_entries.len()
	whole = size >= 2 and item_at(low.stack_entries, size - 1).kind == Integer
	if !checked or !whole or context.unchecked.contains(read_at) {
		return Err(NotIndex)
	}
	operation = context.code.ops.get(at) ?? crash "Lower.index_sum_trap: an operation"
	match trap_of(context, operation) {
		Ok(found) if found.scalar == Whole64 and found.overflow != "" => Ok(found)
		_ => Err(NotIndex)
	}
}

## Whether kava's types prove the answer of the operation at `place` an
## `i32` or an `i64` (KavaTyping.Proved's `expressions`).
is_whole_answer : Context, Ast.Where -> Bool
is_whole_answer = |context, place| match context.operations.get({ node: Binary, at: place }) {
	Ok(Whole32) | Ok(Whole64) => True
	_ => False
}

## Whether an operator compares its two values.
is_comparison : Ast.BinaryOperator -> Bool
is_comparison = |operator| match operator {
	Less | LessOrEqual | Greater | GreaterOrEqual | StrictEqual | StrictNotEqual => True
	_ => False
}

## How many values on top of the stack an instruction takes, or `All`
## where this lowering doesn't say.
operand_count : Bytecode.Op -> [Takes(U64), All]
operand_count = |instruction| match instruction {
	PushNumber(_) | PushText(_) | PushBoolean(_) | PushUndefined | PushNull => Takes(0)
	LoadLocal(_) | LoadBoxed(_) | PeekBoxed(_) | LoadBuiltin(_) => Takes(0)
	UpdateLocal(_) | UpdateBoxed(_) | NewBox(_) | CopyBox(_) => Takes(0)
	MakeClosure(_) | NewObject => Takes(0)
	GetProperty(_, _) | MethodLookup(_, _) | Unary(_, _) | IterStart(_) => Takes(1)
	UpdateProperty(_) | Return => Takes(1)
	SetProperty(_, _) | SetField(_) | GetIndex(_) => Takes(2)
	SetIndex(_) => Takes(3)
	MakeArray(count) => Takes(count)
	Call({ count, .. }) => Takes(count + 1)
	CallMethod({ site, .. }) => Takes(site.count + 2)
	_ => All
}

## One instruction lowered onto the run (`instruction_lowered`).
instruction_made : Context,
{
	at : U64,
	instruction : Bytecode.Op,
	low : Low,
} -> Try(Low, Str)
instruction_made = |context, { at, instruction, low }| match instruction {
	PushNumber(x) => Ok(push(low, { kind: Number, instructions: [F64Const(x)] }))
	PushText(text) => Ok(
		push(low, { kind: Text, instructions: [I64Const(text_bits(context, text))] }),
	)
	GetProperty(name, _) =>
		match low.stack_entries.last() {
			# `Math.PI`, the double nearest pi; `Math` itself has no value.
			Ok({ kind: MathObject, .. }) if name == "PI" => {
				taken = operands(low, 1)
				Ok(push(taken.low, { kind: Number, instructions: [F64Const(3.141592653589793)] }))
			}
			Ok({ kind: Text, .. }) if name == "length" => {
				length = Call(low.routines + Strings.length_routine)
				taken = operands(low, 1)
				Ok(push(taken.low, { kind: Number, instructions: [length] }))
			}
			Ok({ kind: Text, .. }) => Err("the property `${name}` of a string")
			# An array's length word, a whole number, an `Integer` as it is.
			Ok({ kind: Array(_), .. }) if name == "length" => {
				taken = operands(low, 1)
				code = [I32WrapI64, I64Load(Arrays.length_place)]
				Ok(push(taken.low, { kind: Integer, instructions: code }))
			}
			Ok({ kind: Array(_), .. }) => Err("the property `${name}` of an array")
			# `process.argv`, an array of strings (Arguments.roc's `array`).
			Ok({ kind: Process, .. }) if name == "argv" => {
				made = Call(arguments_routine(low.routines, Arguments.array_routine))
				taken = operands(low, 1)
				Ok(push(taken.low, { kind: Array(Objects.mark_of(Text)), instructions: [made] }))
			}
			Ok({ kind: Process, .. }) => Err("the property `${name}` of `process`")
			Ok({ kind: Object(shape), .. }) => property_read(low, { shape, key: name })
			Ok({ kind: Scalar(replaced), .. }) => {
				found = object_entry({ shape: replaced.shape, key: name })?
				local = field_local(low, { site: replaced.site, slot: found.slot })?
				taken = operands(low, 1)
				Ok(
					push(
						taken.low,
						{ kind: kind_of_field(found.field), instructions: [LocalGet(local)] },
					),
				)
			}
			_ => Err("an object")
		}
	PushBoolean(truth) => {
		bit = if truth {
			1
		} else {
			0
		}
		Ok(push(low, { kind: Boolean, instructions: [I32Const(bit)] }))
	}
	Pop => {
		top = low.stack_entries.last() ?? crash "Lower.instruction_lowered: a value to pop"
		dropped = if top.held == OnStack {
			[Drop]
		} else {
			[]
		}
		Ok({
			..low,
			stack_entries: low.stack_entries.drop_last(1),
			out: low.out.concat(dropped),
		})
	}
	Duplicate => Ok(shuffle(low, { count: 1, picks: [0, 0] }))
	DuplicatePair => Ok(shuffle(low, { count: 2, picks: [0, 1, 0, 1] }))
	Nip => Ok(shuffle(low, { count: 2, picks: [1] }))
	Swap => Ok(shuffle(low, { count: 2, picks: [1, 0] }))
	Rotate => Ok(shuffle(low, { count: 3, picks: [1, 2, 0] }))
	LoadLocal(slot) => slot_read(context, { low, slot })
	LoadBoxed({ slot, .. }) => slot_read(context, { low, slot })
	PeekBoxed(slot) => slot_read(context, { low, slot })
	StoreLocal(slot) => slot_written(context, { low, slot, keep: True })
	StoreBoxed({ slot, .. }) => slot_written(context, { low, slot, keep: True })
	SetLocal(slot) => slot_written(context, { low, slot, keep: False })
	SetBoxed(slot) => slot_written(context, { low, slot, keep: False })
	NewBox(slot) =>
		match slot_use(context, slot) {
			Plain => Ok(with_assigned(low, { slot, assigned: False }))
			_ => Err("a variable a closure captures")
		}
	CopyBox(slot) =>
		match slot_use(context, slot) {
			Plain => Ok(low)
			_ => Err("a variable a closure captures")
		}
	UpdateLocal({ slot, step }) => update_slot(context, { low, slot, step })
	UpdateBoxed({ slot, step, .. }) => update_slot(context, { low, slot, step })
	AppendLocal({ slot, .. }) => string_kept(
		context,
		{ made: slot_sum(context, { low, slot }), at },
	)
	LoadBuiltin(0) => Ok(push(low, { kind: Console, instructions: [] }))
	LoadBuiltin(1) => Ok(push(low, { kind: MathObject, instructions: [] }))
	LoadBuiltin(5) => Ok(push(low, { kind: NumberFunction, instructions: [] }))
	LoadBuiltin(6) => Ok(push(low, { kind: Number, instructions: [F64Const(0.0 / 0.0)] }))
	LoadBuiltin(7) => Ok(push(low, { kind: Number, instructions: [F64Const(1.0 / 0.0)] }))
	LoadBuiltin(place) => {
		match Ast.global_names_of(Core).get(place) {
			Ok(name) => Err("the builtin `${name}`")
			Err(_) => Err("a builtin of the canvas library")
		}
	}
	MethodLookup(name, _) =>
		match low.stack_entries.last() {
			Ok({ kind: Console, .. }) if name == "log" => Ok(
				push(low, { kind: Log, instructions: [] }),
			)
			# The array stays under its method, the receiver of the call.
			Ok({ kind: Array(_), .. }) if name == "push" => Ok(
				push(low, { kind: ArrayPush, instructions: [] }),
			)
			Ok({ kind: Array(_), .. }) => Err("the method `${name}` of an array")
			# An instance's method, by its class's table: the instance stays under
			# it, the call's receiver.
			Ok({ kind: Object(shape), .. }) =>
				match Classes.class_of_shape(context.classes, shape) {
					Ok(class) =>
						match class.methods.find_first(|method| method.name == name) {
							Ok(method) => Ok(
								push(low, { kind: MethodOf(method.code), instructions: [] }),
							)
							Err(_) => {
								lacking = "the class `${class.name}`"
								Err("the method `${name}`, which ${lacking} lacks")
							}
						}
					Err(_) => Err("the method `${name}` of an object")
				}
			Ok({ kind: MathObject, .. }) =>
				if Math.is_compiled(name) {
					Ok(push(low, { kind: MathMethod(name), instructions: [] }))
				} else {
					Err("the method `Math.${name}`")
				}
			_ => Err("the method `${name}`")
		}
	CallMethod({ name, site }) =>
		if is_method_call(low, site.count) {
			method_called(context, { low, count: site.count })
		} else if name == "push" and site.count == 1 {
			item_put(context, { low, place: AtEnd, unchecked: False })
		} else if name == "push" and site.count > 1 {
			items_pushed(context, { low, count: site.count })
		} else if is_math_call(low, site.count) {
			math_lowered(low, { name, count: site.count })
		} else {
			log_values({ low, name, count: site.count })
		}
	Unary(Negate, _) => unary_lowered(low, { said: "-", instructions: [F64Neg] })
	Unary(Plus, _) => unary_lowered(low, { said: "+", instructions: [] })
	Unary(Not, _) => {
		frame = low.frame
		taken = operands(low, 1)
		kind = taken.kinds.first() ?? Undefined
		code = test_instructions(frame, { kind, falsy: True })?
		Ok(push(taken.low, { kind: Boolean, instructions: code }))
	}
	Unary(TypeOf, _) => Err("`typeof`")
	Unary(BitNot, _) => {
		code = List.join([
			[LocalSet(low.frame)],
			integer_instructions(low.frame),
			[I32Const(-1), I32Xor, F64ConvertI32S],
		])
		top = number_at(low, low.stack_entries.len() - 1)
		unary_lowered(top, { said: "~", instructions: code })
	}
	Binary(operator, place) => {
		# An `i64` product whose range kava traps may be past 2^63, where
		# `i64.mul` wraps (`checked_product_instructions`).
		checked = match trap_of(context, Binary(Multiply, place)) {
			Ok(found) => operator == Multiply and found.scalar == Whole64 and found.overflow != ""
			Err(_) => False
		}
		size = low.stack_entries.len()
		both = size >= 2
			and low.stack_entries.drop_first(size - 2).all(|entry| entry.kind == Integer)
		match context.hoisted.get(at) {
			# Its loop made the product before it (`invariant_products`).
			Ok(local) if checked and both => {
				ready = spill(low)
				rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 2) }
				Ok(push(rest, { kind: Integer, instructions: [LocalGet(local)] }))
			}
			_ => string_kept(context, { made: binary_lowered(low, { operator, checked }), at })
		}
	}
	MakeClosure({ code, captures, .. }) =>
		if !context.declared.contains(at) {
			Err("a function used as a value (only function declarations are compiled)")
		} else if !captures.all(|slot| is_fixed(slot_use(context, slot))) {
			Err("a closure, a function that captures a variable")
		} else {
			Ok(push(low, { kind: Function(code), instructions: [] }))
		}
	Call({ count, .. }) =>
		match low.stack_entries.get(low.stack_entries.len() - 1 - count) {
			Ok({ kind: Conversion({ name, at: named }), .. }) => conversion_called(
				context,
				{ low, name, count, at: named },
			)
			Ok({ kind: NumberFunction, .. }) => number_called({ low, count })
			_ => call_declaration(context, { low, count })
		}
	Return =>
		if context.is_main {
			Err("a `return` outside a function")
		} else {
			taken = operands(low, 1)
			returned = taken.kinds.first() ?? Undefined
			match returned {
				Number | Text | Boolean | Array(_) | Object(_) | Undefined =>
					if context.gathering or returned == context.signature.result {
						# Rule O1's frees (`owned_sites`), each owned literal's value
						# whose local isn't 0, leave the result where it is.
						free = taken.low.routines + Strings.free_routine
						freed = context.owned.to_list().join_map(
							|(site, local)| {
								maker = context.code.ops.get(site) ?? Finish
								inline = match maker {
									NewObject => Objects.inline_room
									_ => Arrays.inline_room
								}
								if is_string_site(maker) {
									Strings.owned_freed_instructions({ free, value: local })
								} else {
									Arrays.owned_freed_instructions({ free, value: local, inline })
								}
							},
						)
						Ok({ ..taken.low, out: taken.low.out.concat(freed).append(Return) })
					} else {
						both = "${kind_said(returned)} and ${kind_said(context.signature.result)}"
						Err("a function returning ${both}")
					}
				other => Err("a function returning ${kind_said(other)}")
			}
		}
	Finish => Ok({ ..low, out: low.out.append(Return) })
	TemplatePart(piece) => string_kept(
		context,
		{ made: template_part(context, { low, piece }), at },
	)
	PushNull => Err("`null`")
	# `undefined` has no wasm value: a function's end returns it, and a call
	# of that function answers it, for a statement to drop.
	PushUndefined => Ok(push(low, { kind: Undefined, instructions: [] }))
	NewObject =>
		match context.classes.find_first(|class| context.is_main and class.table_place == at) {
			Ok(class) => Ok(push(low, { kind: ClassTable(class.name), instructions: [] }))
			Err(_) =>
				if context.scalar_sites.contains(at) {
					scalar_made(low, at)
				} else {
					allocated = Call(objects_routine(low, Objects.new_routine))
					# Rule O1 keeps the value for its free (`owned_sites`).
					kept = match context.owned.get(at) {
						Ok(local) => [LocalTee(local)]
						Err(_) => []
					}
					code = remade_freed(context, { routines: low.routines, at })
						.append(allocated)
						.concat(kept)
					Ok(push(low, { kind: Object(""), instructions: code }))
				}
		}
	SetField(key) =>
		match low.stack_entries.get(low.stack_entries.len() - 2) {
			# A method set in its class's table, which has no value: the table stays.
			Ok({ kind: ClassTable(_), .. }) => Ok({
				..low,
				stack_entries: low.stack_entries.drop_last(1),
			})
			_ => field_set(context, { low, key })
		}
	NewInstance(_) => instance_made(context, low)
	SpreadFields(_) => Err("an object spread `{...}`")
	SetProperty(key, _) => property_written(low, key)
	UpdateProperty({ key, step }) => property_updated(low, { key, step })
	CheckDestructurable(_) | PropertiesLeft(_) => Err("an object pattern")
	MakeArray(count) => array_made(context, { low, count, at })
	NewArray | AppendItem | AppendSpread(_) => Err("an array literal with a spread")
	GetIndex(place) => item_read(context, { low, at: place })
	SetIndex(place) => {
		unchecked = context.unchecked.contains(place)
		item_put(context, { low, place: AtIndex, unchecked })
	}
	UpdateIndex(_) => Err("`++` or `--` of an index `[...]`")
	DestructureItems(_) | ItemOf(_) | ItemsFrom(_) => Err("an array pattern")
	# A `for ... of` walks an array as it is.
	IterStart(_) =>
		match low.stack_entries.last() {
			Ok({ kind: Array(_), .. }) => Ok(low)
			Ok({ kind, .. }) => Err("a `for ... of` of ${kind_said(kind)}")
			Err(_) => crash "Lower.instruction_lowered: a value to walk"
		}
	IterNext(_) => crash "Lower.instruction_lowered: a `for ... of`'s step is a jump"
	InstanceOf(_) | Construct(_) => Err("a class or `new`")
	CallSpread(_) | CallMethodSpread(_) => Err("a call with a spread")
	CallIndexed(_) => Err("a method call by a computed key")
	EnterTry(_) | LeaveTry | Rethrow => Err("a `try`")
	Throw(_) => Err("a `throw`")
	MissingName({ name, at: named }) if conversion_names.contains(name) => Ok(
		push(low, { kind: Conversion({ name, at: named }), instructions: [] }),
	)
	MissingName({ name: "process", .. }) => Ok(push(low, { kind: Process, instructions: [] }))
	MissingName({ name, .. }) => Err("the name `${name}`, declared nowhere")
	ThrowUnready({ name, .. }) => Err("the variable `${name}` read before its declaration")
	ThrowConstant(_) | UpdateFixed(_) => Err("a constant assigned")
	Refuse(why) => Err(why)
	SkipIfDefined(_) | SkipIfNotUndefined(_) => Err("`??` or a default value")
	ShortIfNullish(_) => Err("an optional chain `?.`")
	_ => Err("an instruction the lowering doesn't take yet")
}

## Whether a slot's box holds a function declaration or a top-level
## constant for good.
is_fixed : SlotUse -> Bool
is_fixed = |slot_kind| match slot_kind {
	Known(_) | Constant(_) | Table(_) => True
	_ => False
}

## A unary operator of numbers.
unary_lowered : Low, { said : Str, instructions : List(Wasm.Instruction) } -> Try(Low, Str)
unary_lowered = |low, { said, instructions }| {
	taken = operands(low, 1)
	match taken.kinds.first() ?? Undefined {
		Number => Ok(push(taken.low, { kind: Number, instructions }))
		other => Err("`${said}` of ${kind_said(other)}")
	}
}

## The names kava reserves for its conversions (kava/README.md, "Numbers").
conversion_names : List(Str)
conversion_names = ["toI32", "toI64", "toNumber", "divTrunc", "divFloor", "wrapI32"]

## Whether a kind is an array of numbers.
is_numbers_array : StackEntry -> Bool
is_numbers_array = |entry| entry.kind == Array(Arrays.numbers_mark)

## An array of numbers is one; of strings, not.
expect {
	numbers = is_numbers_array({ kind: Array(Arrays.numbers_mark), held: OnStack })
	numbers and !is_numbers_array({ kind: Array("t"), held: OnStack })
}

## Whether the value on top is a literal divisor no whole dividend's
## division can trap on: whole, and neither 0 nor -1 (`-2^31` over -1 is
## past `i32`'s range), so the quotient is no larger than the dividend.
is_safe_divisor : Low -> Bool
is_safe_divisor = |low| match (low.stack_entries.last(), low.out.last()) {
	(Ok({ held: OnStack, .. }), Ok(F64Const(x))) =>
		match x.to_i64_try() {
			Ok(whole) => whole.to_f64() == x and (whole >= 1 or whole <= -2)
			Err(_) => False
		}
	_ => False
}

## `divTrunc` or `divFloor` of two `Integer`s, each read by its code, as a
## double: the zero divisor trapped first, as the doubles' path traps it;
## then i64's `div_s` (never a trap: -1 can't meet -2^63 here), less one for
## `divFloor` where a remainder is left and the signs differ. Within 2^53 the
## doubles' `Math.trunc(a / b)` is this quotient exactly: a quotient short
## of a whole n by 1/b or more can't round to n, since n · b < 2^53. Its sign
## is the operands' (`copysign` from a xor b), so 0 over a negative and a
## quotient that truncates to 0 from below are -0, as the doubles make them.
## Then the quotient's range trapped by the trap's type (`-2^31 / -1` past
## `i32`'s), with the doubles' message.
integer_division_instructions : Context,
{
	low : Low,
	dividend_instructions : List(Wasm.Instruction),
	divisor_instructions : List(Wasm.Instruction),
	floored : Bool,
	trap : LoweringBasics.Trap,
} -> List(Wasm.Instruction)
integer_division_instructions = |context, division| {
	{ low, dividend_instructions, divisor_instructions, floored, trap } = division
	value = low.frame
	(lowest, highest) = whole_range(trap.scalar)
	quotient = List.join([dividend_instructions, divisor_instructions, [I64DivS]])
	floor_step = if floored {
		List.join([
			dividend_instructions,
			divisor_instructions,
			[I64RemS, I64Const(0), I64Ne],
			dividend_instructions,
			divisor_instructions,
			[
				I64Xor,
				I64Const(0),
				I64LtS,
				I32And,
				I64ExtendI32U,
				I64Sub,
			],
		])
	} else {
		[]
	}
	List.join([
		divisor_instructions,
		[I64Eqz, If(Empty)],
		trap_call_instructions(context, { low, message: trap.zero }),
		[End],
		quotient,
		floor_step,
		[F64ConvertI64S],
		dividend_instructions,
		divisor_instructions,
		[I64Xor, F64ConvertI64S, F64Copysign, LocalSet(value)],
		[
			LocalGet(value),
			F64Const(lowest),
			F64Lt,
			LocalGet(value),
			F64Const(highest),
			F64Gt,
			I32Or,
			If(Empty),
		],
		trap_call_instructions(context, { low, message: trap.overflow }),
		[End, LocalGet(value)],
	])
}

## A call of one of kava's conversions on numbers, each a double here as
## strip mode writes it: `toNumber` the value itself; `toI32` and `toI64`
## the value, tested whole and in the type's range where kava found a trap
## (`toI64` of an `i32` has none); `divTrunc(a, b)` `Math.trunc(a / b)`
## and `divFloor(a, b)` `Math.floor(a / b)`, each zero divisor tested
## before and the quotient's range after, by the trap's type; and
## `wrapI32(x)` JavaScript's ToInt32 (`x | 0`), which never traps. Each
## failing test is checked mode's throw (the trap routine, a conversion's
## message with its value). The conversion's name under the arguments has
## no value, so it leaves the stack with them.
conversion_called : Context,
{
	low : Low,
	name : Str,
	count : U64,
	at : Ast.Where,
} -> Try(Low, Str)
conversion_called = |context, { low, name, count, at }| {
	divides = name == "divTrunc" or name == "divFloor"
	wanted = if divides {
		2
	} else {
		1
	}
	if count != wanted {
		return Err("`${name}` of ${count.to_str()} arguments")
	}
	frame = low.frame
	routines = low.routines
	size = low.stack_entries.len()
	whole_pair = size >= 3
		and item_at(low.stack_entries, size - 2).kind == Integer
		and item_at(low.stack_entries, size - 1).kind == Integer
	if divides and whole_pair {
		divided = |each| each.kind == Converted or each.kind == Divided
		trap = match traps_at(context, at).find_first(divided) {
			Ok(found) => found
			Err(_) => return Err("`${name}` with no trap found")
		}
		ready = spill(low)
		code = integer_division_instructions(
			context,
			{
				low: ready,
				dividend_instructions: read_instructions(ready, size - 2),
				divisor_instructions: read_instructions(ready, size - 1),
				floored: name == "divFloor",
				trap,
			},
		)
		# The conversion's name under the arguments leaves with them.
		rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 3) }
		return Ok(push(rest, { kind: Number, instructions: code }))
	}
	taken = operands(low, count)
	# `instruction_lowered` leaves a whole dividend as it is over a literal
	# that can't trap it (`is_safe_divisor`): the quotient is whole, and no
	# larger than the dividend, so it neither divides by 0 nor leaves the
	# type's range.
	if divides and taken.kinds == [Integer, Number] {
		rounded = if name == "divFloor" {
			F64Floor
		} else {
			F64Trunc
		}
		code = [
			LocalSet(frame + 1),
			F64ConvertI64S,
			LocalGet(frame + 1),
			F64Div,
			rounded,
		]
		rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
		return Ok(push(rest, { kind: Number, instructions: code }))
	}
	if !taken.kinds.all(|kind| kind == Number) {
		return Err("`${name}` of a value that is not a number")
	}
	value = frame
	divisor = frame + 1
	found = traps_at(context, at).find_first(|each| each.kind == Converted or each.kind == Divided)
	guard = |test, call| List.join([test, [If(Empty)], call, [End]])
	outside = |scalar| {
		(lowest, highest) = whole_range(scalar)
		[
			LocalGet(value),
			LocalGet(value),
			F64Trunc,
			F64Ne,
			LocalGet(value),
			F64Const(lowest),
			F64Lt,
			I32Or,
			LocalGet(value),
			F64Const(highest),
			F64Gt,
			I32Or,
		]
	}
	code = match (name, found) {
		("toI32", Ok(trap)) | ("toI64", Ok(trap)) => {
			before = (text_address(context, trap.before) + StringLayout.text_offset).to_i32_wrap()
			after = (text_address(context, trap.after) + StringLayout.text_offset).to_i32_wrap()
			call = [
				I32Const(before),
				I32Const(trap.before.count_utf8_bytes().to_i32_wrap()),
				LocalGet(value),
				I32Const(1),
				I32Const(after),
				I32Const(trap.after.count_utf8_bytes().to_i32_wrap()),
				Call(printing_routine(routines, Printing.trap_routine)),
			]
			List.join([
				[LocalSet(value)],
				guard(outside(trap.scalar), call),
				[LocalGet(value)],
			])
		}
		("wrapI32", _) =>
			List.join([[LocalSet(value)], integer_instructions(value), [F64ConvertI32S]])
		(_, Ok(trap)) if divides => {
			rounding = if name == "divFloor" {
				F64Floor
			} else {
				F64Trunc
			}
			List.join([
				[LocalSet(divisor), LocalSet(value)],
				guard(
					[LocalGet(divisor), F64Const(0.0), F64Eq],
					trap_call_instructions(context, { low, message: trap.zero }),
				),
				[
					LocalGet(value),
					LocalGet(divisor),
					F64Div,
					rounding,
					LocalSet(value),
				],
				guard(
					outside(trap.scalar),
					trap_call_instructions(context, { low, message: trap.overflow }),
				),
				[LocalGet(value)],
			])
		}
		(_, Err(_)) if divides => return Err("`${name}` with no trap found")
		_ => []
	}
	rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
	Ok(push(rest, { kind: Number, instructions: code }))
}

## `Number(x)` of one string, Arguments.roc's `number`, or of one number,
## which is that number. The builtin under its argument has no value, so it
## leaves the stack with it.
number_called : { low : Low, count : U64 } -> Try(Low, Str)
number_called = |{ low, count }| {
	if count != 1 {
		return Err("`Number` of ${count.to_str()} arguments")
	}
	number_call = Call(arguments_routine(low.routines, Arguments.number_routine))
	taken = operands(low, 1)
	code = match taken.kinds {
		[Text] => [number_call]
		[Number] => []
		[other] => return Err("`Number` of ${kind_said(other)}")
		_ => crash "Lower.number_called: one argument"
	}
	rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
	Ok(push(rest, { kind: Number, instructions: code }))
}

## A call of a function declaration with `count` numbers, a wasm `call`.
call_declaration : Context, { low : Low, count : U64 } -> Try(Low, Str)
call_declaration = |context, { low, count }| {
	size = low.stack_entries.len()
	callee_entry = match low.stack_entries.get(size - 1 - count) {
		Ok(found) => found
		Err(_) => crash "Lower: a callee under the arguments"
	}
	callee = callee_entry.kind
	callee_code = match callee {
		Function(found) => found
		other => return Err("a call of ${kind_said(other)}")
	}
	match item_at(context.program.codes, callee_code).arguments {
		Each(parameters) if parameters == count => {}
		Each(parameters) => {
			wanted = "a function of ${parameters.to_str()} parameters"
			counts = "${count.to_str()} arguments of ${wanted}"
			return Err("a call with ${counts}")
		}
		Packed(_) => return Err("a call of a function with default, rest or patterned parameters")
	}
	taken = operands(low, count)
	for kind in taken.kinds {
		match kind {
			Number | Integer | Text | Boolean | Array(_) | Object(_) => {}
			other => return Err("an argument that is ${kind_said(other)}")
		}
	}
	signature = context.signatures.get(callee_code) ?? crash "Lower: a signature a code"
	if !context.gathering and taken.kinds != signature.parameters {
		why = "a call whose arguments' kinds are not its parameters'"
		return Err("${why} (a parameter given two kinds)")
	}
	rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
	called = Call(code_function(context.imported, callee_code))
	Ok(push(rest, { kind: signature.result, instructions: [called] }))
}

## Whether a `CallMethod` of `count` arguments calls an instance's method
## (`MethodOf`, under its arguments).
is_method_call : Low, U64 -> Bool
is_method_call = |low, count| {
	size = low.stack_entries.len()
	if size < count + 2 {
		return False
	}
	match item_at(low.stack_entries, size - 1 - count).kind {
		MethodOf(_) => True
		_ => False
	}
}

## A call of an instance's method, whose class is known (wasm/roc/Classes.roc):
## a wasm `call` of its code, the receiver first, as a `Method` takes it.
method_called : Context, { low : Low, count : U64 } -> Try(Low, Str)
method_called = |context, { low, count }| {
	size = low.stack_entries.len()
	method = match item_at(low.stack_entries, size - 1 - count).kind {
		MethodOf(found) => found
		_ => crash "Lower.method_called: a method under its arguments"
	}
	match item_at(context.program.codes, method).arguments {
		Each(parameters) if parameters == count + 1 => {}
		_ => return Err("a method call whose arguments aren't its method's parameters")
	}
	taken = operands(low, count + 2)
	kinds = [item_at(taken.kinds, 0)].concat(taken.kinds.drop_first(2))
	for kind in kinds {
		match kind {
			Number | Integer | Text | Boolean | Array(_) | Object(_) => {}
			other => return Err("an argument that is ${kind_said(other)}")
		}
	}
	signature = context.signatures.get(method) ?? crash "Lower: a signature a code"
	if !context.gathering and kinds != signature.parameters {
		why = "a method call whose arguments' kinds are not its parameters'"
		return Err("${why} (a parameter given two kinds)")
	}
	called = Call(code_function(context.imported, method))
	Ok(push(taken.low, { kind: signature.result, instructions: [called] }))
}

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
		Err(_) => crash "Lower.instance_made: every class has its instances' shape"
	}
	taken = operands(low, 1)
	scratch = taken.low.texts
	grow = objects_routine(taken.low, Objects.grow_routine)
	fields = Objects.fields_of(shape)
	var $code = [Call(objects_routine(taken.low, Objects.new_routine)), LocalSet(scratch)]
	for slot in 0..<fields.len() {
		keyed = item_at(fields, slot)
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
			text_address(context, keyed.key)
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
	Ok(push(taken.low, { kind: Object(shape), instructions: $code.append(LocalGet(scratch)) }))
}

## An array literal of `count` items of one kind: the array made, each
## item stored in its place, through the scratch `i64`. An empty literal's
## items are its hint's, or pending while there is none.
array_made : Context,
{
	low : Low,
	count : U64,
	at : U64,
} -> Try(Low, Str)
array_made = |context, { low, count, at }| {
	ready = spill(low)
	size = ready.stack_entries.len()
	base = size - count
	routine = |number| Call(ready.routines + Strings.routines_count + number)
	items = ready.stack_entries.drop_first(base).map(|entry| entry.kind)
	mark = match items.first() {
		Err(_) => {
			site = Arrays.pending_mark({ code: context.index, at })
			# While the kinds are gathered the array's kind names its site, so
			# it is the same from pass to pass; then it is its hint's.
			if context.gathering {
				site
			} else {
				match context.hint_marks.get(site) {
					Ok(hinted) => hinted
					Err(_) => Arrays.numbers_mark
				}
			}
		}
		Ok(kind) => {
			marks = items.map_try(
				|each|
					match field_of_kind(each) {
						Ok(field) => Ok(Objects.mark_of(field))
						Err(_) => Err("an array of ${kind_said(each)}")
					},
			)?
			# While the kinds are gathered, an empty literal among the items
			# takes the others' mark.
			known = marks.find_first(|each| !Arrays.is_pending(each))
			chosen = known ?? (marks.first() ?? Arrays.numbers_mark)
			for i in 0..<marks.len() {
				each_mark = item_at(marks, i)
				pending = Arrays.is_pending(each_mark) or Arrays.is_pending(chosen)
				if each_mark != chosen and !(context.gathering and pending) {
					other = item_at(items, i)
					return Err("an array literal of ${kind_said(kind)} and ${kind_said(other)}")
				}
			}
			chosen
		}
	}
	# Rule O1 keeps the value for its free (`owned_sites`).
	kept = match context.owned.get(at) {
		Ok(local) => [LocalTee(local)]
		Err(_) => []
	}
	made = List.join([
		ready.out,
		remade_freed(context, { routines: ready.routines, at }),
		[I32Const(count.to_i32_wrap()), routine(Arrays.new_routine)],
		kept,
		[LocalSet(ready.texts)],
	])
	var $item_codes = []
	for depth in base..<size {
		$item_codes = $item_codes.append(read_instructions(ready, depth))
	}
	stored = Arrays.literal_instructions({ array: ready.texts, mark, items: $item_codes })
	rest = {
		..ready,
		stack_entries: ready.stack_entries.take_first(base),
		out: made.concat(stored),
	}
	Ok(push(rest, { kind: Array(mark), instructions: [LocalGet(ready.texts)] }))
}

## The kind of an array's items, by their mark, or the refusal of items no
## push or store has named yet.
item_kind : Context, Str -> Try(Kind, Str)
item_kind = |context, items| {
	mark = Arrays.marks_resolved(items, context.hints)
	if mark.starts_with("?") {
		Err("an item of an array nothing is put in")
	} else {
		Ok(kind_of_field(Objects.field_of_mark(mark)))
	}
}

## Whether a value of `given` may be put in an array of `items`: its mark is
## theirs, or, while the kinds are gathered, one of them is still pending.
item_fits : Context, { items : Str, given : Kind } -> Try({}, Str)
item_fits = |context, { items, given }| {
	field = field_of_kind(given).map_err(|_| "an array's item that is ${kind_said(given)}")?
	mark = Objects.mark_of(field)
	pending = Arrays.is_pending(items) or Arrays.is_pending(mark)
	if mark == items or (context.gathering and pending) {
		Ok({})
	} else {
		match item_kind(context, items) {
			Ok(kind) if kind_said(kind) == kind_said(given) =>
				Err("an array of ${items_said(kind)} given one of another shape")
			Ok(kind) => Err("an array of ${items_said(kind)} given ${kind_said(given)}")
			Err(why) => Err(why)
		}
	}
}

## What an array of items of a kind holds, for a refusal.
items_said : Kind -> Str
items_said = |kind| match kind {
	Number => "numbers"
	Text => "strings"
	Boolean => "booleans"
	Array(_) => "arrays"
	_ => "objects"
}

## The call of the array routine that does what the numbers' routine
## `number` does, for an array of these items.
array_routine : Low, { mark : Str, number : U64 } -> Wasm.Instruction
array_routine = |low, chosen| {
	first = low.routines + Strings.routines_count
	Call(first + Arrays.routine_of(chosen))
}

## `a[i]` of the array and index on top: the item as its kind's wasm value.
## Where kava found the read's trap, `item_guarded` has already tested the
## index against the array, so the item is loaded in line, with no routine's
## second test.
item_read : Context, { low : Low, at : Ast.Where } -> Try(Low, Str)
item_read = |context, { low, at }| {
	frame = low.frame
	texts = low.texts
	taken = operands(low, 2)
	guarded = context.unchecked.contains(at)
		or traps_at(context, at).any(|each| each.kind == Indexed)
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
					I32Const(Arrays.item_shift(items)),
					I32Shl,
					I32Add,
				].concat(Arrays.item_load_instructions(items))
			} else {
				read = array_routine(low, { mark: items, number: Arrays.item_routine })
				[read]
			}
			Ok(push(taken.low, { kind, instructions: code }))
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
					I32Const(Arrays.item_shift(items)),
					I32Shl,
					I32Add,
				].concat(Arrays.item_load_instructions(items))
			} else {
				read = array_routine(low, { mark: items, number: Arrays.item_routine })
				[F64ConvertI64S, read]
			}
			Ok(push(taken.low, { kind, instructions: code }))
		}
		[Array(_), other] => Err("an array's index that is ${kind_said(other)}")
		[other, _] => Err("an index `[...]` of ${kind_said(other)}")
		_ => crash "Lower.item_read: two operands"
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
	taken = operands(low, 3)
	(items, given) = match (place, taken.kinds) {
		(AtIndex, [Array(found), Integer, kind]) if found == Arrays.numbers_mark => {
			item_fits(context, { items: found, given: kind })?
			store = array_routine(low, { mark: found, number: Arrays.store_routine })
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
				return Ok(push(taken.low, { kind, instructions: stored }))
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
			return Ok(push(taken.low, { kind, instructions: code }))
		}
		(AtIndex, [Array(found), Number, kind]) => (found, kind)
		(AtIndex, [Array(_), other, _]) =>
			return Err("an array's index that is ${kind_said(other)}")
		(AtIndex, [other, _, _]) => return Err("an index `[...]` of ${kind_said(other)}")
		(AtEnd, [Array(found), ArrayPush, kind]) => (found, kind)
		_ => return Err("the method `push` of a value but an array")
	}
	match place {
		AtIndex => {
			item_fits(context, { items, given })?
			store = array_routine(low, { mark: items, number: Arrays.store_routine })
			code = if items == Arrays.numbers_mark {
				number_stored(low, store)
			} else {
				[store]
			}
			Ok(push(taken.low, { kind: given, instructions: code }))
		}
		AtEnd => {
			item_fits(context, { items, given }).map_err(|why| "a `push`: ${why}")?
			appended = array_routine(low, { mark: items, number: Arrays.push_routine })
			Ok(push(taken.low, { kind: Number, instructions: [appended] }))
		}
	}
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

## `a.push(x, y, ...)` of `count` items (the array, its `push` and the items
## on top): each pushed in order, as `push` of one does, the last new length
## left.
items_pushed : Context, { low : Low, count : U64 } -> Try(Low, Str)
items_pushed = |context, { low, count }| {
	ready = spill(low)
	size = ready.stack_entries.len()
	array = size - 2 - count
	items = match item_at(ready.stack_entries, array).kind {
		Array(found) => found
		_ => return Err("the method `push` of a value but an array")
	}
	appended = array_routine(ready, { mark: items, number: Arrays.push_routine })
	var $code = []
	for j in 0..<count {
		depth = array + 2 + j
		given = item_at(ready.stack_entries, depth).kind
		item_fits(context, { items, given }).map_err(|why| "a `push`: ${why}")?
		dropped = if j == 0 {
			[]
		} else {
			[Drop]
		}
		$code = List.join([
			$code,
			dropped,
			read_instructions(ready, array),
			read_instructions(ready, depth),
			[appended],
		])
	}
	rest = { ..ready, stack_entries: ready.stack_entries.drop_last(count + 2) }
	Ok(push(rest, { kind: Number, instructions: $code }))
}

## Whether the method a call of `count` arguments calls is one of Math's.
is_math_call : Low, U64 -> Bool
is_math_call = |low, count| {
	size = low.stack_entries.len()
	if size < count + 1 {
		return False
	}
	match low.stack_entries.get(size - 1 - count) {
		Ok({ kind: MathMethod(_), .. }) => True
		_ => False
	}
}

## A call of one of Math's methods on `count` numbers, `Math` and the
## method under them (wasm/roc/Math.roc).
math_lowered : Low, { name : Str, count : U64 } -> Try(Low, Str)
math_lowered = |low, { name, count }| {
	frame = low.frame
	taken = operands(low, count)
	for kind in taken.kinds {
		if kind != Number {
			return Err("`Math.${name}` of ${kind_said(kind)}")
		}
	}
	code = Math.instructions(name, { count, scratch: frame })?
	rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(2) }
	Ok(push(rest, { kind: Number, instructions: code }))
}

## The function index of an object routine (wasm/roc/Objects.roc), past the
## strings' and the arrays'.
objects_routine : Low, U64 -> U64
objects_routine = |
	low,
	number,
| low.routines + Strings.routines_count + Arrays.routines_count + number

## What an object's field holds for a value of a kind, or the refusal of a
## kind no field holds.
field_of_kind : Kind -> Try(Objects.Field, Str)
field_of_kind = |kind| match kind {
	Number => Ok(Number)
	Boolean => Ok(Boolean)
	Text => Ok(Text)
	Array(items) => Ok(Array(items))
	Object(shape) => Ok(Object(shape))
	other => Err("an object's field holding ${kind_said(other)}")
}

## The kind of the value a field holds.
kind_of_field : Objects.Field -> Kind
kind_of_field = |field| match field {
	Number => Number
	Boolean => Boolean
	Text => Text
	Array(items) => Array(items)
	Object(shape) => Object(shape)
}

## A refusal of a field written with a value of another kind than its own.
field_mixed : {
	key : Str,
	had : Objects.Field,
	given : Kind,
} -> Str
field_mixed = |{ key, had, given }|
	"the field `${key}` holding ${kind_said(kind_of_field(had))} and ${kind_said(given)}"

## An object literal's field `key: value`, the value on top and the object
## under it: a key new to the literal added at the next entry, and the
## object's kind its shape with the key; a key written twice keeps its
## first entry, as node keeps it.
field_set : Context, { low : Low, key : Str } -> Try(Low, Str)
field_set = |context, { low, key }| {
	if !Objects.is_name(key) {
		return Err("an object's key `${key}`, which isn't a name")
	}
	ready = spill(low)
	size = ready.stack_entries.len()
	shape = match item_at(ready.stack_entries, size - 2).kind {
		Object(found) => found
		Scalar(replaced) => return scalar_field_set(ready, { replaced, key })
		_ => crash "Lower.field_set: a literal's object under its value"
	}
	given = item_at(ready.stack_entries, size - 1).kind
	field = field_of_kind(given)?
	object_instructions = read_instructions(ready, size - 2)
	value_instructions = read_instructions(ready, size - 1)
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
				slot: Objects.fields_of(shape).len(),
				field,
				key_at: text_address(context, key),
				grow: objects_routine(ready, Objects.grow_routine),
			}
			(Objects.added_instructions(added), Objects.shape_with(shape, { key, field }))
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
object_entry : { shape : Str, key : Str } -> Try({ slot : U64, field : Objects.Field }, Str)
object_entry = |{ shape, key }| match Objects.field_of(shape, key) {
	Ok(found) => Ok(found)
	Err(Missing) => Err("the property `${key}`, which the object's literal doesn't write")
}

## `o.k` of the object on top: its entry's value, read where its key is.
property_read : Low, { shape : Str, key : Str } -> Try(Low, Str)
property_read = |low, { shape, key }| {
	found = object_entry({ shape, key })?
	taken = operands(low, 1)
	loaded = Objects.load_instructions(found)
	Ok(push(taken.low, { kind: kind_of_field(found.field), instructions: loaded }))
}

## `o.k = v`, the value on top and the object under it: the value stored in
## the key's entry, and left. A key the object lacks would change its shape,
## so it is refused.
property_written : Low, Str -> Try(Low, Str)
property_written = |low, key| {
	ready = spill(low)
	size = ready.stack_entries.len()
	shape = match item_at(ready.stack_entries, size - 2).kind {
		Object(found) => found
		Scalar(replaced) => return scalar_written(ready, { replaced, key })
		other => return Err("the property `${key}` set on ${kind_said(other)}")
	}
	found = match Objects.field_of(shape, key) {
		Ok(entry) => entry
		Err(Missing) => return Err("the key `${key}` added to an object after its literal")
	}
	given = item_at(ready.stack_entries, size - 1).kind
	if field_of_kind(given)? != found.field {
		return Err(field_mixed({ key, had: found.field, given }))
	}
	value_instructions = read_instructions(ready, size - 1)
	stored = Objects.store_instructions({
		object_instructions: read_instructions(ready, size - 2),
		value_instructions,
		slot: found.slot,
		field: found.field,
	})
	rest = {
		..ready,
		stack_entries: ready.stack_entries.take_first(size - 2),
		out: ready.out.concat(stored),
	}
	Ok(push(rest, { kind: given, instructions: value_instructions }))
}

## `o.k++` and its kin of the object on top, a number's field: the number
## read, stepped and stored, the old one left (postfix) or the new one
## (prefix), through the first scratch `f64`.
property_updated : Low, { key : Str, step : Bytecode.Update } -> Try(Low, Str)
property_updated = |low, { key, step }| {
	ready = spill(low)
	size = ready.stack_entries.len()
	shape = match item_at(ready.stack_entries, size - 1).kind {
		Object(found) => found
		Scalar(replaced) => return scalar_updated(ready, { replaced, key, step })
		other => return Err("`++` or `--` of the property `${key}` of ${kind_said(other)}")
	}
	found = object_entry({ shape, key })?
	if found.field != Number {
		return Err("`++` or `--` of the field `${key}`, which isn't a number")
	}
	object_instructions = read_instructions(ready, size - 1)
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
	Ok(push(rest, { kind: Number, instructions: answer }))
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

## A scalar replaced object literal's object (`Scalar`), allocated nowhere:
## the one object of its site that can be reached. A site's objects share
## their fields' locals, so a value of the site still reachable here, in a
## slot certainly assigned or on the stack, would see this one's fields: that
## code is refused, and lowered with its objects allocated instead
## (`code_lowered`). A slot not certainly assigned is never read before it
## is written (`plain_read`), so the value it may hold is out of reach.
scalar_made : Low, U64 -> Try(Low, Str)
scalar_made = |low, site| {
	is_site = |replaced| replaced.site == site
	on_stack = low.stack_entries.any(
		|entry|
			match entry.kind {
				Scalar(replaced) => is_site(replaced)
				_ => False
			},
	)
	in_slot = low.holds.map_with_index(|held, slot| (held, slot)).any(
		|(held, slot)|
			match held {
				HoldsScalar(replaced) => is_site(replaced) and is_assigned(low, slot)
				_ => False
			},
	)
	if on_stack or in_slot {
		Err("an object literal made again while its last object is reachable")
	} else {
		Ok(push(low, { kind: Scalar({ site, shape: "" }), instructions: [] }))
	}
}

## A scalar replaced literal's field `key: value`, the value on top (in its
## local, `field_set` spilled the stack) and the object under it: the value
## set in the field's local, a key new to the literal added to its shape.
scalar_field_set : Low, { replaced : Replaced, key : Str } -> Try(Low, Str)
scalar_field_set = |ready, { replaced, key }| {
	size = ready.stack_entries.len()
	given = item_at(ready.stack_entries, size - 1).kind
	field = field_of_kind(given)?
	(slot, made) = match Objects.field_of(replaced.shape, key) {
		Ok(found) if found.field == field => (found.slot, replaced.shape)
		Ok(found) => return Err(field_mixed({ key, had: found.field, given }))
		Err(Missing) => (
			Objects.fields_of(replaced.shape).len(),
			Objects.shape_with(replaced.shape, { key, field }),
		)
	}
	local = field_local(ready, { site: replaced.site, slot })?
	code = read_instructions(ready, size - 1).append(LocalSet(local))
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
	given = item_at(ready.stack_entries, size - 1).kind
	if field_of_kind(given)? != found.field {
		return Err(field_mixed({ key, had: found.field, given }))
	}
	local = field_local(ready, { site: replaced.site, slot: found.slot })?
	value_instructions = read_instructions(ready, size - 1)
	rest = {
		..ready,
		stack_entries: ready.stack_entries.take_first(size - 2),
		out: ready.out.concat(value_instructions).append(LocalSet(local)),
	}
	Ok(push(rest, { kind: given, instructions: value_instructions }))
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
	found = object_entry({ shape: replaced.shape, key })?
	if found.field != Number {
		return Err("`++` or `--` of the field `${key}`, which isn't a number")
	}
	local = field_local(ready, { site: replaced.site, slot: found.slot })?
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
	Ok(push(rest, { kind: Number, instructions: code }))
}

## `console.log` of `count` numbers, strings and booleans: each but the
## last written with a space after it, the last with a newline, by the
## runtime.
log_values : {
	low : Low,
	name : Str,
	count : U64,
} -> Try(Low, Str)
log_values = |{ low, name, count }| {
	if name != "log" {
		return Err("the method `${name}`")
	}
	if count == 0 {
		return Err("`console.log()` with no arguments")
	}
	ready = spill(low)
	size = ready.stack_entries.len()
	base = size - count
	under = ready.stack_entries.drop_first(base - 2).take_first(2).map(|entry| entry.kind)
	if under != [Console, Log] {
		return Err("the method `log` of a value but console")
	}
	var $out = ready.out
	rest = { ..ready, out: [] }
	for i in 0..<count {
		entry = item_at(rest.stack_entries, base + i)
		last = i + 1 == count
		host = match entry.kind {
			Number => if last {
				printing_routine(rest.routines, Printing.print_number_routine)
			} else {
				printing_routine(rest.routines, Printing.write_number_routine)
			}
			Text => if last {
				rest.routines + Strings.print_routine
			} else {
				rest.routines + Strings.write_routine
			}
			Boolean => if last {
				printing_routine(rest.routines, Printing.print_boolean_routine)
			} else {
				printing_routine(rest.routines, Printing.write_boolean_routine)
			}
			other => return Err("`console.log` of ${kind_said(other)}")
		}
		$out = $out.concat(read_instructions(rest, base + i)).append(Call(host))
	}
	logged = {
		..rest,
		stack_entries: rest.stack_entries.take_first(base - 2),
		out: $out,
	}
	Ok(push(logged, { kind: Undefined, instructions: [] }))
}

## A conditional jump's test: the `i32` that is nonzero when it is taken,
## with every value set into its local first, and the kinds left on each
## way. A `Skip*` keeps its value on the way it jumps.
jump_lowered : Context,
{ low : Low, instruction : Bytecode.Op } -> Try(
	{
		low : Low,
		taken_kinds : List(Kind),
		fall_kinds : List(Kind),
	},
	Str,
)
jump_lowered = |context, { low, instruction }| {
	ready = settled_run(low)
	kinds = ready.stack_entries.map(|entry| entry.kind)
	size = kinds.len()
	# A `for ... of`'s step tests no value, and may find the stack empty.
	top = kinds.last() ?? Undefined
	popped = kinds.drop_last(1)
	tested = |falsy| test_instructions(ready.frame, { kind: top, falsy })
	(test, taken, fall) = match instruction {
		JumpIfFalse(_) => (
			read_instructions(ready, size - 1).concat(tested(True)?),
			popped,
			popped,
		)
		SkipIfFalsy(_) => (
			read_instructions(ready, size - 1).concat(tested(True)?),
			kinds,
			popped,
		)
		SkipIfTruthy(_) => (
			read_instructions(ready, size - 1).concat(tested(False)?),
			kinds,
			popped,
		)
		JumpIfSame(_) => {
			under = item_at(kinds, size - 2)
			same = match (under, top) {
				(Number, Number) => F64Eq
				(Boolean, Boolean) => I32Eq
				(Text, Text) => Call(ready.routines + Strings.equal_routine)
				_ => return Err("a `switch` case of ${kind_said(under)} and ${kind_said(top)}")
			}
			both = kinds.drop_last(2)
			(
				read_instructions(
					ready,
					size - 2,
				).concat(read_instructions(ready, size - 1)).append(same),
				both,
				both,
			)
		}
		# A `for ... of`'s step: the array in `slot`, its place, a number, in
		# the slot after. Past the end the jump is taken; before it, the item
		# is set into the local of the depth it takes and the place moved on.
		IterNext({ slot, .. }) => {
			place = slot + 1
			items = match (held_by(ready, slot), held_by(ready, place)) {
				(HoldsArray(found), HoldsNumber) => found
				_ => return Err("a `for ... of` of a value but an array")
			}
			kind = item_kind(context, items)?
			# The test's flag is a depth above the item, whose local a boolean
			# item takes.
			past = depth_local(ready, { depth: size + 1, kind: Boolean })
			item = depth_local(ready, { depth: size, kind })
			step = [
				LocalGet(place),
				LocalGet(slot),
				I32WrapI64,
				I64Load(Arrays.length_place),
				F64ConvertI64U,
				F64Ge,
				LocalTee(past),
				I32Eqz,
				If(Empty),
				LocalGet(slot),
				I32WrapI64,
				I32Load(Arrays.items_place),
				LocalGet(place),
				I32TruncF64U,
				I32Const(Arrays.item_shift(items)),
				I32Shl,
				I32Add,
			]
				.concat(Arrays.item_load_instructions(items))
				.concat([
					LocalSet(item),
					LocalGet(place),
					F64Const(1.0),
					F64Add,
					LocalSet(place),
					End,
					LocalGet(past),
				])
			(step, kinds, kinds.append(kind))
		}
		_ => crash "Lower.jump_lowered: a conditional jump"
	}
	stack = fall.map(|kind| { kind, held: resting(kind) })
	Ok({
		low: {
			..ready,
			stack_entries: stack,
			out: ready.out.concat(test),
		},
		taken_kinds: taken,
		fall_kinds: fall,
	})
}

## A program of numbers compiles.
expect Lower.refusal_text("function f(n) { return n * 2; } console.log(f(21));") == "compiled"

## Loops, `break` and `continue`, `&&`, `%` and `+=` compile.
expect {
	src = [
		"let t = 0;",
		"for (let i = 0; i < 9; i++) {",
		"if (i % 2 === 0 && i > 2) continue;",
		"if (i > 7) break;",
		"t += i;",
		"}",
		"console.log(t);",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

## Strings compile: a literal, `+` with a number, `===`, `.length`, a test.
expect {
	src = "let s = \"a\" + 1; if (s === \"a1\") { if (s) console.log(s, s.length); }"
	Lower.refusal_text(src) == "compiled"
}

## The bitwise operators of numbers compile, and of a string are refused.
expect {
	src = "let x = 5; x = (x << 3) ^ (x >>> 1) | ~x & -7 >> 2; console.log(x);"
	refused = "refused: `|` of a string (code 0, instruction 4)"
	compiled = Lower.refusal_text(src) == "compiled"
	compiled and Lower.refusal_text("console.log(\"a\" | 1);") == refused
}

## A variable holding a number and then a string is refused at the write.
expect {
	said = Lower.refusal_text("let x = 1; x = \"a\"; console.log(x);")
	said == "refused: a variable holding a number and a string (code 0, instruction 3)"
}

## A string's `<` of a string compiles; of a number, it is refused.
expect {
	said = Lower.refusal_text("console.log(\"a\" < 1 ? 1 : 2);")
	compiled = Lower.refusal_text("console.log(\"a\" < \"b\" ? 1 : 2);")
	said == "refused: `<` of a string (code 0, instruction 4)" and compiled == "compiled"
}

## A string passed to a function, returned and made in a template literal
## with a number, a boolean and a string in it compiles.
expect {
	src = "function f(s, n) { return `\${s}:\${n}\${n > 1} \${s}`; } console.log(f(\"a\", 2));"
	Lower.refusal_text(src) == "compiled"
}

## A program has the runtime's 37 routines after its codes (the strings'
## 12, the arrays' 11, the objects' 2 and the printing's 12), a memory
## exported, and a string's constants in a data segment from address 8.
expect {
	made = Lower.module_of("console.log(\"hi\");") ?? crash "a module"
	data = made.data_segments.first() ?? crash "a data segment"
	exported = made.exports.map(|each| each.name)
	made.functions.len() == 38 and exported == ["main", "_start", "memory"] and data.offset == 8
}

## An object literal compiles, its fields read, written and stepped, and so
## does an object passed to a function and returned.
expect {
	src = [
		"function f(o) { o.n += o.a.length; o.n++; return o; }",
		"const o = { n: 1, a: [2], s: \"x\", ok: true, p: { q: 3 } };",
		"if (f(o) === o && o.ok) console.log(o.n, o.s, o.p.q);",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

## A key the literal didn't write is refused where it is added.
expect {
	said = Lower.refusal_text("const o = { a: 1 }; o.b = 2; console.log(o.a);")
	said.starts_with("refused: the key `b` added to an object after its literal (code 0, ")
}

## A function that reads a top-level variable nothing changes compiles.
expect {
	src = "let k = 1; function f() { return k; } console.log(f());"
	Lower.refusal_text(src) == "compiled"
}

## A function that changes a top-level variable is refused at the write.
expect {
	src = "let k = 1; function f() { k = k + 1; return k; } console.log(f());"
	said = Lower.refusal_text(src)
	said.starts_with("refused: a variable a closure captures (code 0, ")
}

## A top-level variable set again after a call is no constant, and a
## function reading it is refused.
expect {
	src = "let k = 1; function f() { return k; } console.log(f()); k = 2; console.log(f());"
	Lower.refusal_text(src) == "refused: a variable a closure captures (code 0, instruction 0)"
}

## A literal constant is a constant in the function that reads it, and a
## computed one a wasm global the program's own code sets.
expect {
	src = "const A = 4; const B = A * 2; function f() { return A + B; } console.log(f());"
	made = Lower.module_of(src) ?? crash "a module"
	reader = made.functions.first() ?? crash "a function"
	reads = reader.instructions.keep_if(
		|each|
			match each {
				F64Const(x) => x == 4.0
				GlobalGet(1) => True
				_ => False
			},
	)
	made.globals.len() == 2 and reads.len() == 2
}

## Math's floor, min and fround compile; its `random` is refused by name.
expect {
	src = "console.log(Math.floor(2.5), Math.min(1, 2, 3), Math.fround(0.1));"
	random = Lower.refusal_text("console.log(Math.random());")
	wanted = "refused: the method `Math.random` ("
	Lower.refusal_text(src) == "compiled" and random.starts_with(wanted)
}

## `Math.floor(a / b)` is a double's `f64.div` and `f64.floor` always, so
## `Infinity`, NaN and -0 are a double's: kava's types make no integer `/`,
## and an integer's floored division is `divTrunc`'s.
expect {
	src = "let s = 0; for (let d = -2; d < 3; d++) s = s + Math.floor((d - 9) / d); console.log(s);"
	made = Lower.module_of(src) ?? crash "a module"
	main = made.functions.first() ?? crash "a function"
	counts = main.instructions.fold(
		(0, 0),
		|(floors, divides), each|
			match each {
				F64Floor => (floors + 1, divides)
				I64DivS => (floors, divides + 1)
				_ => (floors, divides)
			},
	)
	counts == (1, 0)
}

## `undefined` held in a variable, here a declaration's with no value, is
## refused at the write.
expect {
	said = Lower.refusal_text("let t; console.log(t);")
	said == "refused: a variable holding undefined (code 0, instruction 1)"
}

## An array of numbers passed to a function compiles, and so does a
## function with no `return`, whose call answers `undefined`.
expect {
	src = [
		"function f(a) { a.push(a.length); }",
		"function g() { const a = [1]; f(a); for (const x of a) console.log(x); }",
		"g();",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

## A number and a string in one array literal are refused.
expect {
	said = Lower.refusal_text("const a = [1, \"b\"]; console.log(a.length);")
	said.starts_with("refused: an array literal of a number and a string (code 0, ")
}

## An empty array's items are what its pushes put in: objects of one shape
## made in a function, read back through a parameter as that shape.
expect {
	src = [
		"function p(x) { return { x: x, y: [x] }; }",
		"function sum(ps) { let s = 0; for (const q of ps) s = s + q.x + q.y[0]; return s; }",
		"const ps = []; for (let i = 0; i < 3; i++) ps.push(p(i));",
		"ps[1] = p(5); console.log(sum(ps), ps[1].x);",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

## An object pushed onto an array of numbers is refused at the push.
expect {
	said = Lower.refusal_text("const a = [1]; a.push({ x: 1 }); console.log(a.length);")
	said.starts_with("refused: a `push`: an array of numbers given an object (code 0, ")
}

## A boolean compiles held in a variable, passed, returned and printed.
expect {
	src = [
		"function not(b) { return !b; }",
		"let done = false; let n = 0;",
		"while (!done) { n++; if (n > 3) done = true; }",
		"console.log(done, not(done), n === 4, \"x\", 1);",
	]
	Lower.refusal_text(Str.join_with(src, " ")) == "compiled"
}

## A variable holding a boolean and then a number is refused at the write.
expect {
	said = Lower.refusal_text("let b = 1 < 2; b = 3; console.log(b);")
	said.starts_with("refused: a variable holding a number and a boolean (code 0, ")
}

## The module for `console.log(-0)`: WASI's two imports, main as function
## 2, its body the constant, its negation set into depth 2's local and read
## back for the runtime's print_number, function 3 + 25 + 1; one memory, and the
## runtime's area its one data segment.
expect {
	made = Lower.module_of("console.log(-0);") ?? crash "a module"
	main = made.functions.first() ?? crash "a function"
	wanted = [
		F64Const(0.0),
		F64Neg,
		LocalSet(6),
		LocalGet(6),
		Call(29),
		Return,
	]
	held = {
		..made,
		functions: [{ ..main, instructions: wanted }].concat(made.functions.drop_first(1)),
	}
	sizes = (made.function_imports.len(), made.memories.len(), made.data_segments.len())
	Wasm.module_bytes(made) == Wasm.module_bytes(held) and sizes == (2, 1, 1)
}

## The codes of a program's module that call the objects' `new` routine:
## those that allocate an object, by their indices.
allocating_codes : Str -> List(U64)
allocating_codes = |src| {
	tree = Parser.program_of(src, Core) ?? crash "Lower.allocating_codes: a program that parses"
	program = Compile.program(tree) ?? crash "Lower.allocating_codes: a program that compiles"
	facts = Kinds.facts_of(program) ?? crash "Lower.allocating_codes: a program's facts"
	top_scope = scope_size(tree)
	made = program_module(
		facts,
		{
			code_types: [],
			whole_locals: [],
			traps: [],
			operations: Dict.empty(),
			exports: [],
			top_scope,
		},
	) ?? crash "Lower.allocating_codes: a module"
	count = facts.program.codes.len()
	routines = imports_count + count
	new = routines + Strings.routines_count + Arrays.routines_count + Objects.new_routine
	calls_new = |function|
		function.instructions.any(
			|instruction|
				match instruction {
					Call(called) => called == new
					_ => False
				},
		)
	made.functions
		.take_first(count)
		.map_with_index(|function, index| (function, index))
		.keep_if(|(function, _)| calls_new(function))
		.map(|(_, index)| index)
}

## An object literal js-x86's facts prove `Local`, read and written with
## constant keys alone, is scalar replaced: no code allocates.
expect {
	src = [
		"function area(w, h) { const r = { w: w, h: h, on: true }; r.h += 1; r.w++;",
		"if (r.on) return r.w * r.h; return 0; }",
		"let t = 0; for (let i = 0; i < 3; i++) t = t + area(i, 2); console.log(t);",
	]
	allocating_codes(Str.join_with(src, " ")) == []
}

## An object whose identity is asked (`===`) is allocated, though its facts
## have it `Local`.
expect {
	src = [
		"function f(n) { const a = { v: n }; const b = a;",
		"if (a === b) return a.v; return 0; } console.log(f(2));",
	]
	allocating_codes(Str.join_with(src, " ")) == [0]
}

## An object stored into an array on one branch escapes, so it is
## allocated on both.
expect {
	src = [
		"const kept = [];",
		"function f(i) { const o = { v: i }; if (i > 1) kept.push(o); return o.v; }",
		"let t = 0; for (let i = 0; i < 3; i++) t = t + f(i); console.log(t, kept.length);",
	]
	allocating_codes(Str.join_with(src, " ")) == [0]
}

## How many times each code's function sets the heap's mark back
## (wasm/roc/PassReset.roc): its `global.set 0`s, which nothing else in a
## code's function writes.
reset_counts : Str -> List(U64)
reset_counts = |src| {
	made = Lower.module_of(src) ?? crash "Lower.reset_counts: a module"
	tree = Parser.program_of(src, Core) ?? crash "Lower.reset_counts: a program that parses"
	program = Compile.program(tree) ?? crash "Lower.reset_counts: a program that compiles"
	made.functions.take_first(program.codes.len()).map(
		|function|
			function.instructions.keep_if(
				|instruction|
					match instruction {
						GlobalSet(0) => True
						_ => False
					},
			).len(),
	)
}

## A pass whose array dies with it hands the heap back, at its one jump back.
expect {
	src = [
		"let t = 0; for (let i = 0; i < 3; i++) {",
		"const a = [i, i + 1]; t = t + a[1]; } console.log(t);",
	]
	reset_counts(Str.join_with(src, " ")) == [1]
}

## A pass whose array is pushed onto an older array keeps its heap.
expect {
	src = [
		"const keep = [[0]]; for (let i = 0; i < 3; i++) {",
		"const a = [i]; keep.push(a); } console.log(keep.length);",
	]
	reset_counts(Str.join_with(src, " ")) == [0]
}

## A pass whose array a variable read after the loop holds keeps its heap.
expect {
	src = "let last = [0]; for (let i = 0; i < 3; i++) { last = [i]; } console.log(last[0]);"
	reset_counts(src) == [0]
}

## A pass that calls a function keeping its argument keeps its heap.
expect {
	src = [
		"const kept = [[0]];",
		"function keepIt(a) { kept.push(a); return 0; }",
		"let t = 0; for (let i = 0; i < 3; i++) { t = t + keepIt([i]); }",
		"console.log(kept.length, t);",
	]
	counts = reset_counts(Str.join_with(src, " "))
	counts.first() == Ok(0)
}

## A pass that returns its array from inside the loop still hands the heap
## back on the passes that go on: the `return` leaves the mark as it is.
expect {
	src = [
		"function f(n) { for (let i = 0; i < n; i++) {",
		"const a = [i, 2]; if (i === 2) return a; } return [0]; }",
		"console.log(f(5)[0]);",
	]
	# `f` is put in line in the program's own code, the loop with it.
	reset_counts(Str.join_with(src, " ")) == [1, 0]
}

## Both loops of a nest hand their passes' heap back.
expect {
	src = [
		"let t = 0; for (let i = 0; i < 3; i++) { const a = [i];",
		"for (let j = 0; j < 3; j++) { const b = [j, i]; t = t + b[0] + a[0]; } }",
		"console.log(t);",
	]
	reset_counts(Str.join_with(src, " ")) == [2]
}
