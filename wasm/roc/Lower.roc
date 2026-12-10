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
## object literal x86/roc/ScalarSites.roc decides (the rules' one home: the
## escape facts' `Local`, not merged, the uses a replaced object may have,
## and a literal made again) is scalar replaced: its object is a `Scalar`, a
## kind with no wasm value, and each of its fields a wasm local of the
## field's type (a literal's field, a get, a set, `+=`, `++` and `--` each a
## `local.get` or `local.set`). A decided site this lowering still can't
## take (a field given two types, a key that isn't a name) is refused for
## it, and the code is lowered with its objects allocated (`code_lowered`).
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
## (LowerTraps' `range_guarded`), a zero divisor before `%` (LowerTraps'
## `zero_guarded`), an item read outside its array before it lands
## (LowerTraps' `item_guarded`), and a conversion's and `divTrunc`'s in
## their calls (LowerCalls' `conversion_called`), each a call of
## Printing.roc's `kava_trap` with checked mode's message, which ends the
## run with exit 1.
##
## **The parts** (wasm/roc/Lower*.roc), each a job of this lowering; this
## module makes the program's module and each function from them:
## - LowerTypes: the types every part shares, each in its one home.
## - LowerContext: what is known of a code before it is lowered.
## - LowerSignatures: each code's parameters' and result's kinds.
## - LowerLoops: the loop facts (bounded counters, presized loops,
##   invariant products).
## - LowerWalk: the pass over a code's places, its kinds and refusals.
## - LowerInstructions: one instruction's lowering, and a jump's test.
## - LowerStack: the bytecode's stack and slots in wasm's locals.
## - LowerOperators: the operators, arithmetic, bitwise and orderings.
## - LowerHeap: arrays, objects, instances and scalar replaced fields.
## - LowerCalls: calls, kava's conversions, `Math` and `console.log`.
## - LowerTraps: checked mode's traps.
## - LowerOwned: freeing what a code made (rules O1 and O2).
## - LowerHoisting: a loop's index tests hoisted before it.
## - LowerBranchFree: an `if` lowered as a `select`.
## - LowerSelects: a conditional of two integer arms as an `i64` `select`.
## - LowerProducts: the products of `Integer`s that need no check.
## - LowerDivisions: a division and a `%` of the same two integers paired,
##   one `div_s` between them.
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser
import Arguments
import Arrays
import Classes
import Fields
import Kinds
import Objects
import PassReset
import Printing
import Strings
import Structure
import Wasm
import kava.KavaTypes
import kava.KavaTypingProved
import x86.CountedWalks
import x86.IntegerSlots
import x86.Intermediate
import x86.LaidOut
import x86.LoweringBasics
import LowerTypes
import LowerStack
import LowerTraps
import LowerOwned
import LowerInstructions
import LowerHoisting
import LowerBranchFree
import LowerLoops
import LowerSelects
import LowerProducts
import LowerDivisions
import LowerWalk
import LowerContext
import LowerSignatures
import HeaderLocals

## The lowering's types, each in its one home, LowerTypes.roc.

Context : LowerTypes.Context

Kind : LowerTypes.Kind

Layout : LowerTypes.Layout

Planned : LowerTypes.Planned

Refusal : LowerTypes.Refusal

Settled : LowerTypes.Settled

Shared : LowerTypes.Shared

Signature : LowerTypes.Signature

SlotUse : LowerTypes.SlotUse

States : LowerTypes.States

