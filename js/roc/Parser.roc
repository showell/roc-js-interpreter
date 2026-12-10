## This module reads the JavaScript subset's tokens into a program (Ast), by
## recursive descent, one function a level of precedence.
##
## Every form outside the subset that the parser can recognize is refused
## with a message that names it ("unsupported: `this`"), at the line and
## column where it starts. A program that parses runs only constructs whose
## meaning the interpreter has.
##
## Semicolons may be left out as JavaScript inserts them: before a `}`, at
## the end, and at a line break the next token can't continue.
##
## The parser lays out each scope (`Ast.Scoping`, a function's and a `for`'s
## `names`) and refuses what would make a layout ambiguous: a name declared
## twice where JavaScript refuses it, two parameters of one name, and a
## declaration as the lone body of an `if`, a `while` or a `for`. Then
## `Resolve` places every name in those layouts.
##
## A class declaration is written as plain functions as it is parsed, so
## nothing after the parser meets a class. Parser keeps the class parts
## inside the grammar's cycle, a class's declaration and body and `super`;
## the desugaring itself, and every class refusal's text, is
## ClassDesugaring's.
import Ast
import ClassDesugaring
import Lexer
import NumberText
import ParserBasics
import Resolve
import ScopeLayout

Parser :: [].{
	program_of : Str, Ast.Library -> Try(Ast.Program, Lexer.Fault)
	program_of = |text, library| {
		unresolved = Parser.unresolved_program_of(text)?
		Ok(Resolve.program(unresolved, library))
	}

	## The program as parsed, its scopes laid out but every slot still
	## `Unresolved`: `program_of` before `Resolve.program`, which refuses
	## nothing. kava's `tree-unresolved` mode prints it.
	unresolved_program_of : Str -> Try(Ast.Program, Lexer.Fault)
	unresolved_program_of = |text| {
		tokens = Lexer.tokens_of(text)?
		var $parser = {
			tokens: tokens,
			at: 0,
			functions: 0,
			enclosing: [],
			class_names: ClassDesugaring.class_names_in(tokens)?,
			classes: [],
			receiver: NoReceiver,
		}
		var $statements = []
		while !ParserBasics.is_end($parser) {
			parsed = Parser.statement($parser)?
			$parser = parsed.parser
			$statements = $statements.append(parsed.value)
		}
		Ok({
			statements: $statements,
			scoping: Scoped(ScopeLayout.scope_names([], $statements)?),
			capture: if $parser.functions > 0 {
				Captures
			} else {
				CapturesNothing
			},
		})
	}

	# ---- statements ------------------------------------------------------------

	statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	statement = |parser| {
		if ParserBasics.is_word(parser, "class") {
			return Parser.class_declaration(parser)
		}
		ParserBasics.refuse_unsupported_word(parser)?
		current = ParserBasics.token(parser)
		match current.kind {
			Punct("{") => {
				parsed = Parser.block(parser)?
				Ok({ parser: parsed.parser, value: BlockStatement(parsed.value) })
			}
			Punct(";") => Ok({ parser: ParserBasics.advance(parser), value: Empty })
			Name("let") => Parser.declaration(parser, Let)
			Name("const") => Parser.declaration(parser, Const)
			Name("function") => {
				parsed = Parser.function_rest(
					ParserBasics.advance(parser),
					ParserBasics.where_of(current),
					Declared,
				)?
				Ok({
					parser: parsed.parser,
					value: FunctionDeclaration(Box.box(parsed.value), Unresolved),
				})
			}
			Name("if") => Parser.if_statement(parser)
			Name("while") => {
				onward = ParserBasics.expect_punct(ParserBasics.advance(parser), "(")?
				test = Parser.expression(onward)?
				closed = ParserBasics.expect_punct(test.parser, ")")?
				body = Parser.body_statement(ParserBasics.inside(closed, Looping))?
				Ok({
					parser: ParserBasics.outside(body.parser, parser),
					value: While({
						test: test.value,
						body: body.value,
						order: TestFirst,
						labels: [],
					}),
				})
			}
			Name("do") => {
				body = Parser.body_statement(
					ParserBasics.inside(ParserBasics.advance(parser), Looping),
				)?
				if !ParserBasics.is_word(body.parser, "while") {
					return Err(
						ParserBasics.fault_here(
							body.parser,
							"expected `while` after a `do` loop's body",
						),
					)
				}
				onward = ParserBasics.expect_punct(
					ParserBasics.advance(ParserBasics.outside(body.parser, parser)),
					"(",
				)?
				test = Parser.expression(onward)?
				closed = ParserBasics.expect_punct(test.parser, ")")?
				# JavaScript ends a `do ... while` at its `)`, with or without a `;`.
				ended = if ParserBasics.is_punct(closed, ";") {
					ParserBasics.advance(closed)
				} else {
					closed
				}
				Ok({
					parser: ended,
					value: While({
						test: test.value,
						body: body.value,
						order: TestAfter,
						labels: [],
					}),
				})
			}
			Name(text) if ParserBasics.token_after(parser).kind == Punct(":") and !ParserBasics.is_reserved(text) => {
				Parser.labelled_statement(parser, text)
			}
			Name("for") => Parser.loop_statement(parser)
			Name("return") => {
				onward = ParserBasics.advance(parser)
				next_token = ParserBasics.token(onward)
				if ParserBasics.is_punct(onward, ";") or ParserBasics.is_punct(
					onward,
					"}",
				) or next_token.kind == End or next_token.before == NewLine {
					ended = ParserBasics.end_of_statement(onward)?
					Ok({ parser: ended, value: Return(Undefined) })
				} else {
					parsed_expression = Parser.expression(onward)?
					ended = ParserBasics.end_of_statement(parsed_expression.parser)?
					Ok({ parser: ended, value: Return(parsed_expression.value) })
				}
			}
			Name("try") => Parser.try_statement(parser)
			Name("switch") => Parser.switch_statement(parser)
			Name("throw") => {
				onward = ParserBasics.advance(parser)
				if ParserBasics.token(onward).before == NewLine {
					Err(ParserBasics.fault_here(onward, "SyntaxError: Illegal newline after throw"))
				} else {
					parsed_expression = Parser.expression(onward)?
					ended = ParserBasics.end_of_statement(parsed_expression.parser)?
					Ok({
						parser: ended,
						value: Throw(parsed_expression.value, ParserBasics.where_of(current)),
					})
				}
			}
			Name("break") => Parser.jump(parser, Breaking)
			Name("continue") => Parser.jump(parser, Continuing)
			_ => {
				parsed_expression = Parser.expression(parser)?
				onward = ParserBasics.end_of_statement(parsed_expression.parser)?
				Ok({ parser: onward, value: Expression(parsed_expression.value) })
			}
		}
	}

	# The lone statement an `if`, a `while` or a `for` runs, which may not be a
	# declaration: its scope would be the statement alone.
	body_statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	body_statement = |parser|
		if ["let", "const", "class"].any(|word| ParserBasics.is_word(parser, word)) {
			Err(
				ParserBasics.fault_here(
					parser,
					"SyntaxError: Lexical declaration cannot appear in a single-statement context",
				),
			)
		} else if ParserBasics.is_word(parser, "function") {
			Err(
				ParserBasics.fault_here(
					parser,
					"unsupported: a function declared as the lone body of `if`, `while` or `for` (put it in a block)",
				),
			)
		} else {
			Parser.statement(parser)
		}

	if_statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	if_statement = |parser| {
		onward = ParserBasics.expect_punct(ParserBasics.advance(parser), "(")?
		test = Parser.expression(onward)?
		closed = ParserBasics.expect_punct(test.parser, ")")?
		yes = Parser.body_statement(closed)?
		if ParserBasics.is_word(yes.parser, "else") {
			no = Parser.body_statement(ParserBasics.advance(yes.parser))?
			Ok({ parser: no.parser, value: If(test.value, yes.value, no.value) })
		} else {
			Ok({ parser: yes.parser, value: If(test.value, yes.value, Empty) })
		}
	}

	# A `for` loop, of either form: `for (init; test; update)`, or
	# `for (... of ...)`, which `iteration_rest` reads.
	loop_statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	loop_statement = |parser| {
		before = parser.functions
		onward = ParserBasics.expect_punct(ParserBasics.advance(parser), "(")?
		binding_word = if ParserBasics.is_word(onward, "let") {
			Bound(Let)
		} else if ParserBasics.is_word(onward, "const") {
			Bound(Const)
		} else {
			Unbound
		}
		past_binding = ParserBasics.after_binding(ParserBasics.advance(onward))
		match binding_word {
			Bound(binding) if ParserBasics.is_word(past_binding, "of") => {
				Parser.iteration_rest(ParserBasics.advance(onward), binding)
			}
			Bound(_) if ParserBasics.is_word(past_binding, "in") => {
				Err(
					ParserBasics.fault_here(
						onward,
						"unsupported: `for ... in` (use `for ... of` over Object.keys)",
					),
				)
			}
			_ => {
				init = match binding_word {
					Bound(binding) => {
						parsed = Parser.declarators(ParserBasics.advance(onward), binding)?
						Ok({ parser: parsed.parser, value: Declare(binding, parsed.value) })
					}
					Unbound => if ParserBasics.is_punct(onward, ";") {
						Ok({ parser: onward, value: Empty })
					} else {
						parsed_expression = Parser.expression(onward)?
						Ok({
							parser: parsed_expression.parser,
							value: Expression(parsed_expression.value),
						})
					}
				}?
				past_init = ParserBasics.expect_punct(init.parser, ";")?
				test = if ParserBasics.is_punct(past_init, ";") {
					{ parser: past_init, value: Always }
				} else {
					parsed_expression = Parser.expression(past_init)?
					{ parser: parsed_expression.parser, value: Tested(parsed_expression.value) }
				}
				past_test = ParserBasics.expect_punct(test.parser, ";")?
				update = if ParserBasics.is_punct(past_test, ")") {
					{ parser: past_test, value: NoUpdate }
				} else {
					parsed_expression = Parser.expression(past_test)?
					{ parser: parsed_expression.parser, value: Updated(parsed_expression.value) }
				}
				closed = ParserBasics.expect_punct(update.parser, ")")?
				looped = Parser.body_statement(ParserBasics.inside(closed, Looping))?
				body = { ..looped, parser: ParserBasics.outside(looped.parser, closed) }
				loop = {
					labels: [],
					names: ScopeLayout.scope_names([], [init.value])?,
					init: init.value,
					test: test.value,
					update: update.value,
					body: body.value,
					capture: ParserBasics.capture_since(body.parser, before),
				}
				Ok({ parser: body.parser, value: For(loop) })
			}
		}
	}

	# A `for ... of` loop after its `let` or `const`: the pattern, the
	# iterable and the body.
	iteration_rest : ParserBasics.State,
	Ast.Binding -> Try(
		ParserBasics.Parsed(Ast.Statement),
		Lexer.Fault,
	)
	iteration_rest = |parser, binding| {
		site = ParserBasics.here(parser)
		bound = Parser.pattern(parser, Declaring)?
		names = Ast.pattern_names(bound.value)
		match ScopeLayout.repeated_name(names) {
			Ok(name) => return Err(ScopeLayout.redeclaration(site, name))
			Err(NoneRepeated) => {}
		}
		parsed_expression = Parser.assignment(ParserBasics.advance(bound.parser))?
		onward = ParserBasics.expect_punct(parsed_expression.parser, ")")?
		before = onward.functions
		looped = Parser.body_statement(ParserBasics.inside(onward, Looping))?
		body = { ..looped, parser: ParserBasics.outside(looped.parser, onward) }
		loop = {
			labels: [],
			binding: binding,
			pattern: bound.value,
			names: names,
			iterable: parsed_expression.value,
			body: body.value,
			# A closure in the pattern's defaults can capture the pass's scope
			# too; one in the iterable can't.
			capture: if bound.parser.functions > parser.functions {
				Captures
			} else {
				ParserBasics.capture_since(body.parser, before)
			},
			at: site,
		}
		Ok({ parser: body.parser, value: ForOf(loop) })
	}

	switch_statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	switch_statement = |parser| {
		before = parser.functions
		onward = ParserBasics.expect_punct(ParserBasics.advance(parser), "(")?
		discriminant = Parser.expression(onward)?
		closed = ParserBasics.expect_punct(discriminant.parser, ")")?
		var $at = ParserBasics.inside(ParserBasics.expect_punct(closed, "{")?, Switching)
		var $cases = []
		var $statements = []
		var $defaults = 0
		while !ParserBasics.is_punct($at, "}") {
			test = if ParserBasics.is_word($at, "case") {
				parsed = Parser.expression(ParserBasics.advance($at))?
				{
					parser: ParserBasics.expect_punct(parsed.parser, ":")?,
					value: Matches(parsed.value),
				}
			} else if ParserBasics.is_word($at, "default") {
				if $defaults > 0 {
					return Err(
						ParserBasics.fault_here(
							$at,
							"SyntaxError: More than one default clause in switch statement",
						),
					)
				}
				$defaults = $defaults + 1
				{
					parser: ParserBasics.expect_punct(ParserBasics.advance($at), ":")?,
					value: Otherwise,
				}
			} else {
				return Err(
					ParserBasics.fault_here(
						$at,
						"expected `case`, `default` or `}` in a `switch`, found ${ParserBasics.token_text(ParserBasics.token($at).kind)}",
					),
				)
			}
			var $body = []
			var $p = test.parser
			while !ParserBasics.is_punct($p, "}") and !ParserBasics.is_word(
				$p,
				"case",
			) and !ParserBasics.is_word($p, "default") {
				if ParserBasics.is_end($p) {
					return Err(
						ParserBasics.fault_here($p, "a `switch` that never ends (expected `}`)"),
					)
				}
				parsed = Parser.statement($p)?
				$body = $body.append(parsed.value)
				$p = parsed.parser
			}
			$cases = $cases.append({ test: test.value, statements: $body })
			$statements = List.concat($statements, $body)
			$at = $p
		}
		Ok({
			parser: ParserBasics.outside(ParserBasics.advance($at), parser),
			value: Switch({
				discriminant: discriminant.value,
				cases: $cases,
				scoping: ScopeLayout.scoping_of($statements)?,
				capture: ParserBasics.capture_since($at, before),
			}),
		})
	}

	try_statement : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	try_statement = |parser| {
		tried = Parser.block(ParserBasics.advance(parser))?
		handler = if ParserBasics.is_word(tried.parser, "catch") {
			Parser.catch_clause(tried.parser)?
		} else {
			{ parser: tried.parser, value: Uncaught }
		}
		finalizer = if ParserBasics.is_word(handler.parser, "finally") {
			final_block = Parser.block(ParserBasics.advance(handler.parser))?
			{ parser: final_block.parser, value: Finally(final_block.value) }
		} else {
			{ parser: handler.parser, value: NoFinally }
		}
		match (handler.value, finalizer.value) {
			(Uncaught, NoFinally) => Err(
				ParserBasics.fault_here(
					finalizer.parser,
					"SyntaxError: Missing catch or finally after try",
				),
			)
			_ => Ok({
				parser: finalizer.parser,
				value: Try({
					block: tried.value,
					handler: handler.value,
					finalizer: finalizer.value,
				}),
			})
		}
	}

	# A `catch` and its block, the name or pattern it binds in parentheses, or
	# none.
	catch_clause : ParserBasics.State -> Try(
		ParserBasics.Parsed([Caught(Ast.CatchClause), Uncaught]),
		Lexer.Fault,
	)
	catch_clause = |parser| {
		site = ParserBasics.here(parser)
		before = parser.functions
		onward = ParserBasics.advance(parser)
		if ParserBasics.is_punct(onward, "(") {
			bound = Parser.pattern(ParserBasics.advance(onward), Declaring)?
			closed = ParserBasics.expect_punct(bound.parser, ")")?
			names = Ast.pattern_names(bound.value)
			match ScopeLayout.repeated_name(names) {
				Ok(name) => return Err(ScopeLayout.redeclaration(site, name))
				Err(NoneRepeated) => {}
			}
			body = Parser.block(closed)?
			match body.value.scoping {
				Scoped(declared) => {
					for name in names {
						if declared.contains(name) {
							return Err(ScopeLayout.redeclaration(site, name))
						}
					}
				}
				Unscoped => {}
			}
			Ok({
				parser: body.parser,
				value: Caught({
					parameter: Bound(bound.value),
					names: names,
					body: body.value,
					capture: ParserBasics.capture_since(body.parser, before),
					at: site,
				}),
			})
		} else {
			body = Parser.block(onward)?
			Ok({
				parser: body.parser,
				value: Caught({
					parameter: Unbound,
					names: [],
					body: body.value,
					capture: body.value.capture,
					at: site,
				}),
			})
		}
	}

	# A statement with a label: a loop holds the label itself, and any other
	# statement is `Labelled`.
	labelled_statement : ParserBasics.State,
	Str -> Try(
		ParserBasics.Parsed(Ast.Statement),
		Lexer.Fault,
	)
	labelled_statement = |parser, name| {
		if parser.enclosing.contains(LoopLabel(name)) or parser.enclosing.contains(BlockLabel(name)) {
			return Err(
				ParserBasics.fault_here(
					parser,
					"SyntaxError: Label '${name}' has already been declared",
				),
			)
		}
		after_colon = ParserBasics.advance(ParserBasics.advance(parser))
		enclosure = if ParserBasics.is_loop_start(after_colon) {
			LoopLabel(name)
		} else {
			BlockLabel(name)
		}
		number = ParserBasics.label_names(parser.enclosing).len()
		body = Parser.body_statement(ParserBasics.inside(after_colon, enclosure))?
		labelled = match body.value {
			While(loop) => While({ ..loop, labels: loop.labels.append(number) })
			For(loop) => For({ ..loop, labels: loop.labels.append(number) })
			ForOf(loop) => ForOf({ ..loop, labels: loop.labels.append(number) })
			other => Labelled(number, other)
		}
		Ok({ parser: ParserBasics.outside(body.parser, parser), value: labelled })
	}

	Jump : [Breaking, Continuing]

	# A `break` or a `continue`, and the label it names, held to what
	# encloses it as JavaScript holds it.
	jump : ParserBasics.State, Parser.Jump -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	jump = |parser, jumping| {
		onward = ParserBasics.advance(parser)
		name_found = ParserBasics.token(onward)
		{ label, after } = match name_found.kind {
			Name(text) if name_found.before == SameLine and !ParserBasics.is_reserved(text) => {
				label: Named(text),
				after: ParserBasics.advance(onward),
			}
			_ => { label: Unlabelled, after: onward }
		}
		enclosing = parser.enclosing
		refusal = match (jumping, label) {
			(Breaking, Unlabelled) if !enclosing.contains(Looping) and !enclosing.contains(Switching) => Refused("SyntaxError: Illegal break statement")
			(Continuing, Unlabelled) if !enclosing.contains(Looping) => Refused("SyntaxError: Illegal continue statement: no surrounding iteration statement")
			(Continuing, Named(name)) if enclosing.contains(BlockLabel(name)) => Refused("SyntaxError: Illegal continue statement: '${name}' does not denote an iteration statement")
			(_, Named(name)) if !enclosing.contains(LoopLabel(name)) and !enclosing.contains(BlockLabel(name)) => Refused("SyntaxError: Undefined label '${name}'")
			_ => Allowed
		}
		match refusal {
			Refused(why) => Err(ParserBasics.fault_here(parser, why))
			Allowed => {
				ended = ParserBasics.end_of_statement(after)?
				numbered = match label {
					Unlabelled => Unlabelled
					Named(name) => Named(ParserBasics.label_number(enclosing, name))
				}
				jumped = match jumping {
					Breaking => Break(numbered)
					Continuing => Continue(numbered)
				}
				Ok({ parser: ended, value: jumped })
			}
		}
	}

	block : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Block), Lexer.Fault)
	block = |parser| {
		before = parser.functions
		var $onward = ParserBasics.expect_punct(parser, "{")?
		var $statements = []
		while !ParserBasics.is_punct($onward, "}") {
			if ParserBasics.is_end($onward) {
				return Err(
					ParserBasics.fault_here($onward, "a block that never ends (expected `}`)"),
				)
			}
			parsed = Parser.statement($onward)?
			$onward = parsed.parser
			$statements = $statements.append(parsed.value)
		}
		Ok({
			parser: ParserBasics.advance($onward),
			value: {
				statements: $statements,
				scoping: ScopeLayout.scoping_of($statements)?,
				capture: ParserBasics.capture_since($onward, before),
			},
		})
	}

	declaration : ParserBasics.State,
	Ast.Binding -> Try(
		ParserBasics.Parsed(Ast.Statement),
		Lexer.Fault,
	)
	declaration = |parser, binding| {
		parsed = Parser.declarators(ParserBasics.advance(parser), binding)?
		onward = ParserBasics.end_of_statement(parsed.parser)?
		Ok({ parser: onward, value: Declare(binding, parsed.value) })
	}

	declarators : ParserBasics.State,
	Ast.Binding -> Try(
		ParserBasics.Parsed(List(Ast.Declarator)),
		Lexer.Fault,
	)
	declarators = |parser, binding| {
		var $onward = parser
		var $out = []
		var $more = True
		while $more {
			site = ParserBasics.here($onward)
			bound = Parser.pattern($onward, Declaring)?
			if ParserBasics.is_punct(bound.parser, "=") {
				parsed_expression = Parser.assignment(ParserBasics.advance(bound.parser))?
				$out = $out.append({
					pattern: bound.value,
					init: Initialized(ScopeLayout.named_for(parsed_expression.value, bound.value)),
					at: site,
				})
				$onward = parsed_expression.parser
			} else if !ScopeLayout.is_leaf(bound.value) {
				return Err(
					ParserBasics.fault_here(
						bound.parser,
						"SyntaxError: Missing initializer in destructuring declaration",
					),
				)
			} else if binding == Const {
				return Err(ParserBasics.fault_here(bound.parser, "a `const` without a value"))
			} else {
				$out = $out.append({
					pattern: bound.value,
					init: Uninitialized,
					at: site,
				})
				$onward = bound.parser
			}
			if ParserBasics.is_punct($onward, ",") {
				$onward = ParserBasics.advance($onward)
			} else {
				$more = False
			}
		}
		Ok({ parser: $onward, value: $out })
	}

	# ---- patterns --------------------------------------------------------------

	# How a pattern's leaves are written: a declaration's and a parameter's
	# are names; an assignment's may be any target.
	PatternMode : [Declaring, Assigning]

	pattern : ParserBasics.State,
	Parser.PatternMode -> Try(
		ParserBasics.Parsed(Ast.Pattern),
		Lexer.Fault,
	)
	pattern = |parser, mode|
		if ParserBasics.is_punct(parser, "[") {
			Parser.array_pattern(ParserBasics.advance(parser), mode)
		} else if ParserBasics.is_punct(parser, "{") {
			Parser.object_pattern(ParserBasics.advance(parser), mode)
		} else {
			site = ParserBasics.here(parser)
			match mode {
				Declaring => {
					name_found = ParserBasics.name_here(parser, "a name to declare")?
					Ok({
						parser: name_found.parser,
						value: Leaf(ToName(name_found.value, Unresolved, site)),
					})
				}
				Assigning => {
					parsed = Parser.call_or_member(parser)?
					target = Parser.target_here(parsed.parser, { tree: parsed.value, at: site })?
					Ok({ parser: parsed.parser, value: Leaf(target) })
				}
			}
		}

	# An array pattern after its `[`.
	array_pattern : ParserBasics.State,
	Parser.PatternMode -> Try(
		ParserBasics.Parsed(Ast.Pattern),
		Lexer.Fault,
	)
	array_pattern = |parser, mode| {
		var $onward = parser
		var $items = []
		var $rest = NoRest
		while !ParserBasics.is_punct($onward, "]") {
			if ParserBasics.is_punct($onward, ",") {
				$items = $items.append(Hole)
				$onward = ParserBasics.advance($onward)
			} else if ParserBasics.is_punct($onward, "...") {
				parsed = Parser.pattern(ParserBasics.advance($onward), mode)?
				if !ParserBasics.is_punct(parsed.parser, "]") {
					return Err(
						ParserBasics.fault_here(
							parsed.parser,
							"SyntaxError: Rest element must be last element",
						),
					)
				}
				$rest = RestOf(parsed.value)
				$onward = parsed.parser
			} else {
				parsed = Parser.pattern($onward, mode)?
				defaulted = Parser.default_after(parsed.parser, parsed.value)?
				$items = $items.append(Item(parsed.value, defaulted.value))
				$onward = ParserBasics.after_part(defaulted.parser, "]", "an array pattern")?
			}
		}
		Ok({ parser: ParserBasics.advance($onward), value: ArrayPattern($items, $rest) })
	}

	# An object pattern after its `{`.
	object_pattern : ParserBasics.State,
	Parser.PatternMode -> Try(
		ParserBasics.Parsed(Ast.Pattern),
		Lexer.Fault,
	)
	object_pattern = |parser, mode| {
		var $onward = parser
		var $properties = []
		var $rest = NoRest
		while !ParserBasics.is_punct($onward, "}") {
			if ParserBasics.is_punct($onward, "...") {
				parsed = Parser.pattern(ParserBasics.advance($onward), mode)?
				if !ScopeLayout.is_leaf(parsed.value) {
					return Err(
						ParserBasics.fault_here(
							ParserBasics.advance($onward),
							"SyntaxError: `...` must be followed by an assignable reference in assignment contexts",
						),
					)
				}
				if !ParserBasics.is_punct(parsed.parser, "}") {
					return Err(
						ParserBasics.fault_here(
							parsed.parser,
							"SyntaxError: Rest element must be last element",
						),
					)
				}
				$rest = RestOf(parsed.value)
				$onward = parsed.parser
			} else {
				current = ParserBasics.token($onward)
				site = ParserBasics.where_of(current)
				key = match current.kind {
					Name(text) => Ok(text)
					Text(text) => Ok(text)
					Number(number, _) => Ok(NumberText.text_for(number))
					Punct("[") => ParserBasics.refusal_here($onward, ComputedNames)
					other => Err(
						ParserBasics.fault_here(
							$onward,
							"expected a property's name, found ${ParserBasics.token_text(other)}",
						),
					)
				}?
				after = ParserBasics.advance($onward)
				bound = if ParserBasics.is_punct(after, ":") {
					Parser.pattern(ParserBasics.advance(after), mode)?
				} else {
					match current.kind {
						Name(text) if parser.class_names.contains(text) => {
							redeclared = ParserBasics.class_redeclared(text)
							return Err(ParserBasics.fault_here($onward, redeclared))
						}
						Name(text) if !ParserBasics.is_reserved(text) => {
							parser: after,
							value: Leaf(ToName(text, Unresolved, site)),
						}
						_ => return ParserBasics.refusal_here(after, ColonExpected)
					}
				}
				defaulted = Parser.default_after(bound.parser, bound.value)?
				$properties = $properties.append({
					key: key,
					pattern: bound.value,
					default: defaulted.value,
				})
				$onward = ParserBasics.after_part(defaulted.parser, "}", "an object pattern")?
			}
		}
		Ok({ parser: ParserBasics.advance($onward), value: ObjectPattern($properties, $rest) })
	}

	# A pattern's default, `= value`, if one follows it.
	default_after : ParserBasics.State,
	Ast.Pattern -> Try(
		ParserBasics.Parsed(Ast.Default),
		Lexer.Fault,
	)
	default_after = |parser, bound|
		if ParserBasics.is_punct(parser, "=") {
			parsed = Parser.assignment(ParserBasics.advance(parser))?
			Ok({
				parser: parsed.parser,
				value: Defaulted(ScopeLayout.named_for(parsed.value, bound)),
			})
		} else {
			Ok({ parser: parser, value: NoDefault })
		}

	# ---- classes ---------------------------------------------------------------
	#
	# The class parts inside the grammar's cycle, which parse a body's
	# functions and a call's arguments. The rest, and how a class is written
	# as plain functions, is ClassDesugaring.

	# The function literals a class's desugaring writes, past the methods
	# parsed in its body: `#construct C` and `C` itself (ClassDesugaring's
	# doc), each a literal a block's capture counts.
	desugared_functions : U64
	desugared_functions = 2

	class_declaration : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Statement), Lexer.Fault)
	class_declaration = |parser| {
		site = ParserBasics.here(parser)
		named = ParserBasics.advance(parser)
		name = match ParserBasics.token(named).kind {
			Name(text) if !ParserBasics.is_reserved(text) => Ok(text)
			other => {
				found = ParserBasics.token_text(other)
				Err(ParserBasics.fault_here(named, "expected a class's name, found ${found}"))
			}
		}?
		heading = ClassDesugaring.class_parent(ParserBasics.advance(named))?
		opened = ParserBasics.expect_punct(heading.parser, "{")?
		body = Parser.class_body(opened, heading.value)?
		desugared = ClassDesugaring.class_desugared({
			name: name,
			parent: heading.value,
			body: body.value,
			at: site,
		})?
		Ok({
			parser: {
				..body.parser,
				functions: body.parser.functions + Parser.desugared_functions,
				classes: body.parser.classes.append(desugared.parsed_class),
			},
			value: Declare(Let, desugared.declarators),
		})
	}

	# A class's members after its `{`: a constructor, methods and static
	# methods, each a name, its parameters and its body.
	class_body : ParserBasics.State,
	ParserBasics.Parent -> Try(
		ParserBasics.Parsed(ClassDesugaring.ClassBody),
		Lexer.Fault,
	)
	class_body = |parser, parent| {
		var $at = parser
		var $constructor = Default
		var $methods = []
		var $statics = []
		var $supers = []
		while !ParserBasics.is_punct($at, "}") {
			if ParserBasics.is_end($at) {
				return ClassDesugaring.class_refused($at, NeverEnds)
			}
			if ParserBasics.is_punct($at, ";") {
				$at = ParserBasics.advance($at)
			} else {
				named_static = ParserBasics.token_after($at).kind == Punct("(")
				is_static = ParserBasics.is_word($at, "static") and !named_static
				key_at = if is_static {
					ParserBasics.advance($at)
				} else {
					$at
				}
				key = ClassDesugaring.method_key(key_at)?
				refuse = |refusal| ClassDesugaring.class_refused(key_at, refusal)
				code = {
					parent: parent,
					this_uses: 0,
					super_calls: 0,
					supers: [],
				}
				receiver = if is_static {
					InStatic
				} else if key == "constructor" {
					Constructing(code)
				} else {
					InMethod(code)
				}
				member_site = ParserBasics.here(key_at)
				after_key = ParserBasics.advance(key_at)
				parameters = Parser.parameter_list({ ..after_key, receiver: receiver })?
				definition = Parser.function_body(
					parameters.parser,
					{
						name: key,
						parameters: parameters.value,
						at: member_site,
						before: after_key.functions,
					},
				)?
				written = definition.value
				ended = definition.parser.receiver
				$at = { ..definition.parser, receiver: parser.receiver }
				match ended {
					Constructing(made) => {
						match $constructor {
							Written(_) => return refuse(TwoConstructors)
							Default => {}
						}
						ClassDesugaring.constructor_checked({
							definition: written,
							made: made,
							at: key_at,
						})?
						$constructor = Written(written)
					}
					InMethod(made) => {
						$supers = List.concat($supers, made.supers)
						$methods = $methods.append(written)
					}
					InStatic => {
						if $statics.any(|each| each.name == key) {
							return refuse(TwoStatics(key))
						}
						$statics = $statics.append(written)
					}
					NoReceiver => crash "Parser.class_body: a member has its class's receiver"
				}
			}
		}
		Ok({
			parser: ParserBasics.advance($at),
			value: {
				constructor: $constructor,
				methods: $methods,
				statics: $statics,
				supers: $supers,
			},
		})
	}

	# `super(...)` in a derived class's constructor, or `super.m` in a
	# derived class's method.
	super_expression : ParserBasics.State -> ParserBasics.ParsedExpression
	super_expression = |parser| {
		after = ParserBasics.advance(parser)
		match parser.receiver {
			Constructing(code) => match code.parent {
				Extends(parent) => {
					if ParserBasics.is_punct(after, ".") {
						ClassDesugaring.class_refused(parser, SuperMethodInConstructor)
					} else if !ParserBasics.is_punct(after, "(") {
						ClassDesugaring.class_refused(parser, SuperUnexpected)
					} else if code.super_calls > 0 {
						ClassDesugaring.class_refused(parser, SuperTwice)
					} else if code.this_uses > 0 {
						ClassDesugaring.class_refused(parser, ThisBeforeSuper)
					} else {
						Parser.super_call(parser, parent)
					}
				}
				Base => ClassDesugaring.class_refused(parser, SuperUnexpected)
			}
			InMethod(code) => match code.parent {
				Extends(parent) => {
					if ParserBasics.is_punct(after, ".") {
						ClassDesugaring.super_method(parser, { code: code, parent: parent })
					} else {
						ClassDesugaring.class_refused(parser, SuperUnexpected)
					}
				}
				Base => ClassDesugaring.class_refused(parser, SuperUnexpected)
			}
			InStatic => ClassDesugaring.class_refused(parser, SuperInStatic)
			NoReceiver => ClassDesugaring.class_refused(parser, SuperUnexpected)
		}
	}

	# `super(...)` at `super`, written as a call of `#construct P(this, ...)`.
	super_call : ParserBasics.State, ParserBasics.ParsedClass -> ParserBasics.ParsedExpression
	super_call = |parser, parent| {
		site = ParserBasics.here(parser)
		given = Parser.arguments(ParserBasics.advance(parser))?
		made = match given.parser.receiver {
			Constructing(now) => now
			_ => crash "Parser.super_call: the arguments are parsed in the constructor"
		}
		if made.this_uses > 0 {
			ClassDesugaring.class_refused(parser, ThisBeforeSuper)
		} else {
			called = { ..made, super_calls: made.super_calls + 1 }
			this = Name("this", Unresolved, site)
			Ok({
				parser: { ..given.parser, receiver: Constructing(called) },
				value: Call(
					Name("#construct ${parent.name}", Unresolved, site),
					List.concat([Single(this)], given.value),
					site,
				),
			})
		}
	}

	# ---- functions -------------------------------------------------------------

	# How a function's name is written: a declaration must have one.
	Naming : [Declared, Expressed]

	ParsedFunction : Try(ParserBasics.Parsed(Ast.FunctionDefinition), Lexer.Fault)

	# What a function's body is parsed with: the function's name, its
	# parameters, where it starts, and how many function literals the parser
	# had passed before its parameters, since a closure in a parameter's
	# default captures the call's scope as one in the body does.
	Signature : {
		name : Str,
		parameters : Parser.Parameters,
		at : Ast.Where,
		before : U64,
	}

	## A function's parameters: the names they bind, in order, and how the
	## arguments reach them.
	Parameters : { names : List(Str), binding : Ast.ParameterBinding }

	# A function after its `function` keyword: an optional name, the
	# parameters and the body.
	function_rest : ParserBasics.State, Ast.Where, Parser.Naming -> Parser.ParsedFunction
	function_rest = |parser, site, naming| {
		if ParserBasics.is_punct(parser, "*") {
			return ParserBasics.refusal_here(parser, Generators)
		}
		function_name = match ParserBasics.token(parser).kind {
			Name(_) => {
				name_found = ParserBasics.name_here(parser, "a function's name")?
				Ok(name_found)
			}
			_ => match naming {
				Declared => Err(
					ParserBasics.fault_here(parser, "a function declaration without a name"),
				)
				Expressed => Ok({ parser: parser, value: "" })
			}
		}?
		# `this` in a function inside a method is not the instance.
		parameters = Parser.parameter_list({ ..function_name.parser, receiver: NoReceiver })?
		made = Parser.function_body(
			parameters.parser,
			{
				name: function_name.value,
				parameters: parameters.value,
				at: site,
				before: function_name.parser.functions,
			},
		)?
		Ok({ ..made, parser: { ..made.parser, receiver: parser.receiver } })
	}

	## A function expression after its `function` keyword. One with a name
	## binds that name inside itself alone, as JavaScript does
	## (`function named(n) { ... named(n - 1) }`): it is made an arrow called
	## at once that declares it `const` and returns it, so the name is a
	## variable of a scope of its own, which only the function sees. The
	## arrow makes no difference to the function's own `this` and
	## `arguments` (both refused outside a class), nor to `new` of it. The
	## declaration's binding is `SelfName`, a constant whose every write
	## Compile refuses (node ignores one, where a constant would throw).
	function_expression : ParserBasics.State, Ast.Where -> ParserBasics.ParsedExpression
	function_expression = |after, site| {
		definition = Parser.function_rest(after, site, Expressed)?
		name = definition.value.name
		if name == "" {
			return Ok({ parser: definition.parser, value: Function(Box.box(definition.value)) })
		}
		statements = [
			Declare(
				SelfName,
				[
					{
						pattern: Leaf(ToName(name, Unresolved, site)),
						init: Initialized(Function(Box.box(definition.value))),
						at: site,
					},
				],
			),
			Return(Name(name, Unresolved, site)),
		]
		wrapper = {
			name: "",
			parameters: [],
			binding: Plain,
			names: [name],
			statements,
			capture: Captures,
			form: Ordinary,
			at: site,
		}
		Ok({
			parser: { ..definition.parser, functions: definition.parser.functions + 1 },
			value: Call(Function(Box.box(wrapper)), [], site),
		})
	}

	# The parameters in their parentheses: each a name or a pattern, with a
	# default or none, and a rest parameter last.
	parameter_list : ParserBasics.State -> Try(ParserBasics.Parsed(Parser.Parameters), Lexer.Fault)
	parameter_list = |parser| {
		var $onward = ParserBasics.expect_punct(parser, "(")?
		var $items = []
		var $names = []
		var $rest = NoRest
		var $plain = True
		while !ParserBasics.is_punct($onward, ")") {
			start = $onward
			rests = ParserBasics.is_punct($onward, "...")
			bound = if rests {
				Parser.pattern(ParserBasics.advance($onward), Declaring)?
			} else {
				Parser.pattern($onward, Declaring)?
			}
			for name in Ast.pattern_names(bound.value) {
				if $names.contains(name) {
					return Err(
						ParserBasics.fault_here(
							start,
							"unsupported: two parameters named `${name}`",
						),
					)
				}
				$names = $names.append(name)
			}
			if rests {
				if !ParserBasics.is_punct(bound.parser, ")") {
					return Err(
						ParserBasics.fault_here(
							bound.parser,
							"SyntaxError: Rest parameter must be last formal parameter",
						),
					)
				}
				$rest = RestOf(bound.value)
				$plain = False
				$onward = bound.parser
			} else {
				defaulted = Parser.default_after(bound.parser, bound.value)?
				match (bound.value, defaulted.value) {
					(Leaf(_), NoDefault) => {}
					_ => {
						$plain = False
					}
				}
				$items = $items.append({ pattern: bound.value, default: defaulted.value })
				$onward = ParserBasics.after_part(defaulted.parser, ")", "the parameters")?
			}
		}
		binding = if $plain {
			Plain
		} else {
			Patterned({ items: $items, rest: $rest })
		}
		Ok({ parser: ParserBasics.advance($onward), value: { names: $names, binding: binding } })
	}

	function_body : ParserBasics.State, Parser.Signature -> Parser.ParsedFunction
	function_body = |parser, signature| {
		{ name, parameters, at: site, before } = signature
		# A `break` or a `continue` never leaves a function.
		parsed_block = Parser.block({ ..parser, enclosing: [] })?
		definition = {
			name: name,
			parameters: parameters.names,
			binding: parameters.binding,
			names: ScopeLayout.scope_names(parameters.names, parsed_block.value.statements)?,
			statements: parsed_block.value.statements,
			capture: ParserBasics.capture_since(parsed_block.parser, before),
			form: Ordinary,
			at: site,
		}
		Ok({
			parser: {
				..parsed_block.parser,
				functions: parsed_block.parser.functions + 1,
				enclosing: parser.enclosing,
			},
			value: definition,
		})
	}

	arrow : ParserBasics.State -> ParserBasics.ParsedExpression
	arrow = |parser| {
		site = ParserBasics.here(parser)
		before = parser.functions
		parameters = match ParserBasics.token(parser).kind {
			Name(_) => {
				name_found = ParserBasics.name_here(parser, "a parameter's name")?
				Ok({
					parser: name_found.parser,
					value: { names: [name_found.value], binding: Plain },
				})
			}
			_ => Parser.parameter_list(parser)
		}?
		onward = ParserBasics.expect_punct(parameters.parser, "=>")?
		if ParserBasics.is_punct(onward, "{") {
			definition = Parser.function_body(
				onward,
				{
					name: "",
					parameters: parameters.value,
					at: site,
					before: before,
				},
			)?
			Ok({ parser: definition.parser, value: Function(Box.box(definition.value)) })
		} else {
			parsed_expression = Parser.assignment(onward)?
			definition = {
				name: "",
				parameters: parameters.value.names,
				binding: parameters.value.binding,
				names: parameters.value.names,
				statements: [Return(parsed_expression.value)],
				capture: ParserBasics.capture_since(parsed_expression.parser, before),
				form: Ordinary,
				at: site,
			}
			Ok({
				parser: {
					..parsed_expression.parser,
					functions: parsed_expression.parser.functions + 1,
				},
				value: Function(Box.box(definition)),
			})
		}
	}

	# ---- expressions -----------------------------------------------------------

	expression : ParserBasics.State -> ParserBasics.ParsedExpression
	expression = |parser| {
		parsed_expression = Parser.assignment(parser)?
		if ParserBasics.is_punct(parsed_expression.parser, ",") {
			Err(
				ParserBasics.fault_here(
					parsed_expression.parser,
					"unsupported: the comma operator",
				),
			)
		} else {
			Ok(parsed_expression)
		}
	}

	Assigning : Try(Ast.AssignmentOperator, [NotAssignment, Unsupported(Str)])

	assignment_operator : Lexer.TokenKind -> Parser.Assigning
	assignment_operator = |kind| match kind {
		Punct("=") => Ok(Set)
		Punct("+=") => Ok(Combine(Add))
		Punct("-=") => Ok(Combine(Subtract))
		Punct("*=") => Ok(Combine(Multiply))
		Punct("/=") => Ok(Combine(Divide))
		Punct("%=") => Ok(Combine(Remainder))
		Punct("**=") => Ok(Combine(Power))
		Punct("<<=") => Ok(Combine(ShiftLeft))
		Punct(">>=") => Ok(Combine(ShiftRight))
		Punct(">>>=") => Ok(Combine(ShiftRightUnsigned))
		Punct("&=") => Ok(Combine(BitAnd))
		Punct("|=") => Ok(Combine(BitOr))
		Punct("^=") => Ok(Combine(BitExclusiveOr))
		Punct("&&=") => Ok(Logically(And))
		Punct("||=") => Ok(Logically(Or))
		Punct("??=") => Ok(Logically(Nullish))
		_ => Err(NotAssignment)
	}

	target_of : Ast.Expression, Ast.Where -> Try(Ast.Target, Lexer.Fault)
	target_of = |tree, site| match tree {
		Name(text, slot, at) => Ok(ToName(text, slot, at))
		Member(object, key, _) => Ok(ToMember(object, key))
		Index(object, key, _) => Ok(ToIndex(object, key))
		ArrayLit(_, _) => Err(ParserBasics.fault_at(site, "unsupported: destructuring"))
		ObjectLit(_) => Err(ParserBasics.fault_at(site, "unsupported: destructuring"))
		Chain(_) => Err(
			ParserBasics.fault_at(site, "SyntaxError: Invalid left-hand side in assignment"),
		)
		_ => Err(ParserBasics.fault_at(site, "this can't be assigned to"))
	}

	# What an assignment or an update writes, and where it is written.
	Assigned : { tree : Ast.Expression, at : Ast.Where }

	# What an assignment or an update writes, which may not be a class's
	# name, a static method or `this` (the classes' section).
	target_here : ParserBasics.State, Parser.Assigned -> Try(Ast.Target, Lexer.Fault)
	target_here = |parser, { tree, at }| {
		target = Parser.target_of(tree, at)?
		refused = |refusal| Err(ParserBasics.fault_at(at, ClassDesugaring.class_refusal(refusal)))
		match target {
			ToName(text, _, _) => {
				if text == "this" {
					Err(
						ParserBasics.fault_at(
							at,
							"SyntaxError: Invalid left-hand side in assignment",
						),
					)
				} else if parser.class_names.contains(text) {
					refused(AssignsClass(text))
				} else if text.to_utf8().contains('.') {
					refused(AssignsStatic)
				} else {
					Ok(target)
				}
			}
			_ => Ok(target)
		}
	}

	assignment : ParserBasics.State -> ParserBasics.ParsedExpression
	assignment = |parser|
		if ParserBasics.is_arrow_start(parser) {
			Parser.arrow(parser)
		} else if ParserBasics.is_pattern_assignment(parser) {
			site = ParserBasics.here(parser)
			bound = Parser.pattern(parser, Assigning)?
			onward = ParserBasics.expect_punct(bound.parser, "=")?
			right = Parser.assignment(onward)?
			Ok({ parser: right.parser, value: Destructure(bound.value, right.value, site) })
		} else {
			site = ParserBasics.here(parser)
			left = Parser.conditional(parser)?
			match Parser.assignment_operator(ParserBasics.token(left.parser).kind) {
				Ok(operator) => {
					target = Parser.target_here(left.parser, { tree: left.value, at: site })?
					right = Parser.assignment(ParserBasics.advance(left.parser))?
					value = match target {
						ToName(text, _, _) => ScopeLayout.with_name_given(right.value, text)
						_ => right.value
					}
					Ok({ parser: right.parser, value: Assign(target, operator, value, site) })
				}
				Err(Unsupported(why)) => Err(ParserBasics.fault_here(left.parser, why))
				Err(NotAssignment) => Ok(left)
			}
		}

	conditional : ParserBasics.State -> ParserBasics.ParsedExpression
	conditional = |parser| {
		test = Parser.logical_or(parser)?
		if ParserBasics.is_punct(test.parser, "?") {
			yes = Parser.assignment(ParserBasics.advance(test.parser))?
			onward = ParserBasics.expect_punct(yes.parser, ":")?
			no = Parser.assignment(onward)?
			Ok({ parser: no.parser, value: Conditional(test.value, yes.value, no.value) })
		} else {
			Ok(test)
		}
	}

	logical_or : ParserBasics.State -> ParserBasics.ParsedExpression
	logical_or = |parser| {
		first = Parser.logical_and(parser)?
		var $onward = first.parser
		var $built = first.value
		while ParserBasics.is_punct($onward, "||") or ParserBasics.is_punct($onward, "??") {
			operator = if ParserBasics.is_punct($onward, "||") {
				Or
			} else {
				Nullish
			}
			parsed = Parser.logical_and(ParserBasics.advance($onward))?
			$built = Logical(operator, $built, parsed.value)
			$onward = parsed.parser
		}
		Ok({ parser: $onward, value: $built })
	}

	logical_and : ParserBasics.State -> ParserBasics.ParsedExpression
	logical_and = |parser| {
		first = Parser.bitwise_or(parser)?
		var $onward = first.parser
		var $built = first.value
		while ParserBasics.is_punct($onward, "&&") {
			parsed = Parser.bitwise_or(ParserBasics.advance($onward))?
			$built = Logical(And, $built, parsed.value)
			$onward = parsed.parser
		}
		Ok({ parser: $onward, value: $built })
	}

	# The binary operators of one level of precedence, by their tokens.
	Level : List({ punct : Str, operator : Ast.BinaryOperator })

	# A level's parser, which reads its operands.
	Operand : ParserBasics.State -> ParserBasics.ParsedExpression

	# One left-associative level: operands from `next`, joined by the level's
	# operators.
	binary_level : ParserBasics.State, Parser.Level, Parser.Operand -> ParserBasics.ParsedExpression
	binary_level = |parser, level, next| {
		first = next(parser)?
		var $onward = first.parser
		var $built = first.value
		var $more = True
		while $more {
			current = ParserBasics.token($onward)
			match level.find_first(|matched| current.kind == Punct(matched.punct)) {
				Ok(matched) => {
					parsed = next(ParserBasics.advance($onward))?
					$built = Binary(
						matched.operator,
						$built,
						parsed.value,
						ParserBasics.where_of(current),
					)
					$onward = parsed.parser
				}
				Err(NotFound) => {
					$more = False
				}
			}
		}
		Ok({ parser: $onward, value: $built })
	}

	# The bitwise operators bind between `&&` and the equalities, `|` the
	# loosest and `&` the tightest, as in JavaScript: `a | b ^ c & d` is
	# `a | (b ^ (c & d))`, and `x & 1 === 1` is `x & (1 === 1)`.
	bitwise_or : ParserBasics.State -> ParserBasics.ParsedExpression
	bitwise_or = |parser|
		Parser.binary_level(
			parser,
			[{ punct: "|", operator: BitOr }],
			Parser.bitwise_exclusive_or,
		)

	bitwise_exclusive_or : ParserBasics.State -> ParserBasics.ParsedExpression
	bitwise_exclusive_or = |parser|
		Parser.binary_level(
			parser,
			[{ punct: "^", operator: BitExclusiveOr }],
			Parser.bitwise_and,
		)

	bitwise_and : ParserBasics.State -> ParserBasics.ParsedExpression
	bitwise_and = |parser|
		Parser.binary_level(
			parser,
			[{ punct: "&", operator: BitAnd }],
			Parser.equality,
		)

	equality : ParserBasics.State -> ParserBasics.ParsedExpression
	equality = |parser| {
		parsed = Parser.binary_level(
			parser,
			[{ punct: "===", operator: StrictEqual }, { punct: "!==", operator: StrictNotEqual }],
			Parser.relational,
		)?
		ParserBasics.refuse_operator(
			parsed.parser,
			["==", "!="],
			"unsupported: loose equality, use `===` or `!==`",
		)?
		Ok(parsed)
	}

	relational : ParserBasics.State -> ParserBasics.ParsedExpression
	relational = |parser| {
		parsed = Parser.binary_level(
			parser,
			[
				{ punct: "<", operator: Less },
				{ punct: "<=", operator: LessOrEqual },
				{ punct: ">", operator: Greater },
				{ punct: ">=", operator: GreaterOrEqual },
			],
			Parser.shift,
		)?
		if ParserBasics.is_word(parsed.parser, "in") {
			Err(ParserBasics.fault_here(parsed.parser, "unsupported: `in`"))
		} else if ParserBasics.is_word(parsed.parser, "instanceof") {
			site = ParserBasics.here(parsed.parser)
			class_at = ParserBasics.advance(parsed.parser)
			match ParserBasics.token(class_at).kind {
				Name(name) if class_at.class_names.contains(name) => Ok({
					parser: ParserBasics.advance(class_at),
					value: InstanceOf(
						parsed.value,
						Name(name, Unresolved, ParserBasics.here(class_at)),
						name,
						site,
					),
				})
				_ => ClassDesugaring.class_refused(parsed.parser, InstanceofOther)
			}
		} else {
			Ok(parsed)
		}
	}

	# The shifts bind between the orderings and `+` and `-`: `1 << 2 + 3` is
	# `1 << 5`, and `a >> 1 < b` is `(a >> 1) < b`.
	shift : ParserBasics.State -> ParserBasics.ParsedExpression
	shift = |parser|
		Parser.binary_level(
			parser,
			[
				{ punct: "<<", operator: ShiftLeft },
				{ punct: ">>", operator: ShiftRight },
				{ punct: ">>>", operator: ShiftRightUnsigned },
			],
			Parser.additive,
		)

	additive : ParserBasics.State -> ParserBasics.ParsedExpression
	additive = |parser|
		Parser.binary_level(
			parser,
			[{ punct: "+", operator: Add }, { punct: "-", operator: Subtract }],
			Parser.multiplicative,
		)

	multiplicative : ParserBasics.State -> ParserBasics.ParsedExpression
	multiplicative = |parser|
		Parser.binary_level(
			parser,
			[
				{ punct: "*", operator: Multiply },
				{ punct: "/", operator: Divide },
				{ punct: "%", operator: Remainder },
			],
			Parser.exponent,
		)

	# `**` binds to the right: `2 ** 3 ** 2` is `2 ** 9`. An operand that
	# is a whole number spelled with a decimal point or an exponent (`5 **
	# 2.0`) is refused: `5 ** 2` says it plainly.
	exponent : ParserBasics.State -> ParserBasics.ParsedExpression
	exponent = |parser| {
		base = Parser.unary(parser)?
		if ParserBasics.is_punct(base.parser, "**") {
			site = ParserBasics.here(base.parser)
			raised = ParserBasics.advance(base.parser)
			power = Parser.exponent(raised)?
			Parser.operand_spelled({ at: parser, operand: base.value })?
			Parser.operand_spelled({ at: raised, operand: power.value })?
			Ok({ parser: power.parser, value: Binary(Power, base.value, power.value, site) })
		} else {
			Ok(base)
		}
	}

	# A `**` operand that is a literal (`2.0`, `(2.0)`, `-2.0`), whose
	# token, past its `(`s and its sign, is a whole number the lexer saw
	# spelled `Decimal`, refused; any other operand as it is.
	operand_spelled : { at : ParserBasics.State, operand : Ast.Expression } -> Try({}, Lexer.Fault)
	operand_spelled = |{ at, operand }| {
		is_literal = match operand {
			Number(_, _) => True
			Unary(Negate, Number(_, _), _) => True
			_ => False
		}
		var $at = at
		while ParserBasics.is_punct($at, "(") or ParserBasics.is_punct($at, "-") {
			$at = ParserBasics.advance($at)
		}
		match ParserBasics.token($at).kind {
			Number(number, Decimal) if is_literal and number.div_floor_by(1.0) == number => {
				whole = NumberText.text_for(number)
				asked = "`**` takes a whole number spelled as an integer"
				why = "${asked}: write `${whole}`, with no decimal point or exponent"
				Err(ParserBasics.fault_here($at, why))
			}
			_ => Ok({})
		}
	}

	unary : ParserBasics.State -> ParserBasics.ParsedExpression
	unary = |parser| {
		site = ParserBasics.here(parser)
		operator = match ParserBasics.token(parser).kind {
			Punct("!") => Ok(Operator(Not))
			Punct("-") => Ok(Operator(Negate))
			Punct("+") => Ok(Operator(Plus))
			Name("typeof") => Ok(Operator(TypeOf))
			Punct("++") => Ok(Prefixed(Increment))
			Punct("--") => Ok(Prefixed(Decrement))
			Punct("~") => Ok(Operator(BitNot))
			_ => Ok(NoOperator)
		}?
		match operator {
			Operator(unary_operator) => {
				parsed = Parser.unary(ParserBasics.advance(parser))?
				Ok({ parser: parsed.parser, value: Unary(unary_operator, parsed.value, site) })
			}
			Prefixed(step) => {
				parsed = Parser.unary(ParserBasics.advance(parser))?
				target = Parser.target_here(parsed.parser, { tree: parsed.value, at: site })?
				Ok({ parser: parsed.parser, value: Update(target, step, Prefix, site) })
			}
			NoOperator => Parser.postfix(parser)
		}
	}

	postfix : ParserBasics.State -> ParserBasics.ParsedExpression
	postfix = |parser| {
		site = ParserBasics.here(parser)
		parsed = Parser.call_or_member(parser)?
		current = ParserBasics.token(parsed.parser)
		step = if current.before == NewLine {
			NoStep
		} else if current.kind == Punct("++") {
			Stepped(Increment)
		} else if current.kind == Punct("--") {
			Stepped(Decrement)
		} else {
			NoStep
		}
		match step {
			Stepped(direction) => {
				target = Parser.target_here(parsed.parser, { tree: parsed.value, at: site })?
				Ok({
					parser: ParserBasics.advance(parsed.parser),
					value: Update(target, direction, Postfix, site),
				})
			}
			NoStep => Ok(parsed)
		}
	}

	call_or_member : ParserBasics.State -> ParserBasics.ParsedExpression
	call_or_member = |parser| {
		first = Parser.primary(parser)?
		var $onward = first.parser
		var $built = first.value
		var $optional = False
		var $more = True
		while $more {
			current = ParserBasics.token($onward)
			site = ParserBasics.where_of(current)
			match current.kind {
				Punct(".") => {
					name_found = ParserBasics.name_after_dot(ParserBasics.advance($onward))?
					$built = ClassDesugaring.member_of(
						$onward,
						{
							object: $built,
							key: name_found.value,
							at: site,
						},
					)
					$onward = name_found.parser
				}
				Punct("?.") => {
					onward = ParserBasics.advance($onward)
					$optional = True
					match ParserBasics.token(onward).kind {
						Name(text) => {
							$built = OptionalMember($built, text, site)
							$onward = ParserBasics.advance(onward)
						}
						Punct("[") => {
							index_key = Parser.expression(ParserBasics.advance(onward))?
							closed = ParserBasics.expect_punct(index_key.parser, "]")?
							$built = OptionalIndex($built, index_key.value, site)
							$onward = closed
						}
						Punct("(") => {
							call_arguments = Parser.arguments(onward)?
							$built = OptionalCall($built, call_arguments.value, site)
							$onward = call_arguments.parser
						}
						other => return Err(
							ParserBasics.fault_here(
								onward,
								"expected a property's name, `[` or `(` after `?.`, found ${ParserBasics.token_text(other)}",
							),
						)
					}
				}
				Punct("[") => {
					index_key = Parser.expression(ParserBasics.advance($onward))?
					onward = ParserBasics.expect_punct(index_key.parser, "]")?
					$built = Index($built, index_key.value, site)
					$onward = onward
				}
				Punct("(") => {
					call_arguments = Parser.arguments($onward)?
					$built = Call($built, call_arguments.value, site)
					$onward = call_arguments.parser
				}
				TemplateWhole(_) => return Err(
					ParserBasics.fault_here($onward, "unsupported: tagged templates"),
				)
				TemplateHead(_) => return Err(
					ParserBasics.fault_here($onward, "unsupported: tagged templates"),
				)
				_ => {
					$more = False
				}
			}
		}
		chained = if $optional {
			Chain($built)
		} else {
			$built
		}
		Ok({ parser: $onward, value: chained })
	}

	arguments : ParserBasics.State -> Try(ParserBasics.Parsed(List(Ast.Element)), Lexer.Fault)
	arguments = |parser| Parser.expression_list(
		ParserBasics.advance(parser),
		{ close: ")", what: "an argument" },
	)

	# Where a list of expressions ends, and what one of them is called in a
	# message.
	Closing : { close : Str, what : Str }

	# Elements separated by commas up to `close`, a trailing comma allowed:
	# each an expression, or `...` and the expression it spreads.
	expression_list : ParserBasics.State,
	Parser.Closing -> Try(
		ParserBasics.Parsed(List(Ast.Element)),
		Lexer.Fault,
	)
	expression_list = |parser, closing| {
		{ close, what } = closing
		var $onward = parser
		var $items = []
		while !ParserBasics.is_punct($onward, close) {
			if ParserBasics.is_punct($onward, ",") {
				return Err(
					ParserBasics.fault_here(
						$onward,
						"unsupported: holes in an array (`,,`), or a missing ${what}",
					),
				)
			}
			spreads = ParserBasics.is_punct($onward, "...")
			start = if spreads {
				ParserBasics.advance($onward)
			} else {
				$onward
			}
			parsed_expression = Parser.assignment(start)?
			element = if spreads {
				Spread(parsed_expression.value, ParserBasics.here($onward))
			} else {
				Single(parsed_expression.value)
			}
			$items = $items.append(element)
			if ParserBasics.is_punct(parsed_expression.parser, ",") {
				$onward = ParserBasics.advance(parsed_expression.parser)
			} else if ParserBasics.is_punct(parsed_expression.parser, close) {
				$onward = parsed_expression.parser
			} else {
				return Err(
					ParserBasics.fault_here(
						parsed_expression.parser,
						"expected `,` or `${close}`, found ${ParserBasics.token_text(ParserBasics.token(parsed_expression.parser).kind)}",
					),
				)
			}
		}
		Ok({ parser: ParserBasics.advance($onward), value: $items })
	}

	primary : ParserBasics.State -> ParserBasics.ParsedExpression
	primary = |parser| {
		ParserBasics.refuse_unsupported_word(parser)?
		current = ParserBasics.token(parser)
		site = ParserBasics.where_of(current)
		after = ParserBasics.advance(parser)
		match current.kind {
			Name("this") => ClassDesugaring.this_expression(parser)
			Name("super") => Parser.super_expression(parser)
			Number(number, spelling) => Ok({ parser: after, value: Number(number, spelling) })
			Text(text) => Ok({ parser: after, value: Text(text) })
			TemplateWhole(text) => Ok({ parser: after, value: Template([text], [], []) })
			TemplateHead(text) => Parser.template_rest(after, { head: text, opens: current.opens })
			Name("true") => Ok({ parser: after, value: Boolean(True) })
			Name("false") => Ok({ parser: after, value: Boolean(False) })
			Name("null") => Ok({ parser: after, value: Null })
			Name("undefined") => Ok({ parser: after, value: Undefined })
			Name("new") => {
				if ParserBasics.is_punct(after, ".") {
					Err(ParserBasics.fault_here(after, "unsupported: `new.target`"))
				} else {
					callee = Parser.new_callee(after)?
					given = if ParserBasics.is_punct(callee.parser, "(") {
						Parser.arguments(callee.parser)?
					} else {
						{ parser: callee.parser, value: [] }
					}
					# `new C(...)` of a class calls the function it is written
					# as (the classes' section); the VM's `new` takes the
					# builtin constructors and refuses a function of the
					# program.
					match callee.value {
						Name(name, _, _) if callee.parser.class_names.contains(name) => {
							called = Call(callee.value, given.value, site)
							Ok({ parser: given.parser, value: called })
						}
						_ => {
							made = New(callee.value, given.value, site)
							Ok({ parser: given.parser, value: made })
						}
					}
				}
			}
			Name("function") => Parser.function_expression(after, site)
			Name(text) => {
				if ParserBasics.is_reserved(text) {
					Err(ParserBasics.fault_here(parser, "`${text}` can't start an expression"))
				} else {
					Ok({ parser: after, value: Name(text, Unresolved, site) })
				}
			}
			Punct("(") => {
				parsed_expression = Parser.expression(after)?
				onward = ParserBasics.expect_punct(parsed_expression.parser, ")")?
				Ok({ parser: onward, value: parsed_expression.value })
			}
			Punct("[") => {
				items = Parser.expression_list(after, { close: "]", what: "item" })?
				Ok({ parser: items.parser, value: ArrayLit(items.value, site) })
			}
			Punct("{") => Parser.object_rest(after)
			Punct("/") => Err(ParserBasics.fault_here(parser, "unsupported: regular expressions"))
			Punct("#") => ParserBasics.refusal_here(parser, PrivateNames)
			Punct("@") => Err(ParserBasics.fault_here(parser, "unsupported: decorators"))
			other => Err(
				ParserBasics.fault_here(
					parser,
					"expected an expression, found ${ParserBasics.token_text(other)}",
				),
			)
		}
	}

	# What `new` calls: a name and the properties after it, up to the
	# arguments.
	new_callee : ParserBasics.State -> ParserBasics.ParsedExpression
	new_callee = |parser| {
		first = Parser.primary(parser)?
		var $onward = first.parser
		var $built = first.value
		var $more = True
		while $more {
			current = ParserBasics.token($onward)
			site = ParserBasics.where_of(current)
			match current.kind {
				Punct(".") => {
					name_found = ParserBasics.name_after_dot(ParserBasics.advance($onward))?
					$built = Member($built, name_found.value, site)
					$onward = name_found.parser
				}
				Punct("[") => {
					index_key = Parser.expression(ParserBasics.advance($onward))?
					onward = ParserBasics.expect_punct(index_key.parser, "]")?
					$built = Index($built, index_key.value, site)
					$onward = onward
				}
				_ => {
					$more = False
				}
			}
		}
		Ok({ parser: $onward, value: $built })
	}

	template_rest :
		ParserBasics.State, { head : Str, opens : Ast.Where } -> ParserBasics.ParsedExpression
	template_rest = |parser, { head, opens }| {
		var $onward = parser
		var $texts = [head]
		var $parts = []
		var $places = [opens]
		var $open = True
		while $open {
			parsed_expression = Parser.expression($onward)?
			$parts = $parts.append(parsed_expression.value)
			closing = ParserBasics.token(parsed_expression.parser)
			match closing.kind {
				TemplateMiddle(text) => {
					$texts = $texts.append(text)
					$places = $places.append(closing.opens)
					$onward = ParserBasics.advance(parsed_expression.parser)
				}
				TemplateTail(text) => {
					$texts = $texts.append(text)
					$onward = ParserBasics.advance(parsed_expression.parser)
					$open = False
				}
				other => return Err(
					ParserBasics.fault_here(
						parsed_expression.parser,
						"expected `}` to close a template's `\${`, found ${ParserBasics.token_text(other)}",
					),
				)
			}
		}
		Ok({ parser: $onward, value: Template($texts, $parts, $places) })
	}

	# An object literal after its `{`.
	object_rest : ParserBasics.State -> ParserBasics.ParsedExpression
	object_rest = |parser| {
		var $onward = parser
		var $parts = []
		while !ParserBasics.is_punct($onward, "}") {
			parsed = if ParserBasics.is_punct($onward, "...") {
				spread = Parser.assignment(ParserBasics.advance($onward))?
				{ parser: spread.parser, value: Spread(spread.value, ParserBasics.here($onward)) }
			} else {
				field = Parser.property($onward)?
				{ parser: field.parser, value: Field(field.value) }
			}
			$parts = $parts.append(parsed.value)
			$onward = ParserBasics.after_part(parsed.parser, "}", "an object")?
		}
		Ok({ parser: ParserBasics.advance($onward), value: ObjectLit($parts) })
	}

	property : ParserBasics.State -> Try(ParserBasics.Parsed(Ast.Property), Lexer.Fault)
	property = |parser| {
		current = ParserBasics.token(parser)
		site = ParserBasics.where_of(current)
		key = match current.kind {
			Name(text) => {
				next = ParserBasics.token_after(parser).kind
				if (text == "get" or text == "set" or text == "async") and next != Punct(":") and next != Punct("(") and next != Punct(",") and next != Punct("}") {
					ParserBasics.refusal_here(parser, Accessors)
				} else {
					Ok(text)
				}
			}
			Text(text) => Ok(text)
			Number(number, _) => Ok(NumberText.text_for(number))
			Punct("[") => ParserBasics.refusal_here(parser, ComputedNames)
			Punct("*") => ParserBasics.refusal_here(parser, Generators)
			other => Err(
				ParserBasics.fault_here(
					parser,
					"expected a property's name, found ${ParserBasics.token_text(other)}",
				),
			)
		}?
		# `__proto__:` sets the object's prototype in node, and keeps no key.
		if key == "__proto__" and ParserBasics.token_after(parser).kind == Punct(":") {
			return Err(
				ParserBasics.fault_here(
					parser,
					Str.concat(
						"unsupported: `__proto__:` in an object literal,",
						" which sets the object's prototype",
					),
				),
			)
		}
		# Read before the method's body is parsed from the parser handed on.
		receiver = parser.receiver
		after = ParserBasics.advance(parser)
		if ParserBasics.is_punct(after, ":") {
			parsed_value = Parser.assignment(ParserBasics.advance(after))?
			Ok({
				parser: parsed_value.parser,
				value: { key: key, value: ScopeLayout.with_name_given(parsed_value.value, key) },
			})
		} else if ParserBasics.is_punct(after, "(") {
			# `this` in an object's method is not a class's instance.
			parameters = Parser.parameter_list({ ..after, receiver: NoReceiver })?
			definition = Parser.function_body(
				parameters.parser,
				{
					name: key,
					parameters: parameters.value,
					at: site,
					before: after.functions,
				},
			)?
			Ok({
				parser: { ..definition.parser, receiver: receiver },
				value: { key: key, value: Function(Box.box(definition.value)) },
			})
		} else {
			match current.kind {
				Name(text) => {
					if ParserBasics.is_reserved(text) {
						Err(
							ParserBasics.fault_here(
								parser,
								"`${text}` is a reserved word, not a name",
							),
						)
					} else {
						Ok({
							parser: after,
							value: { key: text, value: Name(text, Unresolved, site) },
						})
					}
				}
				_ => ParserBasics.refusal_here(after, ColonExpected)
			}
		}
	}
}
