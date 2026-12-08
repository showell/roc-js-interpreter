# The squares challenge's examples in Roc: an app that reads each argument as
# a map, its rows apart by newlines, and prints its count of squares, one
# line a map. Its expects hold the ten example maps to the counts the puzzle
# states for them.
import SquaresSolution

## A map's cells, row by row, each whether it is a tree.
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

## A map's width: the length of its first row.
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
squares_in = |text| SquaresSolution.count_squares(cells_of(text), width_of(text))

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

# The maps come from the command line, so nothing of them is known when the
# program is compiled.
main! = |arguments| {
	if arguments.is_empty() {
		crash "usage: examples MAP..., each map's rows apart by newlines"
	}
	for text in arguments {
		echo!("${squares_in(text).to_str()}\n")
	}
	Ok({})
}
