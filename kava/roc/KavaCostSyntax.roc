## This module holds the token shapes the static cost check reads
## (KavaCostCheck.roc): the reader's lists sorted by token (`Index`) and
## the binary searches over them, a value's span and its opener, a call's
## arguments and its callee, a receiver, a declaration's span, a size's
## roots, a claimed function's scope in the bindings (`owner_named`), and
## the lists of the cost table's methods by what they do to their receiver.

import js.Lexer
import KavaBindings
import KavaCost
import KavaCostSize
import KavaState
import KavaCostTypes

KavaCostSyntax :: [].{

	## The reader's lists sorted by token, made once a program.
	index_of : KavaState.State -> KavaCostTypes.Index
	index_of = |reader| {
		var $declared = Set.empty()
		for declared in reader.functions {
			$declared = $declared.insert(declared.name)
		}
		{
			uses: reader.uses.sort_with(|one, other| order_of(one.index, other.index)),
			sites: reader.sites.sort_with(|one, other| order_of(one.index, other.index)),
			bodies: reader.loop_bodies.sort_with(|one, other| order_of(one.first, other.first)),
			loops: reader.loops.sort_with(|one, other| order_of(one.first, other.first)),
			declared: $declared,
		}
	}

	## The position of the first item whose key is `target` or more, in a
	## list sorted by that key (its length when there is none).
	first_at : List(item), { key : item -> U64, target : U64 } -> U64
	first_at = |items, { key, target }| {
		var $low = 0
		var $high = items.len()
		while $low < $high {
			middle = $low + ($high - $low).div_trunc_by(2)
			item = items.get(middle) ?? crash "KavaCostSyntax.first_at: a position inside the list"
			if key(item) < target {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		$low
	}

	## The items of a sorted list whose key is inside a span.
	items_within : List(item), { key : item -> U64, span : KavaCostTypes.Span } -> List(item)
	items_within = |items, { key, span }| {
		first = KavaCostSyntax.first_at(items, { key, target: span.first })
		past = KavaCostSyntax.first_at(items, { key, target: span.past })
		items.sublist({ start: first, len: past.minus_saturated(first) })
	}

	uses_in : KavaCostTypes.Index, KavaCostTypes.Span -> List(KavaState.Use)
	uses_in = |index, span| KavaCostSyntax.items_within(index.uses, { key: |met| met.index, span })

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

	## The token a loop starts at: the innermost loop whose span holds its
	## body, the nearest one starting before it (the loops by their start).
	keyword_of : KavaCostTypes.Index, KavaState.LoopBody -> U64
	keyword_of = |index, body| {
		var $at = KavaCostSyntax.first_at(
			index.loops,
			{ key: |loop| loop.first, target: body.first },
		)
		while $at > 0 {
			$at = $at - 1
			loop = index.loops.get($at) ?? crash "KavaCostSyntax.keyword_of: a loop inside the list"
			if loop.past >= body.past {
				return loop.first
			}
		}
		body.first.minus_saturated(1)
	}

	## Whether a counted loop's test bounds its counter from above: `<` or
	## `<=`.
	is_bound : Lexer.TokenKind -> Bool
	is_bound = |kind| kind == Punct("<") or kind == Punct("<=")

	## Whether the `]` at `close` ends an array written out in place, not an
	## index (`xs[i]`), with no spread inside it.
	is_array_literal : KavaState.State, U64 -> Bool
	is_array_literal = |reader, close| {
		open = KavaCostSyntax.opening_of(reader, close)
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
	owner_named : KavaCostTypes.Judging,
	{
		span : KavaCostTypes.Span,
		name : Str,
	} -> KavaCostTypes.Owner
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

	is_writing : Lexer.TokenKind -> Bool
	is_writing = |kind| match kind {
		Punct(operator) => writing_operators.contains(operator)
		_ => False
	}

	## The tokens of a value from `first` to the `,`, `;` or closing bracket
	## that ends it.
	value_from : KavaState.State, U64 -> KavaCostTypes.Span
	value_from = |reader, first| { first, past: value_past(reader, first) }

	## The source a rest `...` at `at` copies, when it stands in a
	## destructuring pattern followed by `=` or `of`: the value after it,
	## and whether it copies each item of it (`each`, a loop's head, `for
	## (const [...rest] of grid)`) rather than the value itself.
	rest_source : KavaState.State, U64 -> Try({ span : KavaCostTypes.Span, each : Bool }, [NotRest])
	rest_source = |reader, at| {
		kind = |index| KavaState.token_at(reader, index).kind
		if kind(at) != Punct("...") {
			return Err(NotRest)
		}
		var $outer = at
		var $going = True
		while $going {
			match KavaCostSyntax.opener_of(reader, $outer) {
				Ok(open) if kind(open) == Punct("[") or kind(open) == Punct("{") => {
					closed = KavaState.past_closing(reader, open)
					if kind(closed) == Punct("=") or kind(closed) == Name("of") {
						return Ok({
							span: KavaCostSyntax.value_from(reader, closed + 1),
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

	## The builtin methods that store what they are given.
	storing_methods : List(Str)
	storing_methods = ["push", "unshift", "splice", "set", "add", "fill"]

	## Whether the bracket at `open` opens an array or object literal: a `[`
	## that indexes nothing, or a `{` where a value stands.
	is_literal_opener : KavaState.State, U64 -> Bool
	is_literal_opener = |reader, open| {
		kind = |index| KavaState.token_at(reader, index).kind
		before = kind(open.minus_saturated(1))
		match kind(open) {
			Punct("[") => match before {
				Name(word) => KavaCostSyntax.value_keywords.contains(word)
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

	## A name's variable as a key (KavaBindings.key_of), or a free name's.
	key_at : KavaCostTypes.Judging, U64 -> Str
	key_at = |judging, at| {
		bindings = judging.bindings
		KavaCostSyntax.name_key(judging.reader, { bindings, at })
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
	callee_at : KavaCostTypes.Judging, U64 -> [Function, Unbound, Value]
	callee_at = |judging, at| {
		key = KavaCostSyntax.key_at(judging, at)
		if judging.flow.functions.contains(key) {
			Function
		} else if key.starts_with("free ") {
			Unbound
		} else {
			Value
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

	## A declared function's tokens from its `function` keyword (so its
	## parameters' defaults are read) past its body, when one function has
	## the name.
	declared_span : KavaCostTypes.Judging, Str -> Try(KavaCostTypes.Span, [NotDeclared])
	declared_span = |judging, name| match judging.flow.spans.get(name) ?? [] {
		[span] => Ok(span)
		_ => Err(NotDeclared)
	}

	## Whether a function's parameters, from its `function` keyword at
	## `span.first` to their `)`, hold a rest parameter, `...rest`.
	has_rest_parameter : KavaState.State, KavaCostTypes.Span -> Bool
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
	call_of_argument : KavaCostTypes.Judging,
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
					is_value = KavaCostSyntax.callee_at(judging, $index.minus_saturated(1)) == Value
					statements = ["if", "while", "for", "switch", "catch", "return", "typeof"]
					is_named_value = |word| {
						is_plain = is_value and !is_method
						is_plain and !is_value_word(statements, word)
					}
					return match callee {
						Name(word) if is_method and KavaCost.is_costed_method(word) => Builtin(word)
						Name(word) if is_named_value(word) => Opaque
						Name(word) if is_new and KavaCost.constructors.contains(word) => Builtin("")
						# A constructor the table doesn't price (`new Array(k)`) is
						# refused where it is written, as unpriced.
						Name(_) if is_new => Refused
						Name(word) if is_value_word(statements, word) => NotPassed
						Name(word) if KavaCost.constant_functions.contains(word) => Builtin("")
						Name(word) if !is_method and !is_new => Declared(word, $commas)
						# Parentheses round the value alone, `f((x))`: what they stand in.
						Punct(word) if word != ")" and word != "]" and $commas == 0 => {
							KavaCostSyntax.call_of_argument(judging, $index)
						}
						_ => Opaque
					}
				}
				$depth = $depth - 1
			}
		}
		NotPassed
	}

	## The pieces of a `for`'s head at `keyword`, split at its `;`s outside
	## brackets: one for a `for ... of`, three for a counting loop.
	head_pieces : KavaState.State, U64 -> List(KavaCostTypes.Span)
	head_pieces = |reader, keyword| {
		head_past = KavaState.past_closing(reader, keyword + 1).minus_saturated(1)
		head = { first: keyword + 2, past: head_past }
		KavaCostSyntax.split_spans_at(reader, { span: head, separators: [";"] })
	}

	## What the name at token `at` stands for in the bindings.
	token_place : KavaCostTypes.Judging, U64 -> KavaBindings.NamePlace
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

	## The tokens of a walking builtin's receiver, the method named at
	## `index` (after its `.`): back over names, `.`, calls and indexes.
	receiver_range : KavaState.State, U64 -> KavaCostTypes.Span
	receiver_range = |reader, index| {
		kind = |at| KavaState.token_at(reader, at).kind
		past = index.minus_saturated(1)
		var $at = past.minus_saturated(1)
		var $going = True
		while $going {
			here = kind($at)
			if here == Punct(")") or here == Punct("]") {
				open = KavaCostSyntax.opening_of(reader, $at)
				before = kind(open.minus_saturated(1))
				is_applied = match before {
					Name(word) => !KavaCostSyntax.value_keywords.contains(word)
					Punct(")") => True
					Punct("]") => True
					_ => False
				}
				if is_applied and open > 0 {
					# The callee or the indexed value, read on.
					$at = open - 1
				} else {
					$at = open
					$going = is_dotted(reader, $at)
					$at = if $going {
						$at - 2
					} else {
						$at
					}
				}
			} else {
				$going = is_dotted(reader, $at)
				$at = if $going {
					$at - 2
				} else {
					$at
				}
			}
		}
		{ first: $at, past: past }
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
	inside_parens : KavaState.State, KavaCostTypes.Span -> KavaCostTypes.Span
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
	KavaCostTypes.Span -> Try(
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
		inner = KavaCostSyntax.inside_parens(reader, range)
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
			return KavaCostSyntax.size_roots(
				reader,
				{ first: inner.first + 2, past: inner.past - 1 },
			)
		}
		match value_source(reader, inner) {
			Ok(source) => return Ok([source])
			Err(Fresh) => {}
		}
		terms = KavaCostSyntax.split_spans_at(reader, { span: inner, separators: ["+", "-"] })
		if terms.len() < 2 {
			return Err(Unresolved)
		}
		var $roots = []
		for term in terms {
			is_number = match KavaState.token_at(reader, term.first).kind {
				Number(_, _) => term.past == term.first + 1
				_ => False
			}
			if !is_number {
				$roots = $roots.concat(KavaCostSyntax.size_roots(reader, term)?)
			}
		}
		Ok($roots)
	}

	## The methods that change their array but never lengthen it: they
	## reorder, overwrite or shorten it.
	ungrowing_methods : List(Str)
	ungrowing_methods = ["sort", "reverse", "fill", "pop", "shift", "copyWithin"]

	## An argument or a parameter without its hold, `own xs` as `xs`.
	bare : KavaState.State, KavaCostTypes.Span -> KavaCostTypes.Span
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
		span : KavaCostTypes.Span,
		separators : List(Str),
	} -> List(KavaCostTypes.Span)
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
		pieces = KavaCostSyntax.split_spans_at(
			reader,
			{ span: { first: opened + 1, past: closed.minus_saturated(1) }, separators: [","] },
		)
		pieces.map(
			|piece| match KavaState.token_at(
				reader,
				KavaCostSyntax.bare(reader, piece).first,
			).kind {
				Name(word) => word
				_ => ""
			},
		)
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

## Whether a word before a `(` begins a statement's head or a value,
## so the bracket calls nothing.
is_value_word : List(Str), Str -> Bool
is_value_word = |
	statements,
	word,
| statements.contains(word) or KavaCostSyntax.value_keywords.contains(word)

## Whether a `.` or `?.` stands before the token at `at`, with a value
## before it.
is_dotted : KavaState.State, U64 -> Bool
is_dotted = |reader, at| {
	dotted = KavaState.token_at(reader, at.minus_saturated(1)).kind
	at >= 2 and (dotted == Punct(".") or dotted == Punct("?."))
}

## The array a value's size is of, when the value is one of the shapes
## that keep it: the array itself (`ys`), its length (`ys.length`), or a
## copy no longer than it (`ys.slice(...)`, `ys.map(...)`,
## `ys.filter(...)`). Any other value is fresh.
value_source : KavaState.State,
KavaCostTypes.Span -> Try(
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
			} else if is_called and KavaState.past_closing(reader, value.first + 3) == value.past {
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
