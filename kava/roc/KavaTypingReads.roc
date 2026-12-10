## This module holds the leaves of the type rules' expression walk
## (KavaTyping.roc): a literal, a name read, an item read, and an array
## written out of integer literals.
import KavaTypes
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTypingReads :: [].{

	## A name a pattern takes a typed part into: a local of the part's type.
	part_named : KavaTypingSweep.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		known : KavaTypingTypes.Known,
	} -> KavaTypingSweep.Sweep
	part_named = |walk, { name, slot, at, known }| match KavaTypingSweep.variable_of(walk, slot) {
		Ok(variable) => {
			declared = KavaTypingSweep.with_declared(walk, { at, variable })
			KavaTypingSweep.bound(declared, { variable, name, binding: Local(known) })
		}
		Err(Unplaced) => walk
	}

	## An item read `xs[i]`: of a typed array of scalars at an integer index,
	## the item type, with a bounds trap (`Indexed`) where the read lands
	## outside the array, as an overflow traps (LANGUAGE.md, "Index reads";
	## the campfire port's 47 reads like `pts[3 * i + k]` motivated it).
	## Such a read is a copy, so ownership has nothing to say of it. Any
	## other is unknown, saying why.
	item_read : KavaTypingSweep.Sweep,
	{
		code : Ast.Expression,
		object_known : KavaTypingTypes.Known,
		key : Ast.Expression,
		key_known : KavaTypingTypes.Known,
		at : Ast.Where,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	item_read = |walk, { code, object_known, key, key_known, at }| {
		text = KavaTypingSyntax.text_of(code)
		key_text = KavaTypingSyntax.text_of(key)
		key_type = match key_known {
			Declared(found) if KavaTypingShapes.is_integer(found) => Integer
			Plain(found) if KavaTypingShapes.is_integer(found) => Integer
			Literal => Integer
			Declared(found) => Typed(found)
			Plain(found) => Typed(found)
			_ => Untyped
		}
		match (object_known, key_type) {
			(Declared(Items(item)), Integer) if KavaTypingShapes.is_read_by_index(item) => (
				KavaTypingSweep.with_trap(walk, { at, kind: Indexed, scalar: item }),
				Declared(item),
			)
			(Declared(Items(_)), Typed(found)) => (
				walk,
				KavaTypingShapes.unknown(text, IndexNotInteger(key_text, found)),
			)
			(Declared(Items(_)), _) =>
				match key_known {
					# The index is a property of an object written with no type: that is why.
					Unknown({ subject, why: UntypedObjectLiteral }) => (
						walk,
						KavaTypingShapes.unknown(subject, UntypedObjectLiteral),
					)
					_ => (walk, KavaTypingShapes.unknown(text, IndexUnknown(key_text)))
				}
			_ => {
				array = KavaTypingSyntax.text_of(KavaTypingSyntax.indexed_root(code))
				(walk, KavaTypingShapes.unknown(text, ItemOfUntypedArray(array)))
			}
		}
	}

	## The scalar type the items of an array written out with no typed place agree
	## on, `given` what the walk found each to be: every item a single value of
	## that one type, an integer literal among them fitting it. Integer literals
	## alone agree on none (`LiteralsAlone`), since they take their type from
	## where they go; a spread, an item of another type and an array or a record
	## disagree. Such an array is inferred (`Plain`): it fits no typed place and
	## may reach untyped code, so only its length and, written in a loop's head,
	## its items are known (`KavaTypingDeclarations.iterated_item`).
	agreed_item : List(Ast.Element),
	List(KavaTypingTypes.Known) -> [
		Agreed(KavaTypes.Shape),
		LiteralsAlone,
		Disagreed,
	]
	agreed_item = |items, given| {
		var $agreed = Err(NoneYet)
		var $literals = []
		for (element, known) in items.map2(given, |element, known| (element, known)) {
			scalar = match known {
				Declared(shape) if !KavaTypingShapes.is_changeable(shape) => Ok(shape)
				Plain(shape) if !KavaTypingShapes.is_changeable(shape) => Ok(shape)
				_ => Err(NoScalar)
			}
			match (element, scalar) {
				(Single(Number(value, _)), _) if known == Literal => {
					$literals = $literals.append(value)
				}
				(Single(_), Ok(shape)) =>
					match $agreed {
						Err(NoneYet) => {
							$agreed = Ok(shape)
						}
						Ok(agreed) if agreed == shape => {}
						Ok(_) => return Disagreed
					}
				_ => return Disagreed
			}
		}
		match $agreed {
			Ok(item) if $literals.all(
				|value| KavaTypingShapes.is_literal_of(value, item),
			) => Agreed(item)
			Err(NoneYet) if !$literals.is_empty() => LiteralsAlone
			_ => Disagreed
		}
	}

	## An integer literal, or a number's. A whole number spelled `2.0`, `2.`
	## or `2e0` is no integer literal (KavaTypingShapes.is_integer_literal),
	## and an integer place refuses it, naming the integer to write.
	literal : KavaTypingSweep.Sweep,
	{
		value : F64,
		spelling : Lexer.Spelling,
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	literal = |walk, { value, spelling, want }| {
		if !KavaTypingShapes.is_integer_literal(value, spelling) {
			is_whole_decimal = spelling == Decimal and value.div_trunc_by(1.0) == value
			match want {
				Want(scalar) if is_whole_decimal and KavaTypingShapes.is_integer(scalar) => {
					named = KavaTypingShapes.name_of(scalar)
					whole = KavaTypingSyntax.number_text(value)
					spelled = "is spelled with a decimal point or an exponent"
					takes = "an ${named} takes an integer literal"
					why = "this literal ${spelled}, and ${takes}: write `${whole}`"
					(KavaTypingSweep.with_refusal(walk, { at: walk.here, why }), Declared(scalar))
				}
				_ => (walk, Plain(Number))
			}
		} else {
			is_minus_zero = KavaTypingShapes.is_negative_zero(value)
			match want {
				# `-0` where an integer is wanted: an integer holds no -0
				# (LANGUAGE.md, "No -0"), and a program that wrote one meant
				# something JavaScript keeps, so it is said, not rewritten.
				Want(scalar) if is_minus_zero and KavaTypingShapes.is_integer(scalar) => {
					named = KavaTypingShapes.name_of(scalar)
					why = "an ${named} has no -0: write `0`"
					(KavaTypingSweep.with_refusal(walk, { at: walk.here, why }), Declared(scalar))
				}
				Want(Number) => (walk, Declared(Number))
				Want(Whole32) =>
					if KavaTypingShapes.is_literal_of(value, Whole32) {
						(walk, Declared(Whole32))
					} else {
						i32 = KavaTypes.int32_range
						range = "from ${i32.low.to_str()} to ${i32.high.to_str()}"
						why = Str.concat(
							"`${KavaTypingSyntax.number_text(value)}` is ",
							"out of i32's range, ${range}: type it `i64`",
						)
						(
							KavaTypingSweep.with_refusal(walk, { at: walk.here, why }),
							Declared(Whole32),
						)
					}
				Want(Whole64) => (walk, Declared(Whole64))
				_ => (walk, Literal)
			}
		}
	}

	## Whether typed code reads the global object, which names every builtin
	## again.
	is_global_read : KavaTypingSweep.Sweep, Str -> Bool
	is_global_read = |walk, name|
		(name == "globalThis" or name == "global") and KavaTypingSweep.is_typed_code(walk)

	name_read : KavaTypingSweep.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	name_read = |walk, { name, slot, at, want }| match KavaTypingSweep.variable_of(walk, slot) {
		Err(Unplaced) =>
			match slot {
				# `Infinity` and `NaN` are numbers, as a literal with a fraction is.
				Global(_) if name == "Infinity" or name == "NaN" => (walk, Plain(Number))
				# The global object names every builtin again, past the rules that
				# hold each one (a timer's among them), so typed code may not read it.
				_ if KavaTypingReads.is_global_read(walk, name) => {
					by_name = "call a builtin by its own name, where the rules hold it"
					why = "`${name}` reaches every builtin by another name: ${by_name}"
					refused = KavaTypingSweep.with_refusal(walk, { at, why })
					(refused, KavaTypingShapes.unknown(name, Builtin))
				}
				Global(_) => (walk, KavaTypingShapes.unknown(name, Builtin))
				_ => (walk, KavaTypingShapes.unknown(name, DeclaredNowhere))
			}
		Ok(variable) => {
			match walk.pending_declarations.get(variable) {
				Ok(declared_at) => {
					why = Str.concat(
						"`${name}` is declared at line ${declared_at.line.to_str()}; ",
						"JavaScript throws if it's read before then: move the declaration up",
					)
					refused = KavaTypingSweep.with_refusal(walk, { at, why })
					(refused, KavaTypingShapes.unknown(name, ReadEarly))
				}
				_ =>
					match KavaTypingSweep.binding_of(walk, variable) {
						Typed(scalar) => (walk, Declared(scalar))
						Parameter => (walk, KavaTypingShapes.unknown(name, UntypedParameter))
						Callable(signature) =>
							if KavaTypingSweep.has_typed_parameter(signature) {
								by_name = "so it is called only by its name"
								as_value = Str.concat(
									"it can't be taken as a value, ",
									"since Kava has no function type yet",
								)
								why = Str.concat(
									"`${name}` has a typed parameter, ",
									"${by_name}: ${as_value}: call `${name}(...)`",
								)
								(
									KavaTypingSweep.with_refusal(walk, { at: at, why }),
									KavaTypingShapes.unknown(name, IsFunction),
								)
							} else {
								(walk, KavaTypingShapes.unknown(name, IsFunction))
							}
						Local(Literal) => KavaTypingReads.literal_local(
							walk,
							{ name, variable, want },
						)
						Local(Unassigned) => (walk, KavaTypingShapes.unknown(name, DeclaredNoValue))
						Local(Unknown({ subject, why })) =>
							if subject == "" {
								(walk, KavaTypingShapes.unknown(name, why))
							} else {
								(walk, Unknown({ subject, why }))
							}
						Local(known) => (walk, known)
					}
			}
		}
	}

	## A local that starts as an integer literal: no type, except in the value
	## written to it (`KavaTypingLocals.literal_written`), where it is the literal
	## it holds, which takes the type its use wants.
	literal_local : KavaTypingSweep.Sweep,
	{
		name : Str,
		variable : KavaTypingTypes.Variable,
		want : KavaTypingTypes.Want,
	} -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
	literal_local = |walk, { name, variable, want }| match (walk.literal_target, want) {
		(
			Target(target),
			Want(scalar),
		) if target == variable and KavaTypingShapes.is_numeric(scalar) => {
			(walk, Declared(scalar))
		}
		(Target(target), _) if target == variable => (walk, Literal)
		_ => (walk, KavaTypingShapes.unknown(name, StartsAsLiteral))
	}

	## A side of `&&`, `||`, `??` or `?:` that is unknown, named by its text
	## when its reason names none.
	side_unknown : Ast.Expression,
	{
		subject : Str,
		why : KavaTypingTypes.Unknowing,
	} -> KavaTypingTypes.Known
	side_unknown = |code, { subject, why }|
		if subject == "" {
			KavaTypingShapes.unknown(KavaTypingSyntax.text_of(code), why)
		} else {
			KavaTypingShapes.unknown(subject, why)
		}
}
