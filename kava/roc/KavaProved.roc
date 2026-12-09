## This module holds what kava's types prove of a program in the kinds a
## backend lowers by, for js-x86 and js-to-wasm alike (each reads it through
## x86's LoweringBasics, `kava_signatures`, `kava_kinds` and
## `kava_integers`): each function's parameters, each operation's result,
## each binding's value and each captured name's, as a value's kind, and
## each trap (`traps`). It is their one home: both backends hand the
## analysis the same facts, an integer's range among them (KavaTypes'
## `integer_range`).
import js.Ast
import js.Lexer
import KavaFacts
import KavaProgram
import KavaTypes
import KavaTypingProved

KavaProved :: [].{

	## The kind of a value a type kava proves names: a `number`'s, an
	## integer type's (`Whole`, with the type's range), and a string's, a
	## boolean's, an array's (`Array`, with its item's type) and a record's
	## their kinds. Any other type (`bigint`, a class's instance) names none.
	Kind : [
		Number,
		Whole({ low : I64, high : I64 }),
		String,
		Boolean,
		Array(KavaProved.Item),
		Object,
	]

	## An array's item type, in kava's words (no backend's): a `number`, an
	## `i32`, an `i64`, a `boolean`, a `string`, an array of any item type
	## (`Array`), a record (`Object`), or a type that names no kind
	## (`Unkinded`: a `bigint`, a class's instance, a `Map`, a `Set`). A
	## backend picks the array's layout from it.
	Item : [Number, Whole32, Whole64, Boolean, String, Array, Object, Unkinded]

	## A trap kava found, as a backend lowers it (x86's LoweringBasics.Trap):
	## its place, its type and that type's range, what it checks, and checked
	## mode's messages (`KavaFacts.Trapped`).
	LoweredTrap : {
		at : Ast.Where,
		scalar : [Whole32, Whole64],
		range : { low : I64, high : I64 },
		kind : [Arithmetic, Remainder, Divided, Powered, Converted, Kept, Indexed, Stored, Missing],
		overflow : Str,
		zero : Str,
		negative : Str,
		before : Str,
		after : Str,
	}

	## Each trap kava found (KavaProgram.Read's `traps`), as `LoweredTrap` has
	## it.
	traps : List(KavaFacts.Trapped) -> List(KavaProved.LoweredTrap)
	traps = |found_traps| found_traps.map(lowered_trap)

	## A function's parameters as kava's type rules proved them
	## (`KavaTypingProved.Signature`), placed by its definition's `at`: each
	## parameter's kind (`kind_of_type`), `Err(NoKind)` where none is proved,
	## and its interval at entry where a proved `requires` narrows its
	## integer type's range (KavaContracts' `entry_ranges`), `Err(TypeOnly)`
	## where none does.
	KindedSignature : {
		at : Ast.Where,
		parameters : List(
			{
				name : Str,
				kind : Try(KavaProved.Kind, [NoKind]),
				required_range : Try({ low : I64, high : I64 }, [TypeOnly]),
			},
		),
	}

	## Each function's signature in a program read, as `KindedSignature`
	## places it, with the entry intervals its `required_ranges` carry.
	signatures : KavaProgram.Read -> List(KavaProved.KindedSignature)
	signatures = |read|
		read.typing.signatures.to_list().map(
			|(at, { name: _, parameters, result: _ })| {
				narrowed = read.required_ranges.get(at) ?? Dict.empty()
				proved = parameters.map(
					|{ name, proof }| {
						kind = match proof {
							Proved(shape) => kind_of_type(shape)
							Unknown => Err(NoKind)
						}
						required_range = match narrowed.get(name) {
							Ok(range) => Ok(range)
							Err(_) => Err(TypeOnly)
						}
						{ name, kind, required_range }
					},
				)
				{ at, parameters: proved }
			},
		)

	## The kinds kava's types prove of the values a lowering can't name the
	## kinds of itself: each operation's, by its site; each binding's, by its
	## declaring place, which is a `for ... of`'s too when its item is a plain
	## name (the parser places the loop at its pattern); and each cell's, by
	## its name, when the program declares the name once (no other scope
	## lists it, `block_names`), so every read of the name reads that
	## declaration. A type that names no kind says nothing.
	kinds : Ast.Program,
	{
		typing : KavaTypingProved.Proved,
		tokens : List(
			{
				kind : Lexer.TokenKind,
				line : U64,
				column : U64,
				before : Lexer.Break,
				start : U64,
				end : U64,
			},
		),
	} -> {
		operations : Dict(KavaTypingProved.Site, KavaProved.Kind),
		bindings : Dict(Ast.Where, KavaProved.Kind),
		cells : Dict(Str, KavaProved.Kind),
	}
	kinds = |tree, { typing, tokens }| {
		var $operations = Dict.empty()
		for (site, shape) in typing.expressions.to_list() {
			match kind_of_type(shape) {
				Ok(kind) => {
					$operations = $operations.insert(site, kind)
				}
				Err(NoKind) => {}
			}
		}
		var $bindings = Dict.empty()
		for (at, shape) in typing.bindings.to_list() {
			match kind_of_type(shape) {
				Ok(kind) => {
					$bindings = $bindings.insert(at, kind)
				}
				Err(NoKind) => {}
			}
		}
		var $counts = Dict.empty()
		for name in block_names(tree) {
			count = match $counts.get(name) {
				Ok(before) => before + 1
				Err(_) => 1
			}
			$counts = $counts.insert(name, count)
		}
		var $cells = Dict.empty()
		for token in tokens {
			match token.kind {
				Name(word) if $counts.get(word) == Ok(1) =>
					match $bindings.get({ line: token.line, column: token.column }) {
						Ok(kind) => {
							$cells = $cells.insert(word, kind)
						}
						Err(_) => {}
					}
				_ => {}
			}
		}
		{
			operations: $operations,
			bindings: $bindings,
			cells: $cells,
		}
	}
}

