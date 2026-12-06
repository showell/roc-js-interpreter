## This module holds KavaScript's type rules for its scalar types (`number`,
## `i32`, `i64`, `string`, `boolean`, `bigint`), judged on the program's tree
## as the ownership rules are (KavaOwnership.roc): the subset's parse of the
## program with every addition blanked out, each byte where it was, so the
## reader's typed places (`KavaState.typed_names` and `signatures`) land on
## the tree by line and column. kava/README.md's "The type rules" is the
## design; this is its core.
##
## **EACH EXPRESSION IS KNOWN OR UNKNOWN** (`Known`). A typed name, a
## conversion, a call of a declared function with a result type, and an
## operator on such values are `Declared`; a literal and a builtin's answer
## are `Plain`: they fit a place of their type, but plain arithmetic on them
## alone is JavaScript's own and held to nothing, so untyped code compiles
## as it does today. An integer literal (`Literal`) takes its type from its
## context: a typed place, or the other side of an operator. Anything else is
## `Unknown`, and an unknown value fits no typed place.
##
## **AN UNTYPED LOCAL HAS ITS INITIALIZER'S TYPE**, fixed where it is
## declared, and every later write is held to it (`write_rule`). A local
## that starts as an integer literal, is declared with no value, or is given
## a value of no known type has none: it fits no typed place, takes no typed
## array, and a typed number written to the first kind is refused
## (`literal_written`). So the program is walked once: each function body
## at the end of the body (or the program) it is written in (`function`),
## where every declaration it can see has been met, its findings reported
## where it is written (`Finding`).
##
## **AN INTEGER'S ARITHMETIC TRAPS** past its type's range, as Roc's does:
## each place found (`Trap`) is written as a checked call in checked and
## counted builds (`checked_edits`), and strip mode writes the plain
## operators. The conversions `toI32`, `toI64`, `toNumber` and
## `divTrunc(a, b)` are kava's names, written as plain JavaScript by strip
## mode (`strip_edits`). js-x86 compiles each trap to throw what checked mode
## throws (kava/roc/KavaFacts.roc, x86/roc/TypedLowering.roc).
import js.Ast
import js.Lexer
import Edits
import KavaChecks
import KavaClasses
import KavaCoercions
import KavaState
import KavaTypes

