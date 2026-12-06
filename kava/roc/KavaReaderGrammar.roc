## This module is the reader's recursive descent (KavaReader.roc's header has
## the grammar): every statement, declaration, pattern, expression,
## function, clause, loop, class, ghost and `size` generator, each read by
## the others. Roc refuses an import cycle, so they stay one module; what
## each reads without reading another is in the KavaReader* modules it
## imports.
import js.Lexer
import Edits
import KavaChecks
import KavaCostSize
import KavaReaderAnnotations
import KavaReaderClaims
import KavaReaderExpects
import KavaReaderFunctions
import KavaReaderHolds
import KavaReaderSyntax
import KavaReaderUses
import KavaState
import KavaTokens
import KavaTypes
import KavaTypingAliases

KavaReaderGrammar :: [].{
	# ---- statements ------------------------------------------------------------

	statements : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	statements = |reader| {
		var $reader = reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = KavaReaderGrammar.statement($reader)?
		}
		Ok($reader)
	}

	block : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	block = |reader| {
		opened = KavaState.expect_punct(reader, "{")?
		inside = KavaReaderGrammar.statements(opened)?
		KavaState.expect_punct(inside, "}")
	}

	statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	statement = |reader| {
		current = KavaState.token(reader)
		on_line = KavaState.is_next_on_line(reader)
		next_kind = KavaState.next_token(reader).kind
		match current.kind {
			Punct("{") => KavaReaderGrammar.block(reader)
			Punct(";") => Ok(KavaState.advance(reader))
			Name("let") => KavaReaderGrammar.declaration_statement(reader, Let)
			Name("const") => KavaReaderGrammar.declaration_statement(reader, Const)
			Name("own") if on_line and (next_kind == Name("let") or next_kind == Name("const")) => {
				KavaReaderGrammar.owned_declaration(reader)
			}
			Name("function") => KavaReaderGrammar.function_rest(KavaState.advance(reader))
			Name("class") => KavaReaderGrammar.class_rest(KavaState.advance(reader))
			Name("if") => {
				tested = KavaReaderGrammar.skip_parentheses(KavaState.advance(reader))?
				yes = KavaReaderGrammar.statement(tested)?
				if KavaState.is_word(yes, "else") {
					KavaReaderGrammar.statement(KavaState.advance(yes))
				} else {
					Ok(yes)
				}
			}
			# Each loop's start is read before its head is, so nothing keeps
			# the reader given alive while the head grows its lists
			# (QUADRATIC.md, entry 12).
			Name("while") => {
				at = reader.at
				tested = KavaReaderGrammar.skip_parentheses(KavaState.advance(reader))?
				KavaReaderGrammar.loop_rest(tested, at)
			}
			Name("for") => {
				at = reader.at
				headed = KavaReaderGrammar.read_for_head(KavaState.advance(reader))?
				KavaReaderGrammar.loop_rest(headed, at)
			}
			Name("do") => KavaReaderGrammar.do_while(reader)
			Name("return") => KavaReaderGrammar.return_statement(reader)
			Name("try") => KavaReaderGrammar.try_statement(reader)
			Name("switch") => KavaReaderGrammar.switch_statement(reader)
			Name("throw") => {
				thrown = KavaReaderGrammar.expression(KavaState.advance(reader), AtStatementEnd)?
				KavaReaderSyntax.statement_end(thrown)
			}
			Name("break") => KavaReaderGrammar.jump(reader)
			Name("continue") => KavaReaderGrammar.jump(reader)
			Name("ghost") if on_line and KavaReaderGrammar.is_ghost_start(next_kind) => {
				KavaReaderGrammar.ghost_statement(reader)
			}
			Name("size") if on_line and KavaReaderGrammar.is_size_start(reader) => {
				KavaReaderGrammar.size_generator(reader)
			}
			Name("expect") => Err(KavaReaderExpects.expect_misplaced(reader))
			Name("type") if KavaTypingAliases.is_alias_start(reader.tokens, reader.at) => {
				KavaReaderGrammar.type_alias(reader)
			}
			Name("requires") if on_line and KavaReaderSyntax.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`requires` goes between a function's parameters and its body",
					),
				)
			}
			Name("ensures") if on_line and KavaReaderSyntax.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`ensures` goes between a function's parameters and its body",
					),
				)
			}
			Name("invariant") if on_line and KavaReaderSyntax.is_clause_start(next_kind) => {
				Err(
					KavaState.fault_here(
						reader,
						"`invariant` goes after a loop's head, or among a class's members",
					),
				)
			}
			Name("cost") if KavaReaderClaims.is_cost_start(reader) => {
				Err(
					KavaState.fault_here(
						reader,
						"`cost` goes after a function's parameters or a loop's head",
					),
				)
			}
			Name(word) if next_kind == Punct(":") and !KavaReaderSyntax.is_keyword(word) => {
				KavaReaderGrammar.statement(KavaState.advance(KavaState.advance(reader)))
			}
			_ => {
				done = KavaReaderGrammar.expression(reader, AtStatementEnd)?
				KavaReaderSyntax.statement_end(done)
			}
		}
	}

	skip_parentheses : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	skip_parentheses = |reader| {
		opened = KavaState.expect_punct(reader, "(")?
		inside = KavaReaderGrammar.expression(opened, AtClose)?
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
		KavaReaderSyntax.statement_end(labelled)
	}

	try_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	try_statement = |reader| {
		tried = KavaReaderGrammar.block(KavaState.advance(reader))?
		caught = if KavaState.is_word(tried, "catch") {
			past = KavaState.advance(tried)
			bound = if KavaState.is_punct(past, "(") {
				named = KavaReaderGrammar.binding(KavaState.advance(past))?
				KavaState.expect_punct(named, ")")?
			} else {
				past
			}
			KavaReaderGrammar.block(bound)?
		} else {
			tried
		}
		if KavaState.is_word(caught, "finally") {
			KavaReaderGrammar.block(KavaState.advance(caught))
		} else {
			Ok(caught)
		}
	}

	switch_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	switch_statement = |reader| {
		tested = KavaReaderGrammar.skip_parentheses(KavaState.advance(reader))?
		var $reader = KavaState.expect_punct(tested, "{")?
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = if KavaState.is_word($reader, "case") {
				labelled = KavaReaderGrammar.expression(KavaState.advance($reader), AtColon)?
				KavaState.expect_punct(labelled, ":")?
			} else if KavaState.is_word(
				$reader,
				"default",
			) and KavaState.next_token($reader).kind == Punct(":") {
				KavaState.advance(KavaState.advance($reader))
			} else {
				KavaReaderGrammar.statement($reader)?
			}
		}
		KavaState.expect_punct($reader, "}")
	}

	## A `let` or `const` statement; a checked build checks each typed name
	## after it.
	declaration_statement : KavaState.State, [Let, Const] -> Try(KavaState.State, Lexer.Fault)
	declaration_statement = |reader, kind| {
		declared = KavaReaderGrammar.declaration(reader, kind)?
		ended = KavaReaderSyntax.statement_end(declared.reader)?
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
			inserted = match KavaReaderSyntax.ended_at(ended) {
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
			Name(word) => !KavaReaderSyntax.is_keyword(word)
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
		KavaReaderGrammar.declaration_statement(KavaState.advance(marked), Let)
	}

	declaration : KavaState.State,
	[Let, Const] -> Try(
		KavaReaderSyntax.Parsed(List(KavaReaderAnnotations.Declared)),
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
			bound = KavaReaderGrammar.binding($reader)?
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
				typed = KavaReaderAnnotations.annotation($reader, name != Patterned)?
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
				$reader = KavaReaderGrammar.expression(KavaState.advance($reader), AtDeclaratorEnd)?
			}
			if KavaState.is_punct($reader, ",") {
				$reader = KavaState.advance($reader)
			} else {
				$more = False
			}
		}
		Ok({ reader: $reader, parsed: $typed })
	}

	# ---- bindings --------------------------------------------------------------

	## A name or a pattern that binds names, each a `Bound` use.
	binding : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	binding = |reader| match KavaState.token(reader).kind {
		Name(word) if !KavaReaderSyntax.is_keyword(word) => Ok(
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
		Punct("[") => KavaReaderGrammar.array_pattern(KavaState.advance(reader))
		Punct("{") => KavaReaderGrammar.object_pattern(KavaState.advance(reader))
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
				$reader = KavaReaderGrammar.skip_default(KavaReaderGrammar.binding(spread)?)?
				$reader = KavaReaderSyntax.skip_comma($reader, "]")?
			}
		}
		KavaState.expect_punct($reader, "]")
	}

	object_pattern : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	object_pattern = |reader| {
		var $reader = reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			$reader = if KavaState.is_punct($reader, "...") {
				KavaReaderGrammar.binding(KavaState.advance($reader))?
			} else if KavaState.next_token($reader).kind == Punct(":") {
				KavaReaderGrammar.binding(KavaState.advance(KavaState.advance($reader)))?
			} else if KavaState.is_punct($reader, "[") {
				keyed = KavaReaderGrammar.skip_brackets($reader)?
				KavaReaderGrammar.binding(KavaState.expect_punct(keyed, ":")?)?
			} else {
				KavaReaderGrammar.binding($reader)?
			}
			$reader = KavaReaderGrammar.skip_default($reader)?
			$reader = KavaReaderSyntax.skip_comma($reader, "}")?
		}
		KavaState.expect_punct($reader, "}")
	}

	## Past a binding's default, `= e`, when it has one.
	skip_default : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	skip_default = |reader|
		if KavaState.is_punct(reader, "=") {
			KavaReaderGrammar.expression(KavaState.advance(reader), AtElementEnd)
		} else {
			Ok(reader)
		}

	# ---- expressions -----------------------------------------------------------

	## Past an expression, as far as `stop` says it goes.
	expression : KavaState.State, KavaReaderSyntax.Stop -> Try(KavaState.State, Lexer.Fault)
	expression = |reader, stop| {
		var $reader = reader
		var $first = reader.at
		while !KavaReaderSyntax.is_stopped($reader, { stop: stop, first: $first }) {
			$reader = KavaReaderGrammar.term($reader, stop)?
		}
		Ok($reader)
	}

	## Past one piece of an expression: a token, or a bracket and all it
	## holds, or a function.
	term : KavaState.State, KavaReaderSyntax.Stop -> Try(KavaState.State, Lexer.Fault)
	term = |unrecorded, stop| {
		reader = KavaReaderUses.with_site(unrecorded)
		current = KavaState.token(reader)
		next = KavaState.next_token(reader)
		# `own` or `lent` before a name, outside a call's arguments.
		is_held = KavaState.is_next_on_line(reader) and KavaReaderSyntax.is_clause_start(next.kind)
		match current.kind {
			Punct("(") => KavaReaderGrammar.parenthesis(reader, stop)
			Punct("[") => KavaReaderGrammar.skip_brackets(reader)
			Punct("{") => KavaReaderGrammar.object_literal(reader)
			TemplateHead(_) => KavaReaderGrammar.template(reader)
			Name("function") => KavaReaderGrammar.function_rest(KavaState.advance(reader))
			Name("class") => KavaReaderGrammar.class_rest(KavaState.advance(reader))
			Name(word) if next.kind == Punct("=>") and !KavaReaderSyntax.is_keyword(word) => {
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
				KavaReaderGrammar.arrow_rest(
					{ ..bound, at: site + 1 },
					{ parameters: [parameter], stop: stop, site },
				)
			}
			Name("own") if is_held and KavaState.previous_token(reader).kind == Punct("=") => {
				KavaReaderHolds.assigned_handover(reader)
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
			Name(word) if KavaReaderHolds.is_held_opener(reader, word) => {
				Err(
					KavaState.fault_here(
						reader,
						KavaReaderHolds.held_opener_fault(word, next.kind),
					),
				)
			}
			Name(word) if KavaReaderSyntax.is_keyword(word) => Ok(KavaState.advance(reader))
			Name(word) => Ok(KavaState.advance(KavaReaderUses.name_met(reader, word)))
			_ => Ok(KavaState.advance(reader))
		}
	}

	## A `(`: an arrow function's parameters, a call's arguments, or a
	## parenthesized expression.
	parenthesis : KavaState.State, KavaReaderSyntax.Stop -> Try(KavaState.State, Lexer.Fault)
	parenthesis = |reader, stop| {
		before = KavaState.previous_token(reader).kind
		is_callee = reader.at > 0 and match before {
			Name(word) => !KavaReaderSyntax.is_keyword(word) or word == "this" or word == "super"
			Punct(")") => True
			Punct("]") => True
			TemplateWhole(_) => True
			TemplateTail(_) => True
			_ => False
		}
		if KavaReaderSyntax.is_arrow(reader) {
			site = reader.at
			parameters = KavaReaderGrammar.parameter_list(reader)?
			KavaReaderGrammar.arrow_rest(
				parameters.reader,
				{
					parameters: parameters.parsed,
					stop: stop,
					site: site,
				},
			)
		} else if is_callee {
			KavaReaderGrammar.arguments(reader)
		} else {
			KavaReaderGrammar.skip_parentheses(reader)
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
			) and on_line and KavaReaderSyntax.is_clause_start(next.kind) {
				KavaReaderHolds.handover($reader)?
			} else if KavaState.is_word(
				$reader,
				"lent",
			) and on_line and KavaReaderSyntax.is_clause_start(next.kind) {
				KavaReaderGrammar.lending($reader)?
			} else if KavaState.is_word(
				$reader,
				"inout",
			) and on_line and KavaReaderSyntax.is_clause_start(next.kind) {
				KavaReaderHolds.lending_for_change($reader)?
			} else if KavaState.is_punct($reader, "...") {
				KavaReaderGrammar.expression(KavaReaderUses.spread_met($reader), AtElementEnd)?
			} else {
				KavaReaderGrammar.expression($reader, AtElementEnd)?
			}
			$reader = KavaReaderSyntax.skip_comma($reader, ")")?
		}
		KavaState.expect_punct($reader, ")")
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
		lent = KavaReaderGrammar.expression(KavaState.advance(reader), AtElementEnd)?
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
				KavaReaderGrammar.expression(KavaReaderUses.spread_met($reader), AtElementEnd)?
			} else {
				KavaReaderSyntax.skip_comma(
					KavaReaderGrammar.expression($reader, AtElementEnd)?,
					"]",
				)?
			}
		}
		closed = KavaState.expect_punct($reader, "]")?
		Ok(KavaReaderUses.without_pattern_spreads(closed, reader.at))
	}

	template : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	template = |reader| {
		var $reader = KavaState.advance(reader)
		var $open = True
		while $open {
			$reader = KavaReaderGrammar.expression($reader, AtClose)?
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
				KavaReaderGrammar.expression(KavaReaderUses.spread_met($reader), AtElementEnd)?
			} else if after == Punct(":") {
				KavaReaderGrammar.expression(
					KavaState.advance(KavaState.advance($reader)),
					AtElementEnd,
				)?
			} else if after == Punct("(") {
				KavaReaderGrammar.method(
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
				keyed = KavaReaderGrammar.skip_brackets($reader)?
				if KavaState.is_punct(keyed, "(") {
					KavaReaderGrammar.method(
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
					KavaReaderGrammar.expression(KavaState.expect_punct(keyed, ":")?, AtElementEnd)?
				}
			} else {
				match current.kind {
					Name(word) => KavaReaderGrammar.skip_default(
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
			$reader = KavaReaderSyntax.skip_comma($reader, "}")?
		}
		closed = KavaState.expect_punct($reader, "}")?
		Ok(KavaReaderUses.without_pattern_spreads(closed, reader.at))
	}

	# ---- functions -------------------------------------------------------------

	## A function after its `function` keyword: an optional name, then the
	## rest as every function has it.
	function_rest : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	function_rest = |reader| {
		name = match KavaState.token(reader).kind {
			Name(word) if !KavaReaderSyntax.is_keyword(word) => word
			_ => ""
		}
		named = match KavaState.token(reader).kind {
			Name(word) if !KavaReaderSyntax.is_keyword(word) => KavaState.advance(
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
		KavaReaderGrammar.method(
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

	## A function from its parameters' `(` to its body's `}`.
	method : KavaState.State, KavaReaderFunctions.Placing -> Try(KavaState.State, Lexer.Fault)
	method = |reader, placing| {
		bound = KavaReaderFunctions.bound_to(reader, placing)
		parameters = KavaReaderGrammar.parameter_list(reader)?
		held = KavaReaderFunctions.with_holds(
			parameters.reader,
			{ site: placing.site, parameters: parameters.parsed },
		)
		result = KavaReaderAnnotations.result_type(held)?
		KavaReaderAnnotations.result_said(
			result.reader,
			{
				site: placing.site,
				name: placing.name,
				parameters: parameters.parsed,
				result: result.parsed,
				is_constructor: placing.contract_of == Constructor,
			},
		)?
		clauses = KavaReaderGrammar.function_clauses(
			KavaReaderAnnotations.with_signature(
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
		contract = KavaReaderFunctions.contract_of(clauses.parsed, signature)
		contracted = KavaReaderFunctions.with_contracted(
			clauses.reader,
			{
				site: placing.site,
				name: placing.name,
				parameters: parameters.parsed,
				clauses: clauses.parsed.proved,
			},
		)
		KavaReaderGrammar.function_body(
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
		stop : KavaReaderSyntax.Stop,
		site : U64,
	} -> Try(KavaState.State, Lexer.Fault)
	arrow_rest = |unheld, arrow_head| {
		stop = arrow_head.stop
		reader = KavaReaderFunctions.with_holds(
			unheld,
			{ site: arrow_head.site, parameters: arrow_head.parameters },
		)
		result = KavaReaderAnnotations.result_type(reader)?
		KavaReaderAnnotations.result_said(
			result.reader,
			{
				site: arrow_head.site,
				name: "",
				parameters: arrow_head.parameters,
				result: result.parsed,
				is_constructor: False,
			},
		)?
		clauses = KavaReaderGrammar.function_clauses(
			KavaReaderAnnotations.with_signature(
				result.reader,
				{
					site: arrow_head.site,
					parameters: arrow_head.parameters,
					result: result.parsed,
				},
			),
		)?
		signature = { parameters: arrow_head.parameters, result: result.parsed, invariants: [] }
		contract = KavaReaderFunctions.contract_of(clauses.parsed, signature)
		contracted = KavaReaderFunctions.with_contracted(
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
			KavaReaderGrammar.function_body(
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
			body = KavaReaderGrammar.expression(framed, stop)?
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
				bodies_typed: body.bodies_typed.append(
					KavaReaderAnnotations.typed_body(stretch, contract),
				),
				cost_claims: List.concat(body.cost_claims, unframed),
			}
			entry = KavaChecks.entry_checks(closed.file, contract)
			exits = KavaChecks.exit_checks(closed.file, contract)
			if entry == "" and exits == "" {
				Ok(closed)
			} else {
				KavaReaderFunctions.result_kept_apart(closed, stretch)?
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

	## A function's parameters, from their `(`, each with its type and
	## whether it is handed over, lent or lent for change.
	parameter_list : KavaState.State -> Try(
		KavaReaderSyntax.Parsed(List(KavaChecks.Parameter)),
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
			is_binding = KavaReaderSyntax.is_clause_start(held_kind) or is_pattern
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
			$reader = KavaReaderGrammar.binding($reader)?
			shape = if KavaState.is_punct($reader, ":") {
				typed = KavaReaderAnnotations.annotation($reader, name != Patterned)?
				$reader = typed.reader
				Typed(typed.parsed.shape, typed.parsed.text)
			} else {
				Untyped
			}
			$reader = KavaReaderGrammar.skip_default($reader)?
			$reader = KavaReaderSyntax.skip_comma($reader, ")")?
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

	## A function's contract: its `requires`, `ensures` and `cost` clauses,
	## each deleted from both modes' text.
	function_clauses : KavaState.State -> Try(
		KavaReaderSyntax.Parsed(KavaReaderFunctions.Clauses),
		Lexer.Fault,
	)
	function_clauses = |reader| {
		var $reader = reader
		var $clauses = { required: [], ensured: [], olds: [], claims: [], proved: [] }
		while KavaReaderSyntax.is_clause_word(KavaState.token($reader).kind) {
			if KavaState.is_word($reader, "cost") {
				if !$clauses.claims.is_empty() {
					return Err(KavaState.fault_here($reader, "a function takes one `cost` clause"))
				}
				read = KavaReaderGrammar.cost_clause($reader)?
				$reader = read.reader
				$clauses = { ..$clauses, claims: $clauses.claims.append(read.parsed) }
			} else {
				is_ensures = KavaState.is_word($reader, "ensures")
				keyword_at = $reader.at
				read = KavaReaderGrammar.clause($reader, AtClauseEnd)?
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
	KavaReaderSyntax.Stop -> Try(
		KavaReaderSyntax.Parsed({ clause : KavaChecks.Clause, olds : List(KavaChecks.Old) }),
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
		read = KavaReaderGrammar.expression(
			KavaState.with_code(KavaState.advance(reader), Clausal),
			stop,
		)?
		if read.at == first {
			return Err(empty)
		}
		olds = KavaReaderFunctions.olds_in(read, { first: first, past: read.at })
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

	## `cost constant`, `cost logarithmic(e)`, `cost linear(e)`, `cost
	## linearithmic(e)` or `cost quadratic(e)`, read and
	## carried, and its claim given for the static check (KavaCostCheck) and
	## counted mode (KavaCost): strip mode deletes it, and a checked build
	## keeps it as a comment. The size `e` is one expression, read at the
	## function's entry; several sizes are a sum, `linear(xs.length +
	## ys.length)`. A drafted class is read the same and refused.
	cost_clause : KavaState.State -> Try(KavaReaderSyntax.Parsed(KavaState.Claim), Lexer.Fault)
	cost_clause = |reader| {
		class_at = reader.at + 1
		at_class = { ..reader, at: class_at }
		word = match KavaState.token(at_class).kind {
			Name(named) => named
			_ => {
				return Err(
					KavaState.fault_here(
						at_class,
						KavaReaderClaims.classes_named("`cost` takes a class"),
					),
				)
			}
		}
		if word == "O" {
			return Err(KavaReaderGrammar.old_cost_port(reader))
		}
		named = match KavaReaderClaims.class_named(word) {
			Ok(class) => class
			Err(NoClass) => {
				return Err(
					KavaState.fault_here(
						at_class,
						KavaReaderClaims.classes_named("`${word}` is no claim's class"),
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
				sized = KavaReaderGrammar.claim_size(after_class, word)?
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
			Over({ class, .. }) => KavaReaderClaims.is_drafted(class)
			Constant => False
		}
		cost_token = KavaState.token(reader)
		claim = {
			over: over,
			token: reader.at,
			line: cost_token.line,
			column: cost_token.column,
		}
		carried = KavaReaderClaims.carry(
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

	## A class's size, `(e)`, from its `(`, read as a clause's code is, and
	## its code on one line.
	claim_size : KavaState.State, Str -> Try(KavaReaderSyntax.Parsed(Str), Lexer.Fault)
	claim_size = |reader, word| {
		takes = "`${word}` takes its size: `cost ${word}(xs.length)`"
		if !KavaState.is_punct(reader, "(") {
			return Err(KavaState.fault_here(reader, takes))
		}
		first = reader.at + 1
		code = reader.code
		read = KavaReaderGrammar.expression(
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
			return port(KavaReaderClaims.enforced_spellings)
		}
		past_claim = KavaState.past_closing(reader, reader.at + 2)
		claim = KavaState.one_line(reader, { first: reader.at + 3, past: past_claim - 1 })
		size = KavaReaderGrammar.old_size(reader, past_claim)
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
			port(KavaReaderClaims.enforced_spellings)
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
			match KavaReaderGrammar.expression({ ..reader, at: first, code: Clausal }, AtWhereEnd) {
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

	## A function's body, from its `{`, then its checks: those at its entry
	## after the `{`, and those at its ways out at each `return` and before
	## the `}`.
	function_body : KavaState.State,
	KavaReaderFunctions.Costing -> Try(
		KavaState.State,
		Lexer.Fault,
	)
	function_body = |reader, costing| {
		contract = costing.contract
		opened = KavaState.expect_punct({ ..reader, frames: reader.frames.append([]) }, "{")?
		open = KavaState.previous_token(opened).end
		first = opened.at
		inside = KavaReaderGrammar.statements(opened)?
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
			bodies_typed: closed.bodies_typed.append(
				KavaReaderAnnotations.typed_body(stretch, contract),
			),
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
				KavaReaderFunctions.result_kept_apart(framed, stretch)?
			}
			Ok(KavaState.with_edits(framed, { strip_edits: [], checked_edits: entered }))
		} else {
			KavaReaderFunctions.result_kept_apart(framed, stretch)?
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
			KavaReaderGrammar.expression(past, AtStatementEnd)?
		}
		ended = KavaReaderSyntax.statement_end(valued)?
		site = {
			keyword_start: keyword.start,
			keyword_end: keyword.end,
			returned: if is_bare {
				Bare
			} else {
				Valued
			},
			ending: KavaReaderSyntax.ended_at(ended),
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
			KavaReaderGrammar.declaration(opened, Let)?.reader
		} else if KavaState.is_word(opened, "const") {
			KavaReaderGrammar.declaration(opened, Const)?.reader
		} else if KavaState.is_punct(opened, ";") {
			opened
		} else {
			KavaReaderGrammar.expression(opened, AtClose)?
		}
		if KavaState.is_word(started, "of") or KavaState.is_word(started, "in") {
			KavaState.expect_punct(
				KavaReaderGrammar.expression(KavaState.advance(started), AtClose)?,
				")",
			)
		} else if KavaState.is_punct(started, ")") {
			Ok(KavaState.advance(started))
		} else {
			tested_from = KavaState.expect_punct(started, ";")?
			tested = KavaReaderGrammar.expression(tested_from, AtClose)?
			updated_from = KavaState.expect_punct(tested, ";")?
			updated = KavaReaderGrammar.expression(updated_from, AtClose)?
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
			) and on_line and KavaReaderSyntax.is_clause_start(next_kind) {
				read = KavaReaderGrammar.clause($reader, AtClauseEnd)?
				$reader = KavaState.deleted_in_both(
					read.reader,
					{ first: $reader.at, past: read.reader.at },
				)
				$invariants = $invariants.append(read.parsed.clause)
			} else if KavaReaderClaims.is_cost_start($reader) {
				read = KavaReaderGrammar.cost_clause($reader)?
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
		looped = KavaReaderGrammar.statement($reader)?
		body = {
			line: KavaState.token_at(looped, first).line,
			first: $reader.at,
			past: looped.at,
		}
		Ok({
			..KavaReaderGrammar.with_loop_body(looped, { code: $reader.code, body: body }),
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
		body = KavaReaderGrammar.statement(KavaState.advance(reader))?
		if !KavaState.is_word(body, "while") {
			return Err(KavaState.fault_here(body, "expected `while` after a `do` loop's body"))
		}
		body_past = body.at
		tested = KavaReaderGrammar.skip_parentheses(KavaState.advance(body))?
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
		looped = KavaReaderGrammar.with_loop_body(ended, { code: code, body: do_body })
		Ok({ ..looped, loops: looped.loops.append({ first: at, past: past }) })
	}

	# ---- classes ---------------------------------------------------------------

	## A class after its `class` keyword: its name, its parent, then its
	## members, its invariants read first so each method's checks hold them.
	class_rest : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	class_rest = |reader| {
		class_name = match KavaState.token(reader).kind {
			Name(word) if !KavaReaderSyntax.is_keyword(word) => word
			_ => ""
		}
		named = match KavaState.token(reader).kind {
			Name(word) if !KavaReaderSyntax.is_keyword(word) => KavaState.advance(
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
				$reader = KavaReaderGrammar.term($reader, AtClose)?
			}
		}
		opened = KavaState.expect_punct($reader, "{")?
		invariants = KavaReaderGrammar.class_invariants(opened)?
		$reader = invariants.reader
		while !KavaState.is_punct($reader, "}") and KavaState.token($reader).kind != End {
			at = $reader.at
			skipped = invariants.parsed.find_first(|each| each.first == at)
			$reader = match skipped {
				Ok(each) => { ..$reader, at: each.past }
				Err(NotFound) => KavaReaderGrammar.member(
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
		KavaReaderSyntax.Parsed(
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
				read = KavaReaderGrammar.clause({ ..$reader, at: $at }, AtStatementEnd)?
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
			return KavaReaderGrammar.ghost_field(reader)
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
			KavaReaderGrammar.skip_brackets(key)?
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
			KavaReaderGrammar.method(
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
			KavaReaderGrammar.declared_field(named, { class_name, name_index: key.at })
		} else {
			typed = if KavaState.is_punct(named, ":") {
				KavaReaderAnnotations.annotation(named, False)?.reader
			} else {
				named
			}
			valued = if KavaState.is_punct(typed, "=") {
				KavaReaderGrammar.expression(KavaState.advance(typed), AtStatementEnd)?
			} else {
				typed
			}
			KavaReaderSyntax.statement_end(valued)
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
		typed = KavaReaderAnnotations.annotation(reader, True)?
		after_type = typed.reader
		valued = if KavaState.is_punct(after_type, "=") {
			KavaReaderGrammar.expression(KavaState.advance(after_type), AtStatementEnd)?
		} else {
			after_type
		}
		initializer = if KavaState.is_punct(after_type, "=") {
			{ first: after_type.at + 1, past: valued.at }
		} else {
			{ first: valued.at, past: valued.at }
		}
		ended = KavaReaderSyntax.statement_end(valued)?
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
			KavaReaderGrammar.declaration_statement(inside, Let)?
		} else if KavaState.is_word(inside, "const") {
			KavaReaderGrammar.declaration_statement(inside, Const)?
		} else {
			KavaReaderGrammar.statement(inside)?
		}
		named = if KavaState.is_word(inside, "let") or KavaState.is_word(inside, "const") {
			bound = KavaReaderUses.bound_names(ended, uses_before)
			{ ..ended, ghost_names: List.concat(ended.ghost_names, bound) }
		} else {
			ended
		}
		KavaReaderGrammar.ghost_deleted(KavaState.with_code(named, code), keyword)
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
			KavaReaderAnnotations.annotation(past_name, False)?.reader
		} else {
			past_name
		}
		valued = if KavaState.is_punct(typed, "=") {
			KavaReaderGrammar.expression(KavaState.advance(typed), AtStatementEnd)?
		} else {
			typed
		}
		ended = KavaReaderSyntax.statement_end(valued)?
		KavaReaderGrammar.ghost_deleted(KavaState.with_code(ended, code), keyword)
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
			Name(word) => !KavaReaderSyntax.is_keyword(word)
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
		read = KavaReaderGrammar.method(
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
}
