## This module holds what an unclaimed function walks, in its parameters'
## terms (`parameter_walks`), for the static cost check (KavaCostCheck.roc):
## the sizes of its parameters its loops, walks and callees run over, so a
## call of it walks each one through the argument the call passes
## (`call_walks`, `callee_items`).

import KavaBindings
import KavaCostSize
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostLoopTrips
import KavaCostFloors
import KavaCostReachedArrays
import KavaCostPoints
import KavaCostSummaries

KavaCostParameterWalks :: [].{

	## Nothing, or the item walk an unclaimed callee makes, or any unclaimed
	## function it reaches: a loop or a walk there whose size is an item of
	## an array from outside that function (its parameter's rows,
	## `for (const row of g) for (const c of row)`), which no claim names,
	## so the caller's claim can't bound it however the callee is priced.
	callee_items : KavaCostTypes.Judging,
	{
		name : Str,
		costed : KavaState.Costed,
	} -> Try({}, [Walks(Str)])
	callee_items = |judging, { name, costed }| {
		claimed = match costed.claim.over {
			Over({ size, .. }) => "the claim `${size.text}`"
			Constant => "the claim"
		}
		reached = KavaCostSummaries.reached_by(judging.reaches, name).to_list()
		for callee in [name].concat(reached) {
			is_unclaimed = match KavaCostTypes.summary_of(judging, callee) {
				Ok(Inferred(_, _)) => True
				_ => False
			}
			declared = if is_unclaimed {
				judging.reader.functions.keep_if(|one| one.name == callee)
			} else {
				[]
			}
			for function in declared {
				span = { first: function.first, past: function.past }
				match items_walked(judging, { span, name: callee }) {
					Ok({}) => {}
					Err(Walks(why)) => {
						return Err(Walks("${why}, so ${claimed} can't bound it"))
					}
				}
			}
		}
		Ok({})
	}

	## What the function `name` whose body is `span` walks, in its
	## parameters' terms (ParameterWalks).
	parameter_walks : KavaCostTypes.Judging,
	{
		span : KavaCostTypes.Span,
		name : Str,
	} -> KavaCostTypes.ParameterWalks
	parameter_walks = |judging, { span, name }| {
		reader = judging.reader
		owner = KavaCostSyntax.owner_named(judging, { span, name })
		var $found = []
		for point in KavaCostPoints.points(judging, span) {
			line = KavaState.token_at(reader, point.index).line.to_str()
			at_line = "`${name}` at line ${line}"
			walks = match point.kind {
				Calls(callee) => match KavaCostParameterWalks.call_walks(
					judging,
					{ point, callee },
				) {
					Ok(passed) => passed
					Err(Unbounded(why)) => return Unbounded("${at_line} calls `${callee}`, ${why}")
				}
				Trips => match KavaCostParameterWalks.loop_walks(
					judging,
					{ keyword: point.index, owner },
				) {
					Ok(walked) => walked.walks.map(
						|walk| {
							range: walk.range,
							is_array: walk.is_array,
							each: False,
						},
					)
					Err(Unsized) => []
					Err(_) => return Unbounded("${at_line} counts in a form kava can't judge")
				}
				_ => point_walks(judging, { point, owner })
			}
			for walk in walks {
				match parameters_reached(
					judging,
					{
						range: walk.range,
						lengthed: walk.is_array,
						each: walk.each,
						owner,
					},
				) {
					Ok(reached) => {
						$found = $found.concat(reached)
					}
					Err(Unbounded(why)) => return Unbounded("${at_line} walks ${why}")
				}
			}
		}
		Parameters($found)
	}

	## What a call walks of the caller's sizes: the arguments it passes for
	## each parameter the callee walks (its claim's, or its ParameterWalks),
	## each with whether its length is walked.
	call_walks : KavaCostTypes.Judging,
	{ point : KavaCostTypes.Point, callee : Str } -> Try(
		List(
			{
				range : KavaCostTypes.Span,
				is_array : Bool,
				each : Bool,
			},
		),
		[Unbounded(Str)],
	)
	call_walks = |judging, { point, callee }| {
		reader = judging.reader
		walked = walked_parameters(judging, callee)?
		if walked.is_empty() {
			return Ok([])
		}
		if KavaState.token_at(reader, point.index + 1).kind != Punct("(") {
			unread = "so kava can't read what its parameters are given"
			return Err(Unbounded("handed on as a value, ${unread}"))
		}
		var $walks = []
		for passed in KavaCostParameterWalks.passed_arguments(
			reader,
			{ index: point.index, callee },
		).passed {
			for walk in walked {
				if walk.parameter == passed.parameter {
					$walks = $walks.append({
						range: passed.argument,
						is_array: walk.lengthed,
						each: False,
					})
				}
			}
		}
		Ok($walks)
	}

	## The arguments a call of a declared function passes, `callee(...)` at
	## the token `index`, each with the callee's parameter it is given for,
	## in the parameters' order (a parameter given nothing is left out), and
	## the token past the call's `)`.
	passed_arguments : KavaState.State,
	{ index : U64, callee : Str } -> {
		passed : List({ parameter : Str, argument : KavaCostTypes.Span }),
		past : U64,
	}
	passed_arguments = |reader, { index, callee }| {
		opened = index + 1
		closed = KavaState.past_closing(reader, opened)
		arguments = KavaCostSyntax.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		passed = List.map2(
			KavaCostSyntax.parameters_of(reader, callee),
			arguments,
			|parameter, piece| { parameter, argument: KavaCostSyntax.bare(reader, piece) },
		)
		{ passed, past: closed }
	}

	## What a loop at its keyword walks: a `for (... of e)`'s `e`, an array;
	## or a counting loop's trips, read from its init, test and update
	## together. Counting up, `i++` (or `++i`, `i += k`, a doubling's `w *= 2`)
	## under `i < e`, `i <= e`, `e > i` or `e >= i`, it walks `e`; counting
	## down, `i--` (or `--i`, `i -= k`) from `let i = s` over `i > e`, `i >= e`,
	## `e < i` or `e <= i`, it walks `s`. The other end, the floor (up's
	## start, down's `e`), must be at least 0 (`KavaCostFloors.is_floored`), or a loop could
	## run past its bound's trips (`Unfloored`); a step `k` is a number of at
	## least 1, or a parameter the function never writes whose own `requires`
	## proves it at least 1 (`Unstepped`). Any other `for` is `Unjudged`,
	## refused in a claimed function; a `while` isn't judged here.
	loop_walks : KavaCostTypes.Judging,
	{ keyword : U64, owner : KavaCostTypes.Owner } -> Try(
		{
			walks : List({ range : KavaCostTypes.Span, is_array : Bool }),
			floors : List(KavaCostTypes.Span),
		},
		[
			Unsized,
			Unjudged,
			Unstepped(Str),
			Unfloored(KavaCostFloors.Unfloored),
			Rewritten(Str),
		],
	)
	loop_walks = |judging, { keyword, owner }| {
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		if kind(keyword) == Name("while") {
			# A `while` is judged only as a binary search's halving: any
			# other runs as often as its body says, which kava can't read.
			is_halving = judging.index.bodies.any(
				|body| {
					is_its = KavaCostSyntax.keyword_of(judging.index, body) == keyword
					is_its and KavaCostLoopTrips.has_halving_trips(judging, body)
				},
			)
			if !is_halving {
				return Err(Unjudged)
			}
			# Its gap runs from `lo`'s first value up to `hi`'s, read as a
			# counting loop's floor and ceiling are.
			initial = |named| {
				match KavaCostLoopTrips.declaration_of(judging, named) {
					Ok(declared) => typed_value(reader, declared)
					Err(Undeclared) => Err(Untyped)
				}
			}
			(floor, ceiling) = match (initial(keyword + 2), initial(keyword + 4)) {
				(Ok(low), Ok(high)) => (low, high)
				_ => return Err(Unjudged)
			}
			low = match KavaCostSyntax.token_place(judging, keyword + 2) {
				Bound(variable) => variable
				Free(_) => return Err(Unjudged)
			}
			if !KavaCostFloors.is_floored(judging, { owner, floor: Started(low) }) {
				return Err(
					Unfloored(
						KavaCostFloors.floor_fault(judging, { owner, range: floor, way: From }),
					),
				)
			}
			return Ok({ walks: [{ range: ceiling, is_array: False }], floors: [floor] })
		}
		if kind(keyword) != Name("for") {
			return Err(Unsized)
		}
		if kind(keyword + 1) != Punct("(") {
			return Err(Unjudged)
		}
		head_past = KavaState.past_closing(reader, keyword + 1).minus_saturated(1)
		head = { first: keyword + 2, past: head_past }
		pieces = KavaCostSyntax.head_pieces(reader, keyword)
		if pieces.len() == 1 {
			# `for (const x of e)`: the `of` outside brackets.
			var $at = head.first
			var $depth = 0
			while $at < head.past {
				here = kind($at)
				if here == Punct("(") or here == Punct("[") or here == Punct("{") {
					$depth = $depth + 1
				} else if here == Punct(")") or here == Punct("]") or here == Punct("}") {
					$depth = $depth.minus_saturated(1)
				} else if $depth == 0 and here == Name("of") {
					walked = { range: { first: $at + 1, past: head.past }, is_array: True }
					return Ok({ walks: [walked], floors: [] })
				}
				$at = $at + 1
			}
			return Err(Unjudged)
		}
		(init, test, update) = match pieces {
			[first, second, third] => (first, KavaCostSyntax.inside_parens(reader, second), third)
			_ => return Err(Unjudged)
		}
		step = match KavaCostLoopTrips.step_of(reader, update) {
			Ok(stepped) => stepped
			Err(Unjudged) => return Err(Unjudged)
		}
		match step.by {
			ByName(at) => {
				stepped = KavaCostSyntax.token_place(judging, at)
				if KavaCostFloors.parameter_floor(
					judging,
					{ owner, place: stepped },
				) != AtLeastOne {
					return Err(Unstepped(KavaState.one_line(reader, { first: at, past: at + 1 })))
				}
			}
			ByNumber => {}
			Doubled => {}
		}
		counter = step.counter
		# The counter is written by its declaration and its update alone,
		# never in the body nor by a function the body declares.
		counter_at = KavaState.token_at(reader, init.first + 1)
		counter_place = KavaBindings.place_at(
			judging.bindings,
			{ at: { line: counter_at.line, column: counter_at.column }, name: counter },
		)
		counter_variable = match counter_place {
			Bound(variable) if KavaBindings.facts_of(
				judging.bindings,
				variable,
			).writes.len() <= 2 => variable
			_ => return Err(Rewritten(counter))
		}
		first_is = kind(test.first) == Name(counter)
		last_is = test.past >= test.first + 3 and kind(test.past - 1) == Name(counter)
		before_last = kind(test.past.minus_saturated(2))
		start = match KavaCostLoopTrips.counter_start(reader, { init, counter }) {
			Ok(from) => from
			Err(Unjudged) => return Err(Unjudged)
		}
		is_above = |here| here == Punct(">") or here == Punct(">=")
		bound = if step.up and first_is and KavaCostSyntax.is_bound(kind(test.first + 1)) {
			{ first: test.first + 2, past: test.past }
		} else if step.up and last_is and is_above(before_last) {
			{ first: test.first, past: test.past - 2 }
		} else if !step.up and first_is and is_above(kind(test.first + 1)) {
			{ first: test.first + 2, past: test.past }
		} else if !step.up and last_is and KavaCostSyntax.is_bound(before_last) {
			{ first: test.first, past: test.past - 2 }
		} else {
			return Err(Unjudged)
		}
		is_one_or_more = match KavaState.token_at(reader, start.first).kind {
			Number(value, _) => value >= 1 and start.past == start.first + 1
			_ => False
		}
		if step.by == Doubled and !is_one_or_more {
			return Err(Unjudged)
		}
		# Counting up, the floor is the counter's start, judged from its
		# declaration; counting down, it is the bound, judged from the test
		# the bindings keep by the counter's place.
		(ceiling, floor, judged, way) = if step.up {
			(bound, start, Started(counter_variable), From)
		} else {
			placed = { line: counter_at.line, column: counter_at.column }
			below = match judging.bindings.counted_tests.get(placed) {
				Ok(tested) => KavaCostFloors.down_floor(tested, counter)
				Err(KeyNotFound) => Err(Untested)
			}
			match below {
				Ok(floored) => (start, bound, Below(floored), DownTo)
				Err(Untested) => return Err(Unjudged)
			}
		}
		if !KavaCostFloors.is_floored(judging, { owner, floor: judged }) {
			return Err(Unfloored(KavaCostFloors.floor_fault(judging, { owner, range: floor, way })))
		}
		Ok({ walks: [{ range: ceiling, is_array: False }], floors: [floor] })
	}
}

