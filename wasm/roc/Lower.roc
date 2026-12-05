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
import js.Parser
import Arguments
import Arrays
import Classes
import Fields
import Kinds
import Objects
import PassReset
import Printing
import SlotEffects
import Strings
import Structure
import Wasm
import kava.KavaTypes
import kava.KavaTyping
import x86.IntegerSlots
import x86.Intermediate
import x86.LoweringBasics
import LowerTypes
import LowerStack
import LowerTraps
import LowerOwned
import LowerLoops
import LowerInstructions
import LowerHoisting
import LowerBranchFree
import LowerWalk

## The lowering's types, each in its one home, LowerTypes.roc.

Context : LowerTypes.Context

Gathered : LowerTypes.Gathered

Hint : LowerTypes.Hint

Kind : LowerTypes.Kind

Layout : LowerTypes.Layout

Planned : LowerTypes.Planned

Refusal : LowerTypes.Refusal

Settled : LowerTypes.Settled

Shared : LowerTypes.Shared

Signature : LowerTypes.Signature

SlotUse : LowerTypes.SlotUse

States : LowerTypes.States

TopConstant : LowerTypes.TopConstant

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
		signatures : Dict(Ast.Where, KavaTyping.Signature),
		operations : Dict(KavaTyping.Site, KavaTypes.Shape),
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
		match Kinds.facts_of(program) {
			Ok(facts) => {
				code_types = typed_signatures(facts.program, signatures)
				whole_locals = IntegerSlots.whole_locals_of(facts.program, proved.integers)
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
	imported = LowerTypes.imports_count + Arguments.argument_imports(uses).len()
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
		constants: LowerTypes.first_by_key(constants.places, { key: |each| each.text, value: |each| each.at }),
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
			parameters: each.parameters.map(|kind| LowerTypes.resolved_kind(kind, hints)),
			result: LowerTypes.resolved_kind(each.result, hints),
		},
	)
	gathered_shared = {
		..unknown,
		top_constants: top_constants.map(|each| { ..each, kind: LowerTypes.resolved_kind(each.kind, hints) }),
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
					value_type: LowerTypes.value_type(each.kind),
					mutability: Mutable,
					init: LowerTypes.zero_of(each.kind),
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
			key = signature.parameters.append(signature.result).map(LowerTypes.value_code)
			match $made.find_first(|each| each.key == key) {
				Ok(found) => found.type_index
				Err(_) => {
					results = if signature.result == Undefined {
						[]
					} else {
						[LowerTypes.value_type(signature.result)]
					}
					wanted = { parameters: signature.parameters.map(LowerTypes.value_type), results }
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
				type_index: $types.len() + LowerTypes.imports_count + index,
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
		sizes_import: LowerTypes.imports_count,
		values_import: LowerTypes.imports_count + 1,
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
	main = Function(LowerTypes.code_function(imported, program.main))
	# With any function exported, the heap's next address too: the page sets
	# it back before each frame (wasm/README.md).
	host_exports = if exported.is_empty() {
		[]
	} else {
		exported
			.map(|{ name, code }| { name, target: Function(LowerTypes.code_function(imported, code)) })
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

## The hints gathered, with an array of numbers for every empty literal no
## push or store names, each mark resolved by the others: an array of
## arrays' mark names its inner literal's site until then.
settled_hints : Bytecode.Program, List(Hint) -> List(Hint)
settled_hints = |program, gathered_hints| {
	var $hints = gathered_hints
	for index in 0..<program.codes.len() {
		ops = LowerTypes.item_at(program.codes, index).ops
		for at in 0..<ops.len() {
			match LowerTypes.item_at(ops, at) {
				MakeArray(0) => {
					site = { code: index, at }
					if !$hints.any(|each| each.site == site) {
						$hints = $hints.append({ site, held: Settled(Number) })
					}
				}
				_ => {}
			}
		}
	}
	for _ in 0..<($hints.len() + 1) {
		now = $hints
		$hints = now.map(|each| { ..each, held: Fields.apply_hints(each.held, now) })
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
		put = match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
			(Seen(state), CallMethod({ name, site })) if name == "push" and site.count == 1 =>
				state.kinds.take_last(3)
			(Seen(state), SetIndex(_)) => state.kinds.take_last(3)
			_ => []
		}
		match put {
			[Array(Pending(site)), _, given] =>
				match LowerTypes.field_of_kind(given) {
					Ok(field) => {
						items = Settled(field)
						match $found.find_first(|each| each.site == site) {
							Ok(had) if had.held == Settled(Number) and items != had.held => {
								others = $found.drop_if(|each| each.site == site)
								$found = others.append({ site, held: items })
							}
							Ok(_) => {}
							Err(_) => {
								$found = $found.append({ site, held: items })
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
			Ok(field) => Typed(LowerTypes.kind_of_field(field))
			Err(Untyped) => Untyped
		}
	Unknown => Untyped
}

## A type as an object's field holds it (Objects.roc): every number type a
## number, a record its fields in its type's order.
shape_field : KavaTypes.Shape -> Try(Fields.Field, [Untyped])
shape_field = |shape| match shape {
	Number | Whole32 | Whole64 => Ok(Number)
	Text => Ok(Text)
	Boolean => Ok(Boolean)
	Items(item) => Ok(Array(Settled(shape_field(item)?)))
	Record(fields) => {
		var $shape = []
		for (key, field) in fields {
			$shape = $shape.append({ key, field: shape_field(field)? })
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
## reaches (a return or a call's argument): each pending site in `found`
## put as the items `wanted` has there. A literal's type is its consumer's.
consumer_hints : Kind, Kind -> List(Hint)
consumer_hints = |found, wanted| match (found, wanted) {
	(Array(had), Array(typed)) => item_hints(had, typed)
	(Object(had), Object(typed)) => shape_hints(had, typed)
	_ => []
}

item_hints : Fields.ArrayItem, Fields.ArrayItem -> List(Hint)
item_hints = |had, typed| match (had, typed) {
	(Pending(site), _) => [{ site, held: typed }]
	(Settled(inner), Settled(typed_inner)) => field_hints(inner, typed_inner)
	_ => []
}

field_hints : Fields.Field, Fields.Field -> List(Hint)
field_hints = |had, typed| match (had, typed) {
	(Array(inner), Array(typed_inner)) => item_hints(inner, typed_inner)
	(Object(inner), Object(typed_inner)) => shape_hints(inner, typed_inner)
	_ => []
}

shape_hints : Fields.Shape, Fields.Shape -> List(Hint)
shape_hints = |had, wanted|
	had.join_map(
		|{ key, field }|
			match wanted.find_first(|each| each.key == key) {
				Ok(typed_field) => field_hints(field, typed_field.field)
				Err(_) => []
			},
	)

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
		given = match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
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
			match LowerWalk.states_of(context, parameters) {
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
		if LowerTypes.is_value(kind) {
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
	code = LowerTypes.item_at(program.codes, program.main)
	class_slots = (Classes.classes_of(program) ?? []).join_map(
		|class| [class.table_slot, class.construct_slot, class.class_slot],
	)
	declared = declarations(code.ops).map(|each| each.slot).concat(class_slots)
	var $captured = []
	var $writes = List.repeat(0, code.frame_size)
	var $sets = []
	for at in 0..<code.ops.len() {
		instruction = LowerTypes.item_at(code.ops, at)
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
				$writes = LowerTypes.item_set(
					$writes,
					{ index: slot, replacement: LowerTypes.item_at($writes, slot) + 1 },
				)
			}
		}
		match instruction {
			SetBoxed(slot) if slot < scope => {
				literal = if at == 0 {
					Computed
				} else {
					match LowerTypes.item_at(code.ops, at - 1) {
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
				and LowerTypes.item_at(writes, each.slot) == 1,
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
	code = LowerTypes.item_at(program.codes, index)
	is_main = index == program.main
	placed = |at| "code ${index.to_str()}, instruction ${at.to_str()}"
	parameters = match code.arguments {
		Each(count) => count
		Packed(_) => return Err("refused: default, rest or patterned parameters (${placed(0)})")
	}
	if is_main and parameters > 0 {
		return Err("refused: a program with parameters (${placed(0)})")
	}
	slots = LowerTypes.item_at(shared.slot_uses, index)
	signature = LowerTypes.item_at(signatures, index)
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
			kinds = LowerTypes.item_at(signatures, class.construct).parameters
			fields = kinds.map(
				|kind| if kind == Integer {
					Ok(Number)
				} else {
					LowerTypes.field_of_kind(kind)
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
	integer_locals = IntegerSlots.integer_locals(
		code,
		{
			wholes: shared.whole_locals.get(index) ?? [],
			boxed: boxed_slots(slots),
			parameters,
		},
	)
	integer_slots = integer_parameters.concat(integer_locals.map(|whole| whole.slot))
	context = {
		program,
		code,
		slots,
		declared: Set.from_list(declarations(code.ops).map(|each| each.place).concat(class_places)),
		classes: shared.classes,
		instances: LowerTypes.first_by_key(instances, { key: |each| each.name, value: |each| each.shape }),
		mark_at: shared.mark_at,
		is_main,
		index,
		hints: shared.hints,
		# Read only once gathered (`array_made`).
		hint_items: if gathering {
			Dict.empty()
		} else {
			LowerTypes.first_by_key(shared.hints, { key: |each| each.site, value: |each| each.held })
		},
		constants: shared.constants,
		routines: shared.routines,
		imported: shared.imported,
		top_constants: LowerTypes.first_by_key(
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
		bounded_steps: LowerLoops.bounded_steps(code.ops, Set.from_list(integer_slots)),
		presized: LowerLoops.presized_loops(code.ops, Set.from_list(integer_slots)),
		unchecked: Set.empty(),
		branch_free: Dict.empty(),
		invariants: LowerLoops.invariant_products(code.ops, Set.from_list(integer_slots)),
		hoisted: Dict.empty(),
		hoists: Dict.empty(),
		resets: Dict.empty(),
		owned: Dict.empty(),
		remade: Set.empty(),
	}
	Ok({ context, parameters })
}

## The slots of a code that hold no plain variable (each one `SlotUse`
## doesn't call `Plain`): the boxed slots IntegerSlots.roc keeps no integer
## in. The uses cover the frame (`slot_uses`), so a slot of the frame that
## isn't here is a `Plain` one.
boxed_slots : List(SlotUse) -> Set(U64)
boxed_slots = |slots| {
	var $boxed = Set.empty()
	for slot in 0..<slots.len() {
		if LowerTypes.item_at(slots, slot) != Plain {
			$boxed = $boxed.insert(slot)
		}
	}
	$boxed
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
			code = LowerTypes.item_at(program.codes, index)
			integers = match code_types.get(index) {
				Ok(types) => types.wholes
				Err(_) => []
			}
			boxed = boxed_slots(LowerTypes.item_at(shared.slot_uses, index))
			parameters = signature.parameters.map_with_index(
				|kind, slot| {
					plain = IntegerSlots.is_plain_integer(code, { boxed, slot })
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
				was = LowerTypes.item_at($last.signatures, class.construct).parameters
				was == LowerTypes.item_at($signatures, class.construct).parameters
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
					had = LowerTypes.item_at(last_signatures, index).parameters
					own = had == context.signature.parameters
					walked = match LowerTypes.item_at($last.states, index) {
						Walked(earlier) if unchanged and own => {
							callees = LowerWalk.called_codes(context.code, earlier.states)
							same = callees.all(
								|callee| {
									was = LowerTypes.item_at(last_signatures, callee)
									was == LowerTypes.item_at(context.signatures, callee)
								},
							)
							if same {
								Ok(earlier)
							} else {
								LowerWalk.walked_states(context, parameters)
							}
						}
						_ => LowerWalk.walked_states(context, parameters)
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
		match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
			(Seen(state), Call({ count, .. })) => {
				size = state.kinds.len()
				match state.kinds.get(size - 1 - count) {
					Ok(Function(callee)) => {
						had = LowerTypes.item_at($found, callee)
						if had.parameters.len() == count {
							var $parameters = had.parameters
							for j in 0..<count {
								kind = LowerTypes.item_at(state.kinds, size - count + j)
								seen = seen_with(LowerTypes.item_at($parameters, j), kind)
								$parameters = LowerTypes.item_set($parameters, { index: j, replacement: seen })
							}
							$found = LowerTypes.item_set(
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
						had = LowerTypes.item_at($found, callee)
						if had.parameters.len() == count + 1 {
							given = [
								LowerTypes.item_at(state.kinds, size - 2 - count),
							].concat(state.kinds.drop_first(size - count))
							var $parameters = had.parameters
							for j in 0..<(count + 1) {
								seen = seen_with(LowerTypes.item_at($parameters, j), LowerTypes.item_at(given, j))
								$parameters = LowerTypes.item_set($parameters, { index: j, replacement: seen })
							}
							$found = LowerTypes.item_set(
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
						had = LowerTypes.item_at($found, index)
						result = seen_with(had.result, kind)
						$found = LowerTypes.item_set($found, { index, replacement: { ..had, result } })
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
		$locals = $locals.concat(fields.map(|keyed| LowerTypes.value_type(LowerTypes.kind_of_field(keyed.field))))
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
	owned = LowerOwned.owned_sites(context, { shared, heads, reset })
	var $owned = Dict.empty()
	for site in owned.sites {
		$owned = $owned.insert(site, parameters + $locals.len())
		$locals = $locals.append(I64)
	}
	branch_free = LowerTypes.first_by_key(tests, { key: |test| test.first, value: |test| test })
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
			match LowerWalk.settled_states(context, { parameters, settled }) {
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
		for instruction in LowerTypes.item_at(program.codes, maker).ops {
			match instruction {
				MakeClosure({ code, captures, .. }) =>
					if $makers.get(code) == Ok(Err(NoMaker)) {
						$makers = LowerTypes.item_set(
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
	code = LowerTypes.item_at(program.codes, index)
	var $uses = List.repeat(Plain, code.frame_size)
	for each in declarations(code.ops) {
		if each.slot < code.frame_size {
			$uses = LowerTypes.item_set($uses, { index: each.slot, replacement: Known(each.made) })
		}
	}
	if index == program.main {
		for slot in top_slots {
			if slot < code.frame_size {
				$uses = LowerTypes.item_set($uses, { index: slot, replacement: Constant(slot) })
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
					$uses = LowerTypes.item_set($uses, { index: slot, replacement: held })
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
					$uses = LowerTypes.item_set($uses, { index: slot, replacement: found })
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
				lowered = match context.branch_free.get(at) {
					Ok(test) => {
						$free_first = at
						$free_last = test.last
						Ok(LowerBranchFree.branch_free_lowered(context_here, { low, test }))
					}
					Err(_) => LowerInstructions.instruction_lowered(context_here, { at, instruction, low })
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
	routines = LowerTypes.imports_count + count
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
