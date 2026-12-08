app [race_bytes] { pf: platform "wasm_platform/main.roc" }

# The Nibble machine race in Roc as a WebAssembly module (NibbleMachine.roc,
# which nibble_machine.roc shares), on the Roc wasm races' platform. Its host
# reads N, the count of rounds, from the module's WASI arguments, so nothing of
# the race is known when Roc compiles it, and writes the bytes this answers
# to stdout: the lines nibble_machine.roc prints, as benchmark_races/run_nibble_race.shale checks.
import NibbleMachine

## The race's lines as the bytes the host writes.
race_bytes : List(U64) -> List(U8)
race_bytes = |numbers| {
	rounds = match numbers {
		[given] if given >= 1 => given
		_ => crash "usage: nibble N, N at least 1"
	}
	var $total = 0
	var $wrong = 0
	var $first = 0
	for round in 0..<rounds {
		var $count = 0
		for bits in 0..<NibbleMachine.point_count {
			if NibbleMachine.is_accepted(bits) {
				$count = $count + 1
			}
		}
		if round == 0 {
			$first = $count
		}
		if $count != NibbleMachine.wanted_count {
			$wrong = $wrong + 1
		}
		$total = $total + $count
	}
	verdict = if $wrong == 0 {
		"PASS"
	} else {
		"FAIL: ${$wrong.to_str()} rounds counted another number"
	}
	race_lines = [
		"f is 1 at ${$first.to_str()} of ${NibbleMachine.point_count.to_str()} points\n",
		"${rounds.to_str()} rounds, ${$total.to_str()} points where f is 1 in all\n",
		"${verdict}\n",
	]
	Str.join_with(race_lines, "").to_utf8()
}
