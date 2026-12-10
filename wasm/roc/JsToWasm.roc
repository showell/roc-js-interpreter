app [main!] {
	js: "../../js/roc/main.roc",
	kava: "../../kava/roc/main.roc",
	pf: platform "../../native/platform/main.roc",
	x86: "../../x86/roc/main.roc",
}

# Strictly typed KavaScript (kava/README.md) compiled to a WebAssembly
# module: the program is read by kava's own front end (kava.KavaProgram,
# its rules judged and its types proved), compiled to bytecode by js/roc's
# compiler from the tree kava hands on, structured (Structure.roc) and
# lowered (Lower.roc), and the module written (Wasm.roc), every byte here.
# WebAssembly compiles only typed KavaScript (Steve, 2026-11-29): plain
# JavaScript is js-x86's.
#
#   js-to-wasm [file=<name>] [exports=<f>,<g>] "<program>"           # the module
#   js-to-wasm [file=<name>] [exports=<f>,<g>] "<program>" counted   # counting its blocks (Counter)
#   js-to-wasm [file=<name>] [exports=<f>,<g>] "<program>" stop=<phase>   # one line (`phase_line`)
#
# **THE PROGRAM MAY COME IN SEVERAL ARGUMENTS (SPLIT),** joined in order
# with nothing between: Linux holds one argument to 131,072 bytes
# (MAX_ARG_STRLEN), and the native platform reads no file and no stdin,
# so a program past that comes split at its lines' ends
# (the prelude's `program_argv`). A last argument that is `counted` or
# `stop=<phase>` is the mode, never the program's.
#
# It runs on the native platform (native/README.md), whose one effect,
# Echo.write!, writes text to stdout, so it prints the module's bytes as hex
# (Wasm.hex_text) and nothing else; wasm/programs.shale turns the hex back
# into the .wasm file, as
# x86/'s scripts do for js-x86. A program kava refuses ends with a line
# `js-to-wasm: kava: <why> (line <l>, column <c>)` and exit 1; one with a
# place kava's types leave unknown (an untyped parameter, a local whose
# values disagree) with `js-to-wasm: refused: <what>: type it ...`; and one
# the lowering refuses with `js-to-wasm: refused: <what> (code <k>,
# instruction <place>)`. `file=` names the file kava's messages give
# (`program.kava` unless named). `exports=` names the top-level functions a
# browser's page calls, each exported by its name, with the heap's next
# address as `heap` (wasm/README.md, "The browser's calling convention").
import pf.Echo
import js.Ast
import js.Compile
import kava.KavaProgram
import kava.KavaProved
import kava.KavaTyping
import kava.KavaTypingProved
import Arguments
import Counter
import Kinds
import Lower
import Names
import Printing
import Strings
import Wasm
import x86.LoweringBasics

main! = |arguments| {
	(file, rest) = match arguments.first() {
		Ok(named) if named.starts_with("file=") => (
			named.drop_prefix("file="),
			arguments.drop_first(1),
		)
		_ => ("program.kava", arguments)
	}
	(exports, given) = match rest.first() {
		Ok(named) if named.starts_with("exports=") => (
			named.drop_prefix("exports=").split_on(","),
			rest.drop_first(1),
		)
		_ => ([], rest)
	}
	# The program is every argument left but a last that names a mode,
	# joined in order (the header's `SPLIT`).
	(parts, mode) = match given.last() {
		Ok("counted") => (given.drop_last(1), Counted)
		Ok(last) if last.starts_with("stop=") => {
			phase = last.drop_prefix("stop=")
			(given.drop_last(1), Stop(phase))
		}
		_ => (given, Module)
	}
	text = Str.join_with(parts, "")
	match (parts.is_empty(), mode) {
		(False, Module) => write_module!({ file, text, exports }, |made| made)
		(False, Counted) => write_module!({ file, text, exports }, Counter.counted_module)
		(False, Stop(phase)) =>
			match phase_line({ file, text, exports }, phase) {
				Ok(line) => {
					Echo.write!(line)
					Ok({})
				}
				Err(why) => {
					Echo.write!("js-to-wasm: ${why}")
					Err(Exit(1))
				}
			}
		_ => {
			options = "[file=<name>] [exports=<f>,<g>]"
			modes = "[counted | stop=<phase>]"
			Echo.write!("usage: js-to-wasm ${options} \"<program>\"... ${modes}")
			Err(Exit(2))
		}
	}
}

