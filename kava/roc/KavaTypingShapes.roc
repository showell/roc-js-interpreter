## This module holds the type rules' (KavaTyping.roc) facts of a type and a
## number: each scalar type by name, where two types meet, which types an
## integer literal fits, and the types the builtins answer.
import KavaCoercions
import KavaTypes
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTypingShapes :: [].{
	reserved : List(Str)
	reserved = [
		"toI32",
		"toI64",
		"toNumber",
		"divTrunc",
		"divFloor",
		"wrapI32",
		"wrapI64",
		"indexOfFrom",
	]

	## The type as the pass proves it: a scalar, a class, or an array or a
	## record of proved types.
	scalar_of : KavaTypes.Shape -> [Typed(KavaTypes.Shape), Untyped]
	scalar_of = |shape| match shape {
		Items(inner) =>
			match KavaTypingShapes.scalar_of(inner) {
				Typed(item) => Typed(Items(item))
				Untyped => Untyped
			}
		Record(fields) => {
			var $proved = []
			for (field_name, field) in fields {
				match KavaTypingShapes.scalar_of(field) {
					Typed(proved) => {
						$proved = $proved.append((field_name, proved))
					}
					Untyped => {
						return Untyped
					}
				}
			}
			Typed(Record($proved))
		}
		Keyed(key, value) =>
			match KavaTypingShapes.scalar_of(value) {
				Typed(proved) => Typed(Keyed(key, proved))
				Untyped => Untyped
			}
		_ => Typed(shape)
	}

	name_of : KavaTypes.Shape -> Str
	name_of = |shape| match shape {
		Number => "number"
		Whole32 => "i32"
		Whole64 => "i64"
		Text => "string"
		Boolean => "boolean"
		Big => "bigint"
		Items(inner) => "${KavaTypingShapes.name_of(inner)}[]"
		Record(fields) => {
			named = fields.map(
				|
					(field_name, field),
				| "${field_name}: ${KavaTypingShapes.name_of(field)}",
			)
			"{ ${Str.join_with(named, ", ")} }"
		}
		Instance(class_name) => class_name
		Keyed(
			key,
			value,
		) => "Map<${KavaTypingShapes.name_of(key)}, ${KavaTypingShapes.name_of(value)}>"
		Members(item) => "Set<${KavaTypingShapes.name_of(item)}>"
	}

	## Whether a value of the type can be changed in place: an array, a
	## record, an instance, a Map or a Set, which untyped code must never
	## reach.
	is_changeable : KavaTypes.Shape -> Bool
	is_changeable = |shape| match shape {
		Items(_) => True
		Record(_) => True
		Instance(_) => True
		Keyed(_, _) => True
		Members(_) => True
		_ => False
	}

	is_numeric : KavaTypes.Shape -> Bool
	is_numeric = |scalar| scalar == Number or scalar == Whole32 or scalar == Whole64

	is_integer : KavaTypes.Shape -> Bool
	is_integer = |scalar| scalar == Whole32 or scalar == Whole64

	## A type's name after its article: `an i32`, `an i64[]`, `a number`.
	articled_name : KavaTypes.Shape -> Str
	articled_name = |shape| {
		named = KavaTypingShapes.name_of(shape)
		if KavaTypingShapes.is_integer(KavaTypingShapes.innermost(shape)) {
			"an ${named}"
		} else {
			"a ${named}"
		}
	}

	## The type an array's items come to, arrays inside arrays unwrapped.
	innermost : KavaTypes.Shape -> KavaTypes.Shape
	innermost = |shape| match shape {
		Items(inner) => KavaTypingShapes.innermost(inner)
		_ => shape
	}

	## Whether two types are one type that never changes in place, so a
	## literal's or a builtin's value of it joins a typed one.
	is_same_scalar : KavaTypes.Shape, KavaTypes.Shape -> Bool
	is_same_scalar = |one, other| one == other and !KavaTypingShapes.is_changeable(one)

	## The one number type two number types meet at, where the narrower
	## converts to the wider exactly: an `i32` widens to an `i64` and to a
	## `number`, since every `i32` is both. An `i64` meets a `number` nowhere,
	## since past 2^53 a double rounds it. (The campfire port typed its loop
	## counters `number` to dodge a `toNumber` at every use:
	## canvas/campfire/FRICTION.md.)
	meeting_type : KavaTypes.Shape, KavaTypes.Shape -> Try(KavaTypes.Shape, [Apart])
	meeting_type = |one, other| match (one, other) {
		(Whole32, Whole64) => Ok(Whole64)
		(Whole64, Whole32) => Ok(Whole64)
		(Whole32, Number) => Ok(Number)
		(Number, Whole32) => Ok(Number)
		_ if one == other and KavaTypingShapes.is_numeric(one) => Ok(one)
		_ => Err(Apart)
	}

	## Whether a default is a literal of a scalar type: a number of a number
	## type's (a whole one in an integer's range), a string or a boolean.
	is_default_of : Ast.Expression, KavaTypes.Shape -> Bool
	is_default_of = |code, shape| match code {
		Number(_, _) if shape == Number => True
		Number(value, spelling) => {
			KavaTypingShapes.is_integer_literal(value, spelling) and KavaTypingShapes.is_literal_of(
				value,
				shape,
			)
		}
		Text(_) => shape == Text
		Boolean(_) => shape == Boolean
		_ => False
	}

	unknown : Str, KavaTypingTypes.Unknowing -> KavaTypingTypes.Known
	unknown = |subject, why| Unknown({ subject, why })

	## Whether an array's item may be read by index: a scalar, or a record
	## whose fields are all scalars, the line a record update draws
	## (LANGUAGE.md 2.6; queens.kava's turns and families motivated it). An
	## array, a Map, an instance or a record holding one would be shared.
	is_read_by_index : KavaTypes.Shape -> Bool
	is_read_by_index = |item| match item {
		Record(fields) => fields.all(|(_, field)| !KavaTypingShapes.is_changeable(field))
		_ => !KavaTypingShapes.is_changeable(item)
	}

	## Whether a number literal is an integer literal, which an integer type
	## may hold: spelled as one (the lexer's `Integer`, never `2.0`, `2.` or
	## `2e0`) and a safe integer. Any other is a `number`. The one home of the
	## rule; every kava place that asks reads it.
	is_integer_literal : F64, Lexer.Spelling -> Bool
	is_integer_literal = |value, spelling| {
		safe = KavaTypes.safe_integer_range
		is_safe = value <= safe.high.to_f64() and value >= safe.low.to_f64()
		spelling == Integer and is_safe
	}

	## Whether a literal's value is -0, the one 0 whose reciprocal is
	## negative.
	is_negative_zero : F64 -> Bool
	is_negative_zero = |value| value == 0.0 and 1.0 / value < 0.0

	## -0 is told from 0, which compares equal to it.
	expect KavaTypingShapes.is_negative_zero(-0.0) and !KavaTypingShapes.is_negative_zero(0.0)

	## Whether a whole literal's value is one of a number type's: any for
	## `number` and `i64` (a whole literal is a safe integer), `i32`'s range
	## for `i32`, and none for any other type.
	is_literal_of : F64, KavaTypes.Shape -> Bool
	is_literal_of = |value, shape| match shape {
		Number => True
		Whole64 => True
		Whole32 => {
			i32 = KavaTypes.int32_range
			value >= i32.low.to_f64() and value <= i32.high.to_f64()
		}
		_ => False
	}

	# The type an operand's value is, when it is one: whether it was declared.
	shape_of : KavaTypingTypes.Known -> [Shaped(KavaTypes.Shape, Bool), Literally, Shapeless]
	shape_of = |known| match known {
		Declared(scalar) => Shaped(scalar, True)
		Plain(scalar) => Shaped(scalar, False)
		Literal => Literally
		_ => Shapeless
	}

	coerced_value : KavaTypingTypes.Known -> KavaCoercions.Evidence
	coerced_value = |known| match known {
		Declared(shape) => Shaped(shape)
		Plain(shape) => Shaped(shape)
		Literal => Literal
		Unknown({ why: IsFunction, .. }) => AFunction
		_ => Unproved
	}

	## The builtins with a known answer, by the method's name on a string.
	text_method : Str -> [Answers(KavaTypes.Shape), Unlisted]
	text_method = |method| match method {
		"slice" => Answers(Text)
		"charAt" => Answers(Text)
		"toUpperCase" => Answers(Text)
		"toLowerCase" => Answers(Text)
		"trim" => Answers(Text)
		"replaceAll" => Answers(Text)
		# A fresh array of the pieces, which nothing else holds.
		"split" => Answers(Items(Text))
		"padStart" => Answers(Text)
		"padEnd" => Answers(Text)
		"repeat" => Answers(Text)
		"toString" => Answers(Text)
		"indexOf" => Answers(Whole64)
		"lastIndexOf" => Answers(Whole64)
		"charCodeAt" => Answers(Number)
		"startsWith" => Answers(Boolean)
		"endsWith" => Answers(Boolean)
		"includes" => Answers(Boolean)
		_ => Unlisted
	}

	## The parameter the argument at `index` fills: its own, or, from a rest
	## parameter's place on, the rest, whose type there is its item's (a
	## rest `...xs: i32[]` holds each of its arguments to `i32`).
	filled_parameter : KavaTypingTypes.FunctionTypes,
	U64 -> Try(
		KavaTypingTypes.ParameterTypes,
		[OutOfBounds],
	)
	filled_parameter = |signature, index| {
		found = match signature.parameters.last() {
			Ok(last) if last.rest and index + 1 >= signature.parameters.len() => last
			_ => signature.parameters.get(index)?
		}
		match found.scalar {
			Typed(Items(item)) if found.rest => Ok({ ..found, scalar: Typed(item) })
			_ => Ok(found)
		}
	}
}
