# sat_watch.roc: x86/kernels/sat_watch.js in Roc, `st` a record of lists
# handed through propagate, push_watch and cancel_until and back, its loops
# `var` and `while`, so the shapes match. `x >> 1` is `x // 2`.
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

Search : {
	arena : List(U64),
	watches : Watches,
	value : List(U64),
	level : List(U64),
	reason : List(U64),
	trail : List(U64),
	trail_lim : List(U64),
	phase : List(U64),
	dl : U64,
	trail_len : U64,
	qhead : U64,
	propagations : U64,
}

assign : Search, U64, U64, U64 -> Search
assign = |st, lit, from, dl| {
	v = lit // 2
	{
		..st,
		value: item_set(item_set(st.value, lit, 1), lit.bitwise_xor(1), 2),
		level: item_set(st.level, v, dl),
		reason: item_set(st.reason, v, from),
		trail: item_set(st.trail, st.trail_len, lit),
		trail_len: st.trail_len + 1,
	}
}

cancel_until : Search, U64 -> Search
cancel_until = |st, lvl| {
	start = if st.dl > lvl {
		item_at(st.trail_lim, lvl)
	} else {
		st.trail_len
	}
	var $value = st.value
	var $phase = st.phase
	var $i = st.trail_len
	while $i > start {
		$i = $i - 1
		lit = item_at(st.trail, $i)
		$value = item_set(item_set($value, lit, 0), lit.bitwise_xor(1), 0)
		$phase = item_set($phase, lit // 2, lit.bitwise_and(1))
	}
	dl = if st.dl < lvl {
		st.dl
	} else {
		lvl
	}
	{ ..st, value: $value, phase: $phase, trail_len: start, dl, qhead: start }
}

propagate : Search, U64 -> { st : Search, confl : U64 }
propagate = |st, dl| {
	{ arena, watches, value, level, reason, trail, trail_lim, phase, dl: st_dl, trail_len, qhead, propagations } = st
	var $arena = arena
	var $watches = watches
	var $value = value
	var $level = level
	var $reason = reason
	var $trail = trail
	var $trail_len = trail_len
	var $qhead = qhead
	var $props = propagations
	var $confl = 0
	while $qhead < $trail_len {
		p = item_at($trail, $qhead)
		$qhead = $qhead + 1
		$props = $props + 1
		false_lit = p.bitwise_xor(1)
		base = item_at($watches.wofs, p)
		nw = item_at($watches.wlen, p)
		var $pool = $watches.pool
		$watches = { ..$watches, pool: [] }
		var $i = 0
		var $j = 0
		while $i < nw {
			blocker = item_at($pool, base + 2 * $i)
			c = item_at($pool, base + 2 * $i + 1)
			$i = $i + 1
			if item_at($value, blocker) == 1 {
				$pool = item_set(item_set($pool, base + 2 * $j, blocker), base + 2 * $j + 1, c)
				$j = $j + 1
			} else {
				l0 = item_at($arena, c + 2)
				l1 = item_at($arena, c + 3)
				var $first = l0
				if l0 == false_lit {
					$arena = item_set(item_set($arena, c + 2, l1), c + 3, false_lit)
					$first = l1
				}
				first = $first
				if first != blocker and item_at($value, first) == 1 {
					$pool = item_set(item_set($pool, base + 2 * $j, first), base + 2 * $j + 1, c)
					$j = $j + 1
				} else {
					end = c + 2 + item_at($arena, c).bitwise_and(268435455)
					var $k = c + 4
					while $k < end and item_at($value, item_at($arena, $k)) == 2 {
						$k = $k + 1
					}
					if $k < end {
						lk = item_at($arena, $k)
						$arena = item_set(item_set($arena, c + 3, lk), $k, false_lit)
						$watches = push_watch({ ..$watches, pool: $pool }, lk.bitwise_xor(1), first, c)
						$pool = $watches.pool
						$watches = { ..$watches, pool: [] }
					} else {
						$pool = item_set(item_set($pool, base + 2 * $j, first), base + 2 * $j + 1, c)
						$j = $j + 1
						if item_at($value, first) == 2 {
							$confl = c
							$qhead = $trail_len
							while $i < nw {
								$pool = item_set(item_set($pool, base + 2 * $j, item_at($pool, base + 2 * $i)), base + 2 * $j + 1, item_at($pool, base + 2 * $i + 1))
								$i = $i + 1
								$j = $j + 1
							}
						} else {
							$value = item_set(item_set($value, first, 1), first.bitwise_xor(1), 2)
							$level = item_set($level, first // 2, dl)
							$reason = item_set($reason, first // 2, c)
							$trail = item_set($trail, $trail_len, first)
							$trail_len = $trail_len + 1
						}
					}
				}
			}
		}
		$watches = { ..$watches, pool: $pool, wlen: item_set($watches.wlen, p, $j) }
	}
	{
		st: { arena: $arena, watches: $watches, value: $value, level: $level, reason: $reason, trail: $trail, trail_lim, phase, dl: st_dl, trail_len: $trail_len, qhead: $qhead, propagations: $props },
		confl: $confl,
	}
}

next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

formula : Search, U64, U64 -> Search
formula = |st, vars, clauses| {
	var $arena = st.arena
	var $watches = st.watches
	var $seed = 12345
	var $c = 0
	while $c < clauses {
		$seed = next_seed($seed)
		a = $seed % vars
		$seed = next_seed($seed)
		b = (a + 1 + $seed % (vars - 1)) % vars
		$seed = next_seed($seed)
		var $d = $seed % vars
		while $d == a or $d == b {
			$d = ($d + 1) % vars
		}
		cref = $arena.len()
		la = 2 * a + ($seed // 8).bitwise_and(1)
		lb = 2 * b + ($seed // 32).bitwise_and(1)
		ld = 2 * $d + ($seed // 128).bitwise_and(1)
		$arena = $arena.append(3).append(0).append(la).append(lb).append(ld)
		$watches = push_watch($watches, la.bitwise_xor(1), lb, cref)
		$watches = push_watch($watches, lb.bitwise_xor(1), la, cref)
		$c = $c + 1
	}
	{ ..st, arena: $arena, watches: $watches }
}

main! = |arguments| {
	vars = size_given(arguments, 0)
	ratio = size_given(arguments, 1)
	decisions = size_given(arguments, 2)
	backjump = size_given(arguments, 3)
	var $st = formula(
		{
			arena: [0],
			watches: { pool: List.repeat(0, 8), wofs: List.repeat(0, 2 * vars), wlen: List.repeat(0, 2 * vars), wcap: List.repeat(0, 2 * vars) },
			value: List.repeat(0, 2 * vars),
			level: List.repeat(0, vars),
			reason: List.repeat(0, vars),
			trail: List.repeat(0, vars),
			trail_lim: List.repeat(0, vars),
			phase: List.repeat(1, vars),
			dl: 0,
			trail_len: 0,
			qhead: 0,
			propagations: 0,
		},
		vars,
		ratio * vars,
	)
	var $seed = 777
	var $v = 0
	var $conflicts = 0
	var $assigned = 0
	var $r = 0
	while $r < decisions {
		if $st.trail_len == vars {
			$st = cancel_until($st, 0)
		}
		while item_at($st.value, 2 * $v) != 0 {
			$v = ($v + 1) % vars
		}
		$seed = next_seed($seed)
		var $sign = item_at($st.phase, $v)
		if $seed % 8 == 0 {
			$sign = $sign.bitwise_xor(1)
		}
		$st = { ..$st, trail_lim: item_set($st.trail_lim, $st.dl, $st.trail_len), dl: $st.dl + 1 }
		$st = assign($st, 2 * $v + $sign, 0, $st.dl)
		propagated = propagate($st, $st.dl)
		$st = propagated.st
		if propagated.confl != 0 {
			$conflicts = $conflicts + 1
			$st = cancel_until(
				$st,
				if $st.dl > backjump {
					$st.dl - backjump
				} else {
					0
				},
			)
		}
		$assigned = $assigned + $st.trail_len
		$r = $r + 1
	}
	echo!("${($st.propagations + $conflicts * 1000 + $assigned * 7 + $st.watches.pool.len()).to_str()}\n")
	Ok({})
}
