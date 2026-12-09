## This module holds the arrays outside a function that a name in its body
## reaches, its size's lineage (`reached_arrays`), for the static cost
## check (KavaCostCheck.roc); and what a fresh array built in the body may
## do, as an allow-list, so its size stays at most n (`fresh_growth`), or
## the fault when it may grow past it (`overgrown_text`).

import js.Ast
import KavaBindings
import KavaCostTypes
import KavaCostSyntax

KavaCostReachedArrays :: [].{

	## The arrays outside the function that a name in its body reaches, its
	## size's lineage, over the bindings: a name that is no local of the
	## function (a parameter, an outer variable, a builtin) is itself one; a
	## local reaches what each of its plain values reaches, read by
	## KavaBindings.sources, so `const zs = (ys)` and `a = zs = ys` reach
	## `ys`. A value of any other shape is fresh, built in the body, and
	## reaches nothing outside it: its size is taken as at most n, which holds
	## because each store that may grow a local (`push`, `xs[i] = v`, any
	## method but the keeping ones) runs at most once a trip of one loop,
	## whose trips are n; a local grown in nested loops, or from inside a
	## function it is outside of, is refused (`Overgrown`, `growth_past_n`). A
	## write that can't be traced (`+=`, `++`, a
	## destructuring) refuses a lineage that reaches an outside array through
	## the local it writes or through the names its value reads, while a local
	## whose values are all fresh (a counter, `let n = 0; n++`) stays fresh.
	## `Infinity`, `NaN` and `undefined` are no size: refused.
	reached_arrays : KavaBindings.Bindings,
	{
		place : KavaBindings.NamePlace,
		name : Str,
		owner : KavaCostTypes.Owner,
		# Whether the size asked for is an item's or an element's of it.
		element : Bool,
	} -> Try(
		List(KavaCostTypes.SizeSource),
		[
			Untracked(Str),
			Itemed(Str),
			Overgrown(KavaCostReachedArrays.GrowthFault),
		],
	)
	reached_arrays = |bindings, { place, name, owner, element }| {
		parameters = owner.parameters.len()
		is_parameter = |variable| variable.scope == owner.serial and variable.index < parameters
		is_local = |variable| {
			is_inner = owner.serial != 0 and KavaBindings.is_inside(
				bindings,
				{ inner: variable.scope, outer: owner.serial },
			)
			is_inner and !is_parameter(variable)
		}
		var $waiting = [
			{
				place,
				name,
				lengthed: False,
				line: Itself,
				mixed: "",
				element,
			},
		]
		var $seen = Set.empty()
		var $outside = []
		var $untraced = []
		# The words of each item that reaches outside, so a refusal through
		# one says it is an item's (`Itemed`).
		var $item_whys = Set.empty()
		# Why a fresh local written from itself in a loop grows past n, or "".
		var $self_grown = ""
		# Why a measured fresh local may grow past n (fresh_growth), if so.
		var $grown_fault = Err(Bounded)
		while !$waiting.is_empty() {
			next = $waiting.last() ?? crash "KavaCostReachedArrays.reached_arrays: one waiting"
			$waiting = $waiting.drop_last(1)
			key = match next.place {
				Bound(variable) => {
					placed = "${variable.scope.to_str()}.${variable.index.to_str()}"
					"${placed}.${next.mixed}.${Str.inspect(next.element)}"
				}
				Free(word) => "free ${word}.${next.mixed}.${Str.inspect(next.element)}"
			}
			if !$seen.contains(key) {
				$seen = $seen.insert(key)
				# A nested function's parameter is given whatever its calls
				# pass: no local's value, so it is a size of its own.
				is_traced = |variable| KavaBindings.facts_of(bindings, variable).origin == Local
				match next.place {
					Bound(variable) if is_local(variable) and is_traced(variable) => {
						facts = KavaBindings.facts_of(bindings, variable)
						# A local whose own value comes back to it, at any depth,
						# grows with each write: untraceable, as a compound write.
						self_why = match KavaBindings.self_written(bindings, variable) {
							Ok(line) => {
								own = "is written from its own value"
								"`${facts.name}` ${own} at line ${line.to_str()}"
							}
							Err(NotSelf) => ""
						}
						if self_why != "" {
							$untraced = $untraced.append(self_why)
						}
						# Its length is bounded by n only when every store that may
						# grow it runs at most once a trip of one loop.
						# Said only when nothing else refuses the lineage, as
						# `$self_grown` is.
						if $grown_fault == Err(Bounded) {
							$grown_fault = fresh_growth(
								bindings,
								{ variable, facts, element: next.element },
							)
						}
						# A value written from itself again each trip of a loop
						# grows past any size; one that reaches outside the
						# function is refused as untraced below, so this is said
						# only when its lineage is fresh.
						if self_why != "" and $self_grown == "" {
							$self_grown = looped_self_write(facts, self_why)
						}
						carried = if self_why == "" {
							next.mixed
						} else {
							self_why
						}
						for write in facts.writes {
							line = match next.line {
								Itself => DeclaredAt(write.line)
								DeclaredAt(first) => DeclaredAt(first)
							}
							match write.assigned {
								Given(value) => match KavaBindings.size_sources(value) {
									Ok(found) => {
										for source in found {
											$waiting = $waiting.append({
												place: KavaBindings.place_at(
													bindings,
													{ at: source.at, name: source.name },
												),
												name: source.name,
												lengthed: next.lengthed or source.lengthed,
												line,
												mixed: carried,
												element: next.element,
											})
										}
									}
									Err(Opaque) => {
										# A value kava can't size: any variable it reads
										# that reaches an outside array refuses it.
										at_line = "at line ${write.line.to_str()}"
										given = "`${facts.name}` is given a value ${at_line}"
										# A local written from its own value says so first.
										said = if self_why == "" {
											"${given} whose size kava can't trace"
										} else {
											self_why
										}
										for at in KavaBindings.places_in(value) {
											match KavaBindings.place_at(
												bindings,
												{ at, name: "" },
											) {
												Bound(reached) => {
													$waiting = $waiting.append({
														place: Bound(reached),
														name: "",
														lengthed: next.lengthed,
														line,
														mixed: said,
														element: True,
													})
												}
												Free(_) => {}
											}
										}
									}
								}
								Counted(places, why, count) => {
									said = "`${facts.name}` ${why}"
									if !places.is_empty() {
										$untraced = $untraced.append(said)
									}
									for at in places {
										$waiting = $waiting.append({
											place: KavaBindings.place_at(
												bindings,
												{ at, name: "" },
											),
											name: "",
											lengthed: next.lengthed,
											line,
											mixed: said,
											element: next.element,
										})
									}
									counted = { name: facts.name, line: write.line, count }
									for source in counted_sources(counted)? {
										$waiting = $waiting.append({
											place: KavaBindings.place_at(
												bindings,
												{ at: source.at, name: source.name },
											),
											name: source.name,
											lengthed: next.lengthed or source.lengthed,
											line,
											mixed: carried,
											element: next.element,
										})
									}
								}
								ItemOf(places) => {
									# An item's size is its own, a row's length or
									# a number's value, never its array's: refused
									# when the array reaches outside the function.
									looped = "its loop at line ${write.line.to_str()}"
									item = "`${facts.name}` is an item of the array"
									unnamed = "and no claim names an item's size"
									said = "${item} ${looped} walks, ${unnamed}"
									$item_whys = $item_whys.insert(said)
									for at in places {
										$waiting = $waiting.append({
											place: KavaBindings.place_at(
												bindings,
												{ at, name: "" },
											),
											name: "",
											lengthed: next.lengthed,
											line,
											mixed: said,
											# Its array is asked for its items' size.
											element: True,
										})
									}
								}
								Mixed(places, why) => {
									said = "`${facts.name}` ${why}"
									$untraced = $untraced.append(said)
									for at in places {
										$waiting = $waiting.append({
											place: KavaBindings.place_at(
												bindings,
												{ at, name: "" },
											),
											name: "",
											lengthed: next.lengthed,
											line,
											mixed: said,
											element: next.element,
										})
									}
								}
							}
						}
						# An item or an element of a local (`h[0]`, `for (const r
						# of h)`) is as large as what was stored into it: a value
						# a method that may store gave it (any but the cost
						# table's keeping methods, `h.push(row)`, `m.set(0, row)`)
						# or an index write (`h[0] = row`), each read by its own
						# size.
						if next.element {
							for store in facts.stores {
								is_item = is_item_store(store)
								is_kept = KavaCostSyntax.keeping_methods.contains(store.method)
								if !is_item and !is_kept {
									for at in store.places {
										$waiting = $waiting.append({
											place: KavaBindings.place_at(
												bindings,
												{ at, name: "" },
											),
											name: "",
											lengthed: next.lengthed,
											line: DeclaredAt(store.line),
											mixed: carried,
											element: False,
										})
									}
								}
							}
						}
					}
					Bound(variable) => {
						if $item_whys.contains(next.mixed) {
							return Err(Itemed(next.mixed))
						}
						if next.mixed != "" {
							return Err(Untracked(next.mixed))
						}
						facts = KavaBindings.facts_of(bindings, variable)
						named = if facts.name == "" {
							next.name
						} else {
							facts.name
						}
						$outside = $outside.append({
							name: named,
							lengthed: next.lengthed,
							line: next.line,
							is_parameter: is_parameter(variable),
							is_inner_parameter: is_local(variable) and facts.origin == Parameter,
							is_written: !facts.writes.is_empty(),
						})
					}
					Free(word) => {
						if $item_whys.contains(next.mixed) {
							return Err(Itemed(next.mixed))
						}
						if next.mixed != "" {
							return Err(Untracked(next.mixed))
						}
						if ["Infinity", "NaN", "undefined"].contains(word) {
							return Err(Untracked("`${word}` is no array's size"))
						}
						$outside = $outside.append({
							name: word,
							lengthed: next.lengthed,
							line: next.line,
							is_parameter: False,
							is_inner_parameter: False,
							is_written: False,
						})
					}
				}
			}
		}
		match $untraced.first() {
			Ok(why) if !$outside.is_empty() => Err(Untracked(why))
			_ if $grown_fault != Err(Bounded) => Err(
				Overgrown($grown_fault ?? { why: "", fix: "" }),
			)
			_ if $self_grown != "" => Err(Overgrown({ why: $self_grown, fix: once_a_trip }))
			_ => Ok($outside)
		}
	}

	## Why a measured fresh array may pass n, and what to do (`fix`).
	GrowthFault : { why : Str, fix : Str }

	## Whether an index is proved below the length of the array it writes:
	## the counter of `for (let i = start; i < b.length; i++)` (a strict
	## test, KavaBindings.Bindings' `strict_bounds`), written nowhere but its start
	## and its step.
	is_below_length : KavaBindings.Bindings,
	{
		key : Ast.Expression,
		variable : KavaBindings.Variable,
	} -> Bool
	is_below_length = |bindings, { key, variable }| match key {
		Name(name, _, at) => match KavaBindings.place_at(bindings, { at, name }) {
			Bound(counter) => {
				writes = KavaBindings.facts_of(bindings, counter).writes
				is_tested = |pair| {
					is_counter = KavaBindings.place_at(
						bindings,
						{ at: pair.counter, name: "" },
					) == Bound(counter)
					is_array = KavaBindings.place_at(
						bindings,
						{ at: pair.bound, name: "" },
					) == Bound(variable)
					is_counter and is_array
				}
				is_bounded = |write| match write.assigned {
					Counted(_, _, By(_)) => bindings.strict_bounds.any(is_tested)
					_ => False
				}
				is_start = |write| match write.assigned {
					Given(Number(_, _)) => True
					_ => False
				}
				writes.len() == 2 and writes.any(is_bounded) and writes.any(is_start)
			}
			Free(_) => False
		}
		_ => False
	}

	## The fault for a walk of a local whose size may pass n
	## (fresh_growth): what it walks, why, and what to do.
	overgrown_text : {
		walks : Str,
		fault : KavaCostReachedArrays.GrowthFault,
		sized : Str,
	} -> Str
	overgrown_text = |{ walks, fault, sized }| {
		past = "so its size may pass n, past what the claim `${sized}` bounds"
		"${walks}, and ${fault.why}, ${past}: ${fault.fix}"
	}
}