## The kind a type kava proves names (`KavaProved.Kind`), or none.
kind_of_type : KavaTypes.Shape -> Try(KavaProved.Kind, [NoKind])
kind_of_type = |proved|
	match proved {
		Number => Ok(Number)
		Whole32 => Ok(Whole(KavaTypes.integer_range(Whole32)))
		Whole64 => Ok(Whole(KavaTypes.integer_range(Whole64)))
		Text => Ok(String)
		Boolean => Ok(Boolean)
		Items(item) => Ok(Array(item_of_type(item)))
		Record(_) => Ok(Object)
		Big | Instance(_) | Keyed(_, _) | Members(_) => Err(NoKind)
	}

## An array's item type, as `KavaProved.Item` names it.
item_of_type : KavaTypes.Shape -> KavaProved.Item
item_of_type = |item|
	match item {
		Number => Number
		Whole32 => Whole32
		Whole64 => Whole64
		Text => String
		Boolean => Boolean
		Items(_) => Array
		Record(_) => Object
		Big | Instance(_) | Keyed(_, _) | Members(_) => Unkinded
	}

## An array's kind keeps its item's type, in kava's words: each scalar
## its own, a nested array `Array`, a record `Object`, and a type naming
## no kind `Unkinded`.
expect {
	array_of = |item| kind_of_type(Items(item))
	array_of(Boolean) == Ok(Array(Boolean))
		and array_of(Whole32) == Ok(Array(Whole32))
		and array_of(Whole64) == Ok(Array(Whole64))
		and array_of(Number) == Ok(Array(Number))
		and array_of(Text) == Ok(Array(String))
		and array_of(Items(Boolean)) == Ok(Array(Array))
		and array_of(Record([("x", Number)])) == Ok(Array(Object))
		and array_of(Big) == Ok(Array(Unkinded))
		and array_of(Instance("Point")) == Ok(Array(Unkinded))
		and kind_of_type(Big) == Err(NoKind)
}

## A trap kava found, with its messages, as `LoweredTrap` has it.
lowered_trap : KavaFacts.Trapped -> KavaProved.LoweredTrap
lowered_trap = |
	{
		trap,
		overflow,
		zero,
		negative,
		before,
		after,
	},
