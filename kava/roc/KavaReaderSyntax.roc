## This module is the reader's vocabulary (KavaReader.roc's header has the
## grammar): the words and token shapes it tests a place by, where an
## expression, a statement or a list's item ends by JavaScript's line-break
## rules, and `Parsed`, the reader and what a step read, which reading steps
## answer.
import js.Lexer
import KavaState
import KavaTypes

KavaReaderSyntax :: [].{
	Parsed(a) : { reader : KavaState.State, parsed : a }

	## Where an expression stops: at what its enclosing statement or bracket
	## ends with. Every stop is at a closing bracket, a `;` or the end.
	Stop : [
		AtStatementEnd,
		AtDeclaratorEnd,
		AtElementEnd,
		AtClose,
		AtColon,
		AtClauseEnd,
		AtWhereEnd,
	]

	keywords : List(Str)
	keywords = [
		"break",
		"case",
		"catch",
		"class",
		"const",
		"continue",
		"debugger",
		"default",
		"delete",
		"do",
		"else",
		"export",
		"extends",
		"false",
		"finally",
		"for",
		"function",
		"if",
		"import",
		"in",
		"instanceof",
		"let",
		"new",
		"null",
		"of",
		"return",
		"static",
		"super",
		"switch",
		"this",
		"throw",
		"true",
		"try",
		"typeof",
		"var",
		"void",
		"while",
		"with",
		"yield",
	]

	is_keyword : Str -> Bool
	is_keyword = |word| KavaReaderSyntax.keywords.contains(word)

	is_clause_word : Lexer.TokenKind -> Bool
	is_clause_word = |kind| match kind {
		Name("requires") => True
		Name("ensures") => True
		Name("cost") => True
		_ => False
	}

	## Whether a token can start the expression after a loop's `invariant`,
	## or a stray clause's word, on its line: where JavaScript reads two
	## names, a name and a literal, or a name and `!` side by side as an
	## error.
	is_clause_start : Lexer.TokenKind -> Bool
	is_clause_start = |kind| match kind {
		Name(word) => !KavaReaderSyntax.is_infix_word(word)
		Number(_, _) => True
		Text(_) => True
		TemplateWhole(_) => True
		TemplateHead(_) => True
		Punct("!") => True
		Punct("~") => True
		_ => False
	}

	assignments : List(Str)
	assignments = [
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
	]

	## Whether an expression goes on past a line break between `previous`
	## and `next`, where JavaScript inserts no `;`.
	is_continued : Lexer.TokenKind, Lexer.TokenKind -> Bool
	is_continued = |previous, next|
		match next {
			Punct("++") => False
			Punct("--") => False
			Punct("{") => False
			Punct("!") => False
			Punct("~") => False
			Punct(_) => True
			TemplateWhole(_) => True
			TemplateHead(_) => True
			_ => match previous {
				Punct(")") => False
				Punct("]") => False
				Punct("}") => False
				Punct("++") => False
				Punct("--") => False
				Punct(_) => True
				Name(word) => [
					"typeof",
					"new",
					"in",
					"of",
					"instanceof",
					"void",
					"delete",
				].contains(word)
				_ => False
			}
		}

	## A statement's end: a `;`, or where JavaScript would insert one.
	statement_end : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	statement_end = |reader| {
		current = KavaState.token(reader)
		if KavaState.is_punct(reader, ";") {
			Ok(KavaState.advance(reader))
		} else if KavaState.is_closer(current.kind) or current.before == NewLine {
			Ok(reader)
		} else {
			Err(
				KavaState.fault_here(
					reader,
					"expected `;` or a line break, found ${KavaState.spelling(reader, reader.at)}",
				),
			)
		}
	}

	## The byte after a statement that ended before the reader's place, and
	## whether a `;` ended it.
	ended_at : KavaState.State -> [Semicolon(U64), NoSemicolon(U64)]
	ended_at = |reader| {
		last = KavaState.previous_token(reader)
		if last.kind == Punct(";") {
			Semicolon(last.end)
		} else {
			NoSemicolon(last.end)
		}
	}

	## Past the `,` after an item of a list closed by `closer`; the list's
	## end leaves the reader there.
	skip_comma : KavaState.State, Str -> Try(KavaState.State, Lexer.Fault)
	skip_comma = |reader, closer|
		if KavaState.is_punct(reader, ",") {
			Ok(KavaState.advance(reader))
		} else if KavaState.is_punct(reader, closer) {
			Ok(reader)
		} else {
			Err(
				KavaState.fault_here(
					reader,
					"expected `,` or `${closer}`, found ${KavaState.spelling(reader, reader.at)}",
				),
			)
		}

	## Whether the expression that started at token `first` stops here.
	is_stopped : KavaState.State, { stop : KavaReaderSyntax.Stop, first : U64 } -> Bool
	is_stopped = |reader, started| {
		current = KavaState.token(reader)
		previous = KavaState.previous_token(reader).kind
		is_past_first = reader.at > started.first
		is_broken = current.before == NewLine and !KavaReaderSyntax.is_continued(
			previous,
			current.kind,
		)
		line_ends = is_past_first and is_broken
		comma = current.kind == Punct(",")
		is_body = current.kind == Punct("{") or current.kind == Punct("=>")
		clause_ends = KavaReaderSyntax.is_clause_word(current.kind) or is_body
		if KavaState.is_closer(current.kind) or current.kind == Punct(";") {
			True
		} else {
			match started.stop {
				AtStatementEnd => line_ends
				AtDeclaratorEnd => comma or line_ends
				AtElementEnd => comma
				AtClose => False
				AtColon => current.kind == Punct(":")
				AtClauseEnd => clause_ends
				AtWhereEnd => clause_ends or comma
			}
		}
	}

	## Whether the `(` here opens an arrow function's parameters: its `)` is
	## followed by `=>`, by a contract, or by a type and then one of them.
	is_arrow : KavaState.State -> Bool
	is_arrow = |reader| {
		past = KavaState.past_closing(reader, reader.at)
		after = KavaState.token_at(reader, past).kind
		is_arrow_head = |kind| kind == Punct("=>") or KavaReaderSyntax.is_clause_word(kind)
		if is_arrow_head(after) {
			True
		} else if after == Punct(":") {
			match KavaTypes.shape_at(reader.tokens, past + 1) {
				Ok(read) => is_arrow_head(KavaState.token_at(reader, read.next).kind)
				Err(_) => False
			}
		} else {
			False
		}
	}

	## Whether a `ghost` followed on its line by this token starts a ghost.
	is_ghost_start : Lexer.TokenKind -> Bool
	is_ghost_start = |kind| match kind {
		Name(word) => !KavaReaderSyntax.is_infix_word(word)
		Punct("{") => True
		_ => False
	}

	## Whether the `size` here starts a size generator, `size name(`.
	is_size_start : KavaState.State -> Bool
	is_size_start = |reader| {
		is_named = match KavaState.next_token(reader).kind {
			Name(word) => !KavaReaderSyntax.is_keyword(word)
			_ => False
		}
		is_named and KavaState.token_at(reader, reader.at + 2).kind == Punct("(")
	}

	## Whether a `(` after this token opens a call's arguments: the token
	## ends a callee, a name (`this` and `super` among the keywords), a `)`,
	## a `]` or a template.
	is_callee_end : Lexer.TokenKind -> Bool
	is_callee_end = |before| match before {
		Name(word) => !KavaReaderSyntax.is_keyword(word) or word == "this" or word == "super"
		Punct(")") => True
		Punct("]") => True
		TemplateWhole(_) => True
		TemplateTail(_) => True
		_ => False
	}

	## The refusal of a clause's word, `requires`, `ensures`, `invariant` or
	## `cost`, where a statement goes: where it goes instead.
	misplaced_clause : Str -> Str
	misplaced_clause = |word| match word {
		"invariant" => "`invariant` goes after a loop's head, or among a class's members"
		"cost" => "`cost` goes after a function's parameters or a loop's head"
		_ => "`${word}` goes between a function's parameters and its body"
	}

	## Whether a word after a name is JavaScript's infix operator, `in`, `of`
	## or `instanceof`, so the name before it is no addition's keyword.
	is_infix_word : Str -> Bool
	is_infix_word = |word| ["in", "of", "instanceof"].contains(word)
}