## A typed `let name: T = value;`'s value, by its name's token there.
typed_value : KavaState.State, U64 -> Try(KavaCostTypes.Span, [Untyped])
typed_value = |reader, declared| {
	kind = |at| KavaState.token_at(reader, at).kind
	if kind(declared + 1) != Punct(":") or kind(declared + 3) != Punct("=") {
		return Err(Untyped)
	}
	first = declared + 4
	var $at = first
	while $at < reader.tokens.len() and kind($at) != Punct(";") {
		$at = if kind($at) == Punct("(") or kind($at) == Punct("[") {
			KavaState.past_closing(reader, $at)
		} else {
			$at + 1
		}
	}
	Ok({ first, past: $at })
}

## Nothing, or the first walk in the function `name` whose body is
## `span` of an item of an array from outside it (`callee_items`).
items_walked : KavaCostTypes.Judging,
{
	span : KavaCostTypes.Span,
	name : Str,
} -> Try({}, [Walks(Str)])
items_walked = |judging, { span, name }| {
	reader = judging.reader
	owner = KavaCostSyntax.owner_named(judging, { span, name })
	for point in KavaCostPoints.points(judging, span) {
		line = KavaState.token_at(reader, point.index).line.to_str()
		for walk in point_walks(judging, { point, owner }) {
			roots = KavaCostSyntax.size_roots(reader, walk.range) ?? []
			for root in roots {
				here = KavaState.token_at(reader, root.at)
				at = { line: here.line, column: here.column }
				place = KavaBindings.place_at(judging.bindings, { at, name: root.name })
				asked = {
					place,
					name: root.name,
					owner,
					element: walk.each,
				}
				match KavaCostReachedArrays.reached_arrays(judging.bindings, asked) {
					Err(Itemed(why)) => {
						return Err(Walks("and in `${name}` at line ${line} ${why}"))
					}
					Ok(found) if walk.each and !found.is_empty() => {
						copies = "a rest at line ${line} of `${name}` copies each item"
						return Err(Walks("${copies}, and no claim names an item's size"))
					}
					_ => {}
				}
			}
		}
	}
	Ok({})
}