| {
	kind = match trap.kind {
		Remainder | Compound("%=") => Remainder
		Divided | Floored => Divided
		Powered => Powered
		Converted(_) => Converted
		Kept | Wrapped => Kept
		Indexed => Indexed
		Stored => Stored
		Missing => Missing
		# Each kind named: a new one of kava's is a compile error here, never
		# lowered as another.
		Overflow | Negated | Compound(_) | Stepped(_, _) | Absolute => Arithmetic
	}
	scalar = if trap.scalar == Whole32 {
		Whole32
	} else {
		Whole64
	}
	{
		at: trap.at,
		scalar,
		range: KavaTypes.integer_range(scalar),
		kind,
		overflow,
		zero,
		negative,
		before,
		after,
	}
}

## Every name each scope of a block holds (the program's, for the whole
## program), a name once for each scope that holds it: the block's own,
## each function's (its parameters and what its body declares), each
## block's that declares, each `for`'s, each `for ... of`'s pass, each
## `catch`'s and each `switch`'s, as the parser lays them out (Ast's `EVERY
## SCOPE IS LAID OUT`).
block_names : Ast.Block -> List(Str)
block_names = |{ statements, scoping, capture: _ }| {
	own = match scoping {
		Scoped(names) => names
		Unscoped => []
	}
	statements_names(own, statements)
}

## `outer_names` and the names each statement's scopes hold.
statements_names : List(Str), List(Ast.Statement) -> List(Str)
statements_names = |outer_names, statements| {
	var $names = outer_names
	for statement in statements {
		$names = $names.concat(statement_names(statement))
	}
	$names
}

statement_names : Ast.Statement -> List(Str)
statement_names = |statement|
	match statement {
		Expression(expression) => expression_names(expression)
		Declare(_, declarators) => {
			var $names = []
			for declarator in declarators {
				from_init = match declarator.init {
					Initialized(expression) => expression_names(expression)
					Uninitialized => []
				}
				$names = joined_names([$names, pattern_names(declarator.pattern), from_init])
			}
			$names
		}
		FunctionDeclaration(definition, _) => function_names(Box.unbox(definition))
		If(test, yes, no) =>
			joined_names([
				expression_names(test),
				statement_names(yes),
				statement_names(no),
			])
		While(loop) => expression_names(loop.test).concat(statement_names(loop.body))
		For(loop) => {
			test = match loop.test {
				Tested(expression) => expression_names(expression)
				Always => []
			}
			update = match loop.update {
				Updated(expression) => expression_names(expression)
				NoUpdate => []
			}
			joined_names([
				loop.names,
				statement_names(loop.init),
				test,
				update,
				statement_names(loop.body),
			])
		}
		ForOf(loop) =>
			joined_names([
				loop.names,
				pattern_names(loop.pattern),
				expression_names(loop.iterable),
				statement_names(loop.body),
			])
		BlockStatement(block) => block_names(block)
		Return(expression) => expression_names(expression)
		Throw(expression, _) => expression_names(expression)
		Try({ block, handler, finalizer }) => {
			caught = match handler {
				Caught(clause) => {
					bound = match clause.parameter {
						Bound(pattern) => pattern_names(pattern)
						Unbound => []
					}
					joined_names([clause.names, bound, block_names(clause.body)])
				}
				Uncaught => []
			}
			finished = match finalizer {
				Finally(last) => block_names(last)
				NoFinally => []
			}
			joined_names([block_names(block), caught, finished])
		}
		Switch({ discriminant, cases, scoping, capture: _ }) => {
			own = match scoping {
				Scoped(names) => names
				Unscoped => []
			}
			var $names = own.concat(expression_names(discriminant))
			for { test, statements } in cases {
				tested = match test {
					Matches(expression) => expression_names(expression)
					Otherwise => []
				}
				$names = statements_names($names.concat(tested), statements)
			}
			$names
		}
		Labelled(_, inner) => statement_names(inner)
		Break(_) | Continue(_) | Empty => []
	}