## A program to compile: the file kava's messages name, its text, and the
## top-level functions its module exports.
Given : {
	file : Str,
	text : Str,
	exports : List(Str),
}

## The module of the program, through `finish`, printed as hex, or the line
## that says why there is none.
write_module! : Given, (Wasm.Module -> Wasm.Module) => Try({}, [Exit(I8)])
write_module! = |given, finish| {
	made = match typed_tree({ file: given.file, text: given.text }) {
		Ok(typed) =>
			match Lower.tree_module(
				typed.tree,
				{
					proved: typed.proved,
					signatures: typed.typing.signatures,
					operations: typed.typing.expressions,
					exports: given.exports,
				},
			) {
				Ok(lowered) => Ok((lowered, typed.tree))
				Err(why) => Err(why)
			}
		Err(why) => Err(why)
	}
	match made {
		Ok((lowered, tree)) => {
			finished = finish(lowered)
			# The name section last, after Wasm.roc's own (Names.roc), by the
			# compiled program's codes, which the lowering's are one for one.
			# Arguments.roc's routines follow Printing.roc's where the module has
			# them.
			names = match Compile.program(tree) {
				Ok(compiled) => {
					runtime = finished.functions.len() - compiled.codes.len()
					extra = runtime - Printing.routine_names.len()
					# Strings.roc's reads come last, where a code calls one.
					reads = Strings.reads_names.len()
					arguments = if extra >= reads {
						extra - reads
					} else {
						extra
					}
					read_names = if extra >= reads {
						Strings.reads_names
					} else {
						[]
					}
					Names.section(
						compiled,
						{
							first: finished.function_imports.len(),
							routines: List.join([
								Printing.routine_names,
								Arguments.routine_names.take_first(arguments),
								read_names,
							]),
						},
					)
				}
				Err(Unsupported(_)) => crash "JsToWasm: a program the lowering compiled"
			}
			bytes = Wasm.module_bytes(finished).concat(names)
			Echo.write!(Wasm.hex_text(bytes))
			Ok({})
		}
		Err(why) => {
			Echo.write!("js-to-wasm: ${why}")
			Err(Exit(1))
		}
	}
}

## The compile stopped after one of its phases (`stop=<phase>`), so a
## phase's time is its run's less the run of the phase before it
## (wasm/phases.shale): `typed` (kava's front end: its parse, its rules and
## its types), `compiled` (js/roc's bytecode), `analysed` (js-x86's
## analysis, Kinds.roc), `lowered` (the module, Lower.tree_module, which
## compiles and analyses the program again itself) and `emitted` (its
## bytes, Wasm.roc). Its line counts what the phase made, so no phase's
## work goes unused.
phase_line : Given, Str -> Try(Str, Str)
phase_line = |given, phase| {
	typed = typed_tree({ file: given.file, text: given.text })?
	program = match Compile.program(typed.tree) {
		Ok(compiled) => compiled
		Err(Unsupported(why)) => return Err(why)
	}
	lowered = |{}| Lower.tree_module(
		typed.tree,
		{
			proved: typed.proved,
			signatures: typed.typing.signatures,
			operations: typed.typing.expressions,
			exports: given.exports,
		},
	)
	codes = program.codes.len().to_str()
	match phase {
		"typed" => Ok("typed: ${typed.tree.statements.len().to_str()} statements")
		"compiled" => Ok("compiled: ${codes} codes")
		"analysed" => {
			facts = Kinds.facts_of(program, typed.proved) ? |why| "refused: ${why}"
			analysed = facts.program.codes.len().to_str()
			Ok("analysed: ${analysed} codes, ${codes} compiled")
		}
		"lowered" => {
			made = lowered({})?
			Ok("lowered: ${made.functions.len().to_str()} functions, ${codes} codes")
		}
		"emitted" => {
			bytes = Wasm.module_bytes(lowered({})?).len().to_str()
			Ok("emitted: ${bytes} bytes, ${codes} codes")
		}
		_ => {
			phases = "typed, compiled, analysed, lowered and emitted"
			Err("stop=${phase}: the phases are ${phases}")
		}
	}
}

