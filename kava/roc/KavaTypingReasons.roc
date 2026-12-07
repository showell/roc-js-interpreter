## This module holds why a value fits no typed place, for the type rules
## (KavaTyping.roc): the words for each reason a type isn't known, and the
## fix each refusal offers.
import KavaTypes
import KavaTypingShapes
import KavaTypingTypes

KavaTypingReasons :: [].{
	description_of : KavaTypingTypes.Known -> KavaTypingTypes.Described
	description_of = |known| match known {
		Declared(scalar) => Shape(scalar)
		Plain(scalar) => Shape(scalar)
		Literal => Literal
		Unassigned => Unassigned
		Unknown(_) => NoType
	}

	description_text : KavaTypingTypes.Described -> Str
	description_text = |given| match given {
		Shape(scalar) => KavaTypingShapes.name_of(scalar)
		Literal => "an integer literal"
		Unassigned => "nothing"
		NoType => "a value with no known type"
	}

	description : KavaTypingTypes.Known -> Str
	description = |known|
		KavaTypingReasons.description_text(KavaTypingReasons.description_of(known))

	## An unknown value's reason, as a message says it after the value.
	reason_text : KavaTypingTypes.Unknowing -> Str
	reason_text = |why| match why {
		FitsNoType => "fits no type"
		OptionalChain => "is an optional chain"
		IsClass => "is a class"
		IsFunction => "is a function"
		IsInstance => "is an instance"
		UnprovedInstance => "is an instance, whose types aren't proved yet"
		Destructuring => "is a destructuring"
		GivenByPattern => "is given a value by a pattern"
		BoundByPattern => "is bound by a pattern"
		TakenApart => "is a part of a typed value, taken apart"
		Caught => "is what a `catch` caught"
		ClassPart => "is a class's own part"
		Spread => "is a spread"
		Refused => "is refused"
		UntypedProperty => "is a property, whose type isn't known"
		UntypedArrayLiteral => "is an array written with no type"
		IntegerLiteralsAlone => "is an array of integer literals alone, which agree on no type"
		UntypedObjectLiteral => "is an object written with no type"
		Builtin => "is a builtin"
		DeclaredNowhere => "is declared nowhere"
		ReadEarly => "is read before it is declared"
		UntypedParameter => "is a parameter with no type"
		StartsAsLiteral => "starts as an integer literal, which gives it no type"
		DeclaredNoValue => "is declared with no value"
		SidesDiffer => "is one of two values that differ"
		LooseArithmetic => "is JavaScript's own arithmetic on values of no one type"
		MixesTypes => "mixes two types"
		OwnBitwise => "is JavaScript's own bitwise arithmetic"
		OwnArithmetic => "is JavaScript's own arithmetic"
		BuiltinArithmetic(NoRoot) => "is JavaScript's own arithmetic on a builtin's answer"
		BuiltinArithmetic(Root(root)) => Str.concat(
			"is JavaScript's own arithmetic on a builtin's answer, ",
			"and `${root}` is typed only by the value it starts with",
		)
		OwnNumberConversion => "is JavaScript's own conversion to a number"
		NoKnownType => "has no known type"
		PropertyWritten => "is a property's new value"
		ItemWritten => "is an item's new value"
		ConstructorCall => "is a constructor's call"
		BuiltinAnswer => "has no known type: it is a builtin's answer"
		MayBeUndefined => "may be `undefined`"
		IsUndefined => "is `undefined`"
		NewUntypedArray => "is a new array with no type"
		CallbackAnswer => "is a callback's answer, with no type"
		MathOnNonNumber => "is `Math` on a value that isn't a number"
		MathOnSpread => "is `Math` on a spread, whose values' types aren't known"
		MathMixedI64 => KavaTypingReasons.rounded_i64_text("`Math` on an i64 and a number")
		MathOnI64(method) => KavaTypingReasons.rounded_i64_text("`Math.${method}` on an i64")
		LoopHeadItem => Str.concat(
			"is an item of an array written in the loop's head, ",
			"which has no type",
		)
		UnknownItem => "is an item of a value with no known type"
		LoopHeadRows => Str.concat(
			"is a part of a row written in the loop's head and taken apart, ",
			"which has no type",
		)
		EntryTakenApart => "is a part of a typed Map's entry, taken apart past `[key, value]`"
		GivenBoth(one, other) => {
			other_text = KavaTypingReasons.description_text(other)
			"is given both ${KavaTypingReasons.description_text(one)} and ${other_text}"
		}
		MadeUntyped(Map) => "is a Map made with no declared type"
		MadeUntyped(Set) => "is a Set made with no declared type"
		ItemOfUntypedArray(_) => "is an item read of an array with no known type"
		FieldOfUntypedItem(array) => Str.concat(
			"is a field of an item of `${array}`, ",
			"an array with no known type",
		)
		IndexNotInteger(key, found) => {
			named = KavaTypingShapes.name_of(found)
			"is an item read at `${key}`, which is ${named}, not an integer"
		}
		IndexUnknown(key) => "is an item read at `${key}`, which has no known type"
		MapIterator(map, text) => {
			walk = "walk it in place, `for (const k of ${text})`"
			"is an iterator of a ${KavaTypingShapes.name_of(map)}: ${walk}"
		}
		CallVoid(name) => "is a call of `${name}`, whose result is `void`"
		CallUntyped(name) => "is a call of `${name}`, which has no result type"
		NamedUntyped(name) => "has no known type: `${name}` has no result type"
		UntypedCallee => "has no known type: what it calls has no result type"
		NoKnownAnswer(name) => "has no known type: `${name}` has no known answer"
		UnlistedMethod(method) => Str.concat(
			"has no known type: `${method}` ",
			"isn't a builtin with a known answer",
		)
		ClosureMade(maker) => {
			value_why = KavaTypingReasons.function_value_why
			"is a closure `${maker}` returns: ${value_why}"
		}
		ClosureUsed({ holder, maker }) => {
			returned = "`${maker}` returns a closure"
			none = KavaTypingReasons.no_function_type
			"comes from `${holder}`, a function value: ${returned}, and ${none}"
		}
		ParameterCalled(name) => "is a call of `${name}`, ${KavaTypingReasons.passed_function_why}"
		UnknownReceiver(receiver) => Str.concat(
			"is a method called on `${receiver}`, ",
			"which has no known type",
		)
	}

	## Why a function value has no type yet (kava/LANGUAGE.md, section 3,
	## "Functions").
	no_function_type : Str
	no_function_type = "Kava has no function type yet"

	function_value_why : Str
	function_value_why = "a function value, and ${KavaTypingReasons.no_function_type}"

	passed_function_why : Str
	passed_function_why = "a function passed as a value, and ${KavaTypingReasons.no_function_type}"

	## The fix of a closure over state, as the city port made it.
	closure_fix : Str
	closure_fix = Str.concat(
		"keep the closure's state in a record and pass it to named functions, as ",
		"`type State = { n: i32 }` with `function step(inout state: State): i32`",
	)

	## Whether a place's type is a record.
	is_record : KavaTypes.Shape -> Bool
	is_record = |scalar| match scalar {
		Record(_) => True
		_ => False
	}

	## The fix of a builtin's answer on a local typed only by its first value.
	typed_root_fix : Str -> Str
	typed_root_fix = |root| "type `${root}` where it is declared: `let ${root}: <its type> = ...`"

	## The fix of a function passed as a value.
	passed_function_fix : Str
	passed_function_fix = "call the function it stands for by its own name"

	## Why an i64 doesn't meet a number, after what `is` it.
	rounded_i64_text : Str -> Str
	rounded_i64_text = |what| "is ${what}, and an i64 can exceed 2^53, where a number may round it"

	## Whether a value fits a typed place: its own type's, or a place its
	## type widens to exactly (`KavaTypingShapes.meeting_type`).
	is_fit : KavaTypingTypes.Known, KavaTypes.Shape -> Bool
	is_fit = |known, scalar| match known {
		Declared(found) => found == scalar or KavaTypingShapes.meeting_type(
			found,
			scalar,
		) == Ok(scalar)
		Plain(found) => {
			is_own = found == scalar and !KavaTypingShapes.is_changeable(found)
			is_own or KavaTypingShapes.meeting_type(found, scalar) == Ok(scalar)
		}
		_ => False
	}

	## Whether a value fits a typed place, and the refusal's words when not:
	## `text` the value's, `is_division` whether it is a division.
	fit_why : KavaTypingTypes.Known,
	{
		text : Str,
		is_division : Bool,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> Try({}, Str)
	fit_why = |known, { text, is_division, place, scalar }| {
		if KavaTypingReasons.is_fit(known, scalar) {
			return Ok({})
		}
		wanted = "${place} is ${KavaTypingShapes.name_of(scalar)}"
		unset = "it is never given a value"
		fix = KavaTypingReasons.fix_for(known, { text, is_division, place, scalar })
		mismatch = |found| "`${text}` is ${KavaTypingShapes.name_of(found)}, and ${wanted}: ${fix}"
		match known {
			Declared(found) => Err(mismatch(found))
			# An inferred array (`KavaTypingReads.agreed_item`) is held by no type.
			Plain(found) if KavaTypingShapes.is_changeable(found) => {
				named = KavaTypingShapes.name_of(found)
				inferred = "an array written with no type, which untyped code may change"
				typed = "give it its type where it is written: `const ${text}: ${named} = ...`"
				Err("`${text}` is ${inferred}, and ${wanted}: ${typed}")
			}
			Plain(found) => Err(mismatch(found))
			Literal => Err("`${text}` is a number, and ${wanted}: ${fix}")
			Unassigned => Err("`${text}` has no known type (${unset}), and ${wanted}: ${fix}")
			Unknown({ subject, why }) => {
				reason = KavaTypingReasons.reason_text(why)
				said = if subject == "" or subject == text {
					"it ${reason}"
				} else {
					"`${subject}` ${reason}"
				}
				Err("`${text}` has no known type (${said}), and ${wanted}: ${fix}")
			}
		}
	}

	## The fix of a value that doesn't fit its typed place, as an agent
	## porting the program would make it: a conversion between number types,
	## the annotation that gives an unknown value its type at its source, or
	## the place typed as what reaches it.
	fix_for : KavaTypingTypes.Known,
	{
		text : Str,
		is_division : Bool,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> Str
	fix_for = |known, { text, is_division, place, scalar }| {
		target = KavaTypingShapes.name_of(scalar)
		convert = match scalar {
			Number => "toNumber"
			Whole32 => "toI32"
			Whole64 => "toI64"
			_ => ""
		}
		converted = |found| KavaTypingReasons.conversion_fix({
			found,
			scalar,
			text,
			is_division,
			convert,
		})
		is_array_place = match scalar {
			Items(_) => True
			_ => False
		}
		exact = "an array changes in place, so its item type is exact"
		match known {
			Declared(Items(item)) if is_array_place => {
				named = KavaTypingShapes.name_of(Items(item))
				"${exact}: type ${place} as `${named}`"
			}
			Declared(found) if convert != "" and KavaTypingShapes.is_numeric(found) =>
				converted(found)
			Plain(found) if convert != "" and KavaTypingShapes.is_numeric(found) =>
				converted(found)
			Declared(found) => "type ${place} as `${KavaTypingShapes.name_of(found)}`"
			Plain(found) => "type ${place} as `${KavaTypingShapes.name_of(found)}`"
			Literal => "type ${place} as `number`"
			Unassigned => Str.concat(
				"give `${text}` a ${target} where it is ",
				"declared: `let ${text}: ${target} = ...`",
			)
			Unknown({ subject, why }) => {
				named = if subject == "" {
					text
				} else {
					subject
				}
				result_fix = |callee| {
					declared = "`function ${callee}(...): ${target}`"
					typed = "the result type `${target}`"
					"give `${callee}` ${typed}, declared by name: ${declared}"
				}
				made_fix = |made| {
					declared = "`const m: ${target} = new ${made}()`"
					"declare it with its type where it is made: ${declared}"
				}
				match why {
					UntypedParameter => "type the parameter `${named}` as `${target}`"
					GivenBoth(_, _) | GivenByPattern | StartsAsLiteral | DeclaredNoValue =>
						"type `${named}` where it is declared: `let ${named}: ${target} = ...`"
					CallUntyped(callee) => result_fix(callee)
					# A callee of no function type carries no name a declaration
					# could take, so the fix names the placeholder `f`.
					NamedUntyped(_) | UntypedCallee => result_fix("f")
					IndexNotInteger(_, _) | IndexUnknown(_) => Str.concat(
						"an index is a whole number, and a read outside the array traps: ",
						"type the index `i32` where it is declared, or convert it: `toI32(...)`",
					)
					MadeUntyped(Map) => made_fix("Map")
					MadeUntyped(Set) => made_fix("Set")
					ItemOfUntypedArray(array) => Str.join_with(
						[
							"type `${array}` where it is declared,",
							"`const ${array}: ${target}[] = ...`, and loop",
							"`for (const item of ${array})`, where each item has its type",
						],
						" ",
					)
					MayBeUndefined => Str.concat(
						"`${named}` may be `undefined`: walk the items with ",
						"`for (const item of ...)` instead, where each has its type",
					)
					Builtin => Str.concat(
						"`${named}` is a builtin kava gives no type: ",
						"write a ${target} value in its place",
					)
					IntegerLiteralsAlone => Str.concat(
						"integer literals take their type from where they go: type the array ",
						"where it is written: `const ${named}: i64[] = [...]`, or `i32[]`",
					)
					LoopHeadItem => Str.concat(
						"write the array as a typed const before the loop, and loop over it: ",
						"`const items: ${target}[] = [...]; for (const ${named} of items)`",
					)
					FieldOfUntypedItem(array) => Str.concat(
						"type `${array}` where it is declared, as an array of its items' type: ",
						"`const ${array}: <item type>[] = ...`",
					)
					LoopHeadRows => Str.join_with(
						[
							"write the rows as records of a type before the loop, ",
							"and read their fields: ",
							"`const rows: { <field>: <type>, ... }[] = [...]; ",
							"for (const row of rows)`",
						],
						"",
					)
					UnknownItem => Str.concat(
						"type the array or the Map the loop walks where it is declared: ",
						"`const items: ${target}[] = ...`, or `Map<K, V>`",
					)
					EntryTakenApart => Str.concat(
						"name the entry's two parts, `for (const [key, value] of m)`, ",
						"and read the value's fields",
					)
					FitsNoType => "give ${place} a ${target} value on every way there"
					ClosureMade(_) | ClosureUsed(_) => KavaTypingReasons.closure_fix
					ParameterCalled(_) => KavaTypingReasons.passed_function_fix
					BuiltinArithmetic(Root(root)) => KavaTypingReasons.typed_root_fix(root)
					# The place's own record type when the object goes there whole.
					UntypedObjectLiteral if KavaTypingReasons.is_record(scalar) => {
						written = "`const ${named}: ${target} = { ... }`"
						"give `${named}` its record type where it is written: ${written}"
					}
					UntypedObjectLiteral => Str.concat(
						"give `${named}` a record type where it is written: ",
						"`const ${named}: { <field>: <type>, ... } = { ... }`",
					)
					UnknownReceiver(receiver) => Str.concat(
						"type `${receiver}` where it comes from, ",
						"as the type it holds",
					)
					# A pattern's names take no type (section 2.16), so the fix is the read.
					TakenApart => Str.concat(
						"a pattern's names have no type: read the part from the typed value ",
						"itself, a field `<value>.${named}` or an item `<array>[i]`",
					)
					_ if convert != "" => Str.concat(
						"convert it to its type where it comes from: `${convert}(...)` ",
						"of a number, or annotate its source as `${target}`",
					)
					_ => "annotate where `${named}` comes from as `${target}`"
				}
			}
		}
	}

	## The conversion a number type's value needs for another's place, with
	## why the language asks for it: every narrowing could change the value.
	conversion_fix : {
		found : KavaTypes.Shape,
		scalar : KavaTypes.Shape,
		text : Str,
		is_division : Bool,
		convert : Str,
	} -> Str
	conversion_fix = |{ found, scalar, text, is_division, convert }| match (found, scalar) {
		(
			Whole64,
			Number,
		) => "an i64 can exceed 2^53, where a number may round it: write `toNumber(${text})`"
		(Number, Whole32) => KavaTypingReasons.rounding_fix({ text, is_division, convert })
		(Number, Whole64) => KavaTypingReasons.rounding_fix({ text, is_division, convert })
		(
			Whole64,
			Whole32,
		) => "an i64 may be past an i32's range: write `toI32(${text})`, which traps when it is"
		_ => "convert it: `${convert}(${text})`"
	}

	## A number's fix for an integer's place: the rounding named, and
	## `divTrunc` when the value is a division.
	rounding_fix : {
		text : Str,
		is_division : Bool,
		convert : Str,
	} -> Str
	rounding_fix = |{ text, is_division, convert }| {
		divided = if is_division {
			", or `divTrunc(a, b)` for a division rounded toward zero"
		} else {
			""
		}
		"${KavaTypingReasons.fraction_why}: `${convert}(Math.floor(${text}))`${divided}"
	}

	## Why a number reaches an integer's place only by a named rounding.
	fraction_why : Str
	fraction_why = "a number may hold a fraction or NaN, so name the rounding"

	## Why a pattern may not write a local held to its type, and the fixes
	## that pass: the local written by itself, or new names.
	pattern_write_why : Str, KavaTypes.Shape -> Str
	pattern_write_why = |name, scalar| {
		typed = "`${name}` is ${KavaTypingShapes.name_of(scalar)}"
		given = "a pattern gives it a value with no known type"
		held = "where its value is held to its type"
		by_itself = "write `${name}` by itself, `${name} = ...`, ${held}"
		"${typed}, and ${given}: ${by_itself}, or bind the pattern's values to new names"
	}

	## An untyped place, as a refusal says it.
	untyped_place_text : KavaTypingTypes.UntypedPlace -> Str
	untyped_place_text = |place| match place {
		ResultOf(name) => "${name} has no result type"
		ArrayLiteral => "the array it goes in has no type"
		ObjectLiteral => "the object it goes in has no type"
		PropertyOf(written) => "`${written}` is a property of a value with no known type"
		ItemOf(written) => "`${written}` is an item of a value with no known type"
		MethodOf(method) => "`${method}` is a method of a value with no known type"
		MethodOfLocal(method, receiver) => Str.concat(
			"`${method}` is a method of `${receiver}`, ",
			"which has no type",
		)
		UntypedCode(name) => "`${name}` is untyped code"
		GivenToUntyped => "what it is given to is untyped code"
		ParameterOf(name, parameter) => "`${name}`'s parameter `${parameter}` is untyped"
		ParametersOf(name) => "`${name}`'s parameters have no type"
		NoParameterThere(name) => "`${name}` has no parameter there"
		DefaultOf(
			name,
			parameter,
		) => "it is the default of ${name}'s parameter `${parameter}`, which is untyped"
		PatternDefault => "it is a default in a pattern, whose names have no type"
		Thrown => "a `throw` hands it to an untyped `catch`"
		Accumulated => "it would be `reduce`'s accumulator, an untyped parameter"
		FreeName(name) => "it is given to `${name}`, a name with no place the type rules see"
		FunctionValue(name) => "`${name}` is a function value, which Kava can't type yet"
		JoinedWith({ other, operator, fix: _ }) =>
			"it meets `${other}` at `${operator}` with no type in common"
	}
}
