## This module holds the static check of a `cost` claim, judged once the
## program is read and before any of it runs. kava/cost.shale's measurement
## stays the second opinion.
##
## **THE MODEL.** A cost is a degree in n, a power of n and a count of log
## n factors (`Degree`): `constant` is n^0, `linear` n^1, `linearithmic`
## n^1 log n, `quadratic` n^2. Degrees add as their powers and logs do, and
## one is past another by its power first, then its logs. Every size the
## check can't see is taken as at most n, the claim's size (the runner
## measures that it is), except an array the function doesn't declare,
## whose size the claim must name (`unnamed_size`):
##
## - a loop runs n times (degree 1), unless its head is one of the counted
##   shapes, `for (let i = 0; i < 3; i++)` (`let i: i64` too) with a literal bound and `i`
##   written nowhere in its body, or `for (const x of [a, b])` over a string
##   or an array written out in place (degree 0);
## - a builtin of the cost table (KavaCost.builtins) that walks or copies
##   its receiver, `includes`, `slice`, `map`, ..., costs n (degree 1), unless
##   the receiver is a string or an array written out in place, and `sort`
##   costs n log n (its comparator a body run n log n times); a callback
##   builtin's arguments (`xs.map(...)`, KavaCost.callback_methods) are a loop's
##   body, run once an item;
## - a spread `...v` costs n, and so does a string grown by name, unless it is
##   owned (`own let s`), whose append is O(1) amortized; `new Set(v)` and
##   `new Map(v)` cost n, and with no argument nothing;
## - a call of a declared function costs its summary: its claim, when it has
##   one; else its own cost, inferred the same way from its body, in one pass
##   over the functions, callees first. A function that reaches itself has no
##   summary.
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
##   refused: a recursive function's cost isn't enforced yet;
## - a call the cost table doesn't price, in a claimed function or in a
##   function its calls reach, is refused, naming its fix: a method the
##   table doesn't name (`xs.flatMap(...)`, a class's own method, which isn't
##   summarized), or a name the program doesn't declare but kava's
##   conversions (`parseInt(s)`, a function value's `f(x)`, `new C(...)`
##   but a `new Set` or `new Map`). Cost is where kava is strictest: a
##   claim is stated all the way down, or not made.
##
## A claim of a drafted class (`cubic`) isn't judged here:
## KavaRules.enforced_only refuses it.
##
## **THE PARTS.** This module judges each claim (`claims_held`); its parts,
## lowest first:
## - KavaCostTypes.roc: the shared types, the degrees' arithmetic and words;
## - KavaCostSyntax.roc: the token shapes the check reads, and the index;
## - KavaCostLoopTrips.roc: how often a loop runs;
## - KavaCostFlow.roc: the program's flow, read once;
## - KavaCostFloors.roc: a loop counter proved at least 0;
## - KavaCostReachedArrays.roc: the outside arrays a size reaches, and their growth;
## - KavaCostPoints.roc: a span's points and repeats;
## - KavaCostTexts.roc: the words of the faults;
## - KavaCostFamily.roc: a value's family;
## - KavaCostEscape.roc: whether a value escapes a span;
## - KavaCostGrowth.roc: whether a span grows an array;
## - KavaCostSummaries.roc: each declared function's summary;

import js.Lexer
import KavaBindings
import KavaCostSize
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostLoopTrips
import KavaCostFlow
import KavaCostFloors
import KavaCostReachedArrays
import KavaCostPoints
import KavaCostTexts
import KavaCostFamily
import KavaCostEscape
import KavaCostGrowth
import KavaCostSummaries

