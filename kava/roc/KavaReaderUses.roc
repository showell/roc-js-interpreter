## This module holds what the reader records as it passes a token: each
## name's role (KavaState.Use), each site counted mode charges
## (KavaState.ChargedSite), and the names a declaration binds.
import js.Lexer
import KavaReaderSyntax
import KavaState

KavaReaderUses :: [].{

	## The reader with the place here recorded when counted mode charges it
	## (KavaState.ChargedSite): in ordinary code, a method's call (`.m(`), or a
	## string grown by name, `s += e` where a statement starts, or the second
	## `s` of `s = s + e`.
	with_site : KavaState.State -> KavaState.State
	with_site = |reader| {
		current = KavaState.token(reader)
		previous = if reader.at == 0 {
			Punct(";")
		} else {
			KavaState.previous_token(reader).kind
		}
		after = KavaState.next_token(reader).kind
		is_member = previous == Punct(".") or previous == Punct("?.")
		# `super.m()` calls the parent's `m` on `this`, which the counter's
		# key would find on `this` itself: it is no site.
		is_super = KavaState.token_at(reader, reader.at.minus_saturated(2)).kind == Name("super")
		kind = match current.kind {
			Name(word) if is_member and after == Punct("(") and !is_super => Called(word)
			Name(word) if !is_member and !KavaReaderSyntax.is_keyword(
				word,
			) and after == Punct("+=") => {
				if KavaReaderUses.is_statement_start(previous, current.before) {
					Grown(word)
				} else {
					Uncharged
				}
			}
			Name(word) if previous == Punct("=") and after == Punct("+") => {
				target = KavaState.token_at(reader, reader.at.minus_saturated(2)).kind
				before_target = KavaState.token_at(reader, reader.at.minus_saturated(3)).kind
				is_field = before_target == Punct(".") or before_target == Punct("?.")
				if reader.at >= 2 and target == Name(word) and !is_field {
					GrownBy(word)
				} else {
					Uncharged
				}
			}
			_ => Uncharged
		}
		match (reader.code, kind) {
			(Ordinary, Called(word)) => KavaReaderUses.with_charged(reader, Called(word))
			(Ordinary, Grown(word)) => KavaReaderUses.with_charged(reader, Grown(word))
			(Ordinary, GrownBy(word)) => KavaReaderUses.with_charged(reader, GrownBy(word))
			_ => reader
		}
	}

	with_charged : KavaState.State,
	[
		Called(Str),
		Spread,
		Grown(Str),
		GrownBy(Str),
	] -> KavaState.State
	with_charged = |reader, kind| {
		..reader,
		sites: reader.sites.append({ index: reader.at, kind: kind }),
	}

	## Whether a statement can start at a name after `previous`, which stands
	## before it across a line break or on its line (`before`): a counted
	## `s += e` becomes `$kava_grow(...), s += e` there, which a statement can
	## be and an operand can't.
	is_statement_start : Lexer.TokenKind, Lexer.Break -> Bool
	is_statement_start = |previous, before| match previous {
		Punct(";") => True
		Punct("{") => True
		Punct("}") => True
		Punct(")") => True
		Name("else") => True
		Name("do") => True
		Punct("]") => before == NewLine
		Name(_) => before == NewLine
		Number(_, _) => before == NewLine
		Text(_) => before == NewLine
		_ => False
	}

	## The reader at a `...` spread, recorded in ordinary code, and past it.
	spread_met : KavaState.State -> KavaState.State
	spread_met = |reader| {
		met = match reader.code {
			Ordinary => KavaReaderUses.with_charged(reader, Spread)
			_ => reader
		}
		KavaState.advance(met)
	}

	## The reader past a bracket read from `first`, without the spreads
	## recorded inside it when it was a pattern, a destructuring's target
	## (`[a, ...rest] = xs`), whose `...` is a rest, no spread.
	without_pattern_spreads : KavaState.State, U64 -> KavaState.State
	without_pattern_spreads = |reader, first| {
		next = KavaState.token(reader).kind
		if next == Punct("=") or next == Name("of") or next == Name("in") {
			kept = reader.sites.keep_if(|site| site.index < first or site.kind != Spread)
			{ ..reader, sites: kept }
		} else {
			reader
		}
	}

	## The reader having met the name here, its role read from the tokens on
	## either side.
	name_met : KavaState.State, Str -> KavaState.State
	name_met = |reader, word| {
		before = KavaState.previous_token(reader).kind
		after = KavaState.next_token(reader)
		is_field = reader.at > 0 and (before == Punct(".") or before == Punct("?."))
		is_step = after.kind == Punct("++") or after.kind == Punct("--")
		is_postfix = after.before == SameLine and is_step
		is_compound = match after.kind {
			Punct(text) => KavaReaderSyntax.assignments.contains(text)
			_ => False
		}
		is_prefixed = reader.at > 0 and (before == Punct("++") or before == Punct("--"))
		is_assigned = after.kind == Punct("=")
		role = if is_field and (is_assigned or is_compound or is_postfix) {
			FieldWritten
		} else if is_field {
			Field
		} else if is_assigned {
			Assigned
		} else if is_compound or is_postfix or is_prefixed {
			Updated
		} else {
			Read
		}
		KavaState.with_use(
			reader,
			{
				index: reader.at,
				name: word,
				role: role,
			},
		)
	}

	## The names the uses from `from` on bind.
	bound_names : KavaState.State, U64 -> List(Str)
	bound_names = |
		reader,
		from,
	| reader.uses.drop_first(from).keep_if(|met| met.role == Bound).map(|met| met.name)

	## A function's or a class's optional name, bound here: the reader past
	## it and the name, or the reader as it was and "" when none stands here.
	bound_name : KavaState.State -> { reader : KavaState.State, name : Str }
	bound_name = |reader| match KavaState.token(reader).kind {
		Name(word) if !KavaReaderSyntax.is_keyword(word) => {
			reader: KavaState.advance(
				KavaState.with_use(
					reader,
					{
						index: reader.at,
						name: word,
						role: Bound,
					},
				),
			),
			name: word,
		}
		_ => { reader, name: "" }
	}
}