Typed : LowerTypes.Typed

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
		signatures : Dict(Ast.Where, KavaTypingProved.Signature),
		operations : Dict(KavaTypingProved.Site, KavaTypes.Shape),
		exports : List(Str),
	} -> Try(Wasm.Module, Str)
	tree_module = |tree, { proved, signatures, operations, exports }| {
		program = match Compile.program(tree) {
			Ok(compiled) => compiled
			Err(Unsupported(why)) => return Err(why)
		}
		# The program the analysis lowered (Kinds.roc), so each place here is
		# the place its facts name. No program is lowered without facts: one
		# the analysis refuses is refused here with its reason, whose rules
		# have one home.
		made = |facts| {
			# The `i64[]`s laid out as words: where LaidOut keeps the layout for
			# the program (its one home, read by js-x86 too), each literal kava
			# proves one, and each parameter typed so.
			words = Lower.word_literals(program, proved)
			code_types = LowerSignatures.typed_signatures(
				facts.program,
				{ signatures, words: !words.is_empty() },
			)
			# Each code's integer declarations, the slots an inlined body's
			# parameter took whose parameter kava proves an integer
			# (IntegerSlots' `inlined_wholes`, the rule js-x86 reads too).
			declared = IntegerSlots.whole_locals_of(facts.program, proved.integers)
			range_of = |callee, parameter|
				parameter_range(code_types, { callee, parameter })
			inlined = |index|
				IntegerSlots.inlined_wholes(facts.inlined_parameters, { index, range_of })
			# And each counted walk's place (CountedWalks' `counted_places`, the
			# shape's one home): a whole number from 0 below 2^53.
			counted = |index|
				CountedWalks.counted_places(LowerTypes.item_at(facts.program.codes, index)).map(
					|slot| { slot, range: { low: 0, high: KavaTypes.safe_integer_range.high } },
				)
			whole_locals = declared.map_with_index(
				|wholes, index| List.join([wholes, inlined(index), counted(index)]),
			)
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
					words,
				},
			)
		}
		# A program refused with its walks counted is lowered again with none
		# counted, as js-x86's lowering takes it (Kinds.roc's
		# `walked_facts`): a walk of a string is no array's. When that one
		# is refused too, the counted one's refusal stands.
		size = |facts| facts.program.codes.map(|code| code.ops.len()).sum()
		match Kinds.facts_of(program, proved) {
			Ok(facts) =>
				match made(facts) {
					Ok(lowered) => Ok(lowered)
					Err(why) =>
						match Kinds.walked_facts(program, Uncounted) {
							Ok(plain) if size(plain) != size(facts) => made(plain).map_err(|_| why)
							_ => Err(why)
						}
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

	## The places of the array literals kava proves `i64[]`s (`Array(Words64)`)
	## where LaidOut.roc keeps that layout for the program (its decision, the
	## rule's one home, js-x86's too): none where it keeps them boxed, so every
	## `i64[]` is then an array of numbers, as before.
	word_literals : Bytecode.Program, LoweringBasics.Proved -> Set(Ast.Where)
	word_literals = |program, proved| {
		decided = LaidOut.decision_of(program, proved).proved.kinds.operations
		Set.from_list(
			decided.to_list().keep_oks(
				|({ node, at }, kind)|
					match (node, kind) {
						(ArrayLit, Array(Words64)) => Ok(at)
						_ => Err(NotWords)
					},
			),
		)
	}
}

## A parameter's integer range, or that it holds no integer.
ParameterRange : Try(IntegerSlots.TypeRange, [NotInteger])

## The range of a code's parameter kava's types prove an `i32` or an `i64`
## (LowerSignatures' `typed_signatures`, its `wholes`).
parameter_range : List(LowerTypes.Typed), { callee : U64, parameter : U64 } -> ParameterRange
parameter_range = |code_types, { callee, parameter }|
	match code_types.get(callee) {
		Ok(types) =>
			match types.wholes.find_first(|whole| whole.slot == parameter) {
				Ok(whole) => Ok(whole.range)
				Err(_) => Err(NotInteger)
			}
		Err(_) => Err(NotInteger)
	}

## The two imports every module has, WASI's `fd_write` (function 0) and
## `proc_exit` (function 1, a trap's exit); a module whose program reads
## `process.argv` has Arguments.roc's two after them (`program_module`'s
## `imported`).
imports_count : U64
imports_count = 2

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

## A kind with every pending site in it put as its hint's items.
resolved_kind : Kind, List(LowerTypes.Hint) -> Kind
resolved_kind = |kind, hints| match kind {
	Array(items) => Array(Fields.apply_hints(items, hints))
	Object(shape) => Object(
		shape.map(|keyed| { ..keyed, field: Fields.apply_field_hints(keyed.field, hints) }),
	)
	_ => kind
}

## A wasm global's first value, for a kind's type, before the program's own
## code sets it.
zero_of : Kind -> Wasm.Instruction
zero_of = |kind| match value_type(kind) {
	F64 => F64Const(0.0)
	I32 => I32Const(0)
	_ => I64Const(0)
}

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
	whole_locals : List(List(IntegerSlots.Whole)),
	traps : List(LoweringBasics.Trap),
	operations : Dict(KavaTypingProved.Site, KavaTypes.Shape),
	exports : List(Str),
	top_scope : U64,
	words : Set(Ast.Where),
} -> Try(Wasm.Module, Str)
program_module = |facts, given| {
	{
		code_types,
		whole_locals,
		traps,
		operations,
		exports,
		top_scope,
		words,
	} = given
	program = facts.program
	exported = exported_codes(program, exports)?
	classes = Classes.classes_of(program).map_err(|why| "refused: ${why}")?
	uses = arguments_uses(program)
	# The imports' count: the two every module has, then Arguments.roc's.
	imported = imports_count + Arguments.argument_imports(uses).len()
	# `Number` of a string stops with a text of its own (Arguments.roc).
	texts = if uses.numbers {
		LowerTraps.with_trap_texts(program_texts(program), traps).append(Arguments.number_text)
	} else {
		LowerTraps.with_trap_texts(program_texts(program), traps)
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
	# Strings.roc's reads follow Arguments.roc's two, where the module has them.
	arguments_count = if uses.arguments or uses.numbers {
		2
	} else {
		0
	}
	reads = routines + Printing.first_offset + Printing.own_routines_count + arguments_count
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
		constants: LowerTypes.first_by_key(
			constants.places,
			{ key: |each| each.text, value: |each| each.at },
		),
		routines,
		reads,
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
		words,
	}
	top_constants = LowerContext.top_constants_of(program, { unknown, code_types })
	slot_uses = LowerContext.slot_uses_of(
		program,
		{ top_slots: top_constants.map(|each| each.slot), classes },
	)
	gathered = LowerSignatures.signatures_of(
		program,
		{ shared: { ..unknown, top_constants, slot_uses }, code_types },
	)?
	hints = LowerSignatures.settled_hints(program, gathered.hints)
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
	signatures = LowerSignatures.integer_signatures(
		program,
		{ gathered: resolved, code_types, shared: gathered_shared },
	)
	# The gathering's walks, for the last lowering to take where they are its
	# own (`settled_states`).
	settled = {
		signatures: gathered.signatures,
		walks: gathered.walks,
		constants_kept: top_constants == gathered_shared.top_constants
			and !top_constants.any(|each| LowerTypes.is_pending_kind(each.kind)),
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
							slots: LowerTypes.item_at(slot_uses, index),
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
						Ok(Ok(states)) => LowerOwned.string_places(code, states)
						_ => []
					},
			)
			if places.any(|each| !each.is_empty()) or program.codes.any(LowerOwned.has_template) {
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
		signature = LowerTypes.item_at(signatures, index)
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
		lines = LowerTypes.item_at(program.codes, index).ops.map_with_index(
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
	made_first = [Call(LowerTypes.arguments_routine(routines, Arguments.array_routine)), Drop]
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
		trap: LowerTypes.printing_routine(routines, Printing.trap_routine),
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
	# Strings.roc's reads, last, only where a code calls one.
	read_routines = Strings.reads_routines(routines + Strings.allocate_routine)
	read_end = reads + read_routines.len()
	reads_called = Printing.calls_of($functions).any(|index| index >= reads and index < read_end)
	last_routines = if reads_called {
		read_routines
	} else {
		[]
	}
	for routine in List.join([runtime.routines, arguments_routines, last_routines]) {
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
	main = Function(LowerTypes.code_function(imported, program.main))
	# With any function exported, the heap's next address too: the page sets
	# it back before each frame (wasm/README.md).
	host_exports = if exported.is_empty() {
		[]
	} else {
		exported
			.map(
				|{ name, code }| {
					name,
					target: Function(LowerTypes.code_function(imported, code)),
				},
			)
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
	declared = LowerTypes.item_at(program.codes, program.main).ops.keep_oks(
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
				TemplatePart(piece, _) => {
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

## How many slots the program's own scope has: its top-level names, which
## js's compiler puts first in the program's frame.
scope_size : Ast.Program -> U64
scope_size = |tree| match tree.scoping {
	Scoped(names) => names.len()
	Unscoped => 0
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
	{ context, parameters } = LowerContext.context_of(
		program,
		{ index, shared, signatures, gathering: False },
	)?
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
	match LowerWalk.states_of(context, parameters) {
		Ok(states) => LowerStack.slot_holds(states, context.code.frame_size).is_ok()
		Err(_) => False
	}

## The shape a scalar replaced site's objects have once their literal is
## made: the one of most keys the pass met, since a literal's keys only add.
replaced_shape : States, U64 -> Fields.Shape
replaced_shape = |states, site| {
	var $shape = []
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
					if shape.len() > $shape.len() {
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
	states = LowerWalk.settled_states(context, { parameters, settled }).map_err(refused)?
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
	tests = LowerBranchFree.branch_free_tests(context, states)
	# So are each integer select's (`select_lowered`), none inside a
	# branch-free `if`.
	in_test = |place| tests.any(|test| place >= test.first and place <= test.last)
	# Every place a jump lands, once a jump, for the selects and the products.
	landing_places = LowerLoops.jump_targets(code.ops)
	selects = LowerSelects.integer_selects(context, { states, landing_places }).keep_if(
		|select| !in_test(select.at) and !in_test(select.last),
	)
	items = if tests.is_empty() and selects.is_empty() {
		structured_items
	} else {
		test_jumps = tests.join_map(|test| test.jumps)
		jumps = Set.from_list(test_jumps.concat(selects.join_map(|select| select.jumps)))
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
	holds = LowerStack.slot_holds(states, code.frame_size).map_err(refused)?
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
		local = match LowerTypes.item_at(holds, slot) {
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
		fields = replaced_shape(states, site)
		$locals = $locals.concat(
			fields.map(|keyed| value_type(LowerTypes.kind_of_field(keyed.field))),
		)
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
	in_free = |place|
		in_test(place) or selects.any(|select| place >= select.at and place <= select.last)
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
	owned = LowerOwned.owned_sites(context, { shared, heads, reset })
	var $owned = Dict.empty()
	for site in owned.sites {
		$owned = $owned.insert(site, parameters + $locals.len())
		$locals = $locals.append(I64)
	}
	# Each division paired with a remainder (LowerDivisions.roc), an `i64`
	# local for its quotient, after the others; none with an end in a
	# branch-free `if`, which `instruction_lowered` never sees.
	var $quotients = Dict.empty()
	for pair in LowerDivisions.paired_divisions(code.ops, context.integer_slots) {
		if !in_free(pair.first) and !in_free(pair.second) {
			local = parameters + $locals.len()
			$locals = $locals.append(I64)
			$quotients = $quotients.insert(pair.first, Makes(local)).insert(
				pair.second,
				Reads(local),
			)
		}
	}
	branch_free = LowerTypes.first_by_key(tests, { key: |test| test.first, value: |test| test })
	lowering = {
		..context,
		branch_free,
		selects: LowerTypes.first_by_key(
			selects,
			{ key: |select| select.at, value: |select| select },
		),
		small_products: LowerProducts.small_products(
			context,
			{ selects, parameters, landings: Set.from_list(landing_places) },
		),
		hoisted: $hoisted,
		hoists: $hoists,
		resets: $resets,
		owned: $owned,
		remade: owned.remade,
		quotients: $quotients,
	}
	body = body_instructions(lowering, { states, items, layout }).map_err(refused)?
	# A steady body reads each parameter array's header once, at entry
	# (HeaderLocals.roc), its locals after the others.
	once = HeaderLocals.read_once({
		instructions: body,
		parameters,
		first: parameters + $locals.len(),
		trap: LowerTypes.printing_routine(shared.routines, Printing.trap_routine),
	})
	Ok({
		type_index,
		locals: $locals.concat(once.locals),
		instructions: once.instructions,
	})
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
	holds = LowerStack.slot_holds(states, code.frame_size)?
	pointer_slots = holds.map_with_index(|held, slot| (held, slot)).keep_oks(
		|(held, slot)|
			match held {
				HoldsText | HoldsArray(_) | HoldsObject(_) | HoldsScalar(_) => Ok(slot)
				Unset | HoldsNumber | HoldsBoolean => Err(NoPointer)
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
	match LowerContext.context_of(program, { index, shared, signatures, gathering: False }) {
		Ok({ context, parameters }) =>
			match LowerWalk.settled_states(context, { parameters, settled }) {
				Ok(states) => Ok(states)
				Err(_) => Err(NoStates)
			}
		Err(_) => Err(NoStates)
	}

## A kind as the heap's hand back reads it: a string, an array or an object
## a `Pointer`; a number or a boolean a `Value`; a code a call calls; an
## array's `push`; a Map, a Set, a walk of one and its entry a `Pointer`, and
## their methods a `Collector`; anything else, with no value at run time,
## `Inert`. No arm is a catch-all, so a new kind is placed here by hand.
reset_view : Kind -> PassReset.View
reset_view = |kind| match kind {
	# An array of any items, an `i64[]`'s words among them, is its record's
	# address; its items are what its record's header says, never read here.
	Text | Array(_) | Object(_) | Scalar(_) => Pointer
	Number | Integer | Boolean => Value
	Function(code) | MethodOf(code) => Callee(code)
	ArrayPush => Pusher
	ArrayJoin | TextSlice | Console | Log | Undefined | MathObject | MathMethod(_) => Inert
	TextRead(_) => Inert
	ClassTable(_) | Conversion(_) | Process | NumberFunction => Inert
	Map(_, _) | Set(_) | MapWalk(_) | MapEntry(_, _) => Pointer
	MapMethod(_) => Collector
}

## A Map, a Set, a walk of one and its entry are pointers to the proof, and
## their methods collectors; a number beside them is a value.
expect {
	walk = MapWalk({
		keyed_by: Text,
		holding: Number,
		part: Entries,
	})
	pointers = [
		Map(Text, Number),
		Set(Whole),
		walk,
		MapEntry(Whole, Text),
	]
	pointed = pointers.all(|kind| reset_view(kind) == Pointer)
	pointed and reset_view(MapMethod("set")) == Collector and reset_view(Integer) == Value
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
	planned = LowerHoisting.items_hoisted(context, { states, items })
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
					LowerStack.run_start(LowerStack.state_at(states, at), { layout, out: $low.out })
				}
				instruction = LowerTypes.item_at(context.code.ops, at)
				lowered = match (context.branch_free.get(at), context.selects.get(at)) {
					(Ok(test), _) => {
						$free_first = at
						$free_last = test.last
						Ok(LowerBranchFree.branch_free_lowered(context_here, { low, test }))
					}
					(_, Ok(select)) => {
						$free_first = at
						$free_last = select.last
						LowerSelects.select_lowered(context_here, { low, select })
					}
					_ => LowerInstructions.instruction_lowered(
						context_here,
						{ at, instruction, low },
					)
				}
				$low = lowered.map_err(|why| { at, why })?
				$running = True
			}
			Taken(at) => {
				low = if $running {
					$low
				} else {
					LowerStack.run_start(LowerStack.state_at(states, at), { layout, out: $low.out })
				}
				jumped = LowerInstructions.jump_lowered(
					context,
					{ low, instruction: LowerTypes.item_at(context.code.ops, at) },
				).map_err(|why| { at, why })?
				$low = jumped.low
				$running = False
			}
			Wasm(instruction) => {
				ready = if $running {
					LowerStack.settled_run($low)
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
		LowerStack.settled_run($low)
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

## A program has the runtime's 39 routines after its codes (the strings'
## 13, the arrays' 12, the objects' 2 and the printing's 12), a memory
## exported, and a string's constants in a data segment from address 8.
expect {
	made = Lower.module_of("console.log(\"hi\");") ?? crash "a module"
	data = made.data_segments.first() ?? crash "a data segment"
	exported = made.exports.map(|each| each.name)
	made.functions.len() == 43 and exported == ["main", "_start", "memory"] and data.offset == 8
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
## back for the runtime's print_number, function 3 + 27 + 1; one memory, and the
## runtime's area its one data segment.
expect {
	made = Lower.module_of("console.log(-0);") ?? crash "a module"
	main = made.functions.first() ?? crash "a function"
	wanted = [
		F64Const(0.0),
		F64Neg,
		LocalSet(6),
		LocalGet(6),
		Call(34),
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
	facts =
		Kinds.facts_of(program, LoweringBasics.unannotated)
			?? crash "Lower.allocating_codes: a program's facts"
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
			words: Set.empty(),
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
