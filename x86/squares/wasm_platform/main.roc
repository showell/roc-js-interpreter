# The squares race's platform for WebAssembly: one function, the race's four
# numbers in and its line's bytes out (../race_wasm.roc).
#
# Roc links the app with host.wasm, host.c compiled by clang
# (x86/squares.shale), into a WASI command: host.c's `_start` reads the four
# numbers from its arguments, calls `roc_race` and writes the bytes to
# stdout through WASI, as js-to-wasm's modules print. `exports:` makes
# `_start` an export; nothing else of the host's is one.
platform ""
	requires {
		race_bytes : U64, U64, U64, U64 -> List(U8)
	}
	exposes []
	packages {}
	provides { "roc_race": race_for_host }
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			exports: ["_start"],
		},
	}

race_for_host : U64, U64, U64, U64 -> List(U8)
race_for_host = race_bytes
