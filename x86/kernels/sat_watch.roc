# sat_watch.roc: x86/kernels/sat_watch.js in Roc, `st` a record of lists
# handed through propagate, push_watch and cancel_until and back, its loops
# `var` and `while`, so the shapes match. The JS keeps sat.js's names; here
# they are spelled out: the arena is `clause_words`, the pool `watch_words`,
# wofs, wlen and wcap `offsets`, `lengths` and `capacities`, a cref a
# `clause`, dl the `decision_level`, trail_lim the `level_starts`.
# propagate reads its level from the state, as every call of the JS's
# passes `st.dl`. `x >> 1` is `x // 2`.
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

Watches : {
	watch_words : List(U64),
	offsets : List(U64),
	lengths : List(U64),
	capacities : List(U64),
}

## A watch: the list of the literal it watches, its blocker and its clause.
Watch : {
	literal : U64,
	blocker : U64,
	clause : U64,
}

push_watch : Watches, Watch -> Watches
push_watch = |state, watch| {
	{ watch_words, offsets, lengths, capacities } = state
	{ literal, blocker, clause } = watch
	var $watch_words = watch_words
	var $offsets = offsets
	var $capacities = capacities
	count = item_at(lengths, literal)
	room = item_at($capacities, literal)
	if count == room {
		new_room = if 2 * room > 4 {
			2 * room
		} else {
			4
		}
		new_offset = $watch_words.len()
		if count > 0 {
			old_offset = item_at($offsets, literal)
			var $copied = 0
			while $copied < 2 * count {
				$watch_words = $watch_words.append(item_at($watch_words, old_offset + $copied))
				$copied = $copied + 1
			}
			var $filled = 0
			while $filled < 2 * (new_room - count) {
				$watch_words = $watch_words.append(item_at($watch_words, new_offset + $filled))
				$filled = $filled + 1
			}
		} else {
			var $seeded = 0
			while $seeded < 2 * new_room {
				$watch_words = $watch_words.append(item_at($watch_words, $seeded))
				$seeded = $seeded + 1
			}
		}
		$offsets = item_put($offsets, { place: literal, item: new_offset })
		$capacities = item_put($capacities, { place: literal, item: new_room })
	}
	at = item_at($offsets, literal) + 2 * count
	$watch_words = item_put($watch_words, { place: at, item: blocker })
	$watch_words = item_put($watch_words, { place: at + 1, item: clause })
	{
		watch_words: $watch_words,
		offsets: $offsets,
		lengths: item_put(lengths, { place: literal, item: count + 1 }),
		capacities: $capacities,
	}
}

## A literal and its negation set true and false.
both_set : List(U64), U64 -> List(U64)
both_set = |values, literal| {
	once = item_put(values, { place: literal, item: 1 })
	item_put(once, { place: literal.bitwise_xor(1), item: 2 })
}

## An entry of a watch list written at its place.
KeptWatch : {
	at : U64,
	blocker : U64,
	clause : U64,
}

kept_watch_put : List(U64), KeptWatch -> List(U64)
kept_watch_put = |watch_words, entry| {
	once = item_put(watch_words, { place: entry.at, item: entry.blocker })
	item_put(once, { place: entry.at + 1, item: entry.clause })
}

Search : {
	clause_words : List(U64),
	watches : Watches,
	values : List(U64),
	levels : List(U64),
	reasons : List(U64),
	trail_literals : List(U64),
	level_starts : List(U64),
	phases : List(U64),
	decision_level : U64,
	trail_size : U64,
	queue_head : U64,
	propagations : U64,
}

## A decision: its literal, made true at the next level with no reason.
decide : Search, U64 -> Search
decide = |state, literal| {
	variable = literal // 2
	level = state.decision_level + 1
	{
		..state,
		values: both_set(state.values, literal),
		levels: item_put(state.levels, { place: variable, item: level }),
		reasons: item_put(state.reasons, { place: variable, item: 0 }),
		trail_literals: item_put(state.trail_literals, { place: state.trail_size, item: literal }),
		level_starts: item_put(
			state.level_starts,
			{ place: state.decision_level, item: state.trail_size },
		),
		decision_level: level,
		trail_size: state.trail_size + 1,
	}
}

