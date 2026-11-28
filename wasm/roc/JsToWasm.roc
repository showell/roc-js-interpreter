app [main!] { js: "../../js/roc/main.roc", x86: "../../x86/roc/main.roc" }

# The JavaScript subset's programs of numbers compiled to a WebAssembly
# module: the program is parsed and compiled to bytecode by js/roc's own
# front end, structured (Structure.roc) and lowered (Lower.roc), and the
# module written (Wasm.roc), every byte here.
#
#   js-to-wasm "<program>"           # the module
#   js-to-wasm "<program>" counted   # the module, counting its blocks (Counter)
#
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so it prints the module's bytes as hex (Wasm.hex_text) and nothing
# else; wasm/programs.shale turns the hex back into the .wasm file, as
# x86/'s scripts do for js-x86. A program the parser or the compiler
# refuses ends with a line `js-to-wasm: <why>` and exit 1, and one the
# lowering refuses with `js-to-wasm: refused: <what> (code <k>,
# instruction <place>)`.
import Counter
import Kinds
import Lower
import Wasm

main! = |arguments| {
	match (arguments.get(0), arguments.get(1), arguments.len()) {
		(Ok(src), _, 1) => write_module!(src, |made| made)
		(Ok(src), Ok("counted"), 2) => write_module!(src, Counter.counted_module)
		(Ok(src), Ok("facts"), 2) => {
			echo!(Kinds.facts_text(src))
			Ok({})
		}
		_ => {
			echo!("usage: js-to-wasm \"<program>\" [counted]")
			Err(Exit(2))
		}
	}
}

## The module of `src`, through `finish`, printed as hex, or the line that
## says why there is none.
write_module! : Str, (Wasm.Module -> Wasm.Module) => Try({}, [Exit(I8)])
write_module! = |src, finish| {
	match Lower.module_of(src) {
		Ok(made) => {
			bytes = Wasm.module_bytes(finish(made))
			echo!(Wasm.hex_text(bytes))
			Ok({})
		}
		Err(why) => {
			echo!("js-to-wasm: ${why}")
			Err(Exit(1))
		}
	}
}
