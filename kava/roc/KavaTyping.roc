## This module holds KavaScript's type rules for its scalar types (`number`,
## `i32`, `i64`, `string`, `boolean`, `bigint`), judged on the program's tree
## as the ownership rules are (KavaOwnership.roc): the subset's parse of the
## program with every addition blanked out, each byte where it was, so the
## reader's typed places (`KavaState.typed_names` and `signatures`) land on
## the tree by line and column. kava/README.md's "The type rules" is the
## design; this is its core.
##
## **EACH EXPRESSION IS KNOWN OR UNKNOWN** (`KavaTypingTypes.Known`). A typed
## name, a conversion, a call of a declared function with a result type, and an
## operator on such values are `Declared`; a literal and a builtin's answer are
## `Plain`: they fit a place of their type, but plain arithmetic on them alone
## is JavaScript's own and held to nothing, so untyped code compiles as it does
## today. An integer literal (`Literal`) takes its type from its context: a
## typed place, or the other side of an operator. Anything else is `Unknown`,
## and an unknown value fits no typed place.
##
## **AN UNTYPED LOCAL HAS ITS INITIALIZER'S TYPE**, fixed where it is declared,
## and every later write is held to it (`KavaTypingSweep.write_rule`). A local
## that starts as an integer literal, is declared with no value, or is given a
## value of no known type has none: it fits no typed place, takes no typed
## array, and a typed number written to the first kind is refused
## (`KavaTypingLocals.literal_written`). So the program is walked once: each
## function body at the end of the body (or the program) it is written in
## (`KavaTypingSweep.function`), where every declaration it can see has been
## met, its findings reported where it is written (`KavaTypingTypes.Finding`).
##
## **AN INTEGER'S ARITHMETIC TRAPS** past its type's range, as Roc's does: each
## place found (`KavaTypingProved.Trap`) is written as a checked call in checked
## and counted builds (`checked_edits`), and strip mode writes the plain
## operators. The conversions `toI32`, `toI64`, `toNumber` and `divTrunc(a, b)`
## are kava's names, written as plain JavaScript by strip mode (`strip_edits`).
## js-x86 compiles each trap to throw what checked mode throws
## (kava/roc/KavaFacts.roc, x86/roc/TypedLowering.roc).
import Edits
import KavaChecks
import KavaClasses
import KavaState
import KavaTypes
import KavaTypingExpressions
import KavaTypingLocals
import KavaTypingProved
import KavaTypingReasons
import KavaTypingShapes
import KavaTypingSweep
import KavaTypingSyntax
import KavaTypingTypes
import js.Ast
import js.Lexer