## What a measured fresh array (a local whose length, or with `element`
## its items' sizes, a walk prices) may do, as an allow-list; anything
## else is why its size may pass n, else `Bounded`.
##
## Its length grows only by `b.push(e)` with one plain argument or
## `b[b.length] = e`, each counted by the loops round it that `b` lives
## across (at most one, past the loop a fresh literal written as its
## body's first statement resets `b` in); an index write proved below
## its length (`for (let i = 0; i < b.length; i++) b[i] = e`, `i` written
## nowhere else) is free. Its value is held by no other name: no alias
## that grows it or holds it again, no array or object written out, no
## method of another value, no index or member write and no function the
## program declares. A local grown so is given only fresh values, never
## another's (an alias, a `for ... of` item). The items of one measured
## by its items (`h[0]`, `m.get(0)`) are grown by no store at all.
fresh_growth : KavaBindings.Bindings,
{
	variable : KavaBindings.Variable,
	facts : KavaBindings.VariableFacts,
	element : Bool,
} -> Try(KavaCostReachedArrays.GrowthFault, [Bounded])
fresh_growth = |bindings, { variable, facts, element }| {
	# The measured local and every local that may be its value itself.
	var $aliases = [{ variable, facts, via: "" }]
	var $seen = Set.empty().insert(variable)
	var $at = 0
	while $at < $aliases.len() {
		why = "KavaCostReachedArrays.fresh_growth: an index below the length"
		alias = $aliases.get($at) ?? crash why
		$at = $at + 1
		for (other, other_facts) in bindings.facts.to_list() {
			if !$seen.contains(other) {
				for write in other_facts.writes {
					match write.assigned {
						Given(value) => {
							is_alias = KavaBindings.alias_places(value).any(
								|at| KavaBindings.place_at(
									bindings,
									{ at, name: "" },
								) == Bound(alias.variable),
							)
							if is_alias and !$seen.contains(other) {
								$seen = $seen.insert(other)
								given = "is given `${alias.facts.name}`"
								at_line = "at line ${write.line.to_str()}"
								said = "`${other_facts.name}` ${given} ${at_line}"
								$aliases = $aliases.append({
									variable: other,
									facts: other_facts,
									via: said,
								})
							}
						}
						_ => {}
					}
				}
			}
		}
	}
	for alias in $aliases {
		fault = if element {
			item_growth(alias.facts)
		} else {
			length_growth(bindings, { variable: alias.variable, facts: alias.facts })
		}
		match fault {
			Ok(found) if alias.via == "" => return Ok(found)
			Ok(found) => {
				root = facts.name
				allowed = allowed_growth(root)
				fix = "never grow `${root}` through an alias; ${allowed}"
				return Ok({ why: "${alias.via}, and ${found.why}", fix })
			}
			Err(Bounded) => {}
		}
	}
	Err(Bounded)
}

