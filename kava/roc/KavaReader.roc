## This module reads a KavaScript program: JavaScript, as the subset writes
## it, with KavaScript's additions. It reads statements by recursive descent
## and expressions only as far as it must, by their brackets: what it needs
## of them is where they end, the functions written inside them, and every
## name each one meets (`KavaState.Use`). Everything else about the
## JavaScript is the subset's own parser's to judge, which Kava.roc runs on
## the program once its additions are taken out.
##
## Each addition stands where today's JavaScript has a syntax error, or
## where TypeScript writes a type, so no JavaScript program changes meaning:
##
## - **Contracts,** between a function's parameters (and its result's type)
##   and its body: `requires e`, `ensures e` (which reads `result` and
##   `old(x)`, `x` as it was at entry), and a cost claim: `cost constant`,
##   `cost linear(e)` or `cost quadratic(e)`, `e` one expression, the size
##   the claim is over (`cost_clause` has the rest).
## - **Loops:** `invariant e` and a cost claim after a `while`'s or a
##   `for`'s head, its expression on the keyword's line and not starting
##   with `(`, `+` or `-` (or JavaScript would read a call or an operator).
## - **Classes:** `invariant e;` among the members, holding after the
##   constructor and every method that isn't static.
## - **Ghosts:** `ghost let x = e;`, `ghost <statement>`, `ghost { ... }`
##   and, in a class, `ghost f = e;`, the next token on the keyword's line.
## - **Types,** after a `:`: a parameter's, a result's (after the
##   parameters), and a `let`'s or a `const`'s (KavaTypes has their grammar);
##   and an alias, `type Name = T;` at the top level, which names `T`
##   wherever a type is written (KavaTypingAliases).
## - **`own` and `lent`,** before a parameter, and before a call's argument
##   (`push(own a, 4)`, `total(lent xs)`); `own` also after an assignment's
##   or a declaration's `=`, before a name the expression is (`o.k = own v`).
##
## The reader writes the edits of both output modes as it reads (KavaState),
## and KavaChecks writes each function's checks once its body is read.
import js.Lexer
import Edits
import KavaChecks
import KavaCostSize
import KavaState
import KavaTokens
import KavaTypes
import KavaTypingAliases

