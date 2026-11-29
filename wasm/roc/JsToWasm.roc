app [main!] { js: "../../js/roc/main.roc", kava: "../../kava/roc/main.roc", x86: "../../x86/roc/main.roc" }

# Strictly typed KavaScript (kava/README.md) compiled to a WebAssembly
# module: the program is read by kava's own front end (kava.KavaProgram,
# its rules judged and its types proved), compiled to bytecode by js/roc's
# compiler from the tree kava hands on, structured (Structure.roc) and
# lowered (Lower.roc), and the module written (Wasm.roc), every byte here.
# WebAssembly compiles only typed KavaScript (Steve, 2026-11-29): plain
# JavaScript is js-x86's.
#
#   js-to-wasm [file=<name>] "<program>"           # the module
#   js-to-wasm [file=<name>] "<program>" counted   # counting its blocks (Counter)
#
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so it prints the module's bytes as hex (Wasm.hex_text) and nothing
# else; wasm/programs.shale turns the hex back into the .wasm file, as
# x86/'s scripts do for js-x86. A program kava refuses ends with a line
# `js-to-wasm: kava: <why> (line <l>, column <c>)` and exit 1; one with a
# place kava's types leave unknown (an untyped parameter, a local whose
# values disagree) with `js-to-wasm: refused: <what>: type it ...`; and one
# the lowering refuses with `js-to-wasm: refused: <what> (code <k>,
# instruction <place>)`. `file=` names the file kava's messages give
# (`program.kava` unless named).
import js.Ast
import kava.KavaProgram
import kava.KavaTyping
import Counter
import Lower
import Wasm

main! = |arguments| {
	(file, rest) = match arguments.first() {
		Ok(named) if named.starts_with("file=") => (named.drop_prefix("file="), arguments.drop_first(1))
		_ => ("program.kava", arguments)
	}
	match (rest.get(0), rest.get(1), rest.len()) {
		(Ok(src), _, 1) => write_module!({ file, text: src }, |made| made)
		(Ok(src), Ok("counted"), 2) => write_module!({ file, text: src }, Counter.counted_module)
		_ => {
			echo!("usage: js-to-wasm [file=<name>] \"<program>\" [counted]")
			Err(Exit(2))
		}
	}
}

## The module of the program, through `finish`, printed as hex, or the line
## that says why there is none.
write_module! : { file : Str, text : Str }, (Wasm.Module -> Wasm.Module) => Try({}, [Exit(I8)])
write_module! = |given, finish| {
	made = match typed_tree(given) {
		Ok(tree) => Lower.tree_module(tree)
		Err(why) => Err(why)
	}
	match made {
		Ok(lowered) => {
			bytes = Wasm.module_bytes(finish(lowered))
			echo!(Wasm.hex_text(bytes))
			Ok({})
		}
		Err(why) => {
			echo!("js-to-wasm: ${why}")
			Err(Exit(1))
		}
	}
}

## The tree of a program kava read and proved typed, or why there is none:
## kava's refusal in its own words, or the first place its types leave
## unknown.
typed_tree : { file : Str, text : Str } -> Try(Ast.Program, Str)
typed_tree = |{ file, text }| {
	placed = |fault| "${fault.why} (line ${fault.line.to_str()}, column ${fault.column.to_str()})"
	read = match KavaProgram.read({ file, text, claims: Checked, additions: EnforcedOnly }) {
		Ok(found) => found
		Err(fault) => return Err("kava: ${placed(fault)}")
	}
	match KavaTyping.compile_refusal(read.typing) {
		Ok({}) => {}
		Err(fault) => return Err("kava: ${placed(fault)}")
	}
	match read.found.takes.first() {
		Ok(take) => return Err("kava: `take` isn't compiled yet (line ${take.line.to_str()}, column ${take.column.to_str()})")
		Err(ListWasEmpty) => {}
	}
	match first_unknown(read.tree, read.typing) {
		Ok(unknown) => Err("refused: ${placed(unknown)}")
		Err(NoneUnknown) => Ok(read.tree)
	}
}

## A place kava's types leave unknown, and the fix.
Unknown : { why : Str, line : U64, column : U64 }

## The first place, in the text's order, that kava's types leave unknown
## and wasm needs a type for: a function's untyped parameter (its
## signature's place), or a `let`, `const` or `for...of` name kava proved
## no type for (its name's place).
first_unknown : Ast.Program, KavaTyping.Proved -> Try(Unknown, [NoneUnknown])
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
				Name if !proved.bindings.contains(at) => {
					fix = "type it (`${name}: number`, or the type it holds)"
					Ok({ why: "`${name}` has no type kava proves: ${fix}", line: at.line, column: at.column })
				}
				# A program with no type isn't walked, so its functions have no
				# signatures at all.
				Function if !proved.signatures.contains(at) => {
					fix = "type each (`n: number`, or the type it holds)"
					Ok({ why: "`${name}`'s parameters have no type: ${fix}", line: at.line, column: at.column })
				}
				_ => Err(Proved)
			},
	)
	earliest = parameters.concat(names).fold(
		Err(NoneUnknown),
		|found, unknown|
			match found {
				Ok(first) if first.line < unknown.line or (first.line == unknown.line and first.column <= unknown.column) => found
				_ => Ok(unknown)
			},
	)
	earliest
}

## A name a declaration binds, by its place.
Declared : { name : Str, at : Ast.Where, what : [Name, Function] }

## Each name the statements' `let`s, `const`s and `for...of`s bind, in their
## functions' bodies too, by its place: those kava's types must prove. A
## function given to a `const` has its signature instead, and a class's own
## parts (`#methods C`) are no program's names. A pattern's names are
## absent from kava's types, so each is one with none.
declared_names : List(Ast.Statement) -> List(Declared)
declared_names = |statements| statements.join_map(statement_names)

statement_names : Ast.Statement -> List(Declared)
statement_names = |statement| match statement {
	Declare(_, declarators) => declarators.join_map(declarator_names)
	FunctionDeclaration(boxed, _) => function_declared(boxed.unbox())
	If(_, yes, no) => statement_names(yes).concat(statement_names(no))
	While(loop) => statement_names(loop.body)
	For(loop) => statement_names(loop.init).concat(statement_names(loop.body))
	ForOf(loop) => pattern_declared(loop.pattern, loop.at).concat(statement_names(loop.body))
	BlockStatement(block) => declared_names(block.statements)
	Switch(switch) => switch.cases.join_map(|case| declared_names(case.statements))
	Labelled(_, inner) => statement_names(inner)
	_ => []
}

declarator_names : Ast.Declarator -> List(Declared)
declarator_names = |{ pattern, init, at }| match (pattern, init) {
	(Leaf(ToName(name, _, _)), _) if name.starts_with("#") => []
	(_, Initialized(Function(boxed))) => function_declared(boxed.unbox())
	_ => pattern_declared(pattern, at)
}

pattern_declared : Ast.Pattern, Ast.Where -> List(Declared)
pattern_declared = |pattern, at| match pattern {
	Leaf(ToName(name, _, place)) => [{ name, at: place, what: Name }]
	_ => [{ name: "a pattern's name", at, what: Name }]
}

## A function with parameters, whose signature kava's types must hold, and
## the names its body binds.
function_declared : Ast.FunctionDefinition -> List(Declared)
function_declared = |definition| {
	inside = declared_names(definition.statements)
	if definition.parameters.is_empty() {
		inside
	} else {
		[{ name: definition.name, at: definition.at, what: Function }].concat(inside)
	}
}
