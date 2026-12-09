## This module holds how often a loop runs, for the static cost check
## (KavaCostCheck.roc): a loop's trips as a degree (`loop_trips`), n but for
## the shapes it counts, a literal bound (`has_counted_trips`), a counter
## doubled up to a bound or halved down to one (logarithmic).

import KavaBindings
import KavaState
import KavaCostTypes
import KavaCostSyntax

KavaCostLoopTrips :: [].{

	## How often a loop runs, as a degree: a counted number of times
	## (`has_counted_trips`), log n times when its counter doubles
	## (`has_doubling_trips`) or halves a gap as a binary search does
	## (`has_halving_trips`), else n times.
	loop_trips : KavaCostTypes.Judging, KavaState.LoopBody -> KavaCostTypes.Degree
	loop_trips = |judging, body|
		if has_counted_trips(judging, body) {
			KavaCostTypes.constant
		} else if has_doubling_trips(judging, body) {
			KavaCostTypes.logarithmic
		} else if KavaCostLoopTrips.has_halving_trips(judging, body) {
			KavaCostTypes.logarithmic
		} else {
			KavaCostTypes.linear
		}

	## Whether a loop is a binary search, which halves the gap between two
	## integers each trip and so runs log n times: `while (lo < hi)` round
	## exactly `const mid = M;` and `if (c) A; else B;`, `lo` and `hi` each
	## declared `let` with `i32` or `i64` in the function (integers, so a gap
	## of at least 1 halves to nothing), and written nowhere in the body but
	## in A and B, one of them each (braced or not). The midpoint and the
	## updates go together so that every trip shrinks the gap by at least
	## half:
	##
	## - `divTrunc(lo + hi, 2)` or `Math.floor((lo + hi) / 2)`, the lower
	##   midpoint, with `lo = mid + 1` and `hi = mid - 1`, or `hi = mid`
	##   under `Math.floor` alone (a truncation of a negative sum rounds up,
	##   to `hi`, and `hi = mid` would stand still);
	## - `divTrunc(lo + hi + 1, 2)` or `Math.floor((lo + hi + 1) / 2)`, the
	##   upper midpoint, past `lo` and at most `hi`, with `lo = mid`, `lo =
	##   mid + 1` or `hi = mid - 1` (queens' start_at,
	##   canvas/queens/queens.kava).
	##
	## Any other shape runs n times, as any loop does.
	has_halving_trips : KavaCostTypes.Judging, KavaState.LoopBody -> Bool
	has_halving_trips = |judging, body| {
		reader = judging.reader
		keyword = KavaCostSyntax.keyword_of(judging.index, body)
		kind = |at| KavaState.token_at(reader, at).kind
		text = |first, past| KavaState.one_line(reader, { first: first, past: past })
		close = body.first.minus_saturated(1)
		(low, high) = match (kind(keyword + 2), kind(keyword + 4)) {
			(Name(lower_name), Name(upper_name)) => (lower_name, upper_name)
			_ => return False
		}
		is_while = kind(keyword) == Name("while") and kind(keyword + 1) == Punct("(")
		heads = is_while and kind(keyword + 3) == Punct("<")
		if !heads or close != keyword + 5 or kind(close) != Punct(")") or low == high {
			return False
		}
		is_low_integer = is_integer_let(judging, keyword + 2)
		is_high_integer = is_integer_let(judging, keyword + 4)
		braced = kind(body.first) == Punct("{") and kind(body.past - 1) == Punct("}")
		if !is_low_integer or !is_high_integer or !braced {
			return False
		}
		inner_past = body.past - 1
		# `const mid[: T] = M;`
		mid = match kind(body.first + 2) {
			Name(word) => word
			_ => return False
		}
		equals = if kind(body.first + 3) == Punct(":") {
			body.first + 5
		} else {
			body.first + 3
		}
		if kind(body.first + 1) != Name("const") or kind(equals) != Punct("=") {
			return False
		}
		var $semicolon = equals + 1
		while $semicolon < inner_past and kind($semicolon) != Punct(";") {
			$semicolon = if kind($semicolon) == Punct("(") {
				KavaState.past_closing(reader, $semicolon)
			} else {
				$semicolon + 1
			}
		}
		midpoint = text(equals + 1, $semicolon)
		floored = midpoint == "Math.floor((${low} + ${high}) / 2)"
		lower = floored or midpoint == "divTrunc(${low} + ${high}, 2)"
		upper = [
			"divTrunc(${low} + ${high} + 1, 2)",
			"Math.floor((${low} + ${high} + 1) / 2)",
		].contains(midpoint)
		allowed = if lower and floored {
			["${low} = ${mid} + 1", "${high} = ${mid} - 1", "${high} = ${mid}"]
		} else if lower {
			["${low} = ${mid} + 1", "${high} = ${mid} - 1"]
		} else if upper {
			["${low} = ${mid}", "${low} = ${mid} + 1", "${high} = ${mid} - 1"]
		} else {
			return False
		}
		# `if (c) A else B`, each an update, braced or not.
		at_if = $semicolon + 1
		if kind(at_if) != Name("if") or kind(at_if + 1) != Punct("(") {
			return False
		}
		condition_past = KavaState.past_closing(reader, at_if + 1)
		update = |first| {
			opened = kind(first) == Punct("{")
			start = if opened {
				first + 1
			} else {
				first
			}
			var $end = start
			while $end < inner_past and kind($end) != Punct(";") {
				$end = $end + 1
			}
			past = if !opened {
				$end + 1
			} else if kind($end + 1) == Punct("}") {
				$end + 2
			} else {
				0
			}
			named = match kind(start) {
				Name(word) => word
				_ => ""
			}
			if past == 0 or !allowed.contains(text(start, $end)) {
				Err(NotAnUpdate)
			} else {
				Ok({ past: past, name: named })
			}
		}
		then_part = match update(condition_past) {
			Ok(found) => found
			Err(_) => return False
		}
		if kind(then_part.past) != Name("else") {
			return False
		}
		else_part = match update(then_part.past + 1) {
			Ok(found) => found
			Err(_) => return False
		}
		names = [then_part.name, else_part.name]
		if else_part.past != inner_past or !names.contains(low) or !names.contains(high) {
			return False
		}
		# `low`, `high` and `mid` written only there: twice in all, by A and B.
		body_span = { first: body.first, past: body.past }
		is_write = |met| met.role == Assigned or met.role == Updated
		is_ours = |met| met.name == low or met.name == high or met.name == mid
		writes = KavaCostSyntax.uses_in(judging.index, body_span).keep_if(
			|met| is_ours(met) and is_write(met),
		)
		# And nowhere else, by their bindings: a function the loop calls, or
		# any write before or after it, may set `lo` or `hi` anywhere.
		is_kept = |at| {
			here = KavaState.token_at(reader, at)
			placed = { line: here.line, column: here.column }
			match KavaBindings.place_at(judging.bindings, { at: placed, name: "" }) {
				Bound(variable) => KavaBindings.facts_of(
					judging.bindings,
					variable,
				).writes.len() == 2
				Free(_) => False
			}
		}
		writes.len() == 2 and is_kept(keyword + 2) and is_kept(keyword + 4)
	}

	## The token that declares the variable a name at a token stands for:
	## the first place its binding is written, wherever the name is.
	declaration_of : KavaCostTypes.Judging, U64 -> Try(U64, [Undeclared])
	declaration_of = |judging, named| {
		reader = judging.reader
		here = KavaState.token_at(reader, named)
		start = { line: here.line, column: here.column }
		variable = match KavaBindings.place_at(judging.bindings, { at: start, name: "" }) {
			Bound(bound) => bound
			Free(_) => return Err(Undeclared)
		}
		is_earlier = |one, other| {
			is_same_line = one.line == other.line
			one.line < other.line or (is_same_line and one.column < other.column)
		}
		var $first = start
		for entry in judging.bindings.at.to_list() {
			if entry.1 == Bound(variable) and is_earlier(entry.0, $first) {
				$first = entry.0
			}
		}
		position = |token| token.line * 1_000_000 + token.column
		Ok(KavaCostSyntax.first_at(reader.tokens, { key: position, target: position($first) }))
	}

	## A `for` loop's update that steps one counter: up (`i++`, `++i`, `i +=
	## k`, or a doubling's `w *= 2` and `w = w * 2`) or down (`i--`, `--i`,
	## `i -= k`), `k` a number of at least 1 or a name (`ByName`, its token).
	## A doubling (`Doubled`) must start at a number of at least 1.
	step_of : KavaState.State,
	KavaCostTypes.Span -> Try(
		{
			counter : Str,
			up : Bool,
			by : [ByNumber, ByName(U64), Doubled],
		},
		[Unjudged],
	)
	step_of = |reader, update| {
		kind = |offset| KavaState.token_at(reader, update.first + offset).kind
		length = update.past.minus_saturated(update.first)
		by = match kind(2) {
			Number(value, _) if value >= 1 => Ok(ByNumber)
			Name(_) => Ok(ByName(update.first + 2))
			_ => Err(Unjudged)
		}
		is_two = |offset| KavaState.one_line(
			reader,
			{ first: update.first + offset, past: update.first + offset + 1 },
		) == "2"
		match (length, kind(0), kind(1)) {
			(2, Name(counter), Punct("++")) => Ok({ counter, up: True, by: ByNumber })
			(2, Name(counter), Punct("--")) => Ok({ counter, up: False, by: ByNumber })
			(2, Punct("++"), Name(counter)) => Ok({ counter, up: True, by: ByNumber })
			(2, Punct("--"), Name(counter)) => Ok({ counter, up: False, by: ByNumber })
			(3, Name(counter), Punct("+=")) => Ok({ counter, up: True, by: by? })
			(3, Name(counter), Punct("-=")) => Ok({ counter, up: False, by: by? })
			(3, Name(counter), Punct("*=")) if is_two(2) => Ok({ counter, up: True, by: Doubled })
			(
				5,
				Name(counter),
				Punct("="),
			) if kind(2) == Name(counter) and kind(3) == Punct("*") and is_two(4) => {
				Ok({ counter, up: True, by: Doubled })
			}
			_ => Err(Unjudged)
		}
	}

	## A `for` loop's init that declares its counter alone, `let i = s` (a
	## type on `i` or not), as the tokens of `s`.
	counter_start : KavaState.State,
	{
		init : KavaCostTypes.Span,
		counter : Str,
	} -> Try(KavaCostTypes.Span, [Unjudged])
	counter_start = |reader, { init, counter }| {
		kind = |at| KavaState.token_at(reader, at).kind
		declares = kind(init.first) == Name("let") or kind(init.first) == Name("var")
		if !declares or kind(init.first + 1) != Name(counter) {
			return Err(Unjudged)
		}
		equals = if kind(init.first + 2) == Punct(":") {
			init.first + 4
		} else {
			init.first + 2
		}
		pieces = KavaCostSyntax.split_spans_at(reader, { span: init, separators: [","] })
		if kind(equals) != Punct("=") or pieces.len() != 1 or equals + 1 >= init.past {
			Err(Unjudged)
		} else {
			Ok({ first: equals + 1, past: init.past })
		}
	}
}

