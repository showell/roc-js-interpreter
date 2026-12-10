## This module holds the type rules' (KavaTyping.roc) checks of classes: an
## override keeps its parent's types, and a field's value fits its type.
import KavaClasses
import KavaState
import KavaTypes
import KavaTypingShapes
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTypingClasses :: [].{

	## Each place's value, the first given for it.
	values_by_place : List((Ast.Where, v)) -> Dict(Ast.Where, v)
	values_by_place = |pairs| {
		var $places = Dict.empty()
		for (at, value) in pairs {
			if !$places.contains(at) {
				$places = $places.insert(at, value)
			}
		}
		$places
	}

	## The program's classes, each type naming one checked to name a class
	## the program declares, and each declared field's value checked to be
	## a literal of its type.
	classes_checked : KavaState.State,
	{
		tree : Ast.Program,
		facts : {
			names : List(
				{
					line : U64,
					column : U64,
					scalar : KavaTypes.Shape,
				},
			),
			signatures : List(
				{
					line : U64,
					column : U64,
					signature : KavaTypingTypes.FunctionTypes,
				},
			),
		},
	} -> Try(KavaClasses.Classes, Lexer.Fault)
	classes_checked = |reader, { tree, facts }| {
		fields = reader.typed_fields.map(
			|field| {
				class_name: field.class_name,
				name: KavaState.one_line(reader, { first: field.index, past: field.index + 1 }),
				shape: field.shape,
			},
		)
		# Each type written, at the place of what it types: a name's, a
		# function's, a declared field's.
		var $placed = facts.names.map(
			|fact| {
				shape: fact.scalar,
				line: fact.line,
				column: fact.column,
			},
		)
		for fact in facts.signatures {
			for parameter in fact.signature.parameters {
				match parameter.scalar {
					Typed(shape) => {
						$placed = $placed.append({ shape, line: fact.line, column: fact.column })
					}
					Untyped => {}
				}
			}
			match fact.signature.result {
				Typed(shape) => {
					$placed = $placed.append({ shape, line: fact.line, column: fact.column })
				}
				_ => {}
			}
		}
		for field in reader.typed_fields {
			here = KavaState.token_at(reader, field.index)
			$placed = $placed.append({
				shape: field.shape,
				line: here.line,
				column: here.column,
			})
		}
		var $places = []
		for typed in $placed {
			for class_name in KavaTypingClasses.classes_named(typed.shape) {
				$places = $places.append({ class_name, line: typed.line, column: typed.column })
			}
		}
		mentioned = $places.map(|place| place.class_name)
		signed = facts.signatures.map(|fact| { line: fact.line, column: fact.column })
		classes = KavaClasses.classes_of(tree, { fields, mentioned, signed })
		for place in $places {
			class_name = place.class_name
			if class_name == "void" {
				return Err({
					why: Str.concat(
						"type: `void` is only a function's result, written `): void`; ",
						"a value has a type: name it",
					),
					line: place.line,
					column: place.column,
				})
			}
			if KavaTypingClasses.typescript_only_names.contains(class_name) {
				return Err({
					why: Str.join_with(
						[
							"type: `${class_name}` is TypeScript's, ",
							"and KavaScript has no such type: write the value's own type, ",
							"a scalar (`number`, `i64`, `string`, ...), ",
							"an array, a record or a class",
						],
						"",
					),
					line: place.line,
					column: place.column,
				})
			}
			if KavaClasses.class_named(classes, class_name) == Err(NotFound) {
				return Err({
					why: Str.concat(
						"type: `${class_name}` names no class of this program: ",
						"declare `class ${class_name}`, or name a class it declares",
					),
					line: place.line,
					column: place.column,
				})
			}
		}
		for field in reader.typed_fields {
			KavaTypingClasses.field_value_checked(reader, field)?
		}
		# A subclass's member keeps its parent's types (`overrides_checked`).
		by_place = KavaTypingClasses.values_by_place(
			facts.signatures.map(|fact| ({ line: fact.line, column: fact.column }, fact.signature)),
		)
		for field in reader.typed_fields {
			here = KavaState.token_at(reader, field.index)
			name = KavaState.one_line(reader, { first: field.index, past: field.index + 1 })
			KavaTypingClasses.overrides_checked(
				classes,
				{
					class_name: field.class_name,
					name,
					own: Field(field.shape),
					signatures: by_place,
					line: here.line,
					column: here.column,
				},
			)?
		}
		for (_, class) in classes.by_name.to_list() {
			for method in class.methods {
				KavaTypingClasses.overrides_checked(
					classes,
					{
						class_name: class.name,
						name: method.name,
						own: Method(method.at),
						signatures: by_place,
						line: method.at.line,
						column: method.at.column,
					},
				)?
			}
		}
		Ok(classes)
	}

	## **A SUBCLASS'S MEMBER KEEPS ITS PARENT'S TYPES.** A child's instance
	## fits its parent's place, and a call or a read through that place is
	## typed by the parent's declaration, so a method overriding its parent's
	## has exactly its parameter and result types (no wider result, no
	## narrower parameter, no untyped one for a typed one), a field
	## redeclared has its parent's type, and a field never shadows a method
	## or the other way round. Otherwise `a.get()` of an `A` that holds a
	## `B` could give a number where `i32` was proved, which a backend that
	## keeps an `i32` as an integer would truncate.
	overrides_checked : KavaClasses.Classes,
	{
		class_name : Str,
		name : Str,
		own : [Field(KavaTypes.Shape), Method(Ast.Where)],
		signatures : Dict(Ast.Where, KavaTypingTypes.FunctionTypes),
		line : U64,
		column : U64,
	} -> Try({}, Lexer.Fault)
	overrides_checked = |
		classes,
		{
			class_name,
			name,
			own,
			signatures,
			line,
			column,
		},
	| {
		parent = match KavaClasses.class_named(classes, class_name) {
			Ok(class) if class.parent != "" => class.parent
			_ => return Ok({})
		}
		inherited = (
			KavaClasses.field_of(classes, { class_name: parent, name }),
			KavaClasses.method_of(classes, { class_name: parent, name }),
		)
		refused = |why| Err({ why: "type: `${class_name}.${name}` ${why}", line, column })
		keeps = "a subclass's member keeps its parent's types"
		match (own, inherited) {
			(Field(shape), (Ok(above), _)) =>
				if shape == above {
					Ok({})
				} else {
					mine = KavaTypes.spelling(shape)
					theirs = KavaTypes.spelling(above)
					refused("is `${mine}`, and the field it redeclares is `${theirs}`: ${keeps}")
				}
			(Field(_), (_, Ok(_))) =>
				refused("is a field, and `${name}` above it a method: ${keeps}: rename one")
			(Method(at), (_, Ok(above_at))) => {
				mine = KavaTypingClasses.signature_text(name, signatures.get(at))
				theirs = KavaTypingClasses.signature_text(name, signatures.get(above_at))
				same = KavaTypingClasses.signature_types(signatures.get(at))
					== KavaTypingClasses.signature_types(signatures.get(above_at))
				if same {
					Ok({})
				} else {
					refused("is ${mine}, and the method it overrides is ${theirs}: ${keeps}")
				}
			}
			(Method(_), (Ok(_), _)) =>
				refused("is a method, and `${name}` above it a field: ${keeps}: rename one")
			_ => Ok({})
		}
	}

	## A method's signature as written, in backquotes, `get(x: i32):
	## number`, or the word untyped when no type is written.
	signature_text : Str, Try(KavaTypingTypes.FunctionTypes, [KeyNotFound]) -> Str
	signature_text = |name, found| match found {
		Ok(types) => {
			parameters = types.parameters.map(
				|parameter| {
					named = "${KavaTypingClasses.rest_mark(parameter)}${parameter.name}"
					match parameter.scalar {
						Typed(shape) => "${named}: ${KavaTypes.spelling(shape)}"
						Untyped => named
					}
				},
			)
			result = match types.result {
				Typed(shape) => ": ${KavaTypes.spelling(shape)}"
				Void => ": void"
				Untyped => ""
			}
			"`${name}(${Str.join_with(parameters, ", ")})${result}`"
		}
		Err(KeyNotFound) => "untyped"
	}

	## A signature's types alone, its parameters' names left out, so two
	## methods compare by what they take and give: a rest parameter is marked
	## (`...i32[]`), so an override can't trade one for an array parameter,
	## whose calls pass the array itself.
	signature_types : Try(KavaTypingTypes.FunctionTypes, [KeyNotFound]) -> Str
	signature_types = |found| match found {
		Ok(types) => {
			parameters = types.parameters.map(
				|parameter| {
					typed = match parameter.scalar {
						Typed(shape) => KavaTypes.spelling(shape)
						Untyped => "?"
					}
					"${KavaTypingClasses.rest_mark(parameter)}${typed}"
				},
			)
			result = match types.result {
				Typed(shape) => KavaTypes.spelling(shape)
				Void => "void"
				Untyped => "?"
			}
			"(${Str.join_with(parameters, ", ")}):${result}"
		}
		Err(KeyNotFound) => "untyped"
	}

	## A rest parameter's `...`, as a signature spells it; nothing for any
	## other parameter.
	rest_mark : KavaTypingTypes.ParameterTypes -> Str
	rest_mark = |parameter| if (parameter.rest) "..." else ""

	## TypeScript's type names that KavaScript has no type for, named apart
	## so the refusal says to write the value's own type, not to declare a
	## class. Any other unknown name is refused as naming no class.
	typescript_only_names : List(Str)
	typescript_only_names = ["any", "unknown", "object", "never", "undefined", "null", "symbol"]

	## Each class a type names, inside arrays and records too.
	classes_named : KavaTypes.Shape -> List(Str)
	classes_named = |shape| match shape {
		Instance(class_name) => [class_name]
		Items(inner) => KavaTypingClasses.classes_named(inner)
		Keyed(_, value) => KavaTypingClasses.classes_named(value)
		Record(fields) => {
			var $named = []
			for (_, field) in fields {
				$named = List.concat($named, KavaTypingClasses.classes_named(field))
			}
			$named
		}
		_ => []
	}

	## A declared field's value: a literal of its type, since the tree the
	## rules judge doesn't hold it.
	field_value_checked : KavaState.State,
	{
		class_name : Str,
		index : U64,
		shape : KavaTypes.Shape,
		initializer : KavaState.Stretch,
	} -> Try({}, Lexer.Fault)
	field_value_checked = |reader, field| {
		here = KavaState.token_at(reader, field.index)
		name = KavaState.one_line(reader, { first: field.index, past: field.index + 1 })
		declared = "${name}: ${KavaTypingShapes.name_of(field.shape)}"
		refused = |why| Err({
			why: "type: ${why}",
			line: here.line,
			column: here.column,
		})
		if field.initializer.first == field.initializer.past {
			owned = "`${field.class_name}`'s field `${name}`"
			return refused("${owned} has no value: write `${declared} = <a literal>;`")
		}
		first = KavaState.token_at(reader, field.initializer.first).kind
		count = field.initializer.past - field.initializer.first
		second = KavaState.token_at(reader, field.initializer.first + 1).kind
		# An integer field's literal is spelled as an integer
		# (KavaTypingShapes.is_integer_literal), after its `-` too.
		is_integer_token = |kind| match kind {
			Number(value, spelling) => KavaTypingShapes.is_integer_literal(value, spelling)
			_ => False
		}
		i32_high = KavaTypes.int32_range.high.to_f64()
		fits = match (field.shape, first) {
			(Number, Number(_, _)) => count == 1
			(Number, Punct("-")) => count == 2
			(
				Whole32,
				Number(value, _),
			) => count == 1 and is_integer_token(first) and value <= i32_high
			(Whole32, Punct("-")) => count == 2 and is_integer_token(second)
			(Whole64, Number(_, _)) => count == 1 and is_integer_token(first)
			(Whole64, Punct("-")) => count == 2 and is_integer_token(second)
			(Text, Text(_)) => count == 1
			(Text, TemplateWhole(_)) => count == 1
			(Boolean, Name("true")) => count == 1
			(Boolean, Name("false")) => count == 1
			(Items(_), Punct("[")) => count == 2 and second == Punct("]")
			_ => False
		}
		# An integer field's whole number spelled `2.0`: the integer to write.
		literal_token = if first == Punct("-") {
			second
		} else {
			first
		}
		is_integer_field = field.shape == Whole32 or field.shape == Whole64
		misspelled = match literal_token {
			Number(
				value,
				Decimal,
			) if is_integer_field and value.div_trunc_by(1.0) == value => Ok(value)
			_ => Err(Spelled)
		}
		match (fits, misspelled) {
			(True, _) => Ok({})
			(False, Ok(value)) => {
				sign = if first == Punct("-") {
					"-"
				} else {
					""
				}
				whole = "${sign}${KavaTypingSyntax.number_text(value)}"
				value_text = KavaState.one_line(reader, field.initializer)
				named = KavaTypingShapes.name_of(field.shape)
				spelled = "is spelled with a decimal point or an exponent"
				takes = "an ${named} takes an integer literal"
				refused("`${value_text}` ${spelled}, and ${takes}: write `${whole}`")
			}
			(False, Err(Spelled)) => {
				value_text = KavaState.one_line(reader, field.initializer)
				owned = "`${field.class_name}`'s field `${name}` is given `${value_text}`"
				rule = "a declared field's value is a literal of its type"
				set_it = "set `this.${name} = ${value_text}` in the constructor"
				fix = "write `${declared} = <a literal>;` and ${set_it}"
				refused("${owned}, and ${rule}: ${fix}")
			}
		}
	}
}
