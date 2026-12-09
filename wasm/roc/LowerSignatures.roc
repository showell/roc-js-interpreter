## This module is the wasm lowering's signatures (wasm/roc/Lower.roc):
## each code's parameters' and result's kinds, from kava's types
## (`typed_signatures`) and from its calls and returns, gathered by passes
## over every code until none changes (`signatures_of`), with the hints that
## name an empty array literal's items and the integers kava proves
## (`integer_signatures`).

import js.Ast
import js.Bytecode
import Fields
import kava.KavaTypes
import kava.KavaTypingProved
import x86.IntegerSlots
import LowerTypes
import LowerWalk
import LowerContext

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Gathered : LowerTypes.Gathered

Hint : LowerTypes.Hint

Kind : LowerTypes.Kind

Settled : LowerTypes.Settled

Shared : LowerTypes.Shared

Signature : LowerTypes.Signature

States : LowerTypes.States

Typed : LowerTypes.Typed

LowerSignatures :: [].{

	## The hints gathered, with an array of numbers for every empty literal no
	## push or store names, each mark resolved by the others: an array of
	## arrays' mark names its inner literal's site until then.
	settled_hints : Bytecode.Program, List(Hint) -> List(Hint)
	settled_hints = |program, gathered_hints| {
		var $hints = gathered_hints
		for index in 0..<program.codes.len() {
			ops = LowerTypes.item_at(program.codes, index).ops
			for at in 0..<ops.len() {
				match LowerTypes.item_at(ops, at) {
					MakeArray({ count: 0, at: _ }) => {
						site = { code: index, at }
						if !$hints.any(|each| each.site == site) {
							$hints = $hints.append({ site, held: Settled(Number) })
						}
					}
					_ => {}
				}
			}
		}
		for _ in 0..<($hints.len() + 1) {
			now = $hints
			$hints = now.map(|each| { ..each, held: Fields.apply_hints(each.held, now) })
		}
		$hints
	}

	## Each code's kinds from kava's signatures (KavaTypingProved.Proved's
	## `signatures`, by each function's definition, which the `MakeClosure`
	## that makes its code carries), each parameter and the result by
	## `signature_kind`.
	typed_signatures : Bytecode.Program,
	{
		signatures : Dict(Ast.Where, KavaTypingProved.Signature),
		words : Bool,
	} -> List(Typed)
	typed_signatures = |program, { signatures, words }| {
		var $places = Dict.empty()
		for code in program.codes {
			for instruction in code.ops {
				match instruction {
					MakeClosure({ code: made, definition, .. }) => {
						$places = $places.insert(made, definition.unbox().at)
					}
					_ => {}
				}
			}
		}
		program.codes.map_with_index(
			|code, index| {
				count = LowerContext.parameter_count(code)
				untyped = {
					parameters: List.repeat(Untyped, count),
					result: Untyped,
					wholes: [],
				}
				match $places.get(index) {
					Ok(at) =>
						match signatures.get(at) {
							Ok(signature) if signature.parameters.len() == count => {
								parameters: signature.parameters.map(
									|parameter| signature_kind(parameter.proof, words),
								),
								result: signature_kind(signature.result, words),
								wholes: signature.parameters
									.map_with_index(|parameter, slot| (parameter.proof, slot))
									.keep_oks(
										|(proof, slot)|
											whole_range(proof).map_ok(|range| { slot, range }),
									),
							}
							_ => untyped
						}
					Err(_) => untyped
				}
			},
		)
	}

	## The signatures gathered (`signatures_of`), each parameter kava's types
	## prove an `i32` or an `i64` (`Typed`'s `wholes`) made an `Integer` where
	## the slot is a plain variable: its wasm type is an `i64`, and every call
	## passes the raw integer. A result stays a number (a double) for now.
	integer_signatures : Bytecode.Program,
	{
		gathered : List(Signature),
		code_types : List(Typed),
		shared : Shared,
	} -> List(Signature)
	integer_signatures = |program, { gathered, code_types, shared }|
		gathered.map_with_index(
			|signature, index| {
				if index == program.main {
					return signature
				}
				code = LowerTypes.item_at(program.codes, index)
				integers = match code_types.get(index) {
					Ok(types) => types.wholes
					Err(_) => []
				}
				boxed = LowerContext.boxed_slots(LowerTypes.item_at(shared.slot_uses, index))
				parameters = signature.parameters.map_with_index(
					|kind, slot| {
						plain = IntegerSlots.is_plain_integer(code, { boxed, slot })
						if kind == Number and integers.any(|whole| whole.slot == slot) and plain {
							Integer
						} else {
							kind
						}
					},
				)
				{ ..signature, parameters }
			},
		)

	## Each code's signature, from the kinds its calls pass and its returns
	## answer: every parameter and result a number at first, then passes over
	## every code, each finding the kinds at its calls and its returns, until
	## no signature changes. A code that is refused in a pass, as one whose
	## parameter is still taken for a number may be, adds nothing to it; the
	## last lowering holds every call and return to the signatures, so a pass
	## bound that ends early never compiles a wrong one. The hints of empty
	## array literals (`found_hints`) are gathered beside them, an array's kind
	## naming its literal's site while they are, so a kind stays the same from
	## pass to pass as its literal's items are found.
	signatures_of : Bytecode.Program,
	{
		shared : Shared,
		code_types : List(Typed),
	} -> Try(Gathered, Str)
	signatures_of = |program, { shared, code_types }| {
		first = LowerContext.typed_over(
			program.codes.map(
				|code| {
					parameters: List.repeat(Number, LowerContext.parameter_count(code)),
					result: Number,
				},
			),
			code_types,
		)
		var $signatures = first
		var $hints = []
		# The last pass's signatures, hints and each code's states. Of what a pass
		# changes, a code's walk reads its own parameters (`states_of`'s frame,
		# `integer_slots`), the class constructors' (`instances`), the hints
		# (`array_made`) and the signatures of the codes it calls
		# (`called_codes`); with all of those the last pass's, every read is the
		# same, and so every step and the states, which it keeps.
		var $last = {
			signatures: first,
			hints: [],
			states: List.repeat(Unwalked, program.codes.len()),
		}
		for _ in 0..<(2 * program.codes.len() + 4) {
			constructors_kept = shared.classes.all(
				|class| {
					was = LowerTypes.item_at($last.signatures, class.construct).parameters
					was == LowerTypes.item_at($signatures, class.construct).parameters
				},
			)
			unchanged = constructors_kept and $last.hints == $hints
			last_signatures = $last.signatures
			var $found = first.map(
				|each| { parameters: each.parameters.map(|_| Unseen), result: Unseen },
			)
			var $found_hints = []
			var $walks = List.with_capacity(program.codes.len())
			for index in 0..<program.codes.len() {
				made = LowerContext.context_of(
					program,
					{
						index,
						shared: { ..shared, hints: $hints },
						signatures: $signatures,
						gathering: True,
					},
				)
				match made {
					Ok({ context, parameters }) => {
						had = LowerTypes.item_at(last_signatures, index).parameters
						own = had == context.signature.parameters
						walked = match LowerTypes.item_at($last.states, index) {
							Walked(earlier) if unchanged and own => {
								callees = LowerWalk.called_codes(context.code, earlier.states)
								same = callees.all(
									|callee| {
										was = LowerTypes.item_at(last_signatures, callee)
										was == LowerTypes.item_at(context.signatures, callee)
									},
								)
								if same {
									Ok(earlier)
								} else {
									LowerWalk.walked_states(context, parameters)
								}
							}
							_ => LowerWalk.walked_states(context, parameters)
						}
						$walks = match walked {
							Ok(walk) => $walks.append(Walked(walk))
							Err(_) => $walks.append(Unwalked)
						}
						match walked {
							Ok({ states, .. }) => {
								$found = found_signatures(
									context,
									{ index, states, earlier_finds: $found },
								)?
								$found_hints = typed_hints(
									context,
									{
										states,
										earlier_hints: found_hints(
											context,
											{ states, earlier_hints: $found_hints },
										),
									},
								)
							}
							Err(_) => {}
						}
					}
					Err(_) => {
						$walks = $walks.append(Unwalked)
					}
				}
			}
			found = $found.map(
				|each| {
					parameters: each.parameters.map(|seen| seen_or_number(seen)),
					result: seen_or_number(each.result),
				},
			)
			next = LowerContext.typed_over(found, code_types)
			if next == $signatures and $found_hints == $hints {
				return Ok({
					signatures: $signatures,
					hints: $hints,
					walks: $walks,
				})
			}
			$last = {
				signatures: $signatures,
				hints: $hints,
				states: $walks,
			}
			$signatures = next
			$hints = $found_hints
		}
		Ok({
			signatures: $signatures,
			hints: $hints,
			walks: List.repeat(Unwalked, program.codes.len()),
		})
	}
}

