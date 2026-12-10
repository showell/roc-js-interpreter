## This module holds KavaScript's type rules for its scalar types (`number`,
## `i32`, `i64`, `string`, `boolean`, `bigint`), judged on the program's tree
## as the ownership rules are (KavaOwnership.roc): the subset's parse of the
## program with every addition blanked out, each byte where it was, so the
## reader's typed places (`KavaState.typed_names` and `signatures`) land on
## the tree by line and column. kava/README.md's "The type rules" is the
## design; this is its core.
##
## **EACH EXPRESSION IS KNOWN OR UNKNOWN** (`KavaTypingTypes.Known`). A typed
## name, a conversion, a call of a declared function with a result type, and an
## operator on such values are `Declared`; a literal and a builtin's answer are
## `Plain`: they fit a place of their type, but plain arithmetic on them alone
## is JavaScript's own and held to nothing, so untyped code compiles as it does
## today. An integer literal (`Literal`) takes its type from its context: a
## typed place, or the other side of an operator. Anything else is `Unknown`,
## and an unknown value fits no typed place.
##
## **AN UNTYPED LOCAL HAS ITS INITIALIZER'S TYPE**, fixed where it is declared,
## and every later write is held to it (`KavaTypingSweep.write_rule`). A local
## that starts as an integer literal, is declared with no value, or is given a
## value of no known type has none: it fits no typed place, takes no typed
## array, and a typed number written to the first kind is refused
## (`KavaTypingLocals.literal_written`). So the program is walked once: each
## function body at the end of the body (or the program) it is written in
## (`KavaTypingSweep.function`), where every declaration it can see has been
## met, its findings reported where it is written (`KavaTypingTypes.Finding`).
##
## **AN INTEGER'S ARITHMETIC TRAPS** past its type's range, as Roc's does: each
## place found (`KavaTypingProved.Trap`) is written as a checked call in checked
## and counted builds (`KavaTypingEdits.checked_edits`), and strip mode writes
## the plain operators. The conversions `toI32`, `toI64`, `toNumber` and
## `divTrunc(a, b)` are kava's names, written as plain JavaScript by strip mode
## (`KavaTypingEdits.strip_edits`). js-x86 compiles each trap to throw what
## checked mode throws (kava/roc/KavaFacts.roc, x86/roc/TypedLowering.roc).
##
## **THE PARTS**, each module naming only those above it in this list:
## - KavaTypingProved: what the walk proved, which the compilers read.
## - KavaTypingTypes: the types the parts share.
## - KavaTypingShapes: the facts of a type and a number.
## - KavaTypingSyntax: what the tree is written as, read from it alone.
## - KavaTypingReasons: why a value fits no place, and its fix.
## - KavaTypingSweep: the walk's state and its operations.
## - KavaTypingLocals: an untyped local and the writes held to it.
## - KavaTypingReads: the expression walk's leaves.
## - KavaTypingArguments: operands and callbacks held at a call.
## - KavaTypingExpressions: the expression walk, one recursive group.
## - KavaTypingDeclarations: declarations, and the statements that hold a
##   value to a type.
## - KavaTypingStatements: statements and blocks.
## - KavaTypingFunctions: the whole program's walk and each function body's.
## - KavaTypingClasses: the checks of classes.
## - KavaTypingOperands, KavaTypingPatches, KavaTypingEdits: what the builds
##   write.
## - KavaTyping, here: the walk run and its findings reported in order.
import KavaState
import KavaTypes
import KavaTypingClasses
import KavaTypingFunctions
import KavaTypingLocals
import KavaTypingProved
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTyping :: [].{

	## Each `**`'s number literal operands as the source writes them, by the
	## operator's place (KavaTypingTypes.TypedPlaces' `power_literals`).
	power_literals : KavaState.State -> Dict(Ast.Where, { left : Str, right : Str })
	power_literals = |reader| {
		count = reader.tokens.len()
		kind_at = |index| KavaState.token_at(reader, index).kind
		literal_at = |index|
			match kind_at(index) {
				Number(_, _) => KavaState.one_line(reader, { first: index, past: index + 1 })
				_ => ""
			}
		var $found = Dict.empty()
		for index in 0..<count {
			token = KavaState.token_at(reader, index)
			if token.kind == Punct("**") and index > 0 and index + 1 < count {
				# The right operand's literal past its `(`s and its sign, the
				# left's before its `)`s: the tree holds `(2.0)` and `-2.0` as the
				# literal's value alone.
				var $right = index + 1
				is_opening = |at| kind_at(at) == Punct("(") or kind_at(at) == Punct("-")
				while $right + 1 < count and is_opening($right) {
					$right = $right + 1
				}
				var $left = index - 1
				while $left > 0 and kind_at($left) == Punct(")") {
					$left = $left - 1
				}
				texts = { left: literal_at($left), right: literal_at($right) }
				$found = $found.insert({ line: token.line, column: token.column }, texts)
			}
		}
		$found
	}

	## Whether the type rules judge the program: it writes a type, or calls
	## one of kava's conversions. One with neither is untyped, and its calls'
	## counts are KavaRules.arity_held's, judged by a global's name or a
	## known array's or string's kind.
	is_judged : KavaState.State -> Bool
	is_judged = |reader| {
		uses_conversion = reader.uses.any(|met| KavaTypingShapes.reserved.contains(met.name))
		has_types = !reader.typed_names.is_empty() or !reader.signatures.is_empty()
		has_types or !reader.typed_fields.is_empty() or uses_conversion
	}

	## The program's types judged: the traps found, or the first fault.
	found_in : KavaState.State,
	{
		tree : Ast.Program,
		written_methods : Set(Str),
	} -> Try(KavaTypingProved.Proved, Lexer.Fault)
	found_in = |reader, { tree, written_methods }| {
		for met in reader.uses {
			if met.role == Bound and KavaTypingShapes.reserved.contains(met.name) {
				forbidden = "a program may not declare it: rename it"
				return Err({
					why: "type: `${met.name}` is kava's own conversion: ${forbidden}",
					line: met.line,
					column: met.column,
				})
			}
		}
		if !KavaTyping.is_judged(reader) {
			# `**` is an integer power alone (LANGUAGE.md, 2.2), and a program
			# the type rules don't judge, with no types, holds no i32 and no
			# i64, not even a literal, which takes a type only from a typed
			# place. A judged program's `**` is the type rules'
			# (KavaTypingExpressions.operation); `Math`'s members are
			# KavaRules.math_held's.
			is_power = |token| token.kind == Punct("**") or token.kind == Punct("**=")
			return match reader.tokens.find_first(is_power) {
				Ok(power) => {
					untyped = "a program with no types holds no i32 or i64"
					allowed = KavaTypingSyntax.power_allowed
					Err({
						why: "type: this `**` isn't an integer power, since ${untyped}: ${allowed}",
						line: power.line,
						column: power.column,
					})
				}
				Err(NotFound) => Ok(KavaTypingProved.nothing_proved)
			}
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		is_scalar = |typed| KavaTypingShapes.scalar_of(typed.shape) != Untyped
		facts = {
			names: reader.typed_names.keep_if(is_scalar).map(
				|typed| {
					here = placed(typed.index)
					scalar = match KavaTypingShapes.scalar_of(typed.shape) {
						Typed(found) => found
						Untyped => Number
					}
					{
						line: here.line,
						column: here.column,
						scalar: scalar,
					}
				},
			),
			signatures: reader.signatures.map(
				|signature| {
					here = placed(signature.site)
					{
						line: here.line,
						column: here.column,
						signature: {
							name: "",
							parameters: signature.parameters.map(
								|parameter| {
									name: parameter.name,
									scalar: match parameter.shape {
										Typed(shape, _) => KavaTypingShapes.scalar_of(shape)
										Untyped => Untyped
									},
									rest: parameter.rest,
								},
							),
							result: match signature.result {
								Typed(shape, _) => match KavaTypingShapes.scalar_of(shape) {
									Typed(scalar) => Typed(scalar)
									Untyped => Untyped
								}
								Void => Void
								Untyped => Untyped
							},
						},
					}
				},
			),
		}
		classes = KavaTypingClasses.classes_checked(reader, { tree, facts })?
		typed_facts = {
			names: KavaTypingClasses.values_by_place(
				facts.names.map(|fact| ({ line: fact.line, column: fact.column }, fact.scalar)),
			),
			signatures: KavaTypingClasses.values_by_place(
				facts.signatures.map(
					|fact| ({ line: fact.line, column: fact.column }, fact.signature),
				),
			),
			classes,
			expects: reader.expects.map(|expected| expected.span),
			power_literals: KavaTyping.power_literals(reader),
			written_methods,
		}
		judged = KavaTypingFunctions.sweep_through(tree, typed_facts)
		in_order = |findings, { body_findings, given }| {
			KavaTyping.findings_in_order(findings, { bodies: judged.bodies, body_findings, given })
		}
		literal_faults = |variable| match judged.literal_given.get(variable) {
			Ok(numbers) => [KavaTypingLocals.literal_fault(numbers)]
			Err(KeyNotFound) => []
		}
		faults = in_order(
			judged.faults,
			{ body_findings: |body| body.faults, given: literal_faults },
		)
		coercion_faults = in_order(
			judged.coercion_faults,
			{ body_findings: |body| body.coercion_faults, given: |_| [] },
		)
		is_unmet = |span| !judged.expects_met.contains(span.first)
		unmet = typed_facts.expects.find_first(is_unmet).map_ok(
			|span| {
				why: "type: an `expect` states a comparison or a call, not a lone literal",
				line: span.first.line,
				column: span.first.column,
			},
		)
		reported = match faults.first() {
			Ok(fault) => Ok(fault)
			Err(ListWasEmpty) => match unmet {
				Ok(fault) => Ok(fault)
				Err(_) => coercion_faults.first()
			}
		}
		match reported {
			Ok(fault) => Err(fault)
			Err(ListWasEmpty) => {
				declared_fields = reader.typed_fields.map(|field| placed(field.index))
				var $bindings = KavaTyping.bindings_of(judged)
				for parameter in reader.typed_parameters {
					match KavaTypingShapes.scalar_of(parameter.shape) {
						Typed(proved) => {
							$bindings = $bindings.insert(placed(parameter.index), proved)
						}
						Untyped => {}
					}
				}
				# Each trap once, in the order it was first met. A trap is one
				# place's check, but an expression can be typed twice: `either`
				# types a literal operand again with the wanted type, and a
				# ternary of two literals is one, so `1 + (i % 2 === 0 ? 1 : 0)`
				# met its `%` twice, and the checked build wrote two
				# overlapping edits for it. Traps met so far are kept by their
				# place (a line and a column), so a trap is compared only with
				# those at its own place.
				var $at_place = Dict.empty()
				var $traps = []
				met = in_order(judged.traps, { body_findings: |body| body.traps, given: |_| [] })
				for trap in met {
					place = (trap.at.line, trap.at.column)
					here = $at_place.get(place) ?? []
					if !here.contains(trap) {
						# Let go of the place's list before it grows, so it isn't copied.
						$at_place = $at_place.insert(place, [])
						$at_place = $at_place.insert(place, here.append(trap))
						$traps = $traps.append(trap)
					}
				}
				Ok({
					traps: $traps,
					declared_fields,
					bindings: $bindings,
					expressions: judged.expressions,
					signatures: judged.signatures,
				})
			}
		}
	}

	## What the walk found, in the order a walk that met each function body
	## where it is written would have found it.
	findings_in_order : List(KavaTypingTypes.Finding(a)),
	{
		bodies : Dict(U64, KavaTypingTypes.BodyFound),
		body_findings : KavaTypingTypes.BodyFound -> List(KavaTypingTypes.Finding(a)),
		given : KavaTypingTypes.Variable -> List(a),
	} -> List(a)
	findings_in_order = |findings, { bodies, body_findings, given }| {
		var $all = []
		for each in findings {
			match each {
				Met(one) => {
					$all = $all.append(one)
				}
				Body(number) => {
					why = "KavaTyping.findings_in_order: each body met is walked"
					body = bodies.get(number) ?? crash why
					found = body_findings(body)
					inner = KavaTyping.findings_in_order(found, { bodies, body_findings, given })
					$all = List.concat($all, inner)
				}
				Given(variable) => {
					$all = List.concat($all, given(variable))
				}
			}
		}
		$all
	}

	## Each named local's proved type by its declaring place, from the table
	## at the walk's end: a typed name's, or its initializer's.
	bindings_of : KavaTypingSweep.Sweep -> Dict(Ast.Where, KavaTypes.Shape)
	bindings_of = |walk| {
		var $places = Dict.empty()
		for (at, variable) in walk.declared {
			proved = match walk.bindings.get(variable) {
				Ok({ binding: Typed(shape), .. }) => Ok(shape)
				Ok({ binding: Local(Declared(shape)), .. }) => Ok(shape)
				# An inferred array is no proved type: untyped code may change it.
				Ok({ binding: Local(Plain(shape)), .. }) => {
					if KavaTypingShapes.is_changeable(shape) {
						Err(Unproved)
					} else {
						Ok(shape)
					}
				}
				_ => Err(Unproved)
			}
			match proved {
				Ok(shape) => {
					$places = $places.insert(at, shape)
				}
				Err(Unproved) => {}
			}
		}
		$places
	}

	## Why js-x86 refuses the program: a class's declared field, whose value
	## isn't in the tree js-x86 compiles. (Its traps it compiles:
	## kava/roc/KavaFacts.roc, x86/roc/TypedLowering.roc.)
	compile_refusal : KavaTypingProved.Proved -> Try({}, Lexer.Fault)
	compile_refusal = |found| match found.declared_fields.first() {
		Ok(at) => Err({
			why: Str.concat(
				"a class's declared field isn't compiled yet: ",
				"its value isn't in the tree js-x86 compiles",
			),
			line: at.line,
			column: at.column,
		})
		Err(ListWasEmpty) => Ok({})
	}

	## A program with no declared field is one js-x86 compiles, traps and all.
	expect {
		trap = {
			at: { line: 3, column: 7 },
			kind: Overflow,
			scalar: Whole32,
		}
		KavaTyping.compile_refusal({ ..KavaTypingProved.nothing_proved, traps: [trap] }) == Ok({})
	}

	## A declared field is refused by js-x86 at its place, saying why.
	expect {
		why = Str.concat(
			"a class's declared field isn't compiled yet: ",
			"its value isn't in the tree js-x86 compiles",
		)
		KavaTyping.compile_refusal({
			..KavaTypingProved.nothing_proved,
			declared_fields: [{ line: 4, column: 3 }],
		}) == Err({ why, line: 4, column: 3 })
	}
}
