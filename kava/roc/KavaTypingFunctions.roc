## This module holds the type rules' (KavaTyping.roc) walk of the whole
## program and of each function body, walked where its writer's body ends.
import KavaTypes
import KavaTypingDeclarations
import KavaTypingShapes
import KavaTypingStatements
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast

KavaTypingFunctions :: [].{

	## The program walked once, each function body at the end of the body
	## (or the program) it is written in, where every declaration it can
	## see has been met.
	sweep_through : Ast.Program, KavaTypingTypes.TypedPlaces -> KavaTypingSweep.Sweep
	sweep_through = |tree, facts| {
		walk = {
			facts,
			bindings: Dict.empty(),
			scopes: [],
			serial: 0,
			results: [],
			faults: [],
			coercion_faults: [],
			placed: Dict.empty(),
			traps: [],
			here: { line: 1, column: 1 },
			in_class: "",
			declared: [],
			declared_places: Dict.empty(),
			expressions: Dict.empty(),
			signatures: Dict.empty(),
			pending_declarations: Dict.empty(),
			expects_met: [],
			deferred_bodies: [],
			bodies: Dict.empty(),
			bodies_met: 0,
			literal_given: Dict.empty(),
			literal_target: NoTarget,
			closure_makers: Set.empty(),
		}
		KavaTypingFunctions.deferred_walked(KavaTypingStatements.block(walk, tree))
	}

	## The walk with each function body met in the body just walked walked,
	## in the order they were met, each with what the walk held where it was
	## written, and its own bodies walked at its end in turn.
	deferred_walked : KavaTypingSweep.Sweep -> KavaTypingSweep.Sweep
	deferred_walked = |walk| {
		queue = walk.deferred_bodies
		var $walk = { ..walk, deferred_bodies: [] }
		for met in queue {
			outer = {
				scopes: $walk.scopes,
				results: $walk.results,
				here: $walk.here,
				in_class: $walk.in_class,
				faults: $walk.faults,
				coercion_faults: $walk.coercion_faults,
				traps: $walk.traps,
			}
			inside = {
				..$walk,
				scopes: met.scopes,
				results: met.results,
				here: met.here,
				in_class: met.in_class,
				faults: [],
				coercion_faults: [],
				traps: [],
			}
			walked = KavaTypingFunctions.deferred_walked(
				KavaTypingFunctions.function_walked(inside, met.definition),
			)
			found = {
				faults: walked.faults,
				coercion_faults: walked.coercion_faults,
				traps: walked.traps,
			}
			$walk = {
				..walked,
				scopes: outer.scopes,
				results: outer.results,
				here: outer.here,
				in_class: outer.in_class,
				faults: outer.faults,
				coercion_faults: outer.coercion_faults,
				traps: outer.traps,
				bodies: walked.bodies.insert(met.number, found),
			}
		}
		$walk
	}

	## A function's body walked: its parameters bound with their types, its
	## statements walked with its result's type, and its end refused when it
	## can be reached and the result is typed.
	function_walked : KavaTypingSweep.Sweep, Ast.FunctionDefinition -> KavaTypingSweep.Sweep
	function_walked = |walk, definition| {
		is_comparator = walk.placed.contains(definition.at)
		signature = match walk.placed.get(definition.at) {
			Ok(by_place) => by_place
			Err(KeyNotFound) => KavaTypingSweep.signature_at(walk, definition.at)
		}
		name = if is_comparator {
			KavaTypingSyntax.comparator_name
		} else if definition.name == "" {
			"the function"
		} else {
			"`${definition.name}`"
		}
		# A typed class's method or constructor has its `this`; a function
		# inside it is a value again.
		owner = walk.in_class
		is_owner_typed = KavaTypingSweep.is_typed_class(walk, owner)
		# What the function's end puts back is read before its body is
		# walked, so nothing keeps the outer walk alive while the inner one
		# grows its tables (QUADRATIC.md, entry 11).
		outer = {
			scopes: walk.scopes,
			here: walk.here,
			pending_declarations: walk.pending_declarations,
		}
		# A function's body runs when it is called, not where it is written,
		# so the reads before a declaration that are refused are its own.
		inside = {
			..KavaTypingSweep.scope_entered(walk),
			here: definition.at,
			in_class: "",
			pending_declarations: Dict.empty(),
		}
		serial = inside.serial
		var $walk = inside
		var $proofs = []
		var $bindings = []
		for parameter_name in definition.parameters {
			index = definition.names.find_first_index(|each| each == parameter_name) ?? 0
			variable = { scope: serial, index: index }
			typed = signature.parameters.find_first(|parameter| parameter.name == parameter_name)
			is_receiver = parameter_name == "this" and is_owner_typed
			binding = match typed {
				_ if is_receiver => Typed(Instance(owner))
				Ok({ scalar: Typed(scalar), .. }) => Typed(scalar)
				_ => Parameter
			}
			proof = match binding {
				Typed(shape) => Proved(shape)
				_ => Unknown
			}
			$proofs = $proofs.append({ name: parameter_name, proof })
			# A rest holds the array of its arguments, so its type is an array's.
			$walk = match typed {
				Ok({ scalar: Typed(Items(_)), rest: True, .. }) => $walk
				Ok({ scalar: Typed(scalar), rest: True, .. }) => {
					spelled = KavaTypes.spelling(scalar)
					from_here = "the arguments from its place on"
					held = "`...${parameter_name}` holds an array of ${from_here}"
					why = "${held}, and `${spelled}` is no array's type: type it `${spelled}[]`"
					KavaTypingSweep.with_refusal($walk, { at: definition.at, why })
				}
				_ => $walk
			}
			$walk = KavaTypingSweep.bound($walk, { variable, name: parameter_name, binding })
			$bindings = $bindings.append({ name: parameter_name, binding })
		}
		$walk = KavaTypingDeclarations.parameter_defaults_held(
			$walk,
			{
				binding: definition.binding,
				function_name: name,
				typed: $bindings,
			},
		)
		judged = {
			name: definition.name,
			parameters: $proofs,
			result: match signature.result {
				Typed(shape) => Proved(shape)
				_ => Unknown
			},
		}
		$walk = { ..$walk, signatures: $walk.signatures.insert(definition.at, judged) }
		results = $walk.results
		$walk = {
			..$walk,
			results: results.append({
				name,
				role: if (is_comparator) Comparator else Written,
				result: signature.result,
			}),
		}
		statements = definition.statements
		$walk = KavaTypingStatements.statements($walk, statements)
		$walk = match signature.result {
			Typed(scalar) if !KavaTypingSyntax.ends(statements) => KavaTypingSweep.with_refusal(
				$walk,
				{
					at: definition.at,
					why: Str.concat(
						"${name} can reach its end, which gives `undefined`, and its result is ",
						"${KavaTypingShapes.name_of(scalar)}: end each way with a `return`",
					),
				},
			)
			_ => $walk
		}
		{
			..KavaTypingSweep.scope_left($walk, outer.scopes),
			results: results,
			here: outer.here,
			in_class: owner,
			pending_declarations: outer.pending_declarations,
		}
	}
}