## The hints a code's pushes and stores onto an empty literal's array give,
## added to those found: the mark of what is put in, the first that isn't
## a number's winning, as a signature's kind does.
found_hints : Context, { states : States, earlier_hints : List(Hint) } -> List(Hint)
found_hints = |context, { states, earlier_hints }| {
	var $found = earlier_hints
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		put = match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
			(Seen(state), CallMethod({ name, site })) if name == "push" and site.count == 1 =>
				state.kinds.take_last(3)
			(Seen(state), SetIndex(_)) => state.kinds.take_last(3)
			_ => []
		}
		match put {
			[Array(Pending(site)), _, given] =>
				match LowerTypes.field_of_kind(given) {
					Ok(field) => {
						items = Settled(field)
						match $found.find_first(|each| each.site == site) {
							Ok(had) if had.held == Settled(Number) and items != had.held => {
								others = $found.drop_if(|each| each.site == site)
								$found = others.append({ site, held: items })
							}
							Ok(_) => {}
							Err(_) => {
								$found = $found.append({ site, held: items })
							}
						}
					}
					Err(_) => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	$found
}

## The range of a proof's integer type, `i32` or `i64` (KavaTypes'
## `integer_range`, the ranges' one home).
whole_range : KavaTypingProved.Proof -> Try(IntegerSlots.TypeRange, [NotWhole])
whole_range = |proof| match proof {
	Proved(Whole32) => Ok(KavaTypes.integer_range(Whole32))
	Proved(Whole64) => Ok(KavaTypes.integer_range(Whole64))
	_ => Err(NotWhole)
}

## The kind of a signature's slot, a parameter or the result, of a proved
## type: an `i64[]` an array of words where the program keeps them
## (`words`, Lower.roc's `word_literals`), any other `proof_kind`'s. Its
## one home, so a parameter and a result typed alike take one kind.
signature_kind : KavaTypingProved.Proof, Bool -> [Typed(Kind), Untyped]
signature_kind = |proof, words| match proof {
	Proved(Items(Whole64)) if words => Typed(Array(Settled(Whole)))
	_ => proof_kind(proof)
}

## The kind of a value of a proved type.
proof_kind : KavaTypingProved.Proof -> [Typed(Kind), Untyped]
proof_kind = |proof| match proof {
	Proved(Keyed(key, value)) =>
		match (key_field(key), shape_field(value)) {
			(Ok(key_held), Ok(value_held)) => Typed(Map(key_held, value_held))
			_ => Untyped
		}
	Proved(Members(item)) =>
		match key_field(item) {
			Ok(key_held) => Typed(Set(key_held))
			Err(Untyped) => Untyped
		}
	Proved(shape) =>
		match shape_field(shape) {
			Ok(field) => Typed(LowerTypes.kind_of_field(field))
			Err(Untyped) => Untyped
		}
	Unknown => Untyped
}

## A type as an object's field holds it (Objects.roc): every number type a
## number, a record its fields in its type's order.
shape_field : KavaTypes.Shape -> Try(Fields.Field, [Untyped])
shape_field = |shape| match shape {
	Number | Whole32 | Whole64 => Ok(Number)
	Text => Ok(Text)
	Boolean => Ok(Boolean)
	Items(item) => Ok(Array(Settled(shape_field(item)?)))
	Record(fields) => {
		var $shape = []
		for (key, field) in fields {
			$shape = $shape.append({ key, field: shape_field(field)? })
		}
		Ok(Object($shape))
	}
	# A Map is no field yet (Fields.roc's `Key`): `proof_kind` gives its kind.
	Keyed(_, _) | Members(_) | Big | Instance(_) => Err(Untyped)
}

## A Map's key or a Set's item as Fields.roc keeps it: a string, or an
## integer of either width. kava refuses any other key.
key_field : KavaTypes.Shape -> Try(Fields.Key, [Untyped])
key_field = |shape| match shape {
	Text => Ok(Text)
	Whole32 | Whole64 => Ok(Whole)
	Number | Boolean | Big | Items(_) | Record(_) => Err(Untyped)
	Instance(_) | Keyed(_, _) | Members(_) => Err(Untyped)
}

## The hints an empty literal's site takes from the typed place its value
## reaches (a return or a call's argument): each pending site in `found`
## put as the items `wanted` has there. A literal's type is its consumer's.
consumer_hints : Kind, Kind -> List(Hint)
consumer_hints = |found, wanted| match (found, wanted) {
	(Array(had), Array(typed)) => item_hints(had, typed)
	(Object(had), Object(typed)) => shape_hints(had, typed)
	_ => []
}

item_hints : Fields.ArrayItem, Fields.ArrayItem -> List(Hint)
item_hints = |had, typed| match (had, typed) {
	(Pending(site), _) => [{ site, held: typed }]
	(Settled(inner), Settled(typed_inner)) => field_hints(inner, typed_inner)
	_ => []
}

field_hints : Fields.Field, Fields.Field -> List(Hint)
field_hints = |had, typed| match (had, typed) {
	(Array(inner), Array(typed_inner)) => item_hints(inner, typed_inner)
	(Object(inner), Object(typed_inner)) => shape_hints(inner, typed_inner)
	_ => []
}

shape_hints : Fields.Shape, Fields.Shape -> List(Hint)
shape_hints = |had, wanted|
	had.join_map(
		|{ key, field }|
			match wanted.find_first(|each| each.key == key) {
				Ok(typed_field) => field_hints(field, typed_field.field)
				Err(_) => []
			},
	)

## The hints a code's returns and calls give its empty literals, from the
## typed signatures (`consumer_hints`), added to those found where their
## sites have none.
typed_hints : Context, { states : States, earlier_hints : List(Hint) } -> List(Hint)
typed_hints = |context, { states, earlier_hints }| {
	var $found = earlier_hints
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		given = match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
			(Seen(state), Return) if !context.is_main =>
				match state.kinds.last() {
					Ok(kind) => consumer_hints(kind, context.signature.result)
					Err(_) => []
				}
			(Seen(state), Call({ count, .. })) => {
				size = state.kinds.len()
				match state.kinds.get(size - 1 - count) {
					Ok(Function(callee)) =>
						match context.signatures.get(callee) {
							Ok(signature) =>
								state.kinds.drop_first(size - count).map_with_index(
									|
										kind,
										place,
									| (kind, place),
								).join_map(
									|(kind, place)|
										match signature.parameters.get(place) {
											Ok(wanted) => consumer_hints(kind, wanted)
											Err(_) => []
										},
								)
							Err(_) => []
						}
					_ => []
				}
			}
			_ => []
		}
		for hint in given {
			if !$found.any(|each| each.site == hint.site) {
				$found = $found.append(hint)
			}
		}
		$at = $at + 1
	}
	$found
}