## Whether a store is into an item of its local (KavaBindings.StoreForm).
is_item_store : KavaBindings.Store -> Bool
is_item_store = |store| match store.form {
	Item => True
	_ => False
}

## What to do about a walked fresh array grown in nested loops or a
## callback, or written from itself: the older faults' words.
once_a_trip : Str
once_a_trip = {
	grow = "grow it at most once a trip of one loop (`push`, `++`)"
	"${grow}, or walk what it is built from instead"
}

## The allow-list's fix: what a measured fresh array may do.
allowed_growth : Str -> Str
allowed_growth = |name| {
	push = "`${name}.push(e)` with one argument"
	at_end = "`${name}[${name}.length] = e`"
	below = "an index write proved below `${name}.length`"
	"grow `${name}` only by ${push}, ${at_end}, ${below}, or a reset to `[]`"
}

## Why stores into an item of a local measured by its items may make one
## pass n: any store into one (`h[0].push(y)`), else `Bounded`.
item_growth : KavaBindings.VariableFacts -> Try(KavaCostReachedArrays.GrowthFault, [Bounded])
item_growth = |facts| {
	for store in facts.stores {
		is_kept = KavaCostSyntax.keeping_methods.contains(store.method)
		if is_item_store(store) and !is_kept {
			stored = if store.method == "" {
				"is written by index"
			} else {
				"is grown by `${store.method}`"
			}
			at_line = "at line ${store.line.to_str()}"
			walked = "grow no item of `${facts.name}` once its items are walked"
			fix = "${walked}: build each row as a local of its own"
			return Ok({ why: "an item of `${facts.name}` ${stored} ${at_line}", fix })
		}
	}
	Err(Bounded)
}

