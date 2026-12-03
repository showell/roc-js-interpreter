# The squares challenge in Roc: how many axis-aligned squares a map of trees
# holds, every square's four corners a tree (`#`), its side at least 1. Only
# the corners matter; tilted squares don't count (README.md).
#
# Each argument is a map, its rows apart by newlines; the program prints one
# line a map, its count. The expects below hold the ten example maps to the
# counts the puzzle states for them.

## Whether the cell at `place` is a tree. A place off the map crashes, as
## squares.kava's read outside its array traps.
cell : List(Bool), U64 -> Bool
cell = |cells, place|
	match cells.get(place) {
		Ok(tree) => tree
		Err(_) => crash "squares: a read outside the map"
	}

## The squares in a map of `width` columns, its cells row by row, each
## whether it is a tree: squares.kava's `squares`, line for line. Each square
## is counted once, from its top side: for each tree at row r, column c1,
## and each tree to its right in the row, at c2 = c1 + side, the square is
## there when row r + side holds trees at c1 and c2 too.
squares : List(Bool), U64 -> U64
squares = |cells, width| {
	var $count = 0
	for i in 0..<cells.len() {
		if cell(cells, i) {
			row = i // width
			left = i % width
			for side in 1..<width {
				right = left + side
				if right >= width {
					break
				}
				if cell(cells, row * width + right) {
					# The bottom corners, `side` rows down; the map holds that
					# row when its right corner is a cell.
					bottom_left = (row + side) * width + left
					bottom_right = bottom_left + side
					if
						bottom_right < cells.len()
							and cell(cells, bottom_left)
							and cell(cells, bottom_right)
							{
								$count = $count + 1
							}
				}
			}
		}
	}
	$count
}

## A map's cells, row by row, each whether it is a tree: squares.kava's
## `cellsOf`.
cells_of : Str -> List(Bool)
cells_of = |text| {
	var $cells = []
	for byte in text.to_utf8() {
		if byte == '#' {
			$cells = $cells.append(True)
		} else if byte == '.' {
			$cells = $cells.append(False)
		}
	}
	$cells
}

## Each `#` a tree and each `.` not, newlines skipped.
expect cells_of("#.\n.#") == [True, False, False, True]

## A map's width, the length of its first row: squares.kava's `widthOf`.
width_of : Str -> U64
width_of = |text| {
	var $width = 0
	for byte in text.to_utf8() {
		if byte == '\n' {
			break
		}
		$width = $width + 1
	}
	$width
}

## The first row's length, whatever the rows after it.
expect width_of("#..\n.") == 3

## The squares in a map's text.
squares_in : Str -> U64
squares_in = |text| squares(cells_of(text), width_of(text))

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

## A seeded map's cells, `size` by `size`, row by row: each a tree when the
## Park-Miller generator's next draw (seed * 48271 mod 2^31 - 1), mod 100, is
## under `density`, as x86/squares/maps.shale's `generated` draws them:
## squares.kava's `seededCells`, line for line: the list starts empty and
## grows as the KavaScript's does (README.md, "The two programs side by
## side").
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

## At 100% every draw is a tree, so a seeded 5 by 5 map is example 10's full
## map, 30 squares.
expect {
	full = seeded_cells({
		size: 5,
		density: 100,
		seed: 1,
	})
	squares(full, 5) == 30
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
		$total = $total + squares(seeded_cells({ size, density, seed: seed + k }), size)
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
