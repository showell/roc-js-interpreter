# sat_push.roc: x86/kernels/sat_push.js in Roc, `st` a record of lists
# handed through push_watch and back, its loops `var` and `while`, so the
# shapes match.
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

Watches : { pool : List(U64), wofs : List(U64), wlen : List(U64), wcap : List(U64) }

push_watch : Watches, U64, U64, U64 -> Watches
push_watch = |st, lit, blocker, cref| {
	{ pool, wofs, wlen, wcap } = st
	var $pool = pool
	var $wofs = wofs
	var $wcap = wcap
	n = item_at(wlen, lit)
	cap = item_at($wcap, lit)
	if n == cap {
		newcap = if 2 * cap > 4 {
			2 * cap
		} else {
			4
		}
		newofs = $pool.len()
		if n > 0 {
			oldofs = item_at($wofs, lit)
			var $i = 0
			while $i < 2 * n {
				$pool = $pool.append(item_at($pool, oldofs + $i))
				$i = $i + 1
			}
			var $f = 0
			while $f < 2 * (newcap - n) {
				$pool = $pool.append(item_at($pool, newofs + $f))
				$f = $f + 1
			}
		} else {
			var $z = 0
			while $z < 2 * newcap {
				$pool = $pool.append(item_at($pool, $z))
				$z = $z + 1
			}
		}
		$wofs = item_set($wofs, lit, newofs)
		$wcap = item_set($wcap, lit, newcap)
	}
	j = item_at($wofs, lit) + 2 * n
	$pool = item_set(item_set($pool, j, blocker), j + 1, cref)
	{ pool: $pool, wofs: $wofs, wlen: item_set(wlen, lit, n + 1), wcap: $wcap }
}

next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

main! = |arguments| {
	lits = size_given(arguments, 0)
	pushes = size_given(arguments, 1)
	rounds = size_given(arguments, 2)
	var $st = { pool: List.repeat(0, 8), wofs: List.repeat(0, lits), wlen: List.repeat(0, lits), wcap: List.repeat(0, lits) }
	var $seed = 4242
	var $total = 0
	var $r = 0
	while $r < rounds {
		$st = { pool: List.repeat(0, 8), wofs: List.repeat(0, lits), wlen: List.repeat(0, lits), wcap: List.repeat(0, lits) }
		var $k = 0
		while $k < pushes {
			$seed = next_seed($seed)
			$st = push_watch($st, $seed % lits, ($seed // 16) % lits, 1 + 5 * $k)
			$k = $k + 1
		}
		pool = $st.pool
		$total = ($total + pool.len() + item_at(pool, pool.len() - 1) + item_at($st.wlen, $seed % lits)) % 1000000007
		$r = $r + 1
	}
	echo!("${$total.to_str()}\n")
	Ok({})
}