KavaReader :: [].{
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

	## The whole program, read.
	program : KavaState.Source -> Try(KavaState.State, Lexer.Fault)
	program = |source| {
		scanned = KavaTypingAliases.scanned_in(source.tokens)?
		var $reader = {
			..KavaState.start_of(source),
			aliases: scanned.aliases,
			alias_starts: scanned.starts,
		}
		while KavaState.token($reader).kind != End {
			if KavaState.is_punct($reader, "}") {
				return Err(KavaState.fault_here($reader, "a `}` that closes nothing"))
			}
			$reader = if KavaState.is_word($reader, "expect") {
				KavaReader.expect_statement($reader)?
			} else {
				KavaReader.statement($reader)?
			}
		}
		KavaReader.expect_kept_apart($reader)?
		Ok($reader)
	}

	# ---- words -----------------------------------------------------------------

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
	is_keyword = |word| KavaReader.keywords.contains(word)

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
		Name(word) => !["in", "of", "instanceof"].contains(word)
		Number(_) => True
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

	# ---- statements ------------------------------------------------------------

	statements : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	statements = |reader| {
		var $reader = reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = KavaReader.statement($reader)?
		}
		Ok($reader)
	}

	block : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	block = |reader| {
		opened = KavaState.expect_punct(reader, "{")?
		inside = KavaReader.statements(opened)?
		KavaState.expect_punct(inside, "}")
	}

	statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	statement = |reader| {
		current = KavaState.token(reader)
		on_line = KavaState.is_next_on_line(reader)
		next_kind = KavaState.next_token(reader).kind
		match current.kind {
			Punct("{") => KavaReader.block(reader)
			Punct(";") => Ok(KavaState.advance(reader))
			Name("let") => KavaReader.declaration_statement(reader, Let)
			Name("const") => KavaReader.declaration_statement(reader, Const)
			Name("own") if on_line and (next_kind == Name("let") or next_kind == Name("const")) => {
				KavaReader.owned_declaration(reader)
			}
			Name("function") => KavaReader.function_rest(KavaState.advance(reader))
			Name("class") => KavaReader.class_rest(KavaState.advance(reader))
			Name("if") => {
				tested = KavaReader.skip_parentheses(KavaState.advance(reader))?
				yes = KavaReader.statement(tested)?
				if KavaState.is_word(yes, "else") {
					KavaReader.statement(KavaState.advance(yes))
				} else {
					Ok(yes)
				}
			}
			# Each loop's start is read before its head is, so nothing keeps
			# the reader given alive while the head grows its lists
			# (QUADRATIC.md, entry 12).
			Name("while") => {
				at = reader.at
				tested = KavaReader.skip_parentheses(KavaState.advance(reader))?
				KavaReader.loop_rest(tested, at)
			}
			Name("for") => {
				at = reader.at
				headed = KavaReader.read_for_head(KavaState.advance(reader))?
				KavaReader.loop_rest(headed, at)
			}
			Name("do") => KavaReader.do_while(reader)
			Name("return") => KavaReader.return_statement(reader)
			Name("try") => KavaReader.try_statement(reader)
			Name("switch") => KavaReader.switch_statement(reader)
			Name("throw") => {
				thrown = KavaReader.expression(KavaState.advance(reader), AtStatementEnd)?
				KavaReader.statement_end(thrown)
			}
			Name("break") => KavaReader.jump(reader)
			Name("continue") => KavaReader.jump(reader)
			Name("ghost") if on_line and KavaReader.is_ghost_start(next_kind) => {
				KavaReader.ghost_statement(reader)
			}
			Name("size") if on_line and KavaReader.is_size_start(reader) => {
				KavaReader.size_generator(reader)
			}
			Name("expect") => Err(KavaReader.expect_misplaced(reader))
			Name("type") if KavaTypingAliases.is_alias_start(reader.tokens, reader.at) => {
				KavaReader.type_alias(reader)
			}
			Name("requires") if on_line and KavaReader.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`requires` goes between a function's parameters and its body",
					),
				)
			}
			Name("ensures") if on_line and KavaReader.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`ensures` goes between a function's parameters and its body",
					),
				)
			}
			Name("invariant") if on_line and KavaReader.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`invariant` goes after a loop's head, or among a class's members",
					),
				)
			}
			Name("cost") if KavaReader.is_cost_start(reader) => {
				Err(
					KavaState.fault_here(
						reader,
						"`cost` goes after a function's parameters or a loop's head",
					),
				)
			}
			Name(word) if next_kind == Punct(":") and !KavaReader.is_keyword(word) => {
				KavaReader.statement(KavaState.advance(KavaState.advance(reader)))
			}
			_ => {
				done = KavaReader.expression(reader, AtStatementEnd)?
				KavaReader.statement_end(done)
			}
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

	skip_parentheses : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	skip_parentheses = |reader| {
		opened = KavaState.expect_punct(reader, "(")?
		inside = KavaReader.expression(opened, AtClose)?
		KavaState.expect_punct(inside, ")")
	}

	## A `break` or a `continue`, and the label it may name. A labelled
	## `continue` is refused in every program, plain JavaScript included
	## (LANGUAGE.md, "Constructs refused by name").
	jump : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	jump = |reader| {
		next = KavaState.next_token(reader)
		label = match next.kind {
			Name(word) if next.before == SameLine => Named(word)
			_ => Unlabelled
		}
		match label {
			Named(word) if KavaState.is_word(reader, "continue") => {
				why = "a labelled `continue` (`continue ${word}`) jumps back across loops"
				cost = "which costs every loop's optimizations"
				fix = Str.join_with(
					[
						"`break` out of the inner loop instead,",
						"and if the outer loop's body goes on after it,",
						"set a flag before the `break`",
						"and test it there with a plain `continue`",
					],
					" ",
				)
				return Err(KavaState.fault_here(reader, "${why}, ${cost}: ${fix}"))
			}
			_ => {}
		}
		past = KavaState.advance(reader)
		labelled = match label {
			Named(_) => KavaState.advance(past)
			Unlabelled => past
		}
		KavaReader.statement_end(labelled)
	}

	try_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	try_statement = |reader| {
		tried = KavaReader.block(KavaState.advance(reader))?
		caught = if KavaState.is_word(tried, "catch") {
			past = KavaState.advance(tried)
			bound = if KavaState.is_punct(past, "(") {
				named = KavaReader.binding(KavaState.advance(past))?
				KavaState.expect_punct(named, ")")?
			} else {
				past
			}
			KavaReader.block(bound)?
		} else {
			tried
		}
		if KavaState.is_word(caught, "finally") {
			KavaReader.block(KavaState.advance(caught))
		} else {
			Ok(caught)
		}
	}

	switch_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	switch_statement = |reader| {
		tested = KavaReader.skip_parentheses(KavaState.advance(reader))?
		var $reader = KavaState.expect_punct(tested, "{")?
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = if KavaState.is_word($reader, "case") {
				labelled = KavaReader.expression(KavaState.advance($reader), AtColon)?
				KavaState.expect_punct(labelled, ":")?
			} else if KavaState.is_word(
				$reader,
				"default",
			) and KavaState.next_token($reader).kind == Punct(":") {
				KavaState.advance(KavaState.advance($reader))
			} else {
				KavaReader.statement($reader)?
			}
		}
		KavaState.expect_punct($reader, "}")
	}

	## A `let` or `const` statement; a checked build checks each typed name
	## after it.
	declaration_statement : KavaState.State, [Let, Const] -> Try(KavaState.State, Lexer.Fault)
	declaration_statement = |reader, kind| {
		declared = KavaReader.declaration(reader, kind)?
		ended = KavaReader.statement_end(declared.reader)?
		checks = declared.parsed.map(
			|typed| KavaChecks.guard(
				KavaTypes.check_of(typed.shape, typed.name),
				{
					file: ended.file,
					what: "type ${typed.name}: ${typed.text}",
					line: typed.line,
				},
			),
		)
		if checks.is_empty() {
			Ok(ended)
		} else {
			line = Str.join_with(checks, " ")
			inserted = match KavaReader.ended_at(ended) {
				Semicolon(at) => Edits.insertion(at, " ${line}")
				NoSemicolon(at) => Edits.insertion(at, "; ${line}")
			}
			Ok(KavaState.with_edits(ended, { strip_edits: [], checked_edits: [inserted] }))
		}
	}

	## `own let` or `own const` and its declaration, of one name: both modes
	## delete `own`, and a checked build declares a `const` as a `let`, so a
	## hand-over can leave its poison there (KavaOwnership refuses every other
	## new value for it).
	owned_declaration : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	owned_declaration = |reader| {
		keyword = KavaState.token(reader)
		declaring = KavaState.next_token(reader)
		is_const = declaring.kind == Name("const")
		if reader.code != Ordinary {
			return Err(
				KavaState.fault_here(reader, "a ghost or a clause can't declare an owned value"),
			)
		}
		is_named = match KavaState.token_at(reader, reader.at + 2).kind {
			Name(word) => !KavaReader.is_keyword(word)
			_ => False
		}
		if !is_named {
			return Err(
				KavaState.fault_here(
					reader,
					"`own let` and `own const` declare a name: write `own let <name> = ...`",
				),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		as_let = {
			start: declaring.start,
			end: declaring.end,
			text: "let",
		}
		checked = if is_const {
			[cut, as_let]
		} else {
			[cut]
		}
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: checked })
		marked = {
			..edited,
			owned_declared: edited.owned_declared.append({ index: from + 2, fixed: is_const }),
		}
		KavaReader.declaration_statement(KavaState.advance(marked), Let)
	}

	## A declaration's names, each typed one with its type (for a check).
	Declared : {
		name : Str,
		shape : KavaTypes.Shape,
		text : Str,
		line : U64,
	}

	declaration : KavaState.State,
	[Let, Const] -> Try(
		KavaReader.Parsed(List(KavaReader.Declared)),
		Lexer.Fault,
	)
	declaration = |reader, kind| {
		var $reader = KavaState.advance(reader)
		var $typed = []
		var $more = True
		while $more {
			first = KavaState.token($reader)
			first_index = $reader.at
			name = match first.kind {
				Name(word) => Named(word)
				_ => Patterned
			}
			uses_before = $reader.uses.len()
			bound = KavaReader.binding($reader)?
			$reader = match kind {
				Const => {
					is_bound = |met| met.role == Bound
					bound_here = bound.uses.drop_first(uses_before).keep_if(is_bound)
					binding_at = bound_here.map(|met| met.index)
					{ ..bound, constants: List.concat(bound.constants, binding_at) }
				}
				Let => bound
			}
			if KavaState.is_punct($reader, ":") {
				typed = KavaReader.annotation($reader, name != Patterned)?
				$reader = typed.reader
				match name {
					Named(word) => {
						$reader = {
							..$reader,
							typed_names: $reader.typed_names.append({
								index: first_index,
								shape: typed.parsed.shape,
								text: typed.parsed.text,
							}),
						}
						$typed = $typed.append({
							name: word,
							shape: typed.parsed.shape,
							text: typed.parsed.text,
							line: first.line,
						})
					}
					Patterned => {}
				}
			}
			if KavaState.is_punct($reader, "=") {
				$reader = KavaReader.expression(KavaState.advance($reader), AtDeclaratorEnd)?
			}
			if KavaState.is_punct($reader, ",") {
				$reader = KavaState.advance($reader)
			} else {
				$more = False
			}
		}
		Ok({ reader: $reader, parsed: $typed })
	}

	## A type after the `:` here, deleted in both modes: its shape and its
	## text as written. A type the typing pass proves (`proved`: a scalar on
	## a named parameter, a result, or a named `let` or `const`) is a fact
	## for it; any other is refused until its rules are built (`drafted`).
	annotation : KavaState.State,
	Bool -> Try(
		KavaReader.Parsed({ shape : KavaTypes.Shape, text : Str }),
		Lexer.Fault,
	)
	annotation = |reader, proved| {
		written = KavaTypes.shape_at(reader.tokens, reader.at + 1)?
		read = { ..written, shape: KavaTypingAliases.resolved_in(written.shape, reader.aliases) }
		text = KavaState.one_line(reader, { first: reader.at + 1, past: read.next })
		# Read before the deletion hands the reader on (QUADRATIC.md, entry 5).
		at = reader.at
		ordinary = reader.code == Ordinary
		cut = KavaState.deleted_in_both(reader, { first: at, past: read.next })
		drafted = if proved and ordinary {
			cut.drafted
		} else {
			cut.drafted.append({ what: "a type (`: ${text}`)", index: at })
		}
		Ok({ reader: { ..cut, at: read.next, drafted }, parsed: { shape: read.shape, text: text } })
	}

	# ---- bindings --------------------------------------------------------------

	## A name or a pattern that binds names, each a `Bound` use.
	binding : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	binding = |reader| match KavaState.token(reader).kind {
		Name(word) if !KavaReader.is_keyword(word) => Ok(
			KavaState.advance(
				KavaState.with_use(
					reader,
					{
						index: reader.at,
						name: word,
						role: Bound,
					},
				),
			),
		)
		Punct("[") => KavaReader.array_pattern(KavaState.advance(reader))
		Punct("{") => KavaReader.object_pattern(KavaState.advance(reader))
		_ => Err(
			KavaState.fault_here(
				reader,
				"expected a name or a pattern, found ${KavaState.spelling(reader, reader.at)}",
			),
		)
	}

	array_pattern : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	array_pattern = |reader| {
		var $reader = reader
		while !KavaState.is_punct($reader, "]") and KavaState.token($reader).kind != End {
			if KavaState.is_punct($reader, ",") {
				$reader = KavaState.advance($reader)
			} else {
				spread = if KavaState.is_punct($reader, "...") {
					KavaState.advance($reader)
				} else {
					$reader
				}
				$reader = KavaReader.skip_default(KavaReader.binding(spread)?)?
				$reader = KavaReader.skip_comma($reader, "]")?
			}
		}
		KavaState.expect_punct($reader, "]")
	}

	object_pattern : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	object_pattern = |reader| {
		var $reader = reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = if KavaState.is_punct($reader, "...") {
				KavaReader.binding(KavaState.advance($reader))?
			} else if KavaState.next_token($reader).kind == Punct(":") {
				KavaReader.binding(KavaState.advance(KavaState.advance($reader)))?
			} else if KavaState.is_punct($reader, "[") {
				keyed = KavaReader.skip_brackets($reader)?
				KavaReader.binding(KavaState.expect_punct(keyed, ":")?)?
			} else {
				KavaReader.binding($reader)?
			}
			$reader = KavaReader.skip_default($reader)?
			$reader = KavaReader.skip_comma($reader, "}")?
		}
		KavaState.expect_punct($reader, "}")
	}

	## Past a binding's default, `= e`, when it has one.
	skip_default : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	skip_default = |reader|
		if KavaState.is_punct(reader, "=") {
			KavaReader.expression(KavaState.advance(reader), AtElementEnd)
		} else {
			Ok(reader)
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

	# ---- expressions -----------------------------------------------------------

	## Past an expression, as far as `stop` says it goes.
	expression : KavaState.State, KavaReader.Stop -> Try(KavaState.State, Lexer.Fault)
	expression = |reader, stop| {
		var $reader = reader
		var $first = reader.at
		while !KavaReader.is_stopped($reader, { stop: stop, first: $first }) {
			$reader = KavaReader.term($reader, stop)?
		}
		Ok($reader)
	}

	## Whether the expression that started at token `first` stops here.
	is_stopped : KavaState.State, { stop : KavaReader.Stop, first : U64 } -> Bool
	is_stopped = |reader, started| {
		current = KavaState.token(reader)
		previous = KavaState.previous_token(reader).kind
		is_past_first = reader.at > started.first
		is_broken = current.before == NewLine and !KavaReader.is_continued(previous, current.kind)
		line_ends = is_past_first and is_broken
		comma = current.kind == Punct(",")
		is_body = current.kind == Punct("{") or current.kind == Punct("=>")
		clause_ends = KavaReader.is_clause_word(current.kind) or is_body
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

	## Past one piece of an expression: a token, or a bracket and all it
	## holds, or a function.
	term : KavaState.State, KavaReader.Stop -> Try(KavaState.State, Lexer.Fault)
	term = |unrecorded, stop| {
		reader = KavaReader.with_site(unrecorded)
		current = KavaState.token(reader)
		next = KavaState.next_token(reader)
		# `own` or `lent` before a name, outside a call's arguments.
		is_held = KavaState.is_next_on_line(reader) and KavaReader.is_clause_start(next.kind)
		match current.kind {
			Punct("(") => KavaReader.parenthesis(reader, stop)
			Punct("[") => KavaReader.skip_brackets(reader)
			Punct("{") => KavaReader.object_literal(reader)
			TemplateHead(_) => KavaReader.template(reader)
			Name("function") => KavaReader.function_rest(KavaState.advance(reader))
			Name("class") => KavaReader.class_rest(KavaState.advance(reader))
			Name(word) if next.kind == Punct("=>") and !KavaReader.is_keyword(word) => {
				parameter = {
					name: Named(word),
					shape: Untyped,
					hold: Shared,
					rest: False,
					line: current.line,
					index: reader.at,
				}
				site = reader.at
				bound = KavaState.with_use(
					reader,
					{
						index: reader.at,
						name: word,
						role: Bound,
					},
				)
				KavaReader.arrow_rest(
					{ ..bound, at: site + 1 },
					{ parameters: [parameter], stop: stop, site },
				)
			}
			Name("own") if is_held and KavaState.previous_token(reader).kind == Punct("=") => {
				KavaReader.assigned_handover(reader)
			}
			Name("own") if is_held => {
				Err(
					KavaState.fault_here(
						reader,
						"`own` goes before a parameter or a call's argument",
					),
				)
			}
			Name("lent") if is_held => {
				Err(
					KavaState.fault_here(
						reader,
						"`lent` goes before a parameter or a call's argument",
					),
				)
			}
			Name("inout") if is_held => {
				Err(
					KavaState.fault_here(
						reader,
						"`inout` goes before a parameter or a call's argument",
					),
				)
			}
			Name(word) if KavaReader.is_held_opener(reader, word) => {
				Err(KavaState.fault_here(reader, KavaReader.held_opener_fault(word, next.kind)))
			}
			Name(word) if KavaReader.is_keyword(word) => Ok(KavaState.advance(reader))
			Name(word) => Ok(KavaState.advance(KavaReader.name_met(reader, word)))
			_ => Ok(KavaState.advance(reader))
		}
	}

	## Whether `own`, `lent` or `inout` stands before an array or an object
	## literal (`f(lent [1])`), which JavaScript would read as an index into,
	## or a stray block after, a name nothing declares; or before a `(`
	## (`f(lent (a))`, `own(xs)`), which JavaScript reads as a call of a
	## function of that name. A line's end between them changes nothing
	## (`f(lent` then `[1])` on the next line is still an index): each
	## refused, since the word goes before a variable's bare name (LANGUAGE.md
	## 2.9) and only a variable has an owner to hand over or lend from. A
	## property of that name (`o.lent[0]`, `o.own(x)`) and a function's own
	## name (`function lent(`) are no such word.
	is_held_opener : KavaState.State, Str -> Bool
	is_held_opener = |reader, word| {
		next = KavaState.next_token(reader).kind
		is_literal = next == Punct("[") or next == Punct("{")
		is_call = next == Punct("(")
		is_named = if reader.at == 0 {
			False
		} else {
			previous = KavaState.previous_token(reader).kind
			previous == Punct(".") or previous == Punct("?.") or previous == Name("function")
		}
		is_word = ["own", "lent", "inout"].contains(word)
		is_word and (is_literal or is_call) and !is_named
	}

	## The refusal of `word` before the literal or the parenthesis `opener`
	## opens.
	held_opener_fault : Str, Lexer.TokenKind -> Str
	held_opener_fault = |word, opener| {
		named = if (opener == Punct("[")) "`const xs = [...]`" else "`const o = {...}`"
		no_owner = "a literal has no owner to lend from"
		does = match word {
			"own" => "hands over a variable: a literal has no owner to hand it over"
			"inout" => "lends a variable for change: ${no_owner}; name it first (${named})"
			_ => "lends a variable: ${no_owner}"
		}
		bare = "name it first (${named}) or pass it bare"
		if opener == Punct("(") {
			placed = "`${word}` goes before a variable's bare name, `${word} a`"
			call = "JavaScript reads `${word}(...)` as a call of a function `${word}`"
			"${placed}: ${call}, which KavaScript doesn't allow: drop the parentheses"
		} else if word == "inout" {
			"`inout` ${does}"
		} else {
			"`${word}` ${does}; ${bare}"
		}
	}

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
			Name(word) if !is_member and !KavaReader.is_keyword(word) and after == Punct("+=") => {
				if KavaReader.is_statement_start(previous, current.before) {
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
			(Ordinary, Called(word)) => KavaReader.with_charged(reader, Called(word))
			(Ordinary, Grown(word)) => KavaReader.with_charged(reader, Grown(word))
			(Ordinary, GrownBy(word)) => KavaReader.with_charged(reader, GrownBy(word))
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
		Number(_) => before == NewLine
		Text(_) => before == NewLine
		_ => False
	}

	## The reader at a `...` spread, recorded in ordinary code, and past it.
	spread_met : KavaState.State -> KavaState.State
	spread_met = |reader| {
		met = match reader.code {
			Ordinary => KavaReader.with_charged(reader, Spread)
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
			Punct(text) => KavaReader.assignments.contains(text)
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

	## A `(`: an arrow function's parameters, a call's arguments, or a
	## parenthesized expression.
	parenthesis : KavaState.State, KavaReader.Stop -> Try(KavaState.State, Lexer.Fault)
	parenthesis = |reader, stop| {
		before = KavaState.previous_token(reader).kind
		is_callee = reader.at > 0 and match before {
			Name(word) => !KavaReader.is_keyword(word) or word == "this" or word == "super"
			Punct(")") => True
			Punct("]") => True
			TemplateWhole(_) => True
			TemplateTail(_) => True
			_ => False
		}
		if KavaReader.is_arrow(reader) {
			site = reader.at
			parameters = KavaReader.parameter_list(reader)?
			KavaReader.arrow_rest(
				parameters.reader,
				{
					parameters: parameters.parsed,
					stop: stop,
					site: site,
				},
			)
		} else if is_callee {
			KavaReader.arguments(reader)
		} else {
			KavaReader.skip_parentheses(reader)
		}
	}

	## Whether the `(` here opens an arrow function's parameters: its `)` is
	## followed by `=>`, by a contract, or by a type and then one of them.
	is_arrow : KavaState.State -> Bool
	is_arrow = |reader| {
		past = KavaState.past_closing(reader, reader.at)
		after = KavaState.token_at(reader, past).kind
		is_arrow_head = |kind| kind == Punct("=>") or KavaReader.is_clause_word(kind)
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

	## A call's arguments, from its `(`; an argument may be handed over
	## (`own a`) or lent (`lent e`).
	arguments : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	arguments = |reader| {
		var $reader = KavaState.advance(reader)
		while !KavaState.is_punct($reader, ")") and KavaState.token($reader).kind != End {
			next = KavaState.next_token($reader)
			on_line = KavaState.is_next_on_line($reader)
			$reader = if KavaState.is_word(
				$reader,
				"own",
			) and on_line and KavaReader.is_clause_start(next.kind) {
				KavaReader.handover($reader)?
			} else if KavaState.is_word(
				$reader,
				"lent",
			) and on_line and KavaReader.is_clause_start(next.kind) {
				KavaReader.lending($reader)?
			} else if KavaState.is_word(
				$reader,
				"inout",
			) and on_line and KavaReader.is_clause_start(next.kind) {
				KavaReader.lending_for_change($reader)?
			} else if KavaState.is_punct($reader, "...") {
				KavaReader.expression(KavaReader.spread_met($reader), AtElementEnd)?
			} else {
				KavaReader.expression($reader, AtElementEnd)?
			}
			$reader = KavaReader.skip_comma($reader, ")")?
		}
		KavaState.expect_punct($reader, ")")
	}

	## `own a` among a call's arguments: strip mode deletes `own`; a checked
	## build hands `a`'s value over and leaves a poison in `a`, which throws
	## at any use (KavaChecks.helpers' `$kava_poison`).
	handover : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	handover = |reader| {
		after = KavaState.token_at(reader, reader.at + 2).kind
		is_whole = after == Punct(",") or after == Punct(")")
		fix = "`own` hands over a variable: write `own <name>`"
		KavaReader.handed_name(reader, { is_whole, fix })
	}

	## `= own a`, a variable handed over by an assignment or a declaration
	## (`o.k = own v`), read as a call's `own a` is.
	assigned_handover : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	assigned_handover = |reader| {
		after = KavaState.token_at(reader, reader.at + 2)
		is_end = match after.kind {
			Punct(";") => True
			Punct(",") => True
			Punct(")") => True
			Punct("}") => True
			End => True
			_ => after.before == NewLine
		}
		fix = "`own` after `=` hands over a variable: write `= own <name>`"
		KavaReader.handed_name(reader, { is_whole: is_end, fix })
	}

	## `own a`, its name whole when `is_whole`, or the fault `fix` names.
	handed_name : KavaState.State,
	{
		is_whole : Bool,
		fix : Str,
	} -> Try(KavaState.State, Lexer.Fault)
	handed_name = |reader, { is_whole, fix }| {
		keyword = KavaState.token(reader)
		named = KavaState.next_token(reader)
		name = match named.kind {
			Name(word) if is_whole => Ok(word)
			_ => Err(KavaState.fault_here(reader, fix))
		}?
		if reader.code != Ordinary {
			return Err(KavaState.fault_here(reader, "a ghost or a clause can't hand a value over"))
		}
		poisoned = {
			start: keyword.start,
			end: named.end,
			text: KavaChecks.handed_over({
				file: reader.file,
				name: name,
				line: keyword.line,
			}),
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [poisoned] })
		handed = KavaState.with_use(
			edited,
			{
				index: from + 1,
				name: name,
				role: Handed,
			},
		)
		held = handed.argument_holds.append({ index: from + 1, hold: Owned })
		Ok({
			..handed,
			at: from + 2,
			argument_holds: held,
		})
	}

	## `inout a` among a call's arguments, a variable lent for change: both
	## modes delete `inout` (KavaOwnership holds the loan to its rules).
	lending_for_change : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	lending_for_change = |reader| {
		keyword = KavaState.token(reader)
		named = KavaState.next_token(reader)
		after = KavaState.token_at(reader, reader.at + 2).kind
		name = match named.kind {
			Name(word) if after == Punct(",") or after == Punct(")") => Ok(word)
			_ => Err(
				KavaState.fault_here(
					reader,
					"`inout` lends a variable for change: write `inout <name>`",
				),
			)
		}?
		if reader.code != Ordinary {
			return Err(
				KavaState.fault_here(reader, "a ghost or a clause can't lend a value for change"),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [cut] })
		used = KavaState.with_use(
			edited,
			{
				index: from + 1,
				name: name,
				role: Read,
			},
		)
		held = used.argument_holds.append({ index: from + 1, hold: InOut })
		Ok({
			..used,
			at: from + 2,
			argument_holds: held,
		})
	}

	## `lent e` among a call's arguments: strip mode deletes `lent`; a
	## checked build passes a view of `e` that throws at any write.
	lending : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	lending = |reader| {
		keyword = KavaState.token(reader)
		first = reader.at + 1
		# What the edits read of the reader given is read before the
		# expression is, so nothing keeps it alive while the expression
		# grows its lists (QUADRATIC.md, entry 12).
		place = "${reader.file}, line ${keyword.line.to_str()}"
		first_start = KavaState.token_at(reader, first).start
		src = reader.src
		lent = KavaReader.expression(KavaState.advance(reader), AtElementEnd)?
		text = KavaState.one_line(lent, { first: first, past: lent.at })
		said = KavaChecks.string_literal("kava: lent ${text} failed: it was written (${place})")
		opened = {
			start: keyword.start,
			end: first_start,
			text: "$kava_lend(",
		}
		closed = Edits.insertion(KavaState.previous_token(lent).end, ", ${said})")
		cut = Edits.deletion(
			src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		marked = KavaState.with_edits(lent, { strip_edits: [cut], checked_edits: [opened, closed] })
		Ok({ ..marked, argument_holds: marked.argument_holds.append({ index: first, hold: Lent }) })
	}

	skip_brackets : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	skip_brackets = |reader| {
		var $reader = KavaState.advance(reader)
		while !KavaState.is_punct($reader, "]") and KavaState.token($reader).kind != End {
			$reader = if KavaState.is_punct($reader, ",") {
				KavaState.advance($reader)
			} else if KavaState.is_punct($reader, "...") {
				KavaReader.expression(KavaReader.spread_met($reader), AtElementEnd)?
			} else {
				KavaReader.skip_comma(KavaReader.expression($reader, AtElementEnd)?, "]")?
			}
		}
		closed = KavaState.expect_punct($reader, "]")?
		Ok(KavaReader.without_pattern_spreads(closed, reader.at))
	}

	template : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	template = |reader| {
		var $reader = KavaState.advance(reader)
		var $open = True
		while $open {
			$reader = KavaReader.expression($reader, AtClose)?
			match KavaState.token($reader).kind {
				TemplateMiddle(_) => {
					$reader = KavaState.advance($reader)
				}
				TemplateTail(_) => {
					$reader = KavaState.advance($reader)
					$open = False
				}
				_ => {
					return Err(
						KavaState.fault_here(
							$reader,
							"a template's substitution that never closes",
						),
					)
				}
			}
		}
		Ok($reader)
	}

	## An object literal, from its `{`: its keys are no names read, a
	## shorthand `{ a }` reads `a`, and a method is a function.
	object_literal : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	object_literal = |reader| {
		var $reader = KavaState.advance(reader)
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			current = KavaState.token($reader)
			after = KavaState.next_token($reader).kind
			$reader = if KavaState.is_punct($reader, "...") {
				KavaReader.expression(KavaReader.spread_met($reader), AtElementEnd)?
			} else if after == Punct(":") {
				KavaReader.expression(KavaState.advance(KavaState.advance($reader)), AtElementEnd)?
			} else if after == Punct("(") {
				KavaReader.method(
					KavaState.advance($reader),
					{
						contract_of: Plain,
						kind: Method,
						invariants: [],
						name: "",
						site: $reader.at,
					},
				)?
			} else if KavaState.is_punct($reader, "[") {
				keyed = KavaReader.skip_brackets($reader)?
				if KavaState.is_punct(keyed, "(") {
					KavaReader.method(
						keyed,
						{
							contract_of: Plain,
							kind: Method,
							invariants: [],
							name: "",
							site: $reader.at,
						},
					)?
				} else {
					KavaReader.expression(KavaState.expect_punct(keyed, ":")?, AtElementEnd)?
				}
			} else {
				match current.kind {
					Name(word) => KavaReader.skip_default(
						KavaState.advance(
							KavaState.with_use(
								$reader,
								{
									index: $reader.at,
									name: word,
									role: Shorthand,
								},
							),
						),
					)?
					_ => {
						found = KavaState.spelling($reader, $reader.at)
						return Err(
							KavaState.fault_here($reader, "expected a property, found ${found}"),
						)
					}
				}
			}
			$reader = KavaReader.skip_comma($reader, "}")?
		}
		closed = KavaState.expect_punct($reader, "}")?
		Ok(KavaReader.without_pattern_spreads(closed, reader.at))
	}

	# ---- functions -------------------------------------------------------------

	## What a function is, for its checks: a plain function, a class's
	## constructor, or a method its class's invariants hold after.
	Member : [Plain, Constructor, Method]

	## Where a function stands: what its checks hold it to, and its name, ""
	## for none, which a cost claim is measured by.
	Placing : {
		contract_of : KavaReader.Member,
		kind : KavaState.FunctionKind,
		invariants : List(KavaChecks.Clause),
		name : Str,
		# The token the function starts at as the subset's parser places it:
		# `function`, a method's key, an arrow's first token.
		site : U64,
	}

	## A function after its `function` keyword: an optional name, then the
	## rest as every function has it.
	function_rest : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	function_rest = |reader| {
		name = match KavaState.token(reader).kind {
			Name(word) if !KavaReader.is_keyword(word) => word
			_ => ""
		}
		named = match KavaState.token(reader).kind {
			Name(word) if !KavaReader.is_keyword(word) => KavaState.advance(
				KavaState.with_use(
					reader,
					{
						index: reader.at,
						name: word,
						role: Bound,
					},
				),
			)
			_ => reader
		}
		KavaReader.method(
			named,
			{
				contract_of: Plain,
				kind: Function,
				invariants: [],
				name: name,
				site: reader.at.minus_saturated(1),
			},
		)
	}

	## The name an unnamed function expression is given by its declaration
	## (`const f = function (...)`), read from the two tokens before its
	## `function`; "" for any other function.
	bound_to : KavaState.State, KavaReader.Placing -> Str
	bound_to = |reader, placing| {
		kind = |at| KavaState.token_at(reader, at).kind
		is_expression = placing.kind == Function and placing.name == "" and placing.site >= 2
		before = placing.site.minus_saturated(1)
		is_assigned = kind(placing.site) == Name("function") and kind(before) == Punct("=")
		if is_expression and is_assigned {
			match kind(placing.site - 2) {
				Name(word) => word
				_ => ""
			}
		} else {
			""
		}
	}

	## A function from its parameters' `(` to its body's `}`.
	method : KavaState.State, KavaReader.Placing -> Try(KavaState.State, Lexer.Fault)
	method = |reader, placing| {
		bound = KavaReader.bound_to(reader, placing)
		parameters = KavaReader.parameter_list(reader)?
		held = KavaReader.with_holds(
			parameters.reader,
			{ site: placing.site, parameters: parameters.parsed },
		)
		result = KavaReader.result_type(held)?
		KavaReader.result_said(
			result.reader,
			{
				site: placing.site,
				name: placing.name,
				parameters: parameters.parsed,
				result: result.parsed,
				is_constructor: placing.contract_of == Constructor,
			},
		)?
		clauses = KavaReader.function_clauses(
			KavaReader.with_signature(
				result.reader,
				{
					site: placing.site,
					parameters: parameters.parsed,
					result: result.parsed,
				},
			),
		)?
		invariants = match placing.contract_of {
			Plain => []
			_ => placing.invariants
		}
		signature = {
			parameters: parameters.parsed,
			result: result.parsed,
			invariants: invariants,
		}
		contract = KavaReader.contract_of(clauses.parsed, signature)
		contracted = KavaReader.with_contracted(
			clauses.reader,
			{
				site: placing.site,
				name: placing.name,
				parameters: parameters.parsed,
				clauses: clauses.parsed.proved,
			},
		)
		KavaReader.function_body(
			contracted,
			{
				contract: contract,
				kind: placing.kind,
				bound_to: bound,
				name: placing.name,
				claims: clauses.parsed.claims,
				proves_result: clauses.parsed.proved.any(|c| c.word == Ensures),
			},
		)
	}

	## The rest of an arrow function, after its parameters: its result's
	## type and contract, `=>`, and its body.
	arrow_rest : KavaState.State,
	{
		parameters : List(KavaChecks.Parameter),
		stop : KavaReader.Stop,
		site : U64,
	} -> Try(KavaState.State, Lexer.Fault)
	arrow_rest = |unheld, arrow_head| {
		stop = arrow_head.stop
		reader = KavaReader.with_holds(
			unheld,
			{ site: arrow_head.site, parameters: arrow_head.parameters },
		)
		result = KavaReader.result_type(reader)?
		KavaReader.result_said(
			result.reader,
			{
				site: arrow_head.site,
				name: "",
				parameters: arrow_head.parameters,
				result: result.parsed,
				is_constructor: False,
			},
		)?
		clauses = KavaReader.function_clauses(
			KavaReader.with_signature(
				result.reader,
				{
					site: arrow_head.site,
					parameters: arrow_head.parameters,
					result: result.parsed,
				},
			),
		)?
		signature = { parameters: arrow_head.parameters, result: result.parsed, invariants: [] }
		contract = KavaReader.contract_of(clauses.parsed, signature)
		contracted = KavaReader.with_contracted(
			clauses.reader,
			{
				site: arrow_head.site,
				name: "",
				parameters: arrow_head.parameters,
				clauses: clauses.parsed.proved,
			},
		)
		arrow = KavaState.expect_punct(contracted, "=>")?
		if KavaState.is_punct(arrow, "{") {
			KavaReader.function_body(
				arrow,
				{
					contract: contract,
					kind: Arrow,
					bound_to: "",
					name: "",
					claims: clauses.parsed.claims,
					proves_result: clauses.parsed.proved.any(|c| c.word == Ensures),
				},
			)
		} else {
			first = arrow.at
			framed = { ..arrow, frames: arrow.frames.append([]) }
			body = KavaReader.expression(framed, stop)?
			stretch = { first: first, past: body.at }
			start = KavaState.token_at(body, first).start
			end = KavaState.previous_token(body).end
			unframed = clauses.parsed.claims.map(
				|claim| {
					name: "",
					claim: claim,
					body: Unframed,
					kind: Arrow,
					parameters: contract.parameters,
					result_said: contract.result != Untyped,
					bound_to: "",
				},
			)
			closed = {
				..body,
				frames: body.frames.drop_last(1),
				bodies: body.bodies.append(stretch),
				bodies_typed: body.bodies_typed.append(KavaReader.typed_body(stretch, contract)),
				cost_claims: List.concat(body.cost_claims, unframed),
			}
			entry = KavaChecks.entry_checks(closed.file, contract)
			exits = KavaChecks.exit_checks(closed.file, contract)
			if entry == "" and exits == "" {
				Ok(closed)
			} else {
				KavaReader.result_kept_apart(closed, stretch)?
				opened = Edits.insertion(start, "{ ${entry} const result = (")
				ended = Edits.insertion(end, "); ${exits} return result; }")
				# Recorded as `KavaState.with_edits` records a checked edit: none
				# inside a clause, whose text is written again whole.
				wrapped = { ..closed, body_wraps: closed.body_wraps.append({ opened, ended }) }
				match closed.code {
					Clausal => Ok(closed)
					Ordinary | Ghostly => Ok(wrapped)
				}
			}
		}
	}

	## The reader having met a function's parameters, their holds recorded
	## for the ownership rules when any is held.
	with_holds : KavaState.State,
	{
		site : U64,
		parameters : List(KavaChecks.Parameter),
	} -> KavaState.State
	with_holds = |reader, met| {
		if met.parameters.all(|parameter| parameter.hold == Shared) {
			reader
		} else {
			holds = met.parameters.map(
				|parameter| {
					name: match parameter.name {
						Named(word) => word
						Patterned => ""
					},
					hold: parameter.hold,
				},
			)
			{
				..reader,
				parameter_holds: reader.parameter_holds.append({ site: met.site, holds: holds }),
			}
		}
	}

	## The reader having met a function's parameters and result, their types
	## recorded for the typing pass when any has one.
	with_signature : KavaState.State,
	{
		site : U64,
		parameters : List(KavaChecks.Parameter),
		result : KavaReader.ResultType,
	} -> KavaState.State
	with_signature = |reader, met| {
		is_typed = |parameter| match parameter.shape {
			Typed(_, _) => True
			Untyped => False
		}
		has_result = match met.result {
			Typed(_, _, _) => True
			Void => True
			Untyped => False
		}
		if !has_result and !met.parameters.any(is_typed) {
			reader
		} else {
			signature = {
				site: met.site,
				parameters: met.parameters.map(
					|parameter| {
						name: match parameter.name {
							Named(word) => word
							Patterned => ""
						},
						shape: parameter.shape,
						rest: parameter.rest,
					},
				),
				result: match met.result {
					Typed(shape, text, _) => Typed(shape, text)
					Void => Void
					Untyped => Untyped
				},
			}
			var $typed = reader.typed_parameters
			for parameter in met.parameters {
				match (parameter.name, parameter.shape) {
					(Named(_), Typed(shape, _)) => {
						$typed = $typed.append({ index: parameter.index, shape })
					}
					_ => {}
				}
			}
			{
				..reader,
				signatures: reader.signatures.append(signature),
				typed_parameters: $typed,
			}
		}
	}

	## A function's parameters, from their `(`, each with its type and
	## whether it is handed over, lent or lent for change.
	parameter_list : KavaState.State -> Try(
		KavaReader.Parsed(List(KavaChecks.Parameter)),
		Lexer.Fault,
	)
	parameter_list = |reader| {
		var $reader = KavaState.expect_punct(reader, "(")?
		var $parameters = []
		while !KavaState.is_punct($reader, ")") and KavaState.token($reader).kind != End {
			first = KavaState.token($reader)
			is_hold_word = KavaState.is_word($reader, "own") or KavaState.is_word(
				$reader,
				"lent",
			) or KavaState.is_word($reader, "inout")
			held_kind = KavaState.next_token($reader).kind
			is_pattern = [
				Punct("{"),
				Punct("["),
				Punct("..."),
			].contains(held_kind)
			is_binding = KavaReader.is_clause_start(held_kind) or is_pattern
			is_held = is_hold_word and KavaState.is_next_on_line($reader) and is_binding
			hold = if !is_held {
				Shared
			} else if KavaState.is_word($reader, "own") {
				Owned
			} else if KavaState.is_word($reader, "inout") {
				InOut
			} else {
				Lent
			}
			if is_held {
				cut = Edits.deletion(
					$reader.src,
					{
						start: first.start,
						end: first.end,
						side: SpacesAfter,
					},
				)
				$reader = KavaState.advance(
					KavaState.with_edits($reader, { strip_edits: [cut], checked_edits: [cut] }),
				)
			}
			is_rest = KavaState.is_punct($reader, "...")
			if is_rest {
				$reader = KavaState.advance($reader)
			}
			name = match KavaState.token($reader).kind {
				Name(word) => Named(word)
				_ => Patterned
			}
			if hold == InOut and name == Patterned {
				return Err(
					KavaState.fault_here(
						$reader,
						"`inout` goes before a parameter's name, not a pattern",
					),
				)
			}
			if hold == Lent and name == Patterned {
				return Err(
					KavaState.fault_here(
						$reader,
						"`lent` goes before a parameter's name, not a pattern",
					),
				)
			}
			line = KavaState.token($reader).line
			name_index = $reader.at
			$reader = KavaReader.binding($reader)?
			shape = if KavaState.is_punct($reader, ":") {
				typed = KavaReader.annotation($reader, name != Patterned)?
				$reader = typed.reader
				Typed(typed.parsed.shape, typed.parsed.text)
			} else {
				Untyped
			}
			$reader = KavaReader.skip_default($reader)?
			$reader = KavaReader.skip_comma($reader, ")")?
			$parameters = $parameters.append({
				name: name,
				shape: shape,
				hold: hold,
				rest: is_rest,
				line: line,
				index: name_index,
			})
		}
		Ok({ reader: KavaState.expect_punct($reader, ")")?, parsed: $parameters })
	}

	## A function's result's type, after its parameters, when it has one.
	result_type : KavaState.State -> Try(KavaReader.Parsed(KavaReader.ResultType), Lexer.Fault)
	result_type = |reader|
		if KavaState.is_punct(reader, ":") and KavaState.next_token(reader).kind == Name("void") {
			past = reader.at + 2
			cut = KavaState.deleted_in_both(reader, { first: reader.at, past: past })
			Ok({ reader: { ..cut, at: past }, parsed: Void })
		} else if KavaState.is_punct(reader, ":") {
			line = KavaState.token(reader).line
			typed = KavaReader.annotation(reader, True)?
			Ok({ reader: typed.reader, parsed: Typed(typed.parsed.shape, typed.parsed.text, line) })
		} else {
			Ok({ reader: reader, parsed: Untyped })
		}

	## A typed function says what it gives: one with a typed parameter and
	## no result type is refused, since its result could be anything (a
	## constructor gives its instance). General policy; the campfire port
	## (canvas/campfire/campfire.kava) has ten functions that return nothing.
	result_said : KavaState.State,
	{
		site : U64,
		name : Str,
		parameters : List(KavaChecks.Parameter),
		result : KavaReader.ResultType,
		is_constructor : Bool,
	} -> Try({}, Lexer.Fault)
	result_said = |reader, met| {
		is_typed = |parameter| match parameter.shape {
			Typed(_, _) => True
			Untyped => False
		}
		is_unsaid = match met.result {
			Untyped => True
			_ => False
		}
		if is_unsaid and !met.is_constructor and met.parameters.any(is_typed) {
			name = match KavaState.token_at(reader, met.site).kind {
				_ if met.name != "" => "`${met.name}`"
				Name(word) if word != "function" => "`${word}`"
				_ => "the function"
			}
			Err(
				KavaState.fault_here(
					{ ..reader, at: met.site },
					Str.concat(
						"type: ${name} has typed parameters and no result type: if it returns ",
						"nothing, say so with `: void`; else give its result's type",
					),
				),
			)
		} else {
			Ok({})
		}
	}

	Clauses : {
		required : List(KavaChecks.Clause),
		ensured : List(KavaChecks.Clause),
		olds : List(KavaChecks.Old),
		claims : List(KavaState.Claim),
		# In `Proved` mode, each `requires` and `ensures`, which KavaContracts
		# proves; `required`, `ensured` and `olds` are then empty, so no guard
		# is written.
		proved : List(KavaState.ProvedClause),
	}

	## A function's parts that make its contract, read apart.
	ContractParts : {
		parameters : List(KavaChecks.Parameter),
		result : KavaReader.ResultType,
		invariants : List(KavaChecks.Clause),
	}

	ResultType : [
		Typed(KavaTypes.Shape, Str, U64),
		Void,
		Untyped,
	]

	contract_of : KavaReader.Clauses, KavaReader.ContractParts -> KavaChecks.Contract
	contract_of = |clauses, signature| {
		parameters: signature.parameters,
		result: signature.result,
		required: clauses.required,
		ensured: clauses.ensured,
		invariants: signature.invariants,
		olds: clauses.olds,
	}

	## A function's contract: its `requires`, `ensures` and `cost` clauses,
	## each deleted from both modes' text.
	function_clauses : KavaState.State -> Try(KavaReader.Parsed(KavaReader.Clauses), Lexer.Fault)
	function_clauses = |reader| {
		var $reader = reader
		var $clauses = { required: [], ensured: [], olds: [], claims: [], proved: [] }
		while KavaReader.is_clause_word(KavaState.token($reader).kind) {
			if KavaState.is_word($reader, "cost") {
				if !$clauses.claims.is_empty() {
					return Err(KavaState.fault_here($reader, "a function takes one `cost` clause"))
				}
				read = KavaReader.cost_clause($reader)?
				$reader = read.reader
				$clauses = { ..$clauses, claims: $clauses.claims.append(read.parsed) }
			} else {
				is_ensures = KavaState.is_word($reader, "ensures")
				keyword_at = $reader.at
				read = KavaReader.clause($reader, AtClauseEnd)?
				deleted = KavaState.deleted_in_both(
					read.reader,
					{ first: $reader.at, past: read.reader.at },
				)
				# A proved clause is no draft: KavaContracts holds it.
				$reader = if deleted.contracts == Proved {
					{ ..deleted, drafted: deleted.drafted.drop_last(1) }
				} else {
					deleted
				}
				word = if is_ensures {
					Ensures
				} else {
					Requires
				}
				proved_clause = { word, text: read.parsed.clause.text, at: keyword_at }
				$clauses = if deleted.contracts == Proved {
					{ ..$clauses, proved: $clauses.proved.append(proved_clause) }
				} else if is_ensures {
					{
						..$clauses,
						ensured: $clauses.ensured.append(read.parsed.clause),
						olds: List.concat($clauses.olds, read.parsed.olds),
					}
				} else {
					{ ..$clauses, required: $clauses.required.append(read.parsed.clause) }
				}
			}
		}
		Ok({ reader: $reader, parsed: $clauses })
	}

	## A clause's keyword and its expression: the clause as written, and as a
	## check runs it, each `old(x)` read from a local saved at entry. The
	## caller deletes it, with what else ends it.
	clause : KavaState.State,
	KavaReader.Stop -> Try(
		KavaReader.Parsed({ clause : KavaChecks.Clause, olds : List(KavaChecks.Old) }),
		Lexer.Fault,
	)
	clause = |reader, stop| {
		keyword = KavaState.token(reader)
		first = reader.at + 1
		code = reader.code
		# What is read of the reader given is read before the expression is,
		# so nothing keeps it alive while the expression grows its lists
		# (QUADRATIC.md, entry 12).
		empty = KavaState.fault_here(reader, "a clause with no expression")
		word = KavaState.one_line(reader, { first: reader.at, past: reader.at + 1 })
		read = KavaReader.expression(KavaState.with_code(KavaState.advance(reader), Clausal), stop)?
		if read.at == first {
			return Err(empty)
		}
		olds = KavaReader.olds_in(read, { first: first, past: read.at })
		value = {
			clause: {
				text: KavaState.one_line(read, { first: first, past: read.at }),
				code: olds.code,
				line: keyword.line,
			},
			olds: olds.olds,
		}
		drafted = read.drafted.append({ what: "`${word}`", index: first - 1 })
		Ok({
			reader: {
				..read,
				code: code,
				olds: olds.count,
				drafted,
			},
			parsed: value,
		})
	}

	## The tokens `first` up to `past` as a check runs them: each `old(x)`
	## the local that saves `x` at entry, numbered from the reader's count.
	olds_in : KavaState.State,
	KavaState.Stretch -> {
		code : Str,
		olds : List(KavaChecks.Old),
		count : U64,
	}
	olds_in = |reader, stretch| {
		first = stretch.first
		past = stretch.past
		var $pieces = []
		var $olds = []
		var $count = reader.olds
		var $at = first
		var $last_end = KavaState.token_at(reader, first).start
		while $at < past {
			here = KavaState.token_at(reader, $at)
			space = if here.start > $last_end and $at > first {
				" "
			} else {
				""
			}
			is_called = KavaState.token_at(reader, $at + 1).kind == Punct("(")
			is_field = KavaState.token_at(reader, $at.minus_saturated(1)).kind == Punct(".")
			is_old = here.kind == Name("old") and is_called and !is_field
			if is_old {
				closing = KavaState.past_closing(reader, $at + 1)
				$count = $count + 1
				local = "$kava_old_${$count.to_str()}"
				$olds = $olds.append({
					local: local,
					code: KavaState.one_line(reader, { first: $at + 2, past: closing - 1 }),
				})
				$pieces = $pieces.append("${space}${local}")
				$last_end = KavaState.token_at(reader, closing - 1).end
				$at = closing
			} else {
				piece = KavaState.one_line(reader, { first: $at, past: $at + 1 })
				$pieces = $pieces.append("${space}${piece}")
				$last_end = here.end
				$at = $at + 1
			}
		}
		{
			code: Str.join_with($pieces, ""),
			olds: $olds,
			count: $count,
		}
	}

	## The class a `cost` claim's word names: `constant`, a class over a
	## size, or none. The one home of which words name a class.
	class_named : Str -> Try([Constant, Sized(KavaState.SizedClass)], [NoClass])
	class_named = |word| match word {
		"constant" => Ok(Constant)
		"logarithmic" => Ok(Sized(Logarithmic))
		"linear" => Ok(Sized(Linear))
		"linearithmic" => Ok(Sized(Linearithmic))
		"quadratic" => Ok(Sized(Quadratic))
		"cubic" => Ok(Sized(Cubic))
		_ => Err(NoClass)
	}

	## Whether a class is read but refused until the static check enforces
	## it (KavaRules.enforced_only).
	is_drafted : KavaState.SizedClass -> Bool
	is_drafted = |class| match class {
		Logarithmic => False
		Linear => False
		Linearithmic => False
		Quadratic => False
		Cubic => True
	}

	## Whether the `cost` here starts a claim after a loop's head or where a
	## statement goes: a name follows it on its line, which JavaScript reads
	## as an error.
	is_cost_start : KavaState.State -> Bool
	is_cost_start = |reader| {
		is_named = match KavaState.next_token(reader).kind {
			Name(word) => !["in", "of", "instanceof"].contains(word)
			_ => False
		}
		KavaState.is_word(reader, "cost") and KavaState.is_next_on_line(reader) and is_named
	}

	## `cost constant`, `cost logarithmic(e)`, `cost linear(e)`, `cost
	## linearithmic(e)` or `cost quadratic(e)`, read and
	## carried, and its claim given for the static check (KavaCostCheck) and
	## counted mode (KavaCost): strip mode deletes it, and a checked build
	## keeps it as a comment. The size `e` is one expression, read at the
	## function's entry; several sizes are a sum, `linear(xs.length +
	## ys.length)`. A drafted class is read the same and refused.
	cost_clause : KavaState.State -> Try(KavaReader.Parsed(KavaState.Claim), Lexer.Fault)
	cost_clause = |reader| {
		class_at = reader.at + 1
		at_class = { ..reader, at: class_at }
		word = match KavaState.token(at_class).kind {
			Name(named) => named
			_ => {
				return Err(
					KavaState.fault_here(
						at_class,
						KavaReader.classes_named("`cost` takes a class"),
					),
				)
			}
		}
		if word == "O" {
			return Err(KavaReader.old_cost_port(reader))
		}
		named = match KavaReader.class_named(word) {
			Ok(class) => class
			Err(NoClass) => {
				return Err(
					KavaState.fault_here(
						at_class,
						KavaReader.classes_named("`${word}` is no claim's class"),
					),
				)
			}
		}
		after_class = KavaState.advance(at_class)
		(past_size, over) = match named {
			Constant => {
				if KavaState.is_punct(after_class, "(") {
					return Err(
						KavaState.fault_here(
							after_class,
							"`constant` takes no size: write `cost constant`",
						),
					)
				}
				(after_class, Constant)
			}
			Sized(class) => {
				sized = KavaReader.claim_size(after_class, word)?
				size = match KavaCostSize.parse(sized.parsed) {
					Ok(parsed) => parsed
					Err(NotASum) => {
						why = "cost: ${KavaCostSize.unread_text(sized.parsed)}"
						return Err(KavaState.fault_here(reader, why))
					}
				}
				(sized.reader, Over({ class, size }))
			}
		}
		is_drafted_claim = match over {
			Over({ class, .. }) => KavaReader.is_drafted(class)
			Constant => False
		}
		cost_token = KavaState.token(reader)
		claim = {
			over: over,
			token: reader.at,
			line: cost_token.line,
			column: cost_token.column,
		}
		carried = KavaReader.carry(
			past_size,
			{
				first: reader.at,
				past: past_size.at,
				side: SpacesBefore,
			},
		)?
		drafted = if is_drafted_claim {
			what = "a `cost ${word}(...)` claim"
			{ ..carried, drafted: carried.drafted.append({ what: what, index: class_at }) }
		} else {
			carried
		}
		Ok({ reader: drafted, parsed: claim })
	}

	## The claims the static check enforces, as a fault names them.
	enforced_spellings : Str
	enforced_spellings = Str.concat(
		"`cost constant`, `cost logarithmic(size)`, `cost linear(size)`, ",
		"`cost linearithmic(size)` or `cost quadratic(size)`",
	)

	## What a fault says of the classes a claim may name, after `lead`.
	classes_named : Str -> Str
	classes_named = |lead| "${lead}: write ${KavaReader.enforced_spellings}"

	## A class's size, `(e)`, from its `(`, read as a clause's code is, and
	## its code on one line.
	claim_size : KavaState.State, Str -> Try(KavaReader.Parsed(Str), Lexer.Fault)
	claim_size = |reader, word| {
		takes = "`${word}` takes its size: `cost ${word}(xs.length)`"
		if !KavaState.is_punct(reader, "(") {
			return Err(KavaState.fault_here(reader, takes))
		}
		first = reader.at + 1
		code = reader.code
		read = KavaReader.expression(
			KavaState.with_code(KavaState.advance(reader), Clausal),
			AtWhereEnd,
		)?
		if read.at == first {
			return Err(KavaState.fault_here(read, takes))
		}
		if KavaState.is_punct(read, ",") {
			summed = "`cost ${word}(xs.length + ys.length)`"
			return Err(
				KavaState.fault_here(
					read,
					"a claim is over one size: write several as a sum, ${summed}",
				),
			)
		}
		closed = KavaState.expect_punct(read, ")")?
		size = KavaState.one_line(read, { first: first, past: read.at })
		Ok({ reader: KavaState.with_code(closed, code), parsed: size })
	}

	## The fault at a claim in the old spelling, `cost O(n) where n = e`,
	## naming the new one: its class by its `O(...)`, its size by its `where
	## n = ...`.
	old_cost_port : KavaState.State -> Lexer.Fault
	old_cost_port = |reader| {
		port = |written| KavaState.fault_here(
			reader,
			"`cost O(...)` is the old spelling of a claim: write ${written}",
		)
		if KavaState.token_at(reader, reader.at + 2).kind != Punct("(") {
			return port(KavaReader.enforced_spellings)
		}
		past_claim = KavaState.past_closing(reader, reader.at + 2)
		claim = KavaState.one_line(reader, { first: reader.at + 3, past: past_claim - 1 })
		size = KavaReader.old_size(reader, past_claim)
		sized = |word| "`cost ${word}(${size})`"
		if claim == "1" {
			port("`cost constant`")
		} else if claim == "n" {
			port(sized("linear"))
		} else if claim == "n^2" or claim == "n²" or claim == "n * n" {
			port(sized("quadratic"))
		} else if claim == "log n" {
			port(sized("logarithmic"))
		} else if claim == "n log n" {
			port(sized("linearithmic"))
		} else if claim == "n^3" or claim == "n³" {
			port(sized("cubic"))
		} else {
			port(KavaReader.enforced_spellings)
		}
	}

	## The code of an old claim's `where n = e`, read from `at`, or `size`
	## for none.
	old_size : KavaState.State, U64 -> Str
	old_size = |reader, at| {
		if KavaState.token_at(reader, at).kind != Name("where") {
			return "size"
		}
		var $at = at + 1
		while KavaState.token_at(reader, $at + 1).kind == Punct("=") {
			first = $at + 2
			match KavaReader.expression({ ..reader, at: first, code: Clausal }, AtWhereEnd) {
				Ok(past) => {
					if KavaState.token_at(reader, $at).kind == Name("n") {
						return KavaState.one_line(reader, { first: first, past: past.at })
					}
					if KavaState.is_punct(past, ",") {
						$at = past.at + 1
					} else {
						return "size"
					}
				}
				Err(_) => {
					return "size"
				}
			}
		}
		"size"
	}

	## The reader having carried the addition `first` up to `past`: deleted
	## in strip mode, a comment in a checked build, and kept as written.
	## An addition carried, by its tokens, and which spaces its deletion
	## takes.
	Carrying : {
		first : U64,
		past : U64,
		side : Edits.Side,
	}

	carry : KavaState.State, KavaReader.Carrying -> Try(KavaState.State, Lexer.Fault)
	carry = |reader, carrying| {
		first = carrying.first
		past = carrying.past
		side = carrying.side
		start = KavaState.token_at(reader, first).start
		end = KavaState.token_at(reader, past - 1).end
		text = Str.from_utf8(
			reader.src.sublist({ start: start, len: end - start }),
		) ?? crash "KavaReader.carry: tokens hold whole characters"
		if text.contains("*/") {
			return Err(
				KavaState.fault_here({ ..reader, at: first }, "a carried addition can't hold `*/`"),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: start,
				end: end,
				side: side,
			},
		)
		kept = {
			..reader,
			carried: reader.carried.append({
				text: text,
				line: KavaState.token_at(reader, first).line,
			}),
		}
		Ok(
			KavaState.with_edits(
				kept,
				{
					strip_edits: [cut],
					checked_edits: [Edits.insertion(start, "/* "), Edits.insertion(end, " */")],
				},
			),
		)
	}

	## A function's body by its tokens, and whether the function is typed: it
	## writes a result type, as every function with a typed parameter does.
	typed_body : { first : U64, past : U64 }, KavaChecks.Contract -> KavaState.TypedBody
	typed_body = |stretch, contract| {
		typed = match contract.result {
			Untyped => False
			_ => True
		}
		{ first: stretch.first, past: stretch.past, typed }
	}

	## A function's contract, and its name, "" for none, and its cost claims,
	## for counted mode.
	Costing : {
		contract : KavaChecks.Contract,
		kind : KavaState.FunctionKind,
		bound_to : Str,
		name : Str,
		claims : List(KavaState.Claim),
		# Whether an `ensures` KavaContracts proves names `result` here.
		proves_result : Bool,
	}

	## The reader having met a function's `requires` and `ensures` in
	## `Proved` mode, recorded for KavaContracts.
	with_contracted : KavaState.State,
	{
		site : U64,
		name : Str,
		parameters : List(KavaChecks.Parameter),
		clauses : List(KavaState.ProvedClause),
	} -> KavaState.State
	with_contracted = |reader, met| {
		if met.clauses.is_empty() {
			reader
		} else {
			parameters = met.parameters.map(
				|parameter| {
					name: match parameter.name {
						Named(word) => word
						Patterned => ""
					},
					shape: parameter.shape,
				},
			)
			contracted = {
				site: met.site,
				name: met.name,
				parameters,
				clauses: met.clauses,
			}
			{ ..reader, contracted_functions: reader.contracted_functions.append(contracted) }
		}
	}

	## A function's body, from its `{`, then its checks: those at its entry
	## after the `{`, and those at its ways out at each `return` and before
	## the `}`.
	function_body : KavaState.State, KavaReader.Costing -> Try(KavaState.State, Lexer.Fault)
	function_body = |reader, costing| {
		contract = costing.contract
		opened = KavaState.expect_punct({ ..reader, frames: reader.frames.append([]) }, "{")?
		open = KavaState.previous_token(opened).end
		first = opened.at
		inside = KavaReader.statements(opened)?
		closing = KavaState.token(inside)
		closed = KavaState.expect_punct(inside, "}")?
		returns = closed.frames.last() ?? []
		stretch = { first: first, past: inside.at }
		claimed = costing.claims.map(
			|claim| {
				name: costing.name,
				claim: claim,
				body: Framed({ open: open, close: closing.start }),
				kind: costing.kind,
				parameters: contract.parameters,
				result_said: contract.result != Untyped,
				bound_to: costing.bound_to,
			},
		)
		declared = if costing.name == "" {
			closed.functions
		} else {
			closed.functions.append({
				name: costing.name,
				first: first,
				past: inside.at,
			})
		}
		# A declared function's parameters are guarded at each call from
		# untyped code, never at its entry (KavaChecks.edge_guards).
		guards = if costing.name == "" {
			[]
		} else {
			KavaChecks.edge_guards(contract)
		}
		edge_guards = if guards.is_empty() {
			closed.edge_guards
		} else {
			closed.edge_guards.append({ name: costing.name, guards })
		}
		entered_contract = if costing.name == "" {
			contract
		} else {
			untyped = |parameter| { ..parameter, shape: Untyped }
			{ ..contract, parameters: contract.parameters.map(untyped) }
		}
		framed = {
			..closed,
			frames: closed.frames.drop_last(1),
			bodies: closed.bodies.append(stretch),
			bodies_typed: closed.bodies_typed.append(KavaReader.typed_body(stretch, contract)),
			cost_claims: List.concat(closed.cost_claims, claimed),
			functions: declared,
			edge_guards,
		}
		entry = KavaChecks.entry_checks(framed.file, entered_contract)
		exits = KavaChecks.exit_checks(framed.file, contract)
		entered = if entry == "" {
			[]
		} else {
			[Edits.insertion(open, " ${entry}")]
		}
		if exits == "" {
			# A proved `ensures` names `result` too (exits that check it already
			# hold it apart).
			if costing.proves_result {
				KavaReader.result_kept_apart(framed, stretch)?
			}
			Ok(KavaState.with_edits(framed, { strip_edits: [], checked_edits: entered }))
		} else {
			KavaReader.result_kept_apart(framed, stretch)?
			var $edits = entered
			for site in returns {
				value = match site.returned {
					Valued => ""
					Bare => " undefined"
				}
				$edits = $edits.append({
					start: site.keyword_start,
					end: site.keyword_end,
					text: "{ const result =${value}",
				})
				$edits = match site.ending {
					Semicolon(at) => $edits.append(
						Edits.insertion(at, " ${exits} return result; }"),
					)
					NoSemicolon(at) => $edits.append(
						Edits.insertion(at, "; ${exits} return result; }"),
					)
				}
			}
			ends_in_return = match returns.last() {
				Ok(site) => site.next_token == inside.at
				Err(ListWasEmpty) => False
			}
			if !ends_in_return {
				$edits = $edits.append(
					Edits.insertion(closing.start, "{ const result = undefined; ${exits} } "),
				)
			}
			Ok(KavaState.with_edits(framed, { strip_edits: [], checked_edits: $edits }))
		}
	}

	## Nothing, or a fault when ordinary code in a body whose ways out are
	## checked names `result`, which the checks name the value returned.
	result_kept_apart : KavaState.State, KavaState.Stretch -> Try({}, Lexer.Fault)
	result_kept_apart = |reader, stretch| {
		is_inside = |met| met.index >= stretch.first and met.index < stretch.past
		is_variable = |met| met.code != Clausal and met.role != Field and met.role != FieldWritten
		is_result = |met| is_inside(met) and is_variable(met)
		named = reader.results_named.find_first(is_result)
		match named {
			Ok(met) => Err({
				why: KavaReader.result_named,
				line: met.line,
				column: met.column,
			})
			Err(NotFound) => Ok({})
		}
	}

	## The refusal of a variable named `result` where checks name the value
	## returned so.
	result_named : Str
	result_named = Str.concat(
		"`result` names the value an `ensures` or a result's type checks:",
		" rename this variable",
	)

	## The names the uses from `from` on bind.
	bound_names : KavaState.State, U64 -> List(Str)
	bound_names = |
		reader,
		from,
	| reader.uses.drop_first(from).keep_if(|met| met.role == Bound).map(|met| met.name)

	## A `return` and its value, recorded for the function it is in.
	return_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	return_statement = |reader| {
		keyword = KavaState.token(reader)
		if reader.code != Ordinary {
			return Err(KavaState.fault_here(reader, "a ghost or a clause can't return"))
		}
		if reader.frames.is_empty() {
			return Err(KavaState.fault_here(reader, "a `return` outside a function"))
		}
		past = KavaState.advance(reader)
		after = KavaState.token(past)
		is_bare = KavaState.is_punct(
			past,
			";",
		) or KavaState.is_closer(after.kind) or after.before == NewLine
		valued = if is_bare {
			past
		} else {
			KavaReader.expression(past, AtStatementEnd)?
		}
		ended = KavaReader.statement_end(valued)?
		site = {
			keyword_start: keyword.start,
			keyword_end: keyword.end,
			returned: if is_bare {
				Bare
			} else {
				Valued
			},
			ending: KavaReader.ended_at(ended),
			next_token: ended.at,
		}
		frames = ended.frames.drop_last(1).append((ended.frames.last() ?? []).append(site))
		Ok({ ..ended, frames: frames })
	}

	# ---- loops -----------------------------------------------------------------

	## A `for`'s head, from its `(`.
	read_for_head : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	read_for_head = |reader| {
		opened = KavaState.expect_punct(reader, "(")?
		started = if KavaState.is_word(opened, "let") {
			KavaReader.declaration(opened, Let)?.reader
		} else if KavaState.is_word(opened, "const") {
			KavaReader.declaration(opened, Const)?.reader
		} else if KavaState.is_punct(opened, ";") {
			opened
		} else {
			KavaReader.expression(opened, AtClose)?
		}
		if KavaState.is_word(started, "of") or KavaState.is_word(started, "in") {
			KavaState.expect_punct(KavaReader.expression(KavaState.advance(started), AtClose)?, ")")
		} else if KavaState.is_punct(started, ")") {
			Ok(KavaState.advance(started))
		} else {
			tested_from = KavaState.expect_punct(started, ";")?
			tested = KavaReader.expression(tested_from, AtClose)?
			updated_from = KavaState.expect_punct(tested, ";")?
			updated = KavaReader.expression(updated_from, AtClose)?
			KavaState.expect_punct(updated, ")")
		}
	}

	## A loop after its head: its invariants and its cost, then its body; a
	## checked build checks each invariant at the head of every pass.
	loop_rest : KavaState.State, U64 -> Try(KavaState.State, Lexer.Fault)
	loop_rest = |reader, first| {
		var $reader = reader
		var $invariants = []
		var $reading = True
		while $reading {
			on_line = KavaState.is_next_on_line($reader)
			next_kind = KavaState.next_token($reader).kind
			if KavaState.is_word(
				$reader,
				"invariant",
			) and on_line and KavaReader.is_clause_start(next_kind) {
				read = KavaReader.clause($reader, AtClauseEnd)?
				$reader = KavaState.deleted_in_both(
					read.reader,
					{ first: $reader.at, past: read.reader.at },
				)
				$invariants = $invariants.append(read.parsed.clause)
			} else if KavaReader.is_cost_start($reader) {
				read = KavaReader.cost_clause($reader)?
				$reader = {
					..read.reader,
					loop_claims: read.reader.loop_claims.append(read.parsed.line),
					drafted: read.reader.drafted.append({
						what: "a loop's `cost`",
						index: $reader.at,
					}),
				}
			} else {
				$reading = False
			}
		}
		if !$invariants.is_empty() {
			if !KavaState.is_punct($reader, "{") {
				return Err(
					KavaState.fault_here(
						$reader,
						"a loop with an invariant takes a block as its body",
					),
				)
			}
			checks = $invariants.map(
				|each| KavaChecks.guard(
					each.code,
					{
						file: $reader.file,
						what: "invariant ${each.text}",
						line: each.line,
					},
				),
			)
			checked = Edits.insertion(
				KavaState.token($reader).end,
				" ${Str.join_with(checks, " ")}",
			)
			$reader = KavaState.with_edits($reader, { strip_edits: [], checked_edits: [checked] })
		}
		looped = KavaReader.statement($reader)?
		body = {
			line: KavaState.token_at(looped, first).line,
			first: $reader.at,
			past: looped.at,
		}
		Ok({
			..KavaReader.with_loop_body(looped, { code: $reader.code, body: body }),
			loops: looped.loops.append({ first: first, past: looped.at }),
		})
	}

	## The reader having read a loop's body in `code`'s code: counted mode
	## counts the trips of ordinary code's loops alone.
	with_loop_body : KavaState.State,
	{
		code : KavaState.Code,
		body : KavaState.LoopBody,
	} -> KavaState.State
	with_loop_body = |reader, read| match read.code {
		Ordinary => { ..reader, loop_bodies: reader.loop_bodies.append(read.body) }
		_ => reader
	}

	do_while : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	do_while = |reader| {
		# What is read of the reader given is read before the body is, so
		# nothing keeps it alive while the body grows its lists
		# (QUADRATIC.md, entry 12).
		line = KavaState.token(reader).line
		at = reader.at
		code = reader.code
		body = KavaReader.statement(KavaState.advance(reader))?
		if !KavaState.is_word(body, "while") {
			return Err(KavaState.fault_here(body, "expected `while` after a `do` loop's body"))
		}
		body_past = body.at
		tested = KavaReader.skip_parentheses(KavaState.advance(body))?
		ended = if KavaState.is_punct(tested, ";") {
			KavaState.advance(tested)
		} else {
			tested
		}
		do_body = {
			line: line,
			first: at + 1,
			past: body_past,
		}
		past = ended.at
		looped = KavaReader.with_loop_body(ended, { code: code, body: do_body })
		Ok({ ..looped, loops: looped.loops.append({ first: at, past: past }) })
	}

	# ---- classes ---------------------------------------------------------------

	## A class after its `class` keyword: its name, its parent, then its
	## members, its invariants read first so each method's checks hold them.
	class_rest : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	class_rest = |reader| {
		class_name = match KavaState.token(reader).kind {
			Name(word) if !KavaReader.is_keyword(word) => word
			_ => ""
		}
		named = match KavaState.token(reader).kind {
			Name(word) if !KavaReader.is_keyword(word) => KavaState.advance(
				KavaState.with_use(
					reader,
					{
						index: reader.at,
						name: word,
						role: Bound,
					},
				),
			)
			_ => reader
		}
		var $reader = named
		if KavaState.is_word($reader, "extends") {
			$reader = KavaState.advance($reader)
			while !KavaState.is_punct($reader, "{") and KavaState.token($reader).kind != End {
				$reader = KavaReader.term($reader, AtClose)?
			}
		}
		opened = KavaState.expect_punct($reader, "{")?
		invariants = KavaReader.class_invariants(opened)?
		$reader = invariants.reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			at = $reader.at
			skipped = invariants.parsed.find_first(|each| each.first == at)
			$reader = match skipped {
				Ok(each) => { ..$reader, at: each.past }
				Err(NotFound) => KavaReader.member(
					$reader,
					{ invariants: invariants.parsed.map(|each| each.clause), class_name },
				)?
			}
		}
		KavaState.expect_punct($reader, "}")
	}

	## A class's invariants, read ahead of its members from the token after
	## its `{`, each with the span its members' reading skips: a member that
	## starts with `invariant` and, on its line, no `(`, `=`, `;` or `}`.
	class_invariants : KavaState.State -> Try(
		KavaReader.Parsed(
			List(
				{
					clause : KavaChecks.Clause,
					first : U64,
					past : U64,
				},
			),
		),
		Lexer.Fault,
	)
	class_invariants = |reader| {
		var $reader = reader
		var $found = []
		var $at = reader.at
		var $depth = 0
		var $starts_member = True
		while $depth > 0 or (
			KavaState.token_at(
				reader,
				$at,
			).kind != Punct("}") and KavaState.token_at(reader, $at).kind != End
		) {
			here = KavaState.token_at(reader, $at)
			next = KavaState.token_at(reader, $at + 1)
			is_member_start = $depth == 0 and $starts_member
			is_member_name = [
				Punct("("),
				Punct("="),
				Punct(";"),
				Punct("}"),
			].contains(next.kind)
			is_keyword_on_line = here.kind == Name("invariant") and next.before == SameLine
			is_clause = is_keyword_on_line and !is_member_name
			is_invariant = is_member_start and is_clause
			if is_invariant {
				read = KavaReader.clause({ ..$reader, at: $at }, AtStatementEnd)?
				past = if KavaState.is_punct(read.reader, ";") {
					read.reader.at + 1
				} else {
					read.reader.at
				}
				cut = KavaState.deleted_in_both(read.reader, { first: $at, past: past })
				$reader = { ..cut, at: reader.at }
				$found = $found.append({
					clause: read.parsed.clause,
					first: $at,
					past: past,
				})
				$at = past
				$starts_member = True
			} else {
				$depth = match here.kind {
					Punct("{") => $depth + 1
					Punct("(") => $depth + 1
					Punct("[") => $depth + 1
					TemplateHead(_) => $depth + 1
					Punct("}") => $depth.minus_saturated(1)
					Punct(")") => $depth.minus_saturated(1)
					Punct("]") => $depth.minus_saturated(1)
					TemplateTail(_) => $depth.minus_saturated(1)
					_ => $depth
				}
				is_member_end = here.kind == Punct("}") or here.kind == Punct(";")
				$starts_member = $depth == 0 and is_member_end
				$at = $at + 1
			}
		}
		Ok({ reader: $reader, parsed: $found })
	}

	## One member of a class: a method, a constructor, a ghost field, or a
	## field (which the subset refuses, and its parser says so).
	member : KavaState.State,
	{
		invariants : List(KavaChecks.Clause),
		class_name : Str,
	} -> Try(KavaState.State, Lexer.Fault)
	member = |reader, { invariants, class_name }| {
		if KavaState.is_punct(reader, ";") {
			return Ok(KavaState.advance(reader))
		}
		after_ghost = KavaState.next_token(reader).kind
		is_ghost_member = after_ghost != Punct("(") and after_ghost != Punct("=")
		if KavaState.is_word(
			reader,
			"ghost",
		) and KavaState.is_next_on_line(reader) and is_ghost_member {
			return KavaReader.ghost_field(reader)
		}
		is_static = KavaState.is_word(
			reader,
			"static",
		) and KavaState.next_token(reader).kind != Punct("(")
		keyed = if is_static {
			KavaState.advance(reader)
		} else {
			reader
		}
		is_accessor = (
			KavaState.is_word(
				keyed,
				"get",
			) or KavaState.is_word(keyed, "set")
		) and KavaState.next_token(keyed).kind != Punct("(")
		key = if is_accessor {
			KavaState.advance(keyed)
		} else {
			keyed
		}
		named = if KavaState.is_punct(key, "[") {
			KavaReader.skip_brackets(key)?
		} else {
			KavaState.advance(key)
		}
		if KavaState.is_punct(named, "(") {
			placing = if is_static {
				Plain
			} else if KavaState.is_word(key, "constructor") {
				Constructor
			} else {
				Method
			}
			KavaReader.method(
				named,
				{
					contract_of: placing,
					kind: if (placing == Constructor) Constructor else Method,
					invariants: invariants,
					name: "",
					site: key.at,
				},
			)
		} else if KavaState.is_punct(named, ":") and !is_static and !is_accessor {
			KavaReader.declared_field(named, { class_name, name_index: key.at })
		} else {
			typed = if KavaState.is_punct(named, ":") {
				KavaReader.annotation(named, False)?.reader
			} else {
				named
			}
			valued = if KavaState.is_punct(typed, "=") {
				KavaReader.expression(KavaState.advance(typed), AtStatementEnd)?
			} else {
				typed
			}
			KavaReader.statement_end(valued)
		}
	}

	## A class's declared field, `balance: number = 0;`, from its `:`: its
	## type deleted in both modes, its name and value cut from the tree the
	## rules judge alone, and its fact recorded for the typing pass.
	declared_field : KavaState.State,
	{
		class_name : Str,
		name_index : U64,
	} -> Try(KavaState.State, Lexer.Fault)
	declared_field = |reader, { class_name, name_index }| {
		name_token = KavaState.token_at(reader, name_index)
		typed = KavaReader.annotation(reader, True)?
		after_type = typed.reader
		valued = if KavaState.is_punct(after_type, "=") {
			KavaReader.expression(KavaState.advance(after_type), AtStatementEnd)?
		} else {
			after_type
		}
		initializer = if KavaState.is_punct(after_type, "=") {
			{ first: after_type.at + 1, past: valued.at }
		} else {
			{ first: valued.at, past: valued.at }
		}
		ended = KavaReader.statement_end(valued)?
		rest_start = KavaState.token(after_type).start
		rest_end = KavaState.previous_token(ended).end
		cuts = [
			{
				start: name_token.start,
				end: name_token.end,
				text: "",
			},
			{
				start: rest_start,
				end: rest_end,
				text: "",
			},
		]
		field = {
			class_name,
			index: name_index,
			shape: typed.parsed.shape,
			initializer,
		}
		Ok({
			..ended,
			typed_fields: ended.typed_fields.append(field),
			tree_cuts: List.concat(ended.tree_cuts, cuts),
		})
	}

	# ---- ghosts ----------------------------------------------------------------

	## Whether a `ghost` followed on its line by this token starts a ghost.
	is_ghost_start : Lexer.TokenKind -> Bool
	is_ghost_start = |kind| match kind {
		Name(word) => !["in", "of", "instanceof"].contains(word)
		Punct("{") => True
		_ => False
	}

	## `ghost let x = e;`, `ghost { ... }` or `ghost <statement>`: strip mode
	## deletes it whole, and a checked build deletes `ghost` alone.
	ghost_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	ghost_statement = |reader| {
		keyword = KavaState.token(reader)
		code = reader.code
		inside = KavaState.with_code(KavaState.advance(reader), Ghostly)
		uses_before = inside.uses.len()
		ended = if KavaState.is_word(inside, "let") {
			KavaReader.declaration_statement(inside, Let)?
		} else if KavaState.is_word(inside, "const") {
			KavaReader.declaration_statement(inside, Const)?
		} else {
			KavaReader.statement(inside)?
		}
		named = if KavaState.is_word(inside, "let") or KavaState.is_word(inside, "const") {
			bound = KavaReader.bound_names(ended, uses_before)
			{ ..ended, ghost_names: List.concat(ended.ghost_names, bound) }
		} else {
			ended
		}
		KavaReader.ghost_deleted(KavaState.with_code(named, code), keyword)
	}

	## The reader with the ghost from `keyword` to the reader's place deleted
	## whole in strip mode, and its `ghost` alone in a checked build.
	ghost_deleted : KavaState.State, KavaTokens.Spanned -> Try(KavaState.State, Lexer.Fault)
	ghost_deleted = |reader, keyword| {
		whole = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: KavaState.previous_token(reader).end,
				side: SpacesAfter,
			},
		)
		word = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		Ok(KavaState.with_edits(reader, { strip_edits: [whole], checked_edits: [word] }))
	}

	## A class's `ghost f = e;`: a field only checks read.
	ghost_field : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	ghost_field = |reader| {
		keyword = KavaState.token(reader)
		code = reader.code
		named = KavaState.advance(KavaState.with_code(reader, Ghostly))
		field = match KavaState.token(named).kind {
			Name(word) => Ok(word)
			_ => Err(KavaState.fault_here(named, "expected a ghost field's name"))
		}?
		past_name = KavaState.advance({ ..named, ghost_fields: named.ghost_fields.append(field) })
		typed = if KavaState.is_punct(past_name, ":") {
			KavaReader.annotation(past_name, False)?.reader
		} else {
			past_name
		}
		valued = if KavaState.is_punct(typed, "=") {
			KavaReader.expression(KavaState.advance(typed), AtStatementEnd)?
		} else {
			typed
		}
		ended = KavaReader.statement_end(valued)?
		KavaReader.ghost_deleted(KavaState.with_code(ended, code), keyword)
	}

	## `type Name = <type>;`, an alias, which KavaTypingAliases scanned and
	## resolved before any statement was read: deleted whole in both modes.
	## It stands at the top level alone.
	type_alias : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	type_alias = |reader| {
		name = KavaState.one_line(reader, { first: reader.at + 1, past: reader.at + 2 })
		if reader.code != Ordinary or !reader.alias_starts.contains(reader.at) {
			return Err(
				KavaState.fault_here(
					reader,
					"type: an alias stands at the top level: move `type ${name}` out of its block",
				),
			)
		}
		read = KavaTypes.shape_at(reader.tokens, reader.at + 3)?
		past = read.next + 1
		cut = KavaState.deleted_in_both(reader, { first: reader.at, past })
		Ok({ ..cut, at: past })
	}

	## Whether the `size` here starts a size generator, `size name(`.
	is_size_start : KavaState.State -> Bool
	is_size_start = |reader| {
		is_named = match KavaState.next_token(reader).kind {
			Name(word) => !KavaReader.is_keyword(word)
			_ => False
		}
		is_named and KavaState.token_at(reader, reader.at + 2).kind == Punct("(")
	}

	## `size name(n) { ... }`, the generator of `name`'s arguments at size
	## `n`, which the cost runner measures `name`'s claim with: an array of
	## them, `return [xs]`. Strip mode deletes it whole; a checked build
	## writes it as the function `$kava_size_name`, which nothing calls but
	## counted mode's measurement.
	size_generator : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	size_generator = |reader| {
		keyword = KavaState.token(reader)
		named = KavaState.next_token(reader)
		name = KavaState.one_line(reader, { first: reader.at + 1, past: reader.at + 2 })
		if reader.code != Ordinary or !reader.frames.is_empty() {
			return Err(KavaState.fault_here(reader, "a `size` generator stands at the top level"))
		}
		if reader.sizes.contains(name) {
			return Err(KavaState.fault_here(reader, "a second `size` generator for `${name}`"))
		}
		kept = reader.strip_edits.len()
		renamed = {
			start: keyword.start,
			end: named.end,
			text: "function $kava_size_${name}",
		}
		at_parameters = KavaState.with_edits(
			{ ..reader, at: reader.at + 2 },
			{ strip_edits: [], checked_edits: [renamed] },
		)
		read = KavaReader.method(
			at_parameters,
			{
				contract_of: Plain,
				kind: Function,
				invariants: [],
				name: "",
				site: reader.at,
			},
		)?
		whole = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: KavaState.previous_token(read).end,
				side: SpacesAfter,
			},
		)
		Ok({
			..read,
			strip_edits: read.strip_edits.take_first(kept).append(whole),
			sizes: read.sizes.append(name),
		})
	}
	# ---- expects ---------------------------------------------------------------

	## Why a program may not use `expect` as a name: it is kava's.
	expect_named : Str
	expect_named = Str.concat(
		"`expect` is kava's: it states an example at the top level (`expect e;`), ",
		"so a name can't be `expect`: rename it",
	)

	## Whether the token after `expect` starts the expression it states, as
	## opposed to `expect` used as a name (`expect = 1`, `expect.x`).
	is_expect_start : Lexer.TokenKind -> Bool
	is_expect_start = |kind| match kind {
		Name(word) => !["in", "of", "instanceof"].contains(word)
		Number(_) => True
		Text(_) => True
		TemplateWhole(_) => True
		TemplateHead(_) => True
		Punct("!") => True
		Punct("~") => True
		Punct("(") => True
		Punct("[") => True
		Punct("-") => True
		_ => False
	}

	## The refusal of an `expect` that isn't a statement of the top level:
	## one inside a function, a loop or a block, `expect { ... }`, or
	## `expect` used as a name.
	expect_misplaced : KavaState.State -> Lexer.Fault
	expect_misplaced = |reader| {
		next = KavaState.next_token(reader).kind
		if next == Punct("{") {
			KavaState.fault_here(
				reader,
				Str.concat(
					"`expect { ... }` blocks aren't supported: write `expect e;`, ",
					"one boolean expression, at the program's top level",
				),
			)
		} else if KavaReader.is_expect_start(next) {
			KavaState.fault_here(
				reader,
				Str.concat(
					"`expect` stands at the program's top level alone: ",
					"move it out of its function or block",
				),
			)
		} else {
			KavaState.fault_here(reader, KavaReader.expect_named)
		}
	}

	## `expect e;` at the top level: the passes read `e;` in its place, as
	## ordinary code of the top level (KavaOwnership.found_in), and strip,
	## checked and counted modes erase it whole. An expression that starts
	## with `(`, `[` or `-` follows a `;`, so the statement before can't run
	## on into it once `expect` is blanked out, and the expect ends with its
	## own `;` (`joined_line`).
	expect_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	expect_statement = |reader| {
		next = KavaState.next_token(reader).kind
		if next == Punct("{") or !KavaReader.is_expect_start(next) {
			return Err(KavaReader.expect_misplaced(reader))
		}
		follows_semicolon = reader.at == 0 or KavaState.previous_token(reader).kind == Punct(";")
		is_joining = next == Punct("(") or next == Punct("[") or next == Punct("-")
		if is_joining and !follows_semicolon {
			first = KavaState.spelling(reader, reader.at + 1)
			why = "an `expect` whose expression starts with ${first} follows a `;`"
			return Err(KavaState.fault_here(reader, "${why}: end the statement before it with `;`"))
		}
		# The keyword's place and token, taken before the reader is handed on.
		keyword = reader.at
		word = KavaState.token(reader)
		read = KavaReader.expression(KavaState.advance(reader), AtStatementEnd)?
		# Every expect ends with its own `;`, so none ends where JavaScript
		# would insert one, and none runs on into the line after it.
		missing = "an `expect` ends with `;`"
		match KavaReader.joined_line(read, keyword + 1) {
			Ok(at) => {
				first = KavaState.spelling(read, at)
				joins = "reads as part of the `expect` above it"
				why = "${missing}: the line starting with ${first} ${joins}"
				return Err(KavaState.fault_here({ ..read, at }, why))
			}
			Err(NotFound) => {}
		}
		if !KavaState.is_punct(read, ";") {
			found = KavaState.spelling(read, read.at)
			return Err(KavaState.fault_here(read, "${missing}, not ${found}"))
		}
		ended = KavaState.advance(read)
		# The expect's span, read once here (KavaState.ExpectSpan).
		semicolon = KavaState.token(read)
		span = {
			start: word.start,
			end: semicolon.end,
			first: { line: word.line, column: word.column },
			# A `;` is one column wide.
			past: { line: semicolon.line, column: semicolon.column + 1 },
		}
		expected = { keyword, past: ended.at, span }
		Ok({ ..ended, expects: ended.expects.append(expected) })
	}

	## The first token from `first` to the reader's place that starts a line
	## outside every bracket with `(`, `[`, `+`, `-` or a template: JavaScript
	## joins such a line to the one before, so an `expect` whose `;` is
	## missing swallows it.
	joined_line : KavaState.State, U64 -> Try(U64, [NotFound])
	joined_line = |reader, first| {
		var $depth = 0
		var $at = first
		while $at < reader.at {
			token = KavaState.token_at(reader, $at)
			is_joining = match token.kind {
				Punct("(") | Punct("[") | Punct("+") | Punct("-") => True
				TemplateWhole(_) | TemplateHead(_) => True
				_ => False
			}
			if $at > first and $depth == 0 and token.before == NewLine and is_joining {
				return Ok($at)
			}
			$depth = match token.kind {
				Punct("(") | Punct("[") | Punct("{") => $depth + 1
				Punct(")") | Punct("]") | Punct("}") => $depth - 1
				_ => $depth
			}
			$at = $at + 1
		}
		Err(NotFound)
	}

	## Every `expect` read as a top-level `expect e;`: any other is a name,
	## refused (one after `.`, a property's, is JavaScript's own).
	expect_kept_apart : KavaState.State -> Try({}, Lexer.Fault)
	expect_kept_apart = |reader| {
		stated = Set.from_list(reader.expects.map(|expected| expected.keyword))
		var $at = 0
		count = reader.tokens.len()
		while $at < count {
			if KavaState.token_at(reader, $at).kind == Name("expect") and !stated.contains($at) {
				before = if $at == 0 {
					Punct(";")
				} else {
					KavaState.token_at(reader, $at - 1).kind
				}
				if before != Punct(".") and before != Punct("?.") {
					return Err(KavaState.fault_here({ ..reader, at: $at }, KavaReader.expect_named))
				}
			}
			$at = $at + 1
		}
		Ok({})
	}
}
