# The first module Roc writes for WebAssembly: one that prints a text
# through the host and returns, every byte of it written here (Wasm.roc).
# wasm/hello.shale hands it "hello, world" and a newline.
#
#   wasm-hello "<text>"
#
# The module imports `env.print(ptr, len)`, holds the text in a data segment
# at the start of its memory, and exports that memory as `memory` and its
# one function as `main`, which prints the text. wasm/host.mjs supplies
# the import and calls `main`.
#
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so it prints the module's bytes as hex (Wasm.hex_text: two
# lowercase digits a byte, a space between) and nothing else.
# wasm/hello.shale turns the hex back into the file and runs it.
import Wasm

main! = |arguments| {
	match arguments.get(0) {
		Ok(text) => {
			bytes = Wasm.module_bytes(printing_module(text.to_utf8()))
			echo!(Wasm.hex_text(bytes))
			Ok({})
		}
		Err(_) => {
			echo!("usage: wasm-hello \"<text>\"\n")
			Err(Exit(2))
		}
	}
}

## The module whose `main` hands the host `message`'s place in memory and
## its length: the import is function 0, so `main` is function 1.
printing_module : List(U8) -> Wasm.Module
printing_module = |message| {
	types: [{ parameters: [I32, I32], results: [] }, { parameters: [], results: [] }],
	function_imports: [
		{
			module_name: "env",
			name: "print",
			type_index: 0,
		},
	],
	functions: [
		{
			type_index: 1,
			locals: [],
			instructions: [
				I32Const(0),
				I32Const(message.len().to_i32_wrap()),
				Call(0),
			],
		},
	],
	tables: [],
	memories: [{ min_pages: 1 }],
	globals: [],
	exports: [{ name: "memory", target: Memory(0) }, { name: "main", target: Function(1) }],
	element_segments: [],
	data_segments: [{ offset: 0, bytes: message }],
	function_names: [],
}

# The whole module for "hi", section by section past the version: the two
# types, the import, the function, the memory, the two exports, the code
# and the data.
expect {
	hex = Wasm.hex_text(Wasm.module_bytes(printing_module(['h', 'i'])))
	sections = [
		"00 61 73 6d 01 00 00 00",
		"01 09 02 60 02 7f 7f 00 60 00 00",
		"02 0d 01 03 65 6e 76 05 70 72 69 6e 74 00 00",
		"03 02 01 01",
		"05 03 01 00 01",
		"07 11 02 06 6d 65 6d 6f 72 79 02 00 04 6d 61 69 6e 00 01",
		"0a 0a 01 08 00 41 00 41 02 10 00 0b",
		"0b 08 01 00 41 00 0b 02 68 69",
	]
	hex == Str.join_with(sections, " ")
}