## The tree of a program kava read and proved typed, or why there is none:
## kava's refusal in its own words, or the first place its types leave
## unknown.
typed_tree : { file : Str, text : Str } -> Try(
	{
		tree : Ast.Program,
		proved : LoweringBasics.Proved,
		typing : KavaTypingProved.Proved,
	},
	Str,
)
typed_tree = |{ file, text }| {
	placed = |fault| "${fault.why} (line ${fault.line.to_str()}, column ${fault.column.to_str()})"
	read = match KavaProgram.read({
		file,
		text,
		claims: Checked,
		additions: EnforcedOnly,
	}) {
		Ok(found) => found
		Err(fault) => return Err("kava: ${placed(fault)}")
	}
	match KavaTyping.compile_refusal(read.typing) {
		Ok({}) => {}
		Err(fault) => return Err("kava: ${placed(fault)}")
	}
	match read.found.takes.first() {
		Ok(take) => {
			at = "line ${take.line.to_str()}, column ${take.column.to_str()}"
			return Err("kava: `take` isn't compiled yet (${at})")
		}
		Err(ListWasEmpty) => {}
	}
	match first_unknown(read.tree, read.typing) {
		Ok(unknown) => Err("refused: ${placed(unknown)}")
		Err(NoneUnknown) => {
			kinds = KavaProved.kinds(read.tree, { typing: read.typing, tokens: read.reader.tokens })
			# wasm's lowering reads a program's traps and integer ranges; kava's
			# kinds and signatures, whose arrays' kinds carry ItemLayouts'
			# layouts, go to LaidOut.roc's decision alone (Lower.roc's
			# `word_literals`), which says which `i64[]`s are words.
			Ok({
				tree: read.tree,
				proved: {
					..LoweringBasics.unannotated,
					traps: KavaProved.traps(read.traps),
					integers: LoweringBasics.kava_integers(kinds.bindings),
					kinds: LoweringBasics.kava_kinds(kinds),
					signatures: LoweringBasics.kava_signatures(KavaProved.signatures(read)),
				},
				typing: read.typing,
			})
		}
	}
}

## A place kava's types leave unknown, and the fix.
Unknown : {
	why : Str,
	line : U64,
	column : U64,
}

## The first place, in the text's order, that kava's types leave unknown
## and wasm needs a type for: a function's untyped parameter (its
## signature's place), or a `let`, `const` or `for...of` name kava proved
## no type for (its name's place).
first_unknown : Ast.Program, KavaTypingProved.Proved -> Try(Unknown, [NoneUnknown])
first_unknown = |tree, proved| {
	parameters = proved.signatures.to_list().join_map(
		|(at, signature)|
			signature.parameters.keep_if(|parameter| parameter.proof == Unknown).map(
				|parameter| {
					fix = "type it (`${parameter.name}: number`, or the type it holds)"
					why = "`${signature.name}`'s parameter `${parameter.name}` has no type: ${fix}"
					{ why, line: at.line, column: at.column }
				},
			),
	)
	names = declared_names(tree.statements).keep_oks(
		|{ name, at, what }|
			match what {
				Name(example) if !proved.bindings.contains(at) => {
					fix = "type it (`${name}: ${example}`, or the type it holds)"
					Ok({
						why: "`${name}` has no type kava proves: ${fix}",
						line: at.line,
						column: at.column,
					})
				}
				Part({ from, path }) if !proved.bindings.contains(at) =>
					Ok({
						why: part_refusal({ name, from, path }),
						line: at.line,
						column: at.column,
					})
				# A program with no type isn't walked, so its functions have no
				# signatures at all.
				Function if !proved.signatures.contains(at) => {
					fix = "type each (`n: number`, or the type it holds)"
					Ok({
						why: "`${name}`'s parameters have no type: ${fix}",
						line: at.line,
						column: at.column,
					})
				}
				_ => Err(Proved)
			},
	)
	parameters.concat(names).fold(
		Err(NoneUnknown),
		|found, unknown|
			match found {
				Ok(first) if is_before(first, unknown) => found
				_ => Ok(unknown)
			},
	)
}

