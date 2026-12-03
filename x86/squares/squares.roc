# The squares challenge in Roc: how many axis-aligned squares a map of trees
# holds, every square's four corners a tree (`#`), its side at least 1. Only
# the corners matter; tilted squares don't count (README.md).
#
# Each argument is a map, its rows apart by newlines; the program prints one
# line a map, its count. The expects below hold the ten example maps to the
# counts the puzzle states for them.

## A map's rows read from its text, a row a line, each cell whether it is a
## tree.
## Blank lines are skipped, so a map may end with a newline. Each list
## starts at its size: the rows at the count of lines, and a row at the
## width of the row before it (every row of a map is as wide).
rows_of : Str -> List(List(Bool))
rows_of = |text| {
	bytes = text.to_utf8()
	var $lines = 1
	for byte in bytes {
		if byte == '\n' {
			$lines = $lines + 1
		}
	}
	var $rows = List.with_capacity($lines)
	var $row = []
	for byte in bytes {
		if byte == '\n' {
			width = $row.len()
			if width > 0 {
				$rows = $rows.append($row)
			}
			$row = List.with_capacity(width)
		} else {
			$row = $row.append(byte == '#')
		}
	}
	if $row.is_empty() {
		$rows
	} else {
		$rows.append($row)
	}
}

## Whether the cell at `row`, `column` is a tree; a cell off the map isn't.
tree_at : List(List(Bool)), { row : U64, column : U64 } -> Bool
tree_at = |rows, { row, column }|
	match rows.get(row) {
		Ok(cells) =>
			match cells.get(column) {
				Ok(tree) => tree
				Err(_) => False
			}
		Err(_) => False
	}

## The squares in the map. Each square is counted once, from its top side:
## for each row and each pair of trees in it, c1 < c2, the side is
## d = c2 - c1, and the square is there when row + d holds trees at c1 and
## c2 too.
squares : List(List(Bool)) -> U64
squares = |rows| {
	height = rows.len()
	var $count = 0
	for row in 0..<height {
		width = match rows.get(row) {
			Ok(cells) => cells.len()
			Err(_) => 0
		}
		for left in 0..<width {
			if tree_at(rows, { row, column: left }) {
				for right in (left + 1)..<width {
					if tree_at(rows, { row, column: right }) {
						below = row + (right - left)
						bottom_left = tree_at(rows, { row: below, column: left })
						bottom_right = tree_at(rows, { row: below, column: right })
						if below < height and bottom_left and bottom_right {
							$count = $count + 1
						}
					}
				}
			}
		}
	}
	$count
}

## The squares in a map's text.
squares_in : Str -> U64
squares_in = |text| squares(rows_of(text))

## Example 1: the four corners of a 5 by 5 map, one square.
expect squares_in("#...#\n.....\n.....\n.....\n#...#") == 1

## Example 2: one square of side 3, off the edges.
expect squares_in(".#..#\n.....\n.....\n.#..#\n.....") == 1

## Example 3: one square of side 1.
expect squares_in(".....\n.....\n.##..\n.##..\n.....") == 1

## Example 4: a crowded map, 15 trees, with one square.
expect squares_in("#.###\n.##.#\n##.##\n.#.#.\n.##.#") == 1

## Example 5: an outer square and an inner one, two squares.
expect squares_in("#..#\n.##.\n.##.\n#..#") == 2

## Example 6: a square of side 4 and one of side 2 in its corner.
expect squares_in("#...#\n.....\n..#.#\n.....\n#.#.#") == 2

## Example 7: two squares of side 4, apart by 2 columns and 2 rows.
expect squares_in("#...#..\n.......\n..#...#\n.......\n#...#..\n.......\n..#...#") == 2

## Example 8: two squares of side 1.
expect squares_in(".##..\n.##.#\n.....\n#.##.\n..##.") == 2

## Example 9: nine trees, four squares of side 2 and one of side 4; the
## tilted square of the four midpoints doesn't count.
expect squares_in("#.#.#\n.....\n#.#.#\n.....\n#.#.#") == 5

## Example 10: a full 5 by 5 map, 16 + 9 + 4 + 1 squares of sides 1 to 4.
expect squares_in("#####\n#####\n#####\n#####\n#####") == 30

## A seeded map's rows, `size` by `size`: each cell a tree when the
## Park-Miller generator's next draw (seed * 48271 mod 2^31 - 1), mod 100, is
## under `density`, as x86/squares/maps.shale's `generated` draws them.
seeded_rows : {
	size : U64,
	density : U64,
	seed : U64,
} -> List(List(Bool))
seeded_rows = |{ size, density, seed }| {
	var $draw = seed
	var $rows = List.with_capacity(size)
	for _ in 0..<size {
		var $row = List.with_capacity(size)
		for _ in 0..<size {
			$draw = ($draw * 48271) % 2147483647
			$row = $row.append($draw % 100 < density)
		}
		$rows = $rows.append($row)
	}
	$rows
}

## At 100% every draw is a tree, so a seeded 5 by 5 map is example 10's full
## map, 30 squares.
expect {
	full = seeded_rows({
		size: 5,
		density: 100,
		seed: 1,
	})
	squares(full) == 30
}

## The race's number at `place` of its arguments.
race_number : List(Str), U64 -> U64
race_number = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: squares race MAPS SIZE DENSITY SEED, each a number"
			}
		Err(_) => crash "usage: squares race MAPS SIZE DENSITY SEED, each a number"
	}

## The race's one line: the squares in `maps` seeded maps, the k-th from the
## seed `seed + k`, as squares.kava's race prints it.
race_line : {
	maps : U64,
	size : U64,
	density : U64,
	seed : U64,
} -> Str
race_line = |{ maps, size, density, seed }| {
	var $total = 0
	for k in 0..<maps {
		$total = $total + squares(seeded_rows({ size, density, seed: seed + k }))
	}
	map_count = maps.to_str()
	side = size.to_str()
	percent = density.to_str()
	total = $total.to_str()
	"${map_count} maps of ${side} by ${side} at ${percent}% trees: ${total} squares"
}

## Two full 5 by 5 maps hold 30 squares each.
expect {
	line = race_line({
		maps: 2,
		size: 5,
		density: 100,
		seed: 1,
	})
	line == "2 maps of 5 by 5 at 100% trees: 60 squares"
}

# The maps come from the command line, each an argument, so nothing of them
# is known when the program is compiled: Roc runs at compile time any call
# whose arguments are all known then. `squares race MAPS SIZE DENSITY SEED`
# counts seeded maps instead, as x86/squares.shale races it.
main! = |arguments| {
	if arguments.is_empty() {
		crash "usage: squares MAP..., each map's rows apart by newlines"
	}
	if arguments.get(0) == Ok("race") {
		race = {
			maps: race_number(arguments, 1),
			size: race_number(arguments, 2),
			density: race_number(arguments, 3),
			seed: race_number(arguments, 4),
		}
		echo!("${race_line(race)}\n")
	} else {
		for text in arguments {
			echo!("${squares_in(text).to_str()}\n")
		}
	}
	Ok({})
}
