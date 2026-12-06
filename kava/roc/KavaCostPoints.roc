## This module finds a span's points, for the static cost check
## (KavaCostCheck.roc): each place that costs (`points`), a walking builtin,
## a spread, a grown string, a loop's trips, a call of a declared function,
## a `new Set` or `new Map`, a call the cost table doesn't price; and the
## spans run again and again (`repeats_in`), loops' bodies and callbacks.

import js.Ast
import KavaBindings
import KavaCost
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostLoopTrips

KavaCostPoints :: [].{

	## The spans a function's tokens run again and again.
	repeats_in : KavaCostTypes.Judging, KavaCostTypes.Span -> List(KavaCostTypes.Repeat)
	repeats_in = |judging, span| {
		reader = judging.reader
		var $found = []
		for body in KavaCostSyntax.items_within(
			judging.index.bodies,
			{ key: |body| body.first, span },
		) {
			if body.past <= span.past {
				trips = KavaCostLoopTrips.loop_trips(judging, body)
				$found = $found.append({
					first: body.first,
					past: body.past,
					trips: trips,
					line: body.line,
					kind: Loop,
				})
			}
		}
		for site in KavaCostSyntax.items_within(
			judging.index.sites,
			{ key: |site| site.index, span },
		) {
			match site.kind {
				Called(method) if KavaCost.callback_methods.contains(method) => {
					opened = site.index + 1
					past = KavaState.past_closing(reader, opened)
					$found = $found.append({
						first: opened + 1,
						past: past.minus_saturated(1),
						trips: KavaCostPoints.walk_degree(reader, site.index),
						line: KavaState.token_at(reader, site.index).line,
						kind: Callback(method),
					})
				}
				_ => {}
			}
		}
		$found
	}

	## Every place in a function's tokens that costs more than a constant,
	## and each call of a declared function, in the order they are written.
	points : KavaCostTypes.Judging, KavaCostTypes.Span -> List(KavaCostTypes.Point)
	points = |judging, span| {
		reader = judging.reader
		var $found = []
		for body in KavaCostSyntax.items_within(
			judging.index.bodies,
			{ key: |body| body.first, span },
		) {
			if body.past <= span.past {
				trips = KavaCostLoopTrips.loop_trips(judging, body)
				if trips != KavaCostTypes.constant {
					$found = $found.append({
						index: KavaCostSyntax.keyword_of(judging.index, body),
						degree: trips,
						kind: Trips,
					})
				}
			}
		}
		for site in KavaCostSyntax.items_within(
			judging.index.sites,
			{ key: |site| site.index, span },
		) {
			if KavaCostTypes.is_within(span, site.index) {
				is_unknown = match site.kind {
					Called(method) => {
						called = { index: site.index, method }
						is_unknown_receiver(judging, called)
					}
					_ => False
				}
				point = match site.kind {
					Called(method) if is_unknown => {
						(named, _) = KavaCostSyntax.receiver_text(
							reader,
							{ index: site.index, method: method },
						)
						Ok({
							index: site.index,
							degree: KavaCostTypes.constant,
							kind: Unpriced({
								text: named,
								line: KavaState.token_at(reader, site.index).line,
								what: Receiver,
							}),
						})
					}
					Called("join") if !KavaCostSyntax.is_literal_separator(reader, site.index) => {
						Ok({
							index: site.index,
							degree: KavaCostTypes.constant,
							kind: Unpriced({
								text: "`join` with a separator that isn't a string literal",
								line: KavaState.token_at(reader, site.index).line,
								what: Method,
							}),
						})
					}
					Called(method) if walks_receiver(method) => {
						Ok({
							index: site.index,
							degree: KavaCostPoints.walk_degree(reader, site.index),
							kind: Walked(method),
						})
					}
					Called(method) if KavaCost.is_costed_method(method) => Err(Free)
					Called(method) => {
						(named, _) = KavaCostSyntax.receiver_text(
							reader,
							{ index: site.index, method: method },
						)
						Ok({
							index: site.index,
							degree: KavaCostTypes.constant,
							kind: Unpriced({
								text: named,
								line: KavaState.token_at(reader, site.index).line,
								what: Method,
							}),
						})
					}
					Spread => Ok({
						index: site.index,
						degree: KavaCostTypes.linear,
						kind: Spread,
					})
					Grown(name) => grown_point(
						judging,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
					GrownBy(name) => grown_point(
						judging,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
				}
				match point {
					Ok(found) if is_costly(found) => {
						$found = $found.append(found)
					}
					_ => {}
				}
			}
		}
		# A call of a value, an element's or a call's result (`fs[0]()`,
		# `m.get("g")()`), which kava can't resolve to a function.
		var $at = span.first
		while $at < span.past {
			match value_call_at(reader, $at) {
				Ok(text) => {
					$found = $found.append({
						index: $at,
						degree: KavaCostTypes.constant,
						kind: Unpriced({
							text,
							line: KavaState.token_at(reader, $at).line,
							what: Value,
						}),
					})
				}
				Err(NotValueCall) => {}
			}
			# A rest in a destructuring copies its source, as a spread does.
			match KavaCostSyntax.rest_source(reader, $at) {
				Ok(_) => {
					$found = $found.append({
						index: $at,
						degree: KavaCostTypes.linear,
						kind: Spread,
					})
				}
				Err(NotRest) => {}
			}
			$at = $at + 1
		}
		for met in KavaCostSyntax.uses_in(judging.index, span) {
			callee = KavaCostSyntax.callee_at(judging, met.index)
			is_value = callee == Value
			is_function = callee == Function
			if KavaCostSyntax.is_call(reader, met) and is_value {
				before = KavaState.token_at(reader, met.index.minus_saturated(1))
				text = if before.kind == Name("new") {
					"`new ${met.name}(...)`"
				} else {
					"`${met.name}(...)`"
				}
				$found = $found.append({
					index: met.index,
					degree: KavaCostTypes.constant,
					kind: Unpriced({
						text,
						line: KavaState.token_at(reader, met.index).line,
						what: Value,
					}),
				})
			} else if KavaCostSyntax.is_value_use(reader, met) and is_function {
				# A declared function handed on as a value (a callback) may be
				# called wherever it goes: it costs as a call of it.
				match KavaCostTypes.summary_of(judging, met.name) {
					Ok(summary) => {
						$found = $found.append({
							index: met.index,
							degree: KavaCostTypes.summary_degree(summary),
							kind: Calls(met.name),
						})
					}
					Err(NotDeclared) => {}
				}
			} else if KavaCostSyntax.is_call(reader, met) {
				match KavaCostTypes.summary_of(judging, met.name) {
					Ok(summary) => {
						$found = $found.append({
							index: met.index,
							degree: KavaCostTypes.summary_degree(summary),
							kind: Calls(met.name),
						})
					}
					Err(NotDeclared) => match undeclared_point(reader, met) {
						Ok(found) => {
							$found = $found.append(found)
						}
						Err(Free) => {}
					}
				}
			}
		}
		$found.sort_with(
			|one, other|
				if one.index < other.index {
					Before
				} else if one.index > other.index {
					After
				} else {
					Same
				},
		)
	}

	## The degree of a callback builtin's or a walking builtin's call at
	## `index`: none on a receiver of a constant size, else linear, and a
	## `sort`'s linearithmic.
	walk_degree : KavaState.State, U64 -> KavaCostTypes.Degree
	walk_degree = |reader, index|
		if KavaCostPoints.is_constant_size(
			reader,
			index,
		) and has_constant_arguments(reader, index) {
			KavaCostTypes.constant
		} else if KavaState.token_at(reader, index).kind == Name("sort") {
			KavaCostTypes.linearithmic
		} else {
			KavaCostTypes.linear
		}

	## Whether the receiver of the method named at `index` (after its `.`)
	## is a string or an array written out in place, with no spread.
	is_constant_size : KavaState.State, U64 -> Bool
	is_constant_size = |reader, index| {
		receiver_end = index.minus_saturated(2)
		match KavaState.token_at(reader, receiver_end).kind {
			Text(_) => True
			TemplateWhole(_) => True
			Punct("]") => KavaCostSyntax.is_array_literal(reader, receiver_end)
			_ => False
		}
	}

	## A call's arguments, the call's `(` at `opened`, each a walked array
	## but one of a constant size (`is_constant_piece`).
	arguments_at : KavaState.State, U64 -> List({ range : KavaCostTypes.Span, is_array : Bool })
	arguments_at = |reader, opened| {
		if KavaState.token_at(reader, opened).kind != Punct("(") {
			return []
		}
		closed = KavaState.past_closing(reader, opened)
		pieces = KavaCostSyntax.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		pieces
			.drop_if(|piece| is_constant_piece(reader, piece))
			.map(|piece| { range: piece, is_array: True })
	}

	## Whether the cost table charges a method its arguments' lengths too.
	walks_arguments : Str -> Bool
	walks_arguments = |method| KavaCost.builtins.any(
		|builtin| builtin.method == method and builtin.measure == ReceiverAndArgumentLengths,
	)

	## What the loops round a point run, one inside the other.
	trips_of : List(KavaCostTypes.Repeat) -> KavaCostTypes.Degree
	trips_of = |enclosing_loops| {
		var $sum = KavaCostTypes.constant
		for repeat in enclosing_loops {
			$sum = KavaCostTypes.plus($sum, repeat.trips)
		}
		$sum
	}
}

## Whether a method the table prices is called on a receiver kava can't
## trace to an array, a string, a Set or a Map (`is_known_receiver`).
is_unknown_receiver : KavaCostTypes.Judging, { index : U64, method : Str } -> Bool
is_unknown_receiver = |judging, { index, method }| {
	is_priced = KavaCost.is_costed_method(method)
	is_priced and !is_known_receiver(judging, index)
}

## Whether a priced method's receiver, the method named at `index`, is
## known to be an array, a string, a Set or a Map, so the table's price
## holds: a literal; a parameter (each claimed one is measured on its
## size generator's arrays); a free name (a builtin, `Math`); a local
## typed as one; a local whose every plain value is one
## (`array_like`); or an element of one, or a keeping method's result
## on one, written after it. A field (`o.a.push`), a call of a declared
## function (`same(xs).push`), `?.`, or a local given an object or a
## function's result is unknown: the call is unpriced.
is_known_receiver : KavaCostTypes.Judging, U64 -> Bool
is_known_receiver = |judging, index| {
	reader = judging.reader
	kind = |at| KavaState.token_at(reader, at).kind
	span = KavaCostSyntax.receiver_range(reader, index)
	if kind(index.minus_saturated(1)) == Punct("?.") {
		return False
	}
	is_wrapped = KavaState.past_closing(reader, span.first) == span.past
	match kind(span.first) {
		Text(_) => True
		TemplateWhole(_) => True
		Punct("[") => True
		Punct("(") if is_wrapped and span.past == span.first + 3 => is_known_name(
			judging,
			span.first + 1,
		)
		Name(_) => {
			# The chain after the name: indexes and keeping methods' calls.
			var $at = span.first + 1
			var $is_known = True
			while $at < span.past and $is_known {
				here = kind($at)
				if here == Punct("[") {
					$at = KavaState.past_closing(reader, $at)
				} else if here == Punct(".") {
					match (kind($at + 1), kind($at + 2)) {
						(Name(method), Punct("(")) if KavaCost.is_costed_method(method) => {
							$at = KavaState.past_closing(reader, $at + 2)
						}
						_ => {
							$is_known = False
						}
					}
				} else {
					$is_known = False
				}
			}
			$is_known and is_known_name(judging, span.first)
		}
		_ => False
	}
}

## Whether the name at `at` holds an array, a string, a Set or a Map, by
## `is_known_receiver`'s rule.
is_known_name : KavaCostTypes.Judging, U64 -> Bool
is_known_name = |judging, at| {
	reader = judging.reader
	here = KavaState.token_at(reader, at)
	placed = { line: here.line, column: here.column }
	word = match here.kind {
		Name(name) => name
		_ => return False
	}
	match KavaBindings.place_at(judging.bindings, { at: placed, name: word }) {
		Free(_) => True
		Bound(variable) => is_known_variable(judging, { variable, seen: Set.empty() })
	}
}

is_known_variable : KavaCostTypes.Judging,
{
	variable : KavaBindings.Variable,
	seen : Set(Str),
} -> Bool
is_known_variable = |judging, { variable, seen }| {
	key = KavaBindings.key_of(variable)
	facts = KavaBindings.facts_of(judging.bindings, variable)
	if seen.contains(key) or facts.origin == Parameter {
		return True
	}
	is_typed = judging.flow.typed.contains(key)
	if is_typed {
		return True
	}
	inner = seen.insert(key)
	var $values = []
	for write in facts.writes {
		match write.assigned {
			Given(value) => {
				$values = $values.append(value)
			}
			Mixed(_, _) => {}
			Counted(_, _, _) => {}
			ItemOf(_) => {}
		}
	}
	!$values.is_empty() and $values.all(
		|value| is_array_like(judging, { given: value, seen: inner }),
	)
}

## Whether a value is an array, a string, a Set or a Map, by its shape.
is_array_like : KavaCostTypes.Judging, { given : Ast.Expression, seen : Set(Str) } -> Bool
is_array_like = |judging, { given, seen }| match given {
	ArrayLit(_, _) => True
	Text(_) => True
	Template(_, _, _) => True
	New(
		Name(name, _, _),
		_,
		_,
	) => KavaCost.constructors.contains(name)
	Name(name, _, at) => match KavaBindings.place_at(judging.bindings, { at, name }) {
		Bound(variable) => is_known_variable(judging, { variable, seen })
		Free(_) => True
	}
	Call(
		Member(receiver, method, _),
		_,
		_,
	) if KavaCost.is_costed_method(method) => {
		is_array_like(judging, { given: receiver, seen })
	}
	Call(
		Name(name, _, _),
		_,
		_,
	) => KavaCost.constant_functions.contains(name)
	Index(receiver, _, _) => is_array_like(judging, { given: receiver, seen })
	Conditional(_, yes, no) => {
		is_yes = is_array_like(judging, { given: yes, seen })
		is_yes and is_array_like(judging, { given: no, seen })
	}
	Logical(_, left_side, right_side) => {
		is_left = is_array_like(judging, { given: left_side, seen })
		is_left and is_array_like(judging, { given: right_side, seen })
	}
	_ => False
}

## A string grown by name: a point unless the function declares it owned
## (`own let s`), whose append is O(1) amortized, or the name holds a
## number (the flow's `numeric`), whose `+=` or `n = n + 1` adds.
grown_point : KavaCostTypes.Judging,
{
	index : U64,
	name : Str,
	span : KavaCostTypes.Span,
} -> Try(KavaCostTypes.Point, [Free])
grown_point = |judging, grown| {
	reader = judging.reader
	is_owned = reader.owned_declared.any(
		|declared| {
			spelled = KavaState.one_line(
				reader,
				{ first: declared.index, past: declared.index + 1 },
			)
			KavaCostTypes.is_within(grown.span, declared.index) and spelled == grown.name
		},
	)
	here = KavaState.token_at(reader, grown.index)
	is_number = match KavaBindings.place_at(
		judging.bindings,
		{ at: { line: here.line, column: here.column }, name: grown.name },
	) {
		Bound(variable) => judging.flow.numeric.contains(KavaBindings.key_of(variable))
		Free(_) => False
	}
	if is_owned or is_number {
		Err(Free)
	} else {
		Ok({
			index: grown.index,
			degree: KavaCostTypes.linear,
			kind: Grown(grown.name),
		})
	}
}

## The callee as a fault names it, when the `(` at `at` calls the value
## an element or a call gives (`fs[0](...)`, `m.get("g")(...)`): no
## name kava resolves to a function, so its cost is unknown.
value_call_at : KavaState.State, U64 -> Try(Str, [NotValueCall])
value_call_at = |reader, at| {
	kind = |index| KavaState.token_at(reader, index).kind
	before = kind(at.minus_saturated(1))
	if kind(at) != Punct("(") or (before != Punct("]") and before != Punct(")")) {
		return Err(NotValueCall)
	}
	# A `)` that closes a statement's head (`if (c) (f)(x)`) calls nothing.
	head_open = KavaCostSyntax.opening_of(reader, at.minus_saturated(1))
	is_head = match kind(head_open.minus_saturated(1)) {
		Name(word) => ["if", "while", "for", "switch", "catch", "function"].contains(word)
		_ => False
	}
	if before == Punct(")") and is_head {
		return Err(NotValueCall)
	}
	callee = KavaCostSyntax.receiver_range(reader, at + 1)
	Ok("`${KavaState.one_line(reader, callee)}(...)`")
}

## The point at a call of a name the program doesn't declare: none for
## kava's conversions and a `new Set()` or `new Map()` with no arguments,
## linear for one that copies its argument (`new Set(xs)`), and unpriced
## for any other, a builtin the cost table doesn't name or a function
## value's call (`f(x)`), whose cost the check can't see.
undeclared_point : KavaState.State, KavaState.Use -> Try(KavaCostTypes.Point, [Free])
undeclared_point = |reader, met| {
	is_new = KavaState.token_at(reader, met.index.minus_saturated(1)).kind == Name("new")
	if !is_new and KavaCost.constant_functions.contains(met.name) {
		Err(Free)
	} else if is_new and KavaCost.constructors.contains(met.name) {
		if KavaState.token_at(reader, met.index + 2).kind == Punct(")") {
			Err(Free)
		} else {
			Ok({
				index: met.index,
				degree: KavaCostTypes.linear,
				kind: Built(met.name),
			})
		}
	} else {
		text = if is_new {
			"`new ${met.name}`"
		} else {
			"`${met.name}`"
		}
		Ok({
			index: met.index,
			degree: KavaCostTypes.constant,
			kind: Unpriced({
				text: text,
				line: KavaState.token_at(reader, met.index).line,
				what: Function,
			}),
		})
	}
}

## Whether a point is one to judge: it costs more than a constant, or the
## cost table doesn't price it.
is_costly : KavaCostTypes.Point -> Bool
is_costly = |point| {
	is_dear = point.degree != KavaCostTypes.constant
	is_dear or is_unpriced(point.kind)
}

is_unpriced : KavaCostTypes.PointKind -> Bool
is_unpriced = |kind| match kind {
	Unpriced(_) => True
	_ => False
}

## Whether a builtin that walks its arguments too (`concat`) is given
## only strings and arrays written out in place; any other is.
has_constant_arguments : KavaState.State, U64 -> Bool
has_constant_arguments = |reader, index| match KavaState.token_at(reader, index).kind {
	Name(method) if KavaCostPoints.walks_arguments(method) => KavaCostPoints.arguments_at(
		reader,
		index + 1,
	).is_empty()
	_ => True
}

## Whether the cost table charges a method its receiver's length (or its
## result's, a copy of part of it).
walks_receiver : Str -> Bool
walks_receiver = |method| KavaCost.builtins.any(
	|builtin| builtin.method == method and measures_receiver(builtin.measure),
)

measures_receiver : KavaCost.Measure -> Bool
measures_receiver = |measure| match measure {
	ReceiverLength => True
	ReceiverAndArgumentLengths => True
	ReceiverAndArgumentCount => True
	ReceiverSorted => True
	ResultLength => True
	One => False
}

## Whether a piece is a string or an array written out in place.
is_constant_piece : KavaState.State, KavaCostTypes.Span -> Bool
is_constant_piece = |reader, piece| {
	last = piece.past.minus_saturated(1)
	match KavaState.token_at(reader, piece.first).kind {
		Text(_) => piece.past == piece.first + 1
		TemplateWhole(_) => piece.past == piece.first + 1
		Punct("[") => {
			is_closed = KavaState.token_at(reader, last).kind == Punct("]")
			is_closed and KavaCostSyntax.opening_of(
				reader,
				last,
			) == piece.first and KavaCostSyntax.is_array_literal(reader, last)
		}
		_ => False
	}
}

## `includes` and `splice` walk their receiver.
expect walks_receiver("includes") and walks_receiver("splice")

## `slice` copies what it returns, and a Set's `has` is hashed.
expect walks_receiver("slice") and !walks_receiver("has")

## `push`, O(1) amortized, walks nothing, and `flatMap`, which the table
## doesn't name, is no method it prices.
expect {
	is_push_priced = !walks_receiver("push") and KavaCost.is_costed_method("push")
	is_push_priced and !KavaCost.is_costed_method("flatMap")
}
