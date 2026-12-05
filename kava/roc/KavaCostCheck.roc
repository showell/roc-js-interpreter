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
import js.Ast
import js.Lexer
import KavaBindings
import KavaCost
import KavaCostSize
import KavaLengths
import KavaState

KavaCostCheck :: [].{

	## A span of tokens, by index.
	Span : { first : U64, past : U64 }

	## A cost's degree in n: n^power log^logs n.
	Degree : { power : U64, logs : U64 }

	## A span a function runs again and again: a loop's body, or a callback
	## builtin's arguments; `trips` is how often, as a degree, `line` the
	## loop's (or the call's) line, and `kind` which of the two it is, the
	## callback's by its method, so a fault names what runs again.
	Repeat : {
		first : U64,
		past : U64,
		trips : KavaCostCheck.Degree,
		line : U64,
		kind : [Loop, Callback(Str)],
	}

	## A place that costs, by its token: its own degree, and what it is.
	Point : {
		index : U64,
		degree : KavaCostCheck.Degree,
		kind : KavaCostCheck.PointKind,
	}

	## What a point is: a walking builtin, a spread, a grown string, a loop's
	## trips, a call of a declared function, a `new Set(v)` or `new Map(v)`,
	## or a call the cost table doesn't price.
	PointKind : [
		Walked(Str),
		Spread,
		Grown(Str),
		Trips,
		Calls(Str),
		Built(Str),
		Unpriced(KavaCostCheck.Unpriced),
	]

	## A call the cost table doesn't price: as a fault names it (`` `xs.flatMap` ``),
	## its line, and what it calls, a method or a function.
	Unpriced : {
		text : Str,
		line : U64,
		what : [Method, Function, Receiver, Value],
	}

	## An array outside a function that a size in its body reaches: its name,
	## whether the size is its length (`const m = ys.length`), and the line of
	## the local's declaration that reaches it (`Itself` for the name itself).
	SourceLine : [Itself, DeclaredAt(U64)]

	SizeSource : {
		name : Str,
		lengthed : Bool,
		line : KavaCostCheck.SourceLine,
		# Whether it is a parameter of the claimed function, whether it is
		# one of a function nested in it (a callback's item, which no claim
		# can name), and whether the body writes it.
		is_parameter : Bool,
		is_inner_parameter : Bool,
		is_written : Bool,
	}

	## The claimed function whose sizes are traced: its scope in the
	## bindings, its parameters' names, its tree's place (none for one the
	## bindings don't hold) and its body's tokens.
	Owner : {
		serial : U64,
		parameters : List(Str),
		at : Try(Ast.Where, [NoScope]),
		span : KavaCostCheck.Span,
	}

	## A declared function, by its name and its body's tokens.
	FunctionSpan : {
		name : Str,
		first : U64,
		past : U64,
	}

	## A declared function's cost, as its callers take it.
	Summary : [
		Claimed(KavaState.Claim),
		Inferred(KavaCostCheck.Degree, Str),
		Recursive(Str),
		Unknown(KavaCostCheck.Unpriced),
	]

	## The reader's lists a span is looked up in, each sorted by its token
	## once a program, so a function's share of one is found by a binary
	## search, not a scan of the whole program; and the declared names.
	Index : {
		uses : List(KavaState.Use),
		sites : List(KavaState.ChargedSite),
		bodies : List(KavaState.LoopBody),
		loops : List(KavaState.Stretch),
		declared : Set(Str),
	}

	## What every judgment needs: the program, each declared function's
	## summary by its name, the functions each one's calls reach, and the
	## reader's lists by token.
	Judging : {
		reader : KavaState.State,
		summaries : Dict(Str, KavaCostCheck.Summary),
		reaches : Dict(Str, Set(Str)),
		index : KavaCostCheck.Index,
		bindings : KavaBindings.Bindings,
		flow : KavaCostCheck.ProgramFlow,
		# Each unclaimed function's walks, in its parameters' terms.
		walked : Dict(Str, KavaCostCheck.ParameterWalks),
	}

	## What an unclaimed function walks, read once a program: the sizes of
	## its parameters its loops and walks (and its callees', at its calls)
	## run over, each a parameter's name and whether it is the length; or,
	## when it walks something no parameter gives or kava can't trace, why.
	## A call of it walks each one through the argument the call passes.
	ParameterWalks : [Parameters(List({ parameter : Str, lengthed : Bool })), Unbounded(Str)]

	## Nothing, or a fault at the first point of a claimed function that
	## breaks a rule.
	claims_held : KavaState.State, KavaBindings.Bindings -> Try({}, Lexer.Fault)
	claims_held = |reader, bindings| {
		# A program with no claim has nothing to judge, and its summaries,
		# over every function it declares, aren't made.
		if reader.cost_claims.is_empty() {
			return Ok({})
		}
		index = KavaCostCheck.index_of(reader)
		flow = KavaCostCheck.flow_of(reader, bindings)
		calls = KavaCostCheck.calls_of(reader, { index, bindings, flow })
		reaches = KavaCostCheck.function_reaches(reader, calls)
		unsummed = {
			reader: reader,
			summaries: KavaCostCheck.summaries(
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
		summed = KavaCostCheck.with_summaries(unsummed, calls)
		# Each unclaimed function's walks (ParameterWalks), read once a
		# program, callees first, so a caller's read finds its callees'.
		var $walked = Dict.empty()
		for declared in KavaCostCheck.callee_first_functions(reader, calls) {
			is_unclaimed = match KavaCostCheck.summary_of(summed, declared.name) {
				Ok(Inferred(_, _)) => True
				_ => False
			}
			if is_unclaimed and !$walked.contains(declared.name) {
				span = { first: declared.first, past: declared.past }
				read_so_far = { ..summed, walked: $walked }
				walks = KavaCostCheck.parameter_walks(read_so_far, { span, name: declared.name })
				$walked = $walked.insert(declared.name, walks)
			}
		}
		judging = { ..summed, walked: $walked }
		KavaCostCheck.shapes_held(judging)?
		for costed in reader.cost_claims {
			match (
				KavaCostCheck.claimed_span(reader, costed),
				KavaCostCheck.claimed_degree(costed.claim),
			) {
				(Ok(span), Ok(degree)) => {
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

	## The tokens of a claimed function's body, between its bytes `open`
	## and `close`, found by a binary search of the tokens, in source order;
	## none for an arrow whose body is an expression.
	claimed_span : KavaState.State, KavaState.Costed -> Try(KavaCostCheck.Span, [Unframed])
	claimed_span = |reader, costed| match costed.body {
		Framed(body) => {
			tokens = reader.tokens
			start_of = |token| token.start
			first_found = KavaCostCheck.first_at(tokens, { key: start_of, target: body.open })
			first = if first_found < tokens.len() {
				first_found
			} else {
				0
			}
			past_found = KavaCostCheck.first_at(tokens, { key: start_of, target: body.close })
			past = if past_found < tokens.len() {
				past_found
			} else {
				first
			}
			Ok({ first: first, past: past })
		}
		Unframed => Err(Unframed)
	}

	# ---- the shapes the check reads --------------------------------------------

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
	shapes_held : KavaCostCheck.Judging -> Try({}, Lexer.Fault)
	shapes_held = |judging| {
		reader = judging.reader
		bindings = judging.bindings
		var $read = Set.empty()
		for costed in reader.cost_claims {
			match KavaCostCheck.claimed_span(reader, costed) {
				Ok(span) => {
					owner = KavaCostCheck.owner_named(judging, { span, name: costed.name })
					if owner.serial != 0 {
						$read = $read.insert(owner.serial)
					}
				}
				Err(Unframed) => {}
			}
			for name in KavaCostCheck.reached_by(judging.reaches, costed.name).to_list() {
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
			Ok(shape) => Err(KavaCostCheck.shape_fault(shape))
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

	## A constant's cost: n^0.
	constant : KavaCostCheck.Degree
	constant = { power: 0, logs: 0 }

	## n, once.
	linear : KavaCostCheck.Degree
	linear = { power: 1, logs: 0 }

	## n^2.
	quadratic : KavaCostCheck.Degree
	quadratic = { power: 2, logs: 0 }

	## log n, a binary search's.
	logarithmic : KavaCostCheck.Degree
	logarithmic = { power: 0, logs: 1 }

	## n log n, a sort's.
	linearithmic : KavaCostCheck.Degree
	linearithmic = { power: 1, logs: 1 }

	## Two costs, one inside the other.
	plus : KavaCostCheck.Degree, KavaCostCheck.Degree -> KavaCostCheck.Degree
	plus = |one, other| { power: one.power + other.power, logs: one.logs + other.logs }

	## Whether one cost grows faster than another: by its power, then its logs.
	is_past : KavaCostCheck.Degree, KavaCostCheck.Degree -> Bool
	is_past = |one, other|
		one.power > other.power or (one.power == other.power and one.logs > other.logs)

	is_free : KavaCostCheck.Degree -> Bool
	is_free = |degree| degree == KavaCostCheck.constant

	## A claim's degree, for a class the check enforces.
	claimed_degree : KavaState.Claim -> Try(KavaCostCheck.Degree, [Drafted])
	claimed_degree = |claim| match claim.over {
		Constant => Ok(KavaCostCheck.constant)
		Over({ class: Logarithmic, .. }) => Ok(KavaCostCheck.logarithmic)
		Over({ class: Linear, .. }) => Ok(KavaCostCheck.linear)
		Over({ class: Linearithmic, .. }) => Ok(KavaCostCheck.linearithmic)
		Over({ class: Quadratic, .. }) => Ok(KavaCostCheck.quadratic)
		Over({ class: Cubic, .. }) => Err(Drafted)
	}

	## The cheapest class the check enforces that holds a degree, or none
	## past quadratic.
	class_holding : KavaCostCheck.Degree -> Try(KavaCostCheck.Degree, [PastQuadratic])
	class_holding = |degree| {
		classes = [
			KavaCostCheck.constant,
			KavaCostCheck.logarithmic,
			KavaCostCheck.linear,
			KavaCostCheck.linearithmic,
			KavaCostCheck.quadratic,
		]
		match classes.find_first(|class| !KavaCostCheck.is_past(degree, class)) {
			Ok(class) => Ok(class)
			Err(_) => Err(PastQuadratic)
		}
	}

	## A class as a fault writes it: `linear(xs.length)`.
	class_text : KavaState.Claim -> Str
	class_text = |claim| match claim.over {
		Constant => "constant"
		Over({ class, size }) => "${KavaCost.sized_word(class)}(${size.text})"
	}

	## A degree as a fault names it.
	degree_word : KavaCostCheck.Degree -> Str
	degree_word = |degree| {
		power = match degree.power {
			0 => "constant"
			1 => "linear"
			2 => "quadratic"
			3 => "cubic"
			_ => "n^${degree.power.to_str()}"
		}
		match (degree.power, degree.logs) {
			(_, 0) => power
			(0, 1) => "logarithmic"
			(1, 1) => "linearithmic"
			(_, 1) => "${power} times log n"
			(_, logs) => "${power} times log^${logs.to_str()} n"
		}
	}

	is_within : KavaCostCheck.Span, U64 -> Bool
	is_within = |span, index| span.first <= index and index < span.past

	# ---- the index -------------------------------------------------------------

	## The reader's lists sorted by token, made once a program.
	index_of : KavaState.State -> KavaCostCheck.Index
	index_of = |reader| {
		var $declared = Set.empty()
		for declared in reader.functions {
			$declared = $declared.insert(declared.name)
		}
		{
			uses: reader.uses.sort_with(
				|one, other| KavaCostCheck.order_of(one.index, other.index),
			),
			sites: reader.sites.sort_with(
				|one, other| KavaCostCheck.order_of(one.index, other.index),
			),
			bodies: reader.loop_bodies.sort_with(
				|one, other| KavaCostCheck.order_of(one.first, other.first),
			),
			loops: reader.loops.sort_with(
				|one, other| KavaCostCheck.order_of(one.first, other.first),
			),
			declared: $declared,
		}
	}

	order_of : U64, U64 -> [Before, Same, After]
	order_of = |one, other|
		if one < other {
			Before
		} else if one > other {
			After
		} else {
			Same
		}

	## The position of the first item whose key is `target` or more, in a
	## list sorted by that key (its length when there is none).
	first_at : List(item), { key : item -> U64, target : U64 } -> U64
	first_at = |items, { key, target }| {
		var $low = 0
		var $high = items.len()
		while $low < $high {
			middle = $low + ($high - $low).div_trunc_by(2)
			item = items.get(middle) ?? crash "KavaCostCheck.first_at: a position inside the list"
			if key(item) < target {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		$low
	}

	## The items of a sorted list whose key is inside a span.
	items_within : List(item), { key : item -> U64, span : KavaCostCheck.Span } -> List(item)
	items_within = |items, { key, span }| {
		first = KavaCostCheck.first_at(items, { key, target: span.first })
		past = KavaCostCheck.first_at(items, { key, target: span.past })
		items.sublist({ start: first, len: past.minus_saturated(first) })
	}

	uses_in : KavaCostCheck.Index, KavaCostCheck.Span -> List(KavaState.Use)
	uses_in = |index, span| KavaCostCheck.items_within(index.uses, { key: |met| met.index, span })

	# ---- the points ------------------------------------------------------------

	## The spans a function's tokens run again and again.
	repeats_in : KavaCostCheck.Judging, KavaCostCheck.Span -> List(KavaCostCheck.Repeat)
	repeats_in = |judging, span| {
		reader = judging.reader
		var $found = []
		for body in KavaCostCheck.items_within(
			judging.index.bodies,
			{ key: |body| body.first, span },
		) {
			if body.past <= span.past {
				trips = KavaCostCheck.loop_trips(judging, body)
				$found = $found.append({
					first: body.first,
					past: body.past,
					trips: trips,
					line: body.line,
					kind: Loop,
				})
			}
		}
		for site in KavaCostCheck.items_within(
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
						trips: KavaCostCheck.walk_degree(reader, site.index),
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
	points : KavaCostCheck.Judging, KavaCostCheck.Span -> List(KavaCostCheck.Point)
	points = |judging, span| {
		reader = judging.reader
		var $found = []
		for body in KavaCostCheck.items_within(
			judging.index.bodies,
			{ key: |body| body.first, span },
		) {
			if body.past <= span.past {
				trips = KavaCostCheck.loop_trips(judging, body)
				if trips != KavaCostCheck.constant {
					$found = $found.append({
						index: KavaCostCheck.keyword_of(judging.index, body),
						degree: trips,
						kind: Trips,
					})
				}
			}
		}
		for site in KavaCostCheck.items_within(
			judging.index.sites,
			{ key: |site| site.index, span },
		) {
			if KavaCostCheck.is_within(span, site.index) {
				is_unknown = match site.kind {
					Called(method) => {
						called = { index: site.index, method }
						KavaCostCheck.is_unknown_receiver(judging, called)
					}
					_ => False
				}
				point = match site.kind {
					Called(method) if is_unknown => {
						(named, _) = KavaCostCheck.receiver_text(
							reader,
							{ index: site.index, method: method },
						)
						Ok({
							index: site.index,
							degree: KavaCostCheck.constant,
							kind: Unpriced({
								text: named,
								line: KavaState.token_at(reader, site.index).line,
								what: Receiver,
							}),
						})
					}
					Called("join") if !KavaCostCheck.is_literal_separator(reader, site.index) => {
						Ok({
							index: site.index,
							degree: KavaCostCheck.constant,
							kind: Unpriced({
								text: "`join` with a separator that isn't a string literal",
								line: KavaState.token_at(reader, site.index).line,
								what: Method,
							}),
						})
					}
					Called(method) if KavaCostCheck.walks_receiver(method) => {
						Ok({
							index: site.index,
							degree: KavaCostCheck.walk_degree(reader, site.index),
							kind: Walked(method),
						})
					}
					Called(method) if KavaCost.is_costed_method(method) => Err(Free)
					Called(method) => {
						(named, _) = KavaCostCheck.receiver_text(
							reader,
							{ index: site.index, method: method },
						)
						Ok({
							index: site.index,
							degree: KavaCostCheck.constant,
							kind: Unpriced({
								text: named,
								line: KavaState.token_at(reader, site.index).line,
								what: Method,
							}),
						})
					}
					Spread => Ok({
						index: site.index,
						degree: KavaCostCheck.linear,
						kind: Spread,
					})
					Grown(name) => KavaCostCheck.grown_point(
						judging,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
					GrownBy(name) => KavaCostCheck.grown_point(
						judging,
						{
							index: site.index,
							name: name,
							span: span,
						},
					)
				}
				match point {
					Ok(found) if KavaCostCheck.is_costly(found) => {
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
			match KavaCostCheck.value_call_at(reader, $at) {
				Ok(text) => {
					$found = $found.append({
						index: $at,
						degree: KavaCostCheck.constant,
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
			match KavaCostCheck.rest_source(reader, $at) {
				Ok(_) => {
					$found = $found.append({
						index: $at,
						degree: KavaCostCheck.linear,
						kind: Spread,
					})
				}
				Err(NotRest) => {}
			}
			$at = $at + 1
		}
		for met in KavaCostCheck.uses_in(judging.index, span) {
			callee = KavaCostCheck.callee_at(judging, met.index)
			is_value = callee == Value
			is_function = callee == Function
			if KavaCostCheck.is_call(reader, met) and is_value {
				before = KavaState.token_at(reader, met.index.minus_saturated(1))
				text = if before.kind == Name("new") {
					"`new ${met.name}(...)`"
				} else {
					"`${met.name}(...)`"
				}
				$found = $found.append({
					index: met.index,
					degree: KavaCostCheck.constant,
					kind: Unpriced({
						text,
						line: KavaState.token_at(reader, met.index).line,
						what: Value,
					}),
				})
			} else if KavaCostCheck.is_value_use(reader, met) and is_function {
				# A declared function handed on as a value (a callback) may be
				# called wherever it goes: it costs as a call of it.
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
			} else if KavaCostCheck.is_call(reader, met) {
				match KavaCostCheck.summary_of(judging, met.name) {
					Ok(summary) => {
						$found = $found.append({
							index: met.index,
							degree: KavaCostCheck.summary_degree(summary),
							kind: Calls(met.name),
						})
					}
					Err(NotDeclared) => match KavaCostCheck.undeclared_point(reader, met) {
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

	## Whether a method the table prices is called on a receiver kava can't
	## trace to an array, a string, a Set or a Map (`is_known_receiver`).
	is_unknown_receiver : KavaCostCheck.Judging, { index : U64, method : Str } -> Bool
	is_unknown_receiver = |judging, { index, method }| {
		is_priced = KavaCost.is_costed_method(method)
		is_priced and !KavaCostCheck.is_known_receiver(judging, index)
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
	is_known_receiver : KavaCostCheck.Judging, U64 -> Bool
	is_known_receiver = |judging, index| {
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		span = KavaCostCheck.receiver_range(reader, index)
		if kind(index.minus_saturated(1)) == Punct("?.") {
			return False
		}
		is_wrapped = KavaState.past_closing(reader, span.first) == span.past
		match kind(span.first) {
			Text(_) => True
			TemplateWhole(_) => True
			Punct("[") => True
			Punct("(") if is_wrapped and span.past == span.first + 3 => KavaCostCheck.is_known_name(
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
				$is_known and KavaCostCheck.is_known_name(judging, span.first)
			}
			_ => False
		}
	}

	## Whether the name at `at` holds an array, a string, a Set or a Map, by
	## `is_known_receiver`'s rule.
	is_known_name : KavaCostCheck.Judging, U64 -> Bool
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
			Bound(variable) => KavaCostCheck.is_known_variable(
				judging,
				{ variable, seen: Set.empty() },
			)
		}
	}

	is_known_variable : KavaCostCheck.Judging,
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
			|value| KavaCostCheck.is_array_like(judging, { given: value, seen: inner }),
		)
	}

	## Whether a value is an array, a string, a Set or a Map, by its shape.
	is_array_like : KavaCostCheck.Judging, { given : Ast.Expression, seen : Set(Str) } -> Bool
	is_array_like = |judging, { given, seen }| match given {
		ArrayLit(_, _) => True
		Text(_) => True
		Template(_, _) => True
		New(
			Name(name, _, _),
			_,
			_,
		) => KavaCost.constructors.contains(name)
		Name(name, _, at) => match KavaBindings.place_at(judging.bindings, { at, name }) {
			Bound(variable) => KavaCostCheck.is_known_variable(judging, { variable, seen })
			Free(_) => True
		}
		Call(
			Member(receiver, method, _),
			_,
			_,
		) if KavaCost.is_costed_method(method) => {
			KavaCostCheck.is_array_like(judging, { given: receiver, seen })
		}
		Call(
			Name(name, _, _),
			_,
			_,
		) => KavaCost.constant_functions.contains(name)
		Index(receiver, _, _) => KavaCostCheck.is_array_like(judging, { given: receiver, seen })
		Conditional(_, yes, no) => {
			is_yes = KavaCostCheck.is_array_like(judging, { given: yes, seen })
			is_yes and KavaCostCheck.is_array_like(judging, { given: no, seen })
		}
		Logical(_, left_side, right_side) => {
			is_left = KavaCostCheck.is_array_like(judging, { given: left_side, seen })
			is_left and KavaCostCheck.is_array_like(judging, { given: right_side, seen })
		}
		_ => False
	}

	## A string grown by name: a point unless the function declares it owned
	## (`own let s`), whose append is O(1) amortized, or the name holds a
	## number (the flow's `numeric`), whose `+=` or `n = n + 1` adds.
	grown_point : KavaCostCheck.Judging,
	{
		index : U64,
		name : Str,
		span : KavaCostCheck.Span,
	} -> Try(KavaCostCheck.Point, [Free])
	grown_point = |judging, grown| {
		reader = judging.reader
		is_owned = reader.owned_declared.any(
			|declared| {
				spelled = KavaState.one_line(
					reader,
					{ first: declared.index, past: declared.index + 1 },
				)
				KavaCostCheck.is_within(grown.span, declared.index) and spelled == grown.name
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
				degree: KavaCostCheck.linear,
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
		head_open = KavaCostCheck.opening_of(reader, at.minus_saturated(1))
		is_head = match kind(head_open.minus_saturated(1)) {
			Name(word) => ["if", "while", "for", "switch", "catch", "function"].contains(word)
			_ => False
		}
		if before == Punct(")") and is_head {
			return Err(NotValueCall)
		}
		callee = KavaCostCheck.receiver_range(reader, at + 1)
		Ok("`${KavaState.one_line(reader, callee)}(...)`")
	}

	## Whether a name met is read as a value, handed on rather than called
	## (`xs.forEach(helper)`, `const f = helper`), in ordinary code.
	is_value_use : KavaState.State, KavaState.Use -> Bool
	is_value_use = |reader, met| {
		before = KavaState.token_at(reader, met.index.minus_saturated(1)).kind
		is_member = [
			Punct("."),
			Punct("?."),
			Name("function"),
		].contains(before)
		after = KavaState.token_at(reader, met.index + 1).kind
		met.code == Ordinary and met.role == Read and after != Punct("(") and !is_member
	}

	## Whether a `join` at `at` (its name, or its `(`) has no separator or a
	## string literal one: any other separator is repeated between every
	## item, so its length multiplies the walk.
	is_literal_separator : KavaState.State, U64 -> Bool
	is_literal_separator = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		open = if kind(at) == Punct("(") {
			at
		} else {
			at + 1
		}
		is_text = match kind(open + 1) {
			Text(_) => kind(open + 2) == Punct(")")
			_ => False
		}
		kind(open) == Punct("(") and (kind(open + 1) == Punct(")") or is_text)
	}

	## Whether a name met is a call of it, `f(...)`, in ordinary code.
	is_call : KavaState.State, KavaState.Use -> Bool
	is_call = |reader, met| {
		before = KavaState.token_at(reader, met.index.minus_saturated(1)).kind
		is_member = before == Punct(".") or before == Punct("?.")
		after = KavaState.token_at(reader, met.index + 1).kind
		met.code == Ordinary and met.role == Read and after == Punct("(") and !is_member
	}

	## The point at a call of a name the program doesn't declare: none for
	## kava's conversions and a `new Set()` or `new Map()` with no arguments,
	## linear for one that copies its argument (`new Set(xs)`), and unpriced
	## for any other, a builtin the cost table doesn't name or a function
	## value's call (`f(x)`), whose cost the check can't see.
	undeclared_point : KavaState.State, KavaState.Use -> Try(KavaCostCheck.Point, [Free])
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
					degree: KavaCostCheck.linear,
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
				degree: KavaCostCheck.constant,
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
	is_costly : KavaCostCheck.Point -> Bool
	is_costly = |point| {
		is_dear = point.degree != KavaCostCheck.constant
		is_dear or KavaCostCheck.is_unpriced(point.kind)
	}

	is_unpriced : KavaCostCheck.PointKind -> Bool
	is_unpriced = |kind| match kind {
		Unpriced(_) => True
		_ => False
	}

	## The degree of a callback builtin's or a walking builtin's call at
	## `index`: none on a receiver of a constant size, else linear, and a
	## `sort`'s linearithmic.
	walk_degree : KavaState.State, U64 -> KavaCostCheck.Degree
	walk_degree = |reader, index|
		if KavaCostCheck.is_constant_size(
			reader,
			index,
		) and KavaCostCheck.has_constant_arguments(reader, index) {
			KavaCostCheck.constant
		} else if KavaState.token_at(reader, index).kind == Name("sort") {
			KavaCostCheck.linearithmic
		} else {
			KavaCostCheck.linear
		}

	## Whether a builtin that walks its arguments too (`concat`) is given
	## only strings and arrays written out in place; any other is.
	has_constant_arguments : KavaState.State, U64 -> Bool
	has_constant_arguments = |reader, index| match KavaState.token_at(reader, index).kind {
		Name(method) if KavaCostCheck.walks_arguments(method) => KavaCostCheck.arguments_at(
			reader,
			index + 1,
		).is_empty()
		_ => True
	}

	## The token a loop starts at: the innermost loop whose span holds its
	## body, the nearest one starting before it (the loops by their start).
	keyword_of : KavaCostCheck.Index, KavaState.LoopBody -> U64
	keyword_of = |index, body| {
		var $at = KavaCostCheck.first_at(
			index.loops,
			{ key: |loop| loop.first, target: body.first },
		)
		while $at > 0 {
			$at = $at - 1
			loop = index.loops.get($at) ?? crash "KavaCostCheck.keyword_of: a loop inside the list"
			if loop.past >= body.past {
				return loop.first
			}
		}
		body.first.minus_saturated(1)
	}

	## How often a loop runs, as a degree: a counted number of times
	## (`has_counted_trips`), log n times when its counter doubles
	## (`has_doubling_trips`) or halves a gap as a binary search does
	## (`has_halving_trips`), else n times.
	loop_trips : KavaCostCheck.Judging, KavaState.LoopBody -> KavaCostCheck.Degree
	loop_trips = |judging, body|
		if KavaCostCheck.has_counted_trips(judging, body) {
			KavaCostCheck.constant
		} else if KavaCostCheck.has_doubling_trips(judging, body) {
			KavaCostCheck.logarithmic
		} else if KavaCostCheck.has_halving_trips(judging, body) {
			KavaCostCheck.logarithmic
		} else {
			KavaCostCheck.linear
		}

	## Whether a loop's counter doubles each trip from a whole number of at
	## least 1 up to a bound, so it runs log n times: `for (let w = 1; w < n;
	## w = w * 2)` (or `w *= 2`, a type on `w`), `w` written nowhere in its
	## body. A bottom-up merge sort's passes are such a loop (the campfire's
	## painter_sort, canvas/campfire/campfire.kava).
	has_doubling_trips : KavaCostCheck.Judging, KavaState.LoopBody -> Bool
	has_doubling_trips = |judging, body| {
		reader = judging.reader
		keyword = KavaCostCheck.keyword_of(judging.index, body)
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
				Number(start),
				Punct(";"),
			) => start >= 1
			_ => False
		}
		bounded = kind(at + 3) == Name(counter) and KavaCostCheck.is_bound(kind(at + 4))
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
		doubles and !KavaCostCheck.uses_in(judging.index, body_span).any(is_written)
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
	has_halving_trips : KavaCostCheck.Judging, KavaState.LoopBody -> Bool
	has_halving_trips = |judging, body| {
		reader = judging.reader
		keyword = KavaCostCheck.keyword_of(judging.index, body)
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
		is_low_integer = KavaCostCheck.is_integer_let(judging, keyword + 2)
		is_high_integer = KavaCostCheck.is_integer_let(judging, keyword + 4)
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
		writes = KavaCostCheck.uses_in(judging.index, body_span).keep_if(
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

	## Whether the variable a name at a token stands for is declared `let
	## name: i32` (or `i64`): an integer, whatever it is set to. Its
	## declaration is found by its binding, the first place the variable is
	## written, wherever the name is.
	is_integer_let : KavaCostCheck.Judging, U64 -> Bool
	is_integer_let = |judging, named| {
		kind = |at| KavaState.token_at(judging.reader, at).kind
		declared = match KavaCostCheck.declaration_of(judging, named) {
			Ok(found) => found
			Err(Undeclared) => return False
		}
		is_let = declared > 0 and kind(declared - 1) == Name("let")
		is_typed = kind(declared + 1) == Punct(":")
		is_integer = kind(declared + 2) == Name("i32") or kind(declared + 2) == Name("i64")
		is_let and is_typed and is_integer
	}

	## The token that declares the variable a name at a token stands for:
	## the first place its binding is written, wherever the name is.
	declaration_of : KavaCostCheck.Judging, U64 -> Try(U64, [Undeclared])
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
		Ok(KavaCostCheck.first_at(reader.tokens, { key: position, target: position($first) }))
	}

	## A typed `let name: T = value;`'s value, by its name's token there.
	typed_value : KavaState.State, U64 -> Try(KavaCostCheck.Span, [Untyped])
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

	## Whether a loop runs a counted number of times, whatever n is: `for
	## (let i = 0; i < 3; i++)` (or `let i: i64 = 0`, `<=`, `++i`, `i += 1`), its bound a literal
	## and `i` written nowhere in its body; or `for (const x of e)` over a
	## string or an array written out in place.
	has_counted_trips : KavaCostCheck.Judging, KavaState.LoopBody -> Bool
	has_counted_trips = |judging, body| {
		reader = judging.reader
		keyword = KavaCostCheck.keyword_of(judging.index, body)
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
			# A type after the counter, `i: i64`, is two tokens, as the type
			# rules want of a counter that indexes an array.
			at = if kind(4) == Punct(":") {
				6
			} else {
				4
			}
			bounded = kind(at + 3) == Name(counter) and KavaCostCheck.is_bound(kind(at + 4))
			started = kind(at) == Punct("=") and is_number(at + 1) and kind(at + 2) == Punct(";")
			steps = kind(at + 6) == Punct(";") and KavaCostCheck.is_step(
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
			is_fixed = !KavaCostCheck.uses_in(judging.index, body_span).any(is_written)
			counter != "" and started and bounded and is_number(at + 5) and steps and is_fixed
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
		ReceiverSorted => True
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
	summaries : KavaState.State,
	{
		index : KavaCostCheck.Index,
		calls : Dict(Str, List(Str)),
		reaches : Dict(Str, Set(Str)),
		bindings : KavaBindings.Bindings,
		flow : KavaCostCheck.ProgramFlow,
	} -> Dict(Str, KavaCostCheck.Summary)
	summaries = |reader, found| {
		# A name's first summary is its summary.
		var $known = Dict.empty()
		for costed in reader.cost_claims {
			if costed.name != "" and !$known.contains(costed.name) {
				$known = $known.insert(costed.name, Claimed(costed.claim))
			}
		}
		for declared in reader.functions {
			reached = KavaCostCheck.reached_by(found.reaches, declared.name)
			if !$known.contains(declared.name) and reached.contains(declared.name) {
				$known = $known.insert(declared.name, Recursive(declared.name))
			}
		}
		# Each function is summed after its callees: a function in a cycle
		# was summed above, and every other one's callees come before it.
		for declared in KavaCostCheck.callee_first_functions(reader, found.calls) {
			if !$known.contains(declared.name) {
				judging = {
					reader: reader,
					summaries: $known,
					reaches: found.reaches,
					index: found.index,
					bindings: found.bindings,
					flow: found.flow,
					walked: Dict.empty(),
				}
				summary = KavaCostCheck.inferred_summary(
					judging,
					{ first: declared.first, past: declared.past },
				)
				$known = $known.insert(declared.name, summary)
			}
		}
		$known
	}

	## The declared functions, each after the functions it calls (but in a
	## cycle): the order a walk over the calls from each one finishes them.
	callee_first_functions : KavaState.State,
	Dict(
		Str,
		List(Str),
	) -> List(KavaCostCheck.FunctionSpan)
	callee_first_functions = |reader, calls| {
		var $by_name = Dict.empty()
		for declared in reader.functions {
			if !$by_name.contains(declared.name) {
				$by_name = $by_name.insert(
					declared.name,
					{
						name: declared.name,
						first: declared.first,
						past: declared.past,
					},
				)
			}
		}
		by_name = $by_name
		var $seen = Set.empty()
		var $order = []
		for declared in reader.functions {
			var $waiting = [{ name: declared.name, is_finished: False }]
			while !$waiting.is_empty() {
				next = $waiting.last() ?? crash "KavaCostCheck.callee_first_functions: one waiting"
				$waiting = $waiting.drop_last(1)
				if next.is_finished {
					match by_name.get(next.name) {
						Ok(finished) => {
							$order = $order.append(finished)
						}
						Err(_) => {}
					}
				} else if !$seen.contains(next.name) {
					$seen = $seen.insert(next.name)
					$waiting = $waiting.append({ name: next.name, is_finished: True })
					for callee in calls.get(next.name) ?? [] {
						if !$seen.contains(callee) {
							$waiting = $waiting.append({ name: callee, is_finished: False })
						}
					}
				}
			}
		}
		$order
	}

	## The names of the declared functions a body calls.
	callees_of : KavaState.State,
	{
		index : KavaCostCheck.Index,
		bindings : KavaBindings.Bindings,
		flow : KavaCostCheck.ProgramFlow,
		declared : KavaCostCheck.FunctionSpan,
	} -> List(Str)
	callees_of = |reader, { index, bindings, flow, declared }| {
		span = { first: declared.first, past: declared.past }
		var $names = []
		var $met = Set.empty()
		for met in KavaCostCheck.uses_in(index, span) {
			is_called = KavaCostCheck.is_call(reader, met)
			is_reached = is_called or KavaCostCheck.is_value_use(reader, met)
			is_named = is_reached and index.declared.contains(met.name)
			key = KavaCostCheck.name_key(reader, { bindings, at: met.index })
			is_callee = is_named and flow.functions.contains(key)
			if is_callee and !$met.contains(met.name) {
				$names = $names.append(met.name)
				$met = $met.insert(met.name)
			}
		}
		$names
	}

	## Each declared function's callees, found once a program.
	calls_of : KavaState.State,
	{
		index : KavaCostCheck.Index,
		bindings : KavaBindings.Bindings,
		flow : KavaCostCheck.ProgramFlow,
	} -> Dict(Str, List(Str))
	calls_of = |reader, { index, bindings, flow }| {
		var $callees = Dict.empty()
		for declared in reader.functions {
			$callees = $callees.insert(
				declared.name,
				KavaCostCheck.callees_of(reader, { index, bindings, flow, declared }),
			)
		}
		$callees
	}

	## Each declared function and every function its calls reach.
	## Made once a program, by a walk from each function over the calls, each
	## function's callees found once.
	function_reaches : KavaState.State, Dict(Str, List(Str)) -> Dict(Str, Set(Str))
	function_reaches = |reader, calls| {
		var $reaches = Dict.empty()
		for declared in reader.functions {
			var $seen = Set.empty()
			var $waiting = calls.get(declared.name) ?? []
			while !$waiting.is_empty() {
				next = $waiting.last() ?? crash "KavaCostCheck.function_reaches: a waiting callee"
				$waiting = $waiting.drop_last(1)
				if !$seen.contains(next) {
					$seen = $seen.insert(next)
					$waiting = $waiting.concat(calls.get(next) ?? [])
				}
			}
			$reaches = $reaches.insert(declared.name, $seen)
		}
		$reaches
	}

	reached_by : Dict(Str, Set(Str)), Str -> Set(Str)
	reached_by = |reaches, name| reaches.get(name) ?? Set.empty()

	## A function's cost inferred from its body: its dearest point, and that
	## point described; or none, when it calls one with none.
	inferred_summary : KavaCostCheck.Judging, KavaCostCheck.Span -> KavaCostCheck.Summary
	inferred_summary = |judging, span| {
		repeats = KavaCostCheck.repeats_in(judging, span)
		var $degree = KavaCostCheck.constant
		var $why = ""
		for point in KavaCostCheck.points(judging, span) {
			match point.kind {
				Calls(name) => match KavaCostCheck.summary_of(judging, name) {
					Ok(Recursive(reached)) => {
						return Recursive(reached)
					}
					Ok(Unknown(unpriced)) => {
						return Unknown(unpriced)
					}
					_ => {}
				}
				Unpriced(unpriced) => {
					return Unknown(unpriced)
				}
				_ => {}
			}
			var $trips = KavaCostCheck.constant
			for repeat in repeats {
				if KavaCostCheck.is_within(
					{ first: repeat.first, past: repeat.past },
					point.index,
				) {
					$trips = KavaCostCheck.plus($trips, repeat.trips)
				}
			}
			cost = KavaCostCheck.plus($trips, point.degree)
			if KavaCostCheck.is_past(cost, $degree) {
				$degree = cost
				$why = KavaCostCheck.point_text(judging, point)
			}
		}
		Inferred($degree, $why)
	}

	summary_of : KavaCostCheck.Judging, Str -> Try(KavaCostCheck.Summary, [NotDeclared])
	summary_of = |judging, name| match judging.summaries.get(name) {
		Ok(summary) => Ok(summary)
		Err(_) => Err(NotDeclared)
	}

	summary_degree : KavaCostCheck.Summary -> KavaCostCheck.Degree
	summary_degree = |summary| match summary {
		# A drafted class (`cubic`) is taken as n^3, the power that bounds it.
		Claimed(claim) => match KavaCostCheck.claimed_degree(claim) {
			Ok(degree) => degree
			Err(Drafted) => { power: 3, logs: 0 }
		}
		Inferred(degree, _) => degree
		Recursive(_) => KavaCostCheck.constant
		Unknown(_) => KavaCostCheck.constant
	}

	# ---- the judgment ----------------------------------------------------------

	## Nothing, or a fault at the first point of a claimed body that breaks
	## a rule.
	body_held : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		degree : KavaCostCheck.Degree,
		costed : KavaState.Costed,
	} -> Try({}, Lexer.Fault)
	body_held = |judging, judged| {
		reader = judging.reader
		repeats = KavaCostCheck.repeats_in(judging, judged.span)
		reaches = judging.reaches
		owner = KavaCostCheck.owner_named(judging, { span: judged.span, name: judged.costed.name })
		KavaCostCheck.claim_held(judging, { costed: judged.costed, owner })?
		KavaCostCheck.length_held(judging, { span: judged.span, own: judged.costed.name })?
		found_points = KavaCostCheck.points(judging, judged.span)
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
						why: "cost: ${KavaCostCheck.unpriced_text(unpriced, none)}",
						line: here.line,
						column: here.column,
					})
				}
				_ => {}
			}
		}
		# The dearest point's cost, the class the body is proved to run in.
		var $proved = KavaCostCheck.constant
		for point in found_points {
			enclosing_loops = repeats
				.keep_if(|repeat| !KavaCostCheck.is_free(repeat.trips))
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
			trips = KavaCostCheck.trips_of(enclosing_loops)
			is_looped = !KavaCostCheck.is_free(trips)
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
						Ok(Unknown(unpriced)) => {
							line = KavaState.token_at(reader, point.index).line.to_str()
							return faulted(
								KavaCostCheck.unpriced_text(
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
							loops = KavaCostCheck.loops_text(enclosing_loops)
							called = "${loops} and calls `${name}` at line ${line}"
							unclaimed = "which has no cost claim and isn't constant (${why})"
							return faulted("${called}, ${unclaimed}: give `${name}` a cost claim")
						}
						Ok(Inferred(_, _)) if !is_self => {
							match KavaCostCheck.callee_items(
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
								KavaCostCheck.recursive_text(judging, { point: point, name: own }),
							)
						}
						_ => {}
					}
				}
				Unpriced(unpriced) => {
					return faulted(
						KavaCostCheck.unpriced_text(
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
			cost = KavaCostCheck.plus(trips, point.degree)
			is_past_claim = KavaCostCheck.is_past(cost, judged.degree)
			# A `while` that runs past the claim (a search that looks like a
			# binary search's but steps by one) is refused as a cliff first,
			# naming its class; any other `while` as a form kava can't judge.
			is_while = KavaState.token_at(reader, point.index).kind == Name("while")
			is_while_cliff = point.kind == Trips and is_while and is_past_claim
			if !is_while_cliff {
				match KavaCostCheck.unnamed_size(judging, { point, costed: judged.costed, owner }) {
					Ok(why) => return faulted(why)
					Err(Named) => {}
				}
			}
			if is_past_claim {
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
			if KavaCostCheck.is_past(cost, $proved) {
				$proved = cost
			}
		}
		# A claim is exact: one looser than the cheapest class that holds the
		# proved cost is refused at the claim, naming that class. `constant`
		# is looser than no class.
		tight = KavaCostCheck.class_holding($proved) ?? judged.degree
		claim = judged.costed.claim
		match claim.over {
			Over({ size, .. }) if KavaCostCheck.is_past(judged.degree, tight) => {
				named = if judged.costed.name == "" {
					"the function"
				} else {
					"`${judged.costed.name}`"
				}
				declared = KavaCostCheck.class_text(claim)
				word = KavaCostCheck.degree_word(tight)
				(proved, fix) = if tight == KavaCostCheck.constant {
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
	claim_held : KavaCostCheck.Judging,
	{
		costed : KavaState.Costed,
		owner : KavaCostCheck.Owner,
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
		conjuncts = KavaCostCheck.own_conjuncts(judging.reader, owner)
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
				cost = KavaCostCheck.degree_word(KavaCostCheck.walk_degree(reader, point.index))
				"${named} at line ${line} costs ${cost}(${walked})"
			}
			Spread => "a spread `...` at line ${line} costs linear(its value's length)"
			Grown(name) => "the string `${name}` grown at line ${line} costs linear(${name}.length)"
			Trips => "the loop at line ${line} runs n times"
			Built(name) => "`new ${name}(...)` at line ${line} costs linear(its argument's length)"
			Unpriced(unpriced) => "${unpriced.text} at line ${line} has no cost in kava's table"
			Calls(name) => {
				cost = match KavaCostCheck.summary_of(judging, name) {
					Ok(Claimed(claim)) => KavaCostCheck.class_text(claim)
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

	## A function in the bindings, the one named `name` whose body is
	## `span`: the function whose tree place is the last one before its body,
	## of its name. One the tree doesn't hold has no scope (`serial` 0), so
	## nothing is its local and no parameter of it bounds a size. A claimed
	## function is found so, and so is an unclaimed one a claim reaches.
	owner_named : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		name : Str,
	} -> KavaCostCheck.Owner
	owner_named = |judging, judged| {
		opened = KavaState.token_at(judging.reader, judged.span.first)
		is_earlier = |one, other| {
			is_same_line = one.line == other.line
			one.line < other.line or (is_same_line and one.column < other.column)
		}
		is_before = |at| is_earlier(at, { line: opened.line, column: opened.column })
		var $found = Err(NoScope)
		for scope in judging.flow.scopes.get(judged.name) ?? [] {
			is_later = match $found {
				Ok(best) => is_earlier(best.at, scope.at)
				Err(NoScope) => True
			}
			if scope.name == judged.name and is_before(scope.at) and is_later {
				$found = Ok(scope)
			}
		}
		match $found {
			Ok(scope) => {
				serial: scope.serial,
				parameters: scope.parameters,
				at: Ok(scope.at),
				span: judged.span,
			}
			Err(NoScope) => {
				serial: 0,
				parameters: [],
				at: Err(NoScope),
				span: judged.span,
			}
		}
	}

	## The fault at a loop or a walk over a size the claim doesn't name: a
	## claim's n is its own size, and `for (const y of ys)` under
	## `linear(xs.length)` runs `ys.length` times, which nothing bounds by it.
	## The walked expression (a `for ... of`'s, a loop's bound in `i < e`, a
	## walking builtin's receiver) is read by `size_roots`, and each root's
	## lineage by `reached_arrays`; one kava can't read is refused, never
	## passed. A loop of no such shape (`while`) isn't judged here.
	unnamed_size : KavaCostCheck.Judging,
	{
		point : KavaCostCheck.Point,
		costed : KavaState.Costed,
		owner : KavaCostCheck.Owner,
	} -> Try(Str, [Named])
	unnamed_size = |judging, found| {
		reader = judging.reader
		point = found.point
		size = match found.costed.claim.over {
			Over({ size: claimed, .. }) => claimed
			Constant => return Err(Named)
		}
		sized = size.text
		if KavaCostCheck.is_free(point.degree) {
			return Err(Named)
		}
		line = KavaState.token_at(reader, point.index).line.to_str()
		# A walk of a claimed difference itself: it needs no root named, and
		# its family is still held to growth and escape below.
		var $spanned = False
		(walks, said) = match point.kind {
			Trips => match KavaCostCheck.loop_walks(
				judging,
				{ keyword: point.index, owner: found.owner },
			) {
				Ok(walked) => {
					# A loop from `b` up to `a` walks `a - b`, which a term of the claim names.
					$spanned = match (walked.walks, walked.floors) {
						([ceiling], [floor]) => KavaCostCheck.is_claimed_difference(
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
				(named, _) = KavaCostCheck.receiver_text(
					reader,
					{ index: point.index, method: method },
				)
				receiver = if KavaCostCheck.is_constant_size(reader, point.index) {
					[]
				} else {
					[{ range: KavaCostCheck.receiver_range(reader, point.index), is_array: True }]
				}
				arguments = if KavaCostCheck.walks_arguments(method) {
					KavaCostCheck.arguments_at(reader, point.index + 1)
				} else {
					[]
				}
				# `xs.slice(b, a)` copies `a - b` items, which a term of the claim names.
				$spanned = match KavaCostCheck.arguments_at(reader, point.index + 1) {
					[smaller, larger] if method == "slice" => KavaCostCheck.is_claimed_difference(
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
				KavaCostCheck.arguments_at(reader, point.index + 1),
				"`new ${name}(...)` at line ${line}",
			)
			Spread => {
				# What a `...` walks: a rest's source (`ys` in `const [a,
				# ...rest] = ys`), or the spread's own operand.
				spread = "the spread `...` at line ${line}"
				operand = match KavaCostCheck.rest_source(reader, point.index) {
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
						roots = match KavaCostCheck.size_roots(reader, span) {
							Ok(traced_roots) => traced_roots
							Err(Unresolved) => return refused
						}
						for root in roots {
							here = KavaState.token_at(reader, root.at)
							place = KavaBindings.place_at(
								judging.bindings,
								{ at: { line: here.line, column: here.column }, name: root.name },
							)
							match KavaCostCheck.reached_arrays(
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
					Err(NotRest) => KavaCostCheck.value_from(reader, point.index + 1)
				}
				([{ range: operand, is_array: True }], spread)
			}
			Calls(callee) => {
				return KavaCostCheck.callee_unnamed(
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
			text = KavaState.one_line(reader, KavaCostCheck.inside_parens(reader, range))
			walked = if is_array and KavaCostSize.is_word(text) {
				"`${text}.length`"
			} else if is_array {
				"the length of `${text}`"
			} else {
				"`${text}`"
			}
			looked = KavaCostCheck.loose_size(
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
						KavaCostCheck.overgrown_text({
							walks: "${said} walks ${walked}",
							fault,
							sized,
						}),
					)
				}
				Ok(loose) => {
					held = loose.held
					claimed = KavaCostCheck.claimed_degree(found.costed.claim) ?? point.degree
					word = KavaCostCheck.degree_word(claimed)
					term = KavaCostCheck.size_term(held.name, loose.lengthed)
					through = if held.name == loose.root {
						""
					} else {
						holds = ", and `${loose.root}` holds `${held.name}`"
						bracket = { before: " (line ", after: ")" }
						"${holds}${KavaCostCheck.source_line(held.line, bracket)}"
					}
					is_root = KavaCostSize.summed_roots(size).contains(held.name)
					unnamed = if is_root {
						"which the claim's size `${sized}` names, but not as a parameter"
					} else {
						"which the claim's size `${sized}` doesn't name"
					}
					unbounded = "${said} walks ${walked}${through}, ${unnamed}"
					claim_fix = "claim `cost ${word}(${sized} + ${term})`"
					parameters = KavaCostCheck.parameters_of(reader, found.costed.name)
					fix = if held.is_inner_parameter {
						KavaCostCheck.inner_parameter_fix(held.name)
					} else if is_root {
						KavaCostCheck.unparameterized_fix(held.name)
					} else {
						"${claim_fix}${KavaCostCheck.required_fix(term, { size, parameters })}"
					}
					return Ok("${unbounded}, so nothing bounds it by n: ${fix}")
				}
			}
		}
		# A loop whose walk traces to the claim may still grow it as it runs;
		# a binary search's gap is two integers, which no growth widens.
		is_for = KavaState.token_at(reader, point.index).kind == Name("for")
		if point.kind == Trips and is_for {
			growth = KavaCostCheck.unchanged_in_body(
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
						match KavaCostCheck.size_roots(reader, walk.range) {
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
	callee_items : KavaCostCheck.Judging,
	{
		name : Str,
		costed : KavaState.Costed,
	} -> Try({}, [Walks(Str)])
	callee_items = |judging, { name, costed }| {
		claimed = match costed.claim.over {
			Over({ size, .. }) => "the claim `${size.text}`"
			Constant => "the claim"
		}
		reached = KavaCostCheck.reached_by(judging.reaches, name).to_list()
		for callee in [name].concat(reached) {
			is_unclaimed = match KavaCostCheck.summary_of(judging, callee) {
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
				match KavaCostCheck.items_walked(judging, { span, name: callee }) {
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
	items_walked : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		name : Str,
	} -> Try({}, [Walks(Str)])
	items_walked = |judging, { span, name }| {
		reader = judging.reader
		owner = KavaCostCheck.owner_named(judging, { span, name })
		for point in KavaCostCheck.points(judging, span) {
			line = KavaState.token_at(reader, point.index).line.to_str()
			for walk in KavaCostCheck.point_walks(judging, { point, owner }) {
				roots = KavaCostCheck.size_roots(reader, walk.range) ?? []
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
					match KavaCostCheck.reached_arrays(judging.bindings, asked) {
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
	parameter_walks : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		name : Str,
	} -> KavaCostCheck.ParameterWalks
	parameter_walks = |judging, { span, name }| {
		reader = judging.reader
		owner = KavaCostCheck.owner_named(judging, { span, name })
		var $found = []
		for point in KavaCostCheck.points(judging, span) {
			line = KavaState.token_at(reader, point.index).line.to_str()
			at_line = "`${name}` at line ${line}"
			walks = match point.kind {
				Calls(callee) => match KavaCostCheck.call_walks(judging, { point, callee }) {
					Ok(passed) => passed
					Err(Unbounded(why)) => return Unbounded("${at_line} calls `${callee}`, ${why}")
				}
				Trips => match KavaCostCheck.loop_walks(judging, { keyword: point.index, owner }) {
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
				_ => KavaCostCheck.point_walks(judging, { point, owner })
			}
			for walk in walks {
				match KavaCostCheck.parameters_reached(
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
	parameters_reached : KavaCostCheck.Judging,
	{
		range : KavaCostCheck.Span,
		lengthed : Bool,
		each : Bool,
		owner : KavaCostCheck.Owner,
	} -> Try(List({ parameter : Str, lengthed : Bool }), [Unbounded(Str)])
	parameters_reached = |judging, { range, lengthed, each, owner }| {
		reader = judging.reader
		text = KavaState.one_line(reader, range)
		roots = match KavaCostCheck.size_roots(reader, range) {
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
			match KavaCostCheck.reached_arrays(judging.bindings, asked) {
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
	call_walks : KavaCostCheck.Judging,
	{ point : KavaCostCheck.Point, callee : Str } -> Try(
		List(
			{
				range : KavaCostCheck.Span,
				is_array : Bool,
				each : Bool,
			},
		),
		[Unbounded(Str)],
	)
	call_walks = |judging, { point, callee }| {
		reader = judging.reader
		walked = KavaCostCheck.walked_parameters(judging, callee)?
		if walked.is_empty() {
			return Ok([])
		}
		if KavaState.token_at(reader, point.index + 1).kind != Punct("(") {
			unread = "so kava can't read what its parameters are given"
			return Err(Unbounded("handed on as a value, ${unread}"))
		}
		var $walks = []
		for passed in KavaCostCheck.passed_arguments(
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
		passed : List({ parameter : Str, argument : KavaCostCheck.Span }),
		past : U64,
	}
	passed_arguments = |reader, { index, callee }| {
		opened = index + 1
		closed = KavaState.past_closing(reader, opened)
		arguments = KavaCostCheck.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		passed = List.map2(
			KavaCostCheck.parameters_of(reader, callee),
			arguments,
			|parameter, piece| { parameter, argument: KavaCostCheck.bare(reader, piece) },
		)
		{ passed, past: closed }
	}

	## The parameters a function walks: a claimed one's claim's roots, an
	## unclaimed one's ParameterWalks; none for another (recursive, unknown
	## or not declared, each refused elsewhere).
	walked_parameters : KavaCostCheck.Judging,
	Str -> Try(
		List({ parameter : Str, lengthed : Bool }),
		[Unbounded(Str)],
	)
	walked_parameters = |judging, callee| match KavaCostCheck.summary_of(judging, callee) {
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
	point_walks : KavaCostCheck.Judging,
	{
		point : KavaCostCheck.Point,
		owner : KavaCostCheck.Owner,
	} -> List(
		{
			range : KavaCostCheck.Span,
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
			Trips => match KavaCostCheck.loop_walks(judging, { keyword: point.index, owner }) {
				Ok(walked) => whole(walked.walks)
				Err(_) => []
			}
			Walked(method) => {
				receiver = if KavaCostCheck.is_constant_size(reader, point.index) {
					[]
				} else {
					[
						{
							range: KavaCostCheck.receiver_range(reader, point.index),
							is_array: True,
							each: False,
						},
					]
				}
				arguments = if KavaCostCheck.walks_arguments(method) {
					whole(KavaCostCheck.arguments_at(reader, point.index + 1))
				} else {
					[]
				}
				receiver.concat(arguments)
			}
			Built(_) => whole(KavaCostCheck.arguments_at(reader, point.index + 1))
			Spread => match KavaCostCheck.rest_source(reader, point.index) {
				Ok({ span, each }) => [{ range: span, is_array: True, each }]
				Err(NotRest) => {
					operand = KavaCostCheck.value_from(reader, point.index + 1)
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

	## A call's arguments, the call's `(` at `opened`, each a walked array
	## but one of a constant size (`is_constant_piece`).
	arguments_at : KavaState.State, U64 -> List({ range : KavaCostCheck.Span, is_array : Bool })
	arguments_at = |reader, opened| {
		if KavaState.token_at(reader, opened).kind != Punct("(") {
			return []
		}
		closed = KavaState.past_closing(reader, opened)
		pieces = KavaCostCheck.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		pieces
			.drop_if(|piece| KavaCostCheck.is_constant_piece(reader, piece))
			.map(|piece| { range: piece, is_array: True })
	}

	## Whether a piece is a string or an array written out in place.
	is_constant_piece : KavaState.State, KavaCostCheck.Span -> Bool
	is_constant_piece = |reader, piece| {
		last = piece.past.minus_saturated(1)
		match KavaState.token_at(reader, piece.first).kind {
			Text(_) => piece.past == piece.first + 1
			TemplateWhole(_) => piece.past == piece.first + 1
			Punct("[") => {
				is_closed = KavaState.token_at(reader, last).kind == Punct("]")
				is_closed and KavaCostCheck.opening_of(
					reader,
					last,
				) == piece.first and KavaCostCheck.is_array_literal(reader, last)
			}
			_ => False
		}
	}

	## Whether the cost table charges a method its arguments' lengths too.
	walks_arguments : Str -> Bool
	walks_arguments = |method| KavaCost.builtins.any(
		|builtin| builtin.method == method and builtin.measure == ReceiverAndArgumentLengths,
	)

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
	loop_walks : KavaCostCheck.Judging,
	{ keyword : U64, owner : KavaCostCheck.Owner } -> Try(
		{
			walks : List({ range : KavaCostCheck.Span, is_array : Bool }),
			floors : List(KavaCostCheck.Span),
		},
		[
			Unsized,
			Unjudged,
			Unstepped(Str),
			Unfloored(KavaCostCheck.Unfloored),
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
					is_its = KavaCostCheck.keyword_of(judging.index, body) == keyword
					is_its and KavaCostCheck.has_halving_trips(judging, body)
				},
			)
			if !is_halving {
				return Err(Unjudged)
			}
			# Its gap runs from `lo`'s first value up to `hi`'s, read as a
			# counting loop's floor and ceiling are.
			initial = |named| {
				match KavaCostCheck.declaration_of(judging, named) {
					Ok(declared) => KavaCostCheck.typed_value(reader, declared)
					Err(Undeclared) => Err(Untyped)
				}
			}
			(floor, ceiling) = match (initial(keyword + 2), initial(keyword + 4)) {
				(Ok(low), Ok(high)) => (low, high)
				_ => return Err(Unjudged)
			}
			low = match KavaCostCheck.token_place(judging, keyword + 2) {
				Bound(variable) => variable
				Free(_) => return Err(Unjudged)
			}
			if !KavaCostCheck.is_floored(judging, { owner, floor: Started(low) }) {
				return Err(
					Unfloored(
						KavaCostCheck.floor_fault(judging, { owner, range: floor, way: From }),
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
		pieces = KavaCostCheck.head_pieces(reader, keyword)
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
			[first, second, third] => (first, KavaCostCheck.inside_parens(reader, second), third)
			_ => return Err(Unjudged)
		}
		step = match KavaCostCheck.step_of(reader, update) {
			Ok(stepped) => stepped
			Err(Unjudged) => return Err(Unjudged)
		}
		match step.by {
			ByName(at) => {
				stepped = KavaCostCheck.token_place(judging, at)
				if KavaCostCheck.parameter_floor(judging, { owner, place: stepped }) != AtLeastOne {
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
		start = match KavaCostCheck.counter_start(reader, { init, counter }) {
			Ok(from) => from
			Err(Unjudged) => return Err(Unjudged)
		}
		is_above = |here| here == Punct(">") or here == Punct(">=")
		bound = if step.up and first_is and KavaCostCheck.is_bound(kind(test.first + 1)) {
			{ first: test.first + 2, past: test.past }
		} else if step.up and last_is and is_above(before_last) {
			{ first: test.first, past: test.past - 2 }
		} else if !step.up and first_is and is_above(kind(test.first + 1)) {
			{ first: test.first + 2, past: test.past }
		} else if !step.up and last_is and KavaCostCheck.is_bound(before_last) {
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
				Ok(tested) => KavaCostCheck.down_floor(tested, counter)
				Err(KeyNotFound) => Err(Untested)
			}
			match below {
				Ok(floored) => (start, bound, Below(floored), DownTo)
				Err(Untested) => return Err(Unjudged)
			}
		}
		if !KavaCostCheck.is_floored(judging, { owner, floor: judged }) {
			return Err(Unfloored(KavaCostCheck.floor_fault(judging, { owner, range: floor, way })))
		}
		Ok({ walks: [{ range: ceiling, is_array: False }], floors: [floor] })
	}

	## The methods of the cost table that never change their receiver, the
	## only ones a walked array may be called with inside its loop.
	keeping_methods : List(Str)
	keeping_methods = KavaCost.builtins
		.map(|builtin| builtin.method)
		.drop_if(
			|method| [
				"push",
				"pop",
				"shift",
				"unshift",
				"splice",
				"sort",
				"reverse",
				"fill",
				"copyWithin",
				"set",
				"add",
				"delete",
				"clear",
			].contains(method),
		)

	## The operators that write what stands before them.
	writing_operators : List(Str)
	writing_operators = [
		"=",
		"+=",
		"-=",
		"*=",
		"/=",
		"%=",
		"**=",
		"<<=",
		">>=",
		">>>=",
		"&=",
		"|=",
		"^=",
		"&&=",
		"||=",
		"??=",
		"++",
		"--",
	]

	is_writing : Lexer.TokenKind -> Bool
	is_writing = |kind| match kind {
		Punct(operator) => KavaCostCheck.writing_operators.contains(operator)
		_ => False
	}

	## What the growth and escape rules read of the program, made once a
	## program (`flow_of`) so no judgment rescans it: each variable's writes
	## with the keys of the names each reads, the variables that read each
	## key, the numbers, the top-level variables, the typed containers, the
	## arrays and strings whose `.length` is a length (KavaLengths), the
	## functions by their names, and each top-level function's summaries,
	## whether it keeps (`keeps`, by `callee@position`) and holds (`holds`,
	## by `callee#position`) what a parameter is given.
	ProgramFlow : {
		writes : Dict(Str, List(KavaCostCheck.FlowWrite)),
		readers : Dict(Str, List(Str)),
		numeric : Set(Str),
		top_level : Set(Str),
		typed : Set(Str),
		lengths : KavaLengths.Lengths,
		scopes : Dict(Str, List(KavaBindings.FunctionScope)),
		spans : Dict(Str, List(KavaCostCheck.Span)),
		top_functions : Set(Str),
		# The keys of the variables declared functions bind, which a call
		# must name to reach one; a name declared more than once binds none.
		functions : Set(Str),
		keeps : Dict(Str, Bool),
		holds : Dict(Str, Bool),
	}

	## A write of a variable, and the keys of the names its value reads.
	FlowWrite : { assigned : KavaBindings.Assigned, reads : List(Str) }

	## The flow of a program, its tables made in one pass over the bindings.
	flow_of : KavaState.State, KavaBindings.Bindings -> KavaCostCheck.ProgramFlow
	flow_of = |reader, bindings| {
		var $function_serials = Set.empty()
		for scope in bindings.functions {
			$function_serials = $function_serials.insert(scope.serial)
		}
		function_serials = $function_serials
		# Whether a scope lies inside a function, read up its parents.
		is_in_function = |serial| {
			var $at = serial
			var $inside = False
			var $steps = 0
			while $at != 0 and !$inside and $steps <= bindings.parents.len() {
				$inside = function_serials.contains($at)
				parented = "KavaCostCheck.flow_of: every scope but the program's has a parent"
				$at = bindings.parents.get($at) ?? crash parented
				$steps = $steps + 1
			}
			$inside
		}
		lengths = KavaLengths.of(reader, bindings)
		var $writes = Dict.empty()
		var $readers = Dict.empty()
		var $top_level = Set.empty()
		for entry in bindings.facts.to_list() {
			key = KavaBindings.key_of(entry.0)
			if !is_in_function(entry.0.scope) {
				$top_level = $top_level.insert(key)
			}
			var $own = []
			for write in entry.1.writes {
				reads = KavaBindings.reads_of(write).map(
					|at| KavaCostCheck.place_key(bindings.at.get(at) ?? Free("")),
				)
				$own = $own.append({ assigned: write.assigned, reads })
				for read in reads {
					$readers = $readers.insert(read, ($readers.get(read) ?? []).append(key))
				}
			}
			$writes = $writes.insert(key, $own)
		}
		var $typed = Set.empty()
		for typed in reader.typed_names {
			is_container = match typed.shape {
				Items(_) => True
				Text => True
				Keyed(_, _) => True
				Members(_) => True
				_ => False
			}
			if is_container {
				named = KavaState.token_at(reader, typed.index)
				placed = { line: named.line, column: named.column }
				match bindings.at.get(placed) ?? Free("") {
					Bound(variable) => {
						$typed = $typed.insert(KavaBindings.key_of(variable))
					}
					Free(_) => {}
				}
			}
		}
		var $scopes = Dict.empty()
		var $top_functions = Set.empty()
		for scope in bindings.functions {
			name = scope.name
			parented = "KavaCostCheck.flow_of: a function's scope has a parent"
			outer = bindings.parents.get(scope.serial) ?? crash parented
			$scopes = $scopes.insert(name, ($scopes.get(name) ?? []).append(scope))
			if !is_in_function(outer) {
				$top_functions = $top_functions.insert(name)
			}
		}
		# A name declared twice anywhere (nested and top-level, or twice)
		# is looked up by name below, so a call of it fails closed.
		var $named = Set.empty()
		var $twice = Set.empty()
		for entry in bindings.declarations.to_list() {
			if $named.contains(entry.1) {
				$twice = $twice.insert(entry.1)
			}
			$named = $named.insert(entry.1)
		}
		twice = $twice
		var $functions = Set.empty()
		for entry in bindings.declarations.to_list() {
			is_unique = !twice.contains(entry.1)
			if is_unique and KavaBindings.is_declared_function(bindings, entry.0) {
				$functions = $functions.insert(KavaBindings.key_of(entry.0))
			}
		}
		var $spans = Dict.empty()
		for declared in reader.functions {
			var $at = declared.first
			while $at > 0 and KavaState.token_at(reader, $at).kind != Name("function") {
				$at = $at - 1
			}
			span = { first: $at, past: declared.past }
			$spans = $spans.insert(declared.name, ($spans.get(declared.name) ?? []).append(span))
		}
		{
			writes: $writes,
			readers: $readers,
			numeric: KavaCostCheck.numeric_of(lengths),
			top_level: $top_level,
			typed: $typed,
			lengths,
			scopes: $scopes,
			spans: $spans,
			top_functions: $top_functions,
			functions: $functions,
			keeps: Dict.empty(),
			holds: Dict.empty(),
		}
	}

	## The tokens of a value from `first` to the `,`, `;` or closing bracket
	## that ends it.
	value_from : KavaState.State, U64 -> KavaCostCheck.Span
	value_from = |reader, first| { first, past: KavaCostCheck.value_past(reader, first) }

	## Where the value from `first` ends: at the `,`, `;` or closing
	## bracket after it.
	value_past : KavaState.State, U64 -> U64
	value_past = |reader, first| {
		kind = |index| KavaState.token_at(reader, index).kind
		count = reader.tokens.len()
		var $at = first
		var $going = True
		while $going and $at < count {
			here = kind($at)
			is_end = [
				Punct(","),
				Punct(";"),
				Punct(")"),
				Punct("]"),
				Punct("}"),
			].contains(here)
			if is_end {
				$going = False
			} else if [
				Punct("("),
				Punct("["),
				Punct("{"),
			].contains(here) {
				$at = KavaState.past_closing(reader, $at)
			} else {
				$at = $at + 1
			}
		}
		$at
	}

	## The source a rest `...` at `at` copies, when it stands in a
	## destructuring pattern followed by `=` or `of`: the value after it,
	## and whether it copies each item of it (`each`, a loop's head, `for
	## (const [...rest] of grid)`) rather than the value itself.
	rest_source : KavaState.State, U64 -> Try({ span : KavaCostCheck.Span, each : Bool }, [NotRest])
	rest_source = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		if kind(at) != Punct("...") {
			return Err(NotRest)
		}
		var $outer = at
		var $going = True
		while $going {
			match KavaCostCheck.opener_of(reader, $outer) {
				Ok(open) if kind(open) == Punct("[") or kind(open) == Punct("{") => {
					closed = KavaState.past_closing(reader, open)
					if kind(closed) == Punct("=") or kind(closed) == Name("of") {
						return Ok({
							span: KavaCostCheck.value_from(reader, closed + 1),
							each: kind(closed) == Name("of"),
						})
					}
					$outer = open
				}
				_ => {
					$going = False
				}
			}
		}
		Err(NotRest)
	}

	## Nothing, or the fault at the first write of an array's `length` (`xs.length
	## = k`, `+=`, `++`) in a claimed body or any function its calls reach:
	## a size set so is one nothing bounds, before, in or after a loop, so
	## any such write fails closed, whatever its receiver.
	length_held : KavaCostCheck.Judging,
	{
		span : KavaCostCheck.Span,
		own : Str,
	} -> Try({}, Lexer.Fault)
	length_held = |judging, { span, own }| {
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		var $spans = [span]
		for name in KavaCostCheck.reached_by(judging.reaches, own).to_list() {
			$spans = $spans.concat(judging.flow.spans.get(name) ?? [])
		}
		for each in $spans {
			var $at = each.first
			while $at < each.past {
				is_length = kind($at) == Punct(".") and kind($at + 1) == Name("length")
				stepper = kind($at.minus_saturated(2))
				is_stepped_before = stepper == Punct("++") or stepper == Punct("--")
				if is_length and (KavaCostCheck.is_writing(kind($at + 2)) or is_stepped_before) {
					here = KavaState.token_at(reader, $at + 1)
					line = here.line.to_str()
					unbounded = "so nothing bounds the size it sets by the claim"
					why = match KavaCostCheck.record_written({ reader, own, at: $at }) {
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
	record_written : KavaCostCheck.LengthWritten -> Try(KavaCostCheck.WrittenField, [Unwritten])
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

	## The judging with each top-level function's summaries made, callees
	## first, so a caller's read finds its callees' summaries made: whether
	## it keeps, and holds, what each parameter is given, read with that
	## parameter's family alone (a top-level function captures no caller's
	## local).
	with_summaries : KavaCostCheck.Judging, Dict(Str, List(Str)) -> KavaCostCheck.Judging
	with_summaries = |judging, calls| {
		ordered = KavaCostCheck.callee_first_functions(judging.reader, calls)
		var $judging = judging
		for declared in ordered {
			name = declared.name
			match $judging.flow.scopes.get(name) ?? [] {
				[scope] if $judging.flow.top_functions.contains(name) => {
					var $position = 0
					while $position < scope.parameters.len() {
						nothing = {
							arrays: Set.empty(),
							holders: Set.empty(),
							numbers: Set.empty(),
							guarded: Set.empty(),
						}
						kept = KavaCostCheck.callee_keeps(
							$judging,
							{
								callee: name,
								position: $position,
								growth: nothing,
								visited: Set.empty(),
							},
						)
						held = KavaCostCheck.callee_holds(
							$judging,
							{
								callee: name,
								position: $position,
								members: Set.empty(),
								walked: Set.empty(),
								visited: Set.empty(),
							},
						)
						flow = $judging.flow
						at = $position.to_str()
						$judging = {
							..$judging,
							flow: {
								..flow,
								keeps: flow.keeps.insert("${name}@${at}", kept),
								holds: flow.holds.insert("${name}#${at}", held),
							},
						}
						$position = $position + 1
					}
				}
				_ => {}
			}
		}
		$judging
	}

	## Whether a function reached by a call is one a span's family can't be
	## captured by: a top-level function, when the family holds no top-level
	## name.
	is_beyond_capture : KavaCostCheck.Judging, { callee : Str, family : Set(Str) } -> Bool
	is_beyond_capture = |judging, { callee, family }| {
		is_top = judging.flow.top_functions.contains(callee)
		# A top-level variable or a free name, which any function may reach.
		is_shared = |key| key.starts_with("free ") or judging.flow.top_level.contains(key)
		is_top and !family.to_list().any(is_shared)
	}

	## The methods of the cost table whose result is a number, a boolean or a
	## string, never an element: a value they give holds no array.
	counting_methods : List(Str)
	counting_methods = [
		"indexOf",
		"lastIndexOf",
		"includes",
		"findIndex",
		"findLastIndex",
		"some",
		"every",
		"join",
		"has",
	]

	## The sets a loop's growth is judged by: the arrays its walk reads, or
	## whose length its bound holds, with every alias of one (`arrays`);
	## every value that holds one of those at any depth (an object or array
	## literal, a Map or Set made of one, a destructuring, a function that
	## captures one: `holders`), whose elements are arrays of the family
	## again; the locals its bound is a number held in (`numbers`); and,
	## when it walks a parameter, the family of each other parameter the
	## loop uses as an array (`guarded`), which a call may pass the same
	## array for.
	Growth : {
		arrays : Set(Str),
		holders : Set(Str),
		numbers : Set(Str),
		guarded : Set(Str),
	}

	## A family: its arrays and its holders.
	Family : { arrays : Set(Str), holders : Set(Str) }

	## Nothing, or why a loop's walk may grow while it runs, judged as one
	## allow-list (`array_use`) over every array and holder of the walk's
	## family and of the guarded parameters', inside the loop's body and in
	## every declared function it reaches by a call; a number its bound is
	## held in may not be written.
	unchanged_in_body : KavaCostCheck.Judging,
	{
		keyword : U64,
		walked : List({ range : KavaCostCheck.Span, is_array : Bool }),
		owner : KavaCostCheck.Owner,
	} -> Try({}, [Grows(Str), Rebound(Str)])
	unchanged_in_body = |judging, { keyword, walked, owner }| {
		reader = judging.reader
		var $seeds = Set.empty()
		var $numbers = Set.empty()
		for walk in walked {
			match KavaCostCheck.size_roots(reader, walk.range) {
				Ok(roots) => {
					for root in roots {
						key = KavaCostCheck.key_at(judging, root.at)
						if walk.is_array or root.lengthed {
							$seeds = $seeds.insert(key)
						} else {
							$numbers = $numbers.insert(key)
						}
						lineage = KavaCostCheck.bound_lineage(judging, key)
						$seeds = $seeds.union(lineage.family)
						$numbers = $numbers.union(lineage.numbers)
					}
				}
				Err(Unresolved) => {}
			}
		}
		family = KavaCostCheck.family_of(judging, $seeds.remove(""))
		head_past = KavaState.past_closing(reader, keyword + 1)
		found = KavaCostCheck.first_at(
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
			used = KavaCostCheck.used_as_arrays(judging, span)
			var $others = Set.empty()
			for key in parameters {
				own = KavaCostCheck.family_of(judging, Set.empty().insert(key))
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
		guarded_family = KavaCostCheck.family_of(judging, others)
		growth = {
			arrays: family.arrays,
			holders: family.holders.union(guarded_family.holders),
			numbers: $numbers.remove(""),
			guarded: guarded_family.arrays.union(guarded_family.holders),
		}
		KavaCostCheck.growth_in(judging, { growth, span, visited: Set.empty() })?
		# The walked family may escape nowhere in the function, before, in or
		# after the loop, nor in anything it reaches.
		members = family.arrays.union(family.holders)
		escaped = KavaCostCheck.escape_in(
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

	## Whether a word before a `(` begins a statement's head or a value,
	## so the bracket calls nothing.
	is_value_word : List(Str), Str -> Bool
	is_value_word = |
		statements,
		word,
	| statements.contains(word) or KavaCostCheck.value_keywords.contains(word)

	## Whether the program declares a function of the name.
	is_declared_name : KavaCostCheck.Judging, Str -> Bool
	is_declared_name = |judging, name| judging.flow.spans.contains(name)

	## The builtin methods that store what they are given.
	storing_methods : List(Str)
	storing_methods = ["push", "unshift", "splice", "set", "add", "fill"]

	## Nothing, or how a member of the walked family escapes a span of code
	## (and every declared function it reaches by a call): stored by a
	## storing method, assigned (`=`, `||=`, ...) to anything but a plain
	## local declaration that joins the family, written into an array or
	## object literal that isn't such a declaration's value, or passed to a
	## call that lets it escape, read by the same rule, or that kava can't
	## see into. Once escaped, an array may be grown from anywhere.
	escape_in : KavaCostCheck.Judging,
	{
		members : Set(Str),
		walked : Set(Str),
		span : KavaCostCheck.Span,
		visited : Set(Str),
	} -> Try({}, [Escapes(Str)])
	escape_in = |judging, { members, walked, span, visited }| {
		capture_family = members
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		var $visited = visited
		var $at = span.first
		while $at < span.past {
			before = kind($at.minus_saturated(1))
			is_member = before == Punct(".") or before == Punct("?.")
			match kind($at) {
				Name(word) if !is_member => {
					after = kind($at + 1)
					# A read through it (`x.length`, `x[i]`, `x.m()`) hands nothing on.
					is_reached = after == Punct(".") or after == Punct("?.") or after == Punct("[")
					if !is_reached and members.contains(KavaCostCheck.key_at(judging, $at)) {
						spelled = KavaState.one_line(reader, { first: $at, past: $at + 1 })
						line = KavaState.token_at(reader, $at).line.to_str()
						grown = "where anything may grow it"
						placed_at = "at line ${line}, ${grown}"
						escapes = |how| Err(Escapes("`${spelled}`, which ${how} ${placed_at}"))
						is_stepped = before == Punct("++") or before == Punct("--")
						is_assigned = KavaCostCheck.is_writing(before) and !is_stepped
						# A plain write of a local of the walk's own family (`a = zs = xs`)
						# keeps it in the family.
						target = $at.minus_saturated(2)
						target_before = kind(target.minus_saturated(1))
						is_plain_write = [
							"=",
							"&&=",
							"||=",
							"??=",
						].any(|operator| before == Punct(operator))
						is_family_write = is_plain_write and match kind(target) {
							Name(_) => {
								is_field = [Punct("."), Punct("?.")].contains(target_before)
								is_plain = !is_field
								is_plain and walked.contains(KavaCostCheck.key_at(judging, target))
							}
							_ => False
						}
						is_kept = is_family_write or KavaCostCheck.is_declared_value(reader, $at)
						if is_assigned and !is_kept {
							return escapes("the function assigns away")
						}
						if KavaCostCheck.is_stored_in_literal(reader, $at) {
							return escapes("the function writes into a literal it hands on")
						}
						match KavaCostCheck.call_of_argument(judging, $at) {
							Builtin(method) if KavaCostCheck.storing_methods.contains(method) => {
								return escapes("the function stores by `${method}`")
							}
							# A name the program doesn't declare is unpriced, refused
							# where its call is.
							Declared(name, _) if !KavaCostCheck.is_declared_name(
								judging,
								name,
							) => {}
							Declared(callee, position) => {
								kept = KavaCostCheck.callee_holds(
									judging,
									{
										callee,
										position,
										members,
										walked,
										visited: $visited,
									},
								)
								if !kept {
									passed = "the function passes to `${callee}`"
									return escapes("${passed}, which lets it escape")
								}
							}
							Opaque => {
								unseen = "a call kava can't see into"
								return escapes("the function passes to ${unseen}")
							}
							_ => {}
						}
					}
					# A declared function called here, which may capture the family.
					is_called = before != Name("function")
					is_function = KavaCostCheck.callee_at(judging, $at) == Function
					is_capturing = !KavaCostCheck.is_beyond_capture(
						judging,
						{ callee: word, family: capture_family },
					)
					is_entered = is_called and is_function and is_capturing
					if is_entered and !$visited.contains(word) {
						match KavaCostCheck.declared_span(judging, word) {
							Ok(called) => {
								$visited = $visited.insert(word)
								KavaCostCheck.escape_in(
									judging,
									{
										members,
										walked,
										span: called,
										visited: $visited,
									},
								)?
							}
							Err(NotDeclared) => {}
						}
					}
				}
				_ => {}
			}
			$at = $at + 1
		}
		Ok({})
	}

	## Whether a declared function keeps the array its parameter at
	## `position` is given from escaping (`escape_in` inside it, the
	## parameter's family with the caller's members). A name declared twice,
	## a position past its parameters, or a rest parameter holds nothing.
	callee_holds : KavaCostCheck.Judging,
	{
		callee : Str,
		position : U64,
		members : Set(Str),
		walked : Set(Str),
		visited : Set(Str),
	} -> Bool
	callee_holds = |judging, { callee, position, members, walked, visited }| {
		marker = "${callee}#${position.to_str()}"
		if visited.contains(marker) {
			return True
		}
		reached = members.union(walked)
		if KavaCostCheck.is_beyond_capture(judging, { callee, family: reached }) {
			match judging.flow.holds.get(marker) {
				Ok(held) => return held
				Err(_) => {}
			}
		}
		scopes = judging.flow.scopes.get(callee) ?? []
		match (scopes, KavaCostCheck.declared_span(judging, callee)) {
			([scope], Ok(span)) if position < scope.parameters.len() => {
				if KavaCostCheck.has_rest_parameter(judging.reader, span) {
					return False
				}
				seed = KavaBindings.key_of({ scope: scope.serial, index: position })
				family = KavaCostCheck.family_of(judging, Set.empty().insert(seed))
				inside = members.union(family.arrays).union(family.holders)
				escaped = KavaCostCheck.escape_in(
					judging,
					{
						members: inside,
						walked,
						span,
						visited: visited.insert(marker).insert(callee),
					},
				)
				escaped.is_ok()
			}
			_ => False
		}
	}

	## Whether the name at `at` is a plain local declaration's value, `const
	## z = x` (or `let`, `var`): it joins the family, and is read with it.
	is_declared_value : KavaState.State, U64 -> Bool
	is_declared_value = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		is_named = match kind(at.minus_saturated(2)) {
			Name(_) => True
			_ => False
		}
		# The statement's start, back over its declarators.
		var $index = at.minus_saturated(2)
		var $declares = False
		var $going = True
		while $going and $index > 0 {
			$index = $index - 1
			here = kind($index)
			if ["const", "let", "var"].any(|word| here == Name(word)) {
				$declares = True
				$going = False
			} else if here == Punct(")") or here == Punct("]") or here == Punct("}") {
				open = KavaCostCheck.opening_of(reader, $index)
				$going = kind(open) != Punct("{")
				$index = open
			} else if here == Punct(";") or here == Punct("{") or here == Punct("(") {
				$going = False
			}
		}
		kind(at.minus_saturated(1)) == Punct("=") and is_named and $declares
	}

	## Whether the name at `at` is written into an array or object literal
	## (`[x]`, `{ a: x }`, any depth) that isn't a plain local declaration's
	## value, so it ends up somewhere the family doesn't follow.
	is_stored_in_literal : KavaState.State, U64 -> Bool
	is_stored_in_literal = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		if kind(at.minus_saturated(1)) == Punct("...") {
			return False
		}
		var $outermost = at
		var $is_literal = False
		var $going = True
		while $going {
			match KavaCostCheck.opener_of(reader, $outermost) {
				Ok(open) if KavaCostCheck.is_literal_opener(reader, open) => {
					$outermost = open
					$is_literal = True
				}
				_ => {
					$going = False
				}
			}
		}
		$is_literal and !KavaCostCheck.is_declared_value(reader, $outermost)
	}

	## Whether the bracket at `open` opens an array or object literal: a `[`
	## that indexes nothing, or a `{` where a value stands.
	is_literal_opener : KavaState.State, U64 -> Bool
	is_literal_opener = |reader, open| {
		kind = |index| KavaState.token_at(reader, index).kind
		before = kind(open.minus_saturated(1))
		match kind(open) {
			Punct("[") => match before {
				Name(word) => KavaCostCheck.value_keywords.contains(word)
				Punct(")") => False
				Punct("]") => False
				_ => True
			}
			Punct("{") => [
				Punct("="),
				Punct("("),
				Punct(","),
				Punct(":"),
				Punct("["),
				Name("return"),
			].contains(before)
			_ => False
		}
	}

	## The names a span uses as an array: read through `.`, `?.` or `[`, or
	## handed to a declared function.
	used_as_arrays : KavaCostCheck.Judging, KavaCostCheck.Span -> Set(Str)
	used_as_arrays = |judging, span| {
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		var $used = Set.empty()
		var $at = span.first
		while $at < span.past {
			after = kind($at + 1)
			is_reached = after == Punct(".") or after == Punct("?.") or after == Punct("[")
			is_handed = match KavaCostCheck.call_of_argument(judging, $at) {
				Declared(_, _) => True
				Opaque => True
				_ => False
			}
			match kind($at) {
				Name(_) if is_reached or is_handed => {
					$used = $used.insert(KavaCostCheck.key_at(judging, $at))
				}
				_ => {}
			}
			$at = $at + 1
		}
		$used
	}

	## The locals a bound's number comes through, and the arrays whose
	## length it holds, by its plain values: `m = xs.length` puts `m` in
	## `numbers` and `xs` in `family`.
	bound_lineage : KavaCostCheck.Judging, Str -> { family : Set(Str), numbers : Set(Str) }
	bound_lineage = |judging, start| {
		bindings = judging.bindings
		var $waiting = [start]
		var $seen = Set.empty()
		var $family = Set.empty()
		var $numbers = Set.empty()
		while !$waiting.is_empty() {
			key = $waiting.last() ?? crash "KavaCostCheck.bound_lineage: one waiting"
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
	family_of : KavaCostCheck.Judging, Set(Str) -> KavaCostCheck.Family
	family_of = |judging, seeds| {
		flow = judging.flow
		var $arrays = seeds
		var $holders = Set.empty()
		var $waiting = seeds.to_list()
		while !$waiting.is_empty() {
			key = $waiting.last() ?? crash "KavaCostCheck.family_of: one waiting"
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
								copied = KavaCostCheck.place_key(place)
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
							Given(value) => KavaCostCheck.joined_by(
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

	## A place's key: its variable's, or a free name's.
	place_key : KavaBindings.NamePlace -> Str
	place_key = |place| match place {
		Bound(variable) => KavaBindings.key_of(variable)
		Free(free) => "free ${free}"
	}

	## What a local given `value` becomes in a family: an array of it (an
	## alias, or an element of a holder), a holder of it (a value reading it
	## otherwise), or nothing (a value that can't hold one).
	joined_by : KavaCostCheck.Judging,
	{
		assigned : Ast.Expression,
		family : KavaCostCheck.Family,
		reads : List(Str),
	} -> [Array, Holder, Nothing]
	joined_by = |judging, { assigned, family, reads }| {
		value = assigned
		bindings = judging.bindings
		is_member = |key| family.arrays.contains(key) or family.holders.contains(key)
		is_aliased = (KavaBindings.sources(value) ?? []).any(
			|source| {
				place = KavaBindings.place_at(bindings, { at: source.at, name: source.name })
				!source.lengthed and family.arrays.contains(KavaCostCheck.place_key(place))
			},
		)
		is_holder_element = match value {
			Index(receiver, _, _) => KavaCostCheck.is_holder_value(
				judging,
				{ tree: receiver, family },
			)
			Call(
				Member(receiver, method, _),
				_,
				_,
			) => {
				is_element = !KavaCostCheck.counting_methods.contains(method)
				is_element and KavaCostCheck.is_holder_value(judging, { tree: receiver, family })
			}
			_ => False
		}
		is_read = reads.any(is_member)
		reads_family = |tree| KavaBindings.places_in(tree).any(
			|at| is_member(KavaCostCheck.place_key(bindings.at.get(at) ?? Free(""))),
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
						Single(tree) => KavaCostCheck.is_items_copy(tree) or !reads_family(tree)
						Spread(tree, _) => KavaCostCheck.is_items_copy(tree) or !reads_family(tree)
					},
				)
			}
			_ => False
		}
		if is_aliased or is_holder_element {
			Array
		} else if !is_read or is_copied_new or KavaCostCheck.is_counted(judging.flow, value) {
			Nothing
		} else if KavaCostCheck.is_items_copy(value) {
			# A copy of the walked array holds its items, not the array.
			Nothing
		} else {
			Holder
		}
	}

	## Whether a value is a holder of the family, or an element of one.
	is_holder_value : KavaCostCheck.Judging,
	{
		tree : Ast.Expression,
		family : KavaCostCheck.Family,
	} -> Bool
	is_holder_value = |judging, { tree, family }| match tree {
		Name(name, _, at) => {
			place = KavaBindings.place_at(judging.bindings, { at, name })
			family.holders.contains(KavaCostCheck.place_key(place))
		}
		Index(receiver, _, _) => KavaCostCheck.is_holder_value(judging, { tree: receiver, family })
		_ => False
	}

	## Whether a value can't hold an array whatever it reads: a number
	## (`is_number_value`, an array's or a string's length among them), a
	## counting method's result, or an element of an array of the family
	## (its items, the open question of nested arrays aside).
	is_counted : KavaCostCheck.ProgramFlow, Ast.Expression -> Bool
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
		) => KavaCostCheck.counting_methods.contains(method)
		_ => KavaCostCheck.is_number_value(flow, value)
	}

	## Whether a value is a number: a number written out, an array's or a
	## string's length (KavaLengths), a sum of numbers, any other arithmetic,
	## or a local that holds one (the flow's `numeric`); never a string.
	is_number_value : KavaCostCheck.ProgramFlow, Ast.Expression -> Bool
	is_number_value = |flow, given| match KavaCostCheck.number_reads(flow.lengths, given) {
		Number(read) => read.all(|variable| flow.numeric.contains(KavaBindings.key_of(variable)))
		NotNumber => False
	}

	## What a value is as a number, read without following a name: a number
	## when each variable it reads holds one (`Number`, those variables), or
	## none whatever they hold.
	NumberRead : [Number(List(KavaBindings.Variable)), NotNumber]

	number_reads : KavaLengths.Lengths, Ast.Expression -> KavaCostCheck.NumberRead
	number_reads = |lengths, given| match given {
		Number(_) => Number([])
		Member(_, _, _) if KavaLengths.is_length(lengths, given) => Number([])
		Unary(Negate, operand, _) => KavaCostCheck.number_reads(lengths, operand)
		Binary(Add, left_side, right_side, _) => {
			match (
				KavaCostCheck.number_reads(lengths, left_side),
				KavaCostCheck.number_reads(lengths, right_side),
			) {
				(Number(left_read), Number(right_read)) => Number(left_read.concat(right_read))
				_ => NotNumber
			}
		}
		Binary(_, _, _, _) => Number([])
		Name(name, _, at) => match KavaBindings.place_at(lengths.bindings, { at, name }) {
			Bound(variable) => Number([variable])
			Free(_) => NotNumber
		}
		_ => NotNumber
	}

	## The keys of the variables that hold a number, worked out once for the
	## program: a variable is given a value, and each value it is given
	## plainly is a number (`number_reads`), each variable that value reads
	## holding one too; never a string, whose growing costs its length. A
	## variable fails when one of its values is no number or it is given
	## none, and so does every variable whose value reads one that fails,
	## each told once, through `readers`. A cycle of reads with no failure
	## on it holds numbers (`n = n + 1`).
	numeric_of : KavaLengths.Lengths -> Set(Str)
	numeric_of = |lengths| {
		bindings = lengths.bindings
		var $readers = Dict.empty()
		var $failed = []
		for (variable, facts) in bindings.facts.to_list() {
			var $is_number = False
			var $fails = False
			for write in facts.writes {
				match write.assigned {
					Given(value) => {
						$is_number = True
						match KavaCostCheck.number_reads(lengths, value) {
							Number(read) => {
								for source in read {
									if bindings.facts.contains(source) {
										$readers = $readers.insert(
											source,
											($readers.get(source) ?? []).append(variable),
										)
									} else {
										$fails = True
									}
								}
							}
							NotNumber => {
								$fails = True
							}
						}
					}
					Mixed(_, _) => {}
					Counted(_, _, _) => {}
					ItemOf(_) => {}
				}
			}
			if $fails or !$is_number {
				$failed = $failed.append(variable)
			}
		}
		readers = $readers
		var $not_number = Set.from_list($failed)
		var $told = $failed
		while !$told.is_empty() {
			var $next = []
			for told in $told {
				for reader in readers.get(told) ?? [] {
					if !$not_number.contains(reader) {
						$not_number = $not_number.insert(reader)
						$next = $next.append(reader)
					}
				}
			}
			$told = $next
		}
		not_number = $not_number
		var $numeric = Set.empty()
		for (variable, _) in bindings.facts.to_list() {
			if !not_number.contains(variable) {
				$numeric = $numeric.insert(KavaBindings.key_of(variable))
			}
		}
		$numeric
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
		) => KavaCostCheck.keeping_methods.contains(method)
		_ => False
	}

	## A name's variable as a key (KavaBindings.key_of), or a free name's.
	key_at : KavaCostCheck.Judging, U64 -> Str
	key_at = |judging, at| {
		bindings = judging.bindings
		KavaCostCheck.name_key(judging.reader, { bindings, at })
	}

	## The key of the name at token `at` (`key_at`), from the bindings alone.
	name_key : KavaState.State, { bindings : KavaBindings.Bindings, at : U64 } -> Str
	name_key = |reader, { bindings, at }| {
		here = KavaState.token_at(reader, at)
		match here.kind {
			Name(word) => {
				placed = { line: here.line, column: here.column }
				match KavaBindings.place_at(bindings, { at: placed, name: word }) {
					Bound(variable) => KavaBindings.key_of(variable)
					Free(free) => "free ${free}"
				}
			}
			_ => ""
		}
	}

	## What the callee named at token `at` binds to, by its place, never its
	## spelling: a declared function's own binding (`Function`), a name the
	## program doesn't declare (`Unbound`: a builtin, or one declared
	## nowhere), or any other variable, a parameter, a local, a pattern's or
	## a loop's name (`Value`), whose call kava can't resolve.
	callee_at : KavaCostCheck.Judging, U64 -> [Function, Unbound, Value]
	callee_at = |judging, at| {
		key = KavaCostCheck.key_at(judging, at)
		if judging.flow.functions.contains(key) {
			Function
		} else if key.starts_with("free ") {
			Unbound
		} else {
			Value
		}
	}

	## Nothing, or why a span of code may grow the walk: each use of an array
	## or a holder of the family or of a guarded parameter's, held to
	## `array_use`; each write of a number of the bound; and each declared
	## function the span calls, read the same way, to the end of the calls
	## it reaches (`visited` holds the functions read, so recursion ends).
	growth_in : KavaCostCheck.Judging,
	{
		growth : KavaCostCheck.Growth,
		span : KavaCostCheck.Span,
		visited : Set(Str),
	} -> Try({}, [Grows(Str), Rebound(Str)])
	growth_in = |judging, { growth, span, visited }| {
		capture_family = growth.arrays.union(growth.holders).union(growth.guarded)
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		var $visited = visited
		var $at = span.first
		while $at < span.past {
			before = kind($at.minus_saturated(1))
			is_member = before == Punct(".") or before == Punct("?.")
			match kind($at) {
				Name(word) if !is_member => {
					key = KavaCostCheck.key_at(judging, $at)
					spelled = KavaState.one_line(reader, { first: $at, past: $at + 1 })
					line = KavaState.token_at(reader, $at).line.to_str()
					is_family = growth.arrays.contains(key) or growth.holders.contains(key)
					if is_family or growth.guarded.contains(key) {
						used = KavaCostCheck.array_use(
							judging,
							{ at: $at, growth, visited: $visited },
						)
						match used {
							Ok({}) => {}
							Err(_) if !is_family => {
								grown = "another parameter its body may grow at line ${line}"
								aliased = "which a call may pass the walked array for"
								return Err(Grows("`${spelled}`, ${grown}, ${aliased}"))
							}
							Err(Grows(why)) => {
								return Err(Grows("`${spelled}`, ${why} at line ${line}"))
							}
							Err(Passed) => {
								call = "a call at line ${line}"
								passed = "which its body passes to ${call} that may grow it"
								return Err(Grows("`${spelled}`, ${passed}"))
							}
						}
					} else if growth.numbers.contains(key) {
						is_stepped = before == Punct("++") or before == Punct("--")
						written = KavaCostCheck.is_writing(kind($at + 1)) or is_stepped
						if written {
							rebound = "a bound its body writes at line ${line}"
							return Err(Rebound("`${spelled}`, ${rebound}"))
						}
					}
					# A declared function called here, which may capture the family.
					is_called = before != Name("function")
					is_function = KavaCostCheck.callee_at(judging, $at) == Function
					is_capturing = !KavaCostCheck.is_beyond_capture(
						judging,
						{ callee: word, family: capture_family },
					)
					is_entered = is_called and is_function and is_capturing
					if is_entered and !$visited.contains(word) {
						match KavaCostCheck.declared_span(judging, word) {
							Ok(called) => {
								$visited = $visited.insert(word)
								KavaCostCheck.growth_in(
									judging,
									{ growth, span: called, visited: $visited },
								)?
							}
							Err(NotDeclared) => {}
						}
					}
				}
				_ => {}
			}
			$at = $at + 1
		}
		Ok({})
	}

	## Whether the name at `at` declares a parameter, inside the brackets
	## after `function` (and its name), followed by `,`, `)`, `:` or `=`.
	is_parameter_declaration : KavaState.State, U64 -> Bool
	is_parameter_declaration = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		leads = [Punct("("), Punct(",")].contains(kind(at.minus_saturated(1)))
		follows = leads and [
			Punct(","),
			Punct(")"),
			Punct(":"),
			Punct("="),
		].contains(kind(at + 1))
		match KavaCostCheck.opener_of(reader, at) {
			Ok(open) => {
				named = kind(open.minus_saturated(2)) == Name("function")
				anonymous = kind(open.minus_saturated(1)) == Name("function")
				follows and kind(open) == Punct("(") and (named or anonymous)
			}
			Err(Unopened) => False
		}
	}

	## The bracket that opens round the token at `at`.
	opener_of : KavaState.State, U64 -> Try(U64, [Unopened])
	opener_of = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		var $depth = 0
		var $index = at
		while $index > 0 {
			$index = $index - 1
			here = kind($index)
			if here == Punct(")") or here == Punct("]") or here == Punct("}") {
				$depth = $depth + 1
			} else if here == Punct("(") or here == Punct("[") or here == Punct("{") {
				if $depth == 0 {
					return Ok($index)
				}
				$depth = $depth - 1
			}
		}
		Err(Unopened)
	}

	## Whether the token at `at` stands in an assignment's target that takes
	## a value apart: inside `[...]` or `{...}` patterns, any depth, the
	## outermost followed by `=` (`[xs.length] = v`, `({ v: xs } = o)`,
	## `[...xs] = v`).
	is_in_target : KavaState.State, U64 -> Bool
	is_in_target = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		var $at = at
		var $going = True
		var $found = False
		while $going {
			match KavaCostCheck.opener_of(reader, $at) {
				Ok(open) => {
					here = kind(open)
					before = kind(open.minus_saturated(1))
					# A `)` that closes a statement's head (`if (c) [x] = v`) ends
					# no value.
					closes_head = match KavaCostCheck.opening_of(reader, open.minus_saturated(1)) {
						head_open => match kind(head_open.minus_saturated(1)) {
							Name(word) => ["if", "while", "for"].contains(word)
							_ => False
						}
					}
					is_index = here == Punct("[") and match before {
						Name(word) => !KavaCostCheck.value_keywords.contains(word)
						Punct(")") => !closes_head
						Punct("]") => True
						_ => False
					}
					if here == Punct("(") or is_index {
						$going = False
					} else if kind(KavaState.past_closing(reader, open)) == Punct("=") {
						$found = True
						$going = False
					} else {
						$at = open
					}
				}
				Err(Unopened) => {
					$going = False
				}
			}
		}
		$found
	}

	## A declared function's tokens from its `function` keyword (so its
	## parameters' defaults are read) past its body, when one function has
	## the name.
	declared_span : KavaCostCheck.Judging, Str -> Try(KavaCostCheck.Span, [NotDeclared])
	declared_span = |judging, name| match judging.flow.spans.get(name) ?? [] {
		[span] => Ok(span)
		_ => Err(NotDeclared)
	}

	## Nothing, or why a use of an array or a holder of the family may grow
	## it. Allowed, and nothing else: its `.length` read; an element read
	## (`x[i]`), which for a holder is an array of the family again, held to
	## the same rule; a keeping method called on it (a holder's element
	## method gives such an element); an argument of a keeping method or of
	## a builtin that copies it; `for (... of x)` or a spread `...x` in a
	## value; a parameter's own declaration; and an argument of a declared
	## function that keeps it (`callee_keeps`). A use in a destructuring
	## target is a write, and so is `++` or `--` before it.
	array_use : KavaCostCheck.Judging,
	{
		at : U64,
		growth : KavaCostCheck.Growth,
		visited : Set(Str),
	} -> Try({}, [Grows(Str), Passed])
	array_use = |judging, { at, growth, visited }| {
		reader = judging.reader
		kind = |index| KavaState.token_at(reader, index).kind
		before = kind(at.minus_saturated(1))
		if KavaCostCheck.is_in_target(reader, at) {
			return Err(Grows("which its body writes in a destructuring"))
		}
		if before == Punct("++") or before == Punct("--") {
			return Err(Grows("which its body writes"))
		}
		if before == Name("of") or before == Punct("...") {
			return Ok({})
		}
		is_declared = ["const", "let", "var"].any(|word| before == Name(word))
		if is_declared or KavaCostCheck.is_parameter_declaration(reader, at) {
			return Ok({})
		}
		is_holder = growth.holders.contains(KavaCostCheck.key_at(judging, at))
		match KavaCostCheck.reach_after(judging, { end: at, is_holder }) {
			Reached(Ok({})) => Ok({})
			Reached(Err(why)) => Err(Grows(why))
			Bare => KavaCostCheck.argument_use(judging, { at, growth, visited })
		}
	}

	## What follows a value of the family ending at `end`: a reach that is
	## allowed or not (`Reached`), or nothing, a bare value (`Bare`). An
	## element of a holder, or a holder's element method's result, is read
	## on by the same rule.
	reach_after : KavaCostCheck.Judging,
	{
		end : U64,
		is_holder : Bool,
	} -> [Reached(Try({}, Str)), Bare]
	reach_after = |judging, { end, is_holder }| {
		reader = judging.reader
		kind = |index| KavaState.token_at(reader, index).kind
		after = kind(end + 1)
		if after == Punct("?.") {
			return Reached(Err("on which its body calls through `?.`"))
		}
		if after == Punct(".") and kind(end + 2) == Name("length") {
			return if KavaCostCheck.is_writing(kind(end + 3)) {
				Reached(Err("whose length its body writes"))
			} else {
				Reached(Ok({}))
			}
		}
		if after == Punct("[") {
			closed = KavaState.past_closing(reader, end + 1)
			is_overwrite = closed == end + 4 and KavaCostCheck.is_counter_index(
				judging,
				{ array: end, index: end + 2 },
			)
			return if KavaCostCheck.is_writing(kind(closed)) and !is_overwrite {
				Reached(Err("which its body writes through"))
			} else if is_holder {
				KavaCostCheck.element_reach(judging, closed.minus_saturated(1))
			} else {
				Reached(Ok({}))
			}
		}
		if after == Punct(".") {
			return match (kind(end + 2), kind(end + 3)) {
				(Name(method), Punct("(")) if KavaCostCheck.keeping_methods.contains(method) => {
					is_element = is_holder and !KavaCostCheck.counting_methods.contains(method)
					if is_element {
						call_end = KavaState.past_closing(reader, end + 3).minus_saturated(1)
						KavaCostCheck.element_reach(judging, call_end)
					} else {
						Reached(Ok({}))
					}
				}
				(Name(method), _) if ["push", "unshift", "splice"].contains(method) => {
					Reached(Err("which its body grows"))
				}
				(Name(method), Punct("(")) => Reached(Err("on which its body calls `${method}`"))
				(Name(field), _) => Reached(Err("whose field `${field}` its body reaches"))
				_ => Reached(Err("which its body may grow"))
			}
		}
		Bare
	}

	## What follows an element of a holder, an array of the family, ending
	## at `end`: the reach an array may have; as a bare value, a hand-on,
	## refused.
	element_reach : KavaCostCheck.Judging, U64 -> [Reached(Try({}, Str)), Bare]
	element_reach = |judging, end| match KavaCostCheck.reach_after(
		judging,
		{ end, is_holder: False },
	) {
		Bare => Reached(Err("an element of which its body hands on"))
		reached => reached
	}

	## Whether a bare value of the family is an argument a call keeps.
	argument_use : KavaCostCheck.Judging,
	{
		at : U64,
		growth : KavaCostCheck.Growth,
		visited : Set(Str),
	} -> Try({}, [Grows(Str), Passed])
	argument_use = |
		judging,
		{ at, growth, visited },
	| match KavaCostCheck.call_of_argument(judging, at) {
		Builtin("") => Ok({})
		Builtin(method) if KavaCostCheck.keeping_methods.contains(method) => Ok({})
		Declared(callee, position) => {
			if KavaCostCheck.callee_keeps(judging, { callee, position, growth, visited }) {
				Ok({})
			} else {
				Err(Passed)
			}
		}
		NotPassed => Err(Grows("which its body hands on"))
		# Refused where the call is written, so it is no growth.
		Refused => Ok({})
		_ => Err(Passed)
	}

	## Whether a declared function keeps what its parameter at `position`
	## is given, read by `growth_in` with the parameter in the family (and
	## the caller's family, which it may capture). A name declared twice, a
	## position past its parameters, or a rest parameter (which collects
	## arguments into a holder) keeps nothing. A function already being read
	## for that parameter is taken to keep it: that read judges its body.
	callee_keeps : KavaCostCheck.Judging,
	{
		callee : Str,
		position : U64,
		growth : KavaCostCheck.Growth,
		visited : Set(Str),
	} -> Bool
	callee_keeps = |judging, { callee, position, growth, visited }| {
		marker = "${callee}@${position.to_str()}"
		if visited.contains(marker) {
			return True
		}
		reached = growth.arrays.union(growth.holders).union(growth.guarded)
		if KavaCostCheck.is_beyond_capture(judging, { callee, family: reached }) {
			match judging.flow.keeps.get(marker) {
				Ok(kept) => return kept
				Err(_) => {}
			}
		}
		scopes = judging.flow.scopes.get(callee) ?? []
		match (scopes, KavaCostCheck.declared_span(judging, callee)) {
			([scope], Ok(span)) if position < scope.parameters.len() => {
				if KavaCostCheck.has_rest_parameter(judging.reader, span) {
					return False
				}
				seed = KavaBindings.key_of({ scope: scope.serial, index: position })
				family = KavaCostCheck.family_of(judging, growth.arrays.insert(seed))
				grown = {
					..growth,
					arrays: family.arrays,
					holders: growth.holders.union(family.holders),
				}
				read = KavaCostCheck.growth_in(
					judging,
					{
						growth: grown,
						span,
						visited: visited.insert(marker).insert(callee),
					},
				)
				read.is_ok()
			}
			_ => False
		}
	}

	## Whether a function's parameters, from its `function` keyword at
	## `span.first` to their `)`, hold a rest parameter, `...rest`.
	has_rest_parameter : KavaState.State, KavaCostCheck.Span -> Bool
	has_rest_parameter = |reader, span| {
		var $open = span.first
		while $open < span.past and KavaState.token_at(reader, $open).kind != Punct("(") {
			$open = $open + 1
		}
		closed = KavaState.past_closing(reader, $open)
		var $at = $open
		var $found = False
		while $at < closed and !$found {
			$found = KavaState.token_at(reader, $at).kind == Punct("...")
			$at = $at + 1
		}
		$found
	}

	## What call, if any, the name at `at` is an argument of: none, a
	## builtin the cost table prices, by its method (`""` for a copying
	## constructor or a conversion), a declared function's by its name and
	## the argument's place, or a call kava can't see into, a value's among
	## them (a callee bound to a parameter, a local, a pattern or a loop's
	## name, whatever it is called).
	call_of_argument : KavaCostCheck.Judging,
	U64 -> [
		NotPassed,
		Builtin(Str),
		Declared(Str, U64),
		Opaque,
		Refused,
	]
	call_of_argument = |judging, at| {
		reader = judging.reader
		kind = |index| KavaState.token_at(reader, index).kind
		is_held = match kind(at.minus_saturated(1)) {
			Name(word) => ["own", "lent", "inout"].contains(word)
			_ => False
		}
		start = if is_held {
			at.minus_saturated(1)
		} else {
			at
		}
		before = kind(start.minus_saturated(1))
		if before != Punct("(") and before != Punct(",") {
			return NotPassed
		}
		var $depth = 0
		var $commas = 0
		var $index = start
		while $index > 0 {
			$index = $index - 1
			here = kind($index)
			if here == Punct(")") or here == Punct("]") or here == Punct("}") {
				$depth = $depth + 1
			} else if $depth == 0 and here == Punct(",") {
				$commas = $commas + 1
			} else if here == Punct("(") or here == Punct("[") or here == Punct("{") {
				if $depth == 0 {
					if here != Punct("(") {
						return NotPassed
					}
					callee = kind($index.minus_saturated(1))
					member = kind($index.minus_saturated(2))
					is_method = member == Punct(".")
					is_new = member == Name("new")
					is_value = KavaCostCheck.callee_at(judging, $index.minus_saturated(1)) == Value
					statements = ["if", "while", "for", "switch", "catch", "return", "typeof"]
					is_named_value = |word| {
						is_plain = is_value and !is_method
						is_plain and !KavaCostCheck.is_value_word(statements, word)
					}
					return match callee {
						Name(word) if is_method and KavaCost.is_costed_method(word) => Builtin(word)
						Name(word) if is_named_value(word) => Opaque
						Name(word) if is_new and KavaCost.constructors.contains(word) => Builtin("")
						# A constructor the table doesn't price (`new Array(k)`) is
						# refused where it is written, as unpriced.
						Name(_) if is_new => Refused
						Name(word) if KavaCostCheck.is_value_word(statements, word) => NotPassed
						Name(word) if KavaCost.constant_functions.contains(word) => Builtin("")
						Name(word) if !is_method and !is_new => Declared(word, $commas)
						# Parentheses round the value alone, `f((x))`: what they stand in.
						Punct(word) if word != ")" and word != "]" and $commas == 0 => {
							KavaCostCheck.call_of_argument(judging, $index)
						}
						_ => Opaque
					}
				}
				$depth = $depth - 1
			}
		}
		NotPassed
	}

	## Whether a loop's floor is at least 0, so it runs no more trips than
	## its bound, by `is_at_least_zero`, the one rule: an up-counter's or a
	## halving's `lo`'s start, its declaration's value in the bindings
	## (`Started`), or a down-loop's bound, read from its test in the
	## bindings (`Below`).
	is_floored : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		floor : [Started(KavaBindings.Variable), Below(Ast.Expression)],
	} -> Bool
	is_floored = |judging, { owner, floor }| match floor {
		Started(variable) => {
			facts = KavaBindings.facts_of(judging.bindings, variable)
			match facts.writes.first() {
				Ok({ assigned: Given(start), .. }) => KavaCostCheck.is_at_least_zero(
					judging,
					{
						owner,
						term: start,
						seen: Set.empty().insert(KavaBindings.key_of(variable)),
					},
				)
				_ => False
			}
		}
		Below(bound) => KavaCostCheck.is_at_least_zero(
			judging,
			{ owner, term: bound, seen: Set.empty() },
		)
	}

	## The bound a down-loop's test holds its counter above, `e` of `i > e`,
	## `i >= e`, `e < i` or `e <= i`; or none.
	down_floor : Ast.Expression, Str -> Try(Ast.Expression, [Untested])
	down_floor = |test, counter| match test {
		Binary(
			Greater,
			Name(name, _, _),
			floor,
			_,
		) if name == counter => Ok(floor)
		Binary(
			GreaterOrEqual,
			Name(name, _, _),
			floor,
			_,
		) if name == counter => Ok(floor)
		Binary(
			Less,
			floor,
			Name(name, _, _),
			_,
		) if name == counter => Ok(floor)
		Binary(
			LessOrEqual,
			floor,
			Name(name, _, _),
			_,
		) if name == counter => Ok(floor)
		_ => Err(Untested)
	}

	## Whether a value is at least 0, or NaN, which runs a loop no trips:
	## a number at least 0; an array's or a string's length (KavaLengths); a name
	## (`is_name_at_least_zero`); `a + b`, both at least 0; or `a % b`, `a`
	## at least 0, whatever `b`, since JavaScript's `%` keeps the dividend's
	## sign (`7 % -3` is 1) and `a % 0` is NaN or an integer's trap. Nothing
	## else: not `-`, `*` or a division, whose sign is the divisor's too.
	## `seen` holds the variables on the way, so a value that reads its own
	## name (`const a = a + 1`) is refused. Its twins, KavaContracts.arithmetic's
	## `Remainder` and x86's LoweringBasics.integer_remainder, read ranges
	## after the type rules; this runs before them, on the bindings alone.
	is_at_least_zero : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		term : Ast.Expression,
		seen : Set(Str),
	} -> Bool
	is_at_least_zero = |judging, { owner, term, seen }| match term {
		Number(number) => number >= 0
		Member(_, _, _) => KavaLengths.is_length(judging.flow.lengths, term)
		Name(name, _, at) => KavaCostCheck.is_name_at_least_zero(
			judging,
			{
				owner,
				place: KavaBindings.place_at(judging.bindings, { at, name }),
				seen,
			},
		)
		Binary(Add, left_side, right_side, _) => {
			is_left = KavaCostCheck.is_at_least_zero(judging, { owner, term: left_side, seen })
			is_left and KavaCostCheck.is_at_least_zero(judging, { owner, term: right_side, seen })
		}
		Binary(Remainder, dividend, _, _) => KavaCostCheck.is_at_least_zero(
			judging,
			{ owner, term: dividend, seen },
		)
		_ => False
	}

	## Whether the variable a name stands for is at least 0 wherever it is
	## read: a parameter of the claimed function its body never writes,
	## whose own `requires` bounds it below (`parameter_floor`); a local
	## given one value, and never written again, that is at least 0; or the
	## counter of a `for` counting up (`is_up_counter`), from a start at
	## least 0, since its update only adds and nothing else writes it.
	is_name_at_least_zero : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		place : KavaBindings.NamePlace,
		seen : Set(Str),
	} -> Bool
	is_name_at_least_zero = |judging, { owner, place, seen }| {
		variable = match place {
			Bound(bound) => bound
			Free(_) => return False
		}
		key = KavaBindings.key_of(variable)
		if seen.contains(key) {
			return False
		}
		inner = seen.insert(key)
		facts = KavaBindings.facts_of(judging.bindings, variable)
		match (facts.origin, facts.writes) {
			(Parameter, _) => KavaCostCheck.parameter_floor(judging, { owner, place }) != Unbounded
			(Local, [{ assigned: Given(value), .. }]) => KavaCostCheck.is_at_least_zero(
				judging,
				{ owner, term: value, seen: inner },
			)
			(Local, [{ assigned: Given(start), .. }, _]) => {
				is_counter = KavaCostCheck.is_up_counter(judging, { owner, variable })
				is_counter and KavaCostCheck.is_at_least_zero(
					judging,
					{ owner, term: start, seen: inner },
				)
			}
			_ => False
		}
	}

	## Whether a variable is the counter a `for` in the claimed function
	## declares, `for (let i = s; ...; i++)`, stepping it up by `++`, `+= k`
	## (`k` a number of at least 1, or a parameter its `requires` proves at
	## least 1) or a doubling: so wherever it is read it is at least its
	## start. Its writes, the declaration and the update alone, are the
	## caller's to count.
	is_up_counter : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		variable : KavaBindings.Variable,
	} -> Bool
	is_up_counter = |judging, { owner, variable }| {
		reader = judging.reader
		kind = |at| KavaState.token_at(reader, at).kind
		name = KavaBindings.facts_of(judging.bindings, variable).name
		for body in KavaCostCheck.items_within(
			judging.index.bodies,
			{ key: |body| body.first, span: owner.span },
		) {
			keyword = KavaCostCheck.keyword_of(judging.index, body)
			is_for = kind(keyword) == Name("for") and kind(keyword + 1) == Punct("(")
			pieces = if is_for {
				KavaCostCheck.head_pieces(reader, keyword)
			} else {
				[]
			}
			match pieces {
				[
					init,
					_,
					update,
				] if kind(init.first) == Name("let") and kind(init.first + 1) == Name(name) => {
					if KavaCostCheck.token_place(judging, init.first + 1) == Bound(variable) {
						return match KavaCostCheck.step_of(reader, update) {
							Ok({ counter, up: True, by }) if counter == name => match by {
								ByNumber => True
								Doubled => True
								ByName(at) => {
									stepped = KavaCostCheck.token_place(judging, at)
									KavaCostCheck.parameter_floor(
										judging,
										{ owner, place: stepped },
									) == AtLeastOne
								}
							}
							_ => False
						}
					}
				}
				_ => {}
			}
		}
		False
	}

	## A floor kava can't prove at least 0: its text, whether it is one
	## parameter its function never writes (which a `requires` can bound
	## below), and which end of its loop it is: the start a loop counts up
	## from, or the bound a down-loop counts down to.
	Unfloored : {
		floor : Str,
		is_parameter : Bool,
		way : [From, DownTo],
	}

	## What a refusal says of a floor kava can't prove at least 0.
	floor_fault : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		range : KavaCostCheck.Span,
		way : [From, DownTo],
	} -> KavaCostCheck.Unfloored
	floor_fault = |judging, { owner, range, way }| {
		inner = KavaCostCheck.inside_parens(judging.reader, range)
		is_word = inner.past == inner.first + 1
		place = KavaCostCheck.token_place(judging, inner.first)
		{
			floor: KavaState.one_line(judging.reader, inner),
			is_parameter: is_word and KavaCostCheck.is_unwritten_parameter(
				judging,
				{ owner, place },
			),
			way,
		}
	}

	## The pieces of a `for`'s head at `keyword`, split at its `;`s outside
	## brackets: one for a `for ... of`, three for a counting loop.
	head_pieces : KavaState.State, U64 -> List(KavaCostCheck.Span)
	head_pieces = |reader, keyword| {
		head_past = KavaState.past_closing(reader, keyword + 1).minus_saturated(1)
		head = { first: keyword + 2, past: head_past }
		KavaCostCheck.split_spans_at(reader, { span: head, separators: [";"] })
	}

	## What the name at token `at` stands for in the bindings.
	token_place : KavaCostCheck.Judging, U64 -> KavaBindings.NamePlace
	token_place = |judging, at| {
		here = KavaState.token_at(judging.reader, at)
		name = match here.kind {
			Name(word) => word
			_ => ""
		}
		KavaBindings.place_at(
			judging.bindings,
			{ at: { line: here.line, column: here.column }, name },
		)
	}

	## Whether a name stands for a parameter of the claimed function that
	## its body never writes.
	is_unwritten_parameter : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		place : KavaBindings.NamePlace,
	} -> Bool
	is_unwritten_parameter = |judging, { owner, place }| match place {
		Bound(variable) => {
			is_own = variable.scope == owner.serial and variable.index < owner.parameters.len()
			is_own and owner.serial != 0 and KavaBindings.facts_of(
				judging.bindings,
				variable,
			).writes.is_empty()
		}
		Free(_) => False
	}

	## What the claimed function's own `requires` proves of the parameter a
	## name stands for from below, when it is a parameter the body never
	## writes: at least 1 (`k >= 1`, `1 <= k`, `k > 0`, `0 < k`), at least 0
	## (`k >= 0`, `0 <= k`), or nothing.
	parameter_floor : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		place : KavaBindings.NamePlace,
	} -> [AtLeastOne, AtLeastZero, Unbounded]
	parameter_floor = |judging, { owner, place }| {
		name = match place {
			Bound(variable) if KavaCostCheck.is_unwritten_parameter(judging, { owner, place }) => {
				KavaBindings.facts_of(judging.bindings, variable).name
			}
			_ => return Unbounded
		}
		conjuncts = KavaCostCheck.own_conjuncts(judging.reader, owner)
		ones = ["${name}>=1", "1<=${name}", "${name}>0", "0<${name}"]
		zeros = ["${name}>=0", "0<=${name}"]
		if conjuncts.any(|conjunct| ones.contains(conjunct)) {
			AtLeastOne
		} else if conjuncts.any(|conjunct| zeros.contains(conjunct)) {
			AtLeastZero
		} else {
			Unbounded
		}
	}

	## The conjuncts of the claimed function's own `requires` clauses with
	## no `||`, each with its spaces out (`0<=k`); none for a function the
	## bindings don't place.
	own_conjuncts : KavaState.State, KavaCostCheck.Owner -> List(Str)
	own_conjuncts = |reader, owner| {
		is_own = |contracted| {
			here = KavaState.token_at(reader, contracted.site)
			Ok({ line: here.line, column: here.column }) == owner.at
		}
		contracted = match reader.contracted_functions.find_first(is_own) {
			Ok(match_found) if owner.serial != 0 => match_found
			_ => return []
		}
		var $conjuncts = []
		for clause in contracted.clauses {
			text = KavaCostSize.without_spaces(clause.text)
			if clause.word == Requires and !text.contains("||") {
				$conjuncts = $conjuncts.concat(Str.split_on(text, "&&"))
			}
		}
		$conjuncts
	}

	## A `for` loop's update that steps one counter: up (`i++`, `++i`, `i +=
	## k`, or a doubling's `w *= 2` and `w = w * 2`) or down (`i--`, `--i`,
	## `i -= k`), `k` a number of at least 1 or a name (`ByName`, its token).
	## A doubling (`Doubled`) must start at a number of at least 1.
	step_of : KavaState.State,
	KavaCostCheck.Span -> Try(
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
			Number(value) if value >= 1 => Ok(ByNumber)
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
		init : KavaCostCheck.Span,
		counter : Str,
	} -> Try(KavaCostCheck.Span, [Unjudged])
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
		pieces = KavaCostCheck.split_spans_at(reader, { span: init, separators: [","] })
		if kind(equals) != Punct("=") or pieces.len() != 1 or equals + 1 >= init.past {
			Err(Unjudged)
		} else {
			Ok({ first: equals + 1, past: init.past })
		}
	}

	## The tokens of a walking builtin's receiver, the method named at
	## `index` (after its `.`): back over names, `.`, calls and indexes.
	receiver_range : KavaState.State, U64 -> KavaCostCheck.Span
	receiver_range = |reader, index| {
		kind = |at| KavaState.token_at(reader, at).kind
		past = index.minus_saturated(1)
		var $at = past.minus_saturated(1)
		var $going = True
		while $going {
			here = kind($at)
			if here == Punct(")") or here == Punct("]") {
				open = KavaCostCheck.opening_of(reader, $at)
				before = kind(open.minus_saturated(1))
				is_applied = match before {
					Name(word) => !KavaCostCheck.value_keywords.contains(word)
					Punct(")") => True
					Punct("]") => True
					_ => False
				}
				if is_applied and open > 0 {
					# The callee or the indexed value, read on.
					$at = open - 1
				} else {
					$at = open
					$going = KavaCostCheck.is_dotted(reader, $at)
					$at = if $going {
						$at - 2
					} else {
						$at
					}
				}
			} else {
				$going = KavaCostCheck.is_dotted(reader, $at)
				$at = if $going {
					$at - 2
				} else {
					$at
				}
			}
		}
		{ first: $at, past: past }
	}

	## Whether a `.` or `?.` stands before the token at `at`, with a value
	## before it.
	is_dotted : KavaState.State, U64 -> Bool
	is_dotted = |reader, at| {
		dotted = KavaState.token_at(reader, at.minus_saturated(1)).kind
		at >= 2 and (dotted == Punct(".") or dotted == Punct("?."))
	}

	## The words before a bracket that begin a value rather than call one.
	value_keywords : List(Str)
	value_keywords = [
		"return",
		"of",
		"in",
		"typeof",
		"case",
		"new",
		"await",
		"else",
		"do",
		"void",
		"delete",
		"yield",
	]

	## A span without the parentheses round all of it, `((ys))` as `ys`.
	inside_parens : KavaState.State, KavaCostCheck.Span -> KavaCostCheck.Span
	inside_parens = |reader, span| {
		var $span = span
		while KavaState.token_at(reader, $span.first).kind == Punct("(") and KavaState.past_closing(
			reader,
			$span.first,
		) == $span.past and $span.past >= $span.first + 2 {
			$span = { first: $span.first + 1, past: $span.past - 1 }
		}
		$span
	}

	## The names an expression's size comes from: a value of one of
	## `value_source`'s shapes (`ys`, `ys.length`, `ys.slice(...)`), in any
	## parentheses, or a sum or difference of those and integer literals
	## (`xs.length - 1`). Anything else can't be traced.
	size_roots : KavaState.State,
	KavaCostCheck.Span -> Try(
		List(
			{
				name : Str,
				lengthed : Bool,
				at : U64,
			},
		),
		[Unresolved],
	)
	size_roots = |reader, range| {
		inner = KavaCostCheck.inside_parens(reader, range)
		if inner.past <= inner.first {
			return Err(Unresolved)
		}
		# An integer conversion keeps its value, or traps: `toI32(xs.length)`
		# is the size `xs.length` is.
		is_conversion = match KavaState.token_at(reader, inner.first).kind {
			Name(word) => word == "toI32" or word == "toI64"
			_ => False
		}
		is_called = KavaState.token_at(reader, inner.first + 1).kind == Punct("(")
		if is_conversion and is_called and KavaState.past_closing(
			reader,
			inner.first + 1,
		) == inner.past {
			return KavaCostCheck.size_roots(
				reader,
				{ first: inner.first + 2, past: inner.past - 1 },
			)
		}
		match KavaCostCheck.value_source(reader, inner) {
			Ok(source) => return Ok([source])
			Err(Fresh) => {}
		}
		terms = KavaCostCheck.split_spans_at(reader, { span: inner, separators: ["+", "-"] })
		if terms.len() < 2 {
			return Err(Unresolved)
		}
		var $roots = []
		for term in terms {
			is_number = match KavaState.token_at(reader, term.first).kind {
				Number(_) => term.past == term.first + 1
				_ => False
			}
			if !is_number {
				$roots = $roots.concat(KavaCostCheck.size_roots(reader, term)?)
			}
		}
		Ok($roots)
	}

	## The first size an expression reaches that the claim doesn't bound,
	## with the root it came through; none when every one is bounded; or,
	## when the expression or a local on its way can't be traced, why.
	loose_size : KavaCostCheck.Judging,
	{
		range : KavaCostCheck.Span,
		lengthed : Bool,
		size : KavaCostSize.ClaimSize,
		costed : KavaState.Costed,
		owner : KavaCostCheck.Owner,
	} -> Try(
		{
			root : Str,
			held : KavaCostCheck.SizeSource,
			lengthed : Bool,
		},
		[Bounded, Unresolved(Str), Overgrown(KavaCostCheck.GrowthFault)],
	)
	loose_size = |judging, found| {
		reader = judging.reader
		claimed_words = KavaCostSize.summed_roots(found.size)
		roots = match KavaCostCheck.size_roots(reader, found.range) {
			Ok(traced) => traced
			Err(Unresolved) => return Err(Unresolved(""))
		}
		for root in roots {
			here = KavaState.token_at(reader, root.at)
			place = KavaBindings.place_at(
				judging.bindings,
				{ at: { line: here.line, column: here.column }, name: root.name },
			)
			reached = match KavaCostCheck.reached_arrays(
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
				is_loose = KavaCostCheck.is_unbounded(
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
	callee_unnamed : KavaCostCheck.Judging,
	{
		point : KavaCostCheck.Point,
		callee : Str,
		size : KavaCostSize.ClaimSize,
		costed : KavaState.Costed,
		owner : KavaCostCheck.Owner,
	} -> Try(Str, [Named])
	callee_unnamed = |judging, found| {
		reader = judging.reader
		callee_sized = match KavaCostCheck.summary_of(judging, found.callee) {
			Ok(Claimed(claim)) => match claim.over {
				Over({ size, .. }) => size
				Constant => return Err(Named)
			}
			Ok(Inferred(_, _)) => return KavaCostCheck.unclaimed_unnamed(judging, found)
			_ => return Err(Named)
		}
		if KavaCostCheck.is_free(found.point.degree) {
			return Err(Named)
		}
		if KavaState.token_at(reader, found.point.index + 1).kind != Punct("(") {
			line = KavaState.token_at(reader, found.point.index).line.to_str()
			handed = "`${found.callee}` at line ${line} is handed on as a value"
			unread = "so kava can't read the arguments its claim's size is given"
			return Ok("${handed}, ${unread}: call it by name")
		}
		pairing = KavaCostCheck.passed_arguments(
			reader,
			{ index: found.point.index, callee: found.callee },
		)
		closed = pairing.past
		callee_words = KavaCostSize.roots(callee_sized)
		for { parameter, argument } in pairing.passed {
			is_sized = parameter != "" and callee_words.contains(parameter)
			if is_sized {
				is_length = KavaCostSize.is_length(callee_sized, parameter)
				looked = KavaCostCheck.loose_size(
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
							KavaCostCheck.callee_text(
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
						call = KavaState.one_line(
							reader,
							{ first: found.point.index, past: closed },
						)
						line = KavaState.token_at(reader, found.point.index).line.to_str()
						passed = KavaState.one_line(reader, argument)
						claimed = found.size.text
						traced = "kava can't trace it to a size the claim `${claimed}` names"
						passes = "`${call}` at line ${line} passes `${passed}`"
						head = "${passes} for `${parameter}`${why}"
						return Ok("${head}, so ${traced}: pass a parameter or a local by name")
					}
					Err(Overgrown(fault)) => {
						call = KavaState.one_line(
							reader,
							{ first: found.point.index, past: closed },
						)
						line = KavaState.token_at(reader, found.point.index).line.to_str()
						passed = KavaState.one_line(reader, argument)
						passes = "`${call}` at line ${line} passes `${passed}`"
						walks = "${passes} for `${parameter}`"
						return Ok(
							KavaCostCheck.overgrown_text({ walks, fault, sized: found.size.text }),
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
	unclaimed_unnamed : KavaCostCheck.Judging,
	{
		point : KavaCostCheck.Point,
		callee : Str,
		size : KavaCostSize.ClaimSize,
		costed : KavaState.Costed,
		owner : KavaCostCheck.Owner,
	} -> Try(Str, [Named])
	unclaimed_unnamed = |judging, found| {
		reader = judging.reader
		line = KavaState.token_at(reader, found.point.index).line.to_str()
		reached = "`${found.callee}` at line ${line}, which has no cost claim"
		walks = match KavaCostCheck.call_walks(
			judging,
			{ point: found.point, callee: found.callee },
		) {
			Ok(passed) => passed
			Err(Unbounded(why)) => {
				return Ok("${reached}, can't be bounded by the claim `${found.size.text}`: ${why}")
			}
		}
		for walk in walks {
			passed = KavaState.one_line(reader, walk.range)
			looked = KavaCostCheck.loose_size(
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
						KavaCostCheck.overgrown_text({
							walks: head,
							fault,
							sized: found.size.text,
						}),
					)
				}
				Ok(loose) => {
					held = loose.held
					term = KavaCostCheck.size_term(held.name, loose.lengthed)
					named = "which the claim's size `${found.size.text}` doesn't name"
					unnamed = "its size `${term}`, ${named}"
					claimed = KavaCostCheck.claimed_degree(found.costed.claim) ?? found.point.degree
					word = KavaCostCheck.degree_word(claimed)
					parameters = KavaCostCheck.parameters_of(reader, found.costed.name)
					fix = if held.is_inner_parameter {
						KavaCostCheck.inner_parameter_fix(held.name)
					} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
						KavaCostCheck.unparameterized_fix(held.name)
					} else {
						claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
						required = KavaCostCheck.required_fix(
							term,
							{ size: found.size, parameters },
						)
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
	callee_text : KavaCostCheck.Judging,
	{
		found : {
			point : KavaCostCheck.Point,
			callee : Str,
			size : KavaCostSize.ClaimSize,
			costed : KavaState.Costed,
			owner : KavaCostCheck.Owner,
		},
		parameter : Str,
		source : { name : Str, lengthed : Bool },
		held : KavaCostCheck.SizeSource,
		callee_sized : KavaCostSize.ClaimSize,
	} -> Str
	callee_text = |judging, { found, parameter, source, held, callee_sized }| {
		reader = judging.reader
		is_length = KavaCostSize.is_length(callee_sized, parameter)
		lengthed = held.lengthed or source.lengthed or is_length
		term = KavaCostCheck.size_term(held.name, lengthed)
		closed = KavaState.past_closing(reader, found.point.index + 1)
		call = KavaState.one_line(reader, { first: found.point.index, past: closed })
		line = KavaState.token_at(reader, found.point.index).line.to_str()
		held_line = KavaCostCheck.source_line(held.line, { before: ", line ", after: "" })
		through = if held.name == source.name {
			""
		} else {
			" (`${source.name}` holds `${held.name}`${held_line})"
		}
		theirs = KavaCostCheck.size_term(parameter, is_length)
		claimed = KavaCostCheck.claimed_degree(found.costed.claim) ?? found.point.degree
		word = KavaCostCheck.degree_word(claimed)
		called = "`${call}` at line ${line} walks `${term}`"
		walks = "${called}, its claim's `${theirs}` at this call${through}"
		unnamed = "which the claim's size `${found.size.text}` doesn't name"
		claim_fix = "claim `cost ${word}(${found.size.text} + ${term})`"
		parameters = KavaCostCheck.parameters_of(reader, found.costed.name)
		required = KavaCostCheck.required_fix(term, { size: found.size, parameters })
		fix = if held.is_inner_parameter {
			KavaCostCheck.inner_parameter_fix(held.name)
		} else if KavaCostSize.summed_roots(found.size).contains(held.name) {
			KavaCostCheck.unparameterized_fix(held.name)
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
		held : KavaCostCheck.SizeSource,
		lengthed : Bool,
		claimed_words : List(Str),
		owner : KavaCostCheck.Owner,
	} -> Bool
	is_unbounded = |reader, found| {
		held = found.held
		is_named = held.is_parameter and found.claimed_words.contains(held.name)
		is_bounded = held.is_parameter and !held.is_written and !found.lengthed
		is_required = is_bounded and KavaCostCheck.is_required_below(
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
		owner : KavaCostCheck.Owner,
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
		KavaCostCheck.own_conjuncts(reader, found.owner).any(is_below)
	}

	## A size as a claim writes it: an array's length, or a bound's name.
	size_term : Str, Bool -> Str
	size_term = |name, lengthed|
		if lengthed {
			"${name}.length"
		} else {
			name
		}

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
		owner : KavaCostCheck.Owner,
		# Whether the size asked for is an item's or an element's of it.
		element : Bool,
	} -> Try(
		List(KavaCostCheck.SizeSource),
		[
			Untracked(Str),
			Itemed(Str),
			Overgrown(KavaCostCheck.GrowthFault),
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
			next = $waiting.last() ?? crash "KavaCostCheck.reached_arrays: one waiting"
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
							$grown_fault = KavaCostCheck.fresh_growth(
								bindings,
								{ variable, facts, element: next.element },
							)
						}
						# A value written from itself again each trip of a loop
						# grows past any size; one that reaches outside the
						# function is refused as untraced below, so this is said
						# only when its lineage is fresh.
						if self_why != "" and $self_grown == "" {
							$self_grown = KavaCostCheck.looped_self_write(facts, self_why)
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
									for source in KavaCostCheck.counted_sources(counted)? {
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
								is_item = KavaCostCheck.is_item_store(store)
								is_kept = KavaCostCheck.keeping_methods.contains(store.method)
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
			_ if $self_grown != "" => Err(
				Overgrown({ why: $self_grown, fix: KavaCostCheck.once_a_trip }),
			)
			_ => Ok($outside)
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
	} -> Try(KavaCostCheck.GrowthFault, [Bounded])
	fresh_growth = |bindings, { variable, facts, element }| {
		# The measured local and every local that may be its value itself.
		var $aliases = [{ variable, facts, via: "" }]
		var $seen = Set.empty().insert(variable)
		var $at = 0
		while $at < $aliases.len() {
			why = "KavaCostCheck.fresh_growth: an index below the length"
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
				KavaCostCheck.item_growth(alias.facts)
			} else {
				KavaCostCheck.length_growth(
					bindings,
					{ variable: alias.variable, facts: alias.facts },
				)
			}
			match fault {
				Ok(found) if alias.via == "" => return Ok(found)
				Ok(found) => {
					root = facts.name
					allowed = KavaCostCheck.allowed_growth(root)
					fix = "never grow `${root}` through an alias; ${allowed}"
					return Ok({ why: "${alias.via}, and ${found.why}", fix })
				}
				Err(Bounded) => {}
			}
		}
		Err(Bounded)
	}

	## The methods that change their array but never lengthen it: they
	## reorder, overwrite or shorten it.
	ungrowing_methods : List(Str)
	ungrowing_methods = ["sort", "reverse", "fill", "pop", "shift", "copyWithin"]

	## Whether a store is into an item of its local (KavaBindings.StoreForm).
	is_item_store : KavaBindings.Store -> Bool
	is_item_store = |store| match store.form {
		Item => True
		_ => False
	}

	## Why a measured fresh array may pass n, and what to do (`fix`).
	GrowthFault : { why : Str, fix : Str }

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
	item_growth : KavaBindings.VariableFacts -> Try(KavaCostCheck.GrowthFault, [Bounded])
	item_growth = |facts| {
		for store in facts.stores {
			is_kept = KavaCostCheck.keeping_methods.contains(store.method)
			if KavaCostCheck.is_item_store(store) and !is_kept {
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
	## allow-list KavaCostCheck.fresh_growth states, else `Bounded`.
	length_growth : KavaBindings.Bindings,
	{
		variable : KavaBindings.Variable,
		facts : KavaBindings.VariableFacts,
	} -> Try(KavaCostCheck.GrowthFault, [Bounded])
	length_growth = |bindings, { variable, facts }| {
		name = facts.name
		allowed = KavaCostCheck.allowed_growth(name)
		older = KavaCostCheck.once_a_trip
		var $grown = False
		for store in facts.stores {
			at_line = "at line ${store.line.to_str()}"
			counted = match store.form {
				Item => Free
				OnePush(_) => Counted("is grown by `push`")
				Method if KavaCostCheck.keeping_methods.contains(store.method) => Free
				Method if KavaCostCheck.ungrowing_methods.contains(store.method) => Free
				# Run once, a spread adds the size of what it spreads, which
				# its own walk prices.
				Method if store.method == "push" and KavaCostCheck.trips_past_reset(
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
					if KavaCostCheck.is_at_length(bindings, { key, variable }) {
						Counted("is written by index")
					} else if KavaCostCheck.is_below_length(bindings, { key, variable }) {
						# An overwrite keeps the length but may grow an item (a
						# string doubled), which no trace follows: only arrays of
						# numbers and booleans are overwritten freely.
						if KavaCostCheck.has_scalar_items(
							bindings,
							{ variable, facts, overwrite: stored },
						) {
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
						return Ok({
							why: "`${name}` is written by index ${at_line} ${unproved}",
							fix,
						})
					}
				}
			}
			match counted {
				Free => {}
				Counted(stored) => {
					$grown = True
					grown = "`${name}` ${stored}"
					trips = KavaCostCheck.trips_past_reset(facts, store.loops)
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
		holds = if KavaCostCheck.is_scalar(facts) {
			[]
		} else {
			facts.holds
		}
		for hold in holds {
			at_line = "at line ${hold.line.to_str()}"
			held = match hold.how {
				InLiteral => Ok("is held in an array or an object written out ${at_line}")
				WrittenInto => Ok("is stored into another value ${at_line}")
				StoredBy(method) if KavaCostCheck.keeping_methods.contains(method) => Err(Kept)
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
			Given(Number(_)) => True
			Given(Text(_)) => True
			Given(Boolean(_)) => True
			Given(Binary(_, _, _, _)) => True
			Given(Unary(_, _, _)) => True
			Given(Template(_, _)) => True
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

	## Whether the tokens `x[i]` at `array` and `index` write below `x`'s
	## length: `i` the counter of `for (let i = start; i < x.length; i++)`,
	## as KavaCostCheck.is_below_length reads it, so the write never lengthens
	## `x`.
	is_counter_index : KavaCostCheck.Judging, { array : U64, index : U64 } -> Bool
	is_counter_index = |judging, { array, index }| {
		named = |at| {
			token = KavaState.token_at(judging.reader, at)
			match token.kind {
				Name(word) => {
					placed = { line: token.line, column: token.column }
					Ok({
						word,
						place: KavaBindings.place_at(judging.bindings, { at: placed, name: word }),
						at: placed,
					})
				}
				_ => Err(Unnamed)
			}
		}
		match (named(array), named(index)) {
			(Ok(arrayed), Ok(counter)) => match arrayed.place {
				Bound(variable) => KavaCostCheck.is_below_length(
					judging.bindings,
					{ key: Name(counter.word, Unresolved, counter.at), variable },
				)
				Free(_) => False
			}
			_ => False
		}
	}

	## Whether every value put into an array is a number or a boolean, as
	## KavaCostCheck.is_numeric reads it: each item of each literal it is
	## given, each value pushed one at a time, and `overwrite`, the value
	## asked about. Any other store or write is not.
	has_scalar_items : KavaBindings.Bindings,
	{
		variable : KavaBindings.Variable,
		facts : KavaBindings.VariableFacts,
		overwrite : Ast.Expression,
	} -> Bool
	has_scalar_items = |bindings, { variable, facts, overwrite }| {
		numeric = |tree| KavaCostCheck.is_numeric(bindings, { tree, variable })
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
					is_kept = KavaCostCheck.keeping_methods.contains(store.method)
					is_kept or KavaCostCheck.ungrowing_methods.contains(store.method)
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
		Number(_) => True
		Boolean(_) => True
		Unary(_, operand, _) => KavaCostCheck.is_numeric(bindings, { tree: operand, variable })
		Binary(Less, _, _, _) => True
		Binary(LessOrEqual, _, _, _) => True
		Binary(Greater, _, _, _) => True
		Binary(GreaterOrEqual, _, _, _) => True
		Binary(_, left_side, right_side, _) => {
			is_left = KavaCostCheck.is_numeric(bindings, { tree: left_side, variable })
			is_left and KavaCostCheck.is_numeric(bindings, { tree: right_side, variable })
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
					Given(Number(_)) => True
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
					Given(Number(_)) => True
					_ => False
				}
				writes.len() == 2 and writes.any(is_bounded) and writes.any(is_start)
			}
			Free(_) => False
		}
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
				(Given(value), InLoop) if KavaCostCheck.is_number_step(value, facts.name) => {}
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
			Number(_),
			_,
		) => read == name
		Binary(
			Subtract,
			Name(read, _, _),
			Number(_),
			_,
		) => read == name
		Binary(
			Add,
			Number(_),
			Name(read, _, _),
			_,
		) => read == name
		_ => False
	}

	## The fault for a walk of a local whose size may pass n
	## (KavaCostCheck.fresh_growth): what it walks, why, and what to do.
	overgrown_text : {
		walks : Str,
		fault : KavaCostCheck.GrowthFault,
		sized : Str,
	} -> Str
	overgrown_text = |{ walks, fault, sized }| {
		past = "so its size may pass n, past what the claim `${sized}` bounds"
		"${walks}, and ${fault.why}, ${past}: ${fault.fix}"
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
			By(size) => KavaCostCheck.traced_trips(
				KavaBindings.size_sources(size),
				{ name, at_line },
			)
			LengthOf(array) => KavaCostCheck.traced_trips(
				KavaBindings.length_sources(array),
				{ name, at_line },
			)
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

	## A reached array's line as a fault says it, between `before` and
	## `after`; nothing for the name itself, which needs no line.
	source_line : KavaCostCheck.SourceLine, { before : Str, after : Str } -> Str
	source_line = |reached, { before, after }| match reached {
		Itself => ""
		DeclaredAt(line) => "${before}${line.to_str()}${after}"
	}

	## The array a value's size is of, when the value is one of the shapes
	## that keep it: the array itself (`ys`), its length (`ys.length`), or a
	## copy no longer than it (`ys.slice(...)`, `ys.map(...)`,
	## `ys.filter(...)`). Any other value is fresh.
	value_source : KavaState.State,
	KavaCostCheck.Span -> Try(
		{
			name : Str,
			lengthed : Bool,
			at : U64,
		},
		[Fresh],
	)
	value_source = |reader, value| {
		kind = |at| KavaState.token_at(reader, at).kind
		match kind(value.first) {
			Name(source) if KavaCostSize.is_word(source) => {
				is_member = kind(value.first + 1) == Punct(".")
				is_length = is_member and kind(value.first + 2) == Name("length")
				method = kind(value.first + 2)
				is_copy = method == Name("slice") or method == Name("map")
				is_narrowing = is_copy or method == Name("filter")
				is_called = is_member and is_narrowing and kind(value.first + 3) == Punct("(")
				if value.past == value.first + 1 {
					Ok({
						name: source,
						lengthed: False,
						at: value.first,
					})
				} else if is_length and value.past == value.first + 3 {
					Ok({
						name: source,
						lengthed: True,
						at: value.first,
					})
				} else if is_called and KavaState.past_closing(
					reader,
					value.first + 3,
				) == value.past {
					Ok({
						name: source,
						lengthed: False,
						at: value.first,
					})
				} else {
					Err(Fresh)
				}
			}
			_ => Err(Fresh)
		}
	}

	## An argument or a parameter without its hold, `own xs` as `xs`.
	bare : KavaState.State, KavaCostCheck.Span -> KavaCostCheck.Span
	bare = |reader, piece| {
		held = match KavaState.token_at(reader, piece.first).kind {
			Name(word) => word == "own" or word == "lent" or word == "inout"
			_ => False
		}
		if held and piece.first + 1 < piece.past {
			{ first: piece.first + 1, past: piece.past }
		} else {
			piece
		}
	}

	## A span's pieces by their tokens, split at each separator outside
	## brackets: a list's items at `,`, a sum's terms at `+` and `-`.
	split_spans_at : KavaState.State,
	{
		span : KavaCostCheck.Span,
		separators : List(Str),
	} -> List(KavaCostCheck.Span)
	split_spans_at = |reader, { span, separators }| {
		var $pieces = []
		var $start = span.first
		var $depth = 0
		var $at = span.first
		while $at < span.past {
			kind = KavaState.token_at(reader, $at).kind
			$depth = match kind {
				Punct("(") => $depth + 1
				Punct("[") => $depth + 1
				Punct("{") => $depth + 1
				TemplateHead(_) => $depth + 1
				Punct(")") => $depth.minus_saturated(1)
				Punct("]") => $depth.minus_saturated(1)
				Punct("}") => $depth.minus_saturated(1)
				TemplateTail(_) => $depth.minus_saturated(1)
				_ => $depth
			}
			is_separator = match kind {
				Punct(text) => separators.contains(text)
				_ => False
			}
			if is_separator and $depth == 0 {
				$pieces = $pieces.append({ first: $start, past: $at })
				$start = $at + 1
			}
			$at = $at + 1
		}
		if span.past > $start {
			$pieces.append({ first: $start, past: span.past })
		} else {
			$pieces
		}
	}

	## A declared function's parameters' names, in order ("" for one that
	## isn't a name, a pattern or a rest), read from its `function NAME(`.
	parameters_of : KavaState.State, Str -> List(Str)
	parameters_of = |reader, callee| {
		kind = |at| KavaState.token_at(reader, at).kind
		first = match reader.functions.find_first(|declared| declared.name == callee) {
			Ok(declared) => declared.first
			Err(_) => return []
		}
		var $at = first
		var $found = False
		while !$found and $at > 0 {
			$at = $at - 1
			is_head = kind($at) == Name("function") and kind($at + 1) == Name(callee)
			$found = is_head and kind($at + 2) == Punct("(")
		}
		if !$found {
			return []
		}
		opened = $at + 2
		closed = KavaState.past_closing(reader, opened)
		pieces = KavaCostCheck.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		pieces.map(
			|piece| match KavaState.token_at(reader, KavaCostCheck.bare(reader, piece).first).kind {
				Name(word) => word
				_ => ""
			},
		)
	}

	## Whether two spans are a term `a - b` of a claim's size: each the
	## claimed function's own parameter (or its `.length`) by its binding,
	## never a local that shares the name.
	is_claimed_difference : KavaCostCheck.Judging,
	{
		size : KavaCostSize.ClaimSize,
		owner : KavaCostCheck.Owner,
		larger : KavaCostCheck.Span,
		smaller : KavaCostCheck.Span,
	} -> Bool
	is_claimed_difference = |judging, { size, owner, larger, smaller }| {
		size.terms.any(
			|term| match term {
				Difference(difference) => {
					larger_term = KavaCostSize.atom_text(difference.larger)
					is_larger = KavaCostCheck.is_own_term(
						judging,
						{ owner, range: larger, term: larger_term },
					)
					is_larger and KavaCostCheck.is_own_term(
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
	is_own_term : KavaCostCheck.Judging,
	{
		owner : KavaCostCheck.Owner,
		range : KavaCostCheck.Span,
		term : Str,
	} -> Bool
	is_own_term = |judging, { owner, range, term }| {
		reader = judging.reader
		inner = KavaCostCheck.inside_parens(reader, range)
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

	## What the loops round a point run, one inside the other.
	trips_of : List(KavaCostCheck.Repeat) -> KavaCostCheck.Degree
	trips_of = |enclosing_loops| {
		var $sum = KavaCostCheck.constant
		for repeat in enclosing_loops {
			$sum = KavaCostCheck.plus($sum, repeat.trips)
		}
		$sum
	}

	## The loops round a point, as a fault names them.
	loops_text : List(KavaCostCheck.Repeat) -> Str
	loops_text = |enclosing_loops| {
		lines = enclosing_loops.map(|repeat| repeat.line.to_str())
		last = match lines.last() {
			Ok(line) => line
			Err(_) => crash "KavaCostCheck.loops_text: a point inside no loop names none"
		}
		is_plain_one = |repeat| repeat.kind == Loop and repeat.trips == KavaCostCheck.linear
		is_plain = enclosing_loops.all(is_plain_one)
		if lines.len() == 1 and is_plain {
			"the loop at line ${last} runs n times"
		} else if is_plain {
			firsts = Str.join_with(lines.drop_last(1), ", ")
			"the loops at lines ${firsts} and ${last} run n times each, one inside the other,"
		} else {
			said = enclosing_loops.map(KavaCostCheck.repeat_text)
			Str.join_with(said, ", and inside it ")
		}
	}

	## One span that runs again, as a fault names it: a loop or a callback,
	## its line and how often it runs (a halving loop log n times, a sort's
	## comparator n log n times).
	repeat_text : KavaCostCheck.Repeat -> Str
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
		degree = KavaCostCheck.plus(KavaCostCheck.trips_of(found.enclosing_loops), point.degree)
		declared = KavaCostCheck.class_text(found.costed.claim)
		said = KavaCostCheck.point_text(judging, point)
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
		size = KavaCostCheck.size_text(judging.reader, { point: point, claim: found.costed.claim })
		fix = match KavaCostCheck.class_holding(degree) {
			Ok(class) => {
				word = KavaCostCheck.degree_word(class)
				if size == "size" {
					"claim `cost ${word}(...)` of the size it walks, or ${where_from}"
				} else {
					"claim `cost ${word}(${size})`, or ${where_from}"
				}
			}
			Err(PastQuadratic) => "no class past quadratic is enforced, so ${where_from}"
		}
		grown = KavaCostCheck.degree_word(degree)
		"${head}, so ${whole} can be ${grown}, not the declared ${declared}: ${fix}"
	}

	## The size a fix's claim is over: the claim's own, or for a `constant`
	## claim the size the point walks.
	size_text : KavaState.State, { point : KavaCostCheck.Point, claim : KavaState.Claim } -> Str
	size_text = |reader, found| match found.claim.over {
		Over({ size, .. }) => size.text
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
			Spread => KavaCostCheck.spread_size(reader, found.point.index)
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

	## The fault at a call the cost table doesn't price, in a claimed
	## function or in a function `within` that it calls ("" for none), by
	## its `call` there.
	unpriced_text : KavaCostCheck.Unpriced,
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

	## `push`, O(1) amortized, walks nothing, and `flatMap`, which the table
	## doesn't name, is no method it prices.
	expect {
		is_push_priced = !KavaCostCheck.walks_receiver("push") and KavaCost.is_costed_method("push")
		is_push_priced and !KavaCost.is_costed_method("flatMap")
	}

	## A degree is named by its class, and past cubic by its power.
	expect {
		fourth = { power: 4, logs: 0 }
		KavaCostCheck.degree_word(KavaCostCheck.quadratic) == "quadratic"
			and KavaCostCheck.degree_word(fourth) == "n^4"
	}

	## n log n is its own class, between linear and quadratic, and a loop
	## round a sort makes it quadratic times log n, past every class.
	expect {
		sorted_in_loop = KavaCostCheck.plus(KavaCostCheck.linear, KavaCostCheck.linearithmic)
		KavaCostCheck.degree_word(KavaCostCheck.linearithmic) == "linearithmic"
			and KavaCostCheck.is_past(KavaCostCheck.linearithmic, KavaCostCheck.linear)
			and KavaCostCheck.is_past(KavaCostCheck.quadratic, KavaCostCheck.linearithmic)
			and KavaCostCheck.class_holding(sorted_in_loop) == Err(PastQuadratic)
	}
}
