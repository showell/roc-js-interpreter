## This module holds what every part of KavaScript's reader shares: the
## reader's state (`State`: where it is in the tokens, the edits each output
## mode makes, and the facts the static rules judge), the names it meets and
## the part of the program each stands in (`Use`), and the small readings
## over tokens: the token here, a fault here, a span's text on one line.
##
## **THE READER WRITES TWO LISTS OF EDITS AS IT GOES,** one a mode: `strip`
## takes every addition out, and `checked` writes the checks in. Each is
## applied to the program's own text (Edits), so the bytes no addition
## touches are copied as they were.
import js.Lexer
import Edits
import KavaChecks
import KavaCostSize
import KavaTokens
import KavaTypes

KavaState :: [].{

	## Which code a name stands in: ordinary code, a ghost's code, or a
	## clause (a contract, an invariant, a cost), which may read ghosts and
	## whose text moves in a checked build.
	Code : [Ordinary, Ghostly, Clausal]

	## What the code does with a name where it stands.
	Role : [
		Read,
		# `a = ...`
		Assigned,
		# `a += ...`, `a++`, `--a`
		Updated,
		Bound,
		# `x.a`, read
		Field,
		# `x.a = ...`, `x.a += ...`
		FieldWritten,
		# `{ a }`, which reads `a`
		Shorthand,
		# `own a`, handed over
		Handed,
	]

	Use : {
		name : Str,
		index : U64,
		line : U64,
		column : U64,
		role : KavaState.Role,
		code : KavaState.Code,
	}

	## A span of tokens, by index: a loop from its keyword past its body,
	## or a function's body.
	Stretch : { first : U64, past : U64 }

	## A `return` of the function being read: its keyword's bytes, the end
	## of its value (the keyword's end for none), where the statement ends
	## (past its `;`, when it has one) and the token after it.
	ReturnSite : {
		keyword_start : U64,
		keyword_end : U64,
		returned : [Valued, Bare],
		ending : [Semicolon(U64), NoSemicolon(U64)],
		next_token : U64,
	}

	State : {
		src : List(U8),
		tokens : List(KavaTokens.Spanned),
		at : U64,
		file : Str,
		code : KavaState.Code,
		strip_edits : List(Edits.Edit),
		checked_edits : List(Edits.Edit),
		# Each typed arrow's expression body wrapped in a block for its checks
		# (`{ const result = (` and `); ... return result; }`), in the order
		# read, innermost first: checked mode writes each wrap's opening before every other
		# edit at its byte and its end after every other, since the wrap holds
		# the whole body, a trap's call that starts or ends it included.
		body_wraps : List({ opened : Edits.Edit, ended : Edits.Edit }),
		uses : List(KavaState.Use),
		# Each use of the name `result`, apart, so the rule that keeps it for
		# a function's checks reads these alone
		# (KavaReaderFunctions.result_kept_apart), not every use at every
		# function.
		results_named : List(KavaState.Use),
		# Each `const`'s name, by the token that binds it.
		constants : List(U64),
		# The names `ghost let` and `ghost const` bind.
		ghost_names : List(Str),
		ghost_fields : List(Str),
		loops : List(KavaState.Stretch),
		bodies : List(KavaState.Stretch),
		# The returns of each function being read, innermost last.
		frames : List(List(KavaState.ReturnSite)),
		olds : U64,
		# Each `cost` clause, as written.
		carried : List({ text : Str, line : U64 }),
		# What counted mode counts (KavaCost): each loop of ordinary code, by
		# its body, and each call, spread and string growth it charges.
		loop_bodies : List(KavaState.LoopBody),
		sites : List(KavaState.ChargedSite),
		# Each function's `cost` claim, with where its body opens and closes,
		# and the line of each loop's, which isn't checked yet.
		cost_claims : List(KavaState.Costed),
		loop_claims : List(U64),
		# The `size name(n) { ... }` generators, by the function each sizes.
		sizes : List(Str),
		# Each generator's strip edits: its keyword's token, the deletion of
		# the whole, and the deletions inside it that the whole stands for,
		# so the tree checked mode's edge guards are found on can keep its
		# body (KavaOwnership.edge_tree_of).
		size_cuts : List({ keyword : U64, whole : Edits.Edit, inner : List(Edits.Edit) }),
		# Each ghost statement's deletions (KavaState.ghost_cut), and every
		# strip edit inside a ghost, which the ghost's deletion stands for, so
		# that tree can keep a ghost statement's code as a checked build does.
		ghost_statements : List({ whole : Edits.Edit, word : Edits.Edit }),
		ghost_strip_edits : List(Edits.Edit),
		# Each `function name(...) { ... }` declared, by its body's tokens, which
		# the static cost check (KavaCostCheck) summarizes for its callers.
		functions : List(
			{
				name : Str,
				first : U64,
				past : U64,
			},
		),
		# Each function's body by its tokens, and whether the function is typed
		# (it writes a result type): a call inside an untyped one's body is
		# where untyped code reaches typed code.
		bodies_typed : List(KavaState.TypedBody),
		# Each declared function's typed parameters, by their place in its
		# parameter list: what checked mode guards at a call from untyped code
		# (KavaChecks.edge_wrapper), each a test of `subject` and the words
		# its failure says.
		edge_guards : List(KavaState.EdgeGuarded),
		# The ownership rules' facts (KavaOwnershipTypes.Facts): each name
		# `own let` or `own const` declares, by its token; each function's
		# parameters' holds, by the token its function starts at as the
		# subset's parser places it; and each argument written `own`, `lent` or
		# `inout`, by its first token after the word.
		owned_declared : List({ index : U64, fixed : Bool }),
		parameter_holds : List(KavaState.ParameterHolds),
		argument_holds : List({ index : U64, hold : KavaState.Hold }),
		# Each addition read whose enforcement isn't built yet, by its first
		# token, which KavaRules.enforced_only refuses (kava/README.md, "The
		# principles"): a type, `requires`, `ensures`, `invariant` and a loop's
		# `cost`.
		drafted : List({ what : Str, index : U64 }),
		contracts : KavaState.Contracts,
		# Each function with a `requires` or an `ensures`, which KavaContracts
		# proves (in `Proved` mode).
		contracted_functions : List(KavaState.Contracted),
		# The typing pass's facts (KavaTyping): each typed `let` or `const`, by
		# its name's token, and each function with a typed parameter or result,
		# by the token its function starts at as the subset's parser places it.
		typed_names : List(
			{
				index : U64,
				shape : KavaTypes.Shape,
				text : Str,
			},
		),
		signatures : List(KavaState.TypedFunction),
		# Each typed parameter, by its name's token, for what the typing pass
		# hands on (`KavaTypingProved.Proved`'s bindings).
		typed_parameters : List({ index : U64, shape : KavaTypes.Shape }),
		# Each class's declared field, `balance: number = 0;`: its class, its
		# name's token, its type, and its initializer's tokens (none when
		# `first` is `past`). Its name and value are cut from the tree alone
		# (`tree_cuts`), since the subset has no fields; node runs them as
		# JavaScript's own class fields.
		typed_fields : List(
			{
				class_name : Str,
				index : U64,
				shape : KavaTypes.Shape,
				initializer : KavaState.Stretch,
			},
		),
		tree_cuts : List(Edits.Edit),
		# The program's type aliases, each resolved (KavaTypingAliases), and
		# the token each declaration starts at, scanned before any statement
		# is read so that an alias may be named anywhere in the file.
		aliases : List(KavaTypes.Alias),
		alias_starts : List(U64),
		# Each top-level `expect e;`, by its keyword's token and the token past
		# its statement (KavaReader.expect_statement).
		expects : List(KavaState.Expected),
	}

	## A top-level `expect e;`: its keyword's token, the token past its `;`,
	## and its span. The passes read `e;` in its place
	## (KavaOwnership.tree_of), strip and checked modes erase it whole
	## (`expect_statements`), and so do the compilers' trees.
	Expected : {
		keyword : U64,
		past : U64,
		span : KavaState.ExpectSpan,
	}

	## An expect's span, the one home of where it lies, read once
	## (KavaReader.expect_statement): half-open, from its keyword's first
	## byte up to the byte past its `;` (`start`, `end`), and those two
	## bounds as places (`first`, `past`), for the passes that place what
	## they find by line and column.
	ExpectSpan : {
		start : U64,
		end : U64,
		first : { line : U64, column : U64 },
		past : { line : U64, column : U64 },
	}

	## A function's types: each parameter's, in order, whether it is a rest
	## (`...xs`), and its result's.
	TypedFunction : {
		site : U64,
		parameters : List(KavaState.TypedParameter),
		result : [Typed(KavaTypes.Shape, Str), Void, Untyped],
	}

	## A typed function's parameter: its name, its type, and whether it is a
	## rest (`...xs`).
	TypedParameter : {
		name : Str,
		shape : [Typed(KavaTypes.Shape, Str), Untyped],
		rest : Bool,
	}

	## How a parameter or an argument is held: plainly, handed over (`own`),
	## lent (`lent`), or lent for change (`inout`).
	Hold : [Shared, Owned, Lent, InOut]

	## A function's parameters' holds, by the token its function starts at
	## as the subset's parser places it.
	ParameterHolds : { site : U64, holds : List(KavaState.ParameterHold) }

	## A parameter's name and how it is held.
	ParameterHold : { name : Str, hold : KavaState.Hold }

	## A loop's body, by its tokens, and the line of the loop's keyword.
	LoopBody : {
		line : U64,
		first : U64,
		past : U64,
	}

	## A place counted mode charges, by its token: a call of a method the cost
	## table names, a `...` spread, or a string grown by name, `s += e` as a
	## statement (`Grown`) or `s = s + e` (`GrownBy`, at the second `s`).
	ChargedSite : {
		index : U64,
		kind : [
			Called(Str),
			Spread,
			Grown(Str),
			GrownBy(Str),
		],
	}

	## A function's body by its tokens, and whether the function is typed.
	TypedBody : {
		first : U64,
		past : U64,
		typed : Bool,
	}

	## A declared function's guards at a call from untyped code: each typed
	## parameter's place in its list, its test, and what its failure says.
	EdgeGuarded : {
		name : Str,
		# The token its declaration starts at, as its signature's `site`.
		site : U64,
		guards : List(
			{
				position : U64,
				test : Str,
				what : Str,
				line : U64,
			},
		),
	}

	## A cost clause, `cost constant` or a class over a size, `cost
	## linear(size)`; its `cost` keyword's token, and that token's line and
	## column. `constant` has no size.
	Claim : {
		over : [Constant, Over({ class : KavaState.SizedClass, size : KavaCostSize.ClaimSize })],
		token : U64,
		line : U64,
		column : U64,
	}

	## The class of a claim over a size, whose code, the expression the claim
	## is over, is read at the function's entry (KavaCostSize). `Cubic`'s enforcement isn't
	## built: the reader marks it drafted and KavaRules.enforced_only refuses it.
	SizedClass : [Logarithmic, Linear, Linearithmic, Quadratic, Cubic]

	## A function's cost claim: its name ("" for none), and the bytes just
	## inside its body's `{` and at its `}`; an arrow whose body is an
	## expression has none (`Unframed`). What the function is, its
	## parameters and whether it says its result's type go with it, for
	## KavaRules.claims_measured.
	Costed : {
		name : Str,
		claim : KavaState.Claim,
		body : [Framed({ open : U64, close : U64 }), Unframed],
		kind : KavaState.FunctionKind,
		parameters : List(KavaChecks.Parameter),
		result_said : Bool,
		# The name a function expression is given (`const f = function`),
		# "" for none: no claim is measured by it, but a fault names it.
		bound_to : Str,
	}

	## What a function is: one written with `function`, a method of a class
	## or an object, a class's constructor, or an arrow.
	FunctionKind : [Function, Method, Constructor, Arrow]

	## A program to read: its bytes, its tokens, and the file it came from,
	## as its messages name it.
	Source : {
		src : List(U8),
		tokens : List(KavaTokens.Spanned),
		file : Str,
		contracts : KavaState.Contracts,
	}

	## How a function's `requires` and `ensures` are held: proved statically
	## (KavaContracts), each erased from both modes' text, or (the drafts
	## harness alone) written as checked mode's guards, refused unenforced.
	Contracts : [Proved, Guarded]

	## A `requires` or an `ensures` to prove: its expression as written, on
	## one line, and its keyword's token.
	ProvedClause : {
		word : [Requires, Ensures],
		text : Str,
		at : U64,
	}

	## A function whose contract KavaContracts proves: the token it starts
	## at as the subset's parser places it, its name ("" for none), its
	## parameters' names and types, and its clauses.
	Contracted : {
		site : U64,
		name : Str,
		parameters : List({ name : Str, shape : [Typed(KavaTypes.Shape, Str), Untyped] }),
		clauses : List(KavaState.ProvedClause),
	}

	start_of : KavaState.Source -> KavaState.State
	start_of = |source| {
		src: source.src,
		tokens: source.tokens,
		at: 0,
		file: source.file,
		code: Ordinary,
		strip_edits: [],
		checked_edits: [],
		body_wraps: [],
		uses: [],
		results_named: [],
		constants: [],
		ghost_names: [],
		ghost_fields: [],
		loops: [],
		bodies: [],
		frames: [],
		olds: 0,
		carried: [],
		loop_bodies: [],
		sites: [],
		cost_claims: [],
		loop_claims: [],
		sizes: [],
		size_cuts: [],
		ghost_statements: [],
		ghost_strip_edits: [],
		functions: [],
		bodies_typed: [],
		edge_guards: [],
		owned_declared: [],
		parameter_holds: [],
		argument_holds: [],
		drafted: [],
		contracts: source.contracts,
		contracted_functions: [],
		typed_names: [],
		signatures: [],
		typed_parameters: [],
		typed_fields: [],
		tree_cuts: [],
		aliases: [],
		alias_starts: [],
		expects: [],
	}

	# ---- tokens ----------------------------------------------------------------

	token_at : KavaState.State, U64 -> KavaTokens.Spanned
	token_at = |reader, index| match reader.tokens.get(index) {
		Ok(found) => found
		Err(OutOfBounds) => {
			why = "KavaState.token_at: the tokens end with an end token"
			reader.tokens.last() ?? crash why
		}
	}

	token : KavaState.State -> KavaTokens.Spanned
	token = |reader| KavaState.token_at(reader, reader.at)

	next_token : KavaState.State -> KavaTokens.Spanned
	next_token = |reader| KavaState.token_at(reader, reader.at + 1)

	## The token before the reader's place, or the first token at the start.
	previous_token : KavaState.State -> KavaTokens.Spanned
	previous_token = |reader| KavaState.token_at(reader, reader.at.minus_saturated(1))

	advance : KavaState.State -> KavaState.State
	advance = |reader|
		if KavaState.token(reader).kind == End {
			reader
		} else {
			{ ..reader, at: reader.at + 1 }
		}

	is_punct : KavaState.State, Str -> Bool
	is_punct = |reader, text| KavaState.token(reader).kind == Punct(text)

	is_word : KavaState.State, Str -> Bool
	is_word = |reader, text| KavaState.token(reader).kind == Name(text)

	is_closer : Lexer.TokenKind -> Bool
	is_closer = |kind| match kind {
		Punct(")") => True
		Punct("]") => True
		Punct("}") => True
		End => True
		TemplateMiddle(_) => True
		TemplateTail(_) => True
		_ => False
	}

	## Whether the next token stands on the same line as the reader's.
	is_next_on_line : KavaState.State -> Bool
	is_next_on_line = |reader| {
		next = KavaState.next_token(reader)
		next.before == SameLine and next.kind != End
	}

	fault_here : KavaState.State, Str -> Lexer.Fault
	fault_here = |reader, why| {
		current = KavaState.token(reader)
		{
			why: why,
			line: current.line,
			column: current.column,
		}
	}

	expect_punct : KavaState.State, Str -> Try(KavaState.State, Lexer.Fault)
	expect_punct = |reader, text|
		if KavaState.is_punct(reader, text) {
			Ok(KavaState.advance(reader))
		} else {
			Err(
				KavaState.fault_here(
					reader,
					"expected `${text}`, found ${KavaState.spelling(reader, reader.at)}",
				),
			)
		}

	## A token as a message names it.
	spelling : KavaState.State, U64 -> Str
	spelling = |reader, index| match KavaState.token_at(reader, index).kind {
		End => "the end of the program"
		_ => "`${KavaState.one_line(reader, { first: index, past: index + 1 })}`"
	}

	## The index past the bracket that closes the one at `index`.
	past_closing : KavaState.State, U64 -> U64
	past_closing = |reader, index| {
		var $depth = 0
		var $at = index
		var $done = False
		while !$done {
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
			$at = $at + 1
			if $depth == 0 or kind == End {
				$done = True
			}
		}
		$at
	}

	# ---- text ------------------------------------------------------------------

	## The tokens `first` up to `past` as one line: each token's own text, a
	## space between two that had space or a line between them.
	one_line : KavaState.State, KavaState.Stretch -> Str
	one_line = |reader, stretch| {
		first = stretch.first
		past = stretch.past
		var $out = []
		var $at = first
		while $at < past {
			here = KavaState.token_at(reader, $at)
			if $at > first and here.start > KavaState.token_at(reader, $at - 1).end {
				$out = $out.append(' ')
			}
			$out = List.concat(
				$out,
				reader.src.sublist({ start: here.start, len: here.end - here.start }),
			)
			$at = $at + 1
		}
		Str.from_utf8($out) ?? crash "KavaState.one_line: tokens hold whole characters"
	}

	# ---- recording -------------------------------------------------------------

	## The reader with edits for each mode. Inside a ghost, strip mode's edits
	## are left out, since the ghost's own deletion covers them; inside a
	## clause both are, since a clause's text is deleted and written again
	## whole.
	with_edits : KavaState.State,
	{
		strip_edits : List(Edits.Edit),
		checked_edits : List(Edits.Edit),
	} -> KavaState.State
	with_edits = |reader, edits| match reader.code {
		Ordinary => {
			..reader,
			strip_edits: List.concat(reader.strip_edits, edits.strip_edits),
			checked_edits: List.concat(reader.checked_edits, edits.checked_edits),
		}
		Ghostly => {
			..reader,
			checked_edits: List.concat(reader.checked_edits, edits.checked_edits),
			ghost_strip_edits: List.concat(reader.ghost_strip_edits, edits.strip_edits),
		}
		Clausal => reader
	}

	## The reader with the tokens `first` up to `past` deleted in both modes,
	## with the spaces before them.
	deleted_in_both : KavaState.State, KavaState.Stretch -> KavaState.State
	deleted_in_both = |reader, stretch| {
		start = KavaState.token_at(reader, stretch.first).start
		end = KavaState.token_at(reader, stretch.past - 1).end
		cut = Edits.deletion(
			reader.src,
			{
				start: start,
				end: end,
				side: SpacesBefore,
			},
		)
		KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [cut] })
	}

	## Whether a place lies inside an expect's span.
	is_place_inside : KavaState.ExpectSpan, { line : U64, column : U64 } -> Bool
	is_place_inside = |span, at| {
		{ first, past, .. } = span
		is_after = at.line > first.line or (at.line == first.line and at.column >= first.column)
		is_before = at.line < past.line or (at.line == past.line and at.column < past.column)
		is_after and is_before
	}

	## Each `expect` statement deleted whole, each line kept where it was.
	expect_statements : KavaState.State -> List(Edits.Edit)
	expect_statements = |reader| reader.expects.map(
		|expected| Edits.deletion(
			reader.src,
			{
				start: expected.span.start,
				end: expected.span.end,
				side: SpacesAfter,
			},
		),
	)

	## The reader having met the name at a token, doing `role` with it.
	with_use : KavaState.State,
	{
		index : U64,
		name : Str,
		role : KavaState.Role,
	} -> KavaState.State
	with_use = |reader, meeting| {
		here = KavaState.token_at(reader, meeting.index)
		met = {
			name: meeting.name,
			index: meeting.index,
			line: here.line,
			column: here.column,
			role: meeting.role,
			code: reader.code,
		}
		if met.name == "result" {
			{
				..reader,
				uses: reader.uses.append(met),
				results_named: reader.results_named.append(met),
			}
		} else {
			{ ..reader, uses: reader.uses.append(met) }
		}
	}

	## The reader reading `code`'s code from `reader`'s and back.
	with_code : KavaState.State, KavaState.Code -> KavaState.State
	with_code = |reader, code| { ..reader, code: code }

	## The reader with the ghost from `keyword` to the reader's place deleted
	## whole in strip mode, and its `ghost` alone in a checked build.
	ghost_deleted : KavaState.State, KavaTokens.Spanned -> KavaState.State
	ghost_deleted = |reader, keyword| {
		{ whole, word } = KavaState.ghost_cut(reader, keyword)
		KavaState.with_edits(reader, { strip_edits: [whole], checked_edits: [word] })
	}

	## A ghost statement's deletions, as `ghost_deleted` makes them, recorded
	## for KavaOwnership.edge_tree_of (`ghost_statements`).
	ghost_statement_deleted : KavaState.State, KavaTokens.Spanned -> KavaState.State
	ghost_statement_deleted = |reader, keyword| {
		deleted = KavaState.ghost_deleted(reader, keyword)
		{ ..deleted, ghost_statements: deleted.ghost_statements.append(KavaState.ghost_cut(reader, keyword)) }
	}

	## The deletions of the ghost from `keyword` to the reader's place: the
	## whole, strip mode's, and its `ghost` alone, a checked build's.
	ghost_cut : KavaState.State, KavaTokens.Spanned -> { whole : Edits.Edit, word : Edits.Edit }
	ghost_cut = |reader, keyword| {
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
		{ whole, word }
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
}
