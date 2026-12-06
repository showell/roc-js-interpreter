## This module holds a walk's family, for the static cost check
## (KavaCostCheck.roc): the arrays and holders it grows to over the
## bindings (`family_of`), what a local given a value becomes in it
## (`joined_by`), and the locals a bound's number comes through
## (`bound_lineage`).

import js.Ast
import KavaBindings
import KavaCost
import KavaCostTypes
import KavaCostSyntax
import KavaCostFlow

KavaCostFamily :: [].{

	## The locals a bound's number comes through, and the arrays whose
	## length it holds, by its plain values: `m = xs.length` puts `m` in
	## `numbers` and `xs` in `family`.
	bound_lineage : KavaCostTypes.Judging, Str -> { family : Set(Str), numbers : Set(Str) }
	bound_lineage = |judging, start| {
		bindings = judging.bindings
		var $waiting = [start]
		var $seen = Set.empty()
		var $family = Set.empty()
		var $numbers = Set.empty()
		while !$waiting.is_empty() {
			key = $waiting.last() ?? crash "KavaCostFamily.bound_lineage: one waiting"
			$waiting = $waiting.drop_last(1)
			if !$seen.contains(key) {
				$seen = $seen.insert(key)
				for write in judging.flow.writes.get(key) ?? [] {
					match write.assigned {
						Given(value) => {
							for source in KavaBindings.sources(value) ?? [] {
								place = KavaBindings.place_at(
									bindings,
									{ at: source.at, name: source.name },
								)
								reached = match place {
									Bound(variable) => KavaBindings.key_of(variable)
									Free(free) => "free ${free}"
								}
								if source.lengthed {
									$family = $family.insert(reached)
								} else {
									$numbers = $numbers.insert(reached)
									$waiting = $waiting.append(reached)
								}
							}
						}
						Mixed(_, _) => {}
						Counted(_, _, _) => {}
						ItemOf(_) => {}
					}
				}
			}
		}
		{ family: $family, numbers: $numbers }
	}

	## A family grown from its seeds to a fixed point over the bindings: a
	## local given an array of it (a plain alias or copy, `zs = xs`) is an
	## array of it, and so is a local given an element of a holder
	## (`holder[0]`, `m.get(0)`); a local whose value holds one anywhere
	## else (`[xs]`, `{ a: xs }`, `new Map([[0, xs]])`, a destructuring of
	## one, a function capturing one) is a holder. A value that can't hold
	## one (`joined_by`) joins nothing, and a number never does.
	family_of : KavaCostTypes.Judging, Set(Str) -> Family
	family_of = |judging, seeds| {
		flow = judging.flow
		var $arrays = seeds
		var $holders = Set.empty()
		var $waiting = seeds.to_list()
		while !$waiting.is_empty() {
			key = $waiting.last() ?? crash "KavaCostFamily.family_of: one waiting"
			$waiting = $waiting.drop_last(1)
			# A plain copy an array of the family was made from is one too.
			if $arrays.contains(key) {
				for write in flow.writes.get(key) ?? [] {
					match write.assigned {
						Given(value) => {
							for source in KavaBindings.sources(value) ?? [] {
								place = KavaBindings.place_at(
									judging.bindings,
									{ at: source.at, name: source.name },
								)
								copied = KavaCostFlow.place_key(place)
								is_member = $arrays.contains(copied) or $holders.contains(copied)
								if !source.lengthed and !is_member {
									$arrays = $arrays.insert(copied)
									$waiting = $waiting.append(copied)
								}
							}
						}
						Mixed(_, _) => {}
						Counted(_, _, _) => {}
						ItemOf(_) => {}
					}
				}
			}
			# Each variable that reads it, joined by its writes.
			for held in flow.readers.get(key) ?? [] {
				if !flow.numeric.contains(held) {
					for write in flow.writes.get(held) ?? [] {
						family = { arrays: $arrays, holders: $holders }
						is_member = |member| $arrays.contains(member) or $holders.contains(member)
						joins = match write.assigned {
							Given(value) => joined_by(
								judging,
								{ assigned: value, family, reads: write.reads },
							)
							Mixed(_, _) if write.reads.any(is_member) => Holder
							Mixed(_, _) => Nothing
							Counted(_, _, _) if write.reads.any(is_member) => Holder
							Counted(_, _, _) => Nothing
							# An element of an array of the family holds none.
							ItemOf(_) => Nothing
						}
						match joins {
							Array if !$arrays.contains(held) => {
								$arrays = $arrays.insert(held)
								$holders = $holders.remove(held)
								$waiting = $waiting.append(held)
							}
							Holder if !is_member(held) => {
								$holders = $holders.insert(held)
								$waiting = $waiting.append(held)
							}
							_ => {}
						}
					}
				}
			}
		}
		{ arrays: $arrays, holders: $holders }
	}
}