## A kind found, or a number where none was.
seen_or_number : [Unseen, Seen(Kind)] -> Kind
seen_or_number = |seen| match seen {
	Seen(kind) => kind
	Unseen => Number
}

## A kind met at one more place. A number is every kind's first guess, so
## a pass may find one where a later pass finds another kind: any other
## kind wins over it, and of two others the first stays. The last lowering
## refuses a call or a return that still differs from its signature.
seen_with : [Unseen, Seen(Kind)], Kind -> [Unseen, Seen(Kind)]
seen_with = |seen, kind| match seen {
	Unseen => Seen(kind)
	Seen(Number) => Seen(kind)
	Seen(_) => seen
}

## The kinds a code's calls pass to each function and its returns answer,
## added to those found.
found_signatures : Context,
{
	index : U64,
	states : States,
	earlier_finds : List(
		{ parameters : List([Unseen, Seen(Kind)]), result : [Unseen, Seen(Kind)] },
	),
} -> Try(List({ parameters : List([Unseen, Seen(Kind)]), result : [Unseen, Seen(Kind)] }), Str)
found_signatures = |context, { index, states, earlier_finds }| {
	var $found = earlier_finds
	# A while loop over the places, not a `for` over a range, whose every step
	# cost the dev build thousands of instructions, every code on every pass.
	var $at = 0
	while $at < states.len() {
		match (LowerTypes.item_at(states, $at), LowerTypes.item_at(context.code.ops, $at)) {
			(Seen(state), Call({ count, .. })) => {
				size = state.kinds.len()
				match state.kinds.get(size - 1 - count) {
					Ok(Function(callee)) => {
						had = LowerTypes.item_at($found, callee)
						if had.parameters.len() == count {
							var $parameters = had.parameters
							for j in 0..<count {
								kind = LowerTypes.item_at(state.kinds, size - count + j)
								seen = seen_with(LowerTypes.item_at($parameters, j), kind)
								$parameters = LowerTypes.item_set(
									$parameters,
									{ index: j, replacement: seen },
								)
							}
							$found = LowerTypes.item_set(
								$found,
								{ index: callee, replacement: { ..had, parameters: $parameters } },
							)
						}
					}
					_ => {}
				}
			}
			# A method's call: the receiver its first parameter, then the arguments.
			(Seen(state), CallMethod({ site, .. })) => {
				count = site.count
				size = state.kinds.len()
				# A floored quotient's `Math.floor` has left the stack already.
				callee_kind = if size >= count + 2 {
					state.kinds.get(size - 1 - count)
				} else {
					Err(OutOfBounds)
				}
				match callee_kind {
					Ok(MethodOf(callee)) => {
						had = LowerTypes.item_at($found, callee)
						if had.parameters.len() == count + 1 {
							given = [
								LowerTypes.item_at(state.kinds, size - 2 - count),
							].concat(state.kinds.drop_first(size - count))
							var $parameters = had.parameters
							for j in 0..<(count + 1) {
								seen = seen_with(
									LowerTypes.item_at($parameters, j),
									LowerTypes.item_at(given, j),
								)
								$parameters = LowerTypes.item_set(
									$parameters,
									{ index: j, replacement: seen },
								)
							}
							$found = LowerTypes.item_set(
								$found,
								{ index: callee, replacement: { ..had, parameters: $parameters } },
							)
						}
					}
					_ => {}
				}
			}
			(Seen(state), Return) =>
				match state.kinds.last() {
					Ok(kind) if !context.is_main => {
						had = LowerTypes.item_at($found, index)
						result = seen_with(had.result, kind)
						$found = LowerTypes.item_set(
							$found,
							{ index, replacement: { ..had, result } },
						)
					}
					_ => {}
				}
			_ => {}
		}
		$at = $at + 1
	}
	Ok($found)
}
