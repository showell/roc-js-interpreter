import SquaresSolution

## The squares race in Roc, shared by its two entries: squares_race.roc, an
## app on Roc's default platform built to an executable, and
## squares_race_wasm.roc, an app on wasm_platform/ beside it built to a
## WebAssembly module. Each reads the race's four numbers where it runs and
## hands them to `race_line`, so the two run every line of the race alike.
## The map is MAPS seeded maps, SIZE by SIZE at DENSITY% trees, the k-th from
## the seed SEED + k (k from 0).
SquaresRace :: [].{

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
			$total = $total + SquaresSolution.count_squares(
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

	## At 100% every draw is a tree, so a seeded 5 by 5 map is full: 30 squares.
	expect SquaresSolution.count_squares(
		seeded_cells({
			size: 5,
			density: 100,
			seed: 1,
		}),
		5,
	) == 30

	## Two full 5 by 5 maps hold 30 squares each.
	expect race_line({
		maps: 2,
		size: 5,
		density: 100,
		seed: 1,
	}) == "2 maps of 5 by 5 at 100% trees: 60 squares"
}
