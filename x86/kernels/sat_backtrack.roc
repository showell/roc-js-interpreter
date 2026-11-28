# sat_backtrack.roc: x86/kernels/sat_backtrack.js in Roc, `st` a record of
# lists handed through pick and backtrack and back, its loops `var` and
# `while`, so the shapes match. The JS keeps sat.js's names; here they are
# spelled out: sat.js's heap is `heap_variables`, its hpos `heap_places`,
# its heap length `heap_size`. Every backtrack here erases the trail from its
# start, so its `start` is no parameter. An activity is held as sixteen
# times the JS's, a whole number, which orders the heap the same; a place
# that is absent is the variable count, which no place is; `x >> 1` is
# `x // 2`.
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

Order : {
	variable_count : U64,
	activities : List(U64),
	heap_variables : List(U64),
	heap_places : List(U64),
	heap_size : U64,
	phases : List(U64),
	values : List(U64),
	trail_literals : List(U64),
}

## A variable with its activity, as the heap orders them.
Ranked : { score : U64, variable : U64 }

## Whether `high` goes above `low` in the heap: a higher activity, or the
## same one and a lower variable.
above : Ranked, Ranked -> Bool
above = |
	high,
	low,
| high.score > low.score or (high.score == low.score and high.variable < low.variable)

rank_of : List(U64), U64 -> Ranked
rank_of = |activities, variable| { score: item_at(activities, variable), variable }

pick : Order -> { state : Order, picked : U64 }
pick = |state| {
	{
		variable_count,
		activities,
		heap_variables,
		heap_places,
		heap_size,
		phases,
		values,
		trail_literals,
	} = state
	absent = variable_count
	var $heap = heap_variables
	var $places = heap_places
	var $size = heap_size
	var $picked = variable_count
	while $picked == variable_count and $size > 0 {
		root = item_at($heap, 0)
		$size = $size - 1
		$places = item_put($places, { place: root, item: absent })
		if $size > 0 {
			moved = item_at($heap, $size)
			$heap = item_put($heap, { place: 0, item: moved })
			$places = item_put($places, { place: moved, item: 0 })
			var $at = 0
			var $down = Bool.True
			while $down {
				left = 2 * $at + 1
				if left >= $size {
					$down = Bool.False
				} else {
					right = left + 1
					left_variable = item_at($heap, left)
					var $best = left
					if right < $size {
						right_variable = item_at($heap, right)
						if above(
							rank_of(activities, right_variable),
							rank_of(activities, left_variable),
						) {
							$best = right
						}
					}
					best_variable = item_at($heap, $best)
					if above(rank_of(activities, best_variable), rank_of(activities, moved)) {
						$heap = item_put($heap, { place: $at, item: best_variable })
						$heap = item_put($heap, { place: $best, item: moved })
						$places = item_put($places, { place: best_variable, item: $at })
						$places = item_put($places, { place: moved, item: $best })
						$at = $best
					} else {
						$down = Bool.False
					}
				}
			}
		}
		if item_at(values, 2 * root) == 0 {
			$picked = root
		}
	}
	{
		state: {
			variable_count,
			activities,
			heap_variables: $heap,
			heap_places: $places,
			heap_size: $size,
			phases,
			values,
			trail_literals,
		},
		picked: $picked,
	}
}

backtrack : Order, U64 -> Order
backtrack = |state, end| {
	{
		variable_count,
		activities,
		heap_variables,
		heap_places,
		heap_size,
		phases,
		values,
		trail_literals,
	} = state
	absent = variable_count
	var $heap = heap_variables
	var $places = heap_places
	var $phases = phases
	var $size = heap_size
	var $erased = 0
	while $erased < end {
		literal = item_at(trail_literals, $erased)
		variable = literal // 2
		$phases = item_put($phases, { place: variable, item: literal.bitwise_and(1) })
		if item_at($places, variable) == absent {
			$heap = item_put($heap, { place: $size, item: variable })
			$places = item_put($places, { place: variable, item: $size })
			rising = rank_of(activities, variable)
			var $at = $size
			$size = $size + 1
			while $at > 0 {
				parent = ($at - 1) // 2
				parent_variable = item_at($heap, parent)
				if above(rising, rank_of(activities, parent_variable)) {
					$heap = item_put($heap, { place: $at, item: parent_variable })
					$heap = item_put($heap, { place: parent, item: variable })
					$places = item_put($places, { place: parent_variable, item: $at })
					$places = item_put($places, { place: variable, item: parent })
					$at = parent
				} else {
					$at = 0
				}
			}
		}
		$erased = $erased + 1
	}
	{
		variable_count,
		activities,
		heap_variables: $heap,
		heap_places: $places,
		heap_size: $size,
		phases: $phases,
		values,
		trail_literals,
	}
}

## The seed's next value, as the JS's next_seed gives it.
next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

## The heap made from nothing: every variable out of it, then all of them
## put back by backtrack, so it is ordered as a search's is.
first_order : U64 -> { state : Order, seed : U64 }
first_order = |variable_count| {
	var $seed = 2026
	var $activities = []
	var $trail = []
	var $variable = 0
	while $variable < variable_count {
		$seed = next_seed($seed)
		$activities = $activities.append($seed % 1000)
		$trail = $trail.append(2 * $variable)
		$variable = $variable + 1
	}
	empty = {
		variable_count,
		activities: $activities,
		heap_variables: List.repeat(0, variable_count),
		heap_places: List.repeat(variable_count, variable_count),
		heap_size: 0,
		phases: List.repeat(1, variable_count),
		values: List.repeat(0, 2 * variable_count),
		trail_literals: $trail,
	}
	{ state: backtrack(empty, variable_count), seed: $seed }
}

main! = |arguments| {
	variable_count = size_given(arguments, 0)
	decided = size_given(arguments, 1)
	followed = size_given(arguments, 2)
	rounds = size_given(arguments, 3)
	first = first_order(variable_count)
	var $state = first.state
	var $seed = first.seed
	var $total = 0
	var $round = 0
	while $round < rounds {
		var $placed = 0
		var $decision = 0
		while $decision < decided {
			chosen = pick($state)
			$state = chosen.state
			$seed = next_seed($seed)
			decided_literal = 2 * chosen.picked + $seed.bitwise_and(1)
			$state = {
				..$state,
				trail_literals: item_put(
					$state.trail_literals,
					{ place: $placed, item: decided_literal },
				),
			}
			$placed = $placed + 1
			var $implied = 0
			while $implied < followed {
				$seed = next_seed($seed)
				literal = (2 * chosen.picked + 2 + $seed) % (2 * variable_count)
				$state = {
					..$state,
					trail_literals: item_put(
						$state.trail_literals,
						{ place: $placed, item: literal },
					),
				}
				$placed = $placed + 1
				$implied = $implied + 1
			}
			$decision = $decision + 1
		}
		$state = backtrack($state, $placed)
		heap = $state.heap_variables
		ends = item_at(heap, 1) + item_at(heap, $state.heap_size - 1)
		$total = ($total + ends + item_at($state.phases, $seed % variable_count)) % 1000000007
		$round = $round + 1
	}
	echo!("${$total.to_str()}\n")
	Ok({})
}
