## This module holds why a span of code may grow a walk, for the static
## cost check (KavaCostCheck.roc): each use of an array or a holder of its
## family, held to an allow-list (`array_use`), in the span and in each
## function it calls (`growth_in`); and whether a declared function keeps
## what a parameter is given (`callee_keeps`).

import KavaBindings
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostFlow
import KavaCostReachedArrays
import KavaCostFamily

KavaCostGrowth :: [].{

	## Nothing, or why a span of code may grow the walk: each use of an array
	## or a holder of the family or of a guarded parameter's, held to
	## `array_use`; each write of a number of the bound; and each declared
	## function the span calls, read the same way, to the end of the calls
	## it reaches (`visited` holds the functions read, so recursion ends).
	growth_in : KavaCostTypes.Judging,
	{
		growth : Growth,
		span : KavaCostTypes.Span,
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
					key = KavaCostSyntax.key_at(judging, $at)
					spelled = KavaState.one_line(reader, { first: $at, past: $at + 1 })
					line = KavaState.token_at(reader, $at).line.to_str()
					is_family = growth.arrays.contains(key) or growth.holders.contains(key)
					if is_family or growth.guarded.contains(key) {
						used = array_use(judging, { at: $at, growth, visited: $visited })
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
						written = KavaCostSyntax.is_writing(kind($at + 1)) or is_stepped
						if written {
							rebound = "a bound its body writes at line ${line}"
							return Err(Rebound("`${spelled}`, ${rebound}"))
						}
					}
					# A declared function called here, which may capture the family.
					is_called = before != Name("function")
					is_function = KavaCostSyntax.callee_at(judging, $at) == Function
					is_capturing = !KavaCostFlow.is_beyond_capture(
						judging,
						{ callee: word, family: capture_family },
					)
					is_entered = is_called and is_function and is_capturing
					if is_entered and !$visited.contains(word) {
						match KavaCostSyntax.declared_span(judging, word) {
							Ok(called) => {
								$visited = $visited.insert(word)
								KavaCostGrowth.growth_in(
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

	## Whether a declared function keeps what its parameter at `position`
	## is given, read by `growth_in` with the parameter in the family (and
	## the caller's family, which it may capture). A name declared twice, a
	## position past its parameters, or a rest parameter (which collects
	## arguments into a holder) keeps nothing. A function already being read
	## for that parameter is taken to keep it: that read judges its body.
	callee_keeps : KavaCostTypes.Judging,
	{
		callee : Str,
		position : U64,
		growth : Growth,
		visited : Set(Str),
	} -> Bool
	callee_keeps = |judging, { callee, position, growth, visited }| {
		marker = "${callee}@${position.to_str()}"
		if visited.contains(marker) {
			return True
		}
		reached = growth.arrays.union(growth.holders).union(growth.guarded)
		if KavaCostFlow.is_beyond_capture(judging, { callee, family: reached }) {
			match judging.flow.keeps.get(marker) {
				Ok(kept) => return kept
				Err(_) => {}
			}
		}
		scopes = judging.flow.scopes.get(callee) ?? []
		match (scopes, KavaCostSyntax.declared_span(judging, callee)) {
			([scope], Ok(span)) if position < scope.parameters.len() => {
				if KavaCostSyntax.has_rest_parameter(judging.reader, span) {
					return False
				}
				seed = KavaBindings.key_of({ scope: scope.serial, index: position })
				family = KavaCostFamily.family_of(judging, growth.arrays.insert(seed))
				grown = {
					..growth,
					arrays: family.arrays,
					holders: growth.holders.union(family.holders),
				}
				read = KavaCostGrowth.growth_in(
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
}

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
	match KavaCostSyntax.opener_of(reader, at) {
		Ok(open) => {
			named = kind(open.minus_saturated(2)) == Name("function")
			anonymous = kind(open.minus_saturated(1)) == Name("function")
			follows and kind(open) == Punct("(") and (named or anonymous)
		}
		Err(Unopened) => False
	}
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
		match KavaCostSyntax.opener_of(reader, $at) {
			Ok(open) => {
				here = kind(open)
				before = kind(open.minus_saturated(1))
				# A `)` that closes a statement's head (`if (c) [x] = v`) ends
				# no value.
				closes_head = match KavaCostSyntax.opening_of(reader, open.minus_saturated(1)) {
					head_open => match kind(head_open.minus_saturated(1)) {
						Name(word) => ["if", "while", "for"].contains(word)
						_ => False
					}
				}
				is_index = here == Punct("[") and match before {
					Name(word) => !KavaCostSyntax.value_keywords.contains(word)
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

## Nothing, or why a use of an array or a holder of the family may grow
## it. Allowed, and nothing else: its `.length` read; an element read
## (`x[i]`), which for a holder is an array of the family again, held to
## the same rule; a keeping method called on it (a holder's element
## method gives such an element); an argument of a keeping method or of
## a builtin that copies it; `for (... of x)` or a spread `...x` in a
## value; a parameter's own declaration; and an argument of a declared
## function that keeps it (`callee_keeps`). A use in a destructuring
## target is a write, and so is `++` or `--` before it.
array_use : KavaCostTypes.Judging,
{
	at : U64,
	growth : Growth,
	visited : Set(Str),
} -> Try({}, [Grows(Str), Passed])
array_use = |judging, { at, growth, visited }| {
	reader = judging.reader
	kind = |index| KavaState.token_at(reader, index).kind
	before = kind(at.minus_saturated(1))
	if is_in_target(reader, at) {
		return Err(Grows("which its body writes in a destructuring"))
	}
	if before == Punct("++") or before == Punct("--") {
		return Err(Grows("which its body writes"))
	}
	if before == Name("of") or before == Punct("...") {
		return Ok({})
	}
	is_declared = ["const", "let", "var"].any(|word| before == Name(word))
	if is_declared or is_parameter_declaration(reader, at) {
		return Ok({})
	}
	is_holder = growth.holders.contains(KavaCostSyntax.key_at(judging, at))
	match reach_after(judging, { end: at, is_holder }) {
		Reached(Ok({})) => Ok({})
		Reached(Err(why)) => Err(Grows(why))
		Bare => argument_use(judging, { at, growth, visited })
	}
}

## What follows a value of the family ending at `end`: a reach that is
## allowed or not (`Reached`), or nothing, a bare value (`Bare`). An
## element of a holder, or a holder's element method's result, is read
## on by the same rule.
reach_after : KavaCostTypes.Judging,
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
		return if KavaCostSyntax.is_writing(kind(end + 3)) {
			Reached(Err("whose length its body writes"))
		} else {
			Reached(Ok({}))
		}
	}
	if after == Punct("[") {
		closed = KavaState.past_closing(reader, end + 1)
		is_overwrite = closed == end + 4 and is_counter_index(
			judging,
			{ array: end, index: end + 2 },
		)
		return if KavaCostSyntax.is_writing(kind(closed)) and !is_overwrite {
			Reached(Err("which its body writes through"))
		} else if is_holder {
			element_reach(judging, closed.minus_saturated(1))
		} else {
			Reached(Ok({}))
		}
	}
	if after == Punct(".") {
		return match (kind(end + 2), kind(end + 3)) {
			(Name(method), Punct("(")) if KavaCostSyntax.keeping_methods.contains(method) => {
				is_element = is_holder and !KavaCostSyntax.counting_methods.contains(method)
				if is_element {
					call_end = KavaState.past_closing(reader, end + 3).minus_saturated(1)
					element_reach(judging, call_end)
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
element_reach : KavaCostTypes.Judging, U64 -> [Reached(Try({}, Str)), Bare]
element_reach = |judging, end| match reach_after(judging, { end, is_holder: False }) {
	Bare => Reached(Err("an element of which its body hands on"))
	reached => reached
}

## Whether a bare value of the family is an argument a call keeps.
argument_use : KavaCostTypes.Judging,
{
	at : U64,
	growth : Growth,
	visited : Set(Str),
} -> Try({}, [Grows(Str), Passed])
argument_use = |
	judging,
	{ at, growth, visited },
| match KavaCostSyntax.call_of_argument(judging, at) {
	Builtin("") => Ok({})
	Builtin(method) if KavaCostSyntax.keeping_methods.contains(method) => Ok({})
	Declared(callee, position) => {
		if KavaCostGrowth.callee_keeps(judging, { callee, position, growth, visited }) {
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

## Whether the tokens `x[i]` at `array` and `index` write below `x`'s
## length: `i` the counter of `for (let i = start; i < x.length; i++)`,
## as KavaCostReachedArrays.is_below_length reads it, so the write never lengthens
## `x`.
is_counter_index : KavaCostTypes.Judging, { array : U64, index : U64 } -> Bool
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
			Bound(variable) => KavaCostReachedArrays.is_below_length(
				judging.bindings,
				{ key: Name(counter.word, Unresolved, counter.at), variable },
			)
			Free(_) => False
		}
		_ => False
	}
}
