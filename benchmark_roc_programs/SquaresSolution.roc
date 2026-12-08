## The squares challenge's solution in Roc: how many axis-aligned squares a
## map of trees holds, every square's four corners a tree, its side at least
## 1 (benchmark_races/squares/README.md has the rule). The map is one flat
## list, row by row, with its width.
SquaresSolution :: [].{

	## The squares in a map of `width` columns, its cells row by row, each
	## whether it is a tree. Each square is counted once, from its top side:
	## for each tree at row r, column `left`, and each tree to its right in
	## the row, at column `right`, the square of side right - left is there
	## when row r + side holds trees at `left` and `right` too.
	count_squares : List(Bool), U64 -> U64
	count_squares = |cells, width| {
		var $count = 0
		for i in 0..<cells.len() {
			if tree_at(cells, i) {
				row = i // width
				left = i % width
				for right in (left + 1)..<width {
					side = right - left
					if tree_at(cells, row * width + right) {
						# The bottom corners, `side` rows down; the map holds
						# that row when its right corner is a cell.
						bottom_left = (row + side) * width + left
						bottom_right = bottom_left + side
						if
							bottom_right < cells.len()
								and tree_at(cells, bottom_left)
								and tree_at(cells, bottom_right)
								{
									$count = $count + 1
								}
					}
				}
			}
		}
		$count
	}

	## Whether the cell at `place` is a tree; a place off the map crashes.
	## Private by convention: only `count_squares` reads a map so.
	tree_at : List(Bool), U64 -> Bool
	tree_at = |cells, place|
		match cells.get(place) {
			Ok(tree) => tree
			Err(_) => crash "squares: a read outside the map"
		}

	## Two rows of three trees: two squares of side 1, and none of side 2,
	## whose bottom row the map doesn't hold.
	expect count_squares([True, True, True, True, True, True], 3) == 2

	## A full 3 by 3 map: four squares of side 1 and one of side 2.
	expect count_squares([True, True, True, True, True, True, True, True, True], 3) == 5
}
