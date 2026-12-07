## This module holds the type rules' (KavaTyping.roc) declarations and the
## statements that hold a value to a type: a `let` or `const`, a `return`, a
## `throw`, an `expect`, a loop's item, and a function's parameter defaults.
import KavaState
import KavaTypes
import KavaTypingExpressions
import KavaTypingLocals
import KavaTypingReasons
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast

KavaTypingDeclarations :: [].{

	## A top-level expression statement that is an `expect`'s, held to be a
	## boolean, and its `expect` met: the statement whose place lies in an
	## `expect`'s, at the top level (not a function's statement inside it).
	expect_held : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		known : KavaTypingTypes.Known,
	} -> KavaTypingSweep.Sweep
	expect_held = |walk, { code, known }| {
		if walk.facts.expects.is_empty() or !walk.results.is_empty() {
			return walk
		}
		# An expression the tree doesn't place is no expect's here: the unmet
		# expect is reported at its own span's place (`KavaTyping.found_in`).
		at = match KavaTypingSyntax.first_place(code) {
			Ok(place) => place
			Err(Unplaced) => return walk
		}
		match walk.facts.expects.find_first(|span| KavaState.is_place_inside(span, at)) {
			Ok(span) => {
				met = { ..walk, expects_met: walk.expects_met.append(span.first) }
				is_boolean = known == Declared(Boolean) or known == Plain(Boolean)
				if is_boolean {
					met
				} else {
					text = KavaTypingSyntax.text_of(code)
					what = KavaTypingReasons.description(known)
					claim = "an `expect` states a boolean"
					why = "${claim}, and `${text}` is ${what}: compare it (`===`)"
					KavaTypingSweep.with_refusal(met, { at, why })
				}
			}
			Err(NotFound) => walk
		}
	}

	## A name a loop's pattern declares, bound to its proved type.
	typed_name : KavaTypingSweep.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		shape : KavaTypes.Shape,
	} -> KavaTypingSweep.Sweep
	typed_name = |walk, { name, slot, at, shape }| match KavaTypingSweep.variable_of(walk, slot) {
		Ok(variable) => KavaTypingSweep.bound(
			KavaTypingSweep.with_declared(walk, { at, variable }),
			{ variable, name, binding: Typed(shape) },
		)
		Err(Unplaced) => walk
	}

	## A `let`'s or a `const`'s declarator.
	declaration : KavaTypingSweep.Sweep,
	{
		binding : Ast.Binding,
		declarator : Ast.Declarator,
	} -> KavaTypingSweep.Sweep
	declaration = |walk, { binding, declarator }| {
		here = KavaTypingDeclarations.name_declared(
			{ ..walk, here: declarator.at },
			declarator.pattern,
		)
		match declarator.pattern {
			Leaf(ToName(name, slot, at)) => {
				variable = match KavaTypingSweep.variable_of(here, slot) {
					Ok(found) => found
					Err(Unplaced) => {
						return match declarator.init {
							# F23: a name Resolve doesn't place has no type.
							Initialized(value) => KavaTypingExpressions.default_kept(
								here,
								{ defaulted: value, place: FreeName(name) },
							)
							Uninitialized => here
						}
					}
				}
				match here.facts.names.get(at) {
					Ok(scalar) => {
						typed = KavaTypingSweep.bound(
							here,
							{ variable, name, binding: Typed(scalar) },
						)
						match declarator.init {
							Initialized(value) => KavaTypingExpressions.held_to(
								typed,
								{ code: value, place: "`${name}`", scalar },
							)
							Uninitialized => KavaTypingSweep.with_refusal(
								typed,
								{
									at: at,
									why: Str.concat(
										"`${name}` is ${KavaTypingShapes.name_of(scalar)}, ",
										"and it has no value: write `= <a value>`",
									),
								},
							)
						}
					}
					Err(KeyNotFound) =>
						match declarator.init {
							# A class's table and constructor: its methods, walked
							# with the class's `this`.
							Initialized(init) if KavaTypingSyntax.is_class_part(name) => {
								table_name = name.drop_prefix("#methods ")
								class_name = table_name.drop_prefix("#construct ")
								walked = KavaTypingExpressions.free_type(
									{ ..here, in_class: class_name },
									init,
								).0
								part = KavaTypingShapes.unknown(name, ClassPart)
								KavaTypingSweep.bound(
									{ ..walked, in_class: "" },
									{ variable, name, binding: Local(part) },
								)
							}
							Initialized(Function(boxed)) if binding == Const => {
								definition = boxed.unbox()
								signature = {
									..KavaTypingSweep.signature_at(here, definition.at),
									name: name,
								}
								callable = KavaTypingSweep.bound(
									KavaTypingSweep.with_closure_maker(
										here,
										{ variable, signature, definition },
									),
									{ variable, name, binding: Callable(signature) },
								)
								KavaTypingSweep.function(callable, definition)
							}
							Initialized(value) => {
								(after, known) = KavaTypingExpressions.free_type(here, value)
								KavaTypingSweep.bound(
									after,
									{ variable, name, binding: Local(known) },
								)
							}
							Uninitialized => KavaTypingSweep.bound(
								here,
								{ variable, name, binding: Local(Unassigned) },
							)
						}
				}
			}
			pattern => {
				named = match declarator.init {
					Initialized(value) => {
						(after, known) = KavaTypingExpressions.free_type(here, value)
						match known {
							Declared(shape) => KavaTypingExpressions.take_apart(
								after,
								{
									pattern,
									shape,
									at: declarator.at,
									head: Declaration,
								},
							)
							_ => KavaTypingExpressions.pattern_unknown(
								after,
								{ pattern, why: BoundByPattern },
							)
						}
					}
					Uninitialized => KavaTypingExpressions.pattern_unknown(
						here,
						{ pattern: pattern, why: BoundByPattern },
					)
				}
				KavaTypingExpressions.pattern_defaults_held(named, pattern)
			}
		}
	}

	## The walk with a declaration's name kept by its place, when it is one
	## name the sweep places.
	name_declared : KavaTypingSweep.Sweep, Ast.Pattern -> KavaTypingSweep.Sweep
	name_declared = |walk, pattern| match pattern {
		Leaf(ToName(_, slot, at)) =>
			match KavaTypingSweep.variable_of(walk, slot) {
				Ok(variable) => KavaTypingSweep.with_declared(walk, { at, variable })
				Err(Unplaced) => walk
			}
		_ => walk
	}

	## F15: a thrown value reaches whatever `catch` receives it, an untyped
	## name, so a changeable typed value is never thrown (adversary pass 1,
	## b10: `throw XS`, then `e[3] = 1` in the `catch`).
	thrown_held : KavaTypingSweep.Sweep,
	{
		thrown : Ast.Expression,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	thrown_held = |walk, { thrown, at }| {
		(after, known) = KavaTypingExpressions.free_type(walk, thrown)
		KavaTypingLocals.kept_typed(
			after,
			{
				known,
				text: KavaTypingSyntax.text_of(thrown),
				place: Thrown,
				at: KavaTypingSyntax.place_of(thrown, at),
			},
		)
	}

	## F6: each parameter's default, walked and held. A typed parameter's is
	## held to its type; an untyped one's may not be a changeable typed
	## value, which the parameter would hand to untyped code (adversary pass
	## 1, b07: `function u(a = XS) { a.length = 9 }`). The defaults inside a
	## parameter's pattern are F8's.
	parameter_defaults_held : KavaTypingSweep.Sweep,
	{
		binding : Ast.ParameterBinding,
		function_name : Str,
		typed : List({ name : Str, binding : KavaTypingTypes.Binding }),
	} -> KavaTypingSweep.Sweep
	parameter_defaults_held = |walk, { binding, function_name, typed }| match binding {
		Plain => walk
		Patterned({ items, rest }) => {
			var $walk = walk
			for item in items {
				$walk = match (item.default, item.pattern) {
					(Defaulted(value), Leaf(ToName(parameter, _, _))) => {
						found = typed.find_first(|each| each.name == parameter)
						match found {
							Ok({ binding: Typed(scalar), .. }) => KavaTypingExpressions.held_to(
								$walk,
								{ code: value, place: "`${parameter}`", scalar },
							)
							_ => KavaTypingExpressions.default_kept(
								$walk,
								{ defaulted: value, place: DefaultOf(function_name, parameter) },
							)
						}
					}
					(Defaulted(value), _) => KavaTypingExpressions.default_kept(
						$walk,
						{ defaulted: value, place: PatternDefault },
					)
					(NoDefault, _) => $walk
				}
				$walk = KavaTypingExpressions.pattern_defaults_held($walk, item.pattern)
			}
			match rest {
				RestOf(inner) => KavaTypingExpressions.pattern_defaults_held($walk, inner)
				NoRest => $walk
			}
		}
	}

	check_return : KavaTypingSweep.Sweep, Ast.Expression -> KavaTypingSweep.Sweep
	check_return = |walk, value| match walk.results.last() {
		Ok({ role: Comparator, result: Typed(scalar), .. }) => {
			(after, known) = KavaTypingExpressions.free_type(walk, value)
			# `sort` orders by the answer's sign, which an integer keeps whole:
			# an i64 is a safe integer, so a number holds it exactly.
			is_integer = match known {
				Declared(found) => KavaTypingShapes.is_integer(found)
				Plain(found) => KavaTypingShapes.is_integer(found)
				_ => False
			}
			if KavaTypingReasons.is_fit(known, scalar) or known == Literal or is_integer {
				after
			} else {
				text = KavaTypingSyntax.text_of(value)
				orders = "a comparator answers a number, which `sort` orders by,"
				not_one = "${orders} and `${text}` isn't one"
				why = "${not_one}: write `(a, b) => a - b`, or `a < b ? -1 : 1`"
				KavaTypingSweep.with_refusal(
					after,
					{ at: KavaTypingSyntax.place_of(value, walk.here), why },
				)
			}
		}
		Ok({ name, result: Typed(scalar), .. }) => {
			place = if name == "the function" {
				"the function's result"
			} else {
				"${name}'s result"
			}
			KavaTypingExpressions.held_to(walk, { code: value, place, scalar })
		}
		Ok({ name, result: Void, .. }) => match value {
			Undefined => walk
			_ => KavaTypingSweep.with_refusal(
				walk,
				{
					at: KavaTypingSyntax.place_of(value, walk.here),
					why: Str.concat(
						"${name}'s result is `void`, so a `return` gives no value: ",
						"write `return;`, or give ${name} its result's type",
					),
				},
			)
		}
		Ok({ name, .. }) => {
			(after, known) = KavaTypingExpressions.free_type(walk, value)
			at = KavaTypingSyntax.place_of(value, walk.here)
			place = ResultOf(name)
			KavaTypingLocals.kept_typed(
				after,
				{
					known,
					text: KavaTypingSyntax.text_of(value),
					place,
					at,
				},
			)
		}
		Err(ListWasEmpty) => KavaTypingExpressions.free_type(walk, value).0
	}

	## What a `for...of` walks, as an array of its items' type: a typed
	## array's items, a Set's, a Map's keys or values walked in place
	## (`for (const k of m.keys())`), a string's characters, each a string,
	## and the items of an inferred array
	## written in the loop's head (`for (const k of [n, 0])`), which nothing
	## else holds, so no untyped code changes it while the loop walks it.
	iterated_item : KavaTypingSweep.Sweep,
	Ast.Expression -> (
		KavaTypingSweep.Sweep,
		KavaTypingTypes.Known,
	)
	iterated_item = |walk, iterable| {
		is_written_here = match iterable {
			ArrayLit(_, _) => True
			_ => False
		}
		walked = match iterable {
			# `m.entries()` walks the Map itself.
			Call(Member(object, "entries", _), [], _) =>
				match KavaTypingExpressions.free_type(walk, object) {
					(
						after,
						Declared(Keyed(key_type, value_type)),
					) => Ok((after, Declared(Keyed(key_type, value_type))))
					_ => Err(Plain)
				}
			Call(Member(object, part, _), [], _) if part == "keys" or part == "values" =>
				match KavaTypingExpressions.free_type(walk, object) {
					(after, Declared(Keyed(key_type, value_type))) => {
						walked_type = if part == "keys" {
							key_type
						} else {
							value_type
						}
						Ok((after, Declared(Items(walked_type))))
					}
					_ => Err(Plain)
				}
			_ => Err(Plain)
		}
		match walked {
			Ok(found) => found
			Err(Plain) =>
				match KavaTypingExpressions.free_type(walk, iterable) {
					(after, Declared(Members(item_type))) => (after, Declared(Items(item_type)))
					(after, Plain(Items(item_type))) if is_written_here => {
						(after, Declared(Items(item_type)))
					}
					(after, Declared(Text)) => (after, Declared(Items(Text)))
					(after, Plain(Text)) => (after, Declared(Items(Text)))
					found => found
				}
		}
	}
}
