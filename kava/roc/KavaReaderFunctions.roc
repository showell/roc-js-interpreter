## This module holds the records a function's reading carries (where it
## stands, its clauses, its contract's parts, its costing) and the facts the
## reader hands on from it: its parameters' holds, the clauses KavaContracts
## proves, the `old(x)` locals its checks save, and the refusal of a
## variable named `result` where checks name the value returned so.
import js.Lexer
import Edits
import KavaChecks
import KavaState

KavaReaderFunctions :: [].{

	## What a function is, for its checks: a plain function, a class's
	## constructor, or a method its class's invariants hold after.
	Member : [Plain, Constructor, Method]

	## Where a function stands: what its checks hold it to, and its name, ""
	## for none, which a cost claim is measured by.
	Placing : {
		contract_of : KavaReaderFunctions.Member,
		kind : KavaState.FunctionKind,
		invariants : List(KavaChecks.Clause),
		name : Str,
		# The token the function starts at as the subset's parser places it:
		# `function`, a method's key, an arrow's first token.
		site : U64,
	}

	## The name an unnamed function expression is given by its declaration
	## (`const f = function (...)`), read from the two tokens before its
	## `function`; "" for any other function.
	bound_to : KavaState.State, KavaReaderFunctions.Placing -> Str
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

	## A function's contract, and its name, "" for none, and its cost claims,
	## for counted mode.
	Costing : {
		contract : KavaChecks.Contract,
		kind : KavaState.FunctionKind,
		bound_to : Str,
		name : Str,
		# The token the function starts at, as its signature's `site`: an
		# edge guard's declaration is found from it by binding.
		site : U64,
		claims : List(KavaState.Claim),
		# Whether an `ensures` KavaContracts proves names `result` here.
		proves_result : Bool,
	}

	## A function whose `requires` and `ensures` KavaContracts proves, as
	## read: the token it starts at as the subset's parser places it, its
	## name ("" for none), its parameters and its clauses.
	ProvedFunction : {
		site : U64,
		name : Str,
		parameters : List(KavaChecks.Parameter),
		clauses : List(KavaState.ProvedClause),
	}

	## The reader having met a function's `requires` and `ensures` in
	## `Proved` mode, recorded for KavaContracts.
	with_contracted : KavaState.State, KavaReaderFunctions.ProvedFunction -> KavaState.State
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
				why: KavaReaderFunctions.result_named,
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

	## A function's cost claims, for counted mode, its body `body`.
	cost_claims_of : KavaReaderFunctions.Costing,
	[
		Framed({ open : U64, close : U64 }),
		Unframed,
	] -> List(KavaState.Costed)
	cost_claims_of = |costing, body| {
		contract = costing.contract
		costing.claims.map(
			|claim| {
				name: costing.name,
				claim: claim,
				body: body,
				kind: costing.kind,
				parameters: contract.parameters,
				result_said: contract.result != Untyped,
				bound_to: costing.bound_to,
			},
		)
	}

	## The reader past a function's body, its tokens `stretch`: its frame
	## dropped, the body recorded with whether it is typed, and its cost
	## claims.
	with_body_closed : KavaState.State,
	{
		stretch : KavaState.Stretch,
		contract : KavaChecks.Contract,
		cost_claims : List(KavaState.Costed),
	} -> KavaState.State
	with_body_closed = |reader, closing| {
		..reader,
		frames: reader.frames.drop_last(1),
		bodies: reader.bodies.append(closing.stretch),
		bodies_typed: reader.bodies_typed.append({
			first: closing.stretch.first,
			past: closing.stretch.past,
			# Typed: it writes a result type, as every function with a typed
			# parameter does.
			typed: match closing.contract.result {
				Untyped => False
				_ => True
			},
		}),
		cost_claims: List.concat(reader.cost_claims, closing.cost_claims),
	}

	## The reader past a block body's `}`, its frame still open: the body
	## closed (`open` the byte after its `{`, `closing` its `}`'s start, its
	## tokens `stretch`), a declared function's name and edge guards recorded,
	## then its checks: those at its entry after the `{`, and those at its
	## ways out at each `return` and before the `}`.
	closed_body : KavaState.State,
	{
		costing : KavaReaderFunctions.Costing,
		open : U64,
		closing : U64,
		stretch : KavaState.Stretch,
	} -> Try(KavaState.State, Lexer.Fault)
	closed_body = |closed, { costing, open, closing, stretch }| {
		contract = costing.contract
		returns = closed.frames.last() ?? []
		claimed = KavaReaderFunctions.cost_claims_of(
			costing,
			Framed({ open: open, close: closing }),
		)
		declared = if costing.name == "" {
			closed.functions
		} else {
			closed.functions.append({
				name: costing.name,
				first: stretch.first,
				past: stretch.past,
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
			closed.edge_guards.append({ name: costing.name, site: costing.site, guards })
		}
		entered_contract = if costing.name == "" {
			contract
		} else {
			untyped = |parameter| { ..parameter, shape: Untyped }
			{ ..contract, parameters: contract.parameters.map(untyped) }
		}
		framed = {
			..KavaReaderFunctions.with_body_closed(
				closed,
				{ stretch, contract, cost_claims: claimed },
			),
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
			edits = List.concat(
				entered,
				KavaReaderFunctions.exit_edits(returns, { exits, closing, past: stretch.past }),
			)
			Ok(KavaState.with_edits(framed, { strip_edits: [], checked_edits: edits }))
		}
	}

	## A checked body's ways out: each `return`'s value held as `result` and
	## the `exits` checks run on it, and, when the body doesn't end in a
	## `return` (its token before `past`), the checks before its `}` at
	## `closing`.
	exit_edits : List(KavaState.ReturnSite),
	{
		exits : Str,
		closing : U64,
		past : U64,
	} -> List(Edits.Edit)
	exit_edits = |returns, { exits, closing, past }| {
		var $edits = []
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
				Semicolon(at) => $edits.append(Edits.insertion(at, " ${exits} return result; }"))
				NoSemicolon(at) => $edits.append(Edits.insertion(at, "; ${exits} return result; }"))
			}
		}
		ends_in_return = match returns.last() {
			Ok(site) => site.next_token == past
			Err(ListWasEmpty) => False
		}
		if ends_in_return {
			$edits
		} else {
			$edits.append(Edits.insertion(closing, "{ const result = undefined; ${exits} } "))
		}
	}
}
