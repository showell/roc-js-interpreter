## This module holds how a member of a walked family escapes a span of
## code, for the static cost check (KavaCostCheck.roc): by a storing method,
## an assignment, a literal, or a call that lets it escape (`escape_in`);
## and whether a declared function keeps the array a parameter is given
## from escaping (`callee_holds`).

import KavaBindings
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostFlow
import KavaCostFamily

KavaCostEscape :: [].{

	## Nothing, or how a member of the walked family escapes a span of code
	## (and every declared function it reaches by a call): stored by a
	## storing method, assigned (`=`, `||=`, ...) to anything but a plain
	## local declaration that joins the family, written into an array or
	## object literal that isn't such a declaration's value, or passed to a
	## call that lets it escape, read by the same rule, or that kava can't
	## see into. Once escaped, an array may be grown from anywhere.
	escape_in : KavaCostTypes.Judging,
	{
		members : Set(Str),
		walked : Set(Str),
		span : KavaCostTypes.Span,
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
					if !is_reached and members.contains(KavaCostSyntax.key_at(judging, $at)) {
						spelled = KavaState.one_line(reader, { first: $at, past: $at + 1 })
						line = KavaState.token_at(reader, $at).line.to_str()
						grown = "where anything may grow it"
						placed_at = "at line ${line}, ${grown}"
						escapes = |how| Err(Escapes("`${spelled}`, which ${how} ${placed_at}"))
						is_stepped = before == Punct("++") or before == Punct("--")
						is_assigned = KavaCostSyntax.is_writing(before) and !is_stepped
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
								is_plain and walked.contains(KavaCostSyntax.key_at(judging, target))
							}
							_ => False
						}
						is_kept = is_family_write or is_declared_value(reader, $at)
						if is_assigned and !is_kept {
							return escapes("the function assigns away")
						}
						if is_stored_in_literal(reader, $at) {
							return escapes("the function writes into a literal it hands on")
						}
						match KavaCostSyntax.call_of_argument(judging, $at) {
							Builtin(method) if storing_methods.contains(method) => {
								return escapes("the function stores by `${method}`")
							}
							# A name the program doesn't declare is unpriced, refused
							# where its call is.
							Declared(name, _) if !is_declared_name(judging, name) => {}
							Declared(callee, position) => {
								kept = KavaCostEscape.callee_holds(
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
								KavaCostEscape.escape_in(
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
	callee_holds : KavaCostTypes.Judging,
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
		if KavaCostFlow.is_beyond_capture(judging, { callee, family: reached }) {
			match judging.flow.holds.get(marker) {
				Ok(held) => return held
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
				family = KavaCostFamily.family_of(judging, Set.empty().insert(seed))
				inside = members.union(family.arrays).union(family.holders)
				escaped = KavaCostEscape.escape_in(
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
}

## Whether the program declares a function of the name.
is_declared_name : KavaCostTypes.Judging, Str -> Bool
is_declared_name = |judging, name| judging.flow.spans.contains(name)

## The builtin methods that store what they are given.
storing_methods : List(Str)
storing_methods = ["push", "unshift", "splice", "set", "add", "fill"]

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
			open = KavaCostSyntax.opening_of(reader, $index)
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
		match KavaCostSyntax.opener_of(reader, $outermost) {
			Ok(open) if KavaCostSyntax.is_literal_opener(reader, open) => {
				$outermost = open
				$is_literal = True
			}
			_ => {
				$going = False
			}
		}
	}
	$is_literal and !is_declared_value(reader, $outermost)
}
