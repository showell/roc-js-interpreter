# The platform every Roc race contestant built for WebAssembly runs on: the
# race's numbers in, as a list, and the bytes of all it prints out. Each
# race's wasm app (squares_race_wasm.roc, fibonacci_bignum_wasm.roc, ..., in
# benchmark_roc_programs/) checks it was given the count of numbers it reads.
#
# The host never builds a Roc list itself (as js/wasm/platform/'s doesn't):
# it asks the Roc for a list of the count of numbers it was given
# (`numbers_for_host`), writes them into it, and hands it to
# `race_for_host`, which consumes it. So the host knows of a list only its
# three words.
#
# Roc links the app with host.wasm, host.c compiled by clang (the race's
# script, as benchmark_races/run_squares_race.shale's `roc_wasm_built`), into a WASI command:
# host.c's `_start` reads the numbers from its arguments, calls the race
# and writes its bytes to stdout through WASI, as js-to-wasm's modules
# print. `exports:` makes `_start` an export; nothing else of the host's is
# one.
platform ""
	requires {
		race_bytes : List(U64) -> List(U8)
	}
	exposes []
	packages {}
	provides { "roc_numbers": numbers_for_host, "roc_race": race_for_host }
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			exports: ["_start"],
		},
	}

## A list of `count` zeros, for the host to write the race's numbers into.
numbers_for_host : U64 -> List(U64)
numbers_for_host = |count| List.repeat(0, count)

race_for_host : List(U64) -> List(U8)
race_for_host = race_bytes
