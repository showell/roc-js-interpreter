## This module holds what the type rules (KavaTyping.roc) hold at a call:
## its operands converted as KavaCoercions allows, a sort's comparator, and
## a typed array's callbacks.
import KavaCoercions
import KavaTypes
import KavaTypingLocals
import KavaTypingReasons
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast

KavaTypingArguments :: [].{

	## The walk with a refusal when typed code converts a value its type
	## doesn't allow (KavaCoercions.roc, the allow-list): each operand its
	## code and what the walk proved of it. Untyped code is held to nothing.
	operands_coerced : KavaTypingSweep.Sweep,
	{
		site : KavaCoercions.Conversion,
		operands : List((Ast.Expression, KavaTypingTypes.Known)),
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	operands_coerced = |walk, { site, operands, at }|
		if !KavaTypingSweep.is_held_code(walk) {
			walk
		} else {
			seen = operands.map(
				|(code, known)| {
					evidence: KavaTypingShapes.coerced_value(known),
					text: || KavaTypingSyntax.text_of(code),
				},
			)
			match KavaCoercions.check_operands(site, seen) {
				Ok({}) => walk
				Err(why) => {
					# An operand whose own reason names a local to type says so.
					var $said = why
					for (code, known) in operands {
						match known {
							Unknown({ why: BuiltinArithmetic(Root(root)), .. }) => {
								rooted = BuiltinArithmetic(Root(root))
								reason = KavaTypingReasons.reason_text(rooted)
								typed = KavaTypingReasons.typed_root_fix(root)
								value = KavaTypingSyntax.text_of(code)
								$said = "`${value}` has no proved type (it ${reason}): ${typed}"
							}
							_ => {}
						}
					}
					said = $said
					KavaTypingSweep.with_coercion_refusal(walk, { at, why: said })
				}
			}
		}

	## The walk with a refusal when typed code's `join` converts an array's
	## items their type doesn't allow. (A `sort` with no comparator, the
	## other such conversion, is refused for its count.)
	item_coerced : KavaTypingSweep.Sweep,
	{
		item_type : KavaTypes.Shape,
		text : Str,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	item_coerced = |walk, { item_type, text, at }|
		if !KavaTypingSweep.is_held_code(walk) {
			walk
		} else {
			operand = { evidence: Shaped(item_type), text: || text }
			match KavaCoercions.check_operands(Joined, [operand]) {
				Ok({}) => walk
				Err(why) => KavaTypingSweep.with_coercion_refusal(walk, { at, why })
			}
		}

	## The walk with a sort's comparator typed by its place: its two
	## parameters the array's items, its answer a number (an integer
	## array's own integer type), since JavaScript converts the answer to one.
	comparator_placed : KavaTypingSweep.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		item : KavaTypes.Shape,
	} -> KavaTypingSweep.Sweep
	comparator_placed = |walk, { method, arguments, item }| match (method, arguments) {
		("sort", [Single(Function(boxed))]) if !KavaTypingArguments.is_two_plain(boxed.unbox()) => {
			# Its types go by position: a rest, a pattern, a default or another
			# count would give its names values other than the two items.
			definition = boxed.unbox()
			plain = "a comparator takes exactly two plain parameters, the two items it compares"
			fix = "write `(a, b) => ...`, and read the items' parts inside it"
			KavaTypingSweep.with_refusal(walk, { at: definition.at, why: "${plain}: ${fix}" })
		}
		("sort", [Single(Function(boxed))]) => {
			definition = boxed.unbox()
			parameters = definition.parameters.map(
				|name| {
					name,
					scalar: Typed(item),
					rest: False,
				},
			)
			result = if KavaTypingShapes.is_numeric(item) {
				Typed(item)
			} else {
				Typed(Number)
			}
			typed = { name: "", parameters, result }
			{ ..walk, placed: walk.placed.insert(definition.at, typed) }
		}
		_ => walk
	}

	## Whether a function takes exactly two parameters, each a plain name.
	is_two_plain : Ast.FunctionDefinition -> Bool
	is_two_plain = |definition| definition.binding == Plain and definition.parameters.len() == 2

	## A typed array's callback, held (adversary passes 1 to 3). It is a
	## function written at the call (an arrow or a `function` expression), so
	## its parameters are seen: a named function, a local, a bound function
	## or a call's answer is refused (P2-M1). Its parameter at the array's
	## slot (the third of `forEach` and the rest, the fourth of `reduce`)
	## would be the array itself, so it is refused, and a rest parameter
	## takes every slot (F12). `reduce`'s initial value becomes its untyped
	## accumulator (F13).
	callbacks_held : KavaTypingSweep.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		given : List(KavaTypingTypes.Known),
		array : Str,
		at : Ast.Where,
	} -> KavaTypingSweep.Sweep
	callbacks_held = |walk, { method, arguments, given, array, at }| {
		walking = ["forEach", "map", "filter", "some", "every", "find", "findIndex", "flatMap"]
		array_slot = if walking.contains(method) {
			Ok(2)
		} else if method == "reduce" {
			Ok(3)
		} else {
			Err(NoSlot)
		}
		takes_callback = walking.contains(method) or method == "reduce" or method == "sort"
		placed = match arguments.first() {
			Ok(Single(Function(boxed))) => {
				definition = boxed.unbox()
				count = match definition.binding {
					Plain => Ok(definition.parameters.len())
					Patterned({ rest: RestOf(_), .. }) => Err(Rest)
					Patterned({ items, rest: NoRest }) => Ok(items.len())
				}
				match (array_slot, count) {
					(Ok(slot), Ok(taken)) if taken > slot => {
						# A pattern binds no one name there.
						named = match definition.parameters.get(slot) {
							Ok(parameter) => "`${parameter}`"
							Err(OutOfBounds) => "the parameter there"
						}
						why = Str.concat(
							"${named} would be the ${array} itself, which untyped code ",
							"could change: name the array",
						)
						KavaTypingSweep.with_refusal(walk, { at, why })
					}
					(Ok(_), Err(Rest)) => {
						why = Str.concat(
							"a rest parameter would take the ${array} itself, which untyped code ",
							"could change: name each parameter, and the array by its own name",
						)
						KavaTypingSweep.with_refusal(walk, { at, why })
					}
					_ => walk
				}
			}
			Ok(_) if takes_callback => {
				written = "write `.${method}((item) => ...)`"
				held = "so its parameters can be held"
				placed_why = "must be written in place, ${held}"
				why = "`${method}`'s callback on a ${array} ${placed_why}: ${written}"
				KavaTypingSweep.with_refusal(walk, { at, why })
			}
			_ => walk
		}
		match (method, arguments.get(1), given.get(1)) {
			(
				"reduce",
				Ok(Single(initial)),
				Ok(known),
			) => KavaTypingLocals.kept_typed(
				placed,
				{
					known,
					text: KavaTypingSyntax.text_of(initial),
					place: Accumulated,
					at: KavaTypingSyntax.place_of(initial, at),
				},
			)
			_ => placed
		}
	}
}