function_names : Ast.FunctionDefinition -> List(Str)
function_names = |definition| {
	# A parameter's own default is refused (KavaRules.defaults_held); the
	# defaults inside its pattern are `pattern_names`'.
	patterned = match definition.binding {
		Plain => []
		Patterned({ items, rest }) => {
			var $names = rest_names(rest)
			for { pattern, default: _ } in items {
				$names = joined_names([$names, pattern_names(pattern)])
			}
			$names
		}
	}
	statements_names(definition.names.concat(patterned), definition.statements)
}

## The names the scopes inside a pattern's defaults hold (its own names are
## its scope's, listed there).
pattern_names : Ast.Pattern -> List(Str)
pattern_names = |pattern|
	match pattern {
		Leaf(target) => target_names(target)
		ArrayPattern(items, rest) => {
			var $names = rest_names(rest)
			for item in items {
				match item {
					Item(inner, default) => {
						from_inner = pattern_names(inner)
						$names = joined_names([$names, from_inner, default_names(default)])
					}
					Hole => {}
				}
			}
			$names
		}
		ObjectPattern(properties, rest) => {
			var $names = rest_names(rest)
			for { key: _, pattern: inner, default } in properties {
				$names = joined_names([$names, pattern_names(inner), default_names(default)])
			}
			$names
		}
	}

default_names : Ast.Default -> List(Str)
default_names = |default|
	match default {
		Defaulted(expression) => expression_names(expression)
		NoDefault => []
	}

rest_names : Ast.Rest -> List(Str)
rest_names = |rest|
	match rest {
		RestOf(inner) => pattern_names(inner)
		NoRest => []
	}

target_names : Ast.Target -> List(Str)
target_names = |target|
	match target {
		ToName(_, _, _) => []
		ToMember(object, _) => expression_names(object)
		ToIndex(object, key) => expression_names(object).concat(expression_names(key))
	}

## The lists' names, one after another.
joined_names : List(List(Str)) -> List(Str)
joined_names = |lists| {
	var $names = []
	for list in lists {
		$names = $names.concat(list)
	}
	$names
}

elements_names : List(Ast.Element) -> List(Str)
elements_names = |elements| {
	var $names = []
	for element in elements {
		inner = match element {
			Single(expression) => expression
			Spread(expression, _) => expression
		}
		$names = $names.concat(expression_names(inner))
	}
	$names
}

expression_names : Ast.Expression -> List(Str)
expression_names = |expression|
	match expression {
		Number(_, _) | Text(_) | Boolean(_) | Null | Undefined | Name(_, _, _) => []
		Template(_, parts, _) => elements_names(parts.map(|part| Single(part)))
		ArrayLit(elements, _) => elements_names(elements)
		ObjectLit(parts) =>
			elements_names(
				parts.map(
					|part|
						match part {
							Field(property) => Single(property.value)
							Spread(inner, at) => Spread(inner, at)
						},
				),
			)
		Unary(_, inner, _) => expression_names(inner)
		Binary(_, left, right, _) => expression_names(left).concat(expression_names(right))
		Logical(_, left, right) => expression_names(left).concat(expression_names(right))
		Conditional(test, yes, no) =>
			joined_names([
				expression_names(test),
				expression_names(yes),
				expression_names(no),
			])
		Assign(target, _, value, _) => target_names(target).concat(expression_names(value))
		Update(target, _, _, _) => target_names(target)
		Member(object, _, _) | OptionalMember(object, _, _) => expression_names(object)
		Index(object, key, _) | OptionalIndex(object, key, _) =>
			expression_names(object).concat(expression_names(key))
		Call(callee, arguments, _) => expression_names(callee).concat(elements_names(arguments))
		OptionalCall(callee, arguments, _) | New(callee, arguments, _) =>
			expression_names(callee).concat(elements_names(arguments))
		Chain(inner) => expression_names(inner)
		Function(definition) => function_names(Box.unbox(definition))
		Destructure(pattern, value, _) => pattern_names(pattern).concat(expression_names(value))
		Instance(_, inner) => expression_names(inner)
		InstanceOf(value, class, _, _) => expression_names(value).concat(expression_names(class))
	}