## Why a pattern's name kava proves no type for is refused: the part it
## takes, by the typed read that replaces the pattern, and that read
## written out as the fix.
part_refusal : {
	name : Str,
	from : Source,
	path : Str,
} -> Str
part_refusal = |{ name, from, path }| {
	(whole, taken) = match from {
		LoopItem(_) => ("item", "each item the loop walks")
		Given(init) => (written_name(init), "the value it is given")
	}
	read_part = "${whole}${path}"
	declared = "`const ${name}: number = ${read_part}`"
	fix = match from {
		LoopItem(iterable) => {
			walked = "`for (const item of ${written_name(Initialized(iterable))})`"
			"walk the items by one name, ${walked}, and declare it typed, ${declared}"
		}
		Given(_) => "declare it typed from the value, ${declared}"
	}
	proves = "kava proves a pattern's names only for a typed Map's entry, `[key, value]`"
	taken_apart = "a pattern takes it apart from ${taken} (`${read_part}`)"
	unproved = "`${name}` has no type kava proves"
	"${unproved}: ${taken_apart}, and ${proves}: ${fix} (or the type it holds)"
}

## Whether `earlier` is at or before `later` in the text.
is_before : Unknown, Unknown -> Bool
is_before = |earlier, later| {
	same_line = earlier.line == later.line
	earlier.line < later.line or (same_line and earlier.column <= later.column)
}

## A name a declaration binds, by its place.
Declared : {
	name : Str,
	at : Ast.Where,
	what : [
		Name(Str),
		Part({ from : Source, path : Str }),
		Function,
	],
}

## What a pattern takes apart: each item a `for...of` walks, or the value
## a declaration is given.
Source : [LoopItem(Ast.Expression), Given(Ast.Init)]

## A type a refusal suggests for a name, of the form its initializer
## gives (`Set<number>` for a `new Set()`), filled with `number`.
example_type : Source -> Str
example_type = |from| match from {
	Given(
		Initialized(
			New(
				Name("Set", _, _),
				_,
				_,
			),
		),
	) => "Set<number>"
	Given(
		Initialized(
			New(
				Name("Map", _, _),
				_,
				_,
			),
		),
	) => "Map<string, number>"
	Given(Initialized(ArrayLit(_, _))) => "number[]"
	_ => "number"
}

## What a refusal writes for the value a pattern takes apart: its
## variable's name when it is one, else a placeholder.
written_name : Ast.Init -> Str
written_name = |init| match init {
	Initialized(Name(name, _, _)) => name
	_ => "<value>"
}

## Each name the statements' `let`s, `const`s and `for...of`s bind, in their
## functions' bodies too, by its place: those kava's types must prove. A
## function given to a `const` has its signature instead, and a class's own
## parts (`#methods C`) are no program's names. A pattern's names are each
## by its own place, as kava's types hold them (a typed Map's `[key,
## value]`); those kava proves no type for are refused by name.
declared_names : List(Ast.Statement) -> List(Declared)
declared_names = |statements| statements.join_map(statement_names)

statement_names : Ast.Statement -> List(Declared)
statement_names = |statement| match statement {
	Declare(_, declarators) => declarators.join_map(declarator_names)
	FunctionDeclaration(boxed, _) => function_names(boxed.unbox())
	If(_, yes, no) => statement_names(yes).concat(statement_names(no))
	While(loop) => statement_names(loop.body)
	For(loop) => statement_names(loop.init).concat(statement_names(loop.body))
	ForOf(loop) => pattern_names(
		loop.pattern,
		{ at: loop.at, from: LoopItem(loop.iterable) },
	).concat(statement_names(loop.body))
	BlockStatement(block) => declared_names(block.statements)
	Switch(switch) => switch.cases.join_map(|case| declared_names(case.statements))
	Labelled(_, inner) => statement_names(inner)
	_ => []
}

declarator_names : Ast.Declarator -> List(Declared)
declarator_names = |{ pattern, init, at }| match (pattern, init) {
	(Leaf(ToName(name, _, _)), _) if name.starts_with("#") => []
	(_, Initialized(Function(boxed))) => function_names(boxed.unbox())
	# An empty array literal's items are what its pushes and stores put in,
	# settled by the lowering's hints (Fields.roc's `Pending`), which refuse
	# items of two kinds by name; kava infers no type for one it can't see
	# filled.
	(Leaf(ToName(_, _, _)), Initialized(ArrayLit([], _))) => []
	_ => pattern_names(pattern, { at, from: Given(init) })
}

pattern_names : Ast.Pattern, { at : Ast.Where, from : Source } -> List(Declared)
pattern_names = |pattern, { at, from }| match pattern {
	Leaf(ToName(name, _, place)) => [
		{
			name,
			at: place,
			what: Name(example_type(from)),
		},
	]
	_ => pattern_parts(pattern, { at, from, path: "" })
}

