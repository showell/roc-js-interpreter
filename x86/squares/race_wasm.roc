app [race_bytes] { pf: platform "../roc_wasm_race_platform/main.roc" }

# The squares race in Roc as a WebAssembly module (Race.roc, which race.roc
# shares), on the Roc wasm races' platform. Its host reads the race's four
# numbers from the module's WASI arguments, `MAPS SIZE DENSITY SEED`, and
# writes the line this answers to stdout, so nothing of the race is known
# when Roc compiles it.
import Race

## The race's line, and a newline, as the bytes the host writes.
race_bytes : List(U64) -> List(U8)
race_bytes = |numbers|
	match numbers {
		[maps, size, density, seed] => {
			line = Race.race_line({ maps, size, density, seed })
			"${line}\n".to_utf8()
		}
		_ => crash "usage: race MAPS SIZE DENSITY SEED, each a number"
	}
