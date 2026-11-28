# sat_backtrack.roc: x86/kernels/sat_backtrack.js in Roc, `st` a record of
# lists handed through pick and backtrack and back, its loops `var` and
# `while`, so the shapes match. An activity is held as sixteen times the
# JS's, a whole number, which orders the heap the same; a position that is
# absent is `vars`, which no position is; `x >> 1` is `x // 2`.
# Each size comes from the command line, in the order of the JS file's
# `const` lines, so nothing of the work is known when Roc compiles it: Roc
# runs at compile time any call whose arguments are all known then.

size_given : List(Str), U64 -> U64
size_given = |arguments, place|
	match arguments.get(place) {
		Ok(word) =>
			match U64.from_str(word) {
				Ok(given) => given
				Err(_) => crash "usage: give the kernel's sizes as whole numbers"
			}
		Err(_) => crash "usage: give the kernel's sizes"
	}

item_at : List(U64), U64 -> U64
item_at = |items, place|
	match items.get(place) {
		Ok(item) => item
		Err(_) => crash "no item at ${place.to_str()}"
	}

item_set : List(U64), U64, U64 -> List(U64)
item_set = |items, place, item| items.set(place, item) ?? crash "no item to set at ${place.to_str()}"

Order : { num_vars : U64, activity : List(U64), heap : List(U64), hpos : List(U64), heap_len : U64, phase : List(U64), value : List(U64), trail : List(U64) }

## Whether `a` (score `sa`) goes above `b` (score `sb`) in the heap.
above : U64, U64, U64, U64 -> Bool
above = |sa, a, sb, b| sa > sb or (sa == sb and a < b)

pick : Order -> { st : Order, picked : U64 }
pick = |st| {
	{ num_vars, activity, heap, hpos, heap_len, phase, value, trail } = st
	absent = num_vars
	var $heap = heap
	var $hpos = hpos
	var $len = heap_len
	var $picked = num_vars
	while $picked == num_vars and $len > 0 {
		root = item_at($heap, 0)
		$len = $len - 1
		$hpos = item_set($hpos, root, absent)
		if $len > 0 {
			moved = item_at($heap, $len)
			$heap = item_set($heap, 0, moved)
			$hpos = item_set($hpos, moved, 0)
			var $i = 0
			var $down = Bool.True
			while $down {
				left = 2 * $i + 1
				if left >= $len {
					$down = Bool.False
				} else {
					right = left + 1
					lv = item_at($heap, left)
					var $best = left
					if right < $len {
						rv = item_at($heap, right)
						if above(item_at(activity, rv), rv, item_at(activity, lv), lv) {
							$best = right
						}
					}
					bv = item_at($heap, $best)
					if above(item_at(activity, bv), bv, item_at(activity, moved), moved) {
						$heap = item_set(item_set($heap, $i, bv), $best, moved)
						$hpos = item_set(item_set($hpos, bv, $i), moved, $best)
						$i = $best
					} else {
						$down = Bool.False
					}
				}
			}
		}
		if item_at(value, 2 * root) == 0 {
			$picked = root
		}
	}
	{ st: { num_vars, activity, heap: $heap, hpos: $hpos, heap_len: $len, phase, value, trail }, picked: $picked }
}

backtrack : Order, U64, U64 -> Order
backtrack = |st, start, end| {
	{ num_vars, activity, heap, hpos, heap_len, phase, value, trail } = st
	absent = num_vars
	var $heap = heap
	var $hpos = hpos
	var $phase = phase
	var $len = heap_len
	var $k = start
	while $k < end {
		lit = item_at(trail, $k)
		v = lit // 2
		$phase = item_set($phase, v, lit.bitwise_and(1))
		if item_at($hpos, v) == absent {
			$heap = item_set($heap, $len, v)
			$hpos = item_set($hpos, v, $len)
			score = item_at(activity, v)
			var $i = $len
			$len = $len + 1
			while $i > 0 {
				parent = ($i - 1) // 2
				pv = item_at($heap, parent)
				if above(score, v, item_at(activity, pv), pv) {
					$heap = item_set(item_set($heap, $i, pv), parent, v)
					$hpos = item_set(item_set($hpos, pv, $i), v, parent)
					$i = parent
				} else {
					$i = 0
				}
			}
		}
		$k = $k + 1
	}
	{ num_vars, activity, heap: $heap, hpos: $hpos, heap_len: $len, phase: $phase, value, trail }
}

next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

main! = |arguments| {
	vars = size_given(arguments, 0)
	decided = size_given(arguments, 1)
	followed = size_given(arguments, 2)
	rounds = size_given(arguments, 3)
	var $seed = 2026
	var $activity = []
	var $trail = []
	var $v = 0
	while $v < vars {
		$seed = next_seed($seed)
		$activity = $activity.append($seed % 1000)
		$trail = $trail.append(2 * $v)
		$v = $v + 1
	}
	var $st = backtrack(
		{ num_vars: vars, activity: $activity, heap: List.repeat(0, vars), hpos: List.repeat(vars, vars), heap_len: 0, phase: List.repeat(1, vars), value: List.repeat(0, 2 * vars), trail: $trail },
		0,
		vars,
	)
	var $total = 0
	var $r = 0
	while $r < rounds {
		var $t = 0
		var $d = 0
		while $d < decided {
			chosen = pick($st)
			$st = chosen.st
			$seed = next_seed($seed)
			$st = { ..$st, trail: item_set($st.trail, $t, 2 * chosen.picked + $seed.bitwise_and(1)) }
			$t = $t + 1
			var $f = 0
			while $f < followed {
				$seed = next_seed($seed)
				$st = { ..$st, trail: item_set($st.trail, $t, (2 * chosen.picked + 2 + $seed) % (2 * vars)) }
				$t = $t + 1
				$f = $f + 1
			}
			$d = $d + 1
		}
		$st = backtrack($st, 0, $t)
		$total = ($total + item_at($st.heap, 1) + item_at($st.heap, $st.heap_len - 1) + item_at($st.phase, $seed % vars)) % 1000000007
		$r = $r + 1
	}
	echo!("${$total.to_str()}\n")
	Ok({})
}