## Why a measured fresh array's length may pass n, read against the
## allow-list fresh_growth states, else `Bounded`.
length_growth : KavaBindings.Bindings,
{
	variable : KavaBindings.Variable,
	facts : KavaBindings.VariableFacts,
} -> Try(KavaCostReachedArrays.GrowthFault, [Bounded])
length_growth = |bindings, { variable, facts }| {
	name = facts.name
	allowed = allowed_growth(name)
	older = once_a_trip
	var $grown = False
	for store in facts.stores {
		at_line = "at line ${store.line.to_str()}"
		counted = match store.form {
			Item => Free
			OnePush(_) => Counted("is grown by `push`")
			Method if KavaCostSyntax.keeping_methods.contains(store.method) => Free
			Method if KavaCostSyntax.ungrowing_methods.contains(store.method) => Free
			# Run once, a spread adds the size of what it spreads, which
			# its own walk prices.
			Method if store.method == "push" and trips_past_reset(
				facts,
				store.loops,
			) == 0 and store.repeated != InFunction => {
				Counted("is grown by `push`")
			}
			Method if store.method == "push" => {
				spread = "is grown by `push` with a spread or several arguments"
				return Ok({ why: "`${name}` ${spread} ${at_line}", fix: allowed })
			}
			Method => {
				return Ok({
					why: "`${name}` is grown by `${store.method}` ${at_line}",
					fix: allowed,
				})
			}
			IndexAt({ key, stored }) => {
				if is_at_length(bindings, { key, variable }) {
					Counted("is written by index")
				} else if KavaCostReachedArrays.is_below_length(bindings, { key, variable }) {
					# An overwrite keeps the length but may grow an item (a
					# string doubled), which no trace follows: only arrays of
					# numbers and booleans are overwritten freely.
					if has_scalar_items(bindings, { variable, facts, overwrite: stored }) {
						Free
					} else {
						unproved = "with a value kava can't prove a number or a boolean"
						unscalar = "${unproved}, so an item may grow"
						only = "overwrite by index only an array of numbers or booleans"
						fix = "${only}; build a new array of the grown items instead"
						return Ok({
							why: "`${name}` is overwritten by index ${at_line} ${unscalar}",
							fix,
						})
					}
				} else {
					unproved = "at an index kava can't prove below its length"
					counter = "`for (let i = 0; i < ${name}.length; i++)`"
					overwrite = "to overwrite `${name}`, index it by the counter of ${counter}"
					fix = "${overwrite}; else ${allowed}"
					return Ok({ why: "`${name}` is written by index ${at_line} ${unproved}", fix })
				}
			}
		}
		match counted {
			Free => {}
			Counted(stored) => {
				$grown = True
				grown = "`${name}` ${stored}"
				trips = trips_past_reset(facts, store.loops)
				match store.repeated {
					InFunction => {
						inside = "inside a callback or a nested function ${at_line}"
						return Ok({
							why: "${grown} ${inside}, whose calls kava can't count",
							fix: older,
						})
					}
					_ if trips >= 2 => {
						nested = "inside nested loops ${at_line}, whose trips multiply"
						return Ok({ why: "${grown} ${nested}", fix: older })
					}
					_ => {}
				}
			}
		}
	}
	# A number or a string held elsewhere can't be grown there.
	holds = if is_scalar(facts) {
		[]
	} else {
		facts.holds
	}
	for hold in holds {
		at_line = "at line ${hold.line.to_str()}"
		held = match hold.how {
			InLiteral => Ok("is held in an array or an object written out ${at_line}")
			WrittenInto => Ok("is stored into another value ${at_line}")
			StoredBy(method) if KavaCostSyntax.keeping_methods.contains(method) => Err(Kept)
			StoredBy(method) => Ok("is passed to `${method}` of another value ${at_line}")
			Passed(function) => Ok("is passed to `${function}` ${at_line}")
			Captured => Ok("is named inside a callback or a nested function ${at_line}")
		}
		match held {
			Ok(how) => {
				unseen = "where another name may grow it unseen"
				fix = "hold `${name}` by its own name alone; ${allowed}"
				return Ok({ why: "`${name}` ${how}, ${unseen}", fix })
			}
			Err(Kept) => {}
		}
	}
	if $grown {
		for write in facts.writes {
			given = match write.assigned {
				Given(value) => !KavaBindings.alias_places(value).is_empty()
				ItemOf(_) => True
				_ => False
			}
			if given {
				at_line = "at line ${write.line.to_str()}"
				fix = "never grow `${name}` through a name it shares; ${allowed}"
				return Ok({
					why: "`${name}` is grown and is given another value itself ${at_line}",
					fix,
				})
			}
		}
	}
	Err(Bounded)
}

