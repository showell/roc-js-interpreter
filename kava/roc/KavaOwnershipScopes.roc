## This module holds what a scope or a function declares before the
## ownership rules (KavaOwnership.roc) walk it: the scope's number, its
## owned names and declared functions, a function's held parameters, and
## the items a loop or a callback is lent.
import js.Ast
import js.Lexer
import KavaOwnershipTypes
import KavaOwnershipPaths
import KavaOwnershipNames
import KavaOwnershipHolds

KavaOwnershipScopes :: [].{

	## A parameter's hold where its function's holds say none: shared.
	shared_hold : Str -> KavaOwnershipTypes.Held
	shared_hold = |name| { name: name, hold: Shared }

	## The flow inside a new scope, and the scope's number.
	scope_entered : KavaOwnershipTypes.Flow -> { flow : KavaOwnershipTypes.Flow, serial : U64 }
	scope_entered = |flow| {
		# The flow is taken apart before its parts change, so each has one
		# owner and changes in place (QUADRATIC.md, entry 12).
		{ path, gathered, walk } = flow
		serial = gathered.serial + 1
		inside = {
			path,
			gathered: { ..gathered, serial: serial },
			walk: { ..walk, scopes: walk.scopes.append(serial) },
		}
		{ flow: inside, serial: serial }
	}

	## The flow with a scope's owned declarations tracked and its declared
	## functions' holds known, before its first statement.
	hoisted_flow : {
		codes : List(Ast.Statement),
		flow : KavaOwnershipTypes.Flow,
	} -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	hoisted_flow = |{ codes, flow }| {
		var $flow = flow
		for each in codes {
			match each {
				Declare(_, declarators) => {
					for declarator in declarators {
						match declarator.pattern {
							Leaf(ToName(name, slot, at)) => {
								$flow = KavaOwnershipScopes.owned_declared(
									{
										name,
										slot,
										at,
										count: declarators.len(),
										init: declarator.init,
									},
									$flow,
								)?
								match declarator.init {
									Initialized(Function(definition)) => {
										known = { name, slot, definition: definition.unbox() }
										$flow = KavaOwnershipScopes.callee_known(known, $flow)
									}
									_ => {}
								}
							}
							_ => {}
						}
					}
				}
				FunctionDeclaration(definition, slot) => {
					known = { name: definition.unbox().name, slot, definition: definition.unbox() }
					$flow = KavaOwnershipScopes.callee_known(known, $flow)
				}
				_ => {}
			}
		}
		Ok($flow)
	}

	## The flow with a declared name tracked as owned when `own let` or
	## `own const` declared it, of `count` declarators: its type the declared
	## one, or a string's or a number's when a literal starts it.
	owned_declared : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		count : U64,
		init : Ast.Init,
	},
	KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	owned_declared = |declaring, flow| {
		{ name, slot, at, count, init } = declaring
		is_here = |fact| KavaOwnershipTypes.is_place(at, { line: fact.line, column: fact.column })
		match flow.walk.facts.owned.find_first(is_here) {
			Ok(fact) => {
				if count > 1 {
					return Err(
						KavaOwnershipNames.fault_at(
							at,
							"`own let` and `own const` declare one name",
						),
					)
				}
				mode = if fact.fixed {
					OwnedConst
				} else {
					Owned
				}
				shape = match (fact.shape, init) {
					(Typed(declared), _) => Typed(declared)
					(Untyped, Initialized(Text(_))) => Typed(Text)
					(Untyped, Initialized(Template(_, _, _))) => Typed(Text)
					(Untyped, Initialized(Number(_, _))) => Typed(Number)
					(Untyped, _) => Untyped
				}
				Ok(KavaOwnershipNames.declared_in({ name, slot, mode, shape }, flow))
			}
			Err(NotFound) => Ok(flow)
		}
	}

	## The flow knowing a function's parameters' holds, by the variable that
	## names it: the reader's, or plain for each.
	callee_known : {
		name : Str,
		slot : Ast.Slot,
		definition : Ast.FunctionDefinition,
	},
	KavaOwnershipTypes.Flow -> KavaOwnershipTypes.Flow
	callee_known = |known, flow| {
		at = known.definition.at
		is_here = |fact| KavaOwnershipTypes.is_place(at, { line: fact.line, column: fact.column })
		holds = match flow.walk.facts.parameters.find_first(is_here) {
			Ok(fact) => fact.holds
			Err(NotFound) => known.definition.parameters.map(KavaOwnershipScopes.shared_hold)
		}
		match KavaOwnershipNames.variable_of(flow.walk, known.slot) {
			Ok(variable) => {
				callee = {
					variable: variable,
					name: known.name,
					holds: holds,
				}
				# The flow is taken apart and the Dict taken out of what it
				# gathered before the Dict grows, so it has one owner and grows
				# in place: read while the flow still held it, it was copied at
				# every function a scope declares (QUADRATIC.md, entry 12).
				{ path, gathered, walk } = flow
				callees = gathered.callees
				emptied = { ..gathered, callees: Dict.empty() }
				{
					path,
					gathered: { ..emptied, callees: callees.insert(variable, callee) },
					walk,
				}
			}
			Err(Unplaced) => flow
		}
	}

	## The path with each held parameter of a function tracked, its scope
	## numbered `serial`.
	parameters_tracked : {
		definition : Ast.FunctionDefinition,
		holds : List(KavaOwnershipTypes.Held),
		shapes : List(KavaOwnershipTypes.ParameterTyping),
		serial : U64,
		lent_items : KavaOwnershipTypes.Items,
	},
	KavaOwnershipTypes.Path -> KavaOwnershipTypes.Path
	parameters_tracked = |function, path| {
		var $path = path
		var $number = 0
		holds = if function.holds.is_empty() {
			function.definition.parameters.map(KavaOwnershipScopes.shared_hold)
		} else {
			function.holds
		}
		for held in holds {
			declared = match function.shapes.find_first(|typed| typed.name == held.name) {
				Ok(typed) => typed.shape
				Err(NotFound) => Untyped
			}
			(mode, shape) = match (held.hold, function.lent_items) {
				(Shared, Items(visited)) if visited.numbers.contains($number) => (
					Part(visited.container),
					visited.shape,
				)
				(Shared, _) => (Plain, declared)
				(Owned, _) => (Owned, declared)
				(Lent, _) => (LentParameter, declared)
				(InOut, _) => (InOut, declared)
			}
			match (mode, KavaOwnershipScopes.parameter_index(function.definition, $number)) {
				(Plain, _) => {}
				(_, Ok(index)) => {
					tracked = {
						variable: { scope: function.serial, index: index },
						name: held.name,
						mode: mode,
						status: Live,
						owner: function.serial,
						shape: shape,
					}
					$path = KavaOwnershipPaths.with_tracked($path, tracked)
				}
				(_, Err(NoName)) => {}
			}
			$number = $number + 1
		}
		$path
	}

	## The place in a function's scope of its parameter numbered `number`,
	## when that parameter is a name.
	parameter_index : Ast.FunctionDefinition, U64 -> Try(U64, [NoName])
	parameter_index = |definition, number| match definition.binding {
		Plain =>
			if number < definition.parameters.len() {
				Ok(number)
			} else {
				Err(NoName)
			}
		Patterned({ items, rest }) => {
			leaf = match items.get(number) {
				Ok(item) => item.pattern
				Err(OutOfBounds) =>
					match rest {
						RestOf(inner) if number == items.len() => inner
						_ => return Err(NoName)
					}
			}
			match leaf {
				Leaf(
					ToName(
						_,
						Local({ hops, index }),
						_,
					),
				) if hops == 0 => Ok(index)
				_ => Err(NoName)
			}
		}
	}

	## A pattern's names declared as items lent by `container`, each of the
	## type it takes apart of `shape`, but those that are values.
	items_declared : {
		code : Ast.Pattern,
		container : KavaOwnershipTypes.Container,
		shape : KavaOwnershipTypes.Typing,
	},
	KavaOwnershipTypes.Flow -> KavaOwnershipTypes.Flow
	items_declared = |{ code, container, shape }, flow| match code {
		Leaf(ToName(name, slot, _)) =>
			if KavaOwnershipHolds.is_value(shape) {
				flow
			} else {
				KavaOwnershipNames.declared_in(
					{
						name,
						slot,
						mode: Part(container),
						shape,
					},
					flow,
				)
			}
		Leaf(_) => flow
		ArrayPattern(items, rest) => {
			inner_shape = KavaOwnershipHolds.reached_shape(shape, Item)
			var $flow = flow
			for item in items {
				match item {
					Item(inner, _) => {
						taken = { code: inner, container, shape: inner_shape }
						$flow = KavaOwnershipScopes.items_declared(taken, $flow)
					}
					Hole => {}
				}
			}
			match rest {
				RestOf(inner) => KavaOwnershipScopes.items_declared(
					{ code: inner, container, shape: Untyped },
					$flow,
				)
				NoRest => $flow
			}
		}
		ObjectPattern(properties, rest) => {
			var $flow = flow
			for property in properties {
				field = KavaOwnershipHolds.reached_shape(shape, Field(property.key))
				taken = { code: property.pattern, container, shape: field }
				$flow = KavaOwnershipScopes.items_declared(taken, $flow)
			}
			match rest {
				RestOf(inner) => KavaOwnershipScopes.items_declared(
					{ code: inner, container, shape: Untyped },
					$flow,
				)
				NoRest => $flow
			}
		}
	}
}
