## This module holds the static check of a `cost` claim, judged once the
## program is read and before any of it runs. kava/cost.shale's measurement
## stays the second opinion.
##
## **THE MODEL.** A cost is a degree in n: 0 is `constant`, 1 `linear`, 2
## `quadratic`. Every size the check can't see is taken as at most n, the
## claim's size (the runner measures that it is):
##
## - a loop runs n times (degree 1), unless its head is one of the counted
##   shapes, `for (let i = 0; i < 3; i++)` with a literal bound and `i`
##   written nowhere in its body, or `for (const x of [a, b])` over a string
##   or an array written out in place (degree 0);
## - a builtin of the cost table (KavaCost.builtins) that walks or copies
##   its receiver, `includes`, `slice`, `map`, ..., costs n (degree 1), unless
##   the receiver is a string or an array written out in place; a callback
##   builtin's arguments (`xs.map(...)`, KavaCost.callback_methods) are a loop's
##   body, run once an item;
## - a spread `...v` costs n, and so does a string grown by name, unless it is
##   owned (`own let s`), whose append is O(1) amortized;
## - a call of a declared function costs its summary: its claim, when it has
##   one; else its own cost, inferred the same way from its body, to a fixed
##   point over the calls. A function that reaches itself has no summary.
##
## A point's cost is its own degree plus the trips of the loops round it in
## the function, and a function's is its dearest point's. **THE RULES:**
##
## - a point that costs more than the claim's degree is refused, naming the
##   loops, the point and the claim that would hold;
## - a call inside a loop of a function with no claim that isn't constant is
##   refused, naming the fix: give it a claim, so its cost is stated where it
##   is written;
## - a call of a function that reaches itself, from a claimed function, is
##   refused: a recursive function's cost isn't enforced yet.
##
## A claim of a drafted class (`logarithmic`, ...) isn't judged here:
## KavaRules.enforced_only refuses it.
import js.Lexer
import KavaCost
import KavaState

