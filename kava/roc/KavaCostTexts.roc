## This module holds the words of the static cost check's faults
## (KavaCostCheck.roc): a point as a fault names it (`point_text`), the
## loops round it, a cost past its claim (`excess_text`), a call the cost
## table doesn't price (`unpriced_text`), and a call reaching a function
## that calls itself (`recursive_text`).

import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostPoints

KavaCostTexts :: [].{

	## A point as a fault names it, with its line and what it costs.
	point_text : KavaCostTypes.Judging, KavaCostTypes.Point -> Str
	point_text = |judging, point| {
		reader = judging.reader
		line = KavaState.token_at(reader, point.index).line.to_str()
		match point.kind {
			Walked(method) => {
				(named, walked) = KavaCostSyntax.receiver_text(
					reader,
					{ index: point.index, method: method },
				)
				cost = KavaCostTypes.degree_word(KavaCostPoints.walk_degree(reader, point.index))
				"${named} at line ${line} costs ${cost}(${walked})"
			}
			Spread => "a spread `...` at line ${line} costs linear(its value's length)"
			Grown(name) => "the string `${name}` grown at line ${line} costs linear(${name}.length)"
			Trips => "the loop at line ${line} runs n times"
			Built(name) => "`new ${name}(...)` at line ${line} costs linear(its argument's length)"
			Unpriced(unpriced) => "${unpriced.text} at line ${line} has no cost in kava's table"
			Calls(name) => {
				cost = match KavaCostTypes.summary_of(judging, name) {
					Ok(Claimed(claim)) => KavaCostTypes.class_text(claim)
					Ok(summary) => KavaCostTypes.degree_word(KavaCostTypes.summary_degree(summary))
					Err(NotDeclared) => "constant"
				}
				"`${name}` at line ${line} costs ${cost}"
			}
		}
	}

	## What the loops round a point run, one inside the other.
	trips_of : List(KavaCostTypes.Repeat) -> KavaCostTypes.Degree
	trips_of = |enclosing_loops| {
		var $sum = KavaCostTypes.constant
		for repeat in enclosing_loops {
			$sum = KavaCostTypes.plus($sum, repeat.trips)
		}
		$sum
	}

	## The loops round a point, as a fault names them.
	loops_text : List(KavaCostTypes.Repeat) -> Str
	loops_text = |enclosing_loops| {
		lines = enclosing_loops.map(|repeat| repeat.line.to_str())
		last = match lines.last() {
			Ok(line) => line
			Err(_) => crash "KavaCostTexts.loops_text: a point inside no loop names none"
		}
		is_plain_one = |repeat| repeat.kind == Loop and repeat.trips == KavaCostTypes.linear
		is_plain = enclosing_loops.all(is_plain_one)
		if lines.len() == 1 and is_plain {
			"the loop at line ${last} runs n times"
		} else if is_plain {
			firsts = Str.join_with(lines.drop_last(1), ", ")
			"the loops at lines ${firsts} and ${last} run n times each, one inside the other,"
		} else {
			said = enclosing_loops.map(repeat_text)
			Str.join_with(said, ", and inside it ")
		}
	}

	## The fault at a point that costs more than its function's claim, with
	## the claim that would hold or, past the enforced classes, the point to
	## move.
	excess_text : KavaCostTypes.Judging,
	{
		point : KavaCostTypes.Point,
		enclosing_loops : List(KavaCostTypes.Repeat),
		costed : KavaState.Costed,
	} -> Str
	excess_text = |judging, found| {
		point = found.point
		degree = KavaCostTypes.plus(KavaCostTexts.trips_of(found.enclosing_loops), point.degree)
		declared = KavaCostTypes.class_text(found.costed.claim)
		said = KavaCostTexts.point_text(judging, point)
		is_loop = point.kind == Trips
		# A callback (a sort's comparator) is named as one, never as a loop.
		is_callback = |repeat| repeat.kind != Loop
		noun = if !is_loop and found.enclosing_loops.all(is_callback) {
			"callback"
		} else {
			"loop"
		}
		loops = if found.enclosing_loops.len() + (
			if is_loop {
				1
			} else {
				0
			}
		) > 1 {
			"the ${noun}s"
		} else {
			"the ${noun}"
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
			("${KavaCostTexts.loops_text(found.enclosing_loops)} and ${item}", loops)
		}
		moved = match point.kind {
			Trips => if found.enclosing_loops.is_empty() {
				"the loop"
			} else {
				"the inner loop"
			}
			Walked(method) => KavaCostSyntax.receiver_text(
				judging.reader,
				{ index: point.index, method: method },
			).0
			Spread => "the spread"
			Grown(name) => "the growing of `${name}`"
			Calls(name) => "the call of `${name}`"
			Built(name) => "`new ${name}(...)`"
			Unpriced(unpriced) => unpriced.text
		}
		is_logarithmic = match found.costed.claim.over {
			Over({ class: Logarithmic, .. }) => True
			_ => False
		}
		where_from = if is_loop and is_logarithmic {
			literal = "bound ${moved} by a literal, `for (let i = 0; i < 3; i++)`"
			halved = "halve a gap in it as a binary search does"
			"${literal}, or ${halved}, in a shape LANGUAGE.md 2.11 names"
		} else if is_loop {
			"bound ${moved} by a literal, `for (let i = 0; i < 3; i++)`"
		} else if found.enclosing_loops.is_empty() {
			"take ${moved} out"
		} else {
			"take ${moved} out of the ${noun}"
		}
		size = size_text(judging.reader, { point: point, claim: found.costed.claim })
		fix = match KavaCostTypes.class_holding(degree) {
			Ok(class) => {
				word = KavaCostTypes.degree_word(class)
				if size == "size" {
					"claim `cost ${word}(...)` of the size it walks, or ${where_from}"
				} else {
					"claim `cost ${word}(${size})`, or ${where_from}"
				}
			}
			Err(PastQuadratic) => "no class past quadratic is enforced, so ${where_from}"
		}
		grown = KavaCostTypes.degree_word(degree)
		"${head}, so ${whole} can be ${grown}, not the declared ${declared}: ${fix}"
	}

	## The fault at a call the cost table doesn't price, in a claimed
	## function or in a function `within` that it calls ("" for none), by
	## its `call` there.
	unpriced_text : KavaCostTypes.Unpriced,
	{
		costed : KavaState.Costed,
		within : Str,
		call : Str,
	} -> Str
	unpriced_text = |unpriced, found| {
		claimed = if found.costed.name == "" {
			"the function it's in"
		} else {
			"`${found.costed.name}`"
		}
		named = match unpriced.what {
			Method => "a method the table names"
			Receiver => "it on a parameter, a typed local, or a local given an array or a string"
			Function => "a function the program declares or one the table names"
			Value => "a function the program declares, by its name"
		}
		inside = if found.within == "" {
			""
		} else {
			" in `${found.within}`"
		}
		line = unpriced.line.to_str()
		# Why it has no cost: a method priced on an array, a string, a Set or
		# a Map has none on a receiver kava can't trace to one.
		why = match unpriced.what {
			Receiver => {
				kinds = "an array, a string, a Set or a Map"
				"is priced only on ${kinds}, and kava can't trace its receiver to one"
			}
			Value => "calls a value kava can't resolve to a function, so it has no cost"
			_ => "has no cost in kava's table"
		}
		unknown = if found.within == "" {
			"${unpriced.text} at line ${line} ${why}"
		} else {
			called = "${found.call} calls ${unpriced.text} at line ${line}"
			"${called}, which ${why}"
		}
		fix = "give ${claimed} no cost claim, or call ${named}${inside}"
		"${unknown}: ${fix} (see kava/README.md's cost table)"
	}

	## The fault at a call that reaches a function calling itself.
	recursive_text : KavaCostTypes.Judging, { point : KavaCostTypes.Point, name : Str } -> Str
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
}

