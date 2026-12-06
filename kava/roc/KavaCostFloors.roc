## This module proves, for the static cost check (KavaCostCheck.roc), that
## a loop's floor is at least 0 (`is_floored`), by one rule
## (`is_at_least_zero`): an up-counter's start, a parameter of the claimed
## function its `requires` bounds below and its body never writes, a local
## given one such value; and the fault when nothing proves it
## (`floor_fault`).

import js.Ast
import KavaBindings
import KavaCostSize
import KavaLengths
import KavaState
import KavaCostTypes
import KavaCostSyntax

KavaCostFloors :: [].{

	## Whether a loop's floor is at least 0, so it runs no more trips than
	## its bound, by `is_at_least_zero`, the one rule: an up-counter's or a
	## halving's `lo`'s start, its declaration's value in the bindings
	## (`Started`), or a down-loop's bound, read from its test in the
	## bindings (`Below`).
	is_floored : KavaCostTypes.Judging,
	{
		owner : KavaCostTypes.Owner,
		floor : [Started(KavaBindings.Variable), Below(Ast.Expression)],
	} -> Bool
	is_floored = |judging, { owner, floor }| match floor {
		Started(variable) => {
			facts = KavaBindings.facts_of(judging.bindings, variable)
			match facts.writes.first() {
				Ok({ assigned: Given(start), .. }) => is_at_least_zero(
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
		Below(bound) => is_at_least_zero(judging, { owner, term: bound, seen: Set.empty() })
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
	floor_fault : KavaCostTypes.Judging,
	{
		owner : KavaCostTypes.Owner,
		range : KavaCostTypes.Span,
		way : [From, DownTo],
	} -> KavaCostFloors.Unfloored
	floor_fault = |judging, { owner, range, way }| {
		inner = KavaCostSyntax.inside_parens(judging.reader, range)
		is_word = inner.past == inner.first + 1
		place = KavaCostSyntax.token_place(judging, inner.first)
		{
			floor: KavaState.one_line(judging.reader, inner),
			is_parameter: is_word and is_unwritten_parameter(judging, { owner, place }),
			way,
		}
	}

	## What the claimed function's own `requires` proves of the parameter a
	## name stands for from below, when it is a parameter the body never
	## writes: at least 1 (`k >= 1`, `1 <= k`, `k > 0`, `0 < k`), at least 0
	## (`k >= 0`, `0 <= k`), or nothing.
	parameter_floor : KavaCostTypes.Judging,
	{
		owner : KavaCostTypes.Owner,
		place : KavaBindings.NamePlace,
	} -> [AtLeastOne, AtLeastZero, Unbounded]
	parameter_floor = |judging, { owner, place }| {
		name = match place {
			Bound(variable) if is_unwritten_parameter(judging, { owner, place }) => {
				KavaBindings.facts_of(judging.bindings, variable).name
			}
			_ => return Unbounded
		}
		conjuncts = KavaCostFloors.own_conjuncts(judging.reader, owner)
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
	own_conjuncts : KavaState.State, KavaCostTypes.Owner -> List(Str)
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
is_at_least_zero : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
	term : Ast.Expression,
	seen : Set(Str),
} -> Bool
is_at_least_zero = |judging, { owner, term, seen }| match term {
	Number(number) => number >= 0
	Member(_, _, _) => KavaLengths.is_length(judging.flow.lengths, term)
	Name(name, _, at) => is_name_at_least_zero(
		judging,
		{
			owner,
			place: KavaBindings.place_at(judging.bindings, { at, name }),
			seen,
		},
	)
	Binary(Add, left_side, right_side, _) => {
		is_left = is_at_least_zero(judging, { owner, term: left_side, seen })
		is_left and is_at_least_zero(judging, { owner, term: right_side, seen })
	}
	Binary(Remainder, dividend, _, _) => is_at_least_zero(judging, { owner, term: dividend, seen })
	_ => False
}

## Whether the variable a name stands for is at least 0 wherever it is
## read: a parameter of the claimed function its body never writes,
## whose own `requires` bounds it below (`parameter_floor`); a local
## given one value, and never written again, that is at least 0; or the
## counter of a `for` counting up (`is_up_counter`), from a start at
## least 0, since its update only adds and nothing else writes it.
is_name_at_least_zero : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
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
		(Parameter, _) => KavaCostFloors.parameter_floor(judging, { owner, place }) != Unbounded
		(Local, [{ assigned: Given(value), .. }]) => is_at_least_zero(
			judging,
			{ owner, term: value, seen: inner },
		)
		(Local, [{ assigned: Given(start), .. }, _]) => {
			is_counter = is_up_counter(judging, { owner, variable })
			is_counter and is_at_least_zero(judging, { owner, term: start, seen: inner })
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
is_up_counter : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
	variable : KavaBindings.Variable,
} -> Bool
is_up_counter = |judging, { owner, variable }| {
	reader = judging.reader
	kind = |at| KavaState.token_at(reader, at).kind
	name = KavaBindings.facts_of(judging.bindings, variable).name
	for body in KavaCostSyntax.items_within(
		judging.index.bodies,
		{ key: |body| body.first, span: owner.span },
	) {
		keyword = KavaCostSyntax.keyword_of(judging.index, body)
		is_for = kind(keyword) == Name("for") and kind(keyword + 1) == Punct("(")
		pieces = if is_for {
			KavaCostSyntax.head_pieces(reader, keyword)
		} else {
			[]
		}
		match pieces {
			[
				init,
				_,
				update,
			] if kind(init.first) == Name("let") and kind(init.first + 1) == Name(name) => {
				if KavaCostSyntax.token_place(judging, init.first + 1) == Bound(variable) {
					return match KavaCostFloors.step_of(reader, update) {
						Ok({ counter, up: True, by }) if counter == name => match by {
							ByNumber => True
							Doubled => True
							ByName(at) => {
								stepped = KavaCostSyntax.token_place(judging, at)
								KavaCostFloors.parameter_floor(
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

## Whether a name stands for a parameter of the claimed function that
## its body never writes.
is_unwritten_parameter : KavaCostTypes.Judging,
{
	owner : KavaCostTypes.Owner,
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