## A family: its arrays and its holders.
Family : { arrays : Set(Str), holders : Set(Str) }

## What a local given `value` becomes in a family: an array of it (an
## alias, or an element of a holder), a holder of it (a value reading it
## otherwise), or nothing (a value that can't hold one).
joined_by : KavaCostTypes.Judging,
{
	assigned : Ast.Expression,
	family : Family,
	reads : List(Str),
} -> [Array, Holder, Nothing]
joined_by = |judging, { assigned, family, reads }| {
	value = assigned
	bindings = judging.bindings
	is_member = |key| family.arrays.contains(key) or family.holders.contains(key)
	is_aliased = (KavaBindings.sources(value) ?? []).any(
		|source| {
			place = KavaBindings.place_at(bindings, { at: source.at, name: source.name })
			!source.lengthed and family.arrays.contains(KavaCostFlow.place_key(place))
		},
	)
	is_holder_element = match value {
		Index(receiver, _, _) => is_holder_value(judging, { tree: receiver, family })
		Call(
			Member(receiver, method, _),
			_,
			_,
		) => {
			is_element = !KavaCostSyntax.counting_methods.contains(method)
			is_element and is_holder_value(judging, { tree: receiver, family })
		}
		_ => False
	}
	is_read = reads.any(is_member)
	reads_family = |tree| KavaBindings.places_in(tree).any(
		|at| is_member(KavaCostFlow.place_key(bindings.at.get(at) ?? Free(""))),
	)
	# A Map or a Set made of copies, or of nothing of the family, holds
	# none of it; made of an array of the family itself, it holds it.
	is_copied_new = match value {
		New(
			Name(name, _, _),
			arguments,
			_,
		) if KavaCost.constructors.contains(name) => {
			arguments.all(
				|argument| match argument {
					Single(tree) => is_items_copy(tree) or !reads_family(tree)
					Spread(tree, _) => is_items_copy(tree) or !reads_family(tree)
				},
			)
		}
		_ => False
	}
	if is_aliased or is_holder_element {
		Array
	} else if !is_read or is_copied_new or is_counted(judging.flow, value) {
		Nothing
	} else if is_items_copy(value) {
		# A copy of the walked array holds its items, not the array.
		Nothing
	} else {
		Holder
	}
}

## Whether a value is a holder of the family, or an element of one.
is_holder_value : KavaCostTypes.Judging, { tree : Ast.Expression, family : Family } -> Bool
is_holder_value = |judging, { tree, family }| match tree {
	Name(name, _, at) => {
		place = KavaBindings.place_at(judging.bindings, { at, name })
		family.holders.contains(KavaCostFlow.place_key(place))
	}
	Index(receiver, _, _) => is_holder_value(judging, { tree: receiver, family })
	_ => False
}

## Whether a value can't hold an array whatever it reads: a number
## (`KavaCostFlow.is_number_value`, an array's or a string's length among them), a
## counting method's result, or an element of an array of the family
## (its items, the open question of nested arrays aside).
is_counted : KavaCostTypes.ProgramFlow, Ast.Expression -> Bool
is_counted = |flow, value| match value {
	Index(
		Name(_, _, _),
		_,
		_,
	) => True
	Call(
		Member(_, method, _),
		_,
		_,
	) => KavaCostSyntax.counting_methods.contains(method)
	_ => KavaCostFlow.is_number_value(flow, value)
}

## Whether a value is a copy of an array of the family's items: a keeping
## method's result on a name (`xs.slice()`, `xs.map(f)`), whose arguments
## hold no family member but by a callback's reads.
is_items_copy : Ast.Expression -> Bool
is_items_copy = |value| match value {
	Call(
		Member(
			Name(_, _, _),
			method,
			_,
		),
		_,
		_,
	) => KavaCostSyntax.keeping_methods.contains(method)
	_ => False
}
