# sat_push.roc: x86/kernels/sat_push.js in Roc, `st` a record of lists
# handed through push_watch and back, its loops `var` and `while`, so the
# shapes match. The JS keeps sat.js's names; here they are spelled out: the
# pool is `watch_words`, wofs, wlen and wcap are `offsets`, `lengths` and
# `capacities`, a cref is a `clause`.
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

## The seed's next value, as the JS's next_seed gives it.
next_seed : U64 -> U64
next_seed = |seed| (seed * 75 + 74) % 65537

## Fresh watch lists of `literals` literals: the pool its zero seed alone.
fresh_watches : U64 -> Watches
fresh_watches = |literals| {
	watch_words: List.repeat(0, 8),
	offsets: List.repeat(0, literals),
	lengths: List.repeat(0, literals),
	capacities: List.repeat(0, literals),
}

main! = |arguments| {
	literals = size_given(arguments, 0)
	pushes = size_given(arguments, 1)
	rounds = size_given(arguments, 2)
	var $state = fresh_watches(literals)
	var $seed = 4242
	var $total = 0
	var $round = 0
	while $round < rounds {
		$state = fresh_watches(literals)
		var $pushed = 0
		while $pushed < pushes {
			$seed = next_seed($seed)
			gone = ($seed // 64) % literals
			gone_count = item_at($state.lengths, gone)
			if gone_count > 0 {
				$state = {
					..$state,
					lengths: item_put($state.lengths, { place: gone, item: gone_count - 1 }),
				}
			}
			watch = {
				literal: $seed % literals,
				blocker: ($seed // 16) % literals,
				clause: 1 + 5 * $pushed,
			}
			$state = push_watch($state, watch)
			$pushed = $pushed + 1
		}
		watch_words = $state.watch_words
		last = item_at(watch_words, watch_words.len() - 1)
		$total = (
			$total + watch_words.len() + last + item_at(
				$state.lengths,
				$seed % literals,
			)
		) % 1000000007
		$round = $round + 1
	}
	echo!("${$total.to_str()}\n")
	Ok({})
}