## The parameters of the function `owner` a walked expression's size
## comes from, or why it comes from something else.
parameters_reached : KavaCostTypes.Judging,
{
	range : KavaCostTypes.Span,
	lengthed : Bool,
	each : Bool,
	owner : KavaCostTypes.Owner,
} -> Try(List({ parameter : Str, lengthed : Bool }), [Unbounded(Str)])
parameters_reached = |judging, { range, lengthed, each, owner }| {
	reader = judging.reader
	text = KavaState.one_line(reader, range)
	roots = match KavaCostSyntax.size_roots(reader, range) {
		Ok(traced) => traced
		Err(Unresolved) => return Err(Unbounded("`${text}`, whose size kava can't trace"))
	}
	var $found = []
	for root in roots {
		here = KavaState.token_at(reader, root.at)
		at = { line: here.line, column: here.column }
		place = KavaBindings.place_at(judging.bindings, { at, name: root.name })
		asked = {
			place,
			name: root.name,
			owner,
			element: each,
		}
		match KavaCostReachedArrays.reached_arrays(judging.bindings, asked) {
			Ok(reached) => {
				if each and !reached.is_empty() {
					unnamed = "and no claim names an item's size"
					return Err(Unbounded("each item of `${text}`, ${unnamed}"))
				}
				for held in reached {
					if !held.is_parameter {
						reaches = "which reaches `${held.name}`"
						return Err(Unbounded("`${text}`, ${reaches}, no parameter of it"))
					}
					$found = $found.append({
						parameter: held.name,
						lengthed: lengthed or root.lengthed or held.lengthed,
					})
				}
			}
			Err(Untracked(why)) => return Err(Unbounded("`${text}`, and ${why}"))
			Err(Itemed(why)) => return Err(Unbounded("`${text}`, and ${why}"))
			Err(Overgrown(fault)) => return Err(Unbounded("`${text}`, and ${fault.why}"))
		}
	}
	Ok($found)
}