KavaCostCheck :: [].{

	## A span of tokens, by index.
	Span : { first : U64, past : U64 }

	## A span a function runs again and again: a loop's body, or a callback
	## builtin's arguments; `trips` is how often, as a degree, and `line` the
	## loop's (or the call's) line.
	Repeat : {
		first : U64,
		past : U64,
		trips : U64,
		line : U64,
	}

	## A place that costs, by its token: its own degree, and what it is.
	Point : {
		index : U64,
		degree : U64,
		kind : [
			Walked(Str),
			Spread,
			Grown(Str),
			Trips,
			Calls(Str),
		],
	}

	## A declared function's cost, as its callers take it.
	Summary : [
		Claimed(KavaState.CostClass),
		Inferred(U64, Str),
		Recursive(Str),
	]

	## What every judgment needs: the program, and each declared function's
	## summary by its name.
	Judging : {
		reader : KavaState.State,
		summaries : List({ name : Str, summary : KavaCostCheck.Summary }),
	}

	## Nothing, or a fault at the first point of a claimed function that
	## breaks a rule.
	claims_held : KavaState.State -> Try({}, Lexer.Fault)
	claims_held = |reader| {
		# A program with no claim has nothing to judge, and its summaries,
		# over every function it declares, aren't made.
		if reader.cost_claims.is_empty() {
			return Ok({})
		}
		judging = { reader: reader, summaries: KavaCostCheck.summaries(reader) }
		for costed in reader.cost_claims {
			match (costed.body, KavaCostCheck.claimed_degree(costed.claim.class)) {
				(Framed(body), Ok(degree)) => {
					# The tokens between the body's bytes `open` and `close`.
					tokens = reader.tokens
					first = tokens.find_first_index(|token| token.start >= body.open) ?? 0
					past = tokens.find_first_index(|token| token.start >= body.close) ?? first
					span = { first: first, past: past }
					KavaCostCheck.body_held(
						judging,
						{
							span: span,
							degree: degree,
							costed: costed,
						},
					)?
				}
				_ => {}
			}
		}
		Ok({})
	}

	## A claim's degree, for a class the check enforces.
	claimed_degree : KavaState.CostClass -> Try(U64, [Drafted])
	claimed_degree = |class| match class {
		Constant => Ok(0)
		Linear(_) => Ok(1)
		Quadratic(_) => Ok(2)
		Drafted(_, _) => Err(Drafted)
	}

	## A class's degree as a caller takes it, a drafted one's by the power of
	## n that bounds it.
	bound_of : KavaState.CostClass -> U64
	bound_of = |class| match class {
		Constant => 0
		Linear(_) => 1
		Quadratic(_) => 2
		Drafted(word, _) => if word == "logarithmic" {
			1
		} else if word == "linearithmic" {
			2
		} else {
			3
		}
	}

	## A class as a fault writes it: `linear(xs.length)`.
	class_text : KavaState.CostClass -> Str
	class_text = |class| match class {
		Constant => "constant"
		Linear(size) => "linear(${size})"
		Quadratic(size) => "quadratic(${size})"
		Drafted(word, size) => "${word}(${size})"
	}

	## A degree as a fault names it.
	degree_word : U64 -> Str
	degree_word = |degree|
		if degree == 0 {
			"constant"
		} else if degree == 1 {
			"linear"
		} else if degree == 2 {
			"quadratic"
		} else if degree == 3 {
			"cubic"
		} else {
			"n^${degree.to_str()}"
		}

	is_within : KavaCostCheck.Span, U64 -> Bool
	is_within = |span, index| span.first <= index and index < span.past

	# ---- the points ------------------------------------------------------------

	## The spans a function's tokens run again and again.
	repeats_in : KavaState.State, KavaCostCheck.Span -> List(KavaCostCheck.Repeat)
	repeats_in = |reader, span| {
		var $found = []
		for body in reader.loop_bodies {
			if body.first >= span.first and body.past <= span.past {
				trips = if KavaCostCheck.has_counted_trips(reader, body) {
					0
				} else {
					1
				}
				$found = $found.append({
					first: body.first,
					past: body.past,
					trips: trips,
					line: body.line,
				})
			}
		}
		for site in reader.sites {
			match site.kind {
				Called(method) if KavaCostCheck.is_within(
					span,
					site.index,
				) and KavaCost.callback_methods.contains(method) => {
					opened = site.index + 1
					past = KavaState.past_closing(reader, opened)
					$found = $found.append({
						first: opened + 1,
						past: past.minus_saturated(1),
						trips: KavaCostCheck.walk_degree(reader, site.index),
						line: KavaState.token_at(reader, site.index).line,
					})
				}
				_ => {}
			}
		}
		$found
	}

	## Every place in a function's tokens that costs more than a constant,
	## and each call of a declared function, in the order they are written.
	points : KavaCostCheck.Judging, KavaCostCheck.Span -> List(KavaCostCheck.Point)
	points = |judging, span| {
		reader = judging.reader
		var $found = []
		for body in reader.loop_bodies {
			if body.first >= span.first and body.past <= span.past {
				if !KavaCostCheck.has_counted_trips(reader, body) {
					$found = $found.append({
						index: KavaCostCheck.keyword_of(reader, body),
						degree: 1,
						kind: Trips,
					})
				}
			}
		}
		for site in reader.sites {
			if KavaCostCheck.is_within(span, site.index) {
				point = match site.kind {
					Called(method) if KavaCostCheck.walks_receiver(method) => {
						Ok({
							index: site.index,
							degree: KavaCostCheck.walk_degree(reader, site.index),
							kind: Walked(method),
						})
					}
					Called(_) => Err(Free)
					Spread => Ok({
						index: site.index,
						degree: 1,
						kind: Spread,
					})
					Grown(name) => KavaCostCheck.grown_point(
						reader,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
					GrownBy(name) => KavaCostCheck.grown_point(
						reader,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
				}
				match point {
					Ok(found) if found.degree > 0 => {
						$found = $found.append(found)
					}
					_ => {}
				}
			}
		}
		for met in reader.uses {
			if KavaCostCheck.is_within(span, met.index) and KavaCostCheck.is_call(reader, met) {
				match KavaCostCheck.summary_of(judging, met.name) {
					Ok(summary) => {
						$found = $found.append({
							index: met.index,
							degree: KavaCostCheck.summary_degree(summary),
							kind: Calls(met.name),
						})
					}
					Err(NotDeclared) => {}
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

	## A string grown by name: a point unless the function declares it owned
	## (`own let s`), whose append is O(1) amortized.
	grown_point : KavaState.State,
	{
		index : U64,
		name : Str,
		span : KavaCostCheck.Span,
	} -> Try(KavaCostCheck.Point, [Free])
	grown_point = |reader, grown| {
		is_owned = reader.owned_declared.any(
			|declared| {
				spelled = KavaState.one_line(
					reader,
					{ first: declared.index, past: declared.index + 1 },
				)
				KavaCostCheck.is_within(grown.span, declared.index) and spelled == grown.name
			},
		)
		if is_owned or KavaCostCheck.is_number_local(reader, grown) {
			Err(Free)
		} else {
			Ok({
				index: grown.index,
				degree: 1,
				kind: Grown(grown.name),
			})
		}
	}

	## Whether the function declares a grown name a number, `let s = 0` (or
	## `let s: i32 = 0`), whose `+=` adds and costs nothing.
	is_number_local : KavaState.State,
	{
		index : U64,
		name : Str,
		span : KavaCostCheck.Span,
	} -> Bool
	is_number_local = |reader, grown| {
		kind = |at| KavaState.token_at(reader, at).kind
		is_number = |at| match kind(at) {
			Number(_) => True
			_ => False
		}
		var $at = grown.span.first
		while $at < grown.span.past {
			is_let = kind($at) == Name("let") or kind($at) == Name("var")
			plain = kind($at + 2) == Punct("=") and is_number($at + 3)
			is_typed = kind($at + 2) == Punct(":") and kind($at + 4) == Punct("=")
			typed = is_typed and is_number($at + 5)
			if is_let and kind($at + 1) == Name(grown.name) and (plain or typed) {
				return True
			}
			$at = $at + 1
		}
		False
	}

	## Whether a name met is a call of it, `f(...)`, in ordinary code.
	is_call : KavaState.State, KavaState.Use -> Bool
	is_call = |reader, met| {
		before = KavaState.token_at(reader, met.index.minus_saturated(1)).kind
		is_member = before == Punct(".") or before == Punct("?.")
		after = KavaState.token_at(reader, met.index + 1).kind
		met.code == Ordinary and met.role == Read and after == Punct("(") and !is_member
	}

	## The degree of a callback builtin's or a walking builtin's call at
	## `index`: 0 on a receiver of a constant size, else 1.
	walk_degree : KavaState.State, U64 -> U64
	walk_degree = |reader, index|
		if KavaCostCheck.is_constant_size(reader, index) {
			0
		} else {
			1
		}

	## The token a loop starts at: the innermost loop whose span holds its
	## body.
	keyword_of : KavaState.State, KavaState.LoopBody -> U64
	keyword_of = |reader, body| {
		var $keyword = body.first.minus_saturated(1)
		var $best = 0
		for loop in reader.loops {
			if loop.first < body.first and loop.past >= body.past and loop.first >= $best {
				$keyword = loop.first
				$best = loop.first
			}
		}
		$keyword
	}

	## Whether a loop runs a counted number of times, whatever n is: `for
	## (let i = 0; i < 3; i++)` (or `<=`, `++i`, `i += 1`), its bound a literal
	## and `i` written nowhere in its body; or `for (const x of e)` over a
	## string or an array written out in place.
	has_counted_trips : KavaState.State, KavaState.LoopBody -> Bool
	has_counted_trips = |reader, body| {
		keyword = KavaCostCheck.keyword_of(reader, body)
		kind = |offset| KavaState.token_at(reader, keyword + offset).kind
		close = body.first.minus_saturated(1)
		is_number = |offset| match kind(offset) {
			Number(_) => True
			_ => False
		}
		is_declaring = |offset| ["let", "var", "const"].any(|word| kind(offset) == Name(word))
		heads = kind(0) == Name("for") and kind(1) == Punct("(") and is_declaring(2)
		if !heads or KavaState.token_at(reader, close).kind != Punct(")") {
			return False
		}
		counter = match kind(3) {
			Name(word) => word
			_ => ""
		}
		if kind(4) == Name("of") {
			iterated = keyword + 5
			match KavaState.token_at(reader, iterated).kind {
				Text(_) => close == iterated + 1
				TemplateWhole(_) => close == iterated + 1
				Punct("[") => {
					last = close - 1
					is_closed = KavaState.token_at(reader, last).kind == Punct("]")
					is_whole = KavaCostCheck.opening_of(reader, last) == iterated
					is_closed and is_whole and KavaCostCheck.is_array_literal(reader, last)
				}
				_ => False
			}
		} else {
			bounded = kind(7) == Name(counter) and KavaCostCheck.is_bound(kind(8))
			started = kind(4) == Punct("=") and is_number(5) and kind(6) == Punct(";")
			steps = kind(10) == Punct(";") and KavaCostCheck.is_step(
				reader,
				{
					first: keyword + 11,
					past: close,
					counter: counter,
				},
			)
			body_span = { first: body.first, past: body.past }
			is_written = |met| {
				is_write = met.role == Assigned or met.role == Updated
				met.name == counter and is_write and KavaCostCheck.is_within(body_span, met.index)
			}
			is_fixed = !reader.uses.any(is_written)
			counter != "" and started and bounded and is_number(9) and steps and is_fixed
		}
	}

	## Whether a counted loop's test bounds its counter from above: `<` or
	## `<=`.
	is_bound : Lexer.TokenKind -> Bool
	is_bound = |kind| kind == Punct("<") or kind == Punct("<=")

	## Whether a `for` loop's update, its tokens `first` up to `past`, steps
	## its counter by one: `i++`, `++i` or `i += 1`.
	is_step : KavaState.State,
	{
		first : U64,
		past : U64,
		counter : Str,
	} -> Bool
	is_step = |reader, update| {
		kind = |offset| KavaState.token_at(reader, update.first + offset).kind
		named = Name(update.counter)
		length = update.past - update.first
		at_step = update.first + 2
		is_one = KavaState.one_line(reader, { first: at_step, past: at_step + 1 }) == "1"
		if length == 2 {
			is_after = kind(0) == named and kind(1) == Punct("++")
			is_after or (kind(0) == Punct("++") and kind(1) == named)
		} else {
			length == 3 and kind(0) == named and kind(1) == Punct("+=") and is_one
		}
	}

	## Whether the cost table charges a method its receiver's length (or its
	## result's, a copy of part of it).
	walks_receiver : Str -> Bool
	walks_receiver = |method| KavaCost.builtins.any(
		|builtin| builtin.method == method and KavaCostCheck.measures_receiver(builtin.measure),
	)

	measures_receiver : KavaCost.Measure -> Bool
	measures_receiver = |measure| match measure {
		ReceiverLength => True
		ReceiverAndArgumentLengths => True
		ReceiverAndArgumentCount => True
		ResultLength => True
		One => False
	}

	## Whether the receiver of the method named at `index` (after its `.`)
	## is a string or an array written out in place, with no spread.
	is_constant_size : KavaState.State, U64 -> Bool
	is_constant_size = |reader, index| {
		receiver_end = index.minus_saturated(2)
		match KavaState.token_at(reader, receiver_end).kind {
			Text(_) => True
			TemplateWhole(_) => True
			Punct("]") => KavaCostCheck.is_array_literal(reader, receiver_end)
			_ => False
		}
	}

	## Whether the `]` at `close` ends an array written out in place, not an
	## index (`xs[i]`), with no spread inside it.
	is_array_literal : KavaState.State, U64 -> Bool
	is_array_literal = |reader, close| {
		open = KavaCostCheck.opening_of(reader, close)
		var $at = open
		while $at < close {
			if KavaState.token_at(reader, $at).kind == Punct("...") {
				return False
			}
			$at = $at + 1
		}
		if open == 0 {
			True
		} else {
			match KavaState.token_at(reader, open - 1).kind {
				Punct(")") => False
				Punct("]") => False
				Punct(_) => True
				Name(word) => ["return", "of", "in", "typeof", "case"].contains(word)
				_ => False
			}
		}
	}

	## The index of the bracket that opens the one that closes at `close`.
	opening_of : KavaState.State, U64 -> U64
	opening_of = |reader, close| {
		var $depth = 0
		var $at = close
		var $done = False
		while !$done {
			$depth = match KavaState.token_at(reader, $at).kind {
				Punct(")") => $depth + 1
				Punct("]") => $depth + 1
				Punct("}") => $depth + 1
				TemplateTail(_) => $depth + 1
				Punct("(") => $depth.minus_saturated(1)
				Punct("[") => $depth.minus_saturated(1)
				Punct("{") => $depth.minus_saturated(1)
				TemplateHead(_) => $depth.minus_saturated(1)
				_ => $depth
			}
			if $depth == 0 or $at == 0 {
				$done = True
			} else {
				$at = $at - 1
			}
		}
		$at
	}

	# ---- the summaries ---------------------------------------------------------

	## Each declared function's summary: its claim, or its cost inferred from
	## its body once its callees' are known; a function that reaches itself,
	## or reaches one that does, has none.
	summaries : KavaState.State -> List({ name : Str, summary : KavaCostCheck.Summary })
	summaries = |reader| {
		claimed = reader.cost_claims.keep_if(|costed| costed.name != "")
		var $known = claimed.map(
			|costed| { name: costed.name, summary: Claimed(costed.claim.class) },
		)
		reaches = KavaCostCheck.function_reaches(reader)
		for declared in reader.functions {
			known = $known
			is_known = known.any(|summed| summed.name == declared.name)
			reached = KavaCostCheck.reached_by(reaches, declared.name)
			if !is_known and reached.contains(declared.name) {
				$known = $known.append({ name: declared.name, summary: Recursive(declared.name) })
			}
		}
		# Each pass sums the functions whose callees are all summed; none is
		# left out at the end, since a function in a cycle was summed above.
		var $changed = True
		while $changed {
			$changed = False
			for declared in reader.functions {
				known = $known
				if !known.any(|summed| summed.name == declared.name) {
					callees = KavaCostCheck.callees_of(reader, declared)
					is_ready = callees.all(|callee| known.any(|summed| summed.name == callee))
					if is_ready {
						judging = { reader: reader, summaries: known }
						summary = KavaCostCheck.inferred_summary(
							judging,
							{ first: declared.first, past: declared.past },
						)
						$known = $known.append({ name: declared.name, summary: summary })
						$changed = True
					}
				}
			}
		}
		$known
	}

	is_declared : KavaState.State, Str -> Bool
	is_declared = |reader, name| reader.functions.any(|declared| declared.name == name)

	## The names of the declared functions a body calls.
	callees_of : KavaState.State,
	{
		name : Str,
		first : U64,
		past : U64,
	} -> List(Str)
	callees_of = |reader, declared| {
		span = { first: declared.first, past: declared.past }
		var $names = []
		for met in reader.uses {
			is_callee = KavaCostCheck.is_within(
				span,
				met.index,
			) and KavaCostCheck.is_call(reader, met)
			if is_callee and KavaCostCheck.is_declared(
				reader,
				met.name,
			) and !$names.contains(met.name) {
				$names = $names.append(met.name)
			}
		}
		$names
	}

	## Each declared function and every function its calls reach.
	function_reaches : KavaState.State -> List({ name : Str, reached : List(Str) })
	function_reaches = |reader| {
		var $reached = reader.functions.map(
			|declared| { name: declared.name, reached: KavaCostCheck.callees_of(reader, declared) },
		)
		# The lists only grow, so a pass that adds nothing is the last.
		var $size = KavaCostCheck.reached_count($reached)
		var $changed = True
		while $changed {
			current = $reached
			$reached = current.map(
				|entry| {
					var $all = entry.reached
					for callee in entry.reached {
						for further in KavaCostCheck.reached_by(current, callee) {
							if !$all.contains(further) {
								$all = $all.append(further)
							}
						}
					}
					{ name: entry.name, reached: $all }
				},
			)
			grown = KavaCostCheck.reached_count($reached)
			$changed = grown > $size
			$size = grown
		}
		$reached
	}

	reached_count : List({ name : Str, reached : List(Str) }) -> U64
	reached_count = |reaches| {
		var $count = 0
		for entry in reaches {
			$count = $count + entry.reached.len()
		}
		$count
	}

	reached_by : List({ name : Str, reached : List(Str) }), Str -> List(Str)
	reached_by = |reaches, name| match reaches.keep_if(|entry| entry.name == name).first() {
		Ok(entry) => entry.reached
		Err(_) => []
	}

	## A function's cost inferred from its body: its dearest point, and that
	## point described; or none, when it calls one with none.
	inferred_summary : KavaCostCheck.Judging, KavaCostCheck.Span -> KavaCostCheck.Summary
	inferred_summary = |judging, span| {
		repeats = KavaCostCheck.repeats_in(judging.reader, span)
		var $degree = 0
		var $why = ""
		for point in KavaCostCheck.points(judging, span) {
			match point.kind {
				Calls(name) => match KavaCostCheck.summary_of(judging, name) {
					Ok(Recursive(reached)) => {
						return Recursive(reached)
					}
					_ => {}
				}
				_ => {}
			}
			var $trips = 0
			for repeat in repeats {
				if KavaCostCheck.is_within(
					{ first: repeat.first, past: repeat.past },
					point.index,
				) {
					$trips = $trips + repeat.trips
				}
			}
			cost = $trips + point.degree
			if cost > $degree {
				$degree = cost
				$why = KavaCostCheck.point_text(judging, point)
			}
		}
		Inferred($degree, $why)
	}

	summary_of : KavaCostCheck.Judging, Str -> Try(KavaCostCheck.Summary, [NotDeclared])
	summary_of = |
		judging,
		name,
	| match judging.summaries.keep_if(|summed| summed.name == name).first() {
		Ok(summed) => Ok(summed.summary)
		Err(_) => Err(NotDeclared)
	}

	summary_degree : KavaCostCheck.Summary -> U64
	summary_degree = |summary| match summary {
		Claimed(class) => KavaCostCheck.bound_of(class)
		Inferred(degree, _) => degree
		Recursive(_) => 0
	}

	# ---- the judgment ----------------------------------------------------------

	## Nothing, or a fault at the first point of a claimed body that breaks
	## a rule.
	body_held : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		degree : U64,
		costed : KavaState.Costed,
	} -> Try({}, Lexer.Fault)
	body_held = |judging, judged| {
		reader = judging.reader
		repeats = KavaCostCheck.repeats_in(reader, judged.span)
		reaches = KavaCostCheck.function_reaches(reader)
		for point in KavaCostCheck.points(judging, judged.span) {
			enclosing_loops = repeats
				.keep_if(|repeat| repeat.trips > 0 and repeat.first <= point.index)
				.keep_if(|repeat| point.index < repeat.past)
				.sort_with(
					|one, other| if one.first < other.first {
						Before
					} else if one.first > other.first {
						After
					} else {
						Same
					},
				)
			trips = enclosing_loops.len()
			faulted = |why| {
				here = KavaState.token_at(reader, point.index)
				Err({
					why: "cost: ${why}",
					line: here.line,
					column: here.column,
				})
			}
			match point.kind {
				Calls(name) => {
					own = judged.costed.name
					is_self = own != "" and (
						name == own or KavaCostCheck.reached_by(
							reaches,
							name,
						).contains(own)
					)
					match KavaCostCheck.summary_of(judging, name) {
						Ok(Recursive(reaching)) => {
							return faulted(
								KavaCostCheck.recursive_text(
									judging,
									{ point: point, name: reaching },
								),
							)
						}
						Ok(Inferred(degree, why)) if degree > 0 and trips > 0 => {
							# A call, inside a loop, of a function with no claim
							# that isn't constant.
							line = KavaState.token_at(reader, point.index).line.to_str()
							loops = KavaCostCheck.loops_text(enclosing_loops)
							called = "${loops} and calls `${name}` at line ${line}"
							unclaimed = "which has no cost claim and isn't constant (${why})"
							return faulted("${called}, ${unclaimed}: give `${name}` a cost claim")
						}
						_ if is_self => {
							return faulted(
								KavaCostCheck.recursive_text(judging, { point: point, name: own }),
							)
						}
						_ => {}
					}
				}
				_ => {}
			}
			if trips + point.degree > judged.degree {
				return faulted(
					KavaCostCheck.excess_text(
						judging,
						{
							point: point,
							enclosing_loops: enclosing_loops,
							costed: judged.costed,
						},
					),
				)
			}
		}
		Ok({})
	}

	# ---- the words -------------------------------------------------------------

	## A point as a fault names it, with its line and what it costs.
	point_text : KavaCostCheck.Judging, KavaCostCheck.Point -> Str
	point_text = |judging, point| {
		reader = judging.reader
		line = KavaState.token_at(reader, point.index).line.to_str()
		match point.kind {
			Walked(method) => {
				(named, walked) = KavaCostCheck.receiver_text(
					reader,
					{ index: point.index, method: method },
				)
				"${named} at line ${line} costs linear(${walked})"
			}
			Spread => "a spread `...` at line ${line} costs linear(its value's length)"
			Grown(name) => "the string `${name}` grown at line ${line} costs linear(${name}.length)"
			Trips => "the loop at line ${line} runs n times"
			Calls(name) => {
				cost = match KavaCostCheck.summary_of(judging, name) {
					Ok(Claimed(class)) => KavaCostCheck.class_text(class)
					Ok(summary) => KavaCostCheck.degree_word(KavaCostCheck.summary_degree(summary))
					Err(NotDeclared) => "constant"
				}
				"`${name}` at line ${line} costs ${cost}"
			}
		}
	}

	## A walking call's receiver as a fault names it, and its length.
	receiver_text : KavaState.State, { index : U64, method : Str } -> (Str, Str)
	receiver_text = |reader, found| {
		receiver_at = found.index.minus_saturated(2)
		before_receiver = KavaState.token_at(reader, receiver_at.minus_saturated(1)).kind
		is_chained = before_receiver == Punct(".") or before_receiver == Punct("?.")
		match KavaState.token_at(reader, receiver_at).kind {
			Name(receiver) if !is_chained => {
				spelled = KavaState.one_line(reader, { first: receiver_at, past: found.index + 1 })
				("`${spelled}`", "${receiver}.length")
			}
			_ => ("`${found.method}`", "the length of its receiver")
		}
	}

	## The loops round a point, as a fault names them.
	loops_text : List(KavaCostCheck.Repeat) -> Str
	loops_text = |enclosing_loops| {
		lines = enclosing_loops.map(|repeat| repeat.line.to_str())
		last = match lines.last() {
			Ok(line) => line
			Err(_) => crash "KavaCostCheck.loops_text: a point inside no loop names none"
		}
		if lines.len() == 1 {
			"the loop at line ${last} runs n times"
		} else {
			firsts = Str.join_with(lines.drop_last(1), ", ")
			"the loops at lines ${firsts} and ${last} run n times each, one inside the other,"
		}
	}

	## The fault at a point that costs more than its function's claim, with
	## the claim that would hold or, past the enforced classes, the point to
	## move.
	excess_text : KavaCostCheck.Judging,
	{
		point : KavaCostCheck.Point,
		enclosing_loops : List(KavaCostCheck.Repeat),
		costed : KavaState.Costed,
	} -> Str
	excess_text = |judging, found| {
		point = found.point
		degree = found.enclosing_loops.len() + point.degree
		declared = KavaCostCheck.class_text(found.costed.claim.class)
		said = KavaCostCheck.point_text(judging, point)
		is_loop = point.kind == Trips
		loops = if found.enclosing_loops.len() + (
			if is_loop {
				1
			} else {
				0
			}
		) > 1 {
			"the loops"
		} else {
			"the loop"
		}
		(head, whole) = if found.enclosing_loops.is_empty() {
			named = if found.costed.name == "" {
				"the function"
			} else {
				"`${found.costed.name}`"
			}
			(said, named)
		} else {
			item = if is_loop {
				line = KavaState.token_at(judging.reader, point.index).line.to_str()
				"the loop at line ${line} inside it runs n times each time"
			} else {
				"${said} each time"
			}
			("${KavaCostCheck.loops_text(found.enclosing_loops)} and ${item}", loops)
		}
		moved = match point.kind {
			Trips => if found.enclosing_loops.is_empty() {
				"the loop"
			} else {
				"the inner loop"
			}
			Walked(method) => KavaCostCheck.receiver_text(
				judging.reader,
				{ index: point.index, method: method },
			).0
			Spread => "the spread"
			Grown(name) => "the growing of `${name}`"
			Calls(name) => "the call of `${name}`"
		}
		where_from = if is_loop {
			"bound ${moved} by a literal, `for (let i = 0; i < 3; i++)`"
		} else if found.enclosing_loops.is_empty() {
			"take ${moved} out"
		} else {
			"take ${moved} out of the loop"
		}
		size = KavaCostCheck.size_text(
			judging.reader,
			{ point: point, class: found.costed.claim.class },
		)
		fix = if degree <= 2 {
			"claim `cost ${KavaCostCheck.degree_word(degree)}(${size})`, or ${where_from}"
		} else {
			"no class past quadratic is enforced, so ${where_from}"
		}
		grown = KavaCostCheck.degree_word(degree)
		"${head}, so ${whole} can be ${grown}, not the declared ${declared}: ${fix}"
	}

	## The size a fix's claim is over: the claim's own, or for a `constant`
	## claim the size the point walks.
	size_text : KavaState.State, { point : KavaCostCheck.Point, class : KavaState.CostClass } -> Str
	size_text = |reader, found| match found.class {
		Linear(size) => size
		Quadratic(size) => size
		Drafted(_, size) => size
		Constant => match found.point.kind {
			Walked(method) => {
				(_, walked) = KavaCostCheck.receiver_text(
					reader,
					{ index: found.point.index, method: method },
				)
				if walked == "the length of its receiver" {
					"size"
				} else {
					walked
				}
			}
			Grown(name) => "${name}.length"
			Trips => KavaCostCheck.loop_size(reader, found.point.index)
			_ => "size"
		}
	}

	## What a loop at its keyword runs over, as a size: `xs.length` for `for
	## (const x of xs)`, `e` for `i < e`, else `size`.
	loop_size : KavaState.State, U64 -> Str
	loop_size = |reader, keyword| {
		kind = |offset| KavaState.token_at(reader, keyword + offset).kind
		is_for = kind(0) == Name("for")
		if is_for and kind(4) == Name("of") and kind(6) == Punct(")") {
			match kind(5) {
				Name(iterated) => "${iterated}.length"
				_ => "size"
			}
		} else if is_for and kind(6) == Punct(";") and KavaCostCheck.is_bound(kind(8)) {
			var $at = keyword + 9
			is_open = |at| KavaState.token_at(reader, at).kind != Punct(";")
			while is_open($at) and KavaState.token_at(reader, $at).kind != End {
				$at = $at + 1
			}
			KavaState.one_line(reader, { first: keyword + 9, past: $at })
		} else {
			"size"
		}
	}

	## The fault at a call that reaches a function calling itself.
	recursive_text : KavaCostCheck.Judging, { point : KavaCostCheck.Point, name : Str } -> Str
	recursive_text = |judging, found| {
		called = match found.point.kind {
			Calls(name) => name
			_ => found.name
		}
		line = KavaState.token_at(judging.reader, found.point.index).line.to_str()
		reaching = if called == found.name {
			"which calls itself"
		} else {
			"which reaches `${found.name}`, which calls itself"
		}
		unbounded = "has no cost the check can bound"
		recursive = "a recursive function's cost isn't enforced yet"
		rewritten = "so write `${found.name}` with a loop"
		"`${called}` at line ${line}, ${reaching}, ${unbounded}: ${recursive}, ${rewritten}"
	}

	## `includes` and `splice` walk their receiver.
	expect KavaCostCheck.walks_receiver("includes") and KavaCostCheck.walks_receiver("splice")

	## `slice` copies what it returns, and a Set's `has` is hashed.
	expect KavaCostCheck.walks_receiver("slice") and !KavaCostCheck.walks_receiver("has")

	## `push`, which the table doesn't name, walks nothing.
	expect !KavaCostCheck.walks_receiver("push")

	## A degree is named by its class, and past cubic by its power.
	expect KavaCostCheck.degree_word(2) == "quadratic" and KavaCostCheck.degree_word(4) == "n^4"
}