## Whether every value a local is given is a number, a string or a
## boolean, written out or computed (`0`, `n + 1`, `n++`, `` `a${b}` ``).
is_scalar : KavaBindings.VariableFacts -> Bool
is_scalar = |facts| facts.writes.all(
	|write| match write.assigned {
		Given(Number(_, _)) => True
		Given(Text(_)) => True
		Given(Boolean(_)) => True
		Given(Binary(_, _, _, _)) => True
		Given(Unary(_, _, _)) => True
		Given(Template(_, _, _)) => True
		Counted(_, _, _) => True
		_ => False
	},
) and !facts.writes.is_empty()

## How many loops round a store run it for each value of its local: the
## loops round it, less those round a reset of it (a fresh literal
## written as a loop body's first statement, KavaBindings.VariableWrite)
## that the store is inside.
trips_past_reset : KavaBindings.VariableFacts, List(U64) -> U64
trips_past_reset = |facts, loops| {
	var $kept = loops.len()
	for write in facts.writes {
		if write.reset and !write.loops.is_empty() and loops.starts_with(write.loops) {
			past = loops.len() - write.loops.len()
			if past < $kept {
				$kept = past
			}
		}
	}
	$kept
}

## Whether every value put into an array is a number or a boolean, as
## is_numeric reads it: each item of each literal it is
## given, each value pushed one at a time, and `overwrite`, the value
## asked about. Any other store or write is not.
has_scalar_items : KavaBindings.Bindings,
{
	variable : KavaBindings.Variable,
	facts : KavaBindings.VariableFacts,
	overwrite : Ast.Expression,
} -> Bool
has_scalar_items = |bindings, { variable, facts, overwrite }| {
	numeric = |tree| is_numeric(bindings, { tree, variable })
	given = facts.writes.all(
		|write| match write.assigned {
			Given(ArrayLit(items, _)) => items.all(
				|item| match item {
					Single(tree) => numeric(tree)
					Spread(_, _) => False
				},
			)
			_ => False
		},
	)
	stored = facts.stores.all(
		|store| match store.form {
			OnePush(tree) => numeric(tree)
			IndexAt({ stored: tree, .. }) => numeric(tree)
			Method => {
				is_kept = KavaCostSyntax.keeping_methods.contains(store.method)
				is_kept or KavaCostSyntax.ungrowing_methods.contains(store.method)
			}
			Item => False
		},
	)
	given and stored and numeric(overwrite)
}

