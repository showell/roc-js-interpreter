# The squares race in Roc: an app that counts the squares in MAPS seeded
# maps, SIZE by SIZE at DENSITY% trees, the k-th from the seed SEED + k (k
# from 0), and prints one line, their total. Its four numbers are its
# arguments: `race MAPS SIZE DENSITY SEED`.
import Squares

## A seeded map's cells, `size` by `size`, row by row: each a tree when the
## Park-Miller generator's next draw (seed * 48271 mod 2^31 - 1), mod 100, is
## under `density`. The list starts empty and grows.
seeded_cells : {
	size : U64,
	density : U64,
	seed : U64,
} -> List(Bool)
seeded_cells = |{ size, density, seed }| {
	var $cells = []
	var $draw = seed
	cell_count = size * size
	for _ in 0..<cell_count {
		$draw = ($draw * 48271) % 2147483647
		$cells = $cells.append($draw % 100 < density)
	}
	$cells
}

## At 100% every draw is a tree, so a seeded 5 by 5 map is full: 30 squares.
expect Squares.count_squares(
	seeded_cells({
		size: 5,
		density: 100,
		seed: 1,
	}),
	5,
) == 30

## The race's line: the squares in `maps` seeded maps, the k-th from the
## seed `seed + k`.
race_line : {
	maps : U64,
	size : U64,
	density : U64,
	seed : U64,
} -> Str
race_line = |{ maps, size, density, seed }| {
	var $total = 0
	for k in 0..<maps {
		$total = $total + Squares.count_squares(
			seeded_cells({ size, density, seed: seed + k }),
			size,
		)
	}
	map_count = maps.to_str()
	side = size.to_str()
	percent = density.to_str()
	total = $total.to_str()
	"${map_count} maps of ${side} by ${side} at ${percent}% trees: ${total} squares"
}

## Two full 5 by 5 maps hold 30 squares each.
expect race_line({
	maps: 2,
	size: 5,
	density: 100,
	seed: 1,
}) == "2 maps of 5 by 5 at 100% trees: 60 squares"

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
	echo!("${race_line(race)}\n")
	Ok({})
}