KavaTyping :: [].{

	## The program's types judged: the traps found, or the first fault.
	found_in : KavaState.State, Ast.Program -> Try(KavaTypingProved.Proved, Lexer.Fault)
	found_in = |reader, tree| {
		for met in reader.uses {
			if met.role == Bound and KavaTypingShapes.reserved.contains(met.name) {
				forbidden = "a program may not declare it: rename it"
				return Err({
					why: "type: `${met.name}` is kava's own conversion: ${forbidden}",
					line: met.line,
					column: met.column,
				})
			}
		}
		uses_conversion = reader.uses.any(|met| KavaTypingShapes.reserved.contains(met.name))
		has_types = !reader.typed_names.is_empty() or !reader.signatures.is_empty()
		is_untyped = !has_types and reader.typed_fields.is_empty()
		if is_untyped and !uses_conversion {
			return Ok(KavaTypingProved.nothing_proved)
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		is_scalar = |typed| KavaTypingShapes.scalar_of(typed.shape) != Untyped
		facts = {
			names: reader.typed_names.keep_if(is_scalar).map(
				|typed| {
					here = placed(typed.index)
					scalar = match KavaTypingShapes.scalar_of(typed.shape) {
						Typed(found) => found
						Untyped => Number
					}
					{
						line: here.line,
						column: here.column,
						scalar: scalar,
					}
				},
			),
			signatures: reader.signatures.map(
				|signature| {
					here = placed(signature.site)
					{
						line: here.line,
						column: here.column,
						signature: {
							name: "",
							parameters: signature.parameters.map(
								|parameter| {
									name: parameter.name,
									scalar: match parameter.shape {
										Typed(shape, _) => KavaTypingShapes.scalar_of(shape)
										Untyped => Untyped
									},
									rest: parameter.rest,
								},
							),
							result: match signature.result {
								Typed(shape, _) => match KavaTypingShapes.scalar_of(shape) {
									Typed(scalar) => Typed(scalar)
									Untyped => Untyped
								}
								Void => Void
								Untyped => Untyped
							},
						},
					}
				},
			),
		}
		classes = KavaTyping.classes_checked(reader, { tree, facts })?
		typed_facts = {
			names: KavaTyping.values_by_place(
				facts.names.map(|fact| ({ line: fact.line, column: fact.column }, fact.scalar)),
			),
			signatures: KavaTyping.values_by_place(
				facts.signatures.map(
					|fact| ({ line: fact.line, column: fact.column }, fact.signature),
				),
			),
			classes,
			expects: reader.expects.map(|expected| expected.span),
		}
		judged = KavaTyping.sweep_through(tree, typed_facts)
		in_order = |findings, { body_findings, given }| {
			KavaTyping.findings_in_order(findings, { bodies: judged.bodies, body_findings, given })
		}
		literal_faults = |variable| match judged.literal_given.get(variable) {
			Ok(numbers) => [KavaTypingLocals.literal_fault(numbers)]
			Err(KeyNotFound) => []
		}
		faults = in_order(
			judged.faults,
			{ body_findings: |body| body.faults, given: literal_faults },
		)
		coercion_faults = in_order(
			judged.coercion_faults,
			{ body_findings: |body| body.coercion_faults, given: |_| [] },
		)
		is_unmet = |span| !judged.expects_met.contains(span.first)
		unmet = typed_facts.expects.find_first(is_unmet).map_ok(
			|span| {
				why: "type: an `expect` states a comparison or a call, not a lone literal",
				line: span.first.line,
				column: span.first.column,
			},
		)
		reported = match faults.first() {
			Ok(fault) => Ok(fault)
			Err(ListWasEmpty) => match unmet {
				Ok(fault) => Ok(fault)
				Err(_) => coercion_faults.first()
			}
		}
		match reported {
			Ok(fault) => Err(fault)
			Err(ListWasEmpty) => {
				declared_fields = reader.typed_fields.map(|field| placed(field.index))
				var $bindings = KavaTyping.bindings_of(judged)
				for parameter in reader.typed_parameters {
					match KavaTypingShapes.scalar_of(parameter.shape) {
						Typed(proved) => {
							$bindings = $bindings.insert(placed(parameter.index), proved)
						}
						Untyped => {}
					}
				}
				Ok({
					traps: in_order(
						judged.traps,
						{ body_findings: |body| body.traps, given: |_| [] },
					),
					declared_fields,
					bindings: $bindings,
					expressions: judged.expressions,
					signatures: judged.signatures,
				})
			}
		}
	}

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
			for class_name in KavaTyping.classes_named(typed.shape) {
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
			if KavaTyping.typescript_only_names.contains(class_name) {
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
			KavaTyping.field_value_checked(reader, field)?
		}
		# A subclass's member keeps its parent's types (`overrides_checked`).
		by_place = KavaTyping.values_by_place(
			facts.signatures.map(|fact| ({ line: fact.line, column: fact.column }, fact.signature)),
		)
		for field in reader.typed_fields {
			here = KavaState.token_at(reader, field.index)
			name = KavaState.one_line(reader, { first: field.index, past: field.index + 1 })
			KavaTyping.overrides_checked(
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
				KavaTyping.overrides_checked(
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
				mine = KavaTyping.signature_text(name, signatures.get(at))
				theirs = KavaTyping.signature_text(name, signatures.get(above_at))
				same = KavaTyping.signature_types(signatures.get(at))
					== KavaTyping.signature_types(signatures.get(above_at))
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
					named = "${KavaTyping.rest_mark(parameter)}${parameter.name}"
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
					"${KavaTyping.rest_mark(parameter)}${typed}"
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
		Items(inner) => KavaTyping.classes_named(inner)
		Keyed(_, value) => KavaTyping.classes_named(value)
		Record(fields) => {
			var $named = []
			for (_, field) in fields {
				$named = List.concat($named, KavaTyping.classes_named(field))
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
		is_whole = |value| value.div_trunc_by(1.0) == value
		fits = match (field.shape, first) {
			(Number, Number(_)) => count == 1
			(Number, Punct("-")) => count == 2
			(Whole32, Number(value)) => count == 1 and is_whole(value) and value <= 2147483647.0
			(Whole32, Punct("-")) => count == 2
			(
				Whole64,
				Number(value),
			) => count == 1 and is_whole(value) and value <= 9007199254740991.0
			(Whole64, Punct("-")) => count == 2
			(Text, Text(_)) => count == 1
			(Text, TemplateWhole(_)) => count == 1
			(Boolean, Name("true")) => count == 1
			(Boolean, Name("false")) => count == 1
			(Items(_), Punct("[")) => count == 2 and second == Punct("]")
			_ => False
		}
		if fits {
			Ok({})
		} else {
			value_text = KavaState.one_line(reader, field.initializer)
			owned = "`${field.class_name}`'s field `${name}` is given `${value_text}`"
			rule = "a declared field's value is a literal of its type"
			set_it = "set `this.${name} = ${value_text}` in the constructor"
			fix = "write `${declared} = <a literal>;` and ${set_it}"
			refused("${owned}, and ${rule}: ${fix}")
		}
	}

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
		}
		KavaTyping.deferred_walked(KavaTyping.block(walk, tree))
	}

	## What the walk found, in the order a walk that met each function body
	## where it is written would have found it.
	findings_in_order : List(KavaTypingTypes.Finding(a)),
	{
		bodies : Dict(U64, KavaTypingTypes.BodyFound),
		body_findings : KavaTypingTypes.BodyFound -> List(KavaTypingTypes.Finding(a)),
		given : KavaTypingTypes.Variable -> List(a),
	} -> List(a)
	findings_in_order = |findings, { bodies, body_findings, given }| {
		var $all = []
		for each in findings {
			match each {
				Met(one) => {
					$all = $all.append(one)
				}
				Body(number) => {
					why = "KavaTyping.findings_in_order: each body met is walked"
					body = bodies.get(number) ?? crash why
					found = body_findings(body)
					inner = KavaTyping.findings_in_order(found, { bodies, body_findings, given })
					$all = List.concat($all, inner)
				}
				Given(variable) => {
					$all = List.concat($all, given(variable))
				}
			}
		}
		$all
	}

	## Each named local's proved type by its declaring place, from the table
	## at the walk's end: a typed name's, or its initializer's.
	bindings_of : KavaTypingSweep.Sweep -> Dict(Ast.Where, KavaTypes.Shape)
	bindings_of = |walk| {
		var $places = Dict.empty()
		for (at, variable) in walk.declared {
			proved = match walk.bindings.get(variable) {
				Ok({ binding: Typed(shape), .. }) => Ok(shape)
				Ok({ binding: Local(Declared(shape)), .. }) => Ok(shape)
				# An inferred array is no proved type: untyped code may change it.
				Ok({ binding: Local(Plain(shape)), .. }) if !KavaTypingShapes.is_changeable(shape) => {
					Ok(shape)
				}
				_ => Err(Unproved)
			}
			match proved {
				Ok(shape) => {
					$places = $places.insert(at, shape)
				}
				Err(Unproved) => {}
			}
		}
		$places
	}

	block : KavaTypingSweep.Sweep, Ast.Block -> KavaTypingSweep.Sweep
	block = |walk, code| match code.scoping {
		Scoped(_) => {
			# The scopes are read before the walk goes in, so nothing keeps
			# the outer walk alive while the inner one grows its tables
			# (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTyping.statements(KavaTypingSweep.scope_entered(walk), code.statements)
			KavaTypingSweep.scope_left(inside, outer_scopes)
		}
		Unscoped => KavaTyping.statements(walk, code.statements)
	}

	## The statements in order, the functions they declare bound first (a
	## declaration is hoisted).
	statements : KavaTypingSweep.Sweep, List(Ast.Statement) -> KavaTypingSweep.Sweep
	statements = |walk, codes| {
		outer_pending = walk.pending_declarations
		var $walk = walk
		for each in codes {
			match each {
				FunctionDeclaration(boxed, slot) => {
					definition = boxed.unbox()
					match KavaTypingSweep.variable_of($walk, slot) {
						Ok(variable) => {
							signature = {
								..KavaTypingSweep.signature_at($walk, definition.at),
								name: definition.name,
							}
							$walk = KavaTypingSweep.bound(
								$walk,
								{
									variable,
									name: definition.name,
									binding: Callable(signature),
								},
							)
						}
						Err(Unplaced) => {}
					}
				}
				Declare(_, declarators) => {
					for declarator in declarators {
						match declarator.pattern {
							Leaf(ToName(_, slot, at)) =>
								match KavaTypingSweep.variable_of($walk, slot) {
									Ok(variable) => {
										pending = $walk.pending_declarations.insert(variable, at)
										$walk = { ..$walk, pending_declarations: pending }
									}
									Err(Unplaced) => {}
								}
							_ => {}
						}
					}
				}
				_ => {}
			}
		}
		for each in codes {
			$walk = KavaTyping.statement($walk, each)
		}
		{ ..$walk, pending_declarations: outer_pending }
	}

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
		# expect is reported at its own span's place (`found_in`).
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

	statement : KavaTypingSweep.Sweep, Ast.Statement -> KavaTypingSweep.Sweep
	statement = |walk, code| match code {
		Expression(value) => {
			(typed, known) = KavaTypingExpressions.free_type(walk, value)
			KavaTyping.expect_held(typed, { code: value, known })
		}
		Declare(binding, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = KavaTyping.declaration($walk, { binding, declarator })
				$walk = match declarator.pattern {
					Leaf(ToName(_, slot, _)) =>
						match KavaTypingSweep.variable_of($walk, slot) {
							Ok(variable) => {
								..$walk,
								pending_declarations: $walk.pending_declarations.remove(variable),
							}
							Err(Unplaced) => $walk
						}
					_ => $walk
				}
			}
			$walk
		}
		FunctionDeclaration(boxed, _) => KavaTypingSweep.function(walk, boxed.unbox())
		If(test, yes, no) => {
			tested = KavaTypingExpressions.free_type(walk, test).0
			KavaTyping.statement(KavaTyping.statement(tested, yes), no)
		}
		While(loop) => KavaTyping.statement(KavaTypingExpressions.free_type(walk, loop.test).0, loop.body)
		For(loop) => {
			# Read before the walk goes in (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTypingSweep.scope_entered(walk)
			started = KavaTyping.statement(inside, loop.init)
			tested = match loop.test {
				Tested(test) => KavaTypingExpressions.free_type(started, test).0
				Always => started
			}
			stepped_on = match loop.update {
				Updated(each_update) => KavaTypingExpressions.free_type(tested, each_update).0
				NoUpdate => tested
			}
			KavaTypingSweep.scope_left(KavaTyping.statement(stepped_on, loop.body), outer_scopes)
		}
		ForOf(loop) => {
			(iterated, known) = KavaTyping.iterated_item(walk, loop.iterable)
			inside = KavaTypingSweep.scope_entered(iterated)
			named = match (known, loop.pattern) {
				(Declared(Items(item)), Leaf(ToName(name, slot, at))) =>
					match KavaTypingSweep.variable_of(inside, slot) {
						Ok(variable) => KavaTypingSweep.bound(
							KavaTypingSweep.with_declared(inside, { at, variable }),
							{ variable, name, binding: Typed(item) },
						)
						Err(Unplaced) => inside
					}
				# A typed Map's entry, `[key, value]`, each name typed by the Map's.
				(
					Declared(Keyed(key_type, value_type)),
					ArrayPattern(
						[
							Item(Leaf(ToName(key_name, key_slot, key_at)), NoDefault),
							Item(Leaf(ToName(value_name, value_slot, value_at)), NoDefault),
						],
						NoRest,
					),
				) => {
					keyed = KavaTyping.typed_name(
						inside,
						{
							name: key_name,
							slot: key_slot,
							at: key_at,
							shape: key_type,
						},
					)
					KavaTyping.typed_name(
						keyed,
						{
							name: value_name,
							slot: value_slot,
							at: value_at,
							shape: value_type,
						},
					)
				}
				(Declared(Items(item)), pattern) => KavaTypingExpressions.take_apart(
					inside,
					{
						pattern,
						shape: item,
						at: loop.at,
						head: LoopHead,
					},
				)
				(_, pattern) => {
					why = match loop.iterable {
						ArrayLit(_, _) => LoopHeadItem
						_ => UnknownItem
					}
					KavaTypingExpressions.pattern_unknown(inside, { pattern, why })
				}
			}
			defaulted = KavaTypingExpressions.pattern_defaults_held(named, loop.pattern)
			KavaTypingSweep.scope_left(KavaTyping.statement(defaulted, loop.body), walk.scopes)
		}
		BlockStatement(inner) => KavaTyping.block(walk, inner)
		Return(value) => KavaTyping.check_return(walk, value)
		Throw(value, at) if KavaTypingSweep.is_typed_code(walk) => KavaTypingSweep.with_refusal(
			KavaTypingExpressions.free_type(walk, value).0,
			{
				at,
				why: Str.join_with(
					[
						"`throw` is refused in typed KavaScript, since a typed program catches ",
						"nothing: return a value that says what went wrong, ",
						"or let a trap stop the program",
					],
					"",
				),
			},
		)
		Throw(value, at) => KavaTyping.thrown_held(walk, { thrown: value, at })
		Try({ handler, .. }) if KavaTypingSweep.is_typed_code(walk) => KavaTypingSweep.with_refusal(
			walk,
			{
				at: match handler {
					Caught(clause) => clause.at
					Uncaught => walk.here
				},
				why: Str.concat(
					"`try` is refused in typed KavaScript, since a trap can't be caught: ",
					"return a value that says what went wrong, and test it where it is called",
				),
			},
		)
		Try({ block: tried, handler, finalizer }) => {
			after_try = KavaTyping.block(walk, tried)
			after_catch = match handler {
				Caught(clause) =>
					match clause.parameter {
						Bound(pattern) => {
							outer_scopes = after_try.scopes
							inside = KavaTypingSweep.scope_entered(after_try)
							named = KavaTypingExpressions.pattern_defaults_held(
								KavaTypingExpressions.pattern_unknown(
									inside,
									{ pattern: pattern, why: Caught },
								),
								pattern,
							)
							KavaTypingSweep.scope_left(
								KavaTyping.block(named, clause.body),
								outer_scopes,
							)
						}
						Unbound => KavaTyping.block(after_try, clause.body)
					}
				Uncaught => after_try
			}
			match finalizer {
				Finally(final_block) => KavaTyping.block(after_catch, final_block)
				NoFinally => after_catch
			}
		}
		Switch(switch) => {
			compared = KavaTypingExpressions.free_type(walk, switch.discriminant).0
			inside = match switch.scoping {
				Scoped(_) => KavaTypingSweep.scope_entered(compared)
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(test) => KavaTypingExpressions.free_type($walk, test).0
					Otherwise => $walk
				}
				$walk = KavaTyping.statements($walk, each.statements)
			}
			KavaTypingSweep.scope_left($walk, compared.scopes)
		}
		Labelled(_, body) => KavaTyping.statement(walk, body)
		_ => walk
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
		here = KavaTyping.name_declared({ ..walk, here: declarator.at }, declarator.pattern)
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
						typed = KavaTypingSweep.bound(here, { variable, name, binding: Typed(scalar) })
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
									here,
									{ variable, name, binding: Callable(signature) },
								)
								KavaTypingSweep.function(callable, definition)
							}
							Initialized(value) => {
								(after, known) = KavaTypingExpressions.free_type(here, value)
								KavaTypingSweep.bound(after, { variable, name, binding: Local(known) })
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
							_ => KavaTypingExpressions.pattern_unknown(after, { pattern, why: BoundByPattern })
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
	thrown_held : KavaTypingSweep.Sweep, { thrown : Ast.Expression, at : Ast.Where } -> KavaTypingSweep.Sweep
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
			walked = KavaTyping.deferred_walked(KavaTyping.function_walked(inside, met.definition))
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
		$walk = KavaTyping.parameter_defaults_held(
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
		$walk = KavaTyping.statements($walk, definition.statements)
		$walk = match signature.result {
			Typed(scalar) if !KavaTypingSyntax.ends(definition.statements) => KavaTypingSweep.with_refusal(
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

	check_return : KavaTypingSweep.Sweep, Ast.Expression -> KavaTypingSweep.Sweep
	check_return = |walk, value| match walk.results.last() {
		Ok({ role: Comparator, result: Typed(scalar), .. }) => {
			(after, known) = KavaTypingExpressions.free_type(walk, value)
			if KavaTypingReasons.is_fit(known, scalar) or known == Literal {
				after
			} else {
				text = KavaTypingSyntax.text_of(value)
				orders = "a comparator answers a number, which `sort` orders by,"
				not_one = "${orders} and `${text}` isn't one"
				why = "${not_one}: write `(a, b) => a - b`, or `a < b ? -1 : 1`"
				KavaTypingSweep.with_refusal(after, { at: KavaTypingSyntax.place_of(value, walk.here), why })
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
	iterated_item : KavaTypingSweep.Sweep, Ast.Expression -> (KavaTypingSweep.Sweep, KavaTypingTypes.Known)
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

	index_at : KavaState.State, Ast.Where -> U64
	index_at = |reader, at| {
		# The tokens are in the program's order, so the first at or past `at`
		# is found by halving.
		is_before = |token| {
			is_on_the_line = token.line == at.line and token.column < at.column
			token.line < at.line or is_on_the_line
		}
		var $low = 0
		var $high = reader.tokens.len()
		while $low < $high {
			middle = ($low + $high) // 2
			if is_before(KavaState.token_at(reader, middle)) {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		match reader.tokens.get($low) {
			Ok(token) if token.line == at.line and token.column == at.column => $low
			_ => 0
		}
	}

	binary_precedence : Lexer.TokenKind -> U64
	binary_precedence = |kind| match kind {
		Punct("??") => 3
		Punct("||") => 3
		Punct("&&") => 4
		Punct("|") => 5
		Punct("^") => 6
		Punct("&") => 7
		Punct("===") => 8
		Punct("!==") => 8
		Punct("==") => 8
		Punct("!=") => 8
		Punct("<") => 9
		Punct("<=") => 9
		Punct(">") => 9
		Punct(">=") => 9
		Name("instanceof") => 9
		Punct("<<") => 10
		Punct(">>") => 10
		Punct(">>>") => 10
		Punct("+") => 11
		Punct("-") => 11
		Punct("*") => 12
		Punct("/") => 12
		Punct("%") => 12
		Punct("**") => 13
		_ => 0
	}

	is_operand_end : Lexer.TokenKind -> Bool
	is_operand_end = |kind| match kind {
		Name(word) => ![
			"return",
			"typeof",
			"void",
			"new",
			"delete",
			"case",
			"throw",
			"else",
			"do",
			"in",
			"of",
			"instanceof",
			"yield",
		].contains(word)
		Number(_) => True
		Text(_) => True
		TemplateWhole(_) => True
		TemplateTail(_) => True
		Punct(")") => True
		Punct("]") => True
		_ => False
	}

	is_prefix : Lexer.TokenKind -> Bool
	is_prefix = |kind| match kind {
		Punct("!") => True
		Punct("~") => True
		Punct("-") => True
		Punct("+") => True
		Punct("++") => True
		Punct("--") => True
		Name("typeof") => True
		Name("void") => True
		Name("new") => True
		_ => False
	}

	## The token that opens the bracket closed at `index`.
	opener_of : KavaState.State, U64 -> U64
	opener_of = |reader, index| {
		var $depth = 0
		var $at = index
		var $done = False
		while !$done {
			kind = KavaState.token_at(reader, $at).kind
			$depth = match kind {
				Punct(")") => $depth + 1
				Punct("]") => $depth + 1
				Punct("}") => $depth + 1
				TemplateTail(_) => $depth + 1
				Punct("(") => $depth - 1
				Punct("[") => $depth - 1
				Punct("{") => $depth - 1
				TemplateHead(_) => $depth - 1
				_ => $depth
			}
			if $depth == 0 or $at == 0 {
				$done = True
			} else {
				$at = $at - 1
			}
		}
		$at
	}

	## The first token of the left operand of the operator at `index`.
	left_start : KavaState.State, U64 -> U64
	left_start = |reader, index| {
		precedence = KavaTyping.binary_precedence(KavaState.token_at(reader, index).kind)
		var $first = index
		var $at = index
		var $needs_end = True
		var $done = index == 0
		while !$done {
			$at = $at - 1
			kind = KavaState.token_at(reader, $at).kind
			if $needs_end {
				match kind {
					Punct(")") => {
						$first = KavaTyping.opener_of(reader, $at)
						$at = $first
						$needs_end = False
					}
					Punct("]") => {
						$first = KavaTyping.opener_of(reader, $at)
						$at = $first
						$needs_end = False
					}
					TemplateTail(_) => {
						$first = KavaTyping.opener_of(reader, $at)
						$at = $first
						$needs_end = False
					}
					Punct("++") => {
						$first = $at
					}
					Punct("--") => {
						$first = $at
					}
					_ =>
						if KavaTyping.is_operand_end(kind) {
							$first = $at
							$needs_end = False
						} else {
							$done = True
						}
				}
			} else {
				first_kind = KavaState.token_at(reader, $first).kind
				is_called = first_kind == Punct("(") or first_kind == Punct("[")
				before = if $at == 0 {
					Punct(";")
				} else {
					KavaState.token_at(reader, $at - 1).kind
				}
				is_sign = kind == Punct("-") or kind == Punct("+")
				if kind == Punct(".") or kind == Punct("?.") {
					$needs_end = True
				} else if is_called and KavaTyping.is_operand_end(kind) {
					$at = $at + 1
					$needs_end = True
				} else if KavaTyping.is_prefix(kind) and !is_sign {
					$first = $at
				} else if is_sign and !KavaTyping.is_operand_end(before) {
					$first = $at
				} else {
					other = KavaTyping.binary_precedence(kind)
					is_left_bound = other == precedence and precedence != 13 and other != 0
					if other > precedence or is_left_bound {
						$needs_end = True
					} else {
						$done = True
					}
				}
			}
			if $at == 0 {
				$done = True
			}
		}
		$first
	}

	## The last token of the right operand of the operator at `index`, of
	## precedence `precedence` (an assignment's is 2, a unary operator's 14).
	right_end : KavaState.State, { index : U64, precedence : U64 } -> U64
	right_end = |reader, { index, precedence }| {
		var $last = index
		var $at = index + 1
		var $needs_start = True
		var $done = False
		while !$done {
			kind = KavaState.token_at(reader, $at).kind
			if $needs_start {
				if KavaTyping.is_prefix(kind) {
					$last = $at
					$at = $at + 1
				} else {
					match kind {
						Punct("(") => {
							$last = KavaState.past_closing(reader, $at) - 1
							$at = $last + 1
							$needs_start = False
						}
						Punct("[") => {
							$last = KavaState.past_closing(reader, $at) - 1
							$at = $last + 1
							$needs_start = False
						}
						TemplateHead(_) => {
							$last = KavaState.past_closing(reader, $at) - 1
							$at = $last + 1
							$needs_start = False
						}
						_ =>
							if KavaTyping.is_operand_end(kind) {
								$last = $at
								$at = $at + 1
								$needs_start = False
							} else {
								$done = True
							}
					}
				}
			} else {
				match kind {
					Punct(".") => {
						$last = $at + 1
						$at = $at + 2
					}
					Punct("?.") => {
						$last = $at + 1
						$at = $at + 2
					}
					Punct("(") => {
						$last = KavaState.past_closing(reader, $at) - 1
						$at = $last + 1
					}
					Punct("[") => {
						$last = KavaState.past_closing(reader, $at) - 1
						$at = $last + 1
					}
					Punct("++") => {
						$last = $at
						$at = $at + 1
					}
					Punct("--") => {
						$last = $at
						$at = $at + 1
					}
					_ => {
						other = KavaTyping.binary_precedence(kind)
						is_ternary = precedence == 2 and (kind == Punct("?") or kind == Punct(":"))
						is_right_bound = other == precedence and precedence == 13
						if is_ternary or (other != 0 and (other > precedence or is_right_bound)) {
							$at = $at + 1
							$needs_start = True
						} else {
							$done = True
						}
					}
				}
			}
			if KavaState.token_at(reader, $at).kind == End {
				$done = True
			}
		}
		$last
	}

	Patch : [
		Open(U64, U64, Str),
		Close(U64, U64, Str),
		Swap(Edits.Edit),
	]

	## Strip mode's edits: each conversion written as the plain JavaScript it
	## stands for.
	strip_edits : KavaState.State, KavaTypingProved.Proved -> List(Edits.Edit)
	strip_edits = |reader, found| {
		var $edits = []
		for trap in found.traps {
			name_index = KavaTyping.index_at(reader, trap.at)
			named = KavaState.token_at(reader, name_index)
			match trap.kind {
				Converted(_) => {
					$edits = $edits.append({
						start: named.start,
						end: named.end,
						text: "",
					})
				}
				Kept => {
					$edits = $edits.append({
						start: named.start,
						end: named.end,
						text: "",
					})
				}
				Divided => {
					divided = { name_index, rounding: "trunc" }
					$edits = List.concat($edits, KavaTyping.division_edits(reader, divided))
				}
				Floored => {
					floored = { name_index, rounding: "floor" }
					$edits = List.concat($edits, KavaTyping.division_edits(reader, floored))
				}
				Wrapped => {
					# `wrapI32(x)` as `((x) | 0)`, JavaScript's own ToInt32.
					opened = KavaState.token_at(reader, name_index + 1)
					close_index = KavaState.past_closing(reader, name_index + 1) - 1
					closed = KavaState.token_at(reader, close_index)
					wrapped = [
						{
							start: named.start,
							end: opened.end,
							text: "((",
						},
						{
							start: closed.start,
							end: closed.end,
							text: ") | 0)",
						},
					]
					$edits = List.concat($edits, wrapped)
				}
				_ => {}
			}
		}
		$edits
	}

	## `divTrunc(a, b)` as `Math.trunc((a) / (b))`, and `divFloor(a, b)` as
	## `Math.floor((a) / (b))`, by `rounding`.
	division_edits : KavaState.State, { name_index : U64, rounding : Str } -> List(Edits.Edit)
	division_edits = |reader, { name_index, rounding }| {
		named = KavaState.token_at(reader, name_index)
		open_index = name_index + 1
		opened = KavaState.token_at(reader, open_index)
		close_index = KavaState.past_closing(reader, open_index) - 1
		closed = KavaState.token_at(reader, close_index)
		var $at = open_index + 1
		var $comma = open_index
		while $at < close_index and $comma == open_index {
			kind = KavaState.token_at(reader, $at).kind
			if kind == Punct(",") {
				$comma = $at
			} else if kind == Punct("(") or kind == Punct("[") or kind == Punct("{") {
				$at = KavaState.past_closing(reader, $at) - 1
			}
			$at = $at + 1
		}
		comma = KavaState.token_at(reader, $comma)
		[
			{
				start: named.start,
				end: opened.end,
				text: "Math.${rounding}((",
			},
			{
				start: comma.start,
				end: comma.end,
				text: ") / (",
			},
			{
				start: closed.start,
				end: closed.end,
				text: "))",
			},
		]
	}

	patches_of : KavaState.State, KavaTypingProved.Trap -> List(KavaTyping.Patch)
	patches_of = |reader, trap| {
		index = KavaTyping.index_at(reader, trap.at)
		here = KavaState.token_at(reader, index)
		named = KavaTypingShapes.name_of(trap.scalar)
		placed = |at| {
			token = KavaState.token_at(reader, at)
			column = token.column.to_str()
			line = token.line.to_str()
			KavaChecks.string_literal("${reader.file}, line ${line}, column ${column}")
		}
		place = placed(index)
		# The operator alone and its place, never the operation's text, whose
		# size grows with the expression (compile/long_expression.kava).
		said = |operator, at| "${KavaChecks.string_literal("`${operator}`")}, ${placed(at)}"
		spoken = KavaState.one_line(reader, { first: index, past: index + 1 })
		span = |first, last| {
			start = KavaState.token_at(reader, first).start
			end = KavaState.token_at(reader, last).end
			{ start, end, size: end - start }
		}
		match trap.kind {
			Overflow => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(
					reader,
					{ index, precedence: KavaTyping.binary_precedence(here.kind) },
				)
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said(spoken, index)})"),
				]
			}
			Remainder => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(reader, { index, precedence: 12 })
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_rem_${named}("),
					Swap({
						start: here.start,
						end: here.end,
						text: ",",
					}),
					Close(whole.end, whole.size, ", ${said("%", index)})"),
				]
			}
			Negated => {
				last = KavaTyping.right_end(reader, { index, precedence: 14 })
				whole = span(index, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said("-", index)})"),
				]
			}
			Compound(operator_text) => {
				# `x += e` or `r.n += e` at its target, its operator after it.
				operator_index = KavaTyping.first_punct(
					reader,
					{
						index,
						puncts: [
							"+=",
							"-=",
							"*=",
							"%=",
							"|=",
							"&=",
							"^=",
							"<<=",
							">>=",
							">>>=",
						],
					},
				)
				operator_token = KavaState.token_at(reader, operator_index)
				name = KavaState.one_line(reader, { first: index, past: operator_index })
				last = KavaTyping.right_end(reader, { index: operator_index, precedence: 2 })
				whole = span(index, last)
				opened = if operator_text == "%=" {
					"= $kava_rem_${named}(${name}, ("
				} else {
					plain = Str.drop_suffix(operator_text, "=")
					"= $kava_${named}(${name} ${plain} ("
				}
				[
					Swap({
						start: operator_token.start,
						end: operator_token.end,
						text: opened,
					}),
					Close(whole.end, whole.size, "), ${said(operator_text, operator_index)})"),
				]
			}
			Stepped(step, fixity) => {
				# `x++` or `r.n++` from its target to its operator; `++x` from its
				# operator to its target's end.
				(name_first, name_past, last, step_index) = match fixity {
					Postfix => {
						operator_index = KavaTyping.first_punct(
							reader,
							{ index, puncts: ["++", "--"] },
						)
						(index, operator_index, operator_index, operator_index)
					}
					Prefix => {
						target_end = KavaTyping.right_end(reader, { index, precedence: 14 })
						(
							index + 1,
							target_end + 1,
							target_end,
							index,
						)
					}
				}
				name = KavaState.one_line(reader, { first: name_first, past: name_past })
				whole = span(index, last)
				sign = if step == Increment {
					"+"
				} else {
					"-"
				}
				back = if step == Increment {
					"-"
				} else {
					"+"
				}
				stepped = "${sign}${sign}"
				stepped_call = "$kava_${named}(${name} ${sign} 1, ${said(stepped, step_index)})"
				written = "${name} = ${stepped_call}"
				text = match fixity {
					Postfix => "(${written}, ${name} ${back} 1)"
					Prefix => "(${written})"
				}
				[Swap({ start: whole.start, end: whole.end, text })]
			}
			Divided => {
				close_index = KavaState.past_closing(reader, index + 1) - 1
				closed = KavaState.token_at(reader, close_index)
				[
					Swap({
						start: here.start,
						end: here.end,
						text: "$kava_div_${named}",
					}),
					Close(closed.start, 0, ", ${said("divTrunc", index)}"),
				]
			}
			Floored => {
				close_index = KavaState.past_closing(reader, index + 1) - 1
				closed = KavaState.token_at(reader, close_index)
				[
					Swap({
						start: here.start,
						end: here.end,
						text: "$kava_floor_div_${named}",
					}),
					Close(closed.start, 0, ", ${said("divFloor", index)}"),
				]
			}
			Wrapped => [
				Swap({
					start: here.start,
					end: here.end,
					text: "$kava_wrap_i32",
				}),
			]
			Converted(target) => {
				close_index = KavaState.past_closing(reader, index + 1) - 1
				closed = KavaState.token_at(reader, close_index)
				[
					Swap({
						start: here.start,
						end: here.end,
						text: "$kava_to_${KavaTypingShapes.name_of(target)}",
					}),
					Close(closed.start, 0, ", ${place}"),
				]
			}
			Kept => [
				Swap({
					start: here.start,
					end: here.end,
					text: "",
				}),
			]
			Absolute => {
				# `Math.abs(x)`, its trap at its `(`, three tokens past `Math`.
				close_index = KavaState.past_closing(reader, index) - 1
				whole = span(index - 3, close_index)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said("Math.abs", index - 3)})"),
				]
			}
			Indexed => {
				# `xs[i]`, its trap at its `[`, as `$kava_item(xs, (i), ...)`; an
				# optional chain's `xs?.[i]`, its trap at its `?.`, the same, since
				# a typed array is never `undefined` (F25).
				bracket = match KavaState.token_at(reader, index).kind {
					Punct("?.") => index + 1
					_ => index
				}
				opened = KavaState.token_at(reader, bracket)
				first = KavaTyping.object_start(reader, index)
				close_index = KavaState.past_closing(reader, bracket) - 1
				closed = KavaState.token_at(reader, close_index)
				whole = span(first, close_index)
				[
					Open(whole.start, whole.size, "$kava_item("),
					Swap({
						start: here.start,
						end: opened.end,
						text: ", (",
					}),
					Swap({
						start: closed.start,
						end: closed.end,
						text: "), ${said("[]", index)})",
					}),
				]
			}
			Missing => {
				method = KavaState.one_line(reader, { first: index - 1, past: index })
				KavaTyping.held_patches(reader, { index, said: said(method, index - 1) })
			}
			Stored => {
				# `xs[i] = v` as `$kava_slot(xs, (i), ...).item = v`: the slot's
				# setter tests the index when the store lands, after `v` is
				# walked, against the length then, as JavaScript's store does.
				parts = KavaTyping.store_parts(reader, index)
				bracket = parts.bracket
				closer = KavaState.past_closing(reader, bracket) - 1
				opened = KavaState.token_at(reader, bracket)
				closed = KavaState.token_at(reader, closer)
				first = KavaState.token_at(reader, parts.first)
				[
					Open(first.start, closed.end - first.start, "$kava_slot("),
					Swap({
						start: opened.start,
						end: opened.end,
						text: ", (",
					}),
					Swap({
						start: closed.start,
						end: closed.end,
						text: "), ${said("[]", bracket)}).item",
					}),
				]
			}
		}
	}

	## An index store whose target starts at token `index`: the first token
	## of its object, past the parentheses that wrap the whole target
	## (`((xs[2])) = 5`, the final adversary's P4-M1), and its `[`, the
	## opener of the `]` those parentheses close over, before the
	## assignment's `=` at the target's own depth. A parenthesis that opens
	## the object alone, `(xs)[1]`, is the object's.
	store_parts : KavaState.State, U64 -> { first : U64, bracket : U64 }
	store_parts = |reader, index| {
		var $at = index
		var $depth = 0
		var $closing = index
		var $done = False
		while !$done and $at < reader.tokens.len() {
			kind = KavaState.token_at(reader, $at).kind
			match kind {
				Punct("(") | Punct("[") | Punct("{") => {
					$depth = $depth + 1
				}
				Punct(")") | Punct("]") | Punct("}") => {
					$depth = $depth - 1
				}
				Punct("=") if $depth == 0 and $at > index => {
					$closing = $at - 1
					$done = True
				}
				_ => {}
			}
			$at = $at + 1
		}
		var $wrapped = 0
		var $unwrapping = True
		while $unwrapping {
			is_paren = KavaState.token_at(reader, $closing).kind == Punct(")")
			if is_paren and KavaTyping.opener_of(reader, $closing) == index + $wrapped {
				$wrapped = $wrapped + 1
				$closing = $closing - 1
			} else {
				$unwrapping = False
			}
		}
		{ first: index + $wrapped, bracket: KavaTyping.opener_of(reader, $closing) }
	}

	## A Map's `get`, its trap at its `(`, as `$kava_held(m.get(k), ...)`:
	## a typed Map holds no `undefined`, so its answer is one exactly when
	## the key isn't there.
	held_patches : KavaState.State, { index : U64, said : Str } -> List(KavaTyping.Patch)
	held_patches = |reader, { index, said }| {
		first = KavaTyping.object_start(reader, index - 2)
		close_index = KavaState.past_closing(reader, index) - 1
		start = KavaState.token_at(reader, first).start
		end = KavaState.token_at(reader, close_index).end
		[Open(start, end - start, "$kava_held("), Close(end, end - start, ", ${said})")]
	}

	## The first token of the object an item read's `[` at `index` reads:
	## back over its chain of names, `.`s, calls and item reads.
	object_start : KavaState.State, U64 -> U64
	object_start = |reader, index| {
		var $at = index - 1
		var $first = index - 1
		var $done = index == 0
		while !$done {
			kind = KavaState.token_at(reader, $at).kind
			opened = if kind == Punct(")") or kind == Punct("]") {
				KavaTyping.opener_of(reader, $at)
			} else {
				$at
			}
			$first = opened
			before = if opened == 0 {
				Punct(";")
			} else {
				KavaState.token_at(reader, opened - 1).kind
			}
			is_group = opened != $at
			is_member = before == Punct(".") or before == Punct("?.")
			if is_group and KavaTyping.is_operand_end(before) {
				$at = opened - 1
			} else if !is_group and is_member and opened >= 2 {
				$at = opened - 2
			} else {
				$done = True
			}
		}
		$first
	}

	## The first token from `index`, outside the brackets it meets, that is
	## one of `puncts`.
	first_punct : KavaState.State, { index : U64, puncts : List(Str) } -> U64
	first_punct = |reader, { index, puncts }| {
		var $at = index
		var $found = False
		while !$found {
			kind = KavaState.token_at(reader, $at).kind
			is_wanted = match kind {
				Punct(text) => puncts.contains(text)
				_ => False
			}
			if is_wanted or kind == End {
				$found = True
			} else if kind == Punct("(") or kind == Punct("[") {
				$at = KavaState.past_closing(reader, $at)
			} else {
				$at = $at + 1
			}
		}
		$at
	}

	## The checked and counted builds' edits: each trap written as a checked
	## call, each conversion as its checked function. At one byte the
	## closings come first, the innermost first, then the openings, the
	## outermost first; each swap after them.
	checked_edits : KavaState.State, KavaTypingProved.Proved -> List(Edits.Edit)
	checked_edits = |reader, found| {
		var $patches = []
		for trap in found.traps {
			$patches = List.concat($patches, KavaTyping.patches_of(reader, trap))
		}
		patches = $patches
		# Each byte's openings and closings, in the order the traps gave them.
		var $at_offset = Dict.empty()
		for patch in patches {
			match patch {
				Open(at, _, _) => {
					$at_offset = $at_offset.insert(at, ($at_offset.get(at) ?? []).append(patch))
				}
				Close(at, _, _) => {
					$at_offset = $at_offset.insert(at, ($at_offset.get(at) ?? []).append(patch))
				}
				Swap(_) => {}
			}
		}
		at_offset = $at_offset
		var $edits = []
		for offset in at_offset.keys().sort_with(
			|one, other| if one < other {
				Before
			} else if one > other {
				After
			} else {
				Same
			},
		) {
			here = at_offset.get(offset) ?? []
			size_of = |patch| match patch {
				Open(_, size, _) => size
				Close(_, size, _) => size
				Swap(_) => 0
			}
			is_close_here = |patch| match patch {
				Close(_, _, _) => True
				_ => False
			}
			is_open_here = |patch| match patch {
				Open(_, _, _) => True
				_ => False
			}
			closes = here.keep_if(is_close_here).sort_with(
				|one, other| if size_of(one) < size_of(other) {
					Before
				} else if size_of(one) > size_of(other) {
					After
				} else {
					Same
				},
			)
			opens = here.keep_if(is_open_here).sort_with(
				|one, other| if size_of(one) > size_of(other) {
					Before
				} else if size_of(one) < size_of(other) {
					After
				} else {
					Same
				},
			)
			texts = closes.concat(opens).map(
				|patch| match patch {
					Open(_, _, text) => text
					Close(_, _, text) => text
					Swap(edit) => edit.text
				},
			)
			$edits = $edits.append(Edits.insertion(offset, Str.join_with(texts, "")))
		}
		for patch in patches {
			match patch {
				Swap(edit) => {
					$edits = $edits.append(edit)
				}
				_ => {}
			}
		}
		$edits
	}

	## Why js-x86 refuses the program: a class's declared field, whose value
	## isn't in the tree js-x86 compiles. (Its traps it compiles:
	## kava/roc/KavaFacts.roc, x86/roc/TypedLowering.roc.)
	compile_refusal : KavaTypingProved.Proved -> Try({}, Lexer.Fault)
	compile_refusal = |found| match found.declared_fields.first() {
		Ok(at) => Err({
			why: Str.concat(
				"a class's declared field isn't compiled yet: ",
				"its value isn't in the tree js-x86 compiles",
			),
			line: at.line,
			column: at.column,
		})
		Err(ListWasEmpty) => Ok({})
	}

	## A program with no declared field is one js-x86 compiles, traps and all.
	expect {
		trap = {
			at: { line: 3, column: 7 },
			kind: Overflow,
			scalar: Whole32,
		}
		KavaTyping.compile_refusal({ ..KavaTypingProved.nothing_proved, traps: [trap] }) == Ok({})
	}

	## A declared field is refused by js-x86 at its place, saying why.
	expect {
		why = Str.concat(
			"a class's declared field isn't compiled yet: ",
			"its value isn't in the tree js-x86 compiles",
		)
		KavaTyping.compile_refusal({
			..KavaTypingProved.nothing_proved,
			declared_fields: [{ line: 4, column: 3 }],
		}) == Err({ why, line: 4, column: 3 })
	}

	## The functions a checked build's traps call, after the program. A trap
	## writes its message and ends the program, exit 1: nothing catches it
	## (general policy; a typed program has no `try`). Each helper that gives
	## an integer gives `v + 0`, which is `v` but 0 for -0: an i32 or an i64
	## holds no -0 (LANGUAGE.md, "No -0"), and these are the only operations
	## that make one from integers that aren't -0 (`*`, `%`, unary `-`, the
	## divisions and the conversions; the divisions end in `$kava_i32` or
	## `$kava_i64`).
	helpers : Str
	helpers = Str.join_with(
		[
			"function $kava_trap(said, place) {",
			"  process.stderr.write(\"kava: \" + said + \" (\" + place + \")\\n\");",
			"  process.exit(1);",
			"}",
			"function $kava_i32(v, what, place) {",
			"  if (v >= -2147483648 && v <= 2147483647) return v + 0;",
			"  $kava_trap(\"i32 overflow: \" + what, place);",
			"}",
			"function $kava_i64(v, what, place) {",
			"  if (v >= -9007199254740991 && v <= 9007199254740991) return v + 0;",
			"  $kava_trap(\"i64 overflow: \" + what, place);",
			"}",
			"function $kava_rem_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 remainder by zero: \" + what, place);",
			"  return a % b + 0;",
			"}",
			"function $kava_rem_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 remainder by zero: \" + what, place);",
			"  return a % b + 0;",
			"}",
			"function $kava_div_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 division by zero: \" + what, place);",
			"  return $kava_i32(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_floor_div_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 division by zero: \" + what, place);",
			"  return $kava_i32(Math.floor(a / b), what, place);",
			"}",
			"function $kava_floor_div_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 division by zero: \" + what, place);",
			"  return $kava_i64(Math.floor(a / b), what, place);",
			"}",
			"function $kava_wrap_i32(v) {",
			"  return v | 0;",
			"}",
			"function $kava_div_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 division by zero: \" + what, place);",
			"  return $kava_i64(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_to_i32(v, place) {",
			"  if (Number.isInteger(v) && v >= -2147483648 && v <= 2147483647) return v + 0;",
			"  $kava_trap(\"toI32 of \" + v + \" traps: no i32 holds it\", place);",
			"}",
			"function $kava_item(xs, i, what, place) {",
			"  const inside = Number.isInteger(i) && i >= 0 && i < xs.length;",
			"  if (inside) return xs[i];",
			"  $kava_trap(\"item read outside the array: \" + what, place);",
			"}",
			"function $kava_slot(xs, i, what, place) {",
			"  return { set item(v) {",
			"    if (Number.isInteger(i) && i >= 0 && i <= xs.length) { xs[i] = v; return; }",
			"    $kava_trap(\"item stored outside the array: \" + what, place);",
			"  } };",
			"}",
			"function $kava_held(v, what, place) {",
			"  if (v !== undefined) return v;",
			"  $kava_trap(what.slice(1, -1) + \" of a key the Map doesn't hold: \" + what, place);",
			"}",
			"function $kava_to_i64(v, place) {",
			"  if (Number.isSafeInteger(v)) return v + 0;",
			"  $kava_trap(\"toI64 of \" + v + \" traps: no i64 holds it\", place);",
			"}",
			"",
		],
		"\n",
	)
}