## Each name a pattern binds, by its own place, with the path that reads
## its part from the value taken apart (`[1]`, `.people`, `[0].name`), so a
## refusal names the variable and the typed read that replaces it. A
## target that is no name binds nothing a declaration's pattern holds.
pattern_parts : Ast.Pattern,
{
	at : Ast.Where,
	from : Source,
	path : Str,
} -> List(Declared)
pattern_parts = |pattern, { at, from, path }| match pattern {
	Leaf(ToName(name, _, place)) => [
		{
			name,
			at: place,
			what: Part({ from, path }),
		},
	]
	Leaf(_) => []
	ArrayPattern(items, rest) => {
		var $names = []
		for (item, index) in items.map_with_index(|item, index| (item, index)) {
			match item {
				Item(inner, _) => {
					$names = $names.concat(
						pattern_parts(inner, { at, from, path: "${path}[${index.to_str()}]" }),
					)
				}
				Hole => {}
			}
		}
		match rest {
			RestOf(inner) => $names.concat(
				pattern_parts(inner, { at, from, path: "${path}.slice(${items.len().to_str()})" }),
			)
			NoRest => $names
		}
	}
	ObjectPattern(properties, rest) => {
		named = properties.join_map(
			|property| pattern_parts(
				property.pattern,
				{ at, from, path: "${path}.${property.key}" },
			),
		)
		match rest {
			RestOf(inner) => named.concat(pattern_parts(inner, { at, from, path }))
			NoRest => named
		}
	}
}

## A function with parameters, whose signature kava's types must hold, and
## the names its body binds.
function_names : Ast.FunctionDefinition -> List(Declared)
function_names = |definition| {
	inside = declared_names(definition.statements)
	if definition.parameters.is_empty() {
		inside
	} else {
		[
			{
				name: definition.name,
				at: definition.at,
				what: Function,
			},
		].concat(inside)
	}
}

