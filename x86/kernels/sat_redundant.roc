# sat_redundant.roc: x86/kernels/sat_redundant.js in Roc, `st` a record of
# lists handed through lit_redundant and back, its loops `var` and `while`,
# so the shapes match. The JS keeps sat.js's names; here they are spelled
# out: the arena is `clause_words`, min_clear is `marked`, stack is
# `pending_literals`, a cref is a `clause`. `1 << (lv & 31)` is a lookup in a list
# of the powers of two, and `x >> 1` is `x // 2`. JavaScript's `&` takes its
# operands to 32 bits, so the abstraction of levels is taken modulo 2^32
# here.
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

## An item written at its place, which must be in the list.
Put : { place : U64, item : U64 }

item_put : List(U64), Put -> List(U64)
item_put = |items, put| items.set(
	put.place,
	put.item,
) ?? crash "no item to set at ${put.place.to_str()}"

Graph : {
	clause_words : List(U64),
	levels : List(U64),
	reasons : List(U64),
	seen_marks : List(U64),
	pending_literals : List(U64),
	powers : List(U64),
}

## One test: the variables marked so far this conflict, the literal tested
## and the abstraction of the learnt clause's levels.
Test : {
	marked : List(U64),
	candidate : U64,
	abstract_levels : U64,
}

## lit_redundant's answer: the state, the variables marked on the way, and
## the verdict.
Walked : {
	state : Graph,
	marked : List(U64),
	redundant : Bool,
}

lit_redundant : Graph, Test -> Walked
lit_redundant = |state, test| {
	{
		clause_words,
		levels,
		reasons,
		seen_marks,
		pending_literals,
		powers,
	} = state
	var $seen_marks = seen_marks
	var $marked = test.marked
	top = $marked.len()
	var $pending_literals = pending_literals.take_first(0).append(test.candidate)
	var $next = 0
	var $redundant = Bool.True
	while $next < $pending_literals.len() and $redundant {
		literal = item_at($pending_literals, $next)
		$next = $next + 1
		clause = item_at(reasons, literal // 2)
		end = clause + 2 + item_at(clause_words, clause).bitwise_and(268435455)
		var $place = clause + 3
		while $place < end and $redundant {
			other = item_at(clause_words, $place)
			variable = other // 2
			variable_level = item_at(levels, variable)
			if item_at($seen_marks, variable) == 0 and variable_level > 0 {
				cause = item_at(reasons, variable)
				level_bit = item_at(powers, variable_level.bitwise_and(31))
				if cause != 0 and level_bit.bitwise_and(test.abstract_levels) != 0 {
					$seen_marks = item_put($seen_marks, { place: variable, item: 1 })
					$marked = $marked.append(variable)
					$pending_literals = $pending_literals.append(other)
				} else {
					$redundant = Bool.False
				}
			}
			$place = $place + 1
		}
	}
	if !$redundant {
		var $cleared = top
		while $cleared < $marked.len() {
			$seen_marks = item_put($seen_marks, { place: item_at($marked, $cleared), item: 0 })
			$cleared = $cleared + 1
		}
	}
	{
		state: {
			clause_words,
			levels,
			reasons,
			seen_marks: $seen_marks,
			pending_literals: $pending_literals,
			powers,
		},
		marked: $marked,
		redundant: $redundant,
	}
}

## The seed's next value, as the JS's next_seed gives it.
next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

## The shape of the implication graph, from the command line.
GraphShape : {
	variable_count : U64,
	decided : U64,
	level_count : U64,
}

## The implication graph: a reason clause for each variable past the first
## few that is no decision, its own literal first, then earlier variables'
## negated literals, as a reason clause's are.
graph : GraphShape -> Graph
graph = |shape| {
	{ variable_count, decided, level_count } = shape
	var $words = [0]
	var $levels = List.repeat(0, variable_count)
	var $reasons = List.repeat(0, variable_count)
	var $seed = 99
	var $variable = 0
	while $variable < variable_count {
		level = 1 + ($variable * level_count) // variable_count
		$levels = item_put($levels, { place: $variable, item: level })
		$seed = next_seed($seed)
		if $variable >= 8 and $seed % decided != 0 {
			size = 2 + ($seed // 8) % 3
			clause = $words.len()
			$words = $words.append(size).append(0).append(2 * $variable)
			var $taken = 1
			while $taken < size {
				$seed = next_seed($seed)
				back = 1 + $seed % 24
				earlier = if $variable > back {
					$variable - back
				} else {
					0
				}
				$words = $words.append(2 * earlier + 1)
				$taken = $taken + 1
			}
			$reasons = item_put($reasons, { place: $variable, item: clause })
		}
		$variable = $variable + 1
	}
	var $powers = [1]
	while $powers.len() < 32 {
		$powers = $powers.append(2 * item_at($powers, $powers.len() - 1))
	}
	{
		clause_words: $words,
		levels: $levels,
		reasons: $reasons,
		seen_marks: List.repeat(0, variable_count),
		pending_literals: [],
		powers: $powers,
	}
}

main! = |arguments| {
	variable_count = size_given(arguments, 0)
	decided = size_given(arguments, 1)
	level_count = size_given(arguments, 2)
	learnt_size = size_given(arguments, 3)
	conflicts = size_given(arguments, 4)
	var $state = graph({ variable_count, decided, level_count })
	var $seed = 31337
	var $kept = 0
	var $cleared = 0
	var $conflict = 0
	while $conflict < conflicts {
		var $learnt = []
		var $tried = 0
		while $tried < learnt_size {
			$seed = next_seed($seed)
			variable = 8 + $seed % (variable_count - 8)
			fresh = item_at($state.seen_marks, variable) == 0
			if fresh and item_at($state.reasons, variable) != 0 {
				$state = {
					..$state,
					seen_marks: item_put($state.seen_marks, { place: variable, item: 1 }),
				}
				$learnt = $learnt.append(2 * variable)
			}
			$tried = $tried + 1
		}
		$seed = next_seed($seed)
		low = $seed.bitwise_or(next_seed($seed))
		$seed = next_seed(next_seed($seed))
		abstract_levels = ($seed.bitwise_or(next_seed($seed)) * 65536 + low) % 4294967296
		var $marked = []
		for candidate in $learnt {
			walked = lit_redundant($state, { marked: $marked, candidate, abstract_levels })
			$state = walked.state
			$marked = walked.marked
			if walked.redundant {
				$kept = $kept + 1
			}
		}
		for literal in $learnt {
			$state = {
				..$state,
				seen_marks: item_put($state.seen_marks, { place: literal // 2, item: 0 }),
			}
		}
		for variable in $marked {
			$state = {
				..$state,
				seen_marks: item_put($state.seen_marks, { place: variable, item: 0 }),
			}
		}
		$cleared = $cleared + $marked.len()
		$conflict = $conflict + 1
	}
	echo!("${($kept * 100000 + $cleared).to_str()}\n")
	Ok({})
}