## Whether a loop's counter doubles each trip from a whole number of at
## least 1 up to a bound, so it runs log n times: `for (let w = 1; w < n;
## w = w * 2)` (or `w *= 2`, a type on `w`), `w` written nowhere in its
## body. A bottom-up merge sort's passes are such a loop (the campfire's
## painter_sort, canvas/campfire/campfire.kava).
has_doubling_trips : KavaCostTypes.Judging, KavaState.LoopBody -> Bool
has_doubling_trips = |judging, body| {
	reader = judging.reader
	keyword = KavaCostSyntax.keyword_of(judging.index, body)
	kind = |offset| KavaState.token_at(reader, keyword + offset).kind
	close = body.first.minus_saturated(1)
	declared = ["let", "var"].any(|word| kind(2) == Name(word))
	if kind(0) != Name("for") or kind(1) != Punct("(") or !declared {
		return False
	}
	counter = match kind(3) {
		Name(word) => word
		_ => return False
	}
	# A type after the counter, `w: i64`, is two tokens.
	at = if kind(4) == Punct(":") {
		6
	} else {
		4
	}
	started = match (
		kind(at),
		kind(at + 1),
		kind(at + 2),
	) {
		(
			Punct("="),
			Number(start, _),
			Punct(";"),
		) => start >= 1
		_ => False
	}
	bounded = kind(at + 3) == Name(counter) and KavaCostSyntax.is_bound(kind(at + 4))
	if !started or !bounded {
		return False
	}
	# The update, after the condition's `;`, to the head's `)`.
	# The condition's `;`, the first outside the brackets it meets.
	var $semicolon = keyword + at + 5
	while $semicolon < close and kind($semicolon - keyword) != Punct(";") {
		here = kind($semicolon - keyword)
		opens = here == Punct("(") or here == Punct("[")
		$semicolon = if opens {
			KavaState.past_closing(reader, $semicolon)
		} else {
			$semicolon + 1
		}
	}
	update = $semicolon + 1
	said = |offset| KavaState.token_at(reader, update + offset).kind
	is_two = |offset| KavaState.one_line(
		reader,
		{ first: update + offset, past: update + offset + 1 },
	) == "2"
	named = Name(counter)
	length = close - update
	doubles = if length == 3 {
		said(0) == named and said(1) == Punct("*=") and is_two(2)
	} else {
		is_assigned = said(0) == named and said(1) == Punct("=")
		is_times = said(2) == named and said(3) == Punct("*")
		length == 5 and is_assigned and is_times and is_two(4)
	}
	body_span = { first: body.first, past: body.past }
	is_written = |met| met.name == counter and (met.role == Assigned or met.role == Updated)
	doubles and !KavaCostSyntax.uses_in(judging.index, body_span).any(is_written)
}