KavaTyping :: [].{
	Known : [
		Declared(KavaTypes.Shape),
		Plain(KavaTypes.Shape),
		Literal,
		Unassigned,
		Unknown({ subject : Str, why : KavaTyping.Unknowing }),
	]

	## Why a value's type isn't known, a tag with its data: `reason_text`
	## writes its words and `fix_for` its fix, each from the tag alone.
	Unknowing : [
		FitsNoType,
		OptionalChain,
		IsClass,
		IsFunction,
		IsInstance,
		UnprovedInstance,
		Destructuring,
		GivenByPattern,
		BoundByPattern,
		TakenApart,
		Caught,
		ClassPart,
		Spread,
		Refused,
		UntypedProperty,
		UntypedArrayLiteral,
		# An array written out of integer literals alone (`agreed_item`).
		IntegerLiteralsAlone,
		UntypedObjectLiteral,
		Builtin,
		DeclaredNowhere,
		ReadEarly,
		UntypedParameter,
		StartsAsLiteral,
		DeclaredNoValue,
		SidesDiffer,
		LooseArithmetic,
		MixesTypes,
		OwnBitwise,
		OwnArithmetic,
		BuiltinArithmetic,
		OwnNumberConversion,
		NoKnownType,
		PropertyWritten,
		ItemWritten,
		ConstructorCall,
		BuiltinAnswer,
		MayBeUndefined,
		IsUndefined,
		NewUntypedArray,
		CallbackAnswer,
		MathOnNonNumber,
		MathOnSpread,
		MathMixedI64,
		# The `Math` method called on an i64.
		MathOnI64(Str),
		LoopHeadItem,
		UnknownItem,
		# The two values a local is given.
		GivenBoth(KavaTyping.Described, KavaTyping.Described),
		MadeUntyped([Map, Set]),
		# The array an item is read of, as its root is written.
		ItemOfUntypedArray(Str),
		# The key's text, and its type.
		IndexNotInteger(Str, KavaTypes.Shape),
		# The key's text.
		IndexUnknown(Str),
		# The Map's type, and the iterator's text.
		MapIterator(KavaTypes.Shape, Str),
		# The callee's name.
		CallVoid(Str),
		CallUntyped(Str),
		# A call whose callee is a value of no function type: by its name, or
		# none.
		NamedUntyped(Str),
		UntypedCallee,
		# The global or the method called.
		NoKnownAnswer(Str),
		UnlistedMethod(Str),
	]

	## A value a local is given, as a reason names it.
	Described : [Shape(KavaTypes.Shape), Literal, Unassigned, NoType]

	## The fix a refused join names, by what its other side is: a value of
	## another type, kept apart (`OtherType`, that type's name); a local or a
	## parameter with no type, typed where it is declared (`TypeTheName`,
	## `TypeTheParameter`); a literal, which
	## takes the type of the place the value goes to (`TypeThePlace`); any
	## other value with no type, annotated where it comes from.
	JoinFix : [
		OtherType(Str),
		TypeTheName(Str),
		TypeTheParameter(Str),
		TypeThePlace,
		TypeTheSource,
	]

	## An untyped place a typed array or record reaches (`kept_typed`), with
	## the names its words give.
	UntypedPlace : [
		# The function's name, as the result's place names it.
		ResultOf(Str),
		ArrayLiteral,
		ObjectLiteral,
		# The property or item written.
		PropertyOf(Str),
		ItemOf(Str),
		# The method called.
		MethodOf(Str),
		# The untyped function called.
		UntypedCode(Str),
		GivenToUntyped,
		# The function and its untyped parameter.
		ParameterOf(Str, Str),
		# The function.
		ParametersOf(Str),
		NoParameterThere(Str),
		# F6: the function and the untyped parameter a default is given to.
		DefaultOf(Str, Str),
		# F8: a default in a pattern, whose names have no type.
		PatternDefault,
		# F15: a thrown value, which an untyped `catch` receives.
		Thrown,
		# F13: `reduce`'s initial value, its untyped accumulator.
		Accumulated,
		# F23: a name the program declares where Resolve places nothing.
		FreeName(Str),
		# The other side of `&&`, `||`, `??` or `?:`, and the operator, where
		# the two agree on no type.
		JoinedWith(
			{
				other : Str,
				operator : Str,
				fix : KavaTyping.JoinFix,
			},
		),
	]

	FunctionTypes : {
		name : Str,
		parameters : List(KavaTyping.ParameterTypes),
		result : [Typed(KavaTypes.Shape), Void, Untyped],
	}

	## A parameter's name, its type, and whether it is a rest, `...xs: T[]`:
	## the array of every argument from its place on, so its type is the
	## array's inside the body and each argument there is held to its item's
	## (`filled_parameter`).
	ParameterTypes : {
		name : Str,
		scalar : [Typed(KavaTypes.Shape), Untyped],
		rest : Bool,
	}

	Binding : [
		Typed(KavaTypes.Shape),
		Local(KavaTyping.Known),
		Parameter,
		Callable(KavaTyping.FunctionTypes),
	]

	Variable : { scope : U64, index : U64 }

	VariableType : {
		variable : KavaTyping.Variable,
		name : Str,
		binding : KavaTyping.Binding,
	}

	## A place an integer's operation traps, by the token that places it.
	Trap : {
		at : Ast.Where,
		kind : [
			Overflow,
			Remainder,
			Negated,
			Compound(Str),
			Stepped(Ast.Step, Ast.Fixity),
			Divided,
			Floored,
			Converted(KavaTypes.Shape),
			Kept,
			Wrapped,
			Absolute,
			Indexed,
			Stored,
			Missing,
		],
		scalar : KavaTypes.Shape,
	}

	## The typed names and the signatures by their place, each found in one
	## lookup.
	TypedPlaces : {
		names : Dict(Ast.Where, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTyping.FunctionTypes),
		classes : KavaClasses.Classes,
		# Each top-level `expect`'s span: its expression is a boolean.
		expects : List(KavaState.ExpectSpan),
	}

	## Each variable's binding, set where the walk meets its declaration.
	Table : Dict(KavaTyping.Variable, KavaTyping.VariableType)

	## What the walk found, in the order it would have found it had each
	## function body been walked where it is written: a fault or a trap
	## (`Met`), or the place of a body walked later (`Body`, by its number in
	## `bodies`), whose own findings stand there; or the refusal of the typed
	## numbers given to a local that starts as an integer literal (`Given`),
	## written once the walk has met them all (`literal_fault`).
	Finding(a) : [
		Met(a),
		Body(U64),
		Given(KavaTyping.Variable),
	]

	## A function body met and walked later, at the end of the function body
	## (or the program) it is written in, with what the walk held where it
	## was written.
	Deferred : {
		number : U64,
		definition : Ast.FunctionDefinition,
		scopes : List(U64),
		results : List(
			{
				name : Str,
				role : [Comparator, Written],
				result : [Typed(KavaTypes.Shape), Void, Untyped],
			},
		),
		here : Ast.Where,
		in_class : Str,
	}

	## The typed numbers given to a local that starts as an integer literal:
	## the first, where it is refused, and the type they all meet in, or two
	## that meet in none.
	LiteralGiven : {
		name : Str,
		text : Str,
		at : Ast.Where,
		first : KavaTypes.Shape,
		widest : [Meets(KavaTypes.Shape), Apart(KavaTypes.Shape, KavaTypes.Shape)],
	}

	## A body's own findings, by its number.
	BodyFound : {
		faults : List(KavaTyping.Finding(Lexer.Fault)),
		coercion_faults : List(KavaTyping.Finding(Lexer.Fault)),
		traps : List(KavaTyping.Finding(KavaTyping.Trap)),
	}

	Sweep : {
		facts : KavaTyping.TypedPlaces,
		bindings : KavaTyping.Table,
		scopes : List(U64),
		serial : U64,
		results : List(
			{
				name : Str,
				role : [Comparator, Written],
				result : [Typed(KavaTypes.Shape), Void, Untyped],
			},
		),
		faults : List(KavaTyping.Finding(Lexer.Fault)),
		# The coercion check's faults (KavaCoercions.roc), reported only when
		# no other rule refuses: an older rule names the fix more precisely.
		coercion_faults : List(KavaTyping.Finding(Lexer.Fault)),
		# The types a callback takes from its place: a sort's comparator's two
		# items and its number, by the comparator's place.
		placed : Dict(Ast.Where, KavaTyping.FunctionTypes),
		traps : List(KavaTyping.Finding(KavaTyping.Trap)),
		here : Ast.Where,
		# The class whose table or constructor is being walked, whose
		# functions are its methods, not values; "" outside one.
		in_class : Str,
		# What the walk hands on (`Proved`): each named local's declaring
		# place and variable, whose type the table holds at the walk's end;
		# each operation's type; each function's.
		declared : List((Ast.Where, KavaTyping.Variable)),
		# Each named local's declaring place, by its variable.
		declared_places : Dict(KavaTyping.Variable, Ast.Where),
		expressions : Dict(KavaTyping.Site, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTyping.Signature),
		# The `let`s and `const`s (a class's among them) of the statements
		# being walked, in this function, whose declarations the walk hasn't
		# met yet: a read of one runs before it, where JavaScript throws.
		pending_declarations : Dict(KavaTyping.Variable, Ast.Where),
		# The places of the `expect`s the walk met.
		expects_met : List(Ast.Where),
		# The function bodies met in the body being walked, to walk at its end.
		deferred_bodies : List(KavaTyping.Deferred),
		# The bodies walked so far, by number, each with its findings.
		bodies : Dict(U64, KavaTyping.BodyFound),
		bodies_met : U64,
		# The typed numbers given to each local that starts as an integer literal.
		literal_given : Dict(KavaTyping.Variable, KavaTyping.LiteralGiven),
		# The local a write's value is being typed for, when it starts as an
		# integer literal: a read of it there is the literal it holds.
		literal_target : [Target(KavaTyping.Variable), NoTarget],
	}

	Want : [Want(KavaTypes.Shape), Free]

	## What the pass found: each trap's place, and each declared field's,
	## whose value the tree doesn't hold; and the types it proved, for the
	## compilers (kava/README.md's "What the type rules hand on"): each named
	## local's and parameter's by its declaring place, each operation's by
	## its node and the place its bytecode carries, and each function's
	## signature by its site. A place with no proved type is absent.
	Proved : {
		traps : List(KavaTyping.Trap),
		declared_fields : List(Ast.Where),
		bindings : Dict(Ast.Where, KavaTypes.Shape),
		expressions : Dict(KavaTyping.Site, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTyping.Signature),
	}

	## Nothing proved: an untyped program's, which the pass doesn't walk.
	nothing_proved : KavaTyping.Proved
	nothing_proved = {
		traps: [],
		declared_fields: [],
		bindings: Dict.empty(),
		expressions: Dict.empty(),
		signatures: Dict.empty(),
	}

	## An operation by its node and the place the js bytecode carries for
	## it. An operation's node is its kind, as the bytecode names it:
	## `Binary` an operator's `Binary(op, at)`, a compound assignment's
	## too (`x += e`, at the assignment); `Unary` a `Unary(op, at)`; `Step`
	## a `++` or `--` (`UpdateLocal`'s and the others' `step.at`); `Call` a
	## call's `Call`, `CallMethod` or conversion, at its `(`; `Member` a
	## property read's `GetProperty(key, at)`, at its `.`; `Index` an item
	## read's `GetIndex(at)`, at its `[`; `ArrayLit` an array written out
	## in a typed place that keeps it, at its `[` (`array_type`): a
	## declaration, an argument, a `return`, a `?:` arm, an item, a field,
	## but not a place that only reads its items (`without_consumed_site`: a Set's
	## source, a spread's); `Rest` a destructuring's rest copy of a typed
	## array, at the rest's name (`take_apart`).
	Site : { node : [Binary, Unary, Step, Call, Member, Index, ArrayLit, Rest], at : Ast.Where }

	## A type the pass proved, or none.
	Proof : [Proved(KavaTypes.Shape), Unknown]

	## A function's types as the pass judged them: each name its parameters
	## bind, in order, and its result, `Unknown` where none is proved.
	Signature : {
		name : Str,
		parameters : List({ name : Str, proof : KavaTyping.Proof }),
		result : KavaTyping.Proof,
	}

	reserved : List(Str)
	reserved = ["toI32", "toI64", "toNumber", "divTrunc", "divFloor", "wrapI32", "wrapI64"]

	## The type as the pass proves it: a scalar, a class, or an array or a
	## record of proved types.
	scalar_of : KavaTypes.Shape -> [Typed(KavaTypes.Shape), Untyped]
	scalar_of = |shape| match shape {
		Items(inner) =>
			match KavaTyping.scalar_of(inner) {
				Typed(item) => Typed(Items(item))
				Untyped => Untyped
			}
		Record(fields) => {
			var $proved = []
			for (field_name, field) in fields {
				match KavaTyping.scalar_of(field) {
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
			match KavaTyping.scalar_of(value) {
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
		Items(inner) => "${KavaTyping.name_of(inner)}[]"
		Record(fields) => {
			named = fields.map(|(field_name, field)| "${field_name}: ${KavaTyping.name_of(field)}")
			"{ ${Str.join_with(named, ", ")} }"
		}
		Instance(class_name) => class_name
		Keyed(key, value) => "Map<${KavaTyping.name_of(key)}, ${KavaTyping.name_of(value)}>"
		Members(item) => "Set<${KavaTyping.name_of(item)}>"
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

	# ---- the whole program -----------------------------------------------------

	## The program's types judged: the traps found, or the first fault.
	found_in : KavaState.State, Ast.Program -> Try(KavaTyping.Proved, Lexer.Fault)
	found_in = |reader, tree| {
		for met in reader.uses {
			if met.role == Bound and KavaTyping.reserved.contains(met.name) {
				forbidden = "a program may not declare it: rename it"
				return Err({
					why: "type: `${met.name}` is kava's own conversion: ${forbidden}",
					line: met.line,
					column: met.column,
				})
			}
		}
		uses_conversion = reader.uses.any(|met| KavaTyping.reserved.contains(met.name))
		has_types = !reader.typed_names.is_empty() or !reader.signatures.is_empty()
		is_untyped = !has_types and reader.typed_fields.is_empty()
		if is_untyped and !uses_conversion {
			return Ok(KavaTyping.nothing_proved)
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		is_scalar = |typed| KavaTyping.scalar_of(typed.shape) != Untyped
		facts = {
			names: reader.typed_names.keep_if(is_scalar).map(
				|typed| {
					here = placed(typed.index)
					scalar = match KavaTyping.scalar_of(typed.shape) {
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
										Typed(shape, _) => KavaTyping.scalar_of(shape)
										Untyped => Untyped
									},
									rest: parameter.rest,
								},
							),
							result: match signature.result {
								Typed(shape, _) => match KavaTyping.scalar_of(shape) {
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
			Ok(numbers) => [KavaTyping.literal_fault(numbers)]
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
					match KavaTyping.scalar_of(parameter.shape) {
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
					signature : KavaTyping.FunctionTypes,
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
		signatures : Dict(Ast.Where, KavaTyping.FunctionTypes),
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
	signature_text : Str, Try(KavaTyping.FunctionTypes, [KeyNotFound]) -> Str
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
	signature_types : Try(KavaTyping.FunctionTypes, [KeyNotFound]) -> Str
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
	rest_mark : KavaTyping.ParameterTypes -> Str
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
		declared = "${name}: ${KavaTyping.name_of(field.shape)}"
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
	sweep_through : Ast.Program, KavaTyping.TypedPlaces -> KavaTyping.Sweep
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
	findings_in_order : List(KavaTyping.Finding(a)),
	{
		bodies : Dict(U64, KavaTyping.BodyFound),
		body_findings : KavaTyping.BodyFound -> List(KavaTyping.Finding(a)),
		given : KavaTyping.Variable -> List(a),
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

	# ---- what the walk hands on ------------------------------------------------

	## Each named local's proved type by its declaring place, from the table
	## at the walk's end: a typed name's, or its initializer's.
	bindings_of : KavaTyping.Sweep -> Dict(Ast.Where, KavaTypes.Shape)
	bindings_of = |walk| {
		var $places = Dict.empty()
		for (at, variable) in walk.declared {
			proved = match walk.bindings.get(variable) {
				Ok({ binding: Typed(shape), .. }) => Ok(shape)
				Ok({ binding: Local(Declared(shape)), .. }) => Ok(shape)
				# An inferred array is no proved type: untyped code may change it.
				Ok({ binding: Local(Plain(shape)), .. }) if !KavaTyping.is_changeable(shape) => {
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

	## The walk with a named local's declaring place kept.
	with_declared : KavaTyping.Sweep,
	{
		at : Ast.Where,
		variable : KavaTyping.Variable,
	} -> KavaTyping.Sweep
	with_declared = |walk, { at, variable }| {
		..walk,
		declared: walk.declared.append((at, variable)),
		declared_places: walk.declared_places.insert(variable, at),
	}

	## The walk with an operation's type kept, when the type is proved.
	with_expression : KavaTyping.Sweep,
	{
		site : KavaTyping.Site,
		known : KavaTyping.Known,
	} -> KavaTyping.Sweep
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

	# ---- the table -------------------------------------------------------------

	variable_of : KavaTyping.Sweep, Ast.Slot -> Try(KavaTyping.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaTyping.variable_of: a local's scope is among the sweep's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	binding_of : KavaTyping.Sweep, KavaTyping.Variable -> KavaTyping.Binding
	binding_of = |walk, variable| match walk.bindings.get(variable) {
		Ok(entry) => entry.binding
		Err(KeyNotFound) => Local(Unassigned)
	}

	## The walk with a variable's binding set, as its declaration sets it,
	## once: an untyped local's type is its initializer's, for its whole life.
	bound : KavaTyping.Sweep, KavaTyping.VariableType -> KavaTyping.Sweep
	bound = |walk, entry| { ..walk, bindings: walk.bindings.insert(entry.variable, entry) }

	## How a write to a variable is judged, by the binding its declaration
	## fixed: held to its type (a typed name's, or an untyped local's whose
	## initializer has one); an inferred array's, which takes only another
	## of its type; a local that starts as an integer literal, which takes
	## no typed number; a free one (declared with no value, or given one of
	## no known type); or none of these.
	WriteRule : [
		Held(KavaTypes.Shape),
		Inferred(KavaTypes.Shape),
		StartsAsLiteral,
		Free,
		NotLocal,
	]

	write_rule : KavaTyping.Binding -> KavaTyping.WriteRule
	write_rule = |binding| match binding {
		Typed(scalar) => Held(scalar)
		Local(Declared(scalar)) => Held(scalar)
		Local(Plain(scalar)) if KavaTyping.is_changeable(scalar) => Inferred(scalar)
		Local(Plain(scalar)) => Held(scalar)
		Local(Literal) => StartsAsLiteral
		Local(_) => Free
		_ => NotLocal
	}

	## A write's value, typed for a local that starts as an integer literal:
	## a read of the local there is the literal it holds, and a typed number
	## given to it is refused, since the local has no type to hold it to.
	literal_written : KavaTyping.Sweep,
	{
		variable : KavaTyping.Variable,
		name : Str,
		text : Str,
		at : Ast.Where,
		typed : KavaTyping.Sweep -> (KavaTyping.Sweep, KavaTyping.Known),
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	literal_written = |walk, { variable, name, text, at, typed }| {
		(after, known) = typed({ ..walk, literal_target: Target(variable) })
		written = { ..after, literal_target: walk.literal_target }
		given = match known {
			Declared(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
			Plain(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
			_ => Err(NoNumber)
		}
		match (given, written.literal_given.get(variable)) {
			(Ok(scalar), Err(KeyNotFound)) => {
				first = {
					name,
					text,
					at,
					first: scalar,
					widest: Meets(scalar),
				}
				(
					{
						..written,
						literal_given: written.literal_given.insert(variable, first),
						faults: written.faults.append(Given(variable)),
					},
					known,
				)
			}
			(Ok(scalar), Ok(before)) => {
				widest = match before.widest {
					Meets(wide) =>
						match KavaTyping.meeting_type(wide, scalar) {
							Ok(met) => Meets(met)
							Err(Apart) => Apart(wide, scalar)
						}
					Apart(one, other) => Apart(one, other)
				}
				more = { ..before, widest }
				({ ..written, literal_given: written.literal_given.insert(variable, more) }, known)
			}
			(Err(NoNumber), _) => (written, known)
		}
	}

	## The refusal of the typed numbers given to a local that starts as an
	## integer literal, placed at the first: the fix names the type they all
	## meet in, or, when two meet in none, a local of its own for one.
	literal_fault : KavaTyping.LiteralGiven -> Lexer.Fault
	literal_fault = |given| {
		name = given.name
		starts = "`${name}` starts as an integer literal, which gives it no type"
		first = KavaTyping.articled_name(given.first)
		fix = match given.widest {
			Meets(met) => {
				named = KavaTyping.name_of(met)
				"type `${name}` where it is declared: `let ${name}: ${named} = ...`"
			}
			Apart(one, other) => {
				both = "${KavaTyping.articled_name(one)} and ${KavaTyping.articled_name(other)}"
				"no one type holds both ${both}: write one to a typed local of its own"
			}
		}
		{
			why: "type: ${starts}, and `${given.text}` gives it ${first}: ${fix}",
			line: given.at.line,
			column: given.at.column,
		}
	}

	## A type's name after its article: `an i32`, `an i64[]`, `a number`.
	articled_name : KavaTypes.Shape -> Str
	articled_name = |shape| {
		named = KavaTyping.name_of(shape)
		if KavaTyping.is_integer(KavaTyping.innermost(shape)) {
			"an ${named}"
		} else {
			"a ${named}"
		}
	}

	## The type an array's items come to, arrays inside arrays unwrapped.
	innermost : KavaTypes.Shape -> KavaTypes.Shape
	innermost = |shape| match shape {
		Items(inner) => KavaTyping.innermost(inner)
		_ => shape
	}

	## A value written to a local held to its type, refused when it doesn't
	## fit. A number of another number type, and a value of no known type,
	## are refused as at any typed place, with the conversion or the fix at
	## the value's source. Any other value would need the local to have
	## another type than its declaration gave it, so the fix is a local of
	## the value's own (`own_local_why`).
	local_held : KavaTyping.Sweep,
	{
		name : Str,
		variable : KavaTyping.Variable,
		scalar : KavaTypes.Shape,
		known : KavaTyping.Known,
		text : Str,
		# A compound write's value, `t + j` of `t += j`, which a conversion
		# wraps: `t = toI32(t + j)`.
		written_as : [Writes(Str), Itself],
		is_division : Bool,
		at : Ast.Where,
	} -> KavaTyping.Sweep
	local_held = |walk, written| {
		scalar = written.scalar
		known = written.known
		# A subclass's instance fits its parent's place.
		is_subclass = match (known, scalar) {
			(Declared(Instance(child)), Instance(ancestor)) => {
				KavaClasses.descends(walk.facts.classes, { child, ancestor })
			}
			_ => False
		}
		if is_subclass or KavaTyping.is_fit(known, scalar) {
			return walk
		}
		is_number = |given| KavaTyping.is_numeric(given) and KavaTyping.is_numeric(scalar)
		at_source = match known {
			Declared(given) => is_number(given)
			Plain(given) => is_number(given)
			Literal => False
			_ => True
		}
		name = written.name
		refusal = if at_source {
			# A number's conversion wraps the value a compound write writes;
			# a value of no known type is named as written.
			is_converted = match known {
				Declared(_) | Plain(_) => True
				_ => False
			}
			converted = match written.written_as {
				Writes(value) if is_converted => Writes(value)
				_ => Itself
			}
			fit_text = match converted {
				Writes(value) => value
				Itself => written.text
			}
			fitting = {
				text: fit_text,
				is_division: written.is_division,
				place: "`${name}`",
				scalar,
			}
			match (KavaTyping.fit_why(known, fitting), converted) {
				(Err(why), Writes(value)) => {
					writes = "`${written.text}` writes `${value}` to `${name}`"
					Err("${writes}: ${why}")
				}
				(fitted, _) => fitted
			}
		} else {
			typed = "is ${KavaTyping.name_of(scalar)}"
			owned = {
				name,
				variable: written.variable,
				typed,
				known,
				text: written.text,
			}
			Err(KavaTyping.own_local_why(walk, owned))
		}
		match refusal {
			Ok({}) => walk
			Err(why) => KavaTyping.with_refusal(walk, { at: written.at, why })
		}
	}

	## Why a value can't be written to a local whose declaration gave it
	## another type, `typed` saying which: the fix that always passes is a
	## local of the value's own.
	own_local_why : KavaTyping.Sweep,
	{
		name : Str,
		variable : KavaTyping.Variable,
		typed : Str,
		known : KavaTyping.Known,
		text : Str,
	} -> Str
	own_local_why = |walk, { name, variable, typed, known, text }| {
		declared = match walk.declared_places.get(variable) {
			Ok(place) => "its declaration at line ${place.line.to_str()}"
			Err(KeyNotFound) => "its declaration"
		}
		what = match known {
			Plain(given) if KavaTyping.is_changeable(given) => {
				"an array written with no type, which untyped code may change"
			}
			_ => KavaTyping.description(known)
		}
		local = "`${name}` ${typed}, the type ${declared} gave it"
		"`${text}` is ${what}, and ${local}: write the value to a local of its own"
	}

	## A write of a value to an inferred array, which takes only another
	## inferred array of its type (a typed one `kept_in_local` refuses).
	inferred_written : KavaTyping.Sweep,
	{
		name : Str,
		variable : KavaTyping.Variable,
		shape : KavaTypes.Shape,
		known : KavaTyping.Known,
		text : Str,
		at : Ast.Where,
	} -> KavaTyping.Sweep
	inferred_written = |walk, written| match written.known {
		Plain(given) if given == written.shape => walk
		Declared(given) if KavaTyping.is_changeable(given) => walk
		_ => {
			typed = "is an array written with no type (${KavaTyping.name_of(written.shape)})"
			why = KavaTyping.own_local_why(
				walk,
				{
					name: written.name,
					variable: written.variable,
					typed,
					known: written.known,
					text: written.text,
				},
			)
			KavaTyping.with_refusal(walk, { at: written.at, why })
		}
	}

	## The type two values of one local agree on.
	join : KavaTyping.Known, KavaTyping.Known -> KavaTyping.Known
	join = |one, other| match (one, other) {
		(Unassigned, _) => other
		(_, Unassigned) => one
		(Unknown(_), _) => one
		(_, Unknown(_)) => other
		(Literal, Literal) => Literal
		(Literal, Declared(scalar)) if KavaTyping.is_numeric(scalar) => other
		(Declared(scalar), Literal) if KavaTyping.is_numeric(scalar) => one
		(Literal, Plain(scalar)) if KavaTyping.is_numeric(scalar) => other
		(Plain(scalar), Literal) if KavaTyping.is_numeric(scalar) => one
		(Declared(mine), Declared(theirs)) if mine == theirs => one
		# An inferred array (a changeable `Plain`) may have reached untyped code,
		# so it never joins a typed one: the two disagree.
		(Declared(mine), Plain(theirs)) if KavaTyping.is_same_scalar(mine, theirs) => one
		(Plain(mine), Declared(theirs)) if KavaTyping.is_same_scalar(mine, theirs) => other
		(Plain(mine), Plain(theirs)) if mine == theirs => one
		_ => Unknown({
			subject: "",
			why: GivenBoth(KavaTyping.description_of(one), KavaTyping.description_of(other)),
		})
	}

	## Whether two types are one type that never changes in place, so a
	## literal's or a builtin's value of it joins a typed one.
	is_same_scalar : KavaTypes.Shape, KavaTypes.Shape -> Bool
	is_same_scalar = |one, other| one == other and !KavaTyping.is_changeable(one)

	description_of : KavaTyping.Known -> KavaTyping.Described
	description_of = |known| match known {
		Declared(scalar) => Shape(scalar)
		Plain(scalar) => Shape(scalar)
		Literal => Literal
		Unassigned => Unassigned
		Unknown(_) => NoType
	}

	description_text : KavaTyping.Described -> Str
	description_text = |given| match given {
		Shape(scalar) => KavaTyping.name_of(scalar)
		Literal => "an integer literal"
		Unassigned => "nothing"
		NoType => "a value with no known type"
	}

	description : KavaTyping.Known -> Str
	description = |known| KavaTyping.description_text(KavaTyping.description_of(known))

	## An unknown value's reason, as a message says it after the value.
	reason_text : KavaTyping.Unknowing -> Str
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
		BuiltinArithmetic => "is JavaScript's own arithmetic on a builtin's answer"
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
		MathMixedI64 => KavaTyping.rounded_i64_text("`Math` on an i64 and a number")
		MathOnI64(method) => KavaTyping.rounded_i64_text("`Math.${method}` on an i64")
		LoopHeadItem => Str.concat(
			"is an item of an array written in the loop's head, ",
			"which has no type",
		)
		UnknownItem => "is an item of a value with no known type"
		GivenBoth(one, other) => {
			other_text = KavaTyping.description_text(other)
			"is given both ${KavaTyping.description_text(one)} and ${other_text}"
		}
		MadeUntyped(Map) => "is a Map made with no declared type"
		MadeUntyped(Set) => "is a Set made with no declared type"
		ItemOfUntypedArray(_) => "is an item read of an array with no known type"
		IndexNotInteger(key, found) => {
			named = KavaTyping.name_of(found)
			"is an item read at `${key}`, which is ${named}, not an integer"
		}
		IndexUnknown(key) => "is an item read at `${key}`, which has no known type"
		MapIterator(map, text) => {
			walk = "walk it in place, `for (const k of ${text})`"
			"is an iterator of a ${KavaTyping.name_of(map)}: ${walk}"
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
	}

	## Why an i64 doesn't meet a number, after what `is` it.
	rounded_i64_text : Str -> Str
	rounded_i64_text = |what| "is ${what}, and an i64 can exceed 2^53, where a number may round it"

	# ---- faults and traps ------------------------------------------------------

	with_refusal : KavaTyping.Sweep, { at : Ast.Where, why : Str } -> KavaTyping.Sweep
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

	## The walk with the coercion check's refusal, kept apart from the
	## other rules' so that theirs is reported first.
	with_coercion_refusal : KavaTyping.Sweep, { at : Ast.Where, why : Str } -> KavaTyping.Sweep
	with_coercion_refusal = |walk, { at, why }| {
		fault = {
			why: "type: ${why}",
			line: at.line,
			column: at.column,
		}
		{ ..walk, coercion_faults: walk.coercion_faults.append(Met(fault)) }
	}

	with_trap : KavaTyping.Sweep, KavaTyping.Trap -> KavaTyping.Sweep
	with_trap = |walk, trap| { ..walk, traps: walk.traps.append(Met(trap)) }

	## Whether a value fits a typed place: its own type's, or a place its
	## type widens to exactly (`meeting_type`).
	is_fit : KavaTyping.Known, KavaTypes.Shape -> Bool
	is_fit = |known, scalar| match known {
		Declared(found) => found == scalar or KavaTyping.meeting_type(found, scalar) == Ok(scalar)
		Plain(found) => {
			is_own = found == scalar and !KavaTyping.is_changeable(found)
			is_own or KavaTyping.meeting_type(found, scalar) == Ok(scalar)
		}
		_ => False
	}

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
		_ if one == other and KavaTyping.is_numeric(one) => Ok(one)
		_ => Err(Apart)
	}

	## Whether a value fits a typed place, and the refusal's words when not:
	## `text` the value's, `is_division` whether it is a division.
	fit_why : KavaTyping.Known,
	{
		text : Str,
		is_division : Bool,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> Try({}, Str)
	fit_why = |known, { text, is_division, place, scalar }| {
		if KavaTyping.is_fit(known, scalar) {
			return Ok({})
		}
		wanted = "${place} is ${KavaTyping.name_of(scalar)}"
		unset = "it is never given a value"
		fix = KavaTyping.fix_for(known, { text, is_division, place, scalar })
		mismatch = |found| "`${text}` is ${KavaTyping.name_of(found)}, and ${wanted}: ${fix}"
		match known {
			Declared(found) => Err(mismatch(found))
			# An inferred array (`agreed_item`) is held by no type.
			Plain(found) if KavaTyping.is_changeable(found) => {
				named = KavaTyping.name_of(found)
				inferred = "an array written with no type, which untyped code may change"
				typed = "give it its type where it is written: `const ${text}: ${named} = ...`"
				Err("`${text}` is ${inferred}, and ${wanted}: ${typed}")
			}
			Plain(found) => Err(mismatch(found))
			Literal => Err("`${text}` is a number, and ${wanted}: ${fix}")
			Unassigned => Err("`${text}` has no known type (${unset}), and ${wanted}: ${fix}")
			Unknown({ subject, why }) => {
				reason = KavaTyping.reason_text(why)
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
	fix_for : KavaTyping.Known,
	{
		text : Str,
		is_division : Bool,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> Str
	fix_for = |known, { text, is_division, place, scalar }| {
		target = KavaTyping.name_of(scalar)
		convert = match scalar {
			Number => "toNumber"
			Whole32 => "toI32"
			Whole64 => "toI64"
			_ => ""
		}
		converted = |found| KavaTyping.conversion_fix({ found, scalar, text, is_division, convert })
		is_array_place = match scalar {
			Items(_) => True
			_ => False
		}
		exact = "an array changes in place, so its item type is exact"
		match known {
			Declared(Items(item)) if is_array_place => {
				named = KavaTyping.name_of(Items(item))
				"${exact}: type ${place} as `${named}`"
			}
			Declared(found) if convert != "" and KavaTyping.is_numeric(found) => converted(found)
			Plain(found) if convert != "" and KavaTyping.is_numeric(found) => converted(found)
			Declared(found) => "type ${place} as `${KavaTyping.name_of(found)}`"
			Plain(found) => "type ${place} as `${KavaTyping.name_of(found)}`"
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
					UnknownItem => Str.concat(
						"type the array the loop walks where it is declared: ",
						"`const items: ${target}[] = ...`",
					)
					FitsNoType => "give ${place} a ${target} value on every way there"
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
		(Number, Whole32) => KavaTyping.rounding_fix({ text, is_division, convert })
		(Number, Whole64) => KavaTyping.rounding_fix({ text, is_division, convert })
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
		"${KavaTyping.fraction_why}: `${convert}(Math.floor(${text}))`${divided}"
	}

	## The value an item read reads from at its root: `xs` of `xs[i][j]`.
	indexed_root : Ast.Expression -> Ast.Expression
	indexed_root = |code| match code {
		Index(object, _, _) => KavaTyping.indexed_root(object)
		_ => code
	}

	## Whether an expression is a quotient, `a / b`.
	is_quotient : Ast.Expression -> Bool
	is_quotient = |code| match code {
		Binary(Divide, _, _, _) => True
		_ => False
	}

	## Why a number reaches an integer's place only by a named rounding.
	fraction_why : Str
	fraction_why = "a number may hold a fraction or NaN, so name the rounding"

	## An expression held to a typed place: the walk, the fault recorded when
	## it doesn't fit.
	held_to : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		place : Str,
		scalar : KavaTypes.Shape,
	} -> KavaTyping.Sweep
	held_to = |walk, { code, place, scalar }| {
		(after, known) = KavaTyping.expression(walk, { code: code, want: Want(scalar) })
		at = KavaTyping.place_of(code, walk.here)
		# A subclass's instance fits its parent's place.
		is_subclass = match (known, scalar) {
			(
				Declared(Instance(child)),
				Instance(ancestor),
			) => KavaClasses.descends(walk.facts.classes, { child, ancestor })
			_ => False
		}
		fitted = if is_subclass {
			Declared(scalar)
		} else {
			known
		}
		if KavaTyping.is_fit(fitted, scalar) {
			return after
		}
		fitting = {
			text: KavaTyping.text_of(code),
			is_division: KavaTyping.is_quotient(code),
			place,
			scalar,
		}
		match KavaTyping.fit_why(fitted, fitting) {
			Ok({}) => after
			Err(why) => KavaTyping.with_refusal(after, { at: at, why })
		}
	}

	## An argument held to its parameter's place, as `held_to` holds it; at a
	## rest's place (`rest`), an array passed whole is refused with the fix
	## that fits a rest, its items passed one by one (kava refuses a spread
	## into typed parameters).
	rest_held_to : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		place : Str,
		scalar : KavaTypes.Shape,
		rest : Bool,
	} -> KavaTyping.Sweep
	rest_held_to = |walk, { code, place, scalar, rest }| {
		if !rest {
			return KavaTyping.held_to(walk, { code, place, scalar })
		}
		(after, known) = KavaTyping.expression(walk, { code: code, want: Want(scalar) })
		match known {
			Declared(Items(item)) => {
				text = KavaTyping.text_of(code)
				named = KavaTyping.name_of(Items(item))
				one_each = "each argument there is one item"
				fix = "pass its items one by one"
				fits_not = "`${text}` is ${named}, and ${place} is ${KavaTyping.name_of(scalar)}"
				why = "${fits_not}: ${one_each}: ${fix}"
				KavaTyping.with_refusal(after, { at: KavaTyping.place_of(code, walk.here), why })
			}
			_ => KavaTyping.held_to(walk, { code, place, scalar })
		}
	}

	## Where an expression starts, or `fallback` for one the tree doesn't
	## place.
	place_of : Ast.Expression, Ast.Where -> Ast.Where
	place_of = |code, fallback| KavaTyping.first_place(code) ?? fallback

	## Where an expression starts, or `Unplaced` for one the tree doesn't
	## place (a literal, or a logical or conditional one that starts with
	## one).
	first_place : Ast.Expression -> Try(Ast.Where, [Unplaced])
	first_place = |code| {
		within = |inner, at| Ok(KavaTyping.first_place(inner) ?? at)
		match code {
			Name(_, _, at) => Ok(at)
			Binary(_, left, _, at) => within(left, at)
			Unary(_, _, at) => Ok(at)
			Assign(_, _, _, at) => Ok(at)
			Update(_, _, _, at) => Ok(at)
			Member(object, _, at) => within(object, at)
			Index(object, _, at) => within(object, at)
			Call(callee, _, at) => within(callee, at)
			Logical(_, left, _) => KavaTyping.first_place(left)
			Conditional(test, _, _) => KavaTyping.first_place(test)
			New(_, _, at) => Ok(at)
			_ => Err(Unplaced)
		}
	}

	# ---- text ------------------------------------------------------------------

	number_text : F64 -> Str
	number_text = |value| {
		limit = 18446744073709551615.0
		is_whole = value.div_trunc_by(1.0) == value and value > -limit and value < limit
		if !is_whole {
			value.to_str()
		} else if value < 0.0 {
			"-${KavaTyping.number_text(-value)}"
		} else {
			why = "KavaTyping.number_text: a whole number under 2^64 is a U64"
			(value.to_u64_try() ?? crash why).to_str()
		}
	}

	operator_spelling : Ast.BinaryOperator -> Str
	operator_spelling = |operator| match operator {
		Add => "+"
		Subtract => "-"
		Multiply => "*"
		Divide => "/"
		Remainder => "%"
		Power => "**"
		StrictEqual => "==="
		StrictNotEqual => "!=="
		Less => "<"
		LessOrEqual => "<="
		Greater => ">"
		GreaterOrEqual => ">="
		BitAnd => "&"
		BitOr => "|"
		BitExclusiveOr => "^"
		ShiftLeft => "<<"
		ShiftRight => ">>"
		ShiftRightUnsigned => ">>>"
	}

	## An expression as a message names it.
	text_of : Ast.Expression -> Str
	text_of = |code| {
		inner = |part| match part {
			Binary(_, _, _, _) => "(${KavaTyping.text_of(part)})"
			Logical(_, _, _) => "(${KavaTyping.text_of(part)})"
			Conditional(_, _, _) => "(${KavaTyping.text_of(part)})"
			Assign(_, _, _, _) => "(${KavaTyping.text_of(part)})"
			_ => KavaTyping.text_of(part)
		}
		listed = |items| Str.join_with(
			items.map(
				|item| match item {
					Single(value) => KavaTyping.text_of(value)
					Spread(value, _) => "...${KavaTyping.text_of(value)}"
				},
			),
			", ",
		)
		match code {
			Number(value) => KavaTyping.number_text(value)
			Text(text) => KavaChecks.string_literal(text)
			Template(_, _) => "a template"
			Boolean(True) => "true"
			Boolean(False) => "false"
			Null => "null"
			Undefined => "undefined"
			Name(name, _, _) => name
			ArrayLit(_, _) => "[...]"
			ObjectLit(_) => "{ ... }"
			Unary(Not, value, _) => "!${inner(value)}"
			Unary(Negate, value, _) => "-${inner(value)}"
			Unary(Plus, value, _) => "+${inner(value)}"
			Unary(TypeOf, value, _) => "typeof ${inner(value)}"
			Unary(BitNot, value, _) => "~${inner(value)}"
			Binary(
				operator,
				left,
				right,
				_,
			) => "${inner(left)} ${KavaTyping.operator_spelling(operator)} ${inner(right)}"
			Logical(And, left, right) => "${inner(left)} && ${inner(right)}"
			Logical(Or, left, right) => "${inner(left)} || ${inner(right)}"
			Logical(Nullish, left, right) => "${inner(left)} ?? ${inner(right)}"
			Conditional(test, yes, no) => "${inner(test)} ? ${inner(yes)} : ${inner(no)}"
			Assign(target, Set, value, _) => "${KavaTyping.target_text(target)} = ${inner(value)}"
			Assign(target, Combine(operator), value, _) => {
				spelled = KavaTyping.operator_spelling(operator)
				"${KavaTyping.target_text(target)} ${spelled}= ${inner(value)}"
			}
			Assign(target, _, value, _) => "${KavaTyping.target_text(target)} ??= ${inner(value)}"
			Update(target, Increment, Prefix, _) => "++${KavaTyping.target_text(target)}"
			Update(target, Decrement, Prefix, _) => "--${KavaTyping.target_text(target)}"
			Update(target, Increment, Postfix, _) => "${KavaTyping.target_text(target)}++"
			Update(target, Decrement, Postfix, _) => "${KavaTyping.target_text(target)}--"
			Member(object, key, _) => "${inner(object)}.${key}"
			Index(object, key, _) => "${inner(object)}[${KavaTyping.text_of(key)}]"
			Call(callee, arguments, _) => "${inner(callee)}(${listed(arguments)})"
			New(callee, arguments, _) => "new ${inner(callee)}(${listed(arguments)})"
			OptionalMember(object, key, _) => "${inner(object)}?.${key}"
			OptionalIndex(object, key, _) => "${inner(object)}?.[${KavaTyping.text_of(key)}]"
			OptionalCall(callee, arguments, _) => "${inner(callee)}?.(${listed(arguments)})"
			Chain(chain) => KavaTyping.text_of(chain)
			Function(_) => "a function"
			_ => "an expression"
		}
	}

	target_text : Ast.Target -> Str
	target_text = |target| match target {
		ToName(name, _, _) => name
		ToMember(object, key) => "${KavaTyping.text_of(object)}.${key}"
		ToIndex(object, key) => "${KavaTyping.text_of(object)}[${KavaTyping.text_of(key)}]"
	}

	# ---- statements ------------------------------------------------------------

	scope_entered : KavaTyping.Sweep -> KavaTyping.Sweep
	scope_entered = |walk| {
		serial = walk.serial + 1
		{
			..walk,
			serial: serial,
			scopes: walk.scopes.append(serial),
		}
	}

	scope_left : KavaTyping.Sweep, List(U64) -> KavaTyping.Sweep
	scope_left = |walk, scopes| { ..walk, scopes: scopes }

	block : KavaTyping.Sweep, Ast.Block -> KavaTyping.Sweep
	block = |walk, code| match code.scoping {
		Scoped(_) => {
			# The scopes are read before the walk goes in, so nothing keeps
			# the outer walk alive while the inner one grows its tables
			# (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTyping.statements(KavaTyping.scope_entered(walk), code.statements)
			KavaTyping.scope_left(inside, outer_scopes)
		}
		Unscoped => KavaTyping.statements(walk, code.statements)
	}

	## The statements in order, the functions they declare bound first (a
	## declaration is hoisted).
	statements : KavaTyping.Sweep, List(Ast.Statement) -> KavaTyping.Sweep
	statements = |walk, codes| {
		outer_pending = walk.pending_declarations
		var $walk = walk
		for each in codes {
			match each {
				FunctionDeclaration(boxed, slot) => {
					definition = boxed.unbox()
					match KavaTyping.variable_of($walk, slot) {
						Ok(variable) => {
							signature = {
								..KavaTyping.signature_at($walk, definition.at),
								name: definition.name,
							}
							$walk = KavaTyping.bound(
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
								match KavaTyping.variable_of($walk, slot) {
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
	expect_held : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		known : KavaTyping.Known,
	} -> KavaTyping.Sweep
	expect_held = |walk, { code, known }| {
		if walk.facts.expects.is_empty() or !walk.results.is_empty() {
			return walk
		}
		# An expression the tree doesn't place is no expect's here: the unmet
		# expect is reported at its own span's place (`found_in`).
		at = match KavaTyping.first_place(code) {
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
					text = KavaTyping.text_of(code)
					what = KavaTyping.description(known)
					claim = "an `expect` states a boolean"
					why = "${claim}, and `${text}` is ${what}: compare it (`===`)"
					KavaTyping.with_refusal(met, { at, why })
				}
			}
			Err(NotFound) => walk
		}
	}

	signature_at : KavaTyping.Sweep, Ast.Where -> KavaTyping.FunctionTypes
	signature_at = |walk, at| match walk.facts.signatures.get(at) {
		Ok(signature) => signature
		Err(KeyNotFound) => { name: "", parameters: [], result: Untyped }
	}

	## Whether the code walked is typed: the body of a typed function, or
	## the top level of a program that writes a type anywhere. Typed code has
	## no exceptions: a fault it meets is a trap that ends the program
	## (general policy; the campfire port uses none). An untyped function
	## may still catch what a checked build's guards throw.
	is_typed_code : KavaTyping.Sweep -> Bool
	is_typed_code = |walk| match walk.results.last() {
		Ok({ result: Untyped, .. }) => False
		Ok(_) => True
		Err(ListWasEmpty) => walk.facts.names.len() > 0 or walk.facts.signatures.len() > 0
	}

	has_typed_parameter : KavaTyping.FunctionTypes -> Bool
	has_typed_parameter = |signature| {
		is_typed = |parameter| parameter.scalar != Untyped
		signature.parameters.any(is_typed)
	}

	statement : KavaTyping.Sweep, Ast.Statement -> KavaTyping.Sweep
	statement = |walk, code| match code {
		Expression(value) => {
			(typed, known) = KavaTyping.free_type(walk, value)
			KavaTyping.expect_held(typed, { code: value, known })
		}
		Declare(binding, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = KavaTyping.declaration($walk, { binding, declarator })
				$walk = match declarator.pattern {
					Leaf(ToName(_, slot, _)) =>
						match KavaTyping.variable_of($walk, slot) {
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
		FunctionDeclaration(boxed, _) => KavaTyping.function(walk, boxed.unbox())
		If(test, yes, no) => {
			tested = KavaTyping.free_type(walk, test).0
			KavaTyping.statement(KavaTyping.statement(tested, yes), no)
		}
		While(loop) => KavaTyping.statement(KavaTyping.free_type(walk, loop.test).0, loop.body)
		For(loop) => {
			# Read before the walk goes in (QUADRATIC.md, entry 11).
			outer_scopes = walk.scopes
			inside = KavaTyping.scope_entered(walk)
			started = KavaTyping.statement(inside, loop.init)
			tested = match loop.test {
				Tested(test) => KavaTyping.free_type(started, test).0
				Always => started
			}
			stepped_on = match loop.update {
				Updated(each_update) => KavaTyping.free_type(tested, each_update).0
				NoUpdate => tested
			}
			KavaTyping.scope_left(KavaTyping.statement(stepped_on, loop.body), outer_scopes)
		}
		ForOf(loop) => {
			(iterated, known) = KavaTyping.iterated_item(walk, loop.iterable)
			inside = KavaTyping.scope_entered(iterated)
			named = match (known, loop.pattern) {
				(Declared(Items(item)), Leaf(ToName(name, slot, at))) =>
					match KavaTyping.variable_of(inside, slot) {
						Ok(variable) => KavaTyping.bound(
							KavaTyping.with_declared(inside, { at, variable }),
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
				(Declared(Items(item)), pattern) => KavaTyping.take_apart(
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
					KavaTyping.pattern_unknown(inside, { pattern, why })
				}
			}
			defaulted = KavaTyping.pattern_defaults_held(named, loop.pattern)
			KavaTyping.scope_left(KavaTyping.statement(defaulted, loop.body), walk.scopes)
		}
		BlockStatement(inner) => KavaTyping.block(walk, inner)
		Return(value) => KavaTyping.check_return(walk, value)
		Throw(value, at) if KavaTyping.is_typed_code(walk) => KavaTyping.with_refusal(
			KavaTyping.free_type(walk, value).0,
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
		Try({ handler, .. }) if KavaTyping.is_typed_code(walk) => KavaTyping.with_refusal(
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
							inside = KavaTyping.scope_entered(after_try)
							named = KavaTyping.pattern_defaults_held(
								KavaTyping.pattern_unknown(
									inside,
									{ pattern: pattern, why: Caught },
								),
								pattern,
							)
							KavaTyping.scope_left(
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
			compared = KavaTyping.free_type(walk, switch.discriminant).0
			inside = match switch.scoping {
				Scoped(_) => KavaTyping.scope_entered(compared)
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(test) => KavaTyping.free_type($walk, test).0
					Otherwise => $walk
				}
				$walk = KavaTyping.statements($walk, each.statements)
			}
			KavaTyping.scope_left($walk, compared.scopes)
		}
		Labelled(_, body) => KavaTyping.statement(walk, body)
		_ => walk
	}

	## A name a loop's pattern declares, bound to its proved type.
	typed_name : KavaTyping.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		shape : KavaTypes.Shape,
	} -> KavaTyping.Sweep
	typed_name = |walk, { name, slot, at, shape }| match KavaTyping.variable_of(walk, slot) {
		Ok(variable) => KavaTyping.bound(
			KavaTyping.with_declared(walk, { at, variable }),
			{ variable, name, binding: Typed(shape) },
		)
		Err(Unplaced) => walk
	}

	## A pattern that takes a typed value apart: refused when a part could be
	## changed in place, since its names are untyped; otherwise its names are
	## unknown, holding numbers, strings, booleans and bigints alone, but for
	## a top-level rest of an array (`[first, ...rest]`), a fresh copy of the
	## items left over, so of the array's own type, and, in a loop's head
	## (`head`), an item named with a default that is a literal of the item
	## type (`[a = 0]`): past the array's end the item is `undefined` and the
	## default applies, so the name always holds the item type. Any other
	## item taken apart stays unknown, since past the array's end it is
	## `undefined`. A pattern that takes a method out of a typed class's
	## instance (`const { h } = a`) is refused, as reading `a.h` is
	## (`instance_member`): the method's `this` is typed.
	take_apart : KavaTyping.Sweep,
	{
		pattern : Ast.Pattern,
		shape : KavaTypes.Shape,
		at : Ast.Where,
		head : [LoopHead, Declaration],
	} -> KavaTyping.Sweep
	take_apart = |walk, { pattern, shape, at, head }| {
		has_changeable_part = match shape {
			Items(item) => KavaTyping.is_changeable(item)
			Record(fields) => fields.any(|(_, field)| KavaTyping.is_changeable(field))
			_ => False
		}
		if has_changeable_part {
			parts = "its untyped names could change the parts"
			by_name = "read its parts by their typed name instead"
			why = "a pattern takes a ${KavaTyping.name_of(shape)} apart, and ${parts}: ${by_name}"
			KavaTyping.with_refusal(walk, { at, why })
		} else {
			match (shape, pattern) {
				(Items(item), ArrayPattern(items, rest)) => {
					var $walk = walk
					for each in items {
						$walk = match each {
							Item(
								Leaf(ToName(name, slot, name_at)),
								Defaulted(default),
							) if head == LoopHead and KavaTyping.is_default_of(default, item) => {
								KavaTyping.part_named(
									$walk,
									{
										name,
										slot,
										at: name_at,
										known: Declared(item),
									},
								)
							}
							Item(inner, _) => KavaTyping.pattern_unknown(
								$walk,
								{ pattern: inner, why: TakenApart },
							)
							Hole => $walk
						}
					}
					match rest {
						# A fresh copy of the items left over, a typed array made
						# here: its type is kept as a `Rest` site at its name.
						RestOf(Leaf(ToName(name, slot, name_at))) => {
							copied = Declared(shape)
							named = KavaTyping.part_named(
								$walk,
								{
									name,
									slot,
									at: name_at,
									known: copied,
								},
							)
							site = { node: Rest, at: name_at }
							KavaTyping.with_expression(named, { site, known: copied })
						}
						RestOf(inner) => KavaTyping.pattern_unknown(
							$walk,
							{ pattern: inner, why: TakenApart },
						)
						NoRest => $walk
					}
				}
				(Instance(class_name), ObjectPattern(properties, _)) => {
					classes = walk.facts.classes
					is_method = |property| KavaClasses.method_of(
						classes,
						{ class_name, name: property.key },
					).is_ok()
					match properties.find_first(is_method) {
						Ok(property) => {
							method = "`${property.key}` is a method of class `${class_name}`"
							typed_this = "${method}, whose `this` is typed"
							taken_out = "taken out as a value"
							any_this = "${taken_out} it could be called with any other `this`"
							fix = "call it on its instance"
							why = "${typed_this}: ${any_this}: ${fix}"
							KavaTyping.with_refusal(walk, { at, why })
						}
						Err(NotFound) => KavaTyping.pattern_unknown(
							walk,
							{ pattern, why: TakenApart },
						)
					}
				}
				_ => KavaTyping.pattern_unknown(walk, { pattern, why: TakenApart })
			}
		}
	}

	## A name a pattern takes a typed part into: a local of the part's type.
	part_named : KavaTyping.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		known : KavaTyping.Known,
	} -> KavaTyping.Sweep
	part_named = |walk, { name, slot, at, known }| match KavaTyping.variable_of(walk, slot) {
		Ok(variable) => {
			declared = KavaTyping.with_declared(walk, { at, variable })
			KavaTyping.bound(declared, { variable, name, binding: Local(known) })
		}
		Err(Unplaced) => walk
	}

	## Whether a default is a literal of a scalar type: a number of a number
	## type's (a whole one in an integer's range), a string or a boolean.
	is_default_of : Ast.Expression, KavaTypes.Shape -> Bool
	is_default_of = |code, shape| match code {
		Number(_) if shape == Number => True
		Number(value) => {
			KavaTyping.is_whole_literal(value) and KavaTyping.is_literal_of(value, shape)
		}
		Text(_) => shape == Text
		Boolean(_) => shape == Boolean
		_ => False
	}

	## Each name a pattern binds, untyped and unknown.
	pattern_unknown : KavaTyping.Sweep,
	{
		pattern : Ast.Pattern,
		why : KavaTyping.Unknowing,
	} -> KavaTyping.Sweep
	pattern_unknown = |walk, { pattern, why }| {
		var $walk = walk
		for leaf in KavaTyping.pattern_leaves(pattern) {
			$walk = match leaf {
				ToName(name, slot, at) =>
					match KavaTyping.variable_of($walk, slot) {
						Ok(variable) =>
							match $walk.bindings.get(variable) {
								# A pattern declaring the name: it has no known type.
								Err(KeyNotFound) => KavaTyping.bound(
									$walk,
									{
										variable,
										name,
										binding: Local(Unknown({ subject: name, why })),
									},
								)
								Ok(entry) =>
									match KavaTyping.write_rule(entry.binding) {
										Held(scalar) | Inferred(scalar) => {
											refused = KavaTyping.pattern_write_why(name, scalar)
											KavaTyping.with_refusal($walk, { at, why: refused })
										}
										_ => $walk
									}
							}
						Err(Unplaced) => $walk
					}
				ToMember(object, _) => KavaTyping.pattern_place_held(
					$walk,
					{
						target: leaf,
						object,
						key: Err(NoKey),
					},
				)
				ToIndex(object, key) => KavaTyping.pattern_place_held(
					$walk,
					{
						target: leaf,
						object,
						key: Ok(key),
					},
				)
			}
		}
		$walk
	}

	## R3: a pattern writes no place of a typed value, an array's item or
	## `length`, a record's field, a class's field (adversary passes 1 and 2:
	## `[xs[3]] = [1]` left a hole, `[xs.length] = [4]` three, `[r.a] = ["s"]`
	## put a string in an `i64` field): a pattern can't hold what it writes
	## to a type, so it is written by its plain assignment.
	pattern_place_held : KavaTyping.Sweep,
	{
		target : Ast.Target,
		object : Ast.Expression,
		key : Try(Ast.Expression, [NoKey]),
	} -> KavaTyping.Sweep
	pattern_place_held = |walk, { target, object, key }| {
		here = walk.here
		(after_object, known) = KavaTyping.free_type(walk, object)
		after = match key {
			Ok(index) => KavaTyping.free_type(after_object, index).0
			Err(NoKey) => after_object
		}
		match known {
			Declared(shape) => {
				written = KavaTyping.target_text(target)
				typed = KavaTyping.name_of(shape)
				# The fix is a write kava accepts: an array's `length` isn't
				# written at all, so its fix is a new array.
				fix = match (shape, target) {
					(Items(_), ToMember(_, "length")) => "make a new array: `xs.slice(0, n)`"
					(Items(_), ToMember(_, _)) => {
						"an array's properties aren't written: write its items by index"
					}
					(Keyed(_, _), _) | (Members(_), _) => "change it by its methods"
					_ => "write it by `${written} = <a value>`"
				}
				why = Str.concat(
					"`${written}` is a place of a ${typed}, and a pattern can't hold what it ",
					"writes to a type: ${fix}",
				)
				KavaTyping.with_refusal(after, { at: KavaTyping.place_of(object, here), why })
			}
			_ => after
		}
	}

	## Why a pattern may not write a local held to its type, and the fixes
	## that pass: the local written by itself, or new names.
	pattern_write_why : Str, KavaTypes.Shape -> Str
	pattern_write_why = |name, scalar| {
		typed = "`${name}` is ${KavaTyping.name_of(scalar)}"
		given = "a pattern gives it a value with no known type"
		held = "where its value is held to its type"
		by_itself = "write `${name}` by itself, `${name} = ...`, ${held}"
		"${typed}, and ${given}: ${by_itself}, or bind the pattern's values to new names"
	}

	pattern_leaves : Ast.Pattern -> List(Ast.Target)
	pattern_leaves = |pattern| {
		rest_leaves = |rest| match rest {
			RestOf(inner) => KavaTyping.pattern_leaves(inner)
			NoRest => []
		}
		match pattern {
			Leaf(target) => [target]
			ArrayPattern(items, rest) => {
				var $leaves = []
				for item in items {
					match item {
						Item(inner, _) => {
							$leaves = List.concat($leaves, KavaTyping.pattern_leaves(inner))
						}
						Hole => {}
					}
				}
				List.concat($leaves, rest_leaves(rest))
			}
			ObjectPattern(properties, rest) => {
				var $leaves = []
				for property in properties {
					$leaves = List.concat($leaves, KavaTyping.pattern_leaves(property.pattern))
				}
				List.concat($leaves, rest_leaves(rest))
			}
		}
	}

	## The name a named function expression gives itself, when `definition`
	## is the call Parser's `function_expression` makes of one: its first
	## statement declares that name (`SelfName`).
	self_name_of : Ast.FunctionDefinition -> Try(Str, [NotSelfNamed])
	self_name_of = |definition| match definition.statements.first() {
		Ok(Declare(SelfName, [{ pattern: Leaf(ToName(name, _, _)), .. }])) => Ok(name)
		_ => Err(NotSelfNamed)
	}

	## A `let`'s or a `const`'s declarator.
	declaration : KavaTyping.Sweep,
	{
		binding : Ast.Binding,
		declarator : Ast.Declarator,
	} -> KavaTyping.Sweep
	declaration = |walk, { binding, declarator }| {
		here = KavaTyping.name_declared({ ..walk, here: declarator.at }, declarator.pattern)
		match declarator.pattern {
			Leaf(ToName(name, slot, at)) => {
				variable = match KavaTyping.variable_of(here, slot) {
					Ok(found) => found
					Err(Unplaced) => {
						return match declarator.init {
							# F23: a name Resolve doesn't place has no type.
							Initialized(value) => KavaTyping.default_kept(
								here,
								{ defaulted: value, place: FreeName(name) },
							)
							Uninitialized => here
						}
					}
				}
				match here.facts.names.get(at) {
					Ok(scalar) => {
						typed = KavaTyping.bound(here, { variable, name, binding: Typed(scalar) })
						match declarator.init {
							Initialized(value) => KavaTyping.held_to(
								typed,
								{ code: value, place: "`${name}`", scalar },
							)
							Uninitialized => KavaTyping.with_refusal(
								typed,
								{
									at: at,
									why: Str.concat(
										"`${name}` is ${KavaTyping.name_of(scalar)}, ",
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
							Initialized(init) if KavaTyping.is_class_part(name) => {
								table_name = name.drop_prefix("#methods ")
								class_name = table_name.drop_prefix("#construct ")
								walked = KavaTyping.free_type(
									{ ..here, in_class: class_name },
									init,
								).0
								part = KavaTyping.unknown(name, ClassPart)
								KavaTyping.bound(
									{ ..walked, in_class: "" },
									{ variable, name, binding: Local(part) },
								)
							}
							Initialized(Function(boxed)) if binding == Const => {
								definition = boxed.unbox()
								signature = {
									..KavaTyping.signature_at(here, definition.at),
									name: name,
								}
								callable = KavaTyping.bound(
									here,
									{ variable, name, binding: Callable(signature) },
								)
								KavaTyping.function(callable, definition)
							}
							Initialized(value) => {
								(after, known) = KavaTyping.free_type(here, value)
								KavaTyping.bound(after, { variable, name, binding: Local(known) })
							}
							Uninitialized => KavaTyping.bound(
								here,
								{ variable, name, binding: Local(Unassigned) },
							)
						}
				}
			}
			pattern => {
				named = match declarator.init {
					Initialized(value) => {
						(after, known) = KavaTyping.free_type(here, value)
						match known {
							Declared(shape) => KavaTyping.take_apart(
								after,
								{
									pattern,
									shape,
									at: declarator.at,
									head: Declaration,
								},
							)
							_ => KavaTyping.pattern_unknown(after, { pattern, why: BoundByPattern })
						}
					}
					Uninitialized => KavaTyping.pattern_unknown(
						here,
						{ pattern: pattern, why: BoundByPattern },
					)
				}
				KavaTyping.pattern_defaults_held(named, pattern)
			}
		}
	}

	## The walk with a declaration's name kept by its place, when it is one
	## name the sweep places.
	name_declared : KavaTyping.Sweep, Ast.Pattern -> KavaTyping.Sweep
	name_declared = |walk, pattern| match pattern {
		Leaf(ToName(_, slot, at)) =>
			match KavaTyping.variable_of(walk, slot) {
				Ok(variable) => KavaTyping.with_declared(walk, { at, variable })
				Err(Unplaced) => walk
			}
		_ => walk
	}

	## A typed array or record written to a local whose declaration gave it
	## no such type is refused: the local would hide it from the rules.
	kept_in_local : KavaTyping.Sweep,
	{
		variable : KavaTyping.Variable,
		name : Str,
		known : KavaTyping.Known,
		at : Ast.Where,
	} -> KavaTyping.Sweep
	kept_in_local = |walk, { variable, name, known, at }| match known {
		Declared(shape) if KavaTyping.is_changeable(shape) =>
			match KavaTyping.binding_of(walk, variable) {
				Local(Declared(agreed)) if agreed == shape => walk
				binding => {
					untyped = match binding {
						Local(Plain(_)) => "is an array written with no type"
						Local(Literal) => "starts as an integer literal, which gives it no type"
						Local(Unassigned) => "is declared with no value"
						_ => "has no type of its own"
					}
					named = KavaTyping.name_of(shape)
					typed_value = KavaTyping.articled_name(shape)
					hidden = "would hide a typed value from the rules"
					hides = "so ${typed_value} written to it ${hidden}"
					annotated = "`let ${name}: ${named} = ...`"
					typed = "type `${name}` where it is declared"
					every = "if every value it holds is ${typed_value}"
					own = "write the value to a typed local of its own"
					fix = "${typed}, ${every} (${annotated}), or ${own}"
					why = "`${name}` ${untyped}, ${hides}: ${fix}"
					KavaTyping.with_refusal(walk, { at, why })
				}
			}
		_ => walk
	}

	## A typed array or record reaching an untyped place is refused: untyped
	## code could change it in place, behind the rules' back.
	kept_typed : KavaTyping.Sweep,
	{
		known : KavaTyping.Known,
		text : Str,
		place : KavaTyping.UntypedPlace,
		at : Ast.Where,
	} -> KavaTyping.Sweep
	kept_typed = |walk, { known, text, place, at }| match known {
		Declared(shape) if KavaTyping.is_changeable(shape) => {
			named = KavaTyping.name_of(shape)
			fix = match place {
				ResultOf(_) => "give it the result type `${named}`"
				ParameterOf(_, _) | ParametersOf(_) | NoParameterThere(_) | DefaultOf(_, _) =>
					"type that parameter as `${named}`"
				ArrayLiteral | ObjectLiteral => Str.concat(
					"write it with a type: ",
					"`const written: <its type> = ...`",
				)
				JoinedWith({ other, operator: _, fix: TypeThePlace }) => Str.concat(
					"give the place the value goes to the type `${named}`, so `${other}` ",
					"takes it: `const <its name>: ${named} = ...`",
				)
				JoinedWith(
					{
						other: _,
						operator: _,
						fix: TypeTheName(name),
					},
				) =>
					"type `${name}` where it is declared: `let ${name}: ${named} = ...`"
				JoinedWith(
					{
						other: _,
						operator: _,
						fix: TypeTheParameter(name),
					},
				) =>
					"type the parameter `${name}`: `${name}: ${named}`"
				JoinedWith(
					{
						other,
						operator: _,
						fix: OtherType(theirs),
					},
				) => Str.concat(
					"`${other}` is ${theirs}, another type: keep the two apart, ",
					"each in a local of its own type",
				)
				JoinedWith({ other, operator: _, fix: TypeTheSource }) =>
					"annotate where `${other}` comes from as `${named}`"
				_ => "type that value as the type it holds, or keep `${text}` from it"
			}
			said = KavaTyping.untyped_place_text(place)
			why = "`${text}` is ${named}, and ${said}, so untyped code could change it: ${fix}"
			KavaTyping.with_refusal(walk, { at, why })
		}
		_ => walk
	}

	## F15: a thrown value reaches whatever `catch` receives it, an untyped
	## name, so a changeable typed value is never thrown (adversary pass 1,
	## b10: `throw XS`, then `e[3] = 1` in the `catch`).
	thrown_held : KavaTyping.Sweep, { thrown : Ast.Expression, at : Ast.Where } -> KavaTyping.Sweep
	thrown_held = |walk, { thrown, at }| {
		(after, known) = KavaTyping.free_type(walk, thrown)
		KavaTyping.kept_typed(
			after,
			{
				known,
				text: KavaTyping.text_of(thrown),
				place: Thrown,
				at: KavaTyping.place_of(thrown, at),
			},
		)
	}

	## A default's value walked and held as it reaches an untyped name.
	default_kept : KavaTyping.Sweep,
	{
		defaulted : Ast.Expression,
		place : KavaTyping.UntypedPlace,
	} -> KavaTyping.Sweep
	default_kept = |walk, { defaulted, place }| {
		at = KavaTyping.place_of(defaulted, walk.here)
		(after, known) = KavaTyping.free_type(walk, defaulted)
		KavaTyping.kept_typed(
			after,
			{
				known,
				text: KavaTyping.text_of(defaulted),
				place,
				at,
			},
		)
	}

	## F8: each default in a pattern, walked and held: the names a pattern
	## binds have no type, so a default that is a changeable typed value
	## would hand it to untyped code (adversary pass 1, d02 to d04:
	## `const [a = XS] = []`). A literal default of a loop's typed item
	## (`take_apart`) is a scalar, so it passes.
	pattern_defaults_held : KavaTyping.Sweep, Ast.Pattern -> KavaTyping.Sweep
	pattern_defaults_held = |walk, pattern| {
		defaulted = |given, default| match default {
			Defaulted(value) => KavaTyping.default_kept(
				given,
				{ defaulted: value, place: PatternDefault },
			)
			NoDefault => given
		}
		rested = |given, rest| match rest {
			RestOf(inner) => KavaTyping.pattern_defaults_held(given, inner)
			NoRest => given
		}
		match pattern {
			Leaf(_) => walk
			ArrayPattern(items, rest) => {
				var $walk = walk
				for item in items {
					$walk = match item {
						Item(inner, default) => KavaTyping.pattern_defaults_held(
							defaulted($walk, default),
							inner,
						)
						Hole => $walk
					}
				}
				rested($walk, rest)
			}
			ObjectPattern(properties, rest) => {
				var $walk = walk
				for property in properties {
					$walk = KavaTyping.pattern_defaults_held(
						defaulted($walk, property.default),
						property.pattern,
					)
				}
				rested($walk, rest)
			}
		}
	}

	## F6: each parameter's default, walked and held. A typed parameter's is
	## held to its type; an untyped one's may not be a changeable typed
	## value, which the parameter would hand to untyped code (adversary pass
	## 1, b07: `function u(a = XS) { a.length = 9 }`). The defaults inside a
	## parameter's pattern are F8's.
	parameter_defaults_held : KavaTyping.Sweep,
	{
		binding : Ast.ParameterBinding,
		function_name : Str,
		typed : List({ name : Str, binding : KavaTyping.Binding }),
	} -> KavaTyping.Sweep
	parameter_defaults_held = |walk, { binding, function_name, typed }| match binding {
		Plain => walk
		Patterned({ items, rest }) => {
			var $walk = walk
			for item in items {
				$walk = match (item.default, item.pattern) {
					(Defaulted(value), Leaf(ToName(parameter, _, _))) => {
						found = typed.find_first(|each| each.name == parameter)
						match found {
							Ok({ binding: Typed(scalar), .. }) => KavaTyping.held_to(
								$walk,
								{ code: value, place: "`${parameter}`", scalar },
							)
							_ => KavaTyping.default_kept(
								$walk,
								{ defaulted: value, place: DefaultOf(function_name, parameter) },
							)
						}
					}
					(Defaulted(value), _) => KavaTyping.default_kept(
						$walk,
						{ defaulted: value, place: PatternDefault },
					)
					(NoDefault, _) => $walk
				}
				$walk = KavaTyping.pattern_defaults_held($walk, item.pattern)
			}
			match rest {
				RestOf(inner) => KavaTyping.pattern_defaults_held($walk, inner)
				NoRest => $walk
			}
		}
	}

	## An untyped place, as a refusal says it.
	untyped_place_text : KavaTyping.UntypedPlace -> Str
	untyped_place_text = |place| match place {
		ResultOf(name) => "${name} has no result type"
		ArrayLiteral => "the array it goes in has no type"
		ObjectLiteral => "the object it goes in has no type"
		PropertyOf(written) => "`${written}` is a property of a value with no known type"
		ItemOf(written) => "`${written}` is an item of a value with no known type"
		MethodOf(method) => "`${method}` is a method of a value with no known type"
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
		JoinedWith({ other, operator, fix: _ }) =>
			"it meets `${other}` at `${operator}` with no type in common"
	}

	## Each value walked as it reaches an untyped place, `place` saying which.
	untyped_reached : KavaTyping.Sweep,
	{
		values : List(Ast.Element),
		place : KavaTyping.UntypedPlace,
	} -> KavaTyping.Sweep
	untyped_reached = |walk, reached| KavaTyping.untyped_read(walk, reached).walk

	## `untyped_reached`'s walk, and what it found each value to be (a
	## spread's, the spread value's own).
	untyped_read : KavaTyping.Sweep,
	{
		values : List(Ast.Element),
		place : KavaTyping.UntypedPlace,
	} -> { walk : KavaTyping.Sweep, given : List(KavaTyping.Known) }
	untyped_read = |walk, { values, place }| {
		# The place is read before the walk is handed on, so nothing keeps the
		# walk given alive while its tables grow (QUADRATIC.md, entry 16).
		here = walk.here
		var $walk = walk
		var $given = []
		for element in values {
			value = match element {
				Single(single) => single
				Spread(spread, _) => spread
			}
			(after, known) = KavaTyping.free_type($walk, value)
			at = KavaTyping.place_of(value, here)
			$walk = KavaTyping.kept_typed(
				after,
				{
					known,
					text: KavaTyping.text_of(value),
					place,
					at,
				},
			)
			$given = $given.append(known)
		}
		{ walk: $walk, given: $given }
	}

	## A function met: its body is walked at the end of the function body
	## (or the program) it is written in (`deferred_walked`), since it runs
	## when it is called, not where it is written; by then the walk has met
	## every declaration it can see. Its findings stand here, in the order
	## they report in.
	function : KavaTyping.Sweep, Ast.FunctionDefinition -> KavaTyping.Sweep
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

	## The walk with each function body met in the body just walked walked,
	## in the order they were met, each with what the walk held where it was
	## written, and its own bodies walked at its end in turn.
	deferred_walked : KavaTyping.Sweep -> KavaTyping.Sweep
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
	function_walked : KavaTyping.Sweep, Ast.FunctionDefinition -> KavaTyping.Sweep
	function_walked = |walk, definition| {
		is_comparator = walk.placed.contains(definition.at)
		signature = match walk.placed.get(definition.at) {
			Ok(by_place) => by_place
			Err(KeyNotFound) => KavaTyping.signature_at(walk, definition.at)
		}
		name = if is_comparator {
			KavaTyping.comparator_name
		} else if definition.name == "" {
			"the function"
		} else {
			"`${definition.name}`"
		}
		# A typed class's method or constructor has its `this`; a function
		# inside it is a value again.
		owner = walk.in_class
		is_owner_typed = KavaTyping.is_typed_class(walk, owner)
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
			..KavaTyping.scope_entered(walk),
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
					KavaTyping.with_refusal($walk, { at: definition.at, why })
				}
				_ => $walk
			}
			$walk = KavaTyping.bound($walk, { variable, name: parameter_name, binding })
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
			Typed(scalar) if !KavaTyping.ends(definition.statements) => KavaTyping.with_refusal(
				$walk,
				{
					at: definition.at,
					why: Str.concat(
						"${name} can reach its end, which gives `undefined`, and its result is ",
						"${KavaTyping.name_of(scalar)}: end each way with a `return`",
					),
				},
			)
			_ => $walk
		}
		{
			..KavaTyping.scope_left($walk, outer.scopes),
			results: results,
			here: outer.here,
			in_class: owner,
			pending_declarations: outer.pending_declarations,
		}
	}

	## Whether a declared name is a class's table or constructor, as its
	## desugaring names them.
	is_class_part : Str -> Bool
	is_class_part = |name| name.starts_with("#methods ") or name.starts_with("#construct ")

	## Whether the program declares a typed class of the name.
	is_typed_class : KavaTyping.Sweep, Str -> Bool
	is_typed_class = |walk, class_name| match KavaClasses.class_named(
		walk.facts.classes,
		class_name,
	) {
		Ok(class) => class.typed
		Err(NotFound) => False
	}

	## A typed class's constructor's types: none for a class that writes
	## none, whose instance its parent's constructor makes.
	constructor_of : KavaTyping.Sweep, Str -> KavaTyping.FunctionTypes
	constructor_of = |walk, class_name| match KavaClasses.class_named(
		walk.facts.classes,
		class_name,
	) {
		Ok({ constructor: Written(at), .. }) => KavaTyping.signature_at(walk, at)
		Ok({ parent, .. }) if parent != "" => KavaTyping.constructor_of(walk, parent)
		_ => { name: "", parameters: [], result: Untyped }
	}

	## Whether no way reaches the end of the statements. A function declared
	## among them is hoisted to their start, not run where it is written, so
	## the last statement that runs decides: one declared after a final
	## `return` leaves the `return` last.
	ends : List(Ast.Statement) -> Bool
	ends = |codes| match codes.drop_if(KavaTyping.is_hoisted).last() {
		Ok(last) => KavaTyping.statement_ends(last)
		Err(ListWasEmpty) => False
	}

	## Whether a statement is a function's declaration, which JavaScript
	## hoists: it runs nothing where it is written.
	is_hoisted : Ast.Statement -> Bool
	is_hoisted = |code| match code {
		FunctionDeclaration(_, _) => True
		_ => False
	}

	statement_ends : Ast.Statement -> Bool
	statement_ends = |code| match code {
		Return(_) => True
		Throw(_, _) => True
		If(_, yes, no) => KavaTyping.statement_ends(yes) and KavaTyping.statement_ends(no)
		BlockStatement(inner) => KavaTyping.ends(inner.statements)
		Try(
			{ block: tried, handler: Caught(clause), .. },
		) => KavaTyping.ends(tried.statements) and KavaTyping.ends(clause.body.statements)
		# A `break` to its label leaves it, and the code after it runs.
		Labelled(label, body) => {
			KavaTyping.statement_ends(body) and !KavaTyping.breaks_to(body, label)
		}
		_ => False
	}

	## Whether a `break` inside the statement leaves the statement labelled
	## `label`, by its number. A function written inside is another
	## function's code, and no `break` leaves it.
	breaks_to : Ast.Statement, U64 -> Bool
	breaks_to = |code, label| {
		inside = |codes| codes.any(|each| KavaTyping.breaks_to(each, label))
		match code {
			Break(Named(named)) => named == label
			If(_, yes, no) => KavaTyping.breaks_to(yes, label) or KavaTyping.breaks_to(no, label)
			While(loop) => KavaTyping.breaks_to(loop.body, label)
			For(loop) => KavaTyping.breaks_to(loop.body, label)
			ForOf(loop) => KavaTyping.breaks_to(loop.body, label)
			BlockStatement(inner) => inside(inner.statements)
			Try({ block: tried, handler, finalizer }) => {
				caught = match handler {
					Caught(clause) => inside(clause.body.statements)
					Uncaught => False
				}
				finally_breaks = match finalizer {
					Finally(final_block) => inside(final_block.statements)
					NoFinally => False
				}
				inside(tried.statements) or caught or finally_breaks
			}
			Switch(switch) => switch.cases.any(|each| inside(each.statements))
			Labelled(_, body) => KavaTyping.breaks_to(body, label)
			_ => False
		}
	}

	check_return : KavaTyping.Sweep, Ast.Expression -> KavaTyping.Sweep
	check_return = |walk, value| match walk.results.last() {
		Ok({ role: Comparator, result: Typed(scalar), .. }) => {
			(after, known) = KavaTyping.free_type(walk, value)
			if KavaTyping.is_fit(known, scalar) or known == Literal {
				after
			} else {
				text = KavaTyping.text_of(value)
				orders = "a comparator answers a number, which `sort` orders by,"
				not_one = "${orders} and `${text}` isn't one"
				why = "${not_one}: write `(a, b) => a - b`, or `a < b ? -1 : 1`"
				KavaTyping.with_refusal(after, { at: KavaTyping.place_of(value, walk.here), why })
			}
		}
		Ok({ name, result: Typed(scalar), .. }) => {
			place = if name == "the function" {
				"the function's result"
			} else {
				"${name}'s result"
			}
			KavaTyping.held_to(walk, { code: value, place, scalar })
		}
		Ok({ name, result: Void, .. }) => match value {
			Undefined => walk
			_ => KavaTyping.with_refusal(
				walk,
				{
					at: KavaTyping.place_of(value, walk.here),
					why: Str.concat(
						"${name}'s result is `void`, so a `return` gives no value: ",
						"write `return;`, or give ${name} its result's type",
					),
				},
			)
		}
		Ok({ name, .. }) => {
			(after, known) = KavaTyping.free_type(walk, value)
			at = KavaTyping.place_of(value, walk.here)
			place = ResultOf(name)
			KavaTyping.kept_typed(
				after,
				{
					known,
					text: KavaTyping.text_of(value),
					place,
					at,
				},
			)
		}
		Err(ListWasEmpty) => KavaTyping.free_type(walk, value).0
	}

	# ---- expressions -----------------------------------------------------------

	## An expression's type where nothing gives a literal a type.
	## F25: an optional chain's tree with each `?.` step made its plain
	## step, at the same places, down the chain's object and callee.
	plain_of : Ast.Expression -> Ast.Expression
	plain_of = |code| match code {
		OptionalMember(object, key, at) => Member(KavaTyping.plain_of(object), key, at)
		OptionalIndex(object, key, at) => Index(KavaTyping.plain_of(object), key, at)
		OptionalCall(callee, arguments, at) => Call(KavaTyping.plain_of(callee), arguments, at)
		Member(object, key, at) => Member(KavaTyping.plain_of(object), key, at)
		Index(object, key, at) => Index(KavaTyping.plain_of(object), key, at)
		Call(callee, arguments, at) => Call(KavaTyping.plain_of(callee), arguments, at)
		_ => code
	}

	free_type : KavaTyping.Sweep, Ast.Expression -> (KavaTyping.Sweep, KavaTyping.Known)
	free_type = |walk, code| KavaTyping.expression(walk, { code, want: Free })

	unknown : Str, KavaTyping.Unknowing -> KavaTyping.Known
	unknown = |subject, why| Unknown({ subject, why })

	## An expression's type, `want` the type its place gives an integer
	## literal.
	expression : KavaTyping.Sweep,
	{ code : Ast.Expression, want : KavaTyping.Want } -> (
		KavaTyping.Sweep,
		KavaTyping.Known,
	)
	expression = |walk, { code, want }| match code {
		Number(value) => KavaTyping.literal(walk, { value, want })
		Text(_) => (walk, Plain(Text))
		Template(_, parts) => {
			here = walk.here
			var $walk = walk
			for part in parts {
				(after, known) = KavaTyping.free_type($walk, part)
				$walk = KavaTyping.operands_coerced(
					after,
					{
						site: Slot,
						operands: [(part, known)],
						at: KavaTyping.place_of(part, here),
					},
				)
			}
			($walk, Plain(Text))
		}
		Boolean(_) => (walk, Plain(Boolean))
		Null => (walk, KavaTyping.unknown("null", FitsNoType))
		Undefined => (walk, KavaTyping.unknown("undefined", FitsNoType))
		Name(name, slot, at) => KavaTyping.name_read(walk, { name, slot, at, want })
		ArrayLit(items, at) => KavaTyping.array_type(walk, { items, at, want })
		ObjectLit(parts) => KavaTyping.object_type(walk, { parts, want })
		Unary(operator, operand, at) => {
			(after, known) = KavaTyping.unary(walk, { operator, operand, at, want })
			(KavaTyping.with_expression(after, { site: { node: Unary, at }, known }), known)
		}
		Binary(operator, left, right, at) => KavaTyping.binary(
			walk,
			{
				operator,
				left,
				right,
				at,
				want,
				trap: Operator,
			},
		)
		Logical(logical, left, right) => {
			# Each side may be the value, so each is given the place's type, as
			# `?:`'s are: `const ys: boolean[] = xs || []`.
			(after_left, left_known) = KavaTyping.expression(walk, { code: left, want })
			(after_right, right_known) = KavaTyping.expression(after_left, { code: right, want })
			operator = match logical {
				And => "&&"
				Or => "||"
				Nullish => "??"
			}
			KavaTyping.either(
				after_right,
				{
					left,
					left_known,
					right,
					right_known,
					want,
					operator,
				},
			)
		}
		Conditional(test, yes, no) => {
			tested = KavaTyping.free_type(walk, test).0
			# Each side is given the place's type, so a fresh `[]` or record
			# there fits it, as it would standing alone (queens.kava's
			# `focus >= 0 ? e.before.slice(0, focus) : []`).
			(after_yes, yes_known) = KavaTyping.expression(tested, { code: yes, want })
			(after_no, no_known) = KavaTyping.expression(after_yes, { code: no, want })
			KavaTyping.either(
				after_no,
				{
					left: yes,
					left_known: yes_known,
					right: no,
					right_known: no_known,
					want,
					operator: "?:",
				},
			)
		}
		Assign(target, operator, value, at) => KavaTyping.assignment_type(
			walk,
			{ target, operator, source: value, at },
		)
		Update(target, step, fixity, at) => KavaTyping.update(walk, { target, step, fixity, at })
		Member(object, key, at) => {
			(after, known) = KavaTyping.member_read(walk, { code, object, key })
			(KavaTyping.with_expression(after, { site: { node: Member, at }, known }), known)
		}
		Index(object, key, at) => {
			(read_object, object_known) = KavaTyping.free_type(walk, object)
			after = match object_known {
				Declared(Items(item)) if !KavaTyping.is_read_by_index(item) => {
					array = KavaTyping.name_of(Items(item))
					shared = "an item read of a ${array} would share the item, which can change"
					fix = "loop with `for (const item of ...)`, where each item is lent in place"
					why = "`${KavaTyping.text_of(code)}`: ${shared}: ${fix}"
					KavaTyping.with_refusal(
						read_object,
						{ at: KavaTyping.place_of(object, walk.here), why },
					)
				}
				_ => read_object
			}
			(after_key, key_known) = KavaTyping.free_type(after, key)
			keyed = KavaTyping.operands_coerced(
				after_key,
				{
					site: Key,
					operands: [(key, key_known)],
					at,
				},
			)
			(item_walk, item_known) = KavaTyping.item_read(
				keyed,
				{ code, object_known, key, key_known, at },
			)
			(
				KavaTyping.with_expression(
					item_walk,
					{ site: { node: Index, at }, known: item_known },
				),
				item_known,
			)
		}
		Call(callee, arguments, at) => {
			(after, known) = KavaTyping.call_type(walk, { code, callee, arguments, at })
			(KavaTyping.with_expression(after, { site: { node: Call, at }, known }), known)
		}
		# F25: an optional chain is judged as its plain form, by the same
		# path, and answers its plain form's type: a typed value is never
		# `undefined` or `null`, so `?.` on one is `.` (adversary passes 2
		# and 3, P2-B1, P3-B1).
		OptionalMember(_, _, _) => KavaTyping.expression(
			walk,
			{ code: KavaTyping.plain_of(code), want },
		)
		OptionalIndex(_, _, _) => KavaTyping.expression(
			walk,
			{ code: KavaTyping.plain_of(code), want },
		)
		OptionalCall(_, _, _) => KavaTyping.expression(
			walk,
			{ code: KavaTyping.plain_of(code), want },
		)
		Chain(inner) => KavaTyping.expression(walk, { code: KavaTyping.plain_of(inner), want })
		# A class's maker makes the instance and hands its arguments to the
		# constructor, which the rules judge itself.
		Function(boxed) if boxed.unbox().form == MakesInstances => (
			walk,
			KavaTyping.unknown("", IsClass),
		)
		# A named function expression, made a call that declares its own
		# name and returns it (Parser's `function_expression`): a shape the
		# program never wrote, at the place of the function it holds, whose
		# every fault would be the shape's, so it is refused in the program's
		# own words.
		Function(boxed) if KavaTyping.self_name_of(boxed.unbox()).is_ok() => {
			definition = boxed.unbox()
			why_none = "KavaTyping.expression: the guard found the name"
			name = KavaTyping.self_name_of(definition) ?? crash why_none
			untyped = "the named function expression `${name}` isn't typed by kava yet"
			why = "${untyped}: declare `function ${name}(...)` by name and call it"
			refused = KavaTyping.with_refusal(walk, { at: definition.at, why })
			(refused, KavaTyping.unknown("", IsFunction))
		}
		Function(boxed) => {
			definition = boxed.unbox()
			signature = KavaTyping.signature_at(walk, definition.at)
			taken = if KavaTyping.has_typed_parameter(signature) and walk.in_class == "" {
				KavaTyping.with_refusal(
					walk,
					{
						at: definition.at,
						why: Str.concat(
							"a function with a typed parameter is called only by its name, ",
							"so it can't be taken as a value here: declare it by name and call it",
						),
					},
				)
			} else {
				walk
			}
			(KavaTyping.function(taken, definition), KavaTyping.unknown("", IsFunction))
		}
		Destructure(pattern, value, at) => {
			# F7: a typed value is taken apart as a declaration's is, so a
			# changeable part never reaches the pattern's untyped names; F8:
			# its defaults are held.
			(after, known) = KavaTyping.free_type(walk, value)
			named = match known {
				Declared(shape) => KavaTyping.take_apart(
					after,
					{ pattern, shape, at, head: Declaration },
				)
				_ => KavaTyping.pattern_unknown(after, { pattern, why: GivenByPattern })
			}
			(
				KavaTyping.pattern_defaults_held(named, pattern),
				KavaTyping.unknown("", Destructuring),
			)
		}
		New(
			Name(class_name, _, name_at),
			arguments,
			_,
		) if KavaTyping.is_typed_class(walk, class_name) => {
			signature = KavaTyping.constructor_of(walk, class_name)
			after = KavaTyping.direct_call(
				walk,
				{
					name: class_name,
					signature,
					arguments,
					at: name_at,
				},
			).0
			(after, Declared(Instance(class_name)))
		}
		New(
			Name(made, Global(_), _),
			[],
			_,
		) if ["Map", "Set"].contains(made) =>
			match want {
				Want(Keyed(key, value)) if made == "Map" => (walk, Declared(Keyed(key, value)))
				Want(Members(item)) if made == "Set" => (walk, Declared(Members(item)))
				_ => {
					unmade = if made == "Map" {
						MadeUntyped(Map)
					} else {
						MadeUntyped(Set)
					}
					(walk, KavaTyping.unknown(KavaTyping.text_of(code), unmade))
				}
			}
		# A Set made of an array, at a place typed `Set<T>`: a fresh Set of
		# the array's items when the array is a `T[]` (its items copied in).
		# Any other is an instance whose types aren't proved. The callee, the
		# builtin `Set`, is read for nothing.
		New(
			Name("Set", Global(_), _),
			[Single(source)],
			_,
		) =>
			match want {
				Want(Members(item)) => {
					(walked, known) = KavaTyping.expression(
						walk,
						{ code: source, want: Want(Items(item)) },
					)
					# The Set reads the source's items and keeps no array.
					after = KavaTyping.without_consumed_site(walked, source)
					if known == Declared(Items(item)) {
						(after, Declared(Members(item)))
					} else {
						(after, KavaTyping.unknown(KavaTyping.text_of(code), UnprovedInstance))
					}
				}
				_ => (
					KavaTyping.free_type(walk, source).0,
					KavaTyping.unknown(KavaTyping.text_of(code), UnprovedInstance),
				)
			}
		New(callee, arguments, _) => (
			KavaTyping.elements_walked(KavaTyping.free_type(walk, callee).0, arguments),
			KavaTyping.unknown(KavaTyping.text_of(code), UnprovedInstance),
		)
		Instance(_, methods) => (
			KavaTyping.free_type(walk, methods).0,
			KavaTyping.unknown("", IsInstance),
		)
		InstanceOf(value, _, _, _) => (KavaTyping.free_type(walk, value).0, Plain(Boolean))
	}

	## Whether an array's item may be read by index: a scalar, or a record
	## whose fields are all scalars, the line a record update draws
	## (LANGUAGE.md 2.6; queens.kava's turns and families motivated it). An
	## array, a Map, an instance or a record holding one would be shared.
	is_read_by_index : KavaTypes.Shape -> Bool
	is_read_by_index = |item| match item {
		Record(fields) => fields.all(|(_, field)| !KavaTyping.is_changeable(field))
		_ => !KavaTyping.is_changeable(item)
	}

	## An item read `xs[i]`: of a typed array of scalars at an integer index,
	## the item type, with a bounds trap (`Indexed`) where the read lands
	## outside the array, as an overflow traps (LANGUAGE.md, "Index reads";
	## the campfire port's 47 reads like `pts[3 * i + k]` motivated it).
	## Such a read is a copy, so ownership has nothing to say of it. Any
	## other is unknown, saying why.
	item_read : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		object_known : KavaTyping.Known,
		key : Ast.Expression,
		key_known : KavaTyping.Known,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	item_read = |walk, { code, object_known, key, key_known, at }| {
		text = KavaTyping.text_of(code)
		key_text = KavaTyping.text_of(key)
		key_type = match key_known {
			Declared(found) if KavaTyping.is_integer(found) => Integer
			Plain(found) if KavaTyping.is_integer(found) => Integer
			Literal => Integer
			Declared(found) => Typed(found)
			Plain(found) => Typed(found)
			_ => Untyped
		}
		match (object_known, key_type) {
			(Declared(Items(item)), Integer) if KavaTyping.is_read_by_index(item) => (
				KavaTyping.with_trap(walk, { at, kind: Indexed, scalar: item }),
				Declared(item),
			)
			(Declared(Items(_)), Typed(found)) => (
				walk,
				KavaTyping.unknown(text, IndexNotInteger(key_text, found)),
			)
			(Declared(Items(_)), _) => (walk, KavaTyping.unknown(text, IndexUnknown(key_text)))
			_ => {
				array = KavaTyping.text_of(KavaTyping.indexed_root(code))
				(walk, KavaTyping.unknown(text, ItemOfUntypedArray(array)))
			}
		}
	}

	## A property read: a string's or an array's `length`, a typed class's
	## or a record's field, `Math`'s constant, `process.argv` (a `string[]`:
	## node's, and js-x86's and js-to-wasm's, which the front end declares
	## no `process` for), or a property of no known type.
	member_read : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		object : Ast.Expression,
		key : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	member_read = |walk, { code, object, key }| {
		(after, known) = KavaTyping.free_type(walk, object)
		text = KavaTyping.text_of(code)
		match (known, key) {
			(Declared(Text), "length") => (after, Declared(Whole64))
			(Plain(Text), "length") => (after, Plain(Whole64))
			(Declared(Items(_)), "length") => (after, Declared(Whole64))
			(Plain(Items(_)), "length") => (after, Plain(Whole64))
			(Declared(Keyed(_, _)), "size") => (after, Declared(Whole64))
			(Declared(Members(_)), "size") => (after, Declared(Whole64))
			(Declared(Instance(class_name)), _) => KavaTyping.instance_member(
				after,
				{
					object,
					class_name,
					key,
					use: Read,
					text,
				},
			)
			(Declared(Record(fields)), _) =>
				match fields.find_first(|(field_name, _)| field_name == key) {
					Ok((_, field)) => (after, Declared(field))
					Err(NotFound) => {
						record = KavaTyping.name_of(Record(fields))
						object_text = KavaTyping.text_of(object)
						why = Str.concat(
							"`${object_text}` is ${record}, which has ",
							"no field `${key}`: add `${key}` to its type",
						)
						(
							KavaTyping.with_refusal(
								after,
								{ at: KavaTyping.place_of(object, walk.here), why },
							),
							KavaTyping.unknown(text, Refused),
						)
					}
				}
			_ =>
				match object {
					Name("Math", Global(_), _) => (after, Plain(Number))
					Name("process", Undeclared, _) if key == "argv" => (
						after,
						Declared(Items(Text)),
					)
					_ =>
						match known {
							# An array of integer literals alone: its own reason is its
							# property's, the literals agreeing on no type.
							Unknown({ why: IntegerLiteralsAlone, .. }) => {
								array = KavaTyping.text_of(object)
								(after, KavaTyping.unknown(array, IntegerLiteralsAlone))
							}
							_ => (after, KavaTyping.unknown(text, UntypedProperty))
						}
				}
		}
	}

	## An array written out, at its `[`. Under a typed place each item is
	## held to the place's item type, so a fresh literal fits whatever its
	## items fit, and the literal's type is kept at its `[` (an `ArrayLit`
	## site): a backend makes the array in that type's layout. Elsewhere the
	## new array is untyped, a typed value can't go in it, and no site is
	## kept, even for items that agree on a type (`agreed_item`): such an
	## array may reach untyped code, so it keeps the untyped layout.
	array_type : KavaTyping.Sweep,
	{
		items : List(Ast.Element),
		at : Ast.Where,
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	array_type = |walk, { items, at, want }| match want {
		Want(Items(item)) => {
			place = "this ${KavaTyping.name_of(Items(item))}'s item"
			var $walk = walk
			for element in items {
				$walk = match element {
					Single(value) => KavaTyping.held_to($walk, { code: value, place, scalar: item })
					Spread(value, _) => KavaTyping.without_consumed_site(
						KavaTyping.held_to(
							$walk,
							{
								code: value,
								place: "this spread",
								scalar: Items(item),
							},
						),
						value,
					)
				}
			}
			known = Declared(Items(item))
			(KavaTyping.with_expression($walk, { site: { node: ArrayLit, at }, known }), known)
		}
		_ => {
			{ walk: reached, given } = KavaTyping.untyped_read(
				walk,
				{ values: items, place: ArrayLiteral },
			)
			match KavaTyping.agreed_item(items, given) {
				Agreed(item) => (reached, Plain(Items(item)))
				LiteralsAlone => (reached, KavaTyping.unknown("", IntegerLiteralsAlone))
				Disagreed => (reached, KavaTyping.unknown("", UntypedArrayLiteral))
			}
		}
	}

	## The scalar type the items of an array written out with no typed place
	## agree on, `given` what the walk found each to be: every item a single
	## value of that one type, an integer literal among them fitting it.
	## Integer literals alone agree on none (`LiteralsAlone`), since they take
	## their type from where they go; a spread, an item of another type and an array or a
	## record disagree. Such an array is inferred (`Plain`): it fits no typed
	## place and may reach untyped code, so only its length and, written in
	## a loop's head, its items are known (`iterated_item`).
	agreed_item : List(Ast.Element),
	List(KavaTyping.Known) -> [
		Agreed(KavaTypes.Shape),
		LiteralsAlone,
		Disagreed,
	]
	agreed_item = |items, given| {
		var $agreed = Err(NoneYet)
		var $literals = []
		for (element, known) in items.map2(given, |element, known| (element, known)) {
			scalar = match known {
				Declared(shape) if !KavaTyping.is_changeable(shape) => Ok(shape)
				Plain(shape) if !KavaTyping.is_changeable(shape) => Ok(shape)
				_ => Err(NoScalar)
			}
			match (element, scalar) {
				(Single(Number(value)), _) if known == Literal => {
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
			Ok(item) if $literals.all(|value| KavaTyping.is_literal_of(value, item)) => Agreed(item)
			Err(NoneYet) if !$literals.is_empty() => LiteralsAlone
			_ => Disagreed
		}
	}

	## Whether a number literal is a safe integer, which an integer type
	## may hold; one with a fraction or past 2^53 is a `number`.
	is_whole_literal : F64 -> Bool
	is_whole_literal = |value| {
		is_safe = value <= 9007199254740991.0 and value >= -9007199254740991.0
		value.div_trunc_by(1.0) == value and is_safe
	}

	## Whether a literal's value is -0, the one 0 whose reciprocal is
	## negative.
	is_negative_zero : F64 -> Bool
	is_negative_zero = |value| value == 0.0 and 1.0 / value < 0.0

	## -0 is told from 0, which compares equal to it.
	expect KavaTyping.is_negative_zero(-0.0) and !KavaTyping.is_negative_zero(0.0)

	## Whether a whole literal's value is one of a number type's: any for
	## `number` and `i64` (a whole literal is a safe integer), `i32`'s range
	## for `i32`, and none for any other type.
	is_literal_of : F64, KavaTypes.Shape -> Bool
	is_literal_of = |value, shape| match shape {
		Number => True
		Whole64 => True
		Whole32 => value >= -2147483648.0 and value <= 2147483647.0
		_ => False
	}

	## An object written out. Under a record type it has exactly the record's
	## fields, each held to its type; elsewhere the new object is untyped, and
	## a typed value can't go in it.
	object_type : KavaTyping.Sweep,
	{
		parts : List(Ast.ObjectPart),
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	object_type = |walk, { parts, want }| match want {
		Want(Record(fields)) => {
			record = KavaTyping.name_of(Record(fields))
			here = walk.here
			var $walk = walk
			var $written = []
			var $index = 0
			for part in parts {
				is_first = $index == 0
				$index = $index + 1
				$walk = match part {
					Field(property) =>
						match fields.find_first(|(field_name, _)| field_name == property.key) {
							Ok((_, field)) => {
								$written = $written.append(property.key)
								place = "`${record}`'s field `${property.key}`"
								KavaTyping.held_to(
									$walk,
									{ code: property.value, place, scalar: field },
								)
							}
							Err(NotFound) => {
								key = property.key
								why = Str.concat(
									"this object has a field `${key}`, which ",
									"`${record}` lacks: drop it, or add it to the type",
								)
								at = KavaTyping.place_of(property.value, $walk.here)
								KavaTyping.with_refusal(
									KavaTyping.free_type($walk, property.value).0,
									{ at, why },
								)
							}
						}
					Spread(value, spread_at) if is_first => {
						(spread, updated) = KavaTyping.record_updated(
							$walk,
							{ spread: value, fields, at: spread_at },
						)
						$written = List.concat($written, updated)
						spread
					}
					Spread(value, spread_at) => {
						why = Str.concat(
							"a record update spreads one record first, then its new fields: ",
							"write `{ ...a, f: v }`",
						)
						KavaTyping.with_refusal(
							KavaTyping.free_type($walk, value).0,
							{ at: spread_at, why },
						)
					}
				}
			}
			for (field_name, _) in fields {
				if !$written.contains(field_name) {
					why = Str.concat(
						"this object lacks the field `${field_name}` ",
						"of `${record}`: write `${field_name}: ...`",
					)
					$walk = KavaTyping.with_refusal($walk, { at: here, why })
				}
			}
			($walk, Declared(Record(fields)))
		}
		_ => {
			# The place is read before the walk is handed on (QUADRATIC.md,
			# entry 16).
			here = walk.here
			var $walk = walk
			for part in parts {
				value = match part {
					Field(property) => property.value
					Spread(spread, _) => spread
				}
				(after, known) = KavaTyping.free_type($walk, value)
				at = KavaTyping.place_of(value, here)
				place = ObjectLiteral
				$walk = KavaTyping.kept_typed(
					after,
					{
						known,
						text: KavaTyping.text_of(value),
						place,
						at,
					},
				)
			}
			($walk, KavaTyping.unknown("", UntypedObjectLiteral))
		}
	}

	## A record update's spread, `{ ...a, f: v }` (LANGUAGE.md, "Record
	## update"): `a` is exactly the record type the place wants, so the new
	## record has every field, and the fields after it each hold their type.
	## A field that can change (an array, a record, an instance) would be
	## shared between the two records, so such a record is refused. Gives
	## the fields the spread wrote. Motivated by the bank port's ids idiom,
	## which wrote every field again to change one (kava/tests/bank/ids.kava).
	record_updated : KavaTyping.Sweep,
	{
		spread : Ast.Expression,
		fields : List((Str, KavaTypes.Shape)),
		at : Ast.Where,
	} -> (KavaTyping.Sweep, List(Str))
	record_updated = |walk, { spread, fields, at }| {
		(after, known) = KavaTyping.free_type(walk, spread)
		record = Record(fields)
		named = KavaTyping.name_of(record)
		text = KavaTyping.text_of(spread)
		names = fields.map(|(field_name, _)| field_name)
		changeable = fields.find_first(|(_, field)| KavaTyping.is_changeable(field))
		match (known, changeable) {
			(Declared(found), Err(NotFound)) if found == record => (after, names)
			(Declared(found), Ok((shared, _))) if found == record => {
				why = Str.join_with(
					[
						"a record update of `${text}` would share its field `${shared}`,",
						"which can change, between the two records:",
						"build the new record's fields out",
					],
					" ",
				)
				(KavaTyping.with_refusal(after, { at, why }), names)
			}
			(Declared(found), _) => {
				other = KavaTyping.name_of(found)
				why = Str.join_with(
					[
						"a record update spreads a record of the type it makes:",
						"`${text}` is ${other}, not ${named}:",
						"spread a ${named}, or write each field out",
					],
					" ",
				)
				(KavaTyping.with_refusal(after, { at, why }), names)
			}
			(_, _) => {
				place = "the record it updates"
				fitting = {
					text,
					is_division: KavaTyping.is_quotient(spread),
					place,
					scalar: record,
				}
				said = match KavaTyping.fit_why(known, fitting) {
					Ok({}) => "`${text}` isn't a ${named}"
					Err(why) => why
				}
				why = "a record update spreads a record of the type it makes: ${said}"
				(KavaTyping.with_refusal(after, { at, why }), names)
			}
		}
	}

	elements_walked : KavaTyping.Sweep, List(Ast.Element) -> KavaTyping.Sweep
	elements_walked = |walk, items| {
		var $walk = walk
		for item in items {
			$walk = match item {
				Single(value) => KavaTyping.free_type($walk, value).0
				Spread(value, _) => KavaTyping.free_type($walk, value).0
			}
		}
		$walk
	}

	## An integer literal, or a number's.
	literal : KavaTyping.Sweep,
	{
		value : F64,
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	literal = |walk, { value, want }| {
		if !KavaTyping.is_whole_literal(value) {
			(walk, Plain(Number))
		} else {
			is_minus_zero = KavaTyping.is_negative_zero(value)
			match want {
				# `-0` where an integer is wanted: an integer holds no -0
				# (LANGUAGE.md, "No -0"), and a program that wrote one meant
				# something JavaScript keeps, so it is said, not rewritten.
				Want(scalar) if is_minus_zero and KavaTyping.is_integer(scalar) => {
					named = KavaTyping.name_of(scalar)
					why = "an ${named} has no -0: write `0`"
					(KavaTyping.with_refusal(walk, { at: walk.here, why }), Declared(scalar))
				}
				Want(Number) => (walk, Declared(Number))
				Want(Whole32) =>
					if KavaTyping.is_literal_of(value, Whole32) {
						(walk, Declared(Whole32))
					} else {
						range = "from -2147483648 to 2147483647"
						why = Str.concat(
							"`${KavaTyping.number_text(value)}` is ",
							"out of i32's range, ${range}: type it `i64`",
						)
						(KavaTyping.with_refusal(walk, { at: walk.here, why }), Declared(Whole32))
					}
				Want(Whole64) => (walk, Declared(Whole64))
				_ => (walk, Literal)
			}
		}
	}

	name_read : KavaTyping.Sweep,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	name_read = |walk, { name, slot, at, want }| match KavaTyping.variable_of(walk, slot) {
		Err(Unplaced) =>
			match slot {
				# `Infinity` and `NaN` are numbers, as a literal with a fraction is.
				Global(_) if name == "Infinity" or name == "NaN" => (walk, Plain(Number))
				Global(_) => (walk, KavaTyping.unknown(name, Builtin))
				_ => (walk, KavaTyping.unknown(name, DeclaredNowhere))
			}
		Ok(variable) => {
			match walk.pending_declarations.get(variable) {
				Ok(declared_at) => {
					why = Str.concat(
						"`${name}` is declared at line ${declared_at.line.to_str()}; ",
						"JavaScript throws if it's read before then: move the declaration up",
					)
					refused = KavaTyping.with_refusal(walk, { at, why })
					(refused, KavaTyping.unknown(name, ReadEarly))
				}
				_ =>
					match KavaTyping.binding_of(walk, variable) {
						Typed(scalar) => (walk, Declared(scalar))
						Parameter => (walk, KavaTyping.unknown(name, UntypedParameter))
						Callable(signature) =>
							if KavaTyping.has_typed_parameter(signature) {
								by_name = "so it is called only by its name"
								as_value = "it can't be taken as a value"
								why = Str.concat(
									"`${name}` has a typed parameter, ",
									"${by_name}: ${as_value}: call `${name}(...)`",
								)
								(
									KavaTyping.with_refusal(walk, { at: at, why }),
									KavaTyping.unknown(name, IsFunction),
								)
							} else {
								(walk, KavaTyping.unknown(name, IsFunction))
							}
						Local(Literal) => KavaTyping.literal_local(walk, { name, variable, want })
						Local(Unassigned) => (walk, KavaTyping.unknown(name, DeclaredNoValue))
						Local(Unknown({ subject, why })) =>
							if subject == "" {
								(walk, KavaTyping.unknown(name, why))
							} else {
								(walk, Unknown({ subject, why }))
							}
						Local(known) => (walk, known)
					}
			}
		}
	}

	## A local that starts as an integer literal: no type, except in the
	## value written to it (`literal_written`), where it is the literal it
	## holds, which takes the type its use wants.
	literal_local : KavaTyping.Sweep,
	{
		name : Str,
		variable : KavaTyping.Variable,
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	literal_local = |walk, { name, variable, want }| match (walk.literal_target, want) {
		(Target(target), Want(scalar)) if target == variable and KavaTyping.is_numeric(scalar) => {
			(walk, Declared(scalar))
		}
		(Target(target), _) if target == variable => (walk, Literal)
		_ => (walk, KavaTyping.unknown(name, StartsAsLiteral))
	}

	## The type two values agree on, of `&&`, `||`, `??` or `?:` (`operator`).
	## A typed array, record, instance, Map or Set on a side is refused when
	## the two agree on no type of its own (`joined_kept`).
	either : KavaTyping.Sweep,
	{
		left : Ast.Expression,
		left_known : KavaTyping.Known,
		right : Ast.Expression,
		right_known : KavaTyping.Known,
		want : KavaTyping.Want,
		operator : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	either = |
		walk,
		{
			left,
			left_known,
			right,
			right_known,
			want,
			operator,
		},
	| match (left_known, right_known) {
		(Literal, Literal) =>
			match want {
				Want(scalar) if KavaTyping.is_numeric(scalar) => {
					after = KavaTyping.expression(
						KavaTyping.expression(walk, { code: left, want: want }).0,
						{ code: right, want },
					).0
					(after, Declared(scalar))
				}
				_ => (walk, Literal)
			}
		(Literal, Declared(scalar)) if KavaTyping.is_numeric(scalar) => (
			KavaTyping.expression(walk, { code: left, want: Want(scalar) }).0,
			right_known,
		)
		(Declared(scalar), Literal) if KavaTyping.is_numeric(scalar) => (
			KavaTyping.expression(walk, { code: right, want: Want(scalar) }).0,
			left_known,
		)
		_ => {
			joined = KavaTyping.join(left_known, right_known)
			kept_left = KavaTyping.joined_kept(
				walk,
				{
					side: left,
					known: left_known,
					other: right,
					other_known: right_known,
					joined,
					operator,
				},
			)
			kept = KavaTyping.joined_kept(
				kept_left,
				{
					side: right,
					known: right_known,
					other: left,
					other_known: left_known,
					joined,
					operator,
				},
			)
			match joined {
				# An unknown side names itself and why, so the fix is its own.
				Unknown(_) =>
					match (left_known, right_known) {
						(Unknown(side), _) => (kept, KavaTyping.side_unknown(left, side))
						(_, Unknown(side)) => (kept, KavaTyping.side_unknown(right, side))
						_ => (kept, KavaTyping.unknown("", SidesDiffer))
					}
				Literal => (kept, Literal)
				agreed => (kept, agreed)
			}
		}
	}

	## A side of `&&`, `||`, `??` or `?:` that is a typed array, record,
	## instance, Map or Set, held where the two sides agree on no type of
	## its own: the value the operator gives would have no type, and code
	## the rules don't hold could change it through that value.
	joined_kept : KavaTyping.Sweep,
	{
		side : Ast.Expression,
		known : KavaTyping.Known,
		other : Ast.Expression,
		other_known : KavaTyping.Known,
		joined : KavaTyping.Known,
		operator : Str,
	} -> KavaTyping.Sweep
	joined_kept = |
		walk,
		{
			side,
			known,
			other,
			other_known,
			joined,
			operator,
		},
	| match (known, joined) {
		(Declared(shape), Declared(agreed)) if agreed == shape => walk
		_ => {
			fix = match (other, other_known) {
				(_, Declared(theirs)) => OtherType(KavaTyping.name_of(theirs))
				(
					_,
					Plain(theirs),
				) if !KavaTyping.is_changeable(theirs) => OtherType(KavaTyping.name_of(theirs))
				(Name(name, slot, _), _) =>
					match KavaTyping.variable_of(walk, slot) {
						Ok(variable) if KavaTyping.binding_of(
							walk,
							variable,
						) == Parameter => TypeTheParameter(name)
						_ => TypeTheName(name)
					}
				(ArrayLit(_, _), _) | (ObjectLit(_), _) | (_, Literal) => TypeThePlace
				_ => TypeTheSource
			}
			KavaTyping.kept_typed(
				walk,
				{
					known,
					text: KavaTyping.text_of(side),
					place: JoinedWith({ other: KavaTyping.text_of(other), operator, fix }),
					at: KavaTyping.place_of(side, walk.here),
				},
			)
		}
	}

	## A side of `&&`, `||`, `??` or `?:` that is unknown, named by its text
	## when its reason names none.
	side_unknown : Ast.Expression, { subject : Str, why : KavaTyping.Unknowing } -> KavaTyping.Known
	side_unknown = |code, { subject, why }|
		if subject == "" {
			KavaTyping.unknown(KavaTyping.text_of(code), why)
		} else {
			KavaTyping.unknown(subject, why)
		}

	# The type an operand's value is, when it is one: whether it was declared.
	shape_of : KavaTyping.Known -> [Shaped(KavaTypes.Shape, Bool), Literally, Shapeless]
	shape_of = |known| match known {
		Declared(scalar) => Shaped(scalar, True)
		Plain(scalar) => Shaped(scalar, False)
		Literal => Literally
		_ => Shapeless
	}

	## The walk with a refusal when typed code converts a value its type
	## doesn't allow (KavaCoercions.roc, the allow-list): each operand its
	## code and what the walk proved of it. Untyped code is held to nothing.
	operands_coerced : KavaTyping.Sweep,
	{
		site : KavaCoercions.Conversion,
		operands : List((Ast.Expression, KavaTyping.Known)),
		at : Ast.Where,
	} -> KavaTyping.Sweep
	operands_coerced = |walk, { site, operands, at }|
		if !KavaTyping.is_held_code(walk) {
			walk
		} else {
			seen = operands.map(
				|(code, known)| {
					evidence: KavaTyping.coerced_value(known),
					text: || KavaTyping.text_of(code),
				},
			)
			match KavaCoercions.check_operands(site, seen) {
				Ok({}) => walk
				Err(why) => KavaTyping.with_coercion_refusal(walk, { at, why })
			}
		}

	## The walk with a refusal when typed code converts an array's items
	## their type doesn't allow: `join`, and `sort` with no comparator.
	item_coerced : KavaTyping.Sweep,
	{
		site : KavaCoercions.Conversion,
		item : KavaTypes.Shape,
		text : Str,
		at : Ast.Where,
	} -> KavaTyping.Sweep
	item_coerced = |walk, { site, item, text, at }|
		if !KavaTyping.is_held_code(walk) {
			walk
		} else {
			operand = { evidence: Shaped(item), text: || text }
			match KavaCoercions.check_operands(site, [operand]) {
				Ok({}) => walk
				Err(why) => KavaTyping.with_coercion_refusal(walk, { at, why })
			}
		}

	comparator_name : Str
	comparator_name = "the comparator"

	## The walk with a sort's comparator typed by its place: its two
	## parameters the array's items, its answer a number (an integer
	## array's own integer type), since JavaScript converts the answer to one.
	comparator_placed : KavaTyping.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		item : KavaTypes.Shape,
	} -> KavaTyping.Sweep
	comparator_placed = |walk, { method, arguments, item }| match (method, arguments) {
		("sort", [Single(Function(boxed))]) => {
			definition = boxed.unbox()
			parameters = definition.parameters.map(
				|name| {
					name,
					scalar: Typed(item),
					rest: False,
				},
			)
			result = if KavaTyping.is_numeric(item) {
				Typed(item)
			} else {
				Typed(Number)
			}
			typed = { name: "", parameters, result }
			{ ..walk, placed: walk.placed.insert(definition.at, typed) }
		}
		_ => walk
	}

	## Whether the coercion check holds the code walked: a typed function's
	## body and every function written inside one, so a closure inherits
	## its function's types, or the top level of a typed program.
	is_held_code : KavaTyping.Sweep -> Bool
	is_held_code = |walk| {
		is_typed = |entry| entry.result != Untyped
		if walk.results.is_empty() {
			KavaTyping.is_typed_code(walk)
		} else {
			walk.results.any(is_typed)
		}
	}

	## The walk over a built-in's arguments, from the `skip`th, each held to
	## its parameter in the built-in's signature (KavaCoercions.signature);
	## typed code may call no built-in the table doesn't name.
	builtin_called : KavaTyping.Sweep,
	{
		builtin : KavaCoercions.BuiltinCall,
		arguments : List(Ast.Element),
		at : Ast.Where,
		skip : U64,
	} -> KavaTyping.Sweep
	builtin_called = |walk, call| KavaTyping.builtin_read(walk, call).walk

	## `builtin_called`'s walk, and what it found each argument from the
	## `skip`th to be: a spread's values have no one proved type.
	builtin_read : KavaTyping.Sweep,
	{
		builtin : KavaCoercions.BuiltinCall,
		arguments : List(Ast.Element),
		at : Ast.Where,
		skip : U64,
	} -> { walk : KavaTyping.Sweep, given : List(KavaTyping.Known) }
	builtin_read = |walk, { builtin, arguments, at, skip }| {
		held = if !KavaTyping.is_held_code(walk) {
			Unheld
		} else {
			match KavaCoercions.parameters(builtin, arguments.len()) {
				Ok(parameters) => Listed(parameters)
				Err(why) => Unlisted(why)
			}
		}
		var $walk = walk
		var $given = []
		var $index = skip
		for argument in arguments.drop_first(skip) {
			(value, place) = match argument {
				Single(code) => (code, KavaTyping.place_of(code, at))
				Spread(code, spread_at) => (code, spread_at)
			}
			(after, known) = KavaTyping.free_type($walk, value)
			seen = match argument {
				Single(_) => known
				Spread(_, _) => KavaTyping.unknown("", Spread)
			}
			$walk = match held {
				Listed(parameters) => KavaTyping.operands_coerced(
					after,
					{
						site: Argument(parameters.get($index) ?? Passed),
						operands: [(value, seen)],
						at: place,
					},
				)
				_ => after
			}
			$given = $given.append(seen)
			$index = $index + 1
		}
		read = match held {
			Unlisted(why) => KavaTyping.with_coercion_refusal($walk, { at, why })
			_ => $walk
		}
		{ walk: read, given: $given }
	}

	coerced_value : KavaTyping.Known -> KavaCoercions.Evidence
	coerced_value = |known| match known {
		Declared(shape) => Shaped(shape)
		Plain(shape) => Shaped(shape)
		Literal => Literal
		_ => Unproved
	}

	verb_of : Ast.BinaryOperator -> Str
	verb_of = |operator| match operator {
		Add => "adds"
		Subtract => "subtracts"
		Multiply => "multiplies"
		Divide => "divides"
		Remainder => "takes the remainder of"
		Power => "raises"
		StrictEqual => "compares"
		StrictNotEqual => "compares"
		Less => "compares"
		LessOrEqual => "compares"
		Greater => "compares"
		GreaterOrEqual => "compares"
		_ => "combines"
	}

	is_comparison : Ast.BinaryOperator -> Bool
	is_comparison = |operator| [
		StrictEqual,
		StrictNotEqual,
		Less,
		LessOrEqual,
		Greater,
		GreaterOrEqual,
	].contains(operator)

	is_bitwise : Ast.BinaryOperator -> Bool
	is_bitwise = |operator| [
		BitAnd,
		BitOr,
		BitExclusiveOr,
		ShiftLeft,
		ShiftRight,
		ShiftRightUnsigned,
	].contains(operator)

	## How a binary operation's trap is written: at its operator, or as the
	## compound assignment or the step it stands for.
	TrapAs : [
		Operator,
		AsCompound(Str, Ast.Where),
		AsStep(Ast.Step, Ast.Fixity, Ast.Where),
		NoTrap,
	]

	## A binary operation's type, kept by its bytecode's place: an
	## operator's and a compound assignment's at its `Binary`, a step's at
	## its update. (`divTrunc`'s operands, judged as a subtraction, are the
	## conversion's call.)
	binary : KavaTyping.Sweep,
	{
		operator : Ast.BinaryOperator,
		left : Ast.Expression,
		right : Ast.Expression,
		at : Ast.Where,
		want : KavaTyping.Want,
		trap : KavaTyping.TrapAs,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	binary = |walk, given| {
		(after, known) = KavaTyping.operation(walk, given)
		kept = match given.trap {
			Operator => KavaTyping.with_expression(
				after,
				{ site: { node: Binary, at: given.at }, known },
			)
			AsCompound(_, _) => KavaTyping.with_expression(
				after,
				{ site: { node: Binary, at: given.at }, known },
			)
			AsStep(_, _, _) => KavaTyping.with_expression(
				after,
				{ site: { node: Step, at: given.at }, known },
			)
			NoTrap => after
		}
		(kept, known)
	}

	operation : KavaTyping.Sweep,
	{
		operator : Ast.BinaryOperator,
		left : Ast.Expression,
		right : Ast.Expression,
		at : Ast.Where,
		want : KavaTyping.Want,
		trap : KavaTyping.TrapAs,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	operation = |
		walk,
		{
			operator,
			left,
			right,
			at,
			want,
			trap,
		},
	| {
		(after_left, left_known) = KavaTyping.free_type({ ..walk, here: at }, left)
		(after_operands, right_known) = KavaTyping.free_type(after_left, right)
		spelled = KavaTyping.operator_spelling(operator)
		# The operation's text and place, made only for a refusal's words: a
		# chain of operators would otherwise write its whole left side's text
		# again at each operator.
		text = || "${KavaTyping.text_of(left)} ${spelled} ${KavaTyping.text_of(right)}"
		compares = KavaTyping.is_comparison(operator)
		place = || KavaTyping.place_of(left, at)
		is_text = |known| match known {
			Declared(Text) => True
			Plain(Text) => True
			_ => False
		}
		is_concatenated = operator == Add and (is_text(left_known) or is_text(right_known))
		# The conversion JavaScript makes by itself here, held to its
		# allow-list (KavaCoercions.roc).
		coercion = if [Less, LessOrEqual, Greater, GreaterOrEqual].contains(operator) {
			Ok(Compared)
		} else if is_concatenated {
			Ok(Concatenated)
		} else if [Add, Subtract, Multiply, Divide, Remainder, Power].contains(operator) {
			Ok(Arithmetic)
		} else {
			Err(NoCoercion)
		}
		after_right = match coercion {
			Ok(site) => KavaTyping.operands_coerced(
				after_operands,
				{
					site,
					operands: [(left, left_known), (right, right_known)],
					at,
				},
			)
			Err(NoCoercion) => after_operands
		}
		if is_concatenated {
			is_declared_text = match (left_known, right_known) {
				(Declared(_), _) => True
				(_, Declared(_)) => True
				_ => False
			}
			return if is_declared_text {
				(after_right, Declared(Text))
			} else {
				(after_right, Plain(Text))
			}
		}
		# The operands' one type, each literal side given it.
		operands = match (KavaTyping.shape_of(left_known), KavaTyping.shape_of(right_known)) {
			(Shaped(one, one_declared), Shaped(other, other_declared)) =>
				match KavaTyping.meeting_type(one, other) {
					Ok(met) => Settled(met, one_declared or other_declared, after_right)
					Err(Apart) if one == other => Settled(
						one,
						one_declared or other_declared,
						after_right,
					)
					Err(Apart) if one_declared or other_declared => Mixed(one, other)
					Err(Apart) => Loose
				}
			(Shaped(one, declared), Literally) =>
				if KavaTyping.is_numeric(one) {
					Settled(
						one,
						declared,
						KavaTyping.expression(after_right, { code: right, want: Want(one) }).0,
					)
				} else if declared {
					Mixed(one, Number)
				} else {
					Loose
				}
			(Literally, Shaped(other, declared)) =>
				if KavaTyping.is_numeric(other) {
					Settled(
						other,
						declared,
						KavaTyping.expression(after_right, { code: left, want: Want(other) }).0,
					)
				} else if declared {
					Mixed(Number, other)
				} else {
					Loose
				}
			(Literally, Literally) =>
				match want {
					Want(scalar) if KavaTyping.is_numeric(scalar) and !compares => {
						relit = KavaTyping.expression(
							KavaTyping.expression(after_right, { code: left, want: want }).0,
							{ code: right, want },
						).0
						Settled(scalar, True, relit)
					}
					_ => Literals
				}
			_ => Loose
		}
		match operands {
			Literals =>
				if KavaTyping.is_comparison(operator) {
					(after_right, Plain(Boolean))
				} else if operator == Divide or operator == Power {
					(after_right, Plain(Number))
				} else {
					(after_right, Literal)
				}
			Loose =>
				if KavaTyping.is_comparison(operator) {
					(after_right, Plain(Boolean))
				} else {
					match (left_known, right_known) {
						(Unknown(_), _) => (after_right, left_known)
						(_, Unknown(_)) => (after_right, right_known)
						_ => (after_right, KavaTyping.unknown(text(), LooseArithmetic))
					}
				}
			Mixed(one, other) => {
				narrow = if one == Whole32 or (one == Whole64 and other == Number) {
					left
				} else {
					right
				}
				convert = if one == Number or other == Number {
					"toNumber"
				} else {
					"toI64"
				}
				verb = KavaTyping.verb_of(operator)
				types = "${KavaTyping.name_of(one)} and ${KavaTyping.name_of(other)}"
				fix = "`${convert}(${KavaTyping.text_of(narrow)})`"
				pair = [one, other]
				is_rounded = pair.contains(Whole64) and pair.contains(Number)
				reason = if is_rounded {
					", and an i64 can exceed 2^53, where a number may round it"
				} else {
					""
				}
				why = "`${text()}` ${verb} ${types}${reason}: convert one (${fix})"
				(
					KavaTyping.with_refusal(after_right, { at: place(), why }),
					KavaTyping.unknown(text(), MixesTypes),
				)
			}
			Settled(scalar, loosely_declared, given) => {
				declared = loosely_declared or want == Want(scalar)
				made = |result| if declared {
					Declared(result)
				} else {
					Plain(result)
				}
				named = KavaTyping.name_of(scalar)
				if KavaTyping.is_comparison(operator) {
					(given, made(Boolean))
				} else if KavaTyping.is_bitwise(operator) {
					if scalar == Whole32 {
						if operator == ShiftRightUnsigned {
							(given, made(Whole64))
						} else {
							(given, made(Whole32))
						}
					} else if declared and KavaTyping.is_numeric(scalar) {
						cut = "JavaScript would cut their bits to 32: convert them, `toI32(...)`"
						why = "`${text()}` takes i32s, and its operands are ${named}: ${cut}"
						(
							KavaTyping.with_refusal(given, { at: place(), why }),
							KavaTyping.unknown(text(), Refused),
						)
					} else {
						(given, KavaTyping.unknown(text(), OwnBitwise))
					}
				} else if !KavaTyping.is_numeric(scalar) {
					if declared {
						verb = KavaTyping.verb_of(operator)
						why = "`${text()}` ${verb} ${named}s, which aren't numbers"
						(
							KavaTyping.with_refusal(given, { at: place(), why }),
							KavaTyping.unknown(text(), Refused),
						)
					} else {
						(given, KavaTyping.unknown(text(), OwnArithmetic))
					}
				} else if scalar == Whole32 and (operator == Divide or operator == Power) {
					# Every i32 is a number exactly, so `/` and `**` on two are
					# JavaScript's number arithmetic (the wasm ports' and the
					# campfire's averages and squares).
					(given, made(Number))
				} else if KavaTyping.is_integer(scalar) and declared and operator == Divide {
					divided = "divTrunc(${KavaTyping.text_of(left)}, ${KavaTyping.text_of(right)})"
					fraction = "its answer is a fraction"
					fixes = "write `${divided}`, or convert both (`toNumber`)"
					why = "`${text()}` divides ${named}s, and ${fraction}: ${fixes}"
					(KavaTyping.with_refusal(given, { at: place(), why }), Declared(Number))
				} else if KavaTyping.is_integer(scalar) and declared and operator == Power {
					unbuilt = "an integer's `**` isn't built yet"
					why = Str.concat(
						"`${text()}` raises an ${named}, and ",
						"${unbuilt}: convert both, `toNumber(...)`",
					)
					(KavaTyping.with_refusal(given, { at: place(), why }), Declared(scalar))
				} else if KavaTyping.is_integer(scalar) and !declared {
					# JavaScript's own arithmetic on a builtin's answer: no type.
					(given, KavaTyping.unknown(text(), BuiltinArithmetic))
				} else if KavaTyping.is_integer(scalar) {
					kind = if operator == Remainder {
						Remainder
					} else {
						Overflow
					}
					trapped = match trap {
						Operator => KavaTyping.with_trap(given, { at, kind, scalar })
						AsCompound(operator_text, assigned_at) => KavaTyping.with_trap(
							given,
							{
								at: assigned_at,
								kind: Compound(operator_text),
								scalar,
							},
						)
						AsStep(step, fixity, stepped_at) => KavaTyping.with_trap(
							given,
							{
								at: stepped_at,
								kind: Stepped(step, fixity),
								scalar,
							},
						)
						NoTrap => given
					}
					(trapped, Declared(scalar))
				} else {
					(given, made(scalar))
				}
			}
		}
	}

	unary : KavaTyping.Sweep,
	{
		operator : Ast.UnaryOperator,
		operand : Ast.Expression,
		at : Ast.Where,
		want : KavaTyping.Want,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	unary = |walk, { operator, operand: value, at, want }| {
		here = { ..walk, here: at }
		match (operator, value) {
			(Negate, Number(number)) => KavaTyping.literal(here, { value: -number, want })
			(Negate, _) => {
				(after_signed, known) = KavaTyping.expression(here, { code: value, want: want })
				after = KavaTyping.operands_coerced(
					after_signed,
					{
						site: Signed,
						operands: [(value, known)],
						at,
					},
				)
				match known {
					# An i64's `-` never leaves the range, but `-0` is 0's: its
					# trap is where each backend makes that answer 0.
					Declared(scalar) if KavaTyping.is_integer(scalar) => (
						KavaTyping.with_trap(after, { at, kind: Negated, scalar }),
						known,
					)
					Declared(scalar) if KavaTyping.is_numeric(scalar) => (after, known)
					Plain(Number) => (after, known)
					Literal => (after, Literal)
					_ => (after, KavaTyping.unknown(KavaTyping.text_of(value), NoKnownType))
				}
			}
			(BitNot, _) => {
				(after, known) = KavaTyping.expression(here, { code: value, want: want })
				match known {
					Declared(Whole32) => (after, known)
					Declared(scalar) if KavaTyping.is_numeric(scalar) => {
						operand = KavaTyping.text_of(value)
						cut = "JavaScript would cut its bits to 32: convert it, `toI32(...)`"
						named = KavaTyping.name_of(scalar)
						why = "`~${operand}` takes an i32, and `${operand}` is ${named}: ${cut}"
						(KavaTyping.with_refusal(after, { at: at, why }), Declared(Whole32))
					}
					Literal => (after, Literal)
					_ => (after, KavaTyping.unknown("", OwnBitwise))
				}
			}
			(Not, _) => (KavaTyping.free_type(here, value).0, Plain(Boolean))
			(TypeOf, _) => (KavaTyping.free_type(here, value).0, Plain(Text))
			(Plus, _) => {
				(after_signed, known) = KavaTyping.free_type(here, value)
				after = KavaTyping.operands_coerced(
					after_signed,
					{
						site: Signed,
						operands: [(value, known)],
						at,
					},
				)
				match known {
					Declared(Number) => (after, known)
					Plain(Number) => (after, known)
					_ => (after, KavaTyping.unknown("", OwnNumberConversion))
				}
			}
		}
	}

	compound_text : Ast.BinaryOperator -> Str
	compound_text = |operator| "${KavaTyping.operator_spelling(operator)}="

	assignment_type : KavaTyping.Sweep,
	{
		target : Ast.Target,
		operator : Ast.AssignmentOperator,
		source : Ast.Expression,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	assignment_type = |walk, { target, operator, source: value, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Err(Unplaced) => KavaTyping.free_type(here, value)
					Ok(variable) => {
						binding = KavaTyping.binding_of(here, variable)
						whole = match operator {
							Combine(combined) => Combined(
								Binary(
									combined,
									Name(name, slot, name_at),
									value,
									at,
								),
								combined,
							)
							_ => Alone
						}
						# The value as an untyped local takes it, with no type wanted.
						untyped_value = |walking| match whole {
							Combined(Binary(combined, left, right, _), _) => KavaTyping.binary(
								walking,
								{
									operator: combined,
									left,
									right,
									at,
									want: Free,
									trap: AsCompound(KavaTyping.compound_text(combined), at),
								},
							)
							_ => KavaTyping.free_type(walking, value)
						}
						written_text = match whole {
							Combined(_, combined) => {
								spelled = KavaTyping.compound_text(combined)
								"${name} ${spelled} ${KavaTyping.text_of(value)}"
							}
							Alone => "${name} = ${KavaTyping.text_of(value)}"
						}
						kept_value = |walking| {
							(after, known) = untyped_value(walking)
							(KavaTyping.kept_in_local(after, { variable, name, known, at }), known)
						}
						match binding {
							Callable(signature) if KavaTyping.has_typed_parameter(signature) => {
								why = Str.concat(
									"`${name}` has a typed parameter: it ",
									"takes no new value: declare a new name",
								)
								(
									KavaTyping.with_refusal(
										KavaTyping.free_type(here, value).0,
										{ at: at, why: why },
									),
									KavaTyping.unknown(name, IsFunction),
								)
							}
							_ => match KavaTyping.write_rule(binding) {
								Held(scalar) =>
									match whole {
										Combined(Binary(combined, left, right, binary_at), _) => {
											compound = Binary(combined, left, right, binary_at)
											compound_written = KavaTyping.text_of(compound)
											(after, known) = KavaTyping.binary(
												here,
												{
													operator: combined,
													left,
													right,
													at,
													want: Want(scalar),
													trap: AsCompound(
														KavaTyping.compound_text(combined),
														at,
													),
												},
											)
											held = KavaTyping.local_held(
												after,
												{
													name,
													variable,
													scalar,
													known,
													text: written_text,
													written_as: Writes(compound_written),
													is_division: KavaTyping.is_quotient(compound),
													at,
												},
											)
											(held, known)
										}
										_ => {
											(after, known) = KavaTyping.expression(
												here,
												{ code: value, want: Want(scalar) },
											)
											held = KavaTyping.local_held(
												after,
												{
													name,
													variable,
													scalar,
													known,
													text: KavaTyping.text_of(value),
													written_as: Itself,
													is_division: KavaTyping.is_quotient(value),
													at: KavaTyping.place_of(value, at),
												},
											)
											(held, Declared(scalar))
										}
									}
								Inferred(shape) => {
									(kept, known) = kept_value(here)
									inferred = KavaTyping.inferred_written(
										kept,
										{
											name,
											variable,
											shape,
											known,
											text: written_text,
											at,
										},
									)
									(inferred, known)
								}
								StartsAsLiteral => KavaTyping.literal_written(
									here,
									{
										variable,
										name,
										text: written_text,
										at,
										typed: kept_value,
									},
								)
								Free => kept_value(here)
								NotLocal => KavaTyping.free_type(here, value)
							}
						}
					}
				}
			ToMember(object, key) => KavaTyping.member_written(
				here,
				{
					object,
					key,
					change: Assigned(operator, value),
					at,
				},
			)
			ToIndex(object, key) => KavaTyping.item_written(
				here,
				{
					object,
					key,
					change: Assigned(operator, value),
					at,
				},
			)
		}
	}

	## How a property or an item is written: assigned, or stepped by `++` or
	## `--`.
	Change : [Assigned(Ast.AssignmentOperator, Ast.Expression), StepChange(Ast.Step, Ast.Fixity)]

	## A property written: a typed record's field held to its type, through
	## the same arithmetic and traps as a typed name; a property of a value
	## with no known type takes no typed value.
	member_written : KavaTyping.Sweep,
	{
		object : Ast.Expression,
		key : Str,
		change : KavaTyping.Change,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	member_written = |walk, { object, key, change, at }| {
		(after_object, known) = KavaTyping.free_type(walk, object)
		written = "${KavaTyping.text_of(object)}.${key}"
		read = Member(object, key, at)
		match known {
			Declared(Record(fields)) =>
				match fields.find_first(|(field_name, _)| field_name == key) {
					Ok((_, field)) => KavaTyping.typed_change(
						walk,
						{ read, written, field, change, at },
					)
					Err(NotFound) => {
						record = KavaTyping.name_of(Record(fields))
						object_text = KavaTyping.text_of(object)
						why = Str.concat(
							"`${object_text}` is ${record}, which has ",
							"no field `${key}`: add `${key}` to its type",
						)
						(
							KavaTyping.with_refusal(after_object, { at, why }),
							KavaTyping.unknown(written, Refused),
						)
					}
				}
			Declared(Instance(class_name)) =>
				match KavaClasses.field_of(walk.facts.classes, { class_name, name: key }) {
					Ok(field) => KavaTyping.typed_change(walk, { read, written, field, change, at })
					Err(NotFound) => {
						typed_field = "`${key}: <its type> = <a literal>;`"
						declare = "declare it among `${class_name}`'s members: ${typed_field}"
						lacks = "class `${class_name}` declares no field `${key}`"
						why = "`${written}`: ${lacks}: ${declare}"
						(
							KavaTyping.with_refusal(after_object, { at, why }),
							KavaTyping.unknown(written, Refused),
						)
					}
				}
			_ if KavaClasses.has_typed_member(walk.facts.classes, key) => {
				object_text = KavaTyping.text_of(object)
				typed_it = "type `${object_text}` as the class it holds"
				reach = "a typed class has a member `${key}`, which this write could reach"
				why = "`${written}`: `${object_text}` has no known type, and ${reach}: ${typed_it}"
				(
					KavaTyping.with_refusal(after_object, { at, why }),
					KavaTyping.unknown(written, Refused),
				)
			}
			Declared(Items(item)) => {
				lost = "its items would no longer be its type"
				slice_instead = "make a new array: `xs.slice(0, n)`"
				why = Str.concat(
					"a ${KavaTyping.name_of(Items(item))}'s ",
					"`${key}` isn't written: ${lost}: ${slice_instead}",
				)
				(
					KavaTyping.with_refusal(after_object, { at, why }),
					KavaTyping.unknown(written, Refused),
				)
			}
			_ =>
				match change {
					Assigned(_, value) => {
						(after, value_known) = KavaTyping.free_type(after_object, value)
						place = PropertyOf(written)
						text = KavaTyping.text_of(value)
						kept = KavaTyping.kept_typed(after, { known: value_known, text, place, at })
						(kept, KavaTyping.unknown(written, PropertyWritten))
					}
					StepChange(_, _) => (after_object, KavaTyping.unknown(written, PropertyWritten))
				}
		}
	}

	## An item written: a typed array's held to its item type; a step or a
	## combining assignment reads the item first, which may be `undefined`.
	item_written : KavaTyping.Sweep,
	{
		object : Ast.Expression,
		key : Ast.Expression,
		change : KavaTyping.Change,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	item_written = |walk, { object, key, change, at }| {
		(after_object, known) = KavaTyping.free_type(walk, object)
		(walked_key, key_known) = KavaTyping.free_type(after_object, key)
		after_key = KavaTyping.operands_coerced(
			walked_key,
			{
				site: Key,
				operands: [(key, key_known)],
				at,
			},
		)
		written = "${KavaTyping.text_of(object)}[${KavaTyping.text_of(key)}]"
		match (known, change) {
			(Declared(Items(item)), Assigned(Set, value)) => {
				place = "the ${KavaTyping.name_of(Items(item))}'s item"
				is_index = match key_known {
					Declared(found) => KavaTyping.is_integer(found)
					Plain(found) => KavaTyping.is_integer(found)
					Literal => True
					_ => False
				}
				held = KavaTyping.held_to(after_key, { code: value, place, scalar: item })
				if is_index {
					# R1: a store outside `0..length` traps as it lands; at the
					# length it appends (LANGUAGE.md 2.6).
					(KavaTyping.with_trap(held, { at, kind: Stored, scalar: item }), Declared(item))
				} else {
					# R2: a typed array's store takes an integer index, as its read
					# does: a string key would write a property past the type, or the
					# array's own length.
					key_text = KavaTyping.text_of(key)
					why = Str.join_with(
						[
							"`${written}` stores at `${key_text}`, which is no integer: ",
							"an index is a whole number, and a store outside the array traps: ",
							"type the index `i32` where it is declared, ",
							"or convert it: `toI32(...)`",
						],
						"",
					)
					(KavaTyping.with_refusal(held, { at, why }), Declared(item))
				}
			}
			(Declared(Items(item)), _) => {
				old = "an item of a ${KavaTyping.name_of(Items(item))}, which may be `undefined`"
				write_new = "write it a new value: `${written} = <a value>`"
				why = "`${written}` is changed from its old value, ${old}: ${write_new}"
				(
					KavaTyping.with_refusal(after_key, { at, why }),
					KavaTyping.unknown(written, Refused),
				)
			}
			(_, Assigned(_, value)) => {
				(after, value_known) = KavaTyping.free_type(after_key, value)
				place = ItemOf(written)
				text = KavaTyping.text_of(value)
				(
					KavaTyping.kept_typed(after, { known: value_known, text, place, at }),
					KavaTyping.unknown(written, ItemWritten),
				)
			}
			_ => (after_key, KavaTyping.unknown(written, ItemWritten))
		}
	}

	## A typed record's field changed: assigned (held to its type), combined
	## (`r.n += e`, its arithmetic and trap a typed name's) or stepped.
	typed_change : KavaTyping.Sweep,
	{
		read : Ast.Expression,
		written : Str,
		field : KavaTypes.Shape,
		change : KavaTyping.Change,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	typed_change = |walk, { read, written, field, change, at }| {
		place = "`${written}`"
		match change {
			Assigned(Combine(combined), value) => {
				spelled = KavaTyping.compound_text(combined)
				trap = AsCompound(spelled, at)
				(after, known) = KavaTyping.binary(
					walk,
					{
						operator: combined,
						left: read,
						right: value,
						at,
						want: Want(field),
						trap,
					},
				)
				text = "${written} ${spelled} ${KavaTyping.text_of(value)}"
				fitting = {
					text,
					is_division: KavaTyping.is_quotient(value),
					place,
					scalar: field,
				}
				match KavaTyping.fit_why(known, fitting) {
					Ok({}) => (after, known)
					Err(why) => (KavaTyping.with_refusal(after, { at, why }), known)
				}
			}
			Assigned(_, value) => (
				KavaTyping.held_to(walk, { code: value, place, scalar: field }),
				Declared(field),
			)
			StepChange(step, fixity) =>
				if KavaTyping.is_numeric(field) {
					operator = if step == Increment {
						Add
					} else {
						Subtract
					}
					trap = AsStep(step, fixity, at)
					(after, _) = KavaTyping.binary(
						walk,
						{
							operator,
							left: read,
							right: Number(1.0),
							at,
							want: Want(field),
							trap,
						},
					)
					(after, Declared(field))
				} else {
					named = KavaTyping.name_of(field)
					why = Str.concat(
						"`${written}` is stepped as a number, ",
						"and it is ${named}: type it as a number",
					)
					(KavaTyping.with_refusal(walk, { at, why }), Declared(field))
				}
		}
	}

	update : KavaTyping.Sweep,
	{
		target : Ast.Target,
		step : Ast.Step,
		fixity : Ast.Fixity,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	update = |walk, { target, step, fixity, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Err(Unplaced) => (here, KavaTyping.unknown(name, DeclaredNowhere))
					Ok(variable) => {
						operator = if step == Increment {
							Add
						} else {
							Subtract
						}
						stepped = |want| {
							operator,
							left: Name(name, slot, name_at),
							right: Number(1.0),
							at,
							want,
							trap: AsStep(step, fixity, at),
						}
						stepped_text = KavaTyping.text_of(Update(target, step, fixity, at))
						match KavaTyping.write_rule(KavaTyping.binding_of(here, variable)) {
							Held(scalar) | Inferred(scalar) =>
								if KavaTyping.is_numeric(scalar) {
									(after, _) = KavaTyping.binary(here, stepped(Want(scalar)))
									(after, Declared(scalar))
								} else {
									named = KavaTyping.name_of(scalar)
									stepping = "`${stepped_text}` steps a number"
									why = "${stepping}, and `${name}` is ${named}"
									(
										KavaTyping.with_refusal(here, { at: at, why }),
										Declared(scalar),
									)
								}
							StartsAsLiteral => KavaTyping.literal_written(
								here,
								{
									variable,
									name,
									text: stepped_text,
									at,
									typed: |walking| KavaTyping.binary(walking, stepped(Free)),
								},
							)
							Free => KavaTyping.binary(here, stepped(Free))
							NotLocal => (here, KavaTyping.unknown(name, NoKnownType))
						}
					}
				}
			ToMember(object, key) => KavaTyping.member_written(
				here,
				{
					object,
					key,
					change: StepChange(step, fixity),
					at,
				},
			)
			ToIndex(object, key) => KavaTyping.item_written(
				here,
				{
					object,
					key,
					change: StepChange(step, fixity),
					at,
				},
			)
		}
	}

	## The builtins with a known answer, by the method's name on a string.
	text_method : Str -> [Answers(KavaTypes.Shape), Unlisted]
	text_method = |method| match method {
		"slice" => Answers(Text)
		"charAt" => Answers(Text)
		"toUpperCase" => Answers(Text)
		"toLowerCase" => Answers(Text)
		"trim" => Answers(Text)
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

	call_type : KavaTyping.Sweep,
	{
		code : Ast.Expression,
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	call_type = |walk, { code, callee, arguments, at }| {
		here = { ..walk, here: at }
		text = KavaTyping.text_of(code)
		match callee {
			# `new C(...)` of a typed class: its constructor's types.
			Name(name, _, name_at) if KavaTyping.is_typed_class(here, name) => {
				signature = KavaTyping.constructor_of(here, name)
				after = KavaTyping.direct_call(here, { name, signature, arguments, at: name_at }).0
				(after, Declared(Instance(name)))
			}
			# `super(...)`: the parent's constructor, given the instance first.
			Name(name, _, name_at) if name.starts_with("#construct ") => {
				parent = name.drop_prefix("#construct ")
				given = arguments.drop_first(1)
				if KavaTyping.is_typed_class(here, parent) {
					signature = KavaTyping.constructor_of(here, parent)
					after = KavaTyping.direct_call(
						here,
						{
							name: parent,
							signature,
							arguments: given,
							at: name_at,
						},
					).0
					(after, KavaTyping.unknown("", ConstructorCall))
				} else {
					(
						KavaTyping.elements_walked(here, given),
						KavaTyping.unknown("", ConstructorCall),
					)
				}
			}
			Name(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Ok(variable) =>
						match KavaTyping.binding_of(here, variable) {
							Callable(signature) => KavaTyping.direct_call(
								here,
								{ name, signature, arguments, at: name_at },
							)
							_ => {
								after = KavaTyping.untyped_reached(
									KavaTyping.free_type(here, callee).0,
									{ values: arguments, place: UntypedCode(name) },
								)
								(after, KavaTyping.unknown(text, NamedUntyped(name)))
							}
						}
					Err(Unplaced) =>
						if KavaTyping.reserved.contains(name) {
							KavaTyping.conversion_type(here, { name, arguments, at: name_at, text })
						} else {
							# A builtin reads its arguments; a name declared nowhere
							# is untyped code's.
							global = {
								builtin: OfGlobal(name),
								arguments,
								at,
								skip: 0,
							}
							after = match slot {
								Global(_) => KavaTyping.builtin_called(here, global)
								# A name declared nowhere is a global's (`parseInt`): typed code
								# calls one only as the table names it.
								Undeclared => KavaTyping.builtin_called(here, global)
								_ => KavaTyping.untyped_reached(
									here,
									{ values: arguments, place: UntypedCode(name) },
								)
							}
							match (name, slot) {
								("String", Global(_)) => (after, Plain(Text))
								("Number", Global(_)) => (after, Plain(Number))
								_ => (after, KavaTyping.unknown(text, NoKnownAnswer(name)))
							}
						}
				}
			Member(
				Name("Math", Global(_), _),
				method,
				_,
			) => KavaTyping.math_call(here, { method, arguments, at, text })
			Member(
				Name("Array", Global(_), _),
				"isArray",
				_,
			) => (KavaTyping.elements_walked(here, arguments), Plain(Boolean))
			Member(
				Name(reader_name, Global(_), _),
				_,
				_,
			) if ["console", "JSON", "String", "Number"].contains(reader_name) => (
				KavaTyping.elements_walked(here, arguments),
				KavaTyping.unknown(text, BuiltinAnswer),
			)
			Member(object, method, _) => {
				(after, known) = KavaTyping.free_type(here, object)
				passed = match known {
					Declared(Text) => KavaTyping.builtin_called(
						after,
						{
							builtin: OfText(method),
							arguments,
							at,
							skip: 0,
						},
					)
					Plain(Text) => KavaTyping.builtin_called(
						after,
						{
							builtin: OfText(method),
							arguments,
							at,
							skip: 0,
						},
					)
					# An inferred array's `join` and `sort` hold its items as a
					# declared one's do.
					Plain(Items(item)) => {
						place = MethodOf(method)
						reached = KavaTyping.untyped_reached(after, { values: arguments, place })
						match method {
							"join" => KavaTyping.item_coerced(
								reached,
								{ site: Joined, item, text, at },
							)
							"sort" if arguments.is_empty() => KavaTyping.item_coerced(
								reached,
								{ site: Sorted, item, text, at },
							)
							_ => reached
						}
					}
					Declared(Items(item)) => {
						return KavaTyping.array_method(
							after,
							{
								item_type: item,
								method,
								arguments,
								text,
								at,
							},
						)
					}
					Declared(Keyed(key_type, value_type)) => {
						return KavaTyping.typed_map_call(
							after,
							{
								key_type,
								value_type,
								method,
								arguments,
								text,
								at,
							},
						)
					}
					Declared(Members(item_type)) => {
						return KavaTyping.typed_set_call(
							after,
							{ item_type, method, arguments, text, at },
						)
					}
					Declared(Instance(class_name)) => {
						return KavaTyping.instance_member(
							after,
							{
								object,
								class_name,
								key: method,
								use: Called(arguments),
								text,
							},
						)
					}
					_ if KavaClasses.has_typed_member(here.facts.classes, method) => {
						place = MethodOf(method)
						reached = KavaTyping.untyped_reached(after, { values: arguments, place })
						object_text = KavaTyping.text_of(object)
						member = "a typed class has a member `${method}`"
						reach = "${member}, which this call could reach"
						why = Str.concat(
							"`${text}`: `${object_text}` has no known ",
							"type, and ${reach}: type `${object_text}`",
						)
						KavaTyping.with_refusal(reached, { at, why })
					}
					_ => {
						place = MethodOf(method)
						reached = KavaTyping.untyped_reached(after, { values: arguments, place })
						# A `join` or a comparator-less `sort` of a value with no proved
						# type converts items whose types aren't known.
						match method {
							"join" => KavaTyping.operands_coerced(
								reached,
								{
									site: Joined,
									operands: [(object, known)],
									at,
								},
							)
							"sort" if arguments.is_empty() => KavaTyping.operands_coerced(
								reached,
								{
									site: Sorted,
									operands: [(object, known)],
									at,
								},
							)
							_ => reached
						}
					}
				}
				answer = match known {
					Declared(Text) => KavaTyping.text_method(method)
					Plain(Text) => KavaTyping.text_method(method)
					Declared(_) if method == "toString" => Answers(Text)
					Plain(_) if method == "toString" => Answers(Text)
					_ => Unlisted
				}
				match (answer, known) {
					(Answers(scalar), Declared(_)) => (passed, Declared(scalar))
					(Answers(scalar), _) => (passed, Plain(scalar))
					_ => (passed, KavaTyping.unknown(text, UnlistedMethod(method)))
				}
			}
			_ => {
				after = KavaTyping.untyped_reached(
					KavaTyping.free_type(here, callee).0,
					{ values: arguments, place: GivenToUntyped },
				)
				(after, KavaTyping.unknown(text, UntypedCallee))
			}
		}
	}

	## A typed array's callback, held (adversary passes 1 to 3). It is a
	## function written at the call (an arrow or a `function` expression), so
	## its parameters are seen: a named function, a local, a bound function
	## or a call's answer is refused (P2-M1). Its parameter at the array's
	## slot (the third of `forEach` and the rest, the fourth of `reduce`)
	## would be the array itself, so it is refused, and a rest parameter
	## takes every slot (F12). `reduce`'s initial value becomes its untyped
	## accumulator (F13).
	callbacks_held : KavaTyping.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		given : List(KavaTyping.Known),
		array : Str,
		at : Ast.Where,
	} -> KavaTyping.Sweep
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
						KavaTyping.with_refusal(walk, { at, why })
					}
					(Ok(_), Err(Rest)) => {
						why = Str.concat(
							"a rest parameter would take the ${array} itself, which untyped code ",
							"could change: name each parameter, and the array by its own name",
						)
						KavaTyping.with_refusal(walk, { at, why })
					}
					_ => walk
				}
			}
			Ok(_) if takes_callback => {
				written = "write `.${method}((item) => ...)`"
				held = "so its parameters can be held"
				placed_why = "must be written in place, ${held}"
				why = "`${method}`'s callback on a ${array} ${placed_why}: ${written}"
				KavaTyping.with_refusal(walk, { at, why })
			}
			_ => walk
		}
		match (method, arguments.get(1), given.get(1)) {
			(
				"reduce",
				Ok(Single(initial)),
				Ok(known),
			) => KavaTyping.kept_typed(
				placed,
				{
					known,
					text: KavaTyping.text_of(initial),
					place: Accumulated,
					at: KavaTyping.place_of(initial, at),
				},
			)
			_ => placed
		}
	}

	## A method of a typed array: a store's values held to its item type,
	## the answers the type rules know, and a refusal wherever the items
	## would reach untyped code that could change them.
	array_method : KavaTyping.Sweep,
	{
		item_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	array_method = |
		given,
		{
			item_type: item,
			method,
			arguments,
			text,
			at,
		},
	| {
		walk = KavaTyping.comparator_placed(given, { method, arguments, item })
		array = KavaTyping.name_of(Items(item))
		hands_over = KavaTyping.is_changeable(item)
		loop = "loop with `for (const item of ...)`, where each item keeps its type"
		handed = Str.concat(
			"`${text}` hands the items of a ${array} to ",
			"untyped code, which could change them: ${loop}",
		)
		{ walk: read, given: arguments_known } = KavaTyping.builtin_read(
			walk,
			{
				builtin: OfArray(method),
				arguments,
				at,
				skip: 0,
			},
		)
		items_held = if hands_over and [
			"pop",
			"shift",
			"concat",
			"splice",
			"map",
			"forEach",
			"reduce",
			"find",
			"flatMap",
			"filter",
			"some",
			"every",
			"findIndex",
		].contains(method) {
			KavaTyping.with_refusal(read, { at, why: handed })
		} else if hands_over and method == "sort" and !arguments.is_empty() {
			KavaTyping.with_refusal(read, { at, why: handed })
		} else {
			read
		}
		walked = KavaTyping.callbacks_held(
			items_held,
			{
				method,
				arguments,
				given: arguments_known,
				array,
				at,
			},
		)
		match method {
			"push" => (
				KavaTyping.hold_stores(walk, { item_type: item, arguments }),
				Declared(Whole64),
			)
			"unshift" => (
				KavaTyping.hold_stores(walk, { item_type: item, arguments }),
				Declared(Whole64),
			)
			"fill" if arguments.is_empty() => {
				item_name = KavaTyping.name_of(item)
				valued = "fill(<${KavaTyping.articled_name(item)}>)"
				why = Str.concat(
					"`${text}` fills each item with `undefined`, and the ${array}'s item is ",
					"${item_name}: give it the value, `${valued}`",
				)
				(KavaTyping.with_refusal(walked, { at, why }), KavaTyping.unknown(text, Refused))
			}
			# A spread may give `fill` no value, which fills with `undefined`.
			"fill" if KavaTyping.is_spread_first(arguments) => {
				valued = "fill(<${KavaTyping.articled_name(item)}>)"
				why = Str.concat(
					"a spread can't give `fill` its value, and with none it fills each item ",
					"with `undefined`: pass the value, `${valued}`",
				)
				(KavaTyping.with_refusal(walked, { at, why }), KavaTyping.unknown(text, Refused))
			}
			"fill" => {
				# Its value is the first argument; the rest are places.
				filled = KavaTyping.hold_stores(
					walk,
					{ item_type: item, arguments: arguments.take_first(1) },
				)
				(
					KavaTyping.builtin_called(
						filled,
						{
							builtin: OfArray(method),
							arguments,
							at,
							skip: 1,
						},
					),
					Declared(Items(item)),
				)
			}
			"includes" => (walked, Declared(Boolean))
			"some" => (walked, Declared(Boolean))
			"every" => (walked, Declared(Boolean))
			"indexOf" => (walked, Declared(Whole64))
			"lastIndexOf" => (walked, Declared(Whole64))
			"findIndex" => (walked, Declared(Whole64))
			"join" => (
				KavaTyping.item_coerced(walked, { site: Joined, item, text, at }),
				Declared(Text),
			)
			"slice" => (walked, Declared(Items(item)))
			"filter" => (walked, Declared(Items(item)))
			"reverse" => (walked, Declared(Items(item)))
			"sort" if arguments.is_empty() => (
				KavaTyping.item_coerced(walked, { site: Sorted, item, text, at }),
				Declared(Items(item)),
			)
			"sort" => (walked, Declared(Items(item)))
			"splice" if arguments.len() > 2 => {
				instead = "use `push` or `xs[i] = v`"
				unproved = "by `splice`, which isn't proved yet"
				why = "`${text}` stores into a ${array} ${unproved}: ${instead}"
				(KavaTyping.with_refusal(walked, { at, why }), KavaTyping.unknown(text, Refused))
			}
			"pop" => (walked, KavaTyping.unknown(text, MayBeUndefined))
			"shift" => (walked, KavaTyping.unknown(text, MayBeUndefined))
			# A fresh copy of the same type when the items are scalars and every
			# argument is an array of that type. Anything else is a new array with
			# no type: a scalar argument is appended as an item, an array of
			# another type mixes two, and an array of arrays or records would
			# share its items.
			"concat" => {
				is_same_array = |known| known == Declared(Items(item))
				if !hands_over and arguments_known.all(is_same_array) {
					(walked, Declared(Items(item)))
				} else {
					(walked, KavaTyping.unknown(text, NewUntypedArray))
				}
			}
			"splice" => (walked, KavaTyping.unknown(text, NewUntypedArray))
			"map" => (walked, KavaTyping.unknown(text, CallbackAnswer))
			"forEach" => (walked, KavaTyping.unknown(text, IsUndefined))
			"reduce" => (walked, KavaTyping.unknown(text, CallbackAnswer))
			"find" => (walked, KavaTyping.unknown(text, MayBeUndefined))
			"flatMap" => (walked, KavaTyping.unknown(text, CallbackAnswer))
			_ => {
				known = Str.concat(
					"use `push`, `pop`, `includes`, `indexOf`, ",
					"`join`, `slice` or `filter`, or a loop",
				)
				why = Str.concat(
					"`${method}` on a ${array} isn't among ",
					"the methods the type rules know: ${known}",
				)
				(KavaTyping.with_refusal(read, { at, why }), KavaTyping.unknown(text, Refused))
			}
		}
	}

	## What a `for...of` walks, as an array of its items' type: a typed
	## array's items, a Set's, a Map's keys or values walked in place
	## (`for (const k of m.keys())`), a string's characters, each a string,
	## and the items of an inferred array
	## written in the loop's head (`for (const k of [n, 0])`), which nothing
	## else holds, so no untyped code changes it while the loop walks it.
	iterated_item : KavaTyping.Sweep, Ast.Expression -> (KavaTyping.Sweep, KavaTyping.Known)
	iterated_item = |walk, iterable| {
		is_written_here = match iterable {
			ArrayLit(_, _) => True
			_ => False
		}
		walked = match iterable {
			# `m.entries()` walks the Map itself.
			Call(Member(object, "entries", _), [], _) =>
				match KavaTyping.free_type(walk, object) {
					(
						after,
						Declared(Keyed(key_type, value_type)),
					) => Ok((after, Declared(Keyed(key_type, value_type))))
					_ => Err(Plain)
				}
			Call(Member(object, part, _), [], _) if part == "keys" or part == "values" =>
				match KavaTyping.free_type(walk, object) {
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
				match KavaTyping.free_type(walk, iterable) {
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

	## A method of a typed Map (LANGUAGE.md, "Maps and Sets"): each key and
	## value held to its type. `get` gives the value type, and traps
	## (`Missing`) on a key the Map doesn't hold, as an item read outside its
	## array does: a typed program asks `has` first, or knows the key is
	## there. `keys()` and `values()` are walked by `for...of` alone
	## (`iterated_item`). Motivated by the bank port's accounts by name.
	typed_map_call : KavaTyping.Sweep,
	{
		key_type : KavaTypes.Shape,
		value_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	typed_map_call = |
		walk,
		{
			key_type,
			value_type,
			method,
			arguments,
			text,
			at,
		},
	| {
		map = KavaTyping.name_of(Keyed(key_type, value_type))
		keyed = KavaTyping.each_held_to(
			walk,
			{
				arguments: arguments.take_first(1),
				scalar: key_type,
				place: "the ${map}'s key",
			},
		)
		count = arguments.len()
		match method {
			"get" if count == 1 => (
				KavaTyping.with_trap(keyed, { at, kind: Missing, scalar: value_type }),
				Declared(value_type),
			)
			# `take(k)` is `get` then `delete` (LANGUAGE.md 2.10): the value
			# moves out, and a key the Map doesn't hold traps as `get`'s does.
			"take" if count == 1 => (
				KavaTyping.with_trap(keyed, { at, kind: Missing, scalar: value_type }),
				Declared(value_type),
			)
			"has" if count == 1 => (keyed, Declared(Boolean))
			"delete" if count == 1 => (keyed, Declared(Boolean))
			"set" if count == 2 => {
				valued = KavaTyping.each_held_to(
					keyed,
					{
						arguments: arguments.drop_first(1),
						scalar: value_type,
						place: "the ${map}'s value",
					},
				)
				(valued, Declared(Keyed(key_type, value_type)))
			}
			"keys" | "values" if count == 0 => {
				(walk, KavaTyping.unknown(text, MapIterator(Keyed(key_type, value_type), text)))
			}
			_ => {
				known = Str.concat(
					"use `get`, `take`, `set`, `has` or `delete`, ",
					"or walk `m.keys()` or `m.values()` with `for...of`",
				)
				KavaTyping.unknown_method(
					walk,
					{
						method,
						arguments,
						text,
						at,
						owner: map,
						known,
					},
				)
			}
		}
	}

	## A method of a typed Set: each item held to its type.
	typed_set_call : KavaTyping.Sweep,
	{
		item_type : KavaTypes.Shape,
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	typed_set_call = |walk, { item_type, method, arguments, text, at }| {
		set = KavaTyping.name_of(Members(item_type))
		held = KavaTyping.each_held_to(
			walk,
			{ arguments, scalar: item_type, place: "the ${set}'s item" },
		)
		count = arguments.len()
		match method {
			"has" if count == 1 => (held, Declared(Boolean))
			"delete" if count == 1 => (held, Declared(Boolean))
			"add" if count == 1 => (held, Declared(Members(item_type)))
			_ => {
				known = "use `add`, `has` or `delete`, or walk it with `for...of`"
				KavaTyping.unknown_method(
					walk,
					{
						method,
						arguments,
						text,
						at,
						owner: set,
						known,
					},
				)
			}
		}
	}

	## The refusal of a Map's or a Set's method the type rules don't know,
	## naming those they do.
	unknown_method : KavaTyping.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		text : Str,
		at : Ast.Where,
		owner : Str,
		known : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	unknown_method = |
		walk,
		{
			method,
			arguments,
			text,
			at,
			owner,
			known,
		},
	| {
		unlisted = "isn't among the methods the type rules know"
		why = Str.join_with(
			["`${text}`: `${method}` on a ${owner}, with these arguments, ${unlisted}:", known],
			" ",
		)
		read = KavaTyping.elements_walked(walk, arguments)
		(KavaTyping.with_refusal(read, { at, why }), KavaTyping.unknown(text, Refused))
	}

	## Each argument held to one type, at its place's name.
	each_held_to : KavaTyping.Sweep,
	{
		arguments : List(Ast.Element),
		scalar : KavaTypes.Shape,
		place : Str,
	} -> KavaTyping.Sweep
	each_held_to = |walk, { arguments, scalar, place }| {
		var $walk = walk
		for argument in arguments {
			$walk = match argument {
				Single(value) => KavaTyping.held_to($walk, { code: value, place, scalar })
				Spread(value, _) => {
					named = KavaTyping.name_of(scalar)
					why = "a spread into a ${named}'s place isn't proved: write each argument out"
					at = KavaTyping.place_of(value, $walk.here)
					KavaTyping.with_refusal(KavaTyping.free_type($walk, value).0, { at, why })
				}
			}
		}
		$walk
	}

	## A member of a typed class's instance, read or called: a declared
	## field's type; a method called with its arguments held to its
	## parameters' types. A method read without a call is a value, and it is
	## refused, typed or not: every method of a typed class has a typed
	## `this`, which a value called another way (`o.g()` with `o.g = a.h`,
	## `h.call(o)`) could run with any other object.
	instance_member : KavaTyping.Sweep,
	{
		object : Ast.Expression,
		class_name : Str,
		key : Str,
		use : [Read, Called(List(Ast.Element))],
		text : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	instance_member = |walk, { object, class_name, key, use, text }| {
		classes = walk.facts.classes
		at = KavaTyping.place_of(object, walk.here)
		typed_field = "`${key}: <its type> = <a literal>;`"
		declare = "declare it among `${class_name}`'s members: ${typed_field}"
		member = (
			KavaClasses.field_of(classes, { class_name, name: key }),
			KavaClasses.method_of(classes, { class_name, name: key }),
		)
		match (member, use) {
			((Ok(field), _), Read) => (walk, Declared(field))
			((_, Ok(method_at)), Called(arguments)) => {
				signature = KavaTyping.signature_at(walk, method_at)
				KavaTyping.direct_call(
					walk,
					{ name: "${class_name}.${key}", signature, arguments, at },
				)
			}
			((_, Ok(_)), Read) => {
				typed_this = "`${text}` is a method of class `${class_name}`, whose `this` is typed"
				any_this = "as a value it could be called with any other `this`"
				fix = "call it, `${text}(...)`, or hand on a function that does, `() => ${text}()`"
				why = "${typed_this}: ${any_this}: ${fix}"
				(KavaTyping.with_refusal(walk, { at, why }), KavaTyping.unknown(text, Refused))
			}
			((Ok(_), _), Called(arguments)) => {
				field_not_method = "`${key}` is a field of class `${class_name}`, not a method"
				why = "`${text}`: ${field_not_method}: call a method it declares"
				(
					KavaTyping.with_refusal(
						KavaTyping.elements_walked(walk, arguments),
						{ at, why },
					),
					KavaTyping.unknown(text, Refused),
				)
			}
			((Err(NotFound), Err(NotFound)), Called(arguments)) => {
				lacks = "class `${class_name}` has no method `${key}`"
				why = "`${text}`: ${lacks}: declare it among its members"
				(
					KavaTyping.with_refusal(
						KavaTyping.elements_walked(walk, arguments),
						{ at, why },
					),
					KavaTyping.unknown(text, Refused),
				)
			}
			((Err(NotFound), Err(NotFound)), Read) => {
				why = "`${text}`: class `${class_name}` declares no field `${key}`: ${declare}"
				(KavaTyping.with_refusal(walk, { at, why }), KavaTyping.unknown(text, Refused))
			}
		}
	}

	## The walk with no `ArrayLit` site for `code` when it is an array written
	## out: a place that only reads its items (a Set's source, a spread's)
	## keeps no array, so the literal is made as an untyped one is.
	without_consumed_site : KavaTyping.Sweep, Ast.Expression -> KavaTyping.Sweep
	without_consumed_site = |walk, code|
		match code {
			ArrayLit(_, at) => {
				..walk,
				expressions: walk.expressions.remove({ node: ArrayLit, at }),
			}
			_ => walk
		}

	## A typed array's store: each value held to its item type, a spread to
	## its own type.
	hold_stores : KavaTyping.Sweep,
	{
		item_type : KavaTypes.Shape,
		arguments : List(Ast.Element),
	} -> KavaTyping.Sweep
	hold_stores = |walk, { item_type: item, arguments }| {
		place = "the ${KavaTyping.name_of(Items(item))}'s item"
		var $walk = walk
		for argument in arguments {
			$walk = match argument {
				Single(value) => KavaTyping.held_to($walk, { code: value, place, scalar: item })
				Spread(value, _) => KavaTyping.without_consumed_site(
					KavaTyping.held_to(
						$walk,
						{
							code: value,
							place: "this spread",
							scalar: Items(item),
						},
					),
					value,
				)
			}
		}
		$walk
	}

	## Whether a call's first argument is a spread.
	is_spread_first : List(Ast.Element) -> Bool
	is_spread_first = |arguments| match arguments.first() {
		Ok(Spread(_, _)) => True
		_ => False
	}

	## The parameter the argument at `index` fills: its own, or, from a rest
	## parameter's place on, the rest, whose type there is its item's (a
	## rest `...xs: i32[]` holds each of its arguments to `i32`).
	filled_parameter : KavaTyping.FunctionTypes,
	U64 -> Try(
		KavaTyping.ParameterTypes,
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

	## A call of a function the program declares: each argument held to its
	## parameter's type (each of a rest's to its item's), the answer its
	## result's.
	direct_call : KavaTyping.Sweep,
	{
		name : Str,
		signature : KavaTyping.FunctionTypes,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	direct_call = |walk, { name, signature, arguments, at }| {
		var $walk = walk
		var $index = 0
		for argument in arguments {
			typed = KavaTyping.filled_parameter(signature, $index)
			$walk = match (argument, typed) {
				(
					Single(value),
					Ok(
						{
							name: parameter,
							scalar: Typed(scalar),
							rest,
						},
					),
				) => {
					place =
						if rest {
							"an item of `${name}`'s rest parameter `${parameter}`"
						} else {
							"`${name}`'s parameter `${parameter}`"
						}
					KavaTyping.rest_held_to($walk, { code: value, place, scalar, rest })
				}
				(Spread(value, spread_at), Ok({ scalar: Typed(_), .. })) => KavaTyping.with_refusal(
					KavaTyping.free_type($walk, value).0,
					{
						at: spread_at,
						why: Str.concat(
							"a spread can't give `${name}`'s typed ",
							"parameters their values: pass each one",
						),
					},
				)
				_ => {
					place = match typed {
						Ok({ name: parameter, .. }) => {
							ParameterOf(name, parameter)
						}
						Err(OutOfBounds) if signature.parameters.is_empty() => {
							ParametersOf(name)
						}
						Err(OutOfBounds) => NoParameterThere(name)
					}
					KavaTyping.untyped_reached($walk, { values: [argument], place })
				}
			}
			$index = $index + 1
		}
		var $missing = $index
		while $missing < signature.parameters.len() {
			match signature.parameters.get($missing) {
				# A rest given no argument holds an empty array.
				Ok(
					{
						name: parameter,
						scalar: Typed(scalar),
						rest: False,
					},
				) => {
					$walk = KavaTyping.with_refusal(
						$walk,
						{
							at: at,
							why: Str.concat(
								"`${name}`'s parameter `${parameter}` is ",
								"${KavaTyping.name_of(scalar)}, and this call gives it no value",
							),
						},
					)
				}
				_ => {}
			}
			$missing = $missing + 1
		}
		match signature.result {
			Typed(scalar) => ($walk, Declared(scalar))
			Void => ($walk, KavaTyping.unknown("", CallVoid(name)))
			Untyped => ($walk, KavaTyping.unknown("", CallUntyped(name)))
		}
	}

	## A call of `Math`'s: of numbers, a `number`. `min`, `max`, `abs` and
	## the roundings (`floor`, `ceil`, `round`, `trunc`) of integers keep
	## their type, the operands met as an operator's are (`meeting_type`), each
	## literal held to it; an i32's `abs` traps at -2^31, as `-x` does (an
	## i64's range is symmetric, so its `abs` never does). The campfire port
	## clamped and rounded its i32s through `Math` (canvas/campfire/FRICTION.md).
	math_call : KavaTyping.Sweep,
	{
		method : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		text : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	math_call = |here, { method, arguments, at, text }| {
		var $walk = here
		var $met = Err(NoOperand)
		var $declared = False
		var $literals = []
		var $why = Err(Known)
		for argument in arguments {
			match argument {
				Single(value) => {
					(after, known) = KavaTyping.free_type($walk, value)
					$walk = KavaTyping.operands_coerced(
						after,
						{
							site: Argument(Number),
							operands: [(value, known)],
							at: KavaTyping.place_of(value, at),
						},
					)
					shape = match known {
						Declared(found) => {
							$declared = True
							Ok(found)
						}
						Plain(found) => Ok(found)
						Literal => {
							$literals = $literals.append(value)
							Err(Unshaped)
						}
						_ => {
							$why = Ok(MathOnNonNumber)
							Err(Unshaped)
						}
					}
					match (shape, $met) {
						(Ok(found), Err(NoOperand)) if KavaTyping.is_numeric(found) => {
							$met = Ok(found)
						}
						(Ok(found), Ok(before)) =>
							match KavaTyping.meeting_type(before, found) {
								Ok(wider) => {
									$met = Ok(wider)
								}
								Err(Apart) => {
									$why = Ok(MathMixedI64)
								}
							}
						(Ok(_), _) => {
							$why = Ok(MathOnNonNumber)
						}
						_ => {}
					}
				}
				Spread(value, _) => {
					$walk = KavaTyping.free_type($walk, value).0
					$why = Ok(MathOnSpread)
				}
			}
		}
		declared = $declared
		made = |scalar| if declared {
			Declared(scalar)
		} else {
			Plain(scalar)
		}
		keeps = ["min", "max", "abs", "floor", "ceil", "round", "trunc"].contains(method)
		match $why {
			Ok(why) => {
				return ($walk, KavaTyping.unknown(text, why))
			}
			Err(Known) => {}
		}
		match $met {
			Ok(scalar) if KavaTyping.is_integer(scalar) and keeps => {
				var $held = $walk
				for given in $literals {
					$held = KavaTyping.expression($held, { code: given, want: Want(scalar) }).0
				}
				trapped = if method == "abs" and scalar == Whole32 {
					KavaTyping.with_trap($held, { at, kind: Absolute, scalar })
				} else {
					$held
				}
				(trapped, made(scalar))
			}
			Ok(Whole64) => {
				($walk, KavaTyping.unknown(text, MathOnI64(method)))
			}
			_ => ($walk, made(Number))
		}
	}

	## A conversion, `toI32(x)`, `toI64(x)` or `toNumber(x)`, a wrap,
	## `wrapI32(x)`, or a division, `divTrunc(a, b)` or `divFloor(a, b)`.
	## The campfire port's hash and the raster port's FNV wrote ToInt32 and
	## a floored division out by hand (canvas/campfire/FRICTION.md).
	conversion_type : KavaTyping.Sweep,
	{
		name : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		text : Str,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	conversion_type = |walk, { name, arguments, at, text }| {
		if name == "wrapI64" {
			refused = Str.concat(
				"`wrapI64` is refused: an i64 here holds at most ±(2^53 - 1), so 64-bit wrapping ",
				"isn't defined for it: use `wrapI32`, or check the value's range explicitly",
			)
			return (
				KavaTyping.with_refusal(
					KavaTyping.elements_walked(walk, arguments),
					{ at, why: refused },
				),
				Declared(Whole64),
			)
		}
		if name == "wrapI32" {
			return KavaTyping.wrap_type(walk, { arguments, at })
		}
		if name == "divTrunc" or name == "divFloor" {
			rounding = if name == "divTrunc" {
				Divided
			} else {
				Floored
			}
			return match arguments {
				[Single(left), Single(right)] => {
					(after, known) = KavaTyping.binary(
						walk,
						{
							operator: Subtract,
							left,
							right,
							at,
							want: Free,
							trap: NoTrap,
						},
					)
					match known {
						Declared(scalar) if KavaTyping.is_integer(scalar) => (
							KavaTyping.with_trap(after, { at, kind: rounding, scalar }),
							known,
						)
						_ => {
							which = "`${text}` divides two i32s or two i64s"
							floored = "write `Math.floor(a / b)` on numbers"
							given = KavaTyping.description(known)
							why = "${which}, and ${given} isn't one: ${floored}"
							(KavaTyping.with_refusal(after, { at: at, why }), Declared(Whole64))
						}
					}
				}
				_ => (
					KavaTyping.with_refusal(
						KavaTyping.elements_walked(walk, arguments),
						{ at: at, why: "`${name}` takes two values, `${name}(a, b)`" },
					),
					Declared(Whole64),
				)
			}
		}
		target = match name {
			"toI32" => Whole32
			"toI64" => Whole64
			_ => Number
		}
		match arguments {
			[Single(value)] => {
				(after, known) = KavaTyping.free_type(walk, value)
				source = match known {
					Declared(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
					Plain(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
					Literal => Ok(Number)
					_ => Err({})
				}
				match source {
					Ok(scalar) => {
						is_widening = target == Whole64 and scalar == Whole32
						kept = target == Number or target == scalar or is_widening
						kind = if kept {
							Kept
						} else {
							Converted(target)
						}
						(
							KavaTyping.with_trap(after, { at, kind, scalar: target }),
							Declared(target),
						)
					}
					Err({}) => {
						said = match KavaTyping.fit_why(
							known,
							{
								text: KavaTyping.text_of(value),
								is_division: KavaTyping.is_quotient(value),
								place: "`${name}`'s value",
								scalar: Number,
							},
						) {
							Err(why) => why
							Ok({}) => "`${KavaTyping.text_of(value)}` is no number"
						}
						(
							KavaTyping.with_refusal(
								after,
								{
									at: at,
									why: "${said}: `${name}` takes an i32, an i64 or a number",
								},
							),
							Declared(target),
						)
					}
				}
			}
			_ => (
				KavaTyping.with_refusal(
					KavaTyping.elements_walked(walk, arguments),
					{ at: at, why: "`${name}` takes one value: `${name}(x)`" },
				),
				Declared(target),
			)
		}
	}

	## `wrapI32(x)`: an i32, `x` wrapped as JavaScript's ToInt32 wraps it
	## (a fraction cut off, NaN and the infinities 0), never trapping.
	wrap_type : KavaTyping.Sweep,
	{
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTyping.Sweep, KavaTyping.Known)
	wrap_type = |walk, { arguments, at }| match arguments {
		[Single(value)] => {
			(after, known) = KavaTyping.free_type(walk, value)
			is_number = match known {
				Declared(scalar) => KavaTyping.is_numeric(scalar)
				Plain(scalar) => KavaTyping.is_numeric(scalar)
				Literal => True
				_ => False
			}
			if is_number {
				wrapped = { at, kind: Wrapped, scalar: Whole32 }
				(KavaTyping.with_trap(after, wrapped), Declared(Whole32))
			} else {
				text = KavaTyping.text_of(value)
				why = "`${text}` is no number: `wrapI32` takes an i32, an i64 or a number"
				(KavaTyping.with_refusal(after, { at, why }), Declared(Whole32))
			}
		}
		_ => (
			KavaTyping.with_refusal(
				KavaTyping.elements_walked(walk, arguments),
				{ at, why: "`wrapI32` takes one value: `wrapI32(x)`" },
			),
			Declared(Whole32),
		)
	}

	# ---- what the builds write -------------------------------------------------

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
	strip_edits : KavaState.State, KavaTyping.Proved -> List(Edits.Edit)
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

	patches_of : KavaState.State, KavaTyping.Trap -> List(KavaTyping.Patch)
	patches_of = |reader, trap| {
		index = KavaTyping.index_at(reader, trap.at)
		here = KavaState.token_at(reader, index)
		named = KavaTyping.name_of(trap.scalar)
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
						text: "$kava_to_${KavaTyping.name_of(target)}",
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
	checked_edits : KavaState.State, KavaTyping.Proved -> List(Edits.Edit)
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
	compile_refusal : KavaTyping.Proved -> Try({}, Lexer.Fault)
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
		KavaTyping.compile_refusal({ ..KavaTyping.nothing_proved, traps: [trap] }) == Ok({})
	}

	## A declared field is refused by js-x86 at its place, saying why.
	expect {
		why = Str.concat(
			"a class's declared field isn't compiled yet: ",
			"its value isn't in the tree js-x86 compiles",
		)
		KavaTyping.compile_refusal({
			..KavaTyping.nothing_proved,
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