## The parameters a function walks: a claimed one's claim's roots, an
## unclaimed one's ParameterWalks; none for another (recursive, unknown
## or not declared, each refused elsewhere).
walked_parameters : KavaCostTypes.Judging,
Str -> Try(
	List({ parameter : Str, lengthed : Bool }),
	[Unbounded(Str)],
)
walked_parameters = |judging, callee| match KavaCostTypes.summary_of(judging, callee) {
	Ok(Claimed(claim)) => match claim.over {
		Over({ size, .. }) => Ok(
			KavaCostSize.roots(size).map(
				|root| { parameter: root, lengthed: KavaCostSize.is_length(size, root) },
			),
		)
		Constant => Ok([])
	}
	Ok(Inferred(_, _)) => match judging.walked.get(callee) {
		Ok(Parameters(found)) => Ok(found)
		Ok(Unbounded(why)) => Err(Unbounded(why))
		Err(_) => Ok([])
	}
	_ => Ok([])
}

## What a point walks, for `callee_items`: a loop's walked sizes, a
## walking builtin's receiver and walked arguments, a spread's operand or
## a rest's source, `each` when a rest in a loop's head copies each item
## of it.
point_walks : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	owner : KavaCostTypes.Owner,
} -> List(
	{
		range : KavaCostTypes.Span,
		is_array : Bool,
		each : Bool,
	},
)
point_walks = |judging, { point, owner }| {
	reader = judging.reader
	match point.kind {
		Trips => match KavaCostParameterWalks.loop_walks(judging, { keyword: point.index, owner }) {
			Ok(walked) => whole_walks(walked.walks)
			Err(_) => []
		}
		Walked(method) => {
			receiver = if KavaCostPoints.is_constant_size(reader, point.index) {
				[]
			} else {
				[
					{
						range: KavaCostSyntax.receiver_range(reader, point.index),
						is_array: True,
						each: False,
					},
				]
			}
			arguments = if KavaCostPoints.walks_arguments(method) {
				whole_walks(KavaCostPoints.arguments_at(reader, point.index + 1))
			} else {
				[]
			}
			receiver.concat(arguments)
		}
		Built(_) => whole_walks(KavaCostPoints.arguments_at(reader, point.index + 1))
		Spread => match KavaCostSyntax.rest_source(reader, point.index) {
			Ok({ span, each }) => [{ range: span, is_array: True, each }]
			Err(NotRest) => {
				operand = KavaCostSyntax.value_from(reader, point.index + 1)
				[
					{
						range: operand,
						is_array: True,
						each: False,
					},
				]
			}
		}
		_ => []
	}
}

## Walks of a whole array each (`each` False), for `point_walks`. A
## function of its own, not a closure there: the pinned Roc's release build
## (`--opt=speed`) segfaults in its monotype step on a local closure whose
## body holds a lambda, beside a match that destructures a record inside a
## tag (`Ok({ span, each })`) in the same function.
whole_walks : List({ range : KavaCostTypes.Span, is_array : Bool }) -> List(
	{
		range : KavaCostTypes.Span,
		is_array : Bool,
		each : Bool,
	},
)
whole_walks = |walks| walks.map(
	|walk| {
		range: walk.range,
		is_array: walk.is_array,
		each: False,
	},
)