## One span that runs again, as a fault names it: a loop or a callback,
## its line and how often it runs (a halving loop log n times, a sort's
## comparator n log n times).
repeat_text : KavaCostTypes.Repeat -> Str
repeat_text = |repeat| {
	line = repeat.line.to_str()
	times = match (repeat.trips.power, repeat.trips.logs) {
		(0, 0) => "a bounded number of"
		(1, 0) => "n"
		(0, 1) => "log n"
		(1, 1) => "n log n"
		(power, 0) => "n^${power.to_str()}"
		(power, logs) => "n^${power.to_str()} log^${logs.to_str()} n"
	}
	what = match repeat.kind {
		Loop => "the loop at line ${line}"
		Callback(method) => "`${method}`'s callback at line ${line}"
	}
	"${what} runs ${times} times"
}

## The size a fix's claim is over: the claim's own, or for a `constant`
## claim the size the point walks.
size_text : KavaState.State, { point : KavaCostTypes.Point, claim : KavaState.Claim } -> Str
size_text = |reader, found| match found.claim.over {
	Over({ size, .. }) => size.text
	Constant => match found.point.kind {
		Walked(method) => {
			(_, walked) = KavaCostSyntax.receiver_text(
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
		Trips => loop_size(reader, found.point.index)
		Spread => spread_size(reader, found.point.index)
		_ => "size"
	}
}

## What a spread at its `...` copies, as a size: `xs.length` for `...xs`,
## and for a rest, the name its pattern takes apart, `const [...r] = xs`
## or `for (const [...r] of xs)`; else `size`.
spread_size : KavaState.State, U64 -> Str
spread_size = |reader, dots| {
	kind = |at| KavaState.token_at(reader, at).kind
	is_bare = |at| match kind(at) {
		Punct(".") => False
		Punct("?.") => False
		Punct("(") => False
		Punct("[") => False
		_ => True
	}
	var $at = dots + 1
	while kind($at) != Punct("]") and kind($at) != Punct(")") and kind($at) != End {
		$at = $at + 1
	}
	closed = $at
	match (
		kind(dots + 1),
		kind(closed),
		kind(closed + 1),
		kind(closed + 2),
	) {
		(
			Name(_),
			Punct("]"),
			Punct("="),
			Name(source),
		) if is_bare(closed + 3) => "${source}.length"
		(
			Name(_),
			Punct("]"),
			Name("of"),
			Name(source),
		) if is_bare(closed + 3) => "${source}.length"
		(Name(operand), _, _, _) if is_bare(dots + 2) => "${operand}.length"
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
	} else if is_for and kind(6) == Punct(";") and KavaCostSyntax.is_bound(kind(8)) {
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