## How many times each code's function of a typed program sets the heap's
## mark back (wasm/roc/PassReset.roc): its `global.set 0`s.
typed_reset_counts : Str -> List(U64)
typed_reset_counts = |text| {
	typed = typed_tree({
		file: "reset.kava",
		text,
	}) ?? crash "JsToWasm.typed_reset_counts: a typed program"
	made = Lower.tree_module(
		typed.tree,
		{
			proved: typed.proved,
			signatures: typed.typing.signatures,
			operations: typed.typing.expressions,
			exports: [],
		},
	) ?? crash "JsToWasm.typed_reset_counts: a module"
	program = Compile.program(typed.tree) ?? crash "JsToWasm.typed_reset_counts: a program"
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

## How many calls of the runtime's `free` (Strings.roc) a typed program's
## module holds, given its exports.
free_calls : Str, List(Str) -> U64
free_calls = |text, exports| {
	typed = typed_tree({ file: "free.kava", text }) ?? crash "JsToWasm.free_calls: a typed program"
	made = Lower.tree_module(
		typed.tree,
		{
			proved: typed.proved,
			signatures: typed.typing.signatures,
			operations: typed.typing.expressions,
			exports,
		},
	) ?? crash "JsToWasm.free_calls: a module"
	program = Compile.program(typed.tree) ?? crash "JsToWasm.free_calls: a program"
	free = made.function_imports.len() + program.codes.len() + Strings.free_routine
	made.functions
		.map(
			|function|
				function.instructions.keep_if(
					|instruction|
						match instruction {
							Call(callee) => callee == free
							_ => False
						},
				).len(),
		)
		.sum()
}

## A module's growths free their old blocks (push's four, reserve's and
## objects' grow), and rule O1 frees `f`'s array at its return, its items'
## block and its record (Arrays.roc's `owned_freed_instructions`: two calls); a module with
## exports frees none, since its page sets the heap's address back without
## the free lists (Arrays.roc's `Frees`).
expect {
	text = Str.join_with(
		[
			"function f(n: number): number {",
			"const a: number[] = []; a.push(n); return toNumber(a.length); }",
			"console.log(f(1));",
		],
		"\n",
	)
	free_calls(text, []) == 8 and free_calls(text, ["f"]) == 0
}

## Rule O1's frees, each beside its near miss: the frees a module holds past
## the six growths', two a freed literal at each `return`.
owned_frees : List(Str) -> U64
owned_frees = |lines| free_calls(Str.join_with(lines, "\n"), []) - 6

## A literal returned escapes; one read and dropped is freed.
expect {
	escaped = owned_frees([
		"function f(n: number): number[] { const a: number[] = [n]; return a; }",
		"console.log(f(1)[0], f(2)[0]);",
	])
	freed = owned_frees([
		"function f(n: number): number { const a: number[] = [n]; return a[0]; }",
		"console.log(f(1), f(2));",
	])
	escaped == 0 and freed == 2
}

## Returned on one branch only, a literal escapes; the other is freed at
## both returns.
expect {
	freed = owned_frees([
		"function f(n: number, c: boolean): number[] {",
		"  const a: number[] = [n]; const s: number[] = [n, n];",
		"  if (c) return a;",
		"  return [s[1]]; }",
		"console.log(f(1, true)[0], f(2, false)[0]);",
	])
	freed == 4
}

## Stored into a parameter's field, or pushed into an older array, a literal
## escapes; an object passed to a reader is freed.
expect {
	stored = owned_frees([
		"type Box = { items: number[] };",
		"function f(b: Box, n: number): number {",
		"  const a: number[] = [n]; b.items = a; return n; }",
		"const b: Box = { items: [] }; console.log(f(b, 1), f(b, 2), b.items[0]);",
	])
	pushed = owned_frees([
		"function f(s: number[][], n: number): number {",
		"  const a: number[] = [n]; s.push(a); return n; }",
		"const s: number[][] = []; console.log(f(s, 1), f(s, 2), toNumber(s.length));",
	])
	read = owned_frees([
		"type P = { x: number, y: number };",
		"function g(p: P): number { return p.x + p.y; }",
		"function f(n: number): number { const p: P = { x: n, y: 1 }; return g(p) + g(p); }",
		"console.log(f(1), f(2), g({ x: 3, y: 4 }));",
	])
	stored == 0 and pushed == 0 and read == 2
}

## A callee that keeps its argument makes it escape; one in a loop is left,
## as is one in the program's own code.
expect {
	kept = owned_frees([
		"const all: number[][] = [];",
		"function k(a: number[]): number { all.push(a); return toNumber(a.length); }",
		"function f(n: number): number { const a: number[] = [n]; return k(a) + k([n]); }",
		"console.log(f(1), f(2), toNumber(all.length));",
	])
	looped = owned_frees([
		"function f(n: number): number { let t: number = 0;",
		"  for (let i: number = 0; i < n; i++) { const a: number[] = [i]; t = t + a[0]; }",
		"  return t; }",
		"const top: number[] = [1, 2]; console.log(f(3), f(4), top[1]);",
	])
	kept == 0 and looped == 0
}

## Rule O2: a literal in a loop PassReset.roc refuses (each pass pushes into
## the older `sums`) frees its earlier value before its next, and its last
## at the return (four calls), beside `sums`' own two at the return. In
## `prev = cur`, the loop's literal and `cur`'s first meet where `prev` is
## read, a merge, which is no escape (Escapes.roc's `merged`): `cur`'s first
## literal, made in no loop, is freed at the return by rule O1 (two calls),
## as is `prev`'s own first (two calls), while the loop's literal is left,
## since `prev` still holds its earlier value where it runs again
## (RemadeDead.roc's `remade_dead`).
expect {
	freed = owned_frees([
		"function f(n: number): number { const sums: number[] = [];",
		"  for (let i: number = 0; i < n; i++) { const a: number[] = [i, 1]; sums.push(a[0]); }",
		"  return toNumber(sums.length); }",
		"console.log(f(3), f(4));",
	])
	chained = owned_frees([
		"function f(n: number): number { const sums: number[] = []; let prev: number[] = [0];",
		"  let cur: number[] = [0];",
		"  for (let i: number = 0; i < n; i++) { prev = cur; cur = [i]; sums.push(prev[0]); }",
		"  return toNumber(sums.length) + cur[0]; }",
		"console.log(f(3), f(4));",
	])
	freed == 6 and chained == 6
}

## A span loop lowered twice, its tested copy and the loop as it was
## (LowerHoisting.roc's `loop_hoisting`): each copy sets the mark back at its jump
## back, so the function holds two; a function that keeps its argument
## leaves its caller's loop as it was.
expect {
	text = [
		"function spanSum(px: i32[], from: i64, to: i64): i32 {",
		"  let t: i32 = 0;",
		"  for (let x: i64 = from; x < to; x++) {",
		"    const pair: i32[] = [px[x], 1]; t = t + pair[0] + pair[1];",
		"  }",
		"  return t;",
		"}",
		"const kept: number[][] = [[0, 0]];",
		"function keepIt(a: number[]): number { kept.push(a); return toNumber(a.length); }",
		"let s: number = 0;",
		"for (let i: number = 0; i < 3; i++) { s = s + keepIt([i, 1]); }",
		"const px: i32[] = [3, 1, 4, 1, 5];",
		"console.log(spanSum(px, 0, 5), s);",
	]
	# `spanSum` is put in line in the program's own code: its loop's two
	# copies make the two, and `keepIt`'s caller's loop none.
	typed_reset_counts(Str.join_with(text, "\n")) == [2, 0, 0]
}

## How many of the instructions of a typed program's codes' functions are
## `Select`s, and how many are a checked product's `if` of an `i64`
## (LowerOperators.roc's `checked_product_instructions`).
selects_and_checked : List(Str) -> { selected : U64, checked : U64 }
selects_and_checked = |lines| {
	text = Str.join_with(lines, "\n")
	typed = typed_tree({ file: "select.kava", text })
		?? crash "JsToWasm.selects_and_checked: a typed program"
	made = Lower.tree_module(
		typed.tree,
		{
			proved: typed.proved,
			signatures: typed.typing.signatures,
			operations: typed.typing.expressions,
			exports: [],
		},
	) ?? crash "JsToWasm.selects_and_checked: a module"
	program = Compile.program(typed.tree) ?? crash "JsToWasm.selects_and_checked: a program"
	functions = made.functions.take_first(program.codes.len())
	codes = functions.join_map(|function| function.instructions)
	selected = codes.keep_if(
		|instruction|
			match instruction {
				Select => True
				_ => False
			},
	).len()
	checked = codes.keep_if(
		|instruction|
			match instruction {
				If(Value(I64)) => True
				_ => False
			},
	).len()
	{ selected, checked }
}

## A conditional of two integer arms is a `select` (LowerSelects.roc), and
## one with a fraction's arm keeps its branch; a carry's product is a plain
## `i64.mul` when only the select and a literal write the carry, and checked
## when a parameter writes it too.
expect {
	picked = selects_and_checked([
		"function f(a: i64, b: i64, x: i64): i64 { const r: i64 = a < b ? x : -5; return r; }",
		"console.log(f(1, 2, 3), f(2, 1, 3));",
	])
	fraction = selects_and_checked([
		"function f(a: i64, b: i64): number { const r: number = a < b ? 0.5 : 1; return r; }",
		"console.log(f(1, 2), f(2, 1));",
	])
	carried = |extra| selects_and_checked([
		"function f(s: i64, k: i64): i64 { let c: i64 = 0; c = s >= 7 ? 1 : 0;",
		extra,
		"return s - c * 7; }",
		"console.log(f(9, 1), f(3, 2));",
	])
	picked.selected >= 1
		and fraction.selected == 0
		and carried("").checked == 0
		and carried("c = k;").checked >= 1
}

## A typed program's facts for wasm carry kava's kinds, an `i64[]`'s
## literal's layout `Array(Words64)` among them, for LaidOut's decision.
expect {
	text = "function main(): void {\n  const a: i64[] = [1, 2];\n  console.log(a[0]);\n}\nmain();\n"
	match typed_tree({ file: "layout.kava", text }) {
		Ok({ proved, tree: _, typing: _ }) =>
			proved.kinds.operations.to_list().any(|(_, kind)| kind == Array(Words64))
		Err(_) => False
	}
}

## LaidOut.roc's decision as wasm reads it (Lower's `word_literals`): a
## program whose `i64[]` is read, pushed and measured keeps its literal as
## words; one that puts an `i64[]` in an array of arrays keeps none.
expect {
	words_of = |text|
		match typed_tree({ file: "words.kava", text }) {
			Ok(typed) =>
				match Compile.program(typed.tree) {
					Ok(program) => Lower.word_literals(program, typed.proved).len()
					Err(_) => 99
				}
			Err(_) => 99
		}
	made = "const xs: i64[] = [1, 2];\n"
	kept = Str.concat(made, "xs.push(3);\nconsole.log(xs[0], xs.length);\n")
	nested = Str.concat(made, "const rows: i64[][] = [xs];\nconsole.log(xs.length, rows.length);\n")
	words_of(kept) == 1 and words_of(nested) == 0
}
