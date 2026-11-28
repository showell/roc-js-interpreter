# sat_redundant.roc: x86/kernels/sat_redundant.js in Roc, `st` a record of
# lists handed through lit_redundant and back, its loops `var` and `while`,
# so the shapes match. `1 << (lv & 31)` is a lookup in a list of the powers
# of two, and `x >> 1` is `x // 2`. JavaScript's `&` takes its operands to 32
# bits, so the abstraction of levels is taken modulo 2^32 here.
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

Graph : { arena : List(U64), level : List(U64), reason : List(U64), seen : List(U64), stack : List(U64), powers : List(U64) }

## lit_redundant's answer: the state, the variables marked on the way, and
## the verdict.
Walked : { st : Graph, min_clear : List(U64), redundant : Bool }

lit_redundant : Graph, List(U64), U64, U64 -> Walked
lit_redundant = |st, min_clear, candidate, abstract_levels| {
	{ arena, level, reason, seen, stack, powers } = st
	var $seen = seen
	var $min_clear = min_clear
	top = $min_clear.len()
	var $stack = stack.take_first(0).append(candidate)
	var $i = 0
	var $redundant = Bool.True
	while $i < $stack.len() and $redundant {
		p = item_at($stack, $i)
		$i = $i + 1
		c = item_at(reason, p // 2)
		end = c + 2 + item_at(arena, c).bitwise_and(268435455)
		var $k = c + 3
		while $k < end and $redundant {
			q = item_at(arena, $k)
			v = q // 2
			lv = item_at(level, v)
			if item_at($seen, v) == 0 and lv > 0 {
				r = item_at(reason, v)
				if r != 0 and item_at(powers, lv.bitwise_and(31)).bitwise_and(abstract_levels) != 0 {
					$seen = item_set($seen, v, 1)
					$min_clear = $min_clear.append(v)
					$stack = $stack.append(q)
				} else {
					$redundant = Bool.False
				}
			}
			$k = $k + 1
		}
	}
	if !$redundant {
		var $j = top
		while $j < $min_clear.len() {
			$seen = item_set($seen, item_at($min_clear, $j), 0)
			$j = $j + 1
		}
	}
	{ st: { arena, level, reason, seen: $seen, stack: $stack, powers }, min_clear: $min_clear, redundant: $redundant }
}

next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

main! = |arguments| {
	vars = size_given(arguments, 0)
	decided = size_given(arguments, 1)
	levels = size_given(arguments, 2)
	learnt_size = size_given(arguments, 3)
	conflicts = size_given(arguments, 4)
	var $arena = [0]
	var $level = List.repeat(0, vars)
	var $reason = List.repeat(0, vars)
	var $seed = 99
	var $v = 0
	while $v < vars {
		$level = item_set($level, $v, 1 + ($v * levels) // vars)
		$seed = next_seed($seed)
		if $v >= 8 and $seed % decided != 0 {
			size = 2 + ($seed // 8) % 3
			cref = $arena.len()
			$arena = $arena.append(size).append(0).append(2 * $v)
			var $t = 1
			while $t < size {
				$seed = next_seed($seed)
				back = 1 + $seed % 24
				u = if $v > back {
					$v - back
				} else {
					0
				}
				$arena = $arena.append(2 * u + 1)
				$t = $t + 1
			}
			$reason = item_set($reason, $v, cref)
		}
		$v = $v + 1
	}
	var $powers = []
	var $b = 0
	while $b < 32 {
		$powers = $powers.append(if $b == 0 {
			1
		} else {
			2 * item_at($powers, $b - 1)
		})
		$b = $b + 1
	}
	var $st = { arena: $arena, level: $level, reason: $reason, seen: List.repeat(0, vars), stack: [], powers: $powers }
	$seed = 31337
	var $kept = 0
	var $cleared = 0
	var $n = 0
	while $n < conflicts {
		var $learnt = []
		var $t = 0
		while $t < learnt_size {
			$seed = next_seed($seed)
			v = 8 + $seed % (vars - 8)
			if item_at($st.seen, v) == 0 and item_at($st.reason, v) != 0 {
				$st = { ..$st, seen: item_set($st.seen, v, 1) }
				$learnt = $learnt.append(2 * v)
			}
			$t = $t + 1
		}
		$seed = next_seed($seed)
		low = $seed.bitwise_or(next_seed($seed))
		$seed = next_seed(next_seed($seed))
		abstract_levels = ($seed.bitwise_or(next_seed($seed)) * 65536 + low) % 4294967296
		var $min_clear = []
		for lit in $learnt {
			walked = lit_redundant($st, $min_clear, lit, abstract_levels)
			$st = walked.st
			$min_clear = walked.min_clear
			if walked.redundant {
				$kept = $kept + 1
			}
		}
		for lit in $learnt {
			$st = { ..$st, seen: item_set($st.seen, lit // 2, 0) }
		}
		for v in $min_clear {
			$st = { ..$st, seen: item_set($st.seen, v, 0) }
		}
		$cleared = $cleared + $min_clear.len()
		$n = $n + 1
	}
	echo!("${($kept * 100000 + $cleared).to_str()}\n")
	Ok({})
}
