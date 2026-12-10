## This module holds the type rules' walk (KavaTyping.roc) as state: the
## `Sweep`, and its operations: the table of variables and their bindings,
## the scopes, the signatures it has met, the refusals and traps it
## collects, and a function body deferred.
import KavaClasses
import KavaTypes
import KavaTypingProved
import KavaTypingShapes
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTypingSweep :: [].{
	Sweep : {
		facts : KavaTypingTypes.TypedPlaces,
		bindings : KavaTypingTypes.Table,
		scopes : List(U64),
		serial : U64,
		results : List(
			{
				name : Str,
				role : [Comparator, Written],
				result : [Typed(KavaTypes.Shape), Void, Untyped],
			},
		),
		faults : List(KavaTypingTypes.Finding(Lexer.Fault)),
		# The coercion check's faults (KavaCoercions.roc), reported only when
		# no other rule refuses: an older rule names the fix more precisely.
		coercion_faults : List(KavaTypingTypes.Finding(Lexer.Fault)),
		# The types a callback takes from its place: a sort's comparator's two
		# items and its number, by the comparator's place.
		placed : Dict(Ast.Where, KavaTypingTypes.FunctionTypes),
		traps : List(KavaTypingTypes.Finding(KavaTypingProved.Trap)),
		here : Ast.Where,
		# The class whose table or constructor is being walked, whose
		# functions are its methods, not values; "" outside one.
		in_class : Str,
		# What the walk hands on (`KavaTypingProved.Proved`): each named local's
		# declaring place and variable, whose type the table holds at the walk's
		# end; each operation's type; each function's.
		declared : List((Ast.Where, KavaTypingTypes.Variable)),
		# Each named local's declaring place, by its variable.
		declared_places : Dict(KavaTypingTypes.Variable, Ast.Where),
		expressions : Dict(KavaTypingProved.Site, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTypingProved.Signature),
		# The `let`s and `const`s (a class's among them) of the statements
		# being walked, in this function, whose declarations the walk hasn't
		# met yet: a read of one runs before it, where JavaScript throws.
		pending_declarations : Dict(KavaTypingTypes.Variable, Ast.Where),
		# The places of the `expect`s the walk met.
		expects_met : List(Ast.Where),
		# The function bodies met in the body being walked, to walk at its end.
		deferred_bodies : List(KavaTypingTypes.Deferred),
		# The bodies walked so far, by number, each with its findings.
		bodies : Dict(U64, KavaTypingTypes.BodyFound),
		bodies_met : U64,
		# The typed numbers given to each local that starts as an integer literal.
		literal_given : Dict(KavaTypingTypes.Variable, KavaTypingTypes.LiteralGiven),
		# The local a write's value is being typed for, when it starts as an
		# integer literal: a read of it there is the literal it holds.
		literal_target : [Target(KavaTypingTypes.Variable), NoTarget],
		# The functions with no result type that return a closure
		# (`KavaTypingSyntax.returns_closure`), by their variable: a call of one
		# gives a function value, which no type names yet.
		closure_makers : Set(KavaTypingTypes.Variable),
	}

	## The walk with the function `variable` names kept as a closure's
	## maker when it has no result type and returns a closure.
	with_closure_maker : KavaTypingSweep.Sweep,
	{
		variable : KavaTypingTypes.Variable,
		signature : KavaTypingTypes.FunctionTypes,
		definition : Ast.FunctionDefinition,
	} -> KavaTypingSweep.Sweep
	with_closure_maker = |walk, { variable, signature, definition }|
		if signature.result == Untyped and KavaTypingSyntax.returns_closure(definition.statements) {
			{ ..walk, closure_makers: walk.closure_makers.insert(variable) }
		} else {
			walk
		}

	## The walk with a named local's declaring place kept.
	with_declared : KavaTypingSweep.Sweep,
	{
		at : Ast.Where,
		variable : KavaTypingTypes.Variable,
	} -> KavaTypingSweep.Sweep
	with_declared = |walk, { at, variable }| {
		..walk,
		declared: walk.declared.append((at, variable)),
		declared_places: walk.declared_places.insert(variable, at),
	}

	## The walk with an operation's type kept, when the type is proved.
	with_expression : KavaTypingSweep.Sweep,
	{
		site : KavaTypingProved.Site,
		known : KavaTypingTypes.Known,
	} -> KavaTypingSweep.Sweep
	with_expression = |walk, { site, known }| {
		proved = match known {
			Declared(shape) => Ok(shape)
			Plain(shape) => Ok(shape)
			_ => Err(Unproved)
		}
		match proved {
			Ok(shape) => { ..walk, expressions: walk.expressions.insert(site, shape) }
			_ => walk
		}
	}

	variable_of : KavaTypingSweep.Sweep, Ast.Slot -> Try(KavaTypingTypes.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaTypingSweep.variable_of: a local's scope is among the sweep's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	binding_of : KavaTypingSweep.Sweep, KavaTypingTypes.Variable -> KavaTypingTypes.Binding
	binding_of = |walk, variable| match walk.bindings.get(variable) {
		Ok(entry) => entry.binding
		Err(KeyNotFound) => Local(Unassigned)
	}

	## The walk with a variable's binding set, as its declaration sets it,
	## once: an untyped local's type is its initializer's, for its whole life.
	bound : KavaTypingSweep.Sweep, KavaTypingTypes.VariableType -> KavaTypingSweep.Sweep
	bound = |walk, entry| { ..walk, bindings: walk.bindings.insert(entry.variable, entry) }

	write_rule : KavaTypingTypes.Binding -> KavaTypingTypes.WriteRule
	write_rule = |binding| match binding {
		Typed(scalar) => Held(scalar)
		Local(Declared(scalar)) => Held(scalar)
		Local(Plain(scalar)) if KavaTypingShapes.is_changeable(scalar) => Inferred(scalar)
		Local(Plain(scalar)) => Held(scalar)
		Local(Literal) => StartsAsLiteral
		Local(_) => Free
		_ => NotLocal
	}

	with_refusal : KavaTypingSweep.Sweep, { at : Ast.Where, why : Str } -> KavaTypingSweep.Sweep
	with_refusal = |walk, { at, why }| {
		..walk,
		faults: walk.faults.append(
			Met({
				why: "type: ${why}",
				line: at.line,
				column: at.column,
			}),
		),
	}

	## The walk with a refusal whose words say their own kind (an arity's,
	## KavaCoercions.count_fault).
	with_said_refusal : KavaTypingSweep.Sweep,
	{
		at : Ast.Where,
		why : Str,
	} -> KavaTypingSweep.Sweep
	with_said_refusal = |walk, { at, why }| {
		..walk,
		faults: walk.faults.append(Met({ why, line: at.line, column: at.column })),
	}

	## The walk with the coercion check's refusal, kept apart from the
	## other rules' so that theirs is reported first.
	with_coercion_refusal : KavaTypingSweep.Sweep,
	{
		at : Ast.Where,
		why : Str,
	} -> KavaTypingSweep.Sweep
	with_coercion_refusal = |walk, { at, why }| {
		fault = {
			why: "type: ${why}",
			line: at.line,
			column: at.column,
		}
		{ ..walk, coercion_faults: walk.coercion_faults.append(Met(fault)) }
	}

	with_trap : KavaTypingSweep.Sweep, KavaTypingProved.Trap -> KavaTypingSweep.Sweep
	with_trap = |walk, trap| { ..walk, traps: walk.traps.append(Met(trap)) }

	scope_entered : KavaTypingSweep.Sweep -> KavaTypingSweep.Sweep
	scope_entered = |walk| {
		serial = walk.serial + 1
		{
			..walk,
			serial: serial,
			scopes: walk.scopes.append(serial),
		}
	}

	scope_left : KavaTypingSweep.Sweep, List(U64) -> KavaTypingSweep.Sweep
	scope_left = |walk, scopes| { ..walk, scopes: scopes }

	signature_at : KavaTypingSweep.Sweep, Ast.Where -> KavaTypingTypes.FunctionTypes
	signature_at = |walk, at| match walk.facts.signatures.get(at) {
		Ok(signature) => signature
		Err(KeyNotFound) => { name: "", parameters: [], result: Untyped }
	}

	## Whether the code walked is typed: the body of a typed function, or
	## the top level of a program that writes a type anywhere. Typed code has
	## no exceptions: a fault it meets is a trap that ends the program
	## (general policy; the campfire port uses none). An untyped function
	## may still catch what a checked build's guards throw.
	is_typed_code : KavaTypingSweep.Sweep -> Bool
	is_typed_code = |walk| match walk.results.last() {
		Ok({ result: Untyped, .. }) => False
		Ok(_) => True
		Err(ListWasEmpty) => walk.facts.names.len() > 0 or walk.facts.signatures.len() > 0
	}

	has_typed_parameter : KavaTypingTypes.FunctionTypes -> Bool
	has_typed_parameter = |signature| {
		is_typed = |parameter| parameter.scalar != Untyped
		signature.parameters.any(is_typed)
	}

	## A function met: its body is walked at the end of the function body (or the
	## program) it is written in (`KavaTypingFunctions.deferred_walked`), since it
	## runs when it is called, not where it is written; by then the walk has met
	## every declaration it can see. Its findings stand here, in the order they
	## report in.
	function : KavaTypingSweep.Sweep, Ast.FunctionDefinition -> KavaTypingSweep.Sweep
	function = |walk, definition| {
		number = walk.bodies_met
		met = {
			number,
			definition,
			scopes: walk.scopes,
			results: walk.results,
			here: walk.here,
			in_class: walk.in_class,
		}
		{
			..walk,
			bodies_met: number + 1,
			deferred_bodies: walk.deferred_bodies.append(met),
			faults: walk.faults.append(Body(number)),
			coercion_faults: walk.coercion_faults.append(Body(number)),
			traps: walk.traps.append(Body(number)),
		}
	}

	## Whether the program declares a typed class of the name.
	is_typed_class : KavaTypingSweep.Sweep, Str -> Bool
	is_typed_class = |walk, class_name| match KavaClasses.class_named(
		walk.facts.classes,
		class_name,
	) {
		Ok(class) => class.typed
		Err(NotFound) => False
	}

	## A typed class's constructor's types: none for a class that writes
	## none, whose instance its parent's constructor makes.
	constructor_of : KavaTypingSweep.Sweep, Str -> KavaTypingTypes.FunctionTypes
	constructor_of = |walk, class_name| match KavaClasses.class_named(
		walk.facts.classes,
		class_name,
	) {
		Ok({ constructor: Written(at), .. }) => KavaTypingSweep.signature_at(walk, at)
		Ok({ parent, .. }) if parent != "" => KavaTypingSweep.constructor_of(walk, parent)
		_ => { name: "", parameters: [], result: Untyped }
	}

	## Whether the coercion check holds the code walked: a typed function's
	## body and every function written inside one, so a closure inherits
	## its function's types, or the top level of a typed program.
	is_held_code : KavaTypingSweep.Sweep -> Bool
	is_held_code = |walk| {
		is_typed = |entry| entry.result != Untyped
		if walk.results.is_empty() {
			KavaTypingSweep.is_typed_code(walk)
		} else {
			walk.results.any(is_typed)
		}
	}

	## The walk with no `ArrayLit` site for `code` when it is an array written
	## out: a place that only reads its items (a Set's source, a spread's)
	## keeps no array, so the literal is made as an untyped one is.
	without_consumed_site : KavaTypingSweep.Sweep, Ast.Expression -> KavaTypingSweep.Sweep
	without_consumed_site = |walk, code|
		match code {
			ArrayLit(_, at) => {
				..walk,
				expressions: walk.expressions.remove({ node: ArrayLit, at }),
			}
			_ => walk
		}
}
