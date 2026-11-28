app [main!] { js: "../../js/roc/main.roc" }

# The JavaScript subset's programs of numbers compiled to a WebAssembly
# module: the program is parsed and compiled to bytecode by js/roc's own
# front end, structured (Structure.roc) and lowered (Lower.roc), and the
# module written (Wasm.roc), every byte here.
#
#   js-to-wasm "<program>"
#
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so it prints the module's bytes as hex (Wasm.hex_text) and nothing
# else; wasm/programs.shale turns the hex back into the .wasm file, as
# x86/'s scripts do for js-x86. A program the parser or the compiler
# refuses ends with a line `js-to-wasm: <why>` and exit 1, and one the
# lowering refuses with `js-to-wasm: refused: <what> (code <k>,
# instruction <place>)`.
import Lower
import Wasm

main! = |arguments| {
	match arguments.get(0) {
		Ok(src) =>
			match Lower.module_of(src) {
				Ok(made) => {
					echo!(Wasm.hex_text(Wasm.module_bytes(made)))
					Ok({})
				}
				Err(why) => {
					echo!("js-to-wasm: ${why}")
					Err(Exit(1))
				}
			}
		Err(_) => {
			echo!("usage: js-to-wasm \"<program>\"")
			Err(Exit(2))
		}
	}
}