## Whether a value is a number or a boolean by its shape: a number or a
## boolean written out, a comparison, an operator over such values, an
## item of the array asked about (`variable`, whose items are judged
## together), or a local given only numbers (a counter).
is_numeric : KavaBindings.Bindings,
{
	tree : Ast.Expression,
	variable : KavaBindings.Variable,
} -> Bool
is_numeric = |bindings, { tree, variable }| match tree {
	Number(_, _) => True
	Boolean(_) => True
	Unary(_, operand, _) => is_numeric(bindings, { tree: operand, variable })
	Binary(Less, _, _, _) => True
	Binary(LessOrEqual, _, _, _) => True
	Binary(Greater, _, _, _) => True
	Binary(GreaterOrEqual, _, _, _) => True
	Binary(_, left_side, right_side, _) => {
		is_left = is_numeric(bindings, { tree: left_side, variable })
		is_left and is_numeric(bindings, { tree: right_side, variable })
	}
	Index(
		Name(_, _, at),
		_,
		_,
	) => KavaBindings.place_at(bindings, { at, name: "" }) == Bound(variable)
	Name(name, _, at) => match KavaBindings.place_at(bindings, { at, name }) {
		Bound(local) => {
			writes = KavaBindings.facts_of(bindings, local).writes
			counts = |write| match write.assigned {
				Given(Number(_, _)) => True
				Counted(_, _, _) => True
				_ => False
			}
			!writes.is_empty() and writes.all(counts)
		}
		Free(_) => False
	}
	_ => False
}

