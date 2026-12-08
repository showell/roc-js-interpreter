# The Nibble machine race, benchmark_races/nibble/nibble.js, in Roc, as an executable
# (NibbleMachine.roc, which nibble_machine_wasm.roc shares, holds f): it runs
# f over all 16,384 points N times and prints the same three lines as the JS,
# so benchmark_races/run_nibble_race.shale holds it the same way. Built with --opt=speed for the
# race.
import NibbleMachine

# N comes from the command line, so that nothing of the race is known when
# the program is compiled: Roc runs at compile time any call whose arguments
# are all known then.
main! = |arguments| {
	rounds = match arguments.get(0) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) if given >= 1 => given
				_ => crash "usage: nibble N, N at least 1"
			}
		Err(_) => crash "usage: nibble N, N at least 1"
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
	echo!("f is 1 at ${$first.to_str()} of ${NibbleMachine.point_count.to_str()} points\n")
	echo!("${rounds.to_str()} rounds, ${$total.to_str()} points where f is 1 in all\n")
	verdict = if $wrong == 0 {
		"PASS"
	} else {
		"FAIL: ${$wrong.to_str()} rounds counted another number"
	}
	echo!("${verdict}\n")
	Ok({})
}