KavaCostCheck :: [].{

	## Nothing, or a fault at the first point of a claimed function that
	## breaks a rule.
	claims_held : KavaState.State, KavaBindings.Bindings -> Try({}, Lexer.Fault)
	claims_held = |reader, bindings| {
		# A program with no claim has nothing to judge, and its summaries,
		# over every function it declares, aren't made.
		if reader.cost_claims.is_empty() {
			return Ok({})
		}
		index = KavaCostSyntax.index_of(reader)
		flow = KavaCostFlow.flow_of(reader, bindings)
		calls = KavaCostSummaries.calls_of(reader, { index, bindings, flow })
		reaches = KavaCostSummaries.function_reaches(reader, calls)
		unsummed = {
			reader: reader,
			summaries: KavaCostSummaries.summaries(
				reader,
				{
					index: index,
					calls: calls,
					reaches: reaches,
					bindings: bindings,
					flow: flow,
				},
			),
			reaches: reaches,
			index: index,
			bindings: bindings,
			flow: flow,
			walked: Dict.empty(),
		}
		summed = KavaCostSummaries.with_summaries(unsummed, calls)
		# Each unclaimed function's walks (ParameterWalks), read once a
		# program, callees first, so a caller's read finds its callees'.
		var $walked = Dict.empty()
		for declared in KavaCostSummaries.callee_first_functions(reader, calls) {
			is_unclaimed = match KavaCostTypes.summary_of(summed, declared.name) {
				Ok(Inferred(_, _)) => True
				_ => False
			}
			if is_unclaimed and !$walked.contains(declared.name) {
				span = { first: declared.first, past: declared.past }
				read_so_far = { ..summed, walked: $walked }
				walks = parameter_walks(read_so_far, { span, name: declared.name })
				$walked = $walked.insert(declared.name, walks)
			}
		}
		judging = { ..summed, walked: $walked }
		shapes_held(judging)?
		for costed in reader.cost_claims {
			match (claimed_span(reader, costed), KavaCostTypes.claimed_degree(costed.claim)) {
				(Ok(span), Ok(degree)) => {
					body_held(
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
}

## The tokens of a claimed function's body, between its bytes `open`
## and `close`, found by a binary search of the tokens, in source order;
## none for an arrow whose body is an expression.
claimed_span : KavaState.State, KavaState.Costed -> Try(KavaCostTypes.Span, [Unframed])
claimed_span = |reader, costed| match costed.body {
	Framed(body) => {
		tokens = reader.tokens
		start_of = |token| token.start
		first_found = KavaCostSyntax.first_at(tokens, { key: start_of, target: body.open })
		first = if first_found < tokens.len() {
			first_found
		} else {
			0
		}
		past_found = KavaCostSyntax.first_at(tokens, { key: start_of, target: body.close })
		past = if past_found < tokens.len() {
			past_found
		} else {
			first
		}
		Ok({ first: first, past: past })
	}
	Unframed => Err(Unframed)
}

## Nothing, or the fault at the first shape the check doesn't read, in a
## function it reads: a claimed one, one its calls reach, and every
## function written inside either (a nested one, a callback). **An
## allow-list:** a parameter there is a plain name (with its type) and
## nothing else, and a rest `...r` stands only at the top of `const [a,
## ...r] = name` or `for (const [a, ...r] of name)`, where the check
## prices its copy, and a default value in a pattern, anywhere (a `const`,
## a `let`, a loop's head, a `catch`, nested), is a literal. Every other
## shape is refused, so no cost hides where the check doesn't look (a
## pattern's copy, a default's walk, run on every trip of a loop).
shapes_held : KavaCostTypes.Judging -> Try({}, Lexer.Fault)
shapes_held = |judging| {
	reader = judging.reader
	bindings = judging.bindings
	var $read = Set.empty()
	for costed in reader.cost_claims {
		match claimed_span(reader, costed) {
			Ok(span) => {
				owner = KavaCostSyntax.owner_named(judging, { span, name: costed.name })
				if owner.serial != 0 {
					$read = $read.insert(owner.serial)
				}
			}
			Err(Unframed) => {}
		}
		for name in KavaCostSummaries.reached_by(judging.reaches, costed.name).to_list() {
			for scope in judging.flow.scopes.get(name) ?? [] {
				$read = $read.insert(scope.serial)
			}
		}
	}
	read = $read
	is_read = |serial| {
		var $at = serial
		var $found = False
		var $steps = 0
		while $at != 0 and !$found and $steps <= bindings.parents.len() {
			$found = read.contains($at)
			parented = "KavaCostCheck.shapes_held: every scope but the program's has a parent"
			$at = bindings.parents.get($at) ?? crash parented
			$steps = $steps + 1
		}
		$found
	}
	is_earlier = |
		one,
		other,
	| one.line < other.line or (one.line == other.line and one.column < other.column)
	var $first = Err(NoShape)
	for shape in bindings.shapes {
		is_allowed = match shape.kind {
			Rest({ depth: TopOfArray, site: ConstOfName }) => True
			Rest({ depth: TopOfArray, site: ForConstOfName }) => True
			_ => False
		}
		if !is_allowed and is_read(shape.scope) {
			is_first = match $first {
				Ok(found) => is_earlier(shape.at, found.at)
				Err(NoShape) => True
			}
			if is_first {
				$first = Ok(shape)
			}
		}
	}
	match $first {
		Ok(shape) => Err(shape_fault(shape))
		Err(NoShape) => Ok({})
	}
}

## The fault at a shape the check doesn't read, naming what it allows.
shape_fault : KavaBindings.ParameterForm -> Lexer.Fault
shape_fault = |shape| {
	line = shape.at.line.to_str()
	named = if shape.function == "" {
		"a function"
	} else {
		"`${shape.function}`"
	}
	reached = "one its calls reach, or one written inside either"
	read = "a function the cost check reads (a claimed one, ${reached})"
	plain = "takes each parameter as a plain name, with its type, and nothing else"
	parameter = "a parameter of ${named} at line ${line}"
	allowed = "`const [a, ...r] = name` or `for (const [a, ...r] of name)`"
	why = match shape.kind {
		PatternParameter => {
			fix = "take it by name and destructure it in the body, `const [a, ...r] = xs`"
			"${parameter} is a pattern, but ${read} ${plain}: ${fix}"
		}
		DefaultParameter => {
			fix = "drop the default and pass the value at every call"
			"${parameter} has a default value, but ${read} ${plain}: ${fix}"
		}
		RestParameter => {
			taken = "${named} at line ${line} takes a rest parameter `...`"
			"${taken}, but ${read} ${plain}: take an array by name"
		}
		PatternDefault => {
			default = match shape.placed {
				AtName => "the default value at line ${line} is no literal"
				AtFunction => "a default value in the function at line ${line} is no literal"
			}
			given = "it runs each time its pattern is given `undefined`"
			unpriced = "where the check doesn't price it"
			runs = "${given}, on every trip of a loop whose head holds it, ${unpriced}"
			only = "in ${read}, a pattern's default is a literal or nothing"
			tested = "`const [a] = r; const v = a === undefined ? d : a`"
			fix = "read the item, then test it in the body: ${tested}"
			"${default}, and ${runs}: ${only}: ${fix}"
		}
		Rest(_) => {
			rest = match shape.placed {
				AtName => "the rest `...` at line ${line}"
				AtFunction => "a rest `...` in the function at line ${line}"
			}
			unpriced = "${rest} stands where the cost check prices no copy"
			only = "in ${read}, a rest stands only at the top of ${allowed}"
			"${unpriced}: ${only}: take the rest there, or read the items by index"
		}
	}
	{
		why: "cost: ${why}",
		line: shape.at.line,
		column: shape.at.column,
	}
}

## Nothing, or a fault at the first point of a claimed body that breaks
## a rule.
body_held : KavaCostTypes.Judging,
{
	span : KavaCostTypes.Span,
	degree : KavaCostTypes.Degree,
	costed : KavaState.Costed,
} -> Try({}, Lexer.Fault)
body_held = |judging, judged| {
	reader = judging.reader
	repeats = KavaCostPoints.repeats_in(judging, judged.span)
	reaches = judging.reaches
	owner = KavaCostSyntax.owner_named(judging, { span: judged.span, name: judged.costed.name })
	claim_held(judging, { costed: judged.costed, owner })?
	length_held(judging, { span: judged.span, own: judged.costed.name })?
	found_points = KavaCostPoints.points(judging, judged.span)
	# A function or constructor the table doesn't price (`new Array(k)`)
	# is refused before any loop around it is judged, so the fault names
	# the call, not the array it makes.
	for point in found_points {
		match point.kind {
			Unpriced(unpriced) if unpriced.what == Function => {
				here = KavaState.token_at(reader, point.index)
				none = {
					costed: judged.costed,
					within: "",
					call: "",
				}
				return Err({
					why: "cost: ${KavaCostTexts.unpriced_text(unpriced, none)}",
					line: here.line,
					column: here.column,
				})
			}
			_ => {}
		}
	}
	# The dearest point's cost, the class the body is proved to run in.
	var $proved = KavaCostTypes.constant
	for point in found_points {
		enclosing_loops = repeats
			.keep_if(|repeat| !KavaCostTypes.is_free(repeat.trips))
			.keep_if(|repeat| repeat.first <= point.index and point.index < repeat.past)
			.sort_with(
				|one, other| if one.first < other.first {
					Before
				} else if one.first > other.first {
					After
				} else {
					Same
				},
			)
		trips = KavaCostTexts.trips_of(enclosing_loops)
		is_looped = !KavaCostTypes.is_free(trips)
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
					name == own or KavaCostSummaries.reached_by(
						reaches,
						name,
					).contains(own)
				)
				match KavaCostTypes.summary_of(judging, name) {
					Ok(Recursive(reaching)) => {
						return faulted(
							KavaCostTexts.recursive_text(judging, { point: point, name: reaching }),
						)
					}
					Ok(Unknown(unpriced)) => {
						line = KavaState.token_at(reader, point.index).line.to_str()
						return faulted(
							KavaCostTexts.unpriced_text(
								unpriced,
								{
									costed: judged.costed,
									within: name,
									call: "`${name}` at line ${line}",
								},
							),
						)
					}
					Ok(Inferred(cost, why)) if is_looped and cost.power > 0 => {
						# A call, inside a loop, of a function with no claim
						# that isn't constant.
						line = KavaState.token_at(reader, point.index).line.to_str()
						loops = KavaCostTexts.loops_text(enclosing_loops)
						called = "${loops} and calls `${name}` at line ${line}"
						unclaimed = "which has no cost claim and isn't constant (${why})"
						return faulted("${called}, ${unclaimed}: give `${name}` a cost claim")
					}
					Ok(Inferred(_, _)) if !is_self => {
						match callee_items(judging, { name, costed: judged.costed }) {
							Ok({}) => {}
							Err(Walks(why)) => {
								line = KavaState.token_at(reader, point.index).line.to_str()
								unclaimed = "`${name}` at line ${line} has no cost claim"
								return faulted("${unclaimed}, ${why}")
							}
						}
					}
					_ if is_self => {
						return faulted(
							KavaCostTexts.recursive_text(judging, { point: point, name: own }),
						)
					}
					_ => {}
				}
			}
			Unpriced(unpriced) => {
				return faulted(
					KavaCostTexts.unpriced_text(
						unpriced,
						{
							costed: judged.costed,
							within: "",
							call: "",
						},
					),
				)
			}
			_ => {}
		}
		cost = KavaCostTypes.plus(trips, point.degree)
		is_past_claim = KavaCostTypes.is_past(cost, judged.degree)
		# A `while` that runs past the claim (a search that looks like a
		# binary search's but steps by one) is refused as a cliff first,
		# naming its class; any other `while` as a form kava can't judge.
		is_while = KavaState.token_at(reader, point.index).kind == Name("while")
		is_while_cliff = point.kind == Trips and is_while and is_past_claim
		if !is_while_cliff {
			match unnamed_size(judging, { point, costed: judged.costed, owner }) {
				Ok(why) => return faulted(why)
				Err(Named) => {}
			}
		}
		if is_past_claim {
			return faulted(
				KavaCostTexts.excess_text(
					judging,
					{
						point: point,
						enclosing_loops: enclosing_loops,
						costed: judged.costed,
					},
				),
			)
		}
		if KavaCostTypes.is_past(cost, $proved) {
			$proved = cost
		}
	}
	# A claim is exact: one looser than the cheapest class that holds the
	# proved cost is refused at the claim, naming that class. `constant`
	# is looser than no class.
	tight = KavaCostTypes.class_holding($proved) ?? judged.degree
	claim = judged.costed.claim
	match claim.over {
		Over({ size, .. }) if KavaCostTypes.is_past(judged.degree, tight) => {
			named = if judged.costed.name == "" {
				"the function"
			} else {
				"`${judged.costed.name}`"
			}
			declared = KavaCostTypes.class_text(claim)
			word = KavaCostTypes.degree_word(tight)
			(proved, fix) = if tight == KavaCostTypes.constant {
				("constant time", "cost constant")
			} else {
				("${word}(${size.text})", "cost ${word}(${size.text})")
			}
			why = "cost: ${named} claims ${declared}, but kava proves it runs in ${proved}"
			Err({
				why: "${why}: claim `${fix}`",
				line: claim.line,
				column: claim.column,
			})
		}
		_ => Ok({})
	}
}

## Nothing, or the fault at a claim with a difference `a - b` its
## function's `requires` doesn't prove at least 0 and at most `a` (the
## reader refused every other size that isn't a sum of names and
## `.length`s), or one a word of which the body writes: a claim's size is
## read at entry, so a body that writes its word (`n = n * n`, `xs = ys`)
## walks a size the claim never read.
claim_held : KavaCostTypes.Judging,
{
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try({}, Lexer.Fault)
claim_held = |judging, { costed, owner }| {
	size = match costed.claim.over {
		Over({ size: claimed, .. }) => claimed
		Constant => return Ok({})
	}
	sized = size.text
	at_claim = |why| Err({
		why: "cost: ${why}",
		line: costed.claim.line,
		column: costed.claim.column,
	})
	conjuncts = KavaCostFloors.own_conjuncts(judging.reader, owner)
	# A difference `a - b` is a size only when the function's own
	# `requires` proves it at least 0 and at most `a`: `0 <= b` and `b <= a`.
	is_proved = |{ larger: larger_atom, smaller }| {
		larger = KavaCostSize.atom_text(larger_atom)
		is_nonnegative = ["0<=${smaller}", "${smaller}>=0"].any(|form| conjuncts.contains(form))
		is_at_most = ["${smaller}<=${larger}", "${larger}>=${smaller}"].any(
			|form| conjuncts.contains(form),
		)
		owner.parameters.contains(smaller) and is_nonnegative and is_at_most
	}
	for term in size.terms {
		match term {
			Difference(difference) if !is_proved(difference) => {
				return at_claim(KavaCostSize.unread_text(sized))
			}
			_ => {}
		}
	}
	roots = KavaCostSize.roots(size)
	var $index = 0
	for parameter in owner.parameters {
		variable = { scope: owner.serial, index: $index }
		facts = KavaBindings.facts_of(judging.bindings, variable)
		is_root = owner.serial != 0 and roots.contains(parameter)
		match facts.writes.first() {
			Ok(write) if is_root => {
				named = "the claim's size `${sized}` names `${parameter}`"
				written = "${named}, which the body writes at line ${write.line.to_str()}"
				entry = "so the size the claim reads at entry isn't the one it walks"
				return at_claim("${written}, ${entry}: leave `${parameter}` as it is given")
			}
			_ => {}
		}
		$index = $index + 1
	}
	Ok({})
}

## The fault at a loop or a walk over a size the claim doesn't name: a
## claim's n is its own size, and `for (const y of ys)` under
## `linear(xs.length)` runs `ys.length` times, which nothing bounds by it.
## The walked expression (a `for ... of`'s, a loop's bound in `i < e`, a
## walking builtin's receiver) is read by `size_roots`, and each root's
## lineage by `reached_arrays`; one kava can't read is refused, never
## passed. A loop of no such shape (`while`) isn't judged here.
unnamed_size : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(Str, [Named])
unnamed_size = |judging, found| {
	reader = judging.reader
	point = found.point
	size = match found.costed.claim.over {
		Over({ size: claimed, .. }) => claimed
		Constant => return Err(Named)
	}
	sized = size.text
	if KavaCostTypes.is_free(point.degree) {
		return Err(Named)
	}
	line = KavaState.token_at(reader, point.index).line.to_str()
	# A walk of a claimed difference itself: it needs no root named, and
	# its family is still held to growth and escape below.
	var $spanned = False
	(walks, said) = match point.kind {
		Trips => match loop_walks(judging, { keyword: point.index, owner: found.owner }) {
			Ok(walked) => {
				# A loop from `b` up to `a` walks `a - b`, which a term of the claim names.
				$spanned = match (walked.walks, walked.floors) {
					([ceiling], [floor]) => is_claimed_difference(
						judging,
						{
							size,
							owner: found.owner,
							larger: ceiling.range,
							smaller: floor,
						},
					)
					_ => False
				}
				(walked.walks, "the loop at line ${line}")
			}
			Err(Unsized) => return Err(Named)
			Err(Unjudged) => {
				judged = "counts in a form kava can't judge"
				traced = "so kava can't trace its trips to a size the claim `${sized}` names"
				fix = "write `for (let i = 0; i < e; i++)` or `for (const x of e)`"
				return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
			}
			Err(Unstepped(by)) => {
				judged = "steps by `${by}`, which kava can't prove is at least 1"
				traced = "so kava can't bound its trips by the claim `${sized}`"
				required = "add `${by} >= 1` to the function's `requires`"
				fix = "${required}, `${by}` a parameter it never writes"
				return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
			}
			Err(Rewritten(counter)) => {
				judged = "writes its counter `${counter}` in its body"
				traced = "so kava can't bound its trips by the claim `${sized}`"
				fix = "write the counter in the loop's update alone"
				return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
			}
			Err(Unfloored({ floor, is_parameter, way })) => {
				(counts, wanted_count) = match way {
					From => ("counts from", "count from")
					DownTo => ("counts down to", "count down to")
				}
				judged = "${counts} `${floor}`, which kava can't prove is at least 0"
				traced = "so it can run more times than its bound"
				required = "add `0 <= ${floor}` to the function's `requires`"
				fix = if is_parameter {
					"${required}, `${floor}` a parameter it never writes"
				} else {
					# What `is_at_least_zero` takes, in its words.
					forms = Str.join_with(
						[
							"a number at least 0",
							"an array's or a string's length",
							"a parameter its `requires` bounds below",
							"the counter of a loop counting up from one of these",
							"a `+` of these",
							"a `%` whose left side is one",
							"or a local given one of these once and never written again",
						],
						", ",
					)
					"${wanted_count} what kava proves is at least 0: ${forms}"
				}
				return Ok("the loop at line ${line} ${judged}, ${traced}: ${fix}")
			}
		}
		Walked(method) => {
			(named, _) = KavaCostSyntax.receiver_text(
				reader,
				{ index: point.index, method: method },
			)
			receiver = if KavaCostPoints.is_constant_size(reader, point.index) {
				[]
			} else {
				[{ range: KavaCostSyntax.receiver_range(reader, point.index), is_array: True }]
			}
			arguments = if KavaCostPoints.walks_arguments(method) {
				KavaCostPoints.arguments_at(reader, point.index + 1)
			} else {
				[]
			}
			# `xs.slice(b, a)` copies `a - b` items, which a term of the claim names.
			$spanned = match KavaCostPoints.arguments_at(reader, point.index + 1) {
				[smaller, larger] if method == "slice" => is_claimed_difference(
					judging,
					{
						size,
						owner: found.owner,
						larger: larger.range,
						smaller: smaller.range,
					},
				)
				_ => False
			}
			(receiver.concat(arguments), "${named} at line ${line}")
		}
		Built(name) => (
			KavaCostPoints.arguments_at(reader, point.index + 1),
			"`new ${name}(...)` at line ${line}",
		)
		Spread => {
			# What a `...` walks: a rest's source (`ys` in `const [a,
			# ...rest] = ys`), or the spread's own operand.
			spread = "the spread `...` at line ${line}"
			operand = match KavaCostSyntax.rest_source(reader, point.index) {
				Ok({ span, each: True }) => {
					# A rest in a loop's head copies each item: as long as
					# an item, which no claim names when the array reaches
					# outside the function.
					text = KavaState.one_line(reader, span)
					copies = "the rest `...` at line ${line} copies each item of `${text}`"
					unnamed = "and no claim names an item's size"
					traced = "so kava can't trace it to a size the claim `${sized}` names"
					fix = "walk the items' own elements by index"
					refused = Ok("${copies}, ${unnamed}, ${traced}: ${fix}")
					roots = match KavaCostSyntax.size_roots(reader, span) {
						Ok(traced_roots) => traced_roots
						Err(Unresolved) => return refused
					}
					for root in roots {
						here = KavaState.token_at(reader, root.at)
						place = KavaBindings.place_at(
							judging.bindings,
							{ at: { line: here.line, column: here.column }, name: root.name },
						)
						match KavaCostReachedArrays.reached_arrays(
							judging.bindings,
							{
								place,
								name: root.name,
								owner: found.owner,
								element: True,
							},
						) {
							Ok([]) => {}
							_ => return refused
						}
					}
					return Err(Named)
				}
				Ok({ span, each: False }) => span
				Err(NotRest) => KavaCostSyntax.value_from(reader, point.index + 1)
			}
			([{ range: operand, is_array: True }], spread)
		}
		Calls(callee) => {
			return callee_unnamed(
				judging,
				{
					point: point,
					callee: callee,
					size: size,
					costed: found.costed,
					owner: found.owner,
				},
			)
		}
		_ => return Err(Named)
	}
	named_walks = if $spanned {
		[]
	} else {
		walks
	}
	for walk in named_walks {
		range = walk.range
		is_array = walk.is_array
		text = KavaState.one_line(reader, KavaCostSyntax.inside_parens(reader, range))
		walked = if is_array and KavaCostSize.is_word(text) {
			"`${text}.length`"
		} else if is_array {
			"the length of `${text}`"
		} else {
			"`${text}`"
		}
		looked = loose_size(
			judging,
			{
				range: range,
				lengthed: is_array,
				size,
				costed: found.costed,
				owner: found.owner,
			},
		)
		match looked {
			Err(Bounded) => {}
			Err(Unresolved(why)) => {
				traced = "kava can't trace it to a size the claim `${sized}` names"
				fix = "walk a parameter or a local by name"
				return Ok("${said} walks ${walked}${why}, so ${traced}: ${fix}")
			}
			Err(Overgrown(fault)) => {
				return Ok(
					KavaCostReachedArrays.overgrown_text({
						walks: "${said} walks ${walked}",
						fault,
						sized,
					}),
				)
			}
			Ok(loose) => {
				held = loose.held
				claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? point.degree
				word = KavaCostTypes.degree_word(claimed)
				term = size_term(held.name, loose.lengthed)
				through = if held.name == loose.root {
					""
				} else {
					holds = ", and `${loose.root}` holds `${held.name}`"
					bracket = { before: " (line ", after: ")" }
					"${holds}${source_line(held.line, bracket)}"
				}
				is_root = KavaCostSize.summed_roots(size).contains(held.name)
				unnamed = if is_root {
					"which the claim's size `${sized}` names, but not as a parameter"
				} else {
					"which the claim's size `${sized}` doesn't name"
				}
				unbounded = "${said} walks ${walked}${through}, ${unnamed}"
				claim_fix = "claim `cost ${word}(${sized} + ${term})`"
				parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
				fix = if held.is_inner_parameter {
					inner_parameter_fix(held.name)
				} else if is_root {
					unparameterized_fix(held.name)
				} else {
					"${claim_fix}${required_fix(term, { size, parameters })}"
				}
				return Ok("${unbounded}, so nothing bounds it by n: ${fix}")
			}
		}
	}
	# A loop whose walk traces to the claim may still grow it as it runs;
	# a binary search's gap is two integers, which no growth widens.
	is_for = KavaState.token_at(reader, point.index).kind == Name("for")
	if point.kind == Trips and is_for {
		growth = unchanged_in_body(
			judging,
			{
				keyword: point.index,
				walked: walks,
				owner: found.owner,
			},
		)
		traced = "so kava can't bound its trips by the claim `${sized}`"
		match growth {
			Ok({}) => {}
			Err(Grows(why)) => {
				fix = "grow a fresh array instead, and walk it after the loop"
				# `why` names the name the body uses, which may be another
				# of the walked array's family (`const [[a]] = grid`): the
				# fault names what the loop walks first, then that name.
				var $roots = []
				for walk in walks {
					match KavaCostSyntax.size_roots(reader, walk.range) {
						Ok(roots) => {
							$roots = $roots.concat(roots.map(|root| root.name))
						}
						Err(Unresolved) => {}
					}
				}
				is_walked_named = $roots.any(|root| why.starts_with("`${root}`"))
				walked_text = walks.map(|walk| "`${KavaState.one_line(reader, walk.range)}`")
				walked = Str.join_with(walked_text, " and ")
				return if is_walked_named or walked == "" {
					Ok("the loop at line ${line} walks ${why}, ${traced}: ${fix}")
				} else {
					tied = "tied to ${why}"
					Ok("the loop at line ${line} walks ${walked}, ${tied}, ${traced}: ${fix}")
				}
			}
			Err(Rebound(why)) => {
				fix = "set the bound before the loop and leave it"
				return Ok("the loop at line ${line} walks ${why}, ${traced}: ${fix}")
			}
		}
	}
	Err(Named)
}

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
			Calls(callee) => match call_walks(judging, { point, callee }) {
				Ok(passed) => passed
				Err(Unbounded(why)) => return Unbounded("${at_line} calls `${callee}`, ${why}")
			}
			Trips => match loop_walks(judging, { keyword: point.index, owner }) {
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
	for passed in passed_arguments(reader, { index: point.index, callee }).passed {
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
	whole = |walks| walks.map(
		|walk| {
			range: walk.range,
			is_array: walk.is_array,
			each: False,
		},
	)
	match point.kind {
		Trips => match loop_walks(judging, { keyword: point.index, owner }) {
			Ok(walked) => whole(walked.walks)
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
				whole(KavaCostPoints.arguments_at(reader, point.index + 1))
			} else {
				[]
			}
			receiver.concat(arguments)
		}
		Built(_) => whole(KavaCostPoints.arguments_at(reader, point.index + 1))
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

## What a loop at its keyword walks: a `for (... of e)`'s `e`, an array;
## or a counting loop's trips, read from its init, test and update
## together. Counting up, `i++` (or `++i`, `i += k`, a doubling's `w *= 2`)
## under `i < e`, `i <= e`, `e > i` or `e >= i`, it walks `e`; counting
## down, `i--` (or `--i`, `i -= k`) from `let i = s` over `i > e`, `i >= e`,
## `e < i` or `e <= i`, it walks `s`. The other end, the floor (up's
## start, down's `e`), must be at least 0 (`is_floored`), or a loop could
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
				Ok(declared) => KavaCostLoopTrips.typed_value(reader, declared)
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
				Unfloored(KavaCostFloors.floor_fault(judging, { owner, range: floor, way: From })),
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
	step = match KavaCostFloors.step_of(reader, update) {
		Ok(stepped) => stepped
		Err(Unjudged) => return Err(Unjudged)
	}
	match step.by {
		ByName(at) => {
			stepped = KavaCostSyntax.token_place(judging, at)
			if KavaCostFloors.parameter_floor(judging, { owner, place: stepped }) != AtLeastOne {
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
	start = match KavaCostFloors.counter_start(reader, { init, counter }) {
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
		Number(value) => value >= 1 and start.past == start.first + 1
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

## Nothing, or the fault at the first write of an array's `length` (`xs.length
## = k`, `+=`, `++`) in a claimed body or any function its calls reach:
## a size set so is one nothing bounds, before, in or after a loop, so
## any such write fails closed, whatever its receiver.
length_held : KavaCostTypes.Judging,
{
	span : KavaCostTypes.Span,
	own : Str,
} -> Try({}, Lexer.Fault)
length_held = |judging, { span, own }| {
	reader = judging.reader
	kind = |at| KavaState.token_at(reader, at).kind
	var $spans = [span]
	for name in KavaCostSummaries.reached_by(judging.reaches, own).to_list() {
		$spans = $spans.concat(judging.flow.spans.get(name) ?? [])
	}
	for each in $spans {
		var $at = each.first
		while $at < each.past {
			is_length = kind($at) == Punct(".") and kind($at + 1) == Name("length")
			stepper = kind($at.minus_saturated(2))
			is_stepped_before = stepper == Punct("++") or stepper == Punct("--")
			if is_length and (KavaCostSyntax.is_writing(kind($at + 2)) or is_stepped_before) {
				here = KavaState.token_at(reader, $at + 1)
				line = here.line.to_str()
				unbounded = "so nothing bounds the size it sets by the claim"
				why = match record_written({ reader, own, at: $at }) {
					Ok({ name, text }) => {
						field = "the field `length` of `${name}`, a ${text}"
						written = "${field}, is written at line ${line}"
						unsure = "and kava refuses every `length` written in a claimed function"
						fix = "keep the count in a field of another name, `count`"
						"cost: ${written}, ${unsure}, ${unbounded}: ${fix}"
					}
					Err(Unwritten) => {
						written = "an array's `length` is written at line ${line}"
						fix = "make a new array instead, `xs.slice(0, k)`"
						"cost: ${written}, ${unbounded}: ${fix}"
					}
				}
				return Err({ why, line: here.line, column: here.column })
			}
			$at = $at + 1
		}
	}
	Ok({})
}

## A record parameter written through: its name and its type as written.
WrittenField : { name : Str, text : Str }

## A `.length` write: the program, the claimed function it is judged
## under, and its `.`.
LengthWritten : {
	reader : KavaState.State,
	own : Str,
	at : U64,
}

## The receiver of a `.length` write at `at` (its `.`), when it is a
## parameter, typed as a record, of the claimed function whose body holds
## the write in its own scope (no function nested in it holds it, whose
## names may hide the parameter): its name and its type as written, so
## the fault names the field it writes.
record_written : LengthWritten -> Try(WrittenField, [Unwritten])
record_written = |{ reader, own, at }| {
	receiver = match KavaState.token_at(reader, at.minus_saturated(1)).kind {
		Name(word) if at > 0 => word
		_ => return Err(Unwritten)
	}
	byte = KavaState.token_at(reader, at).start
	holds = |costed| match costed.body {
		Framed({ open, close }) => costed.name == own and open <= byte and byte < close
		Unframed => False
	}
	claimed = reader.cost_claims.find_first(holds)
	open = match claimed {
		Ok({ body: Framed(frame), .. }) => frame.open
		_ => return Err(Unwritten)
	}
	parameters = match claimed {
		Ok(costed) => costed.parameters
		Err(NotFound) => return Err(Unwritten)
	}
	# The bodies that hold the write and start inside the claimed body:
	# the claimed body's own alone, or a nested function's too.
	inside = reader.bodies.count_if(
		|stretch| {
			starts = KavaState.token_at(reader, stretch.first).start
			stretch.first <= at and at < stretch.past and starts >= open
		},
	)
	if inside != 1 {
		return Err(Unwritten)
	}
	match parameters.find_first(|parameter| parameter.name == Named(receiver)) {
		Ok({ shape: Typed(Record(_), text), .. }) => Ok({ name: receiver, text })
		_ => Err(Unwritten)
	}
}

## Nothing, or why a loop's walk may grow while it runs, judged as one
## allow-list (`array_use`) over every array and holder of the walk's
## family and of the guarded parameters', inside the loop's body and in
## every declared function it reaches by a call; a number its bound is
## held in may not be written.
unchanged_in_body : KavaCostTypes.Judging,
{
	keyword : U64,
	walked : List({ range : KavaCostTypes.Span, is_array : Bool }),
	owner : KavaCostTypes.Owner,
} -> Try({}, [Grows(Str), Rebound(Str)])
unchanged_in_body = |judging, { keyword, walked, owner }| {
	reader = judging.reader
	var $seeds = Set.empty()
	var $numbers = Set.empty()
	for walk in walked {
		match KavaCostSyntax.size_roots(reader, walk.range) {
			Ok(roots) => {
				for root in roots {
					key = KavaCostSyntax.key_at(judging, root.at)
					if walk.is_array or root.lengthed {
						$seeds = $seeds.insert(key)
					} else {
						$numbers = $numbers.insert(key)
					}
					lineage = KavaCostFamily.bound_lineage(judging, key)
					$seeds = $seeds.union(lineage.family)
					$numbers = $numbers.union(lineage.numbers)
				}
			}
			Err(Unresolved) => {}
		}
	}
	family = KavaCostFamily.family_of(judging, $seeds.remove(""))
	head_past = KavaState.past_closing(reader, keyword + 1)
	found = KavaCostSyntax.first_at(
		judging.index.bodies,
		{ key: |body| body.first, target: head_past.minus_saturated(1) },
	)
	# A loop with no body of its own in the index reads nothing past its
	# head: an empty span.
	span = match judging.index.bodies.get(found) {
		Ok(body) => { first: body.first, past: body.past }
		Err(_) => { first: head_past, past: head_past }
	}
	var $parameters = []
	var $index = 0
	while $index < owner.parameters.len() {
		$parameters = $parameters.append(
			KavaBindings.key_of({ scope: owner.serial, index: $index }),
		)
		$index = $index + 1
	}
	parameters = $parameters
	walks_parameter = parameters.any(|key| family.arrays.contains(key))
	# Each other parameter the loop uses as an array, itself or through
	# a local of its family.
	others = if walks_parameter and owner.serial != 0 {
		used = used_as_arrays(judging, span)
		var $others = Set.empty()
		for key in parameters {
			own = KavaCostFamily.family_of(judging, Set.empty().insert(key))
			members = own.arrays.union(own.holders).to_list()
			is_used = members.any(|member| used.contains(member))
			if !family.arrays.contains(key) and is_used {
				$others = $others.insert(key)
			}
		}
		$others
	} else {
		Set.empty()
	}
	guarded_family = KavaCostFamily.family_of(judging, others)
	growth = {
		arrays: family.arrays,
		holders: family.holders.union(guarded_family.holders),
		numbers: $numbers.remove(""),
		guarded: guarded_family.arrays.union(guarded_family.holders),
	}
	KavaCostGrowth.growth_in(judging, { growth, span, visited: Set.empty() })?
	# The walked family may escape nowhere in the function, before, in or
	# after the loop, nor in anything it reaches.
	members = family.arrays.union(family.holders)
	escaped = KavaCostEscape.escape_in(
		judging,
		{
			members,
			walked: members,
			span: owner.span,
			visited: Set.empty(),
		},
	)
	match escaped {
		Ok({}) => Ok({})
		Err(Escapes(why)) => Err(Grows(why))
	}
}

## The names a span uses as an array: read through `.`, `?.` or `[`, or
## handed to a declared function.
used_as_arrays : KavaCostTypes.Judging, KavaCostTypes.Span -> Set(Str)
used_as_arrays = |judging, span| {
	reader = judging.reader
	kind = |at| KavaState.token_at(reader, at).kind
	var $used = Set.empty()
	var $at = span.first
	while $at < span.past {
		after = kind($at + 1)
		is_reached = after == Punct(".") or after == Punct("?.") or after == Punct("[")
		is_handed = match KavaCostSyntax.call_of_argument(judging, $at) {
			Declared(_, _) => True
			Opaque => True
			_ => False
		}
		match kind($at) {
			Name(_) if is_reached or is_handed => {
				$used = $used.insert(KavaCostSyntax.key_at(judging, $at))
			}
			_ => {}
		}
		$at = $at + 1
	}
	$used
}

## The first size an expression reaches that the claim doesn't bound,
## with the root it came through; none when every one is bounded; or,
## when the expression or a local on its way can't be traced, why.
loose_size : KavaCostTypes.Judging,
{
	range : KavaCostTypes.Span,
	lengthed : Bool,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(
	{
		root : Str,
		held : KavaCostTypes.SizeSource,
		lengthed : Bool,
	},
	[Bounded, Unresolved(Str), Overgrown(KavaCostReachedArrays.GrowthFault)],
)
loose_size = |judging, found| {
	reader = judging.reader
	claimed_words = KavaCostSize.summed_roots(found.size)
	roots = match KavaCostSyntax.size_roots(reader, found.range) {
		Ok(traced) => traced
		Err(Unresolved) => return Err(Unresolved(""))
	}
	for root in roots {
		here = KavaState.token_at(reader, root.at)
		place = KavaBindings.place_at(
			judging.bindings,
			{ at: { line: here.line, column: here.column }, name: root.name },
		)
		reached = match KavaCostReachedArrays.reached_arrays(
			judging.bindings,
			{
				place,
				name: root.name,
				owner: found.owner,
				element: False,
			},
		) {
			Ok(arrays) => arrays
			Err(Untracked(why)) => return Err(Unresolved(", and ${why}"))
			Err(Itemed(why)) => return Err(Unresolved(", and ${why}"))
			Err(Overgrown(why)) => return Err(Overgrown(why))
		}
		for held in reached {
			lengthed = found.lengthed or root.lengthed or held.lengthed
			is_loose = is_unbounded(
				reader,
				{
					held: held,
					lengthed: lengthed,
					claimed_words,
					owner: found.owner,
				},
			)
			if is_loose {
				return Ok({
					root: root.name,
					held: held,
					lengthed: lengthed,
				})
			}
		}
	}
	Err(Bounded)
}

## The fault at a call of a claimed function whose size, at this call,
## reaches an array the caller's claim doesn't name: the callee's claim
## is over its own parameters, so `total(ys)`, where `total` claims
## `linear(vs.length)`, runs `ys.length`, which the caller's n doesn't
## bound. Each parameter the callee's size names is read through its
## argument, as a walked expression is (`loose_size`); an argument kava
## can't trace is refused.
callee_unnamed : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	callee : Str,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(Str, [Named])
callee_unnamed = |judging, found| {
	reader = judging.reader
	callee_sized = match KavaCostTypes.summary_of(judging, found.callee) {
		Ok(Claimed(claim)) => match claim.over {
			Over({ size, .. }) => size
			Constant => return Err(Named)
		}
		Ok(Inferred(_, _)) => return unclaimed_unnamed(judging, found)
		_ => return Err(Named)
	}
	if KavaCostTypes.is_free(found.point.degree) {
		return Err(Named)
	}
	if KavaState.token_at(reader, found.point.index + 1).kind != Punct("(") {
		line = KavaState.token_at(reader, found.point.index).line.to_str()
		handed = "`${found.callee}` at line ${line} is handed on as a value"
		unread = "so kava can't read the arguments its claim's size is given"
		return Ok("${handed}, ${unread}: call it by name")
	}
	pairing = passed_arguments(reader, { index: found.point.index, callee: found.callee })
	closed = pairing.past
	callee_words = KavaCostSize.roots(callee_sized)
	for { parameter, argument } in pairing.passed {
		is_sized = parameter != "" and callee_words.contains(parameter)
		if is_sized {
			is_length = KavaCostSize.is_length(callee_sized, parameter)
			looked = loose_size(
				judging,
				{
					range: argument,
					lengthed: is_length,
					size: found.size,
					costed: found.costed,
					owner: found.owner,
				},
			)
			match looked {
				Ok(loose) => {
					return Ok(
						callee_text(
							judging,
							{
								found: found,
								parameter: parameter,
								source: { name: loose.root, lengthed: loose.lengthed },
								held: loose.held,
								callee_sized: callee_sized,
							},
						),
					)
				}
				Err(Unresolved(why)) => {
					call = KavaState.one_line(reader, { first: found.point.index, past: closed })
					line = KavaState.token_at(reader, found.point.index).line.to_str()
					passed = KavaState.one_line(reader, argument)
					claimed = found.size.text
					traced = "kava can't trace it to a size the claim `${claimed}` names"
					passes = "`${call}` at line ${line} passes `${passed}`"
					head = "${passes} for `${parameter}`${why}"
					return Ok("${head}, so ${traced}: pass a parameter or a local by name")
				}
				Err(Overgrown(fault)) => {
					call = KavaState.one_line(reader, { first: found.point.index, past: closed })
					line = KavaState.token_at(reader, found.point.index).line.to_str()
					passed = KavaState.one_line(reader, argument)
					passes = "`${call}` at line ${line} passes `${passed}`"
					walks = "${passes} for `${parameter}`"
					return Ok(
						KavaCostReachedArrays.overgrown_text({
							walks,
							fault,
							sized: found.size.text,
						}),
					)
				}
				Err(Bounded) => {}
			}
		}
	}
	Err(Named)
}

## The fault at a call of an unclaimed function that walks, through the
## arguments it is given, a size the caller's claim doesn't name, or
## one kava can't trace (`h(ys)` under `linear(xs.length)`, where `h`
## walks its parameter): its walks are read once, in its parameters'
## terms (ParameterWalks), and each is the argument's size here.
unclaimed_unnamed : KavaCostTypes.Judging,
{
	point : KavaCostTypes.Point,
	callee : Str,
	size : KavaCostSize.ClaimSize,
	costed : KavaState.Costed,
	owner : KavaCostTypes.Owner,
} -> Try(Str, [Named])
unclaimed_unnamed = |judging, found| {
	reader = judging.reader
	line = KavaState.token_at(reader, found.point.index).line.to_str()
	reached = "`${found.callee}` at line ${line}, which has no cost claim"
	walks = match call_walks(judging, { point: found.point, callee: found.callee }) {
		Ok(passed) => passed
		Err(Unbounded(why)) => {
			return Ok("${reached}, can't be bounded by the claim `${found.size.text}`: ${why}")
		}
	}
	for walk in walks {
		passed = KavaState.one_line(reader, walk.range)
		looked = loose_size(
			judging,
			{
				range: walk.range,
				lengthed: walk.is_array,
				size: found.size,
				costed: found.costed,
				owner: found.owner,
			},
		)
		head = "${reached}, walks `${passed}`"
		match looked {
			Err(Bounded) => {}
			Err(Unresolved(why)) => {
				traced = "kava can't trace it to a size the claim `${found.size.text}` names"
				return Ok("${head}${why}, so ${traced}: pass a parameter or a local by name")
			}
			Err(Overgrown(fault)) => {
				return Ok(
					KavaCostReachedArrays.overgrown_text({
						walks: head,
						fault,
						sized: found.size.text,
					}),
				)
			}
			Ok(loose) => {
				held = loose.held
				term = size_term(held.name, loose.lengthed)
				named = "which the claim's size `${found.size.text}` doesn't name"
				unnamed = "its size `${term}`, ${named}"
				claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? found.point.degree
				word = KavaCostTypes.degree_word(claimed)
				parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
				fix = if held.is_inner_parameter {
					inner_parameter_fix(held.name)
				} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
					unparameterized_fix(held.name)
				} else {
					claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
					required = required_fix(term, { size: found.size, parameters })
					"${claim_fix}${required}"
				}
				return Ok("${head}, ${unnamed}, so nothing bounds it by n: ${fix}")
			}
		}
	}
	Err(Named)
}

## The fault `callee_unnamed` finds: the call, the size it walks at this
## call, the local that reaches it if any, and the sum to claim.
callee_text : KavaCostTypes.Judging,
{
	found : {
		point : KavaCostTypes.Point,
		callee : Str,
		size : KavaCostSize.ClaimSize,
		costed : KavaState.Costed,
		owner : KavaCostTypes.Owner,
	},
	parameter : Str,
	source : { name : Str, lengthed : Bool },
	held : KavaCostTypes.SizeSource,
	callee_sized : KavaCostSize.ClaimSize,
} -> Str
callee_text = |judging, { found, parameter, source, held, callee_sized }| {
	reader = judging.reader
	is_length = KavaCostSize.is_length(callee_sized, parameter)
	lengthed = held.lengthed or source.lengthed or is_length
	term = size_term(held.name, lengthed)
	closed = KavaState.past_closing(reader, found.point.index + 1)
	call = KavaState.one_line(reader, { first: found.point.index, past: closed })
	line = KavaState.token_at(reader, found.point.index).line.to_str()
	held_line = source_line(held.line, { before: ", line ", after: "" })
	through = if held.name == source.name {
		""
	} else {
		" (`${source.name}` holds `${held.name}`${held_line})"
	}
	theirs = size_term(parameter, is_length)
	claimed = KavaCostTypes.claimed_degree(found.costed.claim) ?? found.point.degree
	word = KavaCostTypes.degree_word(claimed)
	called = "`${call}` at line ${line} walks `${term}`"
	walks = "${called}, its claim's `${theirs}` at this call${through}"
	unnamed = "which the claim's size `${found.size.text}` doesn't name"
	claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
	parameters = KavaCostSyntax.parameters_of(reader, found.costed.name)
	required = required_fix(term, { size: found.size, parameters })
	fix = if held.is_inner_parameter {
		inner_parameter_fix(held.name)
	} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
		unparameterized_fix(held.name)
	} else {
		"${claim_fix}${required}"
	}
	"${walks}, ${unnamed}, so nothing bounds it by n: ${fix}"
}

## The words for a size a nested function's parameter holds (a
## callback's item, `grid.forEach((row) => ...)`'s `row`): a claim names
## only the claimed function's parameters, so no term of one can bound
## it, and none is suggested.
inner_parameter_fix : Str -> Str
inner_parameter_fix = |name| {
	nested = "`${name}` is a parameter of a function nested in this one"
	"${nested}, which no claim term can name: a claim names its own function's parameters alone"
}

## The fix for a walk of a variable that shares a name of the claim's
## size but is no parameter of the function (one a nested function or a
## block declares): the claim's name bounds the parameter alone, so the
## fix is to pass the walked value in.
unparameterized_fix : Str -> Str
unparameterized_fix = |name| {
	bound = "the claim's `${name}` bounds only a parameter of the function"
	array = "`${name}: T[]` for an array of T"
	typed = "by what it holds, ${array}, `${name}: string` or `${name}: i64`"
	"${bound}: pass `${name}` as a typed parameter, typed ${typed}, and claim it there"
}

## The second fix for a size a `requires` could bound
## (`is_required_below`): a parameter's word, under a claim of one word
## or one length; else none.
required_fix : Str, { size : KavaCostSize.ClaimSize, parameters : List(Str) } -> Str
required_fix = |term, { size, parameters }| {
	if parameters.contains(term) and KavaCostSize.is_one_atom(size) {
		", or bound it in the function's `requires`, `${term} <= ${size.text}`"
	} else {
		""
	}
}

## Whether a size the lineage reaches is unbounded by the claim: its
## array is no parameter of the claimed function named by a root of the
## claim's size, and no proved `requires` bounds it (`is_required_below`).
is_unbounded : KavaState.State,
{
	held : KavaCostTypes.SizeSource,
	lengthed : Bool,
	claimed_words : List(Str),
	owner : KavaCostTypes.Owner,
} -> Bool
is_unbounded = |reader, found| {
	held = found.held
	is_named = held.is_parameter and found.claimed_words.contains(held.name)
	is_bounded = held.is_parameter and !held.is_written and !found.lengthed
	is_required = is_bounded and is_required_below(
		reader,
		{
			name: held.name,
			claimed_words: found.claimed_words,
			owner: found.owner,
		},
	)
	!is_named and !is_required
}

## Whether the claimed function's own `requires` bounds a parameter the
## body never writes by a root of its claim's size: a conjunct `k <= b`,
## `k < b`, `b >= k` or `b > k`, `b` a root of the claim (`n`) or its
## length (`xs.length`), in a clause with no `||`. KavaContracts proves
## each `requires` at every call, and both the claim's size and the
## clause are read at the function's entry, so the bound holds wherever
## `k` keeps its entry value. The clause is the function's own, found by
## its tree place, never a nested function's of the same name. A length
## isn't bounded this way: a body may grow its array.
is_required_below : KavaState.State,
{
	name : Str,
	claimed_words : List(Str),
	owner : KavaCostTypes.Owner,
} -> Bool
is_required_below = |reader, found| {
	name = found.name
	is_claimed = |text| {
		root = match text.split_first(".length") {
			Ok({ before, after: "" }) => before
			_ => text
		}
		KavaCostSize.is_word(root) and found.claimed_words.contains(root)
	}
	is_below = |conjunct| {
		at_most = match conjunct.split_first("<=") {
			Ok({ before, after }) => before == name and is_claimed(after)
			Err(_) => False
		}
		at_least = match conjunct.split_first(">=") {
			Ok({ before, after }) => after == name and is_claimed(before)
			Err(_) => False
		}
		under = match conjunct.split_first("<") {
			Ok({ before, after }) => before == name and is_claimed(after)
			Err(_) => False
		}
		over = match conjunct.split_first(">") {
			Ok({ before, after }) => after == name and is_claimed(before)
			Err(_) => False
		}
		at_most or at_least or under or over
	}
	KavaCostFloors.own_conjuncts(reader, found.owner).any(is_below)
}

## A size as a claim writes it: an array's length, or a bound's name.
size_term : Str, Bool -> Str
size_term = |name, lengthed|
	if lengthed {
		"${name}.length"
	} else {
		name
	}

## A reached array's line as a fault says it, between `before` and
## `after`; nothing for the name itself, which needs no line.
source_line : KavaCostTypes.SourceLine, { before : Str, after : Str } -> Str
source_line = |reached, { before, after }| match reached {
	Itself => ""
	DeclaredAt(line) => "${before}${line.to_str()}${after}"
}

## Whether two spans are a term `a - b` of a claim's size: each the
## claimed function's own parameter (or its `.length`) by its binding,
## never a local that shares the name.
is_claimed_difference : KavaCostTypes.Judging,
{
	size : KavaCostSize.ClaimSize,
	owner : KavaCostTypes.Owner,
	larger : KavaCostTypes.Span,
	smaller : KavaCostTypes.Span,
} -> Bool
is_claimed_difference = |judging, { size, owner, larger, smaller }| {
	size.terms.any(
		|term| match term {
			Difference(difference) => {
				larger_term = KavaCostSize.atom_text(difference.larger)
				is_larger = is_own_term(judging, { owner, range: larger, term: larger_term })
				is_larger and is_own_term(
					judging,
					{ owner, range: smaller, term: difference.smaller },
				)
			}
			Plain(_) => False
		},
	)
}

## Whether a span is written as a claim's term, `n` or `xs.length`, and
## its name is the claimed function's own parameter by its binding.
is_own_term : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
	range : KavaCostTypes.Span,
	term : Str,
} -> Bool
is_own_term = |judging, { owner, range, term }| {
	reader = judging.reader
	inner = KavaCostSyntax.inside_parens(reader, range)
	text = KavaCostSize.without_spaces(KavaState.one_line(reader, inner))
	if inner.past <= inner.first or text != term or owner.serial == 0 {
		return False
	}
	here = KavaState.token_at(reader, inner.first)
	placed = { line: here.line, column: here.column }
	match (here.kind, KavaBindings.place_at(judging.bindings, { at: placed, name: "" })) {
		(Name(word), Bound(variable)) => {
			is_own = variable.scope == owner.serial
			match owner.parameters.get(variable.index) {
				Ok(parameter) => is_own and parameter == word
				Err(OutOfBounds) => False
			}
		}
		_ => False
	}
}