## Whether an index is `b.length` of the array it writes.
is_at_length : KavaBindings.Bindings,
{
	key : Ast.Expression,
	variable : KavaBindings.Variable,
} -> Bool
is_at_length = |bindings, { key, variable }| match key {
	Member(
		Name(_, _, at),
		"length",
		_,
	) => KavaBindings.place_at(bindings, { at, name: "" }) == Bound(variable)
	_ => False
}

## Why a local written from its own value (`self_why`, directly or
## through other locals: `n = n + 1`, `ys = ys.concat(zs)`, `const m =
## n + 1; n = m`) grows past n: a plain write of it in a loop, run again
## each trip; else "". The allowed growth: a step by a number in one
## loop, `n = n + 1` (or `- 1`), as `n++` is, which is sized by its
## loop's trips. A counter stepped by `n++` or `n += 1` is a counted write
## (KavaBindings.Count), sized by its loop, and never reaches here.
looped_self_write : KavaBindings.VariableFacts, Str -> Str
looped_self_write = |facts, self_why| {
	for write in facts.writes {
		match (write.assigned, write.repeated) {
			(Given(_), Once) => {}
			(Given(value), InLoop) if is_number_step(value, facts.name) => {}
			(Given(_), _) => {
				return "${self_why}, again each trip of a loop"
			}
			_ => {}
		}
	}
	""
}

## Whether a value is `name + k` or `name - k` (`k + name` too), `k` a
## number written out: a counter's step.
is_number_step : Ast.Expression, Str -> Bool
is_number_step = |value, name| match value {
	Binary(
		Add,
		Name(read, _, _),
		Number(_, _),
		_,
	) => read == name
	Binary(
		Subtract,
		Name(read, _, _),
		Number(_, _),
		_,
	) => read == name
	Binary(
		Add,
		Number(_, _),
		Name(read, _, _),
		_,
	) => read == name
	_ => False
}

## The names a counter's loop sizes it by (KavaBindings.Count): its
## loop's size, read by KavaBindings.size_sources, or why kava can't
## size it.
counted_sources : {
	name : Str,
	line : U64,
	count : KavaBindings.Count,
} -> Try(
	List(
		{
			at : Ast.Where,
			name : Str,
			lengthed : Bool,
		},
	),
	[Untracked(Str)],
)
counted_sources = |{ name, line, count }| {
	at_line = "line ${line.to_str()}"
	match count {
		Unsized(unsized) => Err(Untracked("`${name}` ${unsized} (${at_line})"))
		By(size) => traced_trips(KavaBindings.size_sources(size), { name, at_line })
		LengthOf(array) => traced_trips(KavaBindings.length_sources(array), { name, at_line })
	}
}

## A loop's sources as read, or why a counter of its trips can't be traced.
traced_trips : Try(
	List(
		{
			at : Ast.Where,
			name : Str,
			lengthed : Bool,
		},
	),
	[Opaque],
),
{ name : Str, at_line : Str } -> Try(
	List(
		{
			at : Ast.Where,
			name : Str,
			lengthed : Bool,
		},
	),
	[Untracked(Str)],
)
traced_trips = |sources, { name, at_line }| match sources {
	Ok(found) => Ok(found)
	Err(Opaque) => {
		trips = "counts the trips of a loop at ${at_line}"
		Err(Untracked("`${name}` ${trips} whose size kava can't trace"))
	}
}
