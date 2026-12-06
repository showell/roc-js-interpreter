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
## whose size the claim must name (`KavaCostUnnamedSizes.unnamed_size`):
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
## - KavaCostFloors.roc: a loop's floor proved at least 0;
## - KavaCostReachedArrays.roc: the outside arrays a size reaches, and their growth;
## - KavaCostPoints.roc: a span's points and repeats;
## - KavaCostTexts.roc: the words of the faults;
## - KavaCostFamily.roc: a walk's family, the arrays and holders of it;
## - KavaCostEscape.roc: how a walk's array escapes a span;
## - KavaCostGrowth.roc: why a span may grow a walk;
## - KavaCostSummaries.roc: each declared function's summary;
## - KavaCostParameterWalks.roc: what an unclaimed function walks;
## - KavaCostUnnamedSizes.roc: the faults at a size the claim doesn't name.

import js.Lexer
import KavaBindings
import KavaCostSize
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostFlow
import KavaCostFloors
import KavaCostPoints
import KavaCostTexts
import KavaCostSummaries
import KavaCostParameterWalks
import KavaCostUnnamedSizes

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
				walks = KavaCostParameterWalks.parameter_walks(
					read_so_far,
					{ span, name: declared.name },
				)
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
		trips = KavaCostPoints.trips_of(enclosing_loops)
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
						match KavaCostParameterWalks.callee_items(
							judging,
							{ name, costed: judged.costed },
						) {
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
			match KavaCostUnnamedSizes.unnamed_size(
				judging,
				{ point, costed: judged.costed, owner },
			) {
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
