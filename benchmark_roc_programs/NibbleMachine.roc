## The Nibble machine race, benchmark_races/nibble/nibble.js, in Roc, shared by its two
## entries: nibble_machine.roc, an app on Roc's default platform built to an
## executable, and nibble_machine_wasm.roc, an app on wasm_platform/ beside
## it built to a WebAssembly module. Each reads the count of rounds where it
## runs and runs its rounds on `is_accepted`, the same loop in each (in
## nibble_machine.roc's `main!` as it was before the split, so its machine
## code is the same as before, which a function of the loop here changed). The Nibble
## machine is one function, f : {0,1}^14 -> {0,1}, run over all 16,384 points
## N times. `step` and `f` are cook-levin-riff's roc/Fourteen.roc, which
## nibble.js was written from: the 14 bits are a number below 2^14, the top
## 2 bits the input, where AX starts, and the low 12 the program, six lines
## of two bits, line 1 the highest pair (nada 00, zero 01, decr 10, mod2 11).
## Each round counts the points where f is 1, which is 5,596.
NibbleMachine :: [].{

	## The points f runs over, each round: every number below 2^14.
	point_count : U64
	point_count = 16384

	## The points where f is 1, as the C's cross-check counts.
	wanted_count : U64
	wanted_count = 5596

	## A Nibble machine's run: still going, with AX, or done.
	Run : [Going(U64), Accepted, Rejected]

	## One line: `zero` accepts at 0, `decr` rejects at 0 or takes 1 from AX,
	## `mod2` keeps AX's low bit, `nada` does nothing. A run that is done stays
	## done.
	step : Run, U64 -> Run
	step = |run, operation|
		match run {
			Going(ax) =>
				if operation == 1 and ax == 0 {
					Accepted
				} else if operation == 2 and ax == 0 {
					Rejected
				} else if operation == 2 {
					Going(ax - 1)
				} else if operation == 3 {
					Going(ax % 2)
				} else {
					run
				}
			Accepted | Rejected => run
		}

	## f itself: true when the program accepts the input. A run that gets past
	## line 6 still going rejects.
	is_accepted : U64 -> Bool
	is_accepted = |bits| {
		input = bits // 4096
		program = bits % 4096
		# Each line's two bits, line 1 first: 4^5, 4^4, ... 4^0.
		places = [1024, 256, 64, 16, 4, 1]
		places.fold(Going(input), |run, place| step(run, (program // place) % 4)) == Accepted
	}

}
