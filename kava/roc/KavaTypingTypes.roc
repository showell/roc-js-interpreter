## This module holds the types the type rules' parts share (the rules are
## KavaTyping.roc's header): what an expression's type is known as and why
## not, a variable's binding, a finding, a deferred body, and the walk's
## wants.
import KavaClasses
import KavaState
import KavaTypes
import KavaTypingProved
import js.Ast
import js.Lexer

KavaTypingTypes :: [].{
	Known : [
		Declared(KavaTypes.Shape),
		Plain(KavaTypes.Shape),
		Literal,
		Unassigned,
		Unknown({ subject : Str, why : KavaTypingTypes.Unknowing }),
	]

	## Why a value's type isn't known, a tag with its data:
	## `KavaTypingReasons.reason_text` writes its words and
	## `KavaTypingReasons.fix_for` its fix, each from the tag alone.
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
		# An array written out of integer literals alone
		# (`KavaTypingReads.agreed_item`).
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
		# The local the builtin was called on, when it is one.
		BuiltinArithmetic([Root(Str), NoRoot]),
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
		# A part of a row written in a loop's head and taken apart there.
		LoopHeadRows,
		UnknownItem,
		# A typed Map's entry, in a loop's head, taken apart past `[key, value]`.
		EntryTakenApart,
		# The two values a local is given.
		GivenBoth(KavaTypingTypes.Described, KavaTypingTypes.Described),
		MadeUntyped([Map, Set]),
		# The array an item is read of, as its root is written.
		ItemOfUntypedArray(Str),
		# A field read of such an item: the array, as its root is written.
		FieldOfUntypedItem(Str),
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
		# A call of the function named, which returns a closure
		# (`KavaTypingSyntax.returns_closure`).
		ClosureMade(Str),
		# A closure used (called, or its method called): the name that holds
		# it, and the function that made it.
		ClosureUsed({ holder : Str, maker : Str }),
		# A call of the untyped parameter named: a function passed as a value.
		ParameterCalled(Str),
		# A string method with a known answer, called on the value written,
		# which has no known type.
		UnknownReceiver(Str),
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

	## An untyped place a typed array or record reaches
	## (`KavaTypingLocals.kept_typed`), with the names its words give.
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
		# The method called, and the local of no type it is called on.
		MethodOfLocal(Str, Str),
		# The untyped function called.
		UntypedCode(Str),
		GivenToUntyped,
		# The function and its untyped parameter.
		ParameterOf(Str, Str),
		# The function.
		ParametersOf(Str),
		NoParameterThere(Str),
		# F15: a thrown value, which an untyped `catch` receives.
		Thrown,
		# F13: `reduce`'s initial value, its untyped accumulator.
		Accumulated,
		# F23: a name the program declares where Resolve places nothing.
		FreeName(Str),
		# A function value called by the name that holds it: a parameter, or a
		# local holding a closure.
		FunctionValue(Str),
		# The other side of `&&`, `||`, `??` or `?:`, and the operator, where
		# the two agree on no type.
		JoinedWith(
			{
				other : Str,
				operator : Str,
				fix : KavaTypingTypes.JoinFix,
			},
		),
	]

	FunctionTypes : {
		name : Str,
		parameters : List(KavaTypingTypes.ParameterTypes),
		result : [Typed(KavaTypes.Shape), Void, Untyped],
	}

	## A parameter's name, its type, and whether it is a rest, `...xs: T[]`:
	## the array of every argument from its place on, so its type is the
	## array's inside the body and each argument there is held to its item's
	## (`KavaTypingShapes.filled_parameter`).
	ParameterTypes : {
		name : Str,
		scalar : [Typed(KavaTypes.Shape), Untyped],
		rest : Bool,
	}

	Binding : [
		Typed(KavaTypes.Shape),
		Local(KavaTypingTypes.Known),
		Parameter,
		Callable(KavaTypingTypes.FunctionTypes),
	]

	Variable : { scope : U64, index : U64 }

	VariableType : {
		variable : KavaTypingTypes.Variable,
		name : Str,
		binding : KavaTypingTypes.Binding,
	}

	## The typed names and the signatures by their place, each found in one
	## lookup.
	TypedPlaces : {
		names : Dict(Ast.Where, KavaTypes.Shape),
		signatures : Dict(Ast.Where, KavaTypingTypes.FunctionTypes),
		classes : KavaClasses.Classes,
		# Each top-level `expect`'s span: its expression is a boolean.
		expects : List(KavaState.ExpectSpan),
		# Each `**`'s literal operands as the source writes them, by the
		# operator's place ("" for a side that is no number literal): a
		# refusal quotes them, never the double a literal past 2^53 rounds to.
		power_literals : Dict(Ast.Where, { left : Str, right : Str }),
		# Each key an object literal of the program gives a function, a
		# class's methods among them (KavaBindings' `written_methods`): a
		# method of that name, of a receiver of no proved type, may be the
		# program's own, so its count isn't held by its name.
		written_methods : Set(Str),
	}

	## Each variable's binding, set where the walk meets its declaration.
	Table : Dict(KavaTypingTypes.Variable, KavaTypingTypes.VariableType)

	## What the walk found, in the order it would have found it had each
	## function body been walked where it is written: a fault or a trap
	## (`Met`), or the place of a body walked later (`Body`, by its number in
	## `bodies`), whose own findings stand there; or the refusal of the typed
	## numbers given to a local that starts as an integer literal (`Given`),
	## written once the walk has met them all (`KavaTypingLocals.literal_fault`).
	Finding(a) : [
		Met(a),
		Body(U64),
		Given(KavaTypingTypes.Variable),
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
		faults : List(KavaTypingTypes.Finding(Lexer.Fault)),
		coercion_faults : List(KavaTypingTypes.Finding(Lexer.Fault)),
		traps : List(KavaTypingTypes.Finding(KavaTypingProved.Trap)),
	}

	Want : [Want(KavaTypes.Shape), Free]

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

	## How a binary operation's trap is written: at its operator, or as the
	## compound assignment or the step it stands for.
	TrapAs : [
		Operator,
		AsCompound(Str, Ast.Where),
		AsStep(Ast.Step, Ast.Fixity, Ast.Where),
		NoTrap,
	]

	## How a property or an item is written: assigned, or stepped by `++` or
	## `--`.
	Change : [Assigned(Ast.AssignmentOperator, Ast.Expression), StepChange(Ast.Step, Ast.Fixity)]
}
