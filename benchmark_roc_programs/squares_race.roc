# The squares race in Roc as an executable: an app that counts the squares in
# MAPS seeded maps, SIZE by SIZE at DENSITY% trees, the k-th from the seed
# SEED + k (k from 0), and prints one line, their total (SquaresRace.roc,
# which squares_race_wasm.roc shares). Its four numbers are its arguments:
# `race MAPS SIZE DENSITY SEED`.
import SquaresRace

## The race's number at `place` of its arguments.
race_number : List(Str), U64 -> U64
race_number = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: race MAPS SIZE DENSITY SEED, each a number"
			}
		Err(_) => crash "usage: race MAPS SIZE DENSITY SEED, each a number"
	}

# The numbers come from the command line, so nothing of the race is known
# when the program is compiled: Roc runs at compile time any call whose
# arguments are all known then.
main! = |arguments| {
	race = {
		maps: race_number(arguments, 0),
		size: race_number(arguments, 1),
		density: race_number(arguments, 2),
		seed: race_number(arguments, 3),
	}
	echo!("${SquaresRace.race_line(race)}\n")
	Ok({})
}
