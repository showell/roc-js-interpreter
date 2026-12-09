## This module holds the shape of a parsed JavaScript program: its
## expressions, its statements and its functions. The parser builds it once
## and nothing writes it after, so the interpreter's heap may hold a function's
## body without copying it.
##
## Each block and function says whether a function literal is written
## anywhere inside it (`Capture`). Where none is, nothing made while it runs
## can hold on to its scope, so the interpreter drops the scope when the block
## ends. Each block also says whether it declares anything (`Scoping`), and
## runs in the enclosing scope when it doesn't.
##
## **EVERY SCOPE IS LAID OUT BEFORE THE PROGRAM RUNS.** A block that declares
## (`Scoped`), a function, and a C-form `for` each carry the names their
## scope holds, in order, and every name read, written or declared carries
## its `Slot`, where its variable sits. The parser lays the scopes out and
## leaves each slot `Unresolved`; `Parser.program_of` answers the tree only
## after `Resolve.program` has placed them all.
import Lexer

Ast :: [].{
	# Where a piece of the program starts, for the messages that point at it.
	Where : { line : U64, column : U64 }

	Expression := [
		# A number literal, with its spelling as the lexer saw it (`2` or
		# `2.0`), which kava's typing reads where an integer type takes it.
		Number(F64, Lexer.Spelling),
		Text(Str),
		# A template's text pieces, one more than its substitutions, and the
		# place of each substitution's `${`.
		Template(
			List(Str),
			List(Ast.Expression),
			List(Ast.Where),
		),
		Boolean(Bool),
		Null,
		Undefined,
		Name(Str, Ast.Slot, Ast.Where),
		# An array written out, at its `[`.
		ArrayLit(List(Ast.Element), Ast.Where),
		ObjectLit(List(Ast.ObjectPart)),
		Unary(Ast.UnaryOperator, Ast.Expression, Ast.Where),
		Binary(Ast.BinaryOperator, Ast.Expression, Ast.Expression, Ast.Where),
		Logical(Ast.LogicalOperator, Ast.Expression, Ast.Expression),
		Conditional(Ast.Expression, Ast.Expression, Ast.Expression),
		Assign(Ast.Target, Ast.AssignmentOperator, Ast.Expression, Ast.Where),
		Update(Ast.Target, Ast.Step, Ast.Fixity, Ast.Where),
		Member(Ast.Expression, Str, Ast.Where),
		Index(Ast.Expression, Ast.Expression, Ast.Where),
		Call(Ast.Expression, List(Ast.Element), Ast.Where),
		# The links of an optional chain (`a?.b`, `a?.[k]`, `f?.()`), each
		# `undefined` when what it reads or calls is `null` or `undefined`.
		OptionalMember(Ast.Expression, Str, Ast.Where),
		OptionalIndex(Ast.Expression, Ast.Expression, Ast.Where),
		OptionalCall(Ast.Expression, List(Ast.Element), Ast.Where),
		# A chain of properties, indices and calls with an optional link in
		# it: the whole chain is `undefined` once one of those finds nothing.
		Chain(Ast.Expression),
		# Boxed, so a heap cell holding a closure is no bigger than one holding
		# an object.
		Function(Box(Ast.FunctionDefinition)),
		# An assignment whose left side is a pattern: `[a, b] = [b, a]`.
		Destructure(Ast.Pattern, Ast.Expression, Ast.Where),
		# `new` and what it calls: a builtin constructor and its arguments.
		New(Ast.Expression, List(Ast.Element), Ast.Where),
		# A class's fresh instance, marked with the names of its class and of
		# each class that class extends, nearest first, and holding its class's
		# methods, the object the expression gives (ClassDesugaring's
		# `#methods C`). The parser writes it inside the function a class
		# declaration becomes; no program writes one.
		Instance(List(Str), Ast.Expression),
		# `x instanceof C`, `C` a class's name: the value, then `C` read (so a
		# class not yet declared throws as in node), then whether the value is
		# an instance marked with that name.
		InstanceOf(Ast.Expression, Ast.Expression, Str, Ast.Where),
	].{

		## Two expressions are one when every part is equal, their places in
		## the source included: a place is part of what the compiler reports
		## (an error's line and column), so two trees written in different
		## places are different trees, even when they would run alike. A
		## `Number` compares by `==`, so a tree holding NaN never equals itself.
		##
		## It exists because Roc gives a nominal type `==` only through an
		## `is_eq` of its own. There is no catch-all arm: after the arms for
		## matching pairs, each variant has its own arm for a pair that
		## doesn't match, so a new variant is a compile error here until it
		## has both. A catch-all would make the new variant unequal to itself.
		is_eq : Ast.Expression, Ast.Expression -> Bool
		is_eq = |one, other| match (one, other) {
			(Number(x, x_spelling), Number(y, y_spelling)) => x == y and x_spelling == y_spelling
			(Text(x), Text(y)) => x == y
			(Template(x1, x2, x3), Template(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Boolean(x), Boolean(y)) => x == y
			(Null, Null) => True
			(Undefined, Undefined) => True
			(Name(x1, x2, x3), Name(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(ArrayLit(x1, x2), ArrayLit(y1, y2)) => (x1, x2) == (y1, y2)
			(ObjectLit(x), ObjectLit(y)) => x == y
			(Unary(x1, x2, x3), Unary(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Binary(x1, x2, x3, x4), Binary(y1, y2, y3, y4)) => (x1, x2, x3, x4) == (y1, y2, y3, y4)
			(Logical(x1, x2, x3), Logical(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Conditional(x1, x2, x3), Conditional(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Assign(x1, x2, x3, x4), Assign(y1, y2, y3, y4)) => (x1, x2, x3, x4) == (y1, y2, y3, y4)
			(Update(x1, x2, x3, x4), Update(y1, y2, y3, y4)) => (x1, x2, x3, x4) == (y1, y2, y3, y4)
			(Member(x1, x2, x3), Member(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Index(x1, x2, x3), Index(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Call(x1, x2, x3), Call(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(OptionalMember(x1, x2, x3), OptionalMember(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(OptionalIndex(x1, x2, x3), OptionalIndex(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(OptionalCall(x1, x2, x3), OptionalCall(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Chain(x), Chain(y)) => x == y
			(Function(x), Function(y)) => Box.unbox(x) == Box.unbox(y)
			(Destructure(x1, x2, x3), Destructure(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(New(x1, x2, x3), New(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(Instance(x1, x2), Instance(y1, y2)) => (x1, x2) == (y1, y2)
			(InstanceOf(x1, x2, x3, x4), InstanceOf(y1, y2, y3, y4)) =>
				(x1, x2, x3, x4) == (y1, y2, y3, y4)
			(Number(_, _), _) => False
			(Text(_), _) => False
			(Template(_, _, _), _) => False
			(Boolean(_), _) => False
			(Null, _) => False
			(Undefined, _) => False
			(Name(_, _, _), _) => False
			(ArrayLit(_, _), _) => False
			(ObjectLit(_), _) => False
			(Unary(_, _, _), _) => False
			(Binary(_, _, _, _), _) => False
			(Logical(_, _, _), _) => False
			(Conditional(_, _, _), _) => False
			(Assign(_, _, _, _), _) => False
			(Update(_, _, _, _), _) => False
			(Member(_, _, _), _) => False
			(Index(_, _, _), _) => False
			(Call(_, _, _), _) => False
			(OptionalMember(_, _, _), _) => False
			(OptionalIndex(_, _, _), _) => False
			(OptionalCall(_, _, _), _) => False
			(Chain(_), _) => False
			(Function(_), _) => False
			(Destructure(_, _, _), _) => False
			(New(_, _, _), _) => False
			(Instance(_, _), _) => False
			(InstanceOf(_, _, _, _), _) => False
		}
	}

	## What a destructuring binds: a name or another target (`Leaf`), or the
	## items of an iterable, or the properties of an object, each bound to a
	## pattern in turn. A declaration's and a parameter's leaves are names; an
	## assignment's may be any target.
	Pattern := [
		Leaf(Ast.Target),
		ArrayPattern(List(Ast.ArrayItem), Ast.Rest),
		ObjectPattern(List(Ast.PropertyPattern), Ast.Rest),
	].{

		## Two patterns are one when every part is equal, the places of the
		## names they bind included (Expression's `is_eq` says why places
		## count, and why there is no catch-all arm).
		is_eq : Ast.Pattern, Ast.Pattern -> Bool
		is_eq = |one, other| match (one, other) {
			(Leaf(x), Leaf(y)) => x == y
			(ArrayPattern(x1, x2), ArrayPattern(y1, y2)) => (x1, x2) == (y1, y2)
			(ObjectPattern(x1, x2), ObjectPattern(y1, y2)) => (x1, x2) == (y1, y2)
			(Leaf(_), _) => False
			(ArrayPattern(_, _), _) => False
			(ObjectPattern(_, _), _) => False
		}
	}

	# An array pattern's place: skipped (`[a, , b]`), or bound.
	ArrayItem : [Hole, Item(Ast.Pattern, Ast.Default)]

	PropertyPattern : { key : Str, pattern : Ast.Pattern, default : Ast.Default }

	# The value a pattern takes when what it is given is `undefined`.
	Default : [Defaulted(Ast.Expression), NoDefault]

	# What `...rest` binds: the items, or the properties, left over.
	Rest : [RestOf(Ast.Pattern), NoRest]

	# The names a declaring pattern binds, in the order they are written.
	pattern_names : Ast.Pattern -> List(Str)
	pattern_names = |pattern| {
		rest_names = |rest| match rest {
			RestOf(inner) => Ast.pattern_names(inner)
			NoRest => []
		}
		match pattern {
			Leaf(ToName(name, _, _)) => [name]
			Leaf(_) => []
			ArrayPattern(items, rest) => {
				var $names = []
				for item in items {
					match item {
						Item(inner, _) => {
							$names = List.concat($names, Ast.pattern_names(inner))
						}
						Hole => {}
					}
				}
				List.concat($names, rest_names(rest))
			}
			ObjectPattern(properties, rest) => {
				var $names = []
				for property in properties {
					$names = List.concat($names, Ast.pattern_names(property.pattern))
				}
				List.concat($names, rest_names(rest))
			}
		}
	}

	## An array literal's element or a call's: one value, or each item of an
	## iterable spread in its place (`...items`).
	Element : [Single(Ast.Expression), Spread(Ast.Expression, Ast.Where)]

	# What an assignment or an update writes.
	Target := [
		ToName(Str, Ast.Slot, Ast.Where),
		ToMember(Ast.Expression, Str),
		ToIndex(Ast.Expression, Ast.Expression),
	].{

		## Two targets are one when every part is equal, a name's place
		## included (Expression's `is_eq` says why places count, and why
		## there is no catch-all arm).
		is_eq : Ast.Target, Ast.Target -> Bool
		is_eq = |one, other| match (one, other) {
			(ToName(x1, x2, x3), ToName(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(ToMember(x1, x2), ToMember(y1, y2)) => (x1, x2) == (y1, y2)
			(ToIndex(x1, x2), ToIndex(y1, y2)) => (x1, x2) == (y1, y2)
			(ToName(_, _, _), _) => False
			(ToMember(_, _), _) => False
			(ToIndex(_, _), _) => False
		}
	}

	## An object literal's property: the property's key, and the expression of
	## the property's value.
	Property : { key : Str, value : Ast.Expression }

	## An object literal's part: a property, or the own properties of a value
	## spread in its place (`...other`).
	ObjectPart : [Field(Ast.Property), Spread(Ast.Expression, Ast.Where)]

	UnaryOperator : [Not, Negate, Plus, TypeOf, BitNot]

	BinaryOperator : [
		Add,
		Subtract,
		Multiply,
		Divide,
		Remainder,
		Power,
		StrictEqual,
		StrictNotEqual,
		Less,
		LessOrEqual,
		Greater,
		GreaterOrEqual,
		# The bitwise operators: `&`, `|`, `^`, `<<`, `>>` and `>>>`.
		BitAnd,
		BitOr,
		BitExclusiveOr,
		ShiftLeft,
		ShiftRight,
		ShiftRightUnsigned,
	]

	LogicalOperator : [And, Or, Nullish]

	# `=` writes the value; `+=` and its kin combine it with what is there
	# first; `??=` and its kin write it only when what is there doesn't settle
	# the operator.
	AssignmentOperator : [Set, Combine(Ast.BinaryOperator), Logically(Ast.LogicalOperator)]

	Step : [Increment, Decrement]

	# A prefix update answers the new value, a postfix one the old.
	Fixity : [Prefix, Postfix]

	Capture : [Captures, CapturesNothing]

	# A scope's names, in the order its variables sit.
	Scoping : [Scoped(List(Str)), Unscoped]

	# Where a name's variable sits.
	Slot : [
		# Not yet placed: the parser's, which `Resolve` replaces before a run.
		Unresolved,
		# In the scope `hops` scopes out from the one the name is written in.
		Local({ hops : U64, index : U64 }),
		# A builtin, at its place in `global_names_of`'s list.
		Global(U64),
		# Declared nowhere: a ReferenceError if the program reaches it.
		Undeclared,
	]

	## The builtins a program has: JavaScript's own (`Core`), held to node, or
	## those and the canvas playground's drawing, turtle and input (`Canvas`).
	Library : [Core, Canvas]

	# The builtins the outermost scope holds, in their order: the canvas's
	# after the core's, so a core builtin has one place in both.
	global_names_of : Ast.Library -> List(Str)
	global_names_of = |library| {
		core = [
			"console",
			"Math",
			"Object",
			"String",
			"Array",
			"Number",
			"NaN",
			"Infinity",
			"setTimeout",
			"setInterval",
			"clearTimeout",
			"clearInterval",
			"Error",
			"TypeError",
			"RangeError",
			"ReferenceError",
			"SyntaxError",
			"Map",
			"Set",
		]
		match library {
			Core => core
			Canvas => List.concat(
				core,
				[
					"background",
					"fill",
					"noFill",
					"stroke",
					"noStroke",
					"line",
					"rect",
					"circle",
					"ellipse",
					"polygon",
					"text",
					"forward",
					"back",
					"turn",
					"penUp",
					"penDown",
					"goto",
					"mouseX",
					"mouseY",
					"keyIsDown",
					"onClick",
					"onCollect",
				],
			)
		}
	}

	## Every name node gives a program that the program doesn't declare: the
	## own properties of node 22's `globalThis` (`Object.getOwnPropertyNames`,
	## printed by a script file, not `node -e`, which adds its modules) and the
	## names node's module wrapper declares. A name declared nowhere and not on
	## this list is one node throws a ReferenceError for, and whose `typeof` is
	## "undefined"; one on it is a builtin, which the subset refuses by name
	## where `global_names_of` doesn't hold it.
	node_global_names : List(Str)
	node_global_names = [
		# The module wrapper's.
		"require",
		"module",
		"exports",
		"__dirname",
		"__filename",
		# `globalThis`'s own properties.
		"AbortController",
		"AbortSignal",
		"AggregateError",
		"Array",
		"ArrayBuffer",
		"Atomics",
		"BigInt",
		"BigInt64Array",
		"BigUint64Array",
		"Blob",
		"Boolean",
		"BroadcastChannel",
		"Buffer",
		"ByteLengthQueuingStrategy",
		"CompressionStream",
		"CountQueuingStrategy",
		"Crypto",
		"CryptoKey",
		"CustomEvent",
		"DOMException",
		"DataView",
		"Date",
		"DecompressionStream",
		"Error",
		"EvalError",
		"Event",
		"EventTarget",
		"File",
		"FinalizationRegistry",
		"Float32Array",
		"Float64Array",
		"FormData",
		"Function",
		"Headers",
		"Infinity",
		"Int16Array",
		"Int32Array",
		"Int8Array",
		"Intl",
		"Iterator",
		"JSON",
		"Map",
		"Math",
		"MessageChannel",
		"MessageEvent",
		"MessagePort",
		"NaN",
		"Navigator",
		"Number",
		"Object",
		"Performance",
		"PerformanceEntry",
		"PerformanceMark",
		"PerformanceMeasure",
		"PerformanceObserver",
		"PerformanceObserverEntryList",
		"PerformanceResourceTiming",
		"Promise",
		"Proxy",
		"RangeError",
		"ReadableByteStreamController",
		"ReadableStream",
		"ReadableStreamBYOBReader",
		"ReadableStreamBYOBRequest",
		"ReadableStreamDefaultController",
		"ReadableStreamDefaultReader",
		"ReferenceError",
		"Reflect",
		"RegExp",
		"Request",
		"Response",
		"Set",
		"SharedArrayBuffer",
		"String",
		"SubtleCrypto",
		"Symbol",
		"SyntaxError",
		"TextDecoder",
		"TextDecoderStream",
		"TextEncoder",
		"TextEncoderStream",
		"TransformStream",
		"TransformStreamDefaultController",
		"TypeError",
		"URIError",
		"URL",
		"URLSearchParams",
		"Uint16Array",
		"Uint32Array",
		"Uint8Array",
		"Uint8ClampedArray",
		"WeakMap",
		"WeakRef",
		"WeakSet",
		"WebAssembly",
		"WebSocket",
		"WritableStream",
		"WritableStreamDefaultController",
		"WritableStreamDefaultWriter",
		"atob",
		"btoa",
		"clearImmediate",
		"clearInterval",
		"clearTimeout",
		"console",
		"crypto",
		"decodeURI",
		"decodeURIComponent",
		"encodeURI",
		"encodeURIComponent",
		"escape",
		"eval",
		"fetch",
		"global",
		"globalThis",
		"isFinite",
		"isNaN",
		"navigator",
		"parseFloat",
		"parseInt",
		"performance",
		"process",
		"queueMicrotask",
		"setImmediate",
		"setInterval",
		"setTimeout",
		"structuredClone",
		"undefined",
		"unescape",
	]

	## Whether node gives a program `name` without the program declaring it
	## (`node_global_names`).
	is_node_global : Str -> Bool
	is_node_global = |name| Ast.node_global_names.contains(name)

	## What a function is to a call. A class is a function that makes its
	## instances (`MakesInstances`), which console.log refuses to print, since
	## node prints `[class C]`. A class's method (`Method`) takes the receiver
	## as its first parameter, `this`: a method call passes the receiver
	## there, and any other call `undefined`, before the arguments
	## (ClassDesugaring's doc). Every other function is `Ordinary`.
	Form : [Ordinary, MakesInstances, Method]

	FunctionDefinition : {
		name : Str,
		# The names the parameters bind, in order.
		parameters : List(Str),
		binding : Ast.ParameterBinding,
		# The call's scope: the parameters, then what the body declares.
		names : List(Str),
		statements : List(Ast.Statement),
		capture : Ast.Capture,
		form : Ast.Form,
		at : Ast.Where,
	}

	## How a call's arguments reach its parameters: each to the parameter in
	## its place, when every parameter is a plain name (`Plain`), or through
	## the patterns, the defaults and the rest parameter (`Patterned`).
	ParameterBinding : [Plain, Patterned({ items : List(Ast.Parameter), rest : Ast.Rest })]

	Parameter : { pattern : Ast.Pattern, default : Ast.Default }

	## How a declaration binds: `let`, `const`, or a named function
	## expression's own name (Parser's `function_expression`), a constant
	## whose every write Compile refuses, since node ignores one.
	Binding : [Let, Const, SelfName]

	Declarator : {
		pattern : Ast.Pattern,
		init : Ast.Init,
		at : Ast.Where,
	}

	Init : [Initialized(Ast.Expression), Uninitialized]

	Block : {
		statements : List(Ast.Statement),
		scoping : Ast.Scoping,
		capture : Ast.Capture,
	}

	## A `while` or a `do ... while`, its test before each pass or after.
	WhileLoop : {
		test : Ast.Expression,
		body : Ast.Statement,
		order : [TestFirst, TestAfter],
		labels : List(U64),
	}

	## Which statement a `break` or a `continue` leaves: the innermost loop
	## (or, for a `break`, `switch`), or the one with that label. A label is
	## named by its number, how many labels enclose it in its function, never
	## by its text: a `Flow` holding no string is small to hand back from every
	## statement, and JavaScript refuses a label inside another of its name.
	Label : [Unlabelled, Named(U64)]

	# A C-form `for`. Its `init` is a declaration, an expression or empty,
	# and its own scope holds what the declaration declares. Like each loop,
	# it holds the labels written before it (`outer: for`), which a labelled
	# `break` or `continue` names.
	ForLoop : {
		labels : List(U64),
		# What `init` declares, the loop's scope.
		names : List(Str),
		init : Ast.Statement,
		test : Ast.Test,
		update : Ast.Updater,
		body : Ast.Statement,
		capture : Ast.Capture,
	}

	Test : [Tested(Ast.Expression), Always]

	Updater : [Updated(Ast.Expression), NoUpdate]

	ForOfLoop : {
		labels : List(U64),
		binding : Ast.Binding,
		pattern : Ast.Pattern,
		# What `pattern` declares, the scope of each pass.
		names : List(Str),
		iterable : Ast.Expression,
		body : Ast.Statement,
		capture : Ast.Capture,
		at : Ast.Where,
	}

	Statement := [
		Expression(Ast.Expression),
		Declare(Ast.Binding, List(Ast.Declarator)),
		FunctionDeclaration(Box(Ast.FunctionDefinition), Ast.Slot),
		If(Ast.Expression, Ast.Statement, Ast.Statement),
		While(Ast.WhileLoop),
		For(Ast.ForLoop),
		ForOf(Ast.ForOfLoop),
		BlockStatement(Ast.Block),
		Return(Ast.Expression),
		Throw(Ast.Expression, Ast.Where),
		Try(Ast.TryStatement),
		Switch(Ast.SwitchStatement),
		Break(Ast.Label),
		Continue(Ast.Label),
		# A statement other than a loop with a label, which a labelled `break`
		# inside it leaves.
		Labelled(U64, Ast.Statement),
		Empty,
	].{

		## Two statements are one when every part is equal, places included
		## (Expression's `is_eq` says why places count, and why there is no
		## catch-all arm).
		is_eq : Ast.Statement, Ast.Statement -> Bool
		is_eq = |one, other| match (one, other) {
			(Expression(x), Expression(y)) => x == y
			(Declare(x1, x2), Declare(y1, y2)) => (x1, x2) == (y1, y2)
			(FunctionDeclaration(x1, x2), FunctionDeclaration(y1, y2)) =>
				Box.unbox(x1) == Box.unbox(y1) and x2 == y2
			(If(x1, x2, x3), If(y1, y2, y3)) => (x1, x2, x3) == (y1, y2, y3)
			(While(x), While(y)) => x == y
			(For(x), For(y)) => x == y
			(ForOf(x), ForOf(y)) => x == y
			(BlockStatement(x), BlockStatement(y)) => x == y
			(Return(x), Return(y)) => x == y
			(Throw(x1, x2), Throw(y1, y2)) => (x1, x2) == (y1, y2)
			(Try(x), Try(y)) => x == y
			(Switch(x), Switch(y)) => x == y
			(Break(x), Break(y)) => x == y
			(Continue(x), Continue(y)) => x == y
			(Labelled(x1, x2), Labelled(y1, y2)) => (x1, x2) == (y1, y2)
			(Empty, Empty) => True
			(Expression(_), _) => False
			(Declare(_, _), _) => False
			(FunctionDeclaration(_, _), _) => False
			(If(_, _, _), _) => False
			(While(_), _) => False
			(For(_), _) => False
			(ForOf(_), _) => False
			(BlockStatement(_), _) => False
			(Return(_), _) => False
			(Throw(_, _), _) => False
			(Try(_), _) => False
			(Switch(_), _) => False
			(Break(_), _) => False
			(Continue(_), _) => False
			(Labelled(_, _), _) => False
			(Empty, _) => False
		}
	}

	TryStatement : {
		block : Ast.Block,
		handler : [Caught(Ast.CatchClause), Uncaught],
		finalizer : [Finally(Ast.Block), NoFinally],
	}

	## A `catch` and what it binds the value thrown to: a name or a pattern,
	## in a scope of its own around the block (`names`), or nothing.
	CatchClause : {
		parameter : [Bound(Ast.Pattern), Unbound],
		names : List(Str),
		body : Ast.Block,
		capture : Ast.Capture,
		at : Ast.Where,
	}

	## A `switch`: the value it compares, its cases in order, and the one
	## scope all their statements share.
	SwitchStatement : {
		discriminant : Ast.Expression,
		cases : List(Ast.Case),
		scoping : Ast.Scoping,
		capture : Ast.Capture,
	}

	Case : { test : [Matches(Ast.Expression), Otherwise], statements : List(Ast.Statement) }

	Program : Ast.Block
}

## Two expressions are one when every part is equal, places included: a
## different operand, a different place or a different variant makes two.
expect {
	here = { line: 1, column: 1 }
	elsewhere = { line: 2, column: 1 }
	sum : Ast.Where, F64 -> Ast.Expression
	sum = |at, right| {
		slot = Local({ hops: 0, index: 0 })
		left = Name("a", slot, at)
		literal = Number(right, Integer)
		Binary(Add, left, literal, at)
	}
	same = sum(here, 1.0) == sum(here, 1.0)
	other_operand = sum(here, 1.0) != sum(here, 2.0)
	other_place = sum(here, 1.0) != sum(elsewhere, 1.0)
	same and other_operand and other_place and sum(here, 1.0) != Number(1.0, Integer)
}

## A function literal compares by its definition, its statements included.
expect {
	function_of : List(Ast.Statement) -> Ast.Expression
	function_of = |statements| {
		definition = {
			name: "f",
			parameters: [],
			binding: Plain,
			names: [],
			statements,
			capture: CapturesNothing,
			form: Ordinary,
			at: { line: 1, column: 1 },
		}
		Function(Box.box(definition))
	}
	one_literal = Number(1.0, Integer)
	one = function_of([Return(one_literal)])
	one == function_of([Return(one_literal)]) and one != function_of([Return(Number(2.0, Integer))])
}

## Two patterns are one when their names, places and defaults are equal.
expect {
	here = { line: 1, column: 1 }
	object_of : Ast.Default -> Ast.Pattern
	object_of = |default| {
		property = {
			key: "x",
			pattern: Leaf(ToName("x", Unresolved, here)),
			default,
		}
		ObjectPattern([property], NoRest)
	}
	same = object_of(NoDefault) == object_of(NoDefault)
	same and object_of(NoDefault) != object_of(Defaulted(Number(1.0, Integer)))
}

## Two targets are one when their names, slots and places are equal.
expect {
	here = { line: 1, column: 1 }
	named : Ast.Slot -> Ast.Target
	named = |slot| ToName("a", slot, here)
	same = named(Unresolved) == named(Unresolved)
	same and named(Unresolved) != named(Global(0)) and named(Unresolved) != ToMember(Null, "a")
}

## Two statements are one when every part is equal.
expect {
	test : Ast.Expression
	test = Boolean(True)
	returned = Return(Number(1.0, Integer))
	choice : Ast.Statement -> Ast.Statement
	choice = |otherwise| If(test, returned, otherwise)
	same = choice(Empty) == choice(Empty)
	breaks = Break(Unlabelled) != Break(Named(0))
	same and breaks and choice(Empty) != choice(Break(Unlabelled))
}