## Whether the variable a name at a token stands for is declared `let
## name: i32` (or `i64`): an integer, whatever it is set to. Its
## declaration is found by its binding, the first place the variable is
## written, wherever the name is.
is_integer_let : KavaCostTypes.Judging, U64 -> Bool
is_integer_let = |judging, named| {
	kind = |at| KavaState.token_at(judging.reader, at).kind
	declared = match KavaCostLoopTrips.declaration_of(judging, named) {
		Ok(found) => found
		Err(Undeclared) => return False
	}
	is_let = declared > 0 and kind(declared - 1) == Name("let")
	is_typed = kind(declared + 1) == Punct(":")
	is_integer = kind(declared + 2) == Name("i32") or kind(declared + 2) == Name("i64")
	is_let and is_typed and is_integer
}

## Whether a loop runs a counted number of times, whatever n is: `for
## (let i = 0; i < 3; i++)` (or `let i: i64 = 0`, `<=`, `++i`, `i += 1`), its bound a literal
## and `i` written nowhere in its body; or `for (const x of e)` over a
## string or an array written out in place.
has_counted_trips : KavaCostTypes.Judging, KavaState.LoopBody -> Bool
has_counted_trips = |judging, body| {
	reader = judging.reader
	keyword = KavaCostSyntax.keyword_of(judging.index, body)
	kind = |offset| KavaState.token_at(reader, keyword + offset).kind
	close = body.first.minus_saturated(1)
	is_number = |offset| match kind(offset) {
		Number(_, _) => True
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
				is_whole = KavaCostSyntax.opening_of(reader, last) == iterated
				is_closed and is_whole and KavaCostSyntax.is_array_literal(reader, last)
			}
			_ => False
		}
	} else {
		# A type after the counter, `i: i64`, is two tokens, as the type
		# rules want of a counter that indexes an array.
		at = if kind(4) == Punct(":") {
			6
		} else {
			4
		}
		bounded = kind(at + 3) == Name(counter) and KavaCostSyntax.is_bound(kind(at + 4))
		started = kind(at) == Punct("=") and is_number(at + 1) and kind(at + 2) == Punct(";")
		steps = kind(at + 6) == Punct(";") and is_step(
			reader,
			{
				first: keyword + at + 7,
				past: close,
				counter: counter,
			},
		)
		body_span = { first: body.first, past: body.past }
		is_written = |met| {
			is_write = met.role == Assigned or met.role == Updated
			met.name == counter and is_write
		}
		is_fixed = !KavaCostSyntax.uses_in(judging.index, body_span).any(is_written)
		counter != "" and started and bounded and is_number(at + 5) and steps and is_fixed
	}
}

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
