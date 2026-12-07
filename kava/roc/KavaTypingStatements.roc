## This module holds the type rules' (KavaTyping.roc) walk over statements
## and blocks, each scope entered and left.
import KavaTypingDeclarations
import KavaTypingExpressions
import KavaTypingSweep
import js.Ast

KavaTypingStatements :: [].{
	block : KavaTypingSweep.Sweep, Ast.Block -> KavaTypingSweep.Sweep
	block = |walk, code| match code.scoping {
		Scoped(_) => {
			# The scopes are read before the walk goes in, so nothing keeps
			# the outer walk alive while the inner one grows its tables
			# (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTypingStatements.statements(
				KavaTypingSweep.scope_entered(walk),
				code.statements,
			)
			KavaTypingSweep.scope_left(inside, outer_scopes)
		}
		Unscoped => KavaTypingStatements.statements(walk, code.statements)
	}

	## Whether a loop's head binds one plain name, `for (const x of ...)`.
	is_plain_name : Ast.Pattern -> Bool
	is_plain_name = |pattern| match pattern {
		Leaf(ToName(_, _, _)) => True
		_ => False
	}

	## The statements in order, the functions they declare bound first (a
	## declaration is hoisted).
	statements : KavaTypingSweep.Sweep, List(Ast.Statement) -> KavaTypingSweep.Sweep
	statements = |walk, codes| {
		outer_pending = walk.pending_declarations
		var $walk = walk
		for each in codes {
			match each {
				FunctionDeclaration(boxed, slot) => {
					definition = boxed.unbox()
					match KavaTypingSweep.variable_of($walk, slot) {
						Ok(variable) => {
							signature = {
								..KavaTypingSweep.signature_at($walk, definition.at),
								name: definition.name,
							}
							$walk = KavaTypingSweep.bound(
								KavaTypingSweep.with_closure_maker(
									$walk,
									{ variable, signature, definition },
								),
								{
									variable,
									name: definition.name,
									binding: Callable(signature),
								},
							)
						}
						Err(Unplaced) => {}
					}
				}
				Declare(_, declarators) => {
					for declarator in declarators {
						match declarator.pattern {
							Leaf(ToName(_, slot, at)) =>
								match KavaTypingSweep.variable_of($walk, slot) {
									Ok(variable) => {
										pending = $walk.pending_declarations.insert(variable, at)
										$walk = { ..$walk, pending_declarations: pending }
									}
									Err(Unplaced) => {}
								}
							_ => {}
						}
					}
				}
				_ => {}
			}
		}
		for each in codes {
			$walk = KavaTypingStatements.statement($walk, each)
		}
		{ ..$walk, pending_declarations: outer_pending }
	}

	statement : KavaTypingSweep.Sweep, Ast.Statement -> KavaTypingSweep.Sweep
	statement = |walk, code| match code {
		Expression(value) => {
			(typed, known) = KavaTypingExpressions.free_type(walk, value)
			KavaTypingDeclarations.expect_held(typed, { code: value, known })
		}
		Declare(binding, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = KavaTypingDeclarations.declaration($walk, { binding, declarator })
				$walk = match declarator.pattern {
					Leaf(ToName(_, slot, _)) =>
						match KavaTypingSweep.variable_of($walk, slot) {
							Ok(variable) => {
								..$walk,
								pending_declarations: $walk.pending_declarations.remove(variable),
							}
							Err(Unplaced) => $walk
						}
					_ => $walk
				}
			}
			$walk
		}
		FunctionDeclaration(boxed, _) => KavaTypingSweep.function(walk, boxed.unbox())
		If(test, yes, no) => {
			tested = KavaTypingExpressions.free_type(walk, test).0
			KavaTypingStatements.statement(KavaTypingStatements.statement(tested, yes), no)
		}
		While(loop) => KavaTypingStatements.statement(
			KavaTypingExpressions.free_type(walk, loop.test).0,
			loop.body,
		)
		For(loop) => {
			# Read before the walk goes in (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTypingSweep.scope_entered(walk)
			started = KavaTypingStatements.statement(inside, loop.init)
			tested = match loop.test {
				Tested(test) => KavaTypingExpressions.free_type(started, test).0
				Always => started
			}
			stepped_on = match loop.update {
				Updated(each_update) => KavaTypingExpressions.free_type(tested, each_update).0
				NoUpdate => tested
			}
			KavaTypingSweep.scope_left(
				KavaTypingStatements.statement(stepped_on, loop.body),
				outer_scopes,
			)
		}
		ForOf(loop) => {
			(iterated, known) = KavaTypingDeclarations.iterated_item(walk, loop.iterable)
			inside = KavaTypingSweep.scope_entered(iterated)
			named = match (known, loop.pattern) {
				(Declared(Items(item)), Leaf(ToName(name, slot, at))) =>
					match KavaTypingSweep.variable_of(inside, slot) {
						Ok(variable) => KavaTypingSweep.bound(
							KavaTypingSweep.with_declared(inside, { at, variable }),
							{ variable, name, binding: Typed(item) },
						)
						Err(Unplaced) => inside
					}
				# A typed Map's entry, `[key, value]`, each name typed by the Map's.
				(
					Declared(Keyed(key_type, value_type)),
					ArrayPattern(
						[
							Item(Leaf(ToName(key_name, key_slot, key_at)), NoDefault),
							Item(Leaf(ToName(value_name, value_slot, value_at)), NoDefault),
						],
						NoRest,
					),
				) => {
					keyed = KavaTypingDeclarations.typed_name(
						inside,
						{
							name: key_name,
							slot: key_slot,
							at: key_at,
							shape: key_type,
						},
					)
					KavaTypingDeclarations.typed_name(
						keyed,
						{
							name: value_name,
							slot: value_slot,
							at: value_at,
							shape: value_type,
						},
					)
				}
				(Declared(Items(item)), pattern) => KavaTypingExpressions.take_apart(
					inside,
					{
						pattern,
						shape: item,
						at: loop.at,
						head: LoopHead,
					},
				)
				(_, pattern) => {
					why = match (known, loop.iterable) {
						# Rows written in the head and taken apart: no array type of one
						# scalar holds them.
						(_, ArrayLit(_, _)) if !KavaTypingStatements.is_plain_name(pattern) =>
							LoopHeadRows
						(_, ArrayLit(_, _)) => LoopHeadItem
						# A typed Map's entry taken apart further than `[key, value]`.
						(Declared(Keyed(_, _)), _) => EntryTakenApart
						_ => UnknownItem
					}
					KavaTypingExpressions.pattern_unknown(inside, { pattern, why })
				}
			}
			defaulted = KavaTypingExpressions.pattern_defaults_held(named, loop.pattern)
			KavaTypingSweep.scope_left(
				KavaTypingStatements.statement(defaulted, loop.body),
				walk.scopes,
			)
		}
		BlockStatement(inner) => KavaTypingStatements.block(walk, inner)
		Return(value) => KavaTypingDeclarations.check_return(walk, value)
		Throw(value, at) if KavaTypingSweep.is_typed_code(walk) => KavaTypingSweep.with_refusal(
			KavaTypingExpressions.free_type(walk, value).0,
			{
				at,
				why: Str.join_with(
					[
						"`throw` is refused in typed KavaScript, since a typed program catches ",
						"nothing: return a value that says what went wrong, ",
						"or let a trap stop the program",
					],
					"",
				),
			},
		)
		Throw(value, at) => KavaTypingDeclarations.thrown_held(walk, { thrown: value, at })
		Try({ handler, .. }) if KavaTypingSweep.is_typed_code(walk) => KavaTypingSweep.with_refusal(
			walk,
			{
				at: match handler {
					Caught(clause) => clause.at
					Uncaught => walk.here
				},
				why: Str.concat(
					"`try` is refused in typed KavaScript, since a trap can't be caught: ",
					"return a value that says what went wrong, and test it where it is called",
				),
			},
		)
		Try({ block: tried, handler, finalizer }) => {
			after_try = KavaTypingStatements.block(walk, tried)
			after_catch = match handler {
				Caught(clause) =>
					match clause.parameter {
						Bound(pattern) => {
							outer_scopes = after_try.scopes
							inside = KavaTypingSweep.scope_entered(after_try)
							named = KavaTypingExpressions.pattern_defaults_held(
								KavaTypingExpressions.pattern_unknown(
									inside,
									{ pattern: pattern, why: Caught },
								),
								pattern,
							)
							KavaTypingSweep.scope_left(
								KavaTypingStatements.block(named, clause.body),
								outer_scopes,
							)
						}
						Unbound => KavaTypingStatements.block(after_try, clause.body)
					}
				Uncaught => after_try
			}
			match finalizer {
				Finally(final_block) => KavaTypingStatements.block(after_catch, final_block)
				NoFinally => after_catch
			}
		}
		Switch(switch) => {
			compared = KavaTypingExpressions.free_type(walk, switch.discriminant).0
			inside = match switch.scoping {
				Scoped(_) => KavaTypingSweep.scope_entered(compared)
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(test) => KavaTypingExpressions.free_type($walk, test).0
					Otherwise => $walk
				}
				$walk = KavaTypingStatements.statements($walk, each.statements)
			}
			KavaTypingSweep.scope_left($walk, compared.scopes)
		}
		Labelled(_, body) => KavaTypingStatements.statement(walk, body)
		_ => walk
	}
}
