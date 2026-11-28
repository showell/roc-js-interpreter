app [main!] { js: "../../js/roc/main.roc" }

# A program's control as WebAssembly would structure it: the program is
# parsed and compiled to bytecode by js/roc's own front end, then each
# function's code is structured (Structure.roc) and printed, a line a code,
# `code <n>: <words>` as Structure.text spells them, or the code's refusal.
#
#   wasm-structure "<program>"
#
# A program the parser or the compiler refuses ends with a line
# `wasm-structure: <why>` and exit 1.
import js.Compile
import js.Parser
import Structure

main! = |arguments| {
	match arguments.get(0) {
		Ok(src) =>
			match lines_of(src) {
				Ok(text) => {
					echo!(text)
					Ok({})
				}
				Err(why) => {
					echo!("wasm-structure: ${why}")
					Err(Exit(1))
				}
			}
		Err(_) => {
			echo!("usage: wasm-structure \"<program>\"")
			Err(Exit(2))
		}
	}
}

## Each code's structure, a line a code, or why the program has no bytecode.
lines_of : Str -> Try(Str, Str)
lines_of = |src| {
	tree = match Parser.program_of(src, Core) {
		Ok(parsed) => parsed
		Err(fault) => {
			place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
			return Err("${fault.why} (${place})")
		}
	}
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(Unsupported(why)) => return Err(why)
	}
	var $lines = []
	for index in 0..<program.codes.len() {
		code = program.codes.get(index) ?? crash "wasm-structure: a code the program has"
		said = Structure.refusal_or_text(Structure.structured_items(code.ops))
		$lines = $lines.append("code ${index.to_str()}: ${said}")
	}
	Ok(Str.join_with($lines, "\n"))
}