cancel_until : Search, U64 -> Search
cancel_until = |state, level_kept| {
	start = if state.decision_level > level_kept {
		item_at(state.level_starts, level_kept)
	} else {
		state.trail_size
	}
	var $values = state.values
	var $phases = state.phases
	var $erased = state.trail_size
	while $erased > start {
		$erased = $erased - 1
		literal = item_at(state.trail_literals, $erased)
		$values = item_put($values, { place: literal, item: 0 })
		$values = item_put($values, { place: literal.bitwise_xor(1), item: 0 })
		$phases = item_put($phases, { place: literal // 2, item: literal.bitwise_and(1) })
	}
	level = if state.decision_level < level_kept {
		state.decision_level
	} else {
		level_kept
	}
	{
		..state,
		values: $values,
		phases: $phases,
		trail_size: start,
		decision_level: level,
		queue_head: start,
	}
}

propagate : Search -> { state : Search, conflict : U64 }
propagate = |state| {
	level = state.decision_level
	var $words = state.clause_words
	var $watches = state.watches
	var $values = state.values
	var $levels = state.levels
	var $reasons = state.reasons
	var $trail = state.trail_literals
	var $trail_size = state.trail_size
	var $queue_head = state.queue_head
	var $propagations = state.propagations
	var $conflict = 0
	while $queue_head < $trail_size {
		true_literal = item_at($trail, $queue_head)
		$queue_head = $queue_head + 1
		$propagations = $propagations + 1
		false_literal = true_literal.bitwise_xor(1)
		base = item_at($watches.offsets, true_literal)
		watch_count = item_at($watches.lengths, true_literal)
		var $watch_words = $watches.watch_words
		$watches = { ..$watches, watch_words: [] }
		var $read = 0
		var $kept = 0
		while $read < watch_count {
			blocker = item_at($watch_words, base + 2 * $read)
			clause = item_at($watch_words, base + 2 * $read + 1)
			$read = $read + 1
			if item_at($values, blocker) == 1 {
				$watch_words = kept_watch_put(
					$watch_words,
					{
						at: base + 2 * $kept,
						blocker,
						clause,
					},
				)
				$kept = $kept + 1
			} else {
				first_watched = item_at($words, clause + 2)
				second_watched = item_at($words, clause + 3)
				var $other = first_watched
				if first_watched == false_literal {
					$words = item_put($words, { place: clause + 2, item: second_watched })
					$words = item_put($words, { place: clause + 3, item: false_literal })
					$other = second_watched
				}
				other = $other
				if other != blocker and item_at($values, other) == 1 {
					$watch_words = kept_watch_put(
						$watch_words,
						{
							at: base + 2 * $kept,
							blocker: other,
							clause,
						},
					)
					$kept = $kept + 1
				} else {
					end = clause + 2 + item_at($words, clause).bitwise_and(268435455)
					var $scan = clause + 4
					while $scan < end and item_at($values, item_at($words, $scan)) == 2 {
						$scan = $scan + 1
					}
					if $scan < end {
						replacement = item_at($words, $scan)
						$words = item_put($words, { place: clause + 3, item: replacement })
						$words = item_put($words, { place: $scan, item: false_literal })
						moved = {
							literal: replacement.bitwise_xor(1),
							blocker: other,
							clause,
						}
						$watches = push_watch({ ..$watches, watch_words: $watch_words }, moved)
						$watch_words = $watches.watch_words
						$watches = { ..$watches, watch_words: [] }
					} else {
						$watch_words = kept_watch_put(
							$watch_words,
							{
								at: base + 2 * $kept,
								blocker: other,
								clause,
							},
						)
						$kept = $kept + 1
						if item_at($values, other) == 2 {
							$conflict = clause
							$queue_head = $trail_size
							while $read < watch_count {
								copied = {
									at: base + 2 * $kept,
									blocker: item_at($watch_words, base + 2 * $read),
									clause: item_at($watch_words, base + 2 * $read + 1),
								}
								$watch_words = kept_watch_put($watch_words, copied)
								$read = $read + 1
								$kept = $kept + 1
							}
						} else {
							$values = both_set($values, other)
							$levels = item_put($levels, { place: other // 2, item: level })
							$reasons = item_put($reasons, { place: other // 2, item: clause })
							$trail = item_put($trail, { place: $trail_size, item: other })
							$trail_size = $trail_size + 1
						}
					}
				}
			}
		}
		lengths = item_put($watches.lengths, { place: true_literal, item: $kept })
		$watches = { ..$watches, watch_words: $watch_words, lengths }
	}
	{
		state: {
			..state,
			clause_words: $words,
			watches: $watches,
			values: $values,
			levels: $levels,
			reasons: $reasons,
			trail_literals: $trail,
			trail_size: $trail_size,
			queue_head: $queue_head,
			propagations: $propagations,
		},
		conflict: $conflict,
	}
}

## The seed's next value, as the JS's next_seed gives it.
next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

## The planted_sign assignment's sign of a variable: every clause holds a literal
## it makes true, so the formula is satisfiable.
planted_sign : U64 -> U64
planted_sign = |variable| ((variable * 37) // 4).bitwise_and(1)

## The formula's size: its variables and its clauses.
Size : { variable_count : U64, clauses : U64 }

## A random 3-SAT formula: three distinct variables a clause, each signed by
## the seed (the third by the planted_sign assignment when the first two miss
## it), stored and watched as sat.js's learn does.
formula : Search, Size -> Search
formula = |state, size| {
	{ variable_count, clauses } = size
	var $words = state.clause_words
	var $watches = state.watches
	var $seed = 12345
	var $made = 0
	while $made < clauses {
		$seed = next_seed($seed)
		first_variable = $seed % variable_count
		$seed = next_seed($seed)
		second_variable = (first_variable + 1 + $seed % (variable_count - 1)) % variable_count
		$seed = next_seed($seed)
		var $third_variable = $seed % variable_count
		while $third_variable == first_variable or $third_variable == second_variable {
			$third_variable = ($third_variable + 1) % variable_count
		}
		third_variable = $third_variable
		first_sign = ($seed // 8).bitwise_and(1)
		second_sign = ($seed // 32).bitwise_and(1)
		first_missed = first_sign != planted_sign(first_variable)
		missed = first_missed and second_sign != planted_sign(second_variable)
		third_sign = if missed {
			planted_sign(third_variable)
		} else {
			($seed // 128).bitwise_and(1)
		}
		clause = $words.len()
		first_literal = 2 * first_variable + first_sign
		second_literal = 2 * second_variable + second_sign
		third_literal = 2 * third_variable + third_sign
		$words = $words.append(3).append(0).append(first_literal)
		$words = $words.append(second_literal).append(third_literal)
		first_watch = {
			literal: first_literal.bitwise_xor(1),
			blocker: second_literal,
			clause,
		}
		$watches = push_watch($watches, first_watch)
		second_watch = {
			literal: second_literal.bitwise_xor(1),
			blocker: first_literal,
			clause,
		}
		$watches = push_watch($watches, second_watch)
		$made = $made + 1
	}
	{ ..state, clause_words: $words, watches: $watches }
}

## The search before its formula: nothing assigned, each phase the planted_sign
## sign.
empty_search : U64 -> Search
empty_search = |variable_count| {
	var $phases = []
	while $phases.len() < variable_count {
		$phases = $phases.append(planted_sign($phases.len()))
	}
	{
		clause_words: [0],
		watches: {
			watch_words: List.repeat(0, 8),
			offsets: List.repeat(0, 2 * variable_count),
			lengths: List.repeat(0, 2 * variable_count),
			capacities: List.repeat(0, 2 * variable_count),
		},
		values: List.repeat(0, 2 * variable_count),
		levels: List.repeat(0, variable_count),
		reasons: List.repeat(0, variable_count),
		trail_literals: List.repeat(0, variable_count),
		level_starts: List.repeat(0, variable_count),
		phases: $phases,
		decision_level: 0,
		trail_size: 0,
		queue_head: 0,
		propagations: 0,
	}
}

main! = |arguments| {
	variable_count = size_given(arguments, 0)
	ratio = size_given(arguments, 1)
	decisions = size_given(arguments, 2)
	backjump = size_given(arguments, 3)
	flip = size_given(arguments, 4)
	var $state = formula(
		empty_search(variable_count),
		{ variable_count, clauses: ratio * variable_count },
	)
	var $seed = 777
	var $variable = 0
	var $conflicts = 0
	var $assigned = 0
	var $decided = 0
	while $decided < decisions {
		if $state.trail_size == variable_count {
			$state = cancel_until($state, 0)
		}
		while item_at($state.values, 2 * $variable) != 0 {
			$variable = ($variable + 1) % variable_count
		}
		$seed = next_seed($seed)
		saved = item_at($state.phases, $variable)
		sign = if $seed % flip == 0 {
			saved.bitwise_xor(1)
		} else {
			saved
		}
		$state = decide($state, 2 * $variable + sign)
		propagated = propagate($state)
		$state = propagated.state
		if propagated.conflict != 0 {
			$conflicts = $conflicts + 1
			level_kept = if $state.decision_level > backjump {
				$state.decision_level - backjump
			} else {
				0
			}
			$state = cancel_until($state, level_kept)
		}
		$assigned = $assigned + $state.trail_size
		$decided = $decided + 1
	}
	pool_size = $state.watches.watch_words.len()
	echo!("${($state.propagations + $conflicts * 1000 + $assigned * 7 + pool_size).to_str()}\n")
	Ok({})
}
