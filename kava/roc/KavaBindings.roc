## This module holds what the static cost check (KavaCostCheck) knows of a
## program's names, read from the subset's own tree once Resolve has placed
## every name (Ast.Slot): which variable each name written stands for, by
## its place, and every value each variable is given. A name is never
## matched by its spelling: a nested function's or a block's `ys` is
## another variable than the parameter `ys`, whatever it is called.
##
## The scopes are counted as Resolve counts them, one for one: the
## program's, a `Scoped` block's, a C-form `for`'s, a `for ... of` pass's,
## a `catch`'s, a `switch`'s and a call's, each numbered as the walk meets
## it, with the scope it sits in.
import js.Ast
import js.Parser

KavaBindings :: [].{

	## A variable, by the scope it lives in (numbered as the walk meets
	## scopes) and its place there (Resolve's).
	Variable : { scope : U64, index : U64 }

	## What a name written stands for: a variable the program declares, or
	## a name it doesn't (a builtin, `Infinity`, or one declared nowhere).
	NamePlace : [Bound(KavaBindings.Variable), Free(Str)]

	## One value a variable is given, and the line it is given at: a plain
	## value (`=`, a declaration's, `&&=`, `||=` and `??=`), whose size
	## the check traces, or a write it can't trace (`+=`, `++`, a
	## destructuring), with the places of the names its value reads and
	## why it can't be traced.
	VariableWrite : { assigned : [Given(Ast.Expression), Mixed(List(Ast.Where), Str)], line : U64 }

	## A variable's name, whether it is a function's parameter, and its
	## writes.
	VariableFacts : {
		name : Str,
		origin : [Parameter, Local],
		writes : List(KavaBindings.VariableWrite),
	}

	## A function, by its tree's place (the `function` keyword's, or the
	## arrow's), its name, its scope and its parameters' names in order.
	FunctionScope : {
		at : Ast.Where,
		name : Str,
		serial : U64,
		parameters : List(Str),
	}

	Bindings : {
		at : Dict(Ast.Where, KavaBindings.NamePlace),
		facts : Dict(KavaBindings.Variable, KavaBindings.VariableFacts),
		functions : List(KavaBindings.FunctionScope),
		# The variables a `function name(...)` declaration binds, its name's,
		# each with the name.
		declarations : Dict(KavaBindings.Variable, Str),
		# Each scope's enclosing scope, by number; the program's is 0.
		parents : Dict(U64, U64),
	}

	Gather : {
		bindings : KavaBindings.Bindings,
		scopes : List(U64),
		serial : U64,
	}

	## The bindings of a program's tree, Resolve's slots read once.
	of : Ast.Program -> KavaBindings.Bindings
	of = |tree| {
		start = {
			bindings: {
				at: Dict.empty(),
				facts: Dict.empty(),
				functions: [],
				declarations: Dict.empty(),
				parents: Dict.empty(),
			},
			scopes: [0],
			serial: 0,
		}
		KavaBindings.block(start, tree).bindings
	}

	## Whether a variable is a declared function's own: the binding a
	## `function name(...)` declaration makes, never written again. A
	## parameter, a local, a pattern's or a loop's name is none, whatever it
	## is called.
	is_declared_function : KavaBindings.Bindings, KavaBindings.Variable -> Bool
	is_declared_function = |bindings, variable| {
		is_declared = bindings.declarations.contains(variable)
		is_declared and KavaBindings.facts_of(bindings, variable).writes.is_empty()
	}

	## The place a name written at `where` stands for; a name the tree
	## doesn't hold there is free.
	place_at : KavaBindings.Bindings, { at : Ast.Where, name : Str } -> KavaBindings.NamePlace
	place_at = |bindings, { at, name }| bindings.at.get(at) ?? Free(name)

	## A variable's facts; one never written is a local with none.
	facts_of : KavaBindings.Bindings, KavaBindings.Variable -> KavaBindings.VariableFacts
	facts_of = |bindings, variable| bindings.facts.get(variable) ?? {
		name: "",
		origin: Local,
		writes: [],
	}

	## Whether scope `inner` is `outer` or inside it.
	is_inside : KavaBindings.Bindings, { inner : U64, outer : U64 } -> Bool
	is_inside = |bindings, { inner, outer }| {
		var $at = inner
		var $steps = 0
		while $at != outer and $at != 0 and $steps < bindings.parents.len() + 1 {
			why = "KavaBindings.is_inside: every scope but the program's has a parent"
			$at = bindings.parents.get($at) ?? crash why
			$steps = $steps + 1
		}
		$at == outer
	}

	# ---- the walk --------------------------------------------------------------

	enter_scope : KavaBindings.Gather -> (KavaBindings.Gather, U64)
	enter_scope = |walk| {
		serial = walk.serial + 1
		why = "KavaBindings.enter_scope: the walk starts in the program's scope"
		outer = walk.scopes.last() ?? crash why
		bindings = { ..walk.bindings, parents: walk.bindings.parents.insert(serial, outer) }
		({ bindings, scopes: walk.scopes.append(serial), serial }, serial)
	}

	left : KavaBindings.Gather, List(U64) -> KavaBindings.Gather
	left = |walk, scopes| { ..walk, scopes }

	variable_of : KavaBindings.Gather, Ast.Slot -> Try(KavaBindings.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaBindings.variable_of: a scope among the walk's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	## The walk with a name written at `where` placed.
	place_name : KavaBindings.Gather,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	} -> KavaBindings.Gather
	place_name = |walk, { name, slot, at }| {
		place = match KavaBindings.variable_of(walk, slot) {
			Ok(variable) => Bound(variable)
			Err(Unplaced) => Free(name)
		}
		{ ..walk, bindings: { ..walk.bindings, at: walk.bindings.at.insert(at, place) } }
	}

	## The walk with a write of the variable a name at `where` stands for.
	record_write : KavaBindings.Gather,
	{
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			Bare,
		],
	} -> KavaBindings.Gather
	record_write = |walk, { name, slot, at, write }| {
		placed = KavaBindings.place_name(walk, { name, slot, at })
		match KavaBindings.variable_of(walk, slot) {
			Ok(variable) => {
				before = placed.bindings.facts.get(variable) ?? { name, origin: Local, writes: [] }
				writes = match write {
					Given(value) => before.writes.append({ assigned: Given(value), line: at.line })
					Mixed(places, why) => before.writes.append({
						assigned: Mixed(places, why),
						line: at.line,
					})
					Bare => before.writes
				}
				facts = placed.bindings.facts.insert(variable, { ..before, writes })
				{ ..placed, bindings: { ..placed.bindings, facts } }
			}
			Err(Unplaced) => placed
		}
	}

	## The walk over an expression, and the places of the names it reads.
	read_places : KavaBindings.Gather, Ast.Expression -> (KavaBindings.Gather, List(Ast.Where))
	read_places = |walk, tree| {
		inner = KavaBindings.expression(
			{ ..walk, bindings: { ..walk.bindings, at: Dict.empty() } },
			tree,
		)
		var $at = walk.bindings.at
		for entry in inner.bindings.at.to_list() {
			$at = $at.insert(entry.0, entry.1)
		}
		places = inner.bindings.at.keys()
		({ ..inner, bindings: { ..inner.bindings, at: $at } }, places)
	}

	block : KavaBindings.Gather, Ast.Block -> KavaBindings.Gather
	block = |walk, tree_block| match tree_block.scoping {
		Scoped(_) => {
			outer = walk.scopes
			(inside, _) = KavaBindings.enter_scope(walk)
			KavaBindings.left(KavaBindings.statements(inside, tree_block.statements), outer)
		}
		Unscoped => KavaBindings.statements(walk, tree_block.statements)
	}

	statements : KavaBindings.Gather, List(Ast.Statement) -> KavaBindings.Gather
	statements = |walk, listed| {
		var $walk = walk
		for each in listed {
			$walk = KavaBindings.statement($walk, each)
		}
		$walk
	}

	function : KavaBindings.Gather, Ast.FunctionDefinition -> KavaBindings.Gather
	function = |walk, definition| {
		outer = walk.scopes
		(inside, serial) = KavaBindings.enter_scope(walk)
		var $facts = inside.bindings.facts
		var $index = 0
		for parameter in definition.parameters {
			$facts = $facts.insert(
				{ scope: serial, index: $index },
				{ name: parameter, origin: Parameter, writes: [] },
			)
			$index = $index + 1
		}
		scope = {
			at: definition.at,
			name: definition.name,
			serial,
			parameters: definition.parameters,
		}
		started = {
			..inside,
			bindings: {
				..inside.bindings,
				facts: $facts,
				functions: inside.bindings.functions.append(scope),
			},
		}
		bound = match definition.binding {
			Plain => started
			Patterned({ items, rest: rest_of }) => {
				var $walk = started
				for item in items {
					$walk = KavaBindings.pattern($walk, { pattern: item.pattern, write: Bare })
					$walk = KavaBindings.walk_default($walk, item.default)
				}
				KavaBindings.rest($walk, { rest: rest_of, write: Bare })
			}
		}
		KavaBindings.left(KavaBindings.statements(bound, definition.statements), outer)
	}

	walk_default : KavaBindings.Gather, Ast.Default -> KavaBindings.Gather
	walk_default = |walk, given| match given {
		Defaulted(tree) => KavaBindings.expression(walk, tree)
		NoDefault => walk
	}

	rest : KavaBindings.Gather,
	{
		rest : Ast.Rest,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			Bare,
		],
	} -> KavaBindings.Gather
	rest = |walk, { rest: given, write }| match given {
		RestOf(inner) => KavaBindings.pattern(walk, { pattern: inner, write })
		NoRest => walk
	}

	## The walk over a pattern, each name it binds or writes given `write`.
	pattern : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			Bare,
		],
	} -> KavaBindings.Gather
	pattern = |walk, { pattern: given, write }| match given {
		Leaf(ToName(name, slot, at)) => KavaBindings.record_write(walk, { name, slot, at, write })
		Leaf(ToMember(object, _)) => KavaBindings.expression(walk, object)
		Leaf(ToIndex(object, key)) => KavaBindings.expression(
			KavaBindings.expression(walk, object),
			key,
		)
		ArrayPattern(items, rest_of) => {
			var $walk = walk
			for item in items {
				match item {
					Item(inner, default) => {
						$walk = KavaBindings.pattern($walk, { pattern: inner, write })
						$walk = KavaBindings.walk_default($walk, default)
					}
					Hole => {}
				}
			}
			KavaBindings.rest($walk, { rest: rest_of, write })
		}
		ObjectPattern(properties, rest_of) => {
			var $walk = walk
			for property in properties {
				$walk = KavaBindings.pattern($walk, { pattern: property.pattern, write })
				$walk = KavaBindings.walk_default($walk, property.default)
			}
			KavaBindings.rest($walk, { rest: rest_of, write })
		}
	}

	## A value taken apart, a write of each name a pattern holds: no size
	## is traced through it.
	take_apart : KavaBindings.Gather,
	{
		pattern : Ast.Pattern,
		taken_from : Ast.Expression,
		line : U64,
	} -> KavaBindings.Gather
	take_apart = |walk, { pattern: taken, taken_from, line }| {
		(read, places) = KavaBindings.read_places(walk, taken_from)
		why = "is destructured at line ${line.to_str()}"
		KavaBindings.pattern(read, { pattern: taken, write: Mixed(places, why) })
	}

	statement : KavaBindings.Gather, Ast.Statement -> KavaBindings.Gather
	statement = |walk, given| match given {
		Expression(tree) => KavaBindings.expression(walk, tree)
		Declare(_, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = match (declarator.pattern, declarator.init) {
					(Leaf(_), Initialized(value)) => KavaBindings.pattern(
						KavaBindings.expression($walk, value),
						{ pattern: declarator.pattern, write: Given(value) },
					)
					(_, Initialized(value)) => KavaBindings.take_apart(
						$walk,
						{
							pattern: declarator.pattern,
							taken_from: value,
							line: declarator.at.line,
						},
					)
					(_, Uninitialized) => KavaBindings.pattern(
						$walk,
						{ pattern: declarator.pattern, write: Bare },
					)
				}
			}
			$walk
		}
		FunctionDeclaration(definition, slot) => {
			declared = match KavaBindings.variable_of(walk, slot) {
				Ok(variable) => walk.bindings.declarations.insert(variable, definition.unbox().name)
				Err(Unplaced) => walk.bindings.declarations
			}
			named = { ..walk, bindings: { ..walk.bindings, declarations: declared } }
			KavaBindings.function(named, definition.unbox())
		}
		If(test, yes, no) => KavaBindings.statement(
			KavaBindings.statement(KavaBindings.expression(walk, test), yes),
			no,
		)
		While(loop) => KavaBindings.statement(KavaBindings.expression(walk, loop.test), loop.body)
		For(loop) => {
			outer = walk.scopes
			(inside, _) = KavaBindings.enter_scope(walk)
			started = KavaBindings.statement(inside, loop.init)
			tested = match loop.test {
				Tested(tree) => KavaBindings.expression(started, tree)
				Always => started
			}
			updated = match loop.update {
				Updated(tree) => KavaBindings.expression(tested, tree)
				NoUpdate => tested
			}
			KavaBindings.left(KavaBindings.statement(updated, loop.body), outer)
		}
		ForOf(loop) => {
			outer = walk.scopes
			iterated = KavaBindings.expression(walk, loop.iterable)
			(inside, _) = KavaBindings.enter_scope(iterated)
			# Each item is fresh: the known-open nested arrays.
			bound = KavaBindings.pattern(inside, { pattern: loop.pattern, write: Bare })
			KavaBindings.left(KavaBindings.statement(bound, loop.body), outer)
		}
		BlockStatement(tree_block) => KavaBindings.block(walk, tree_block)
		Return(tree) => KavaBindings.expression(walk, tree)
		Throw(tree, _) => KavaBindings.expression(walk, tree)
		Switch(switch) => {
			outer = walk.scopes
			compared = KavaBindings.expression(walk, switch.discriminant)
			inside = match switch.scoping {
				Scoped(_) => KavaBindings.enter_scope(compared).0
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(tree) => KavaBindings.expression($walk, tree)
					Otherwise => $walk
				}
				$walk = KavaBindings.statements($walk, each.statements)
			}
			KavaBindings.left($walk, outer)
		}
		Try({ block: tried, handler, finalizer }) => {
			after_try = KavaBindings.block(walk, tried)
			caught = match handler {
				Caught(clause) => {
					outer = after_try.scopes
					inside = match clause.parameter {
						Bound(bound) => KavaBindings.pattern(
							KavaBindings.enter_scope(after_try).0,
							{ pattern: bound, write: Bare },
						)
						Unbound => after_try
					}
					KavaBindings.left(KavaBindings.block(inside, clause.body), outer)
				}
				Uncaught => after_try
			}
			match finalizer {
				Finally(final_block) => KavaBindings.block(caught, final_block)
				NoFinally => caught
			}
		}
		Break(_) => walk
		Continue(_) => walk
		Labelled(_, body) => KavaBindings.statement(walk, body)
		Empty => walk
	}

	expressions : KavaBindings.Gather, List(Ast.Expression) -> KavaBindings.Gather
	expressions = |walk, trees| {
		var $walk = walk
		for tree in trees {
			$walk = KavaBindings.expression($walk, tree)
		}
		$walk
	}

	elements : KavaBindings.Gather, List(Ast.Element) -> KavaBindings.Gather
	elements = |walk, items| {
		var $walk = walk
		for item in items {
			$walk = match item {
				Single(tree) => KavaBindings.expression($walk, tree)
				Spread(tree, _) => KavaBindings.expression($walk, tree)
			}
		}
		$walk
	}

	## The walk over a target an assignment or an update writes.
	target : KavaBindings.Gather,
	{
		target : Ast.Target,
		write : [
			Given(Ast.Expression),
			Mixed(List(Ast.Where), Str),
			Bare,
		],
	} -> KavaBindings.Gather
	target = |walk, { target: assigned, write }| match assigned {
		ToName(name, slot, at) => KavaBindings.record_write(walk, { name, slot, at, write })
		ToMember(object, _) => KavaBindings.expression(walk, object)
		ToIndex(object, key) => KavaBindings.expression(KavaBindings.expression(walk, object), key)
	}

	expression : KavaBindings.Gather, Ast.Expression -> KavaBindings.Gather
	expression = |walk, tree| match tree {
		Number(_) => walk
		Text(_) => walk
		Boolean(_) => walk
		Null => walk
		Undefined => walk
		Template(_, parts) => KavaBindings.expressions(walk, parts)
		Name(name, slot, at) => KavaBindings.place_name(walk, { name, slot, at })
		ArrayLit(items) => KavaBindings.elements(walk, items)
		ObjectLit(parts) => {
			var $walk = walk
			for part in parts {
				$walk = match part {
					Field(property) => KavaBindings.expression($walk, property.value)
					Spread(spread, _) => KavaBindings.expression($walk, spread)
				}
			}
			$walk
		}
		Unary(_, operand, _) => KavaBindings.expression(walk, operand)
		Binary(_, left_side, right_side, _) => KavaBindings.expressions(
			walk,
			[left_side, right_side],
		)
		Logical(_, left_side, right_side) => KavaBindings.expressions(walk, [left_side, right_side])
		Conditional(test, yes, no) => KavaBindings.expressions(walk, [test, yes, no])
		Assign(assigned, operator, value, at) => {
			match operator {
				Set => KavaBindings.target(
					KavaBindings.expression(walk, value),
					{ target: assigned, write: Given(value) },
				)
				Logically(_) => KavaBindings.target(
					KavaBindings.expression(walk, value),
					{ target: assigned, write: Given(value) },
				)
				Combine(combined) => {
					(read, places) = KavaBindings.read_places(walk, value)
					spelled = KavaBindings.operator_text(combined)
					why = "is written by `${spelled}=` at line ${at.line.to_str()}"
					KavaBindings.target(read, { target: assigned, write: Mixed(places, why) })
				}
			}
		}
		Update(assigned, step, _, at) => {
			spelled = match step {
				Increment => "++"
				Decrement => "--"
			}
			why = "is written by `${spelled}` at line ${at.line.to_str()}"
			KavaBindings.target(walk, { target: assigned, write: Mixed([], why) })
		}
		Member(object, _, _) => KavaBindings.expression(walk, object)
		Index(object, key, _) => KavaBindings.expressions(walk, [object, key])
		Call(callee, arguments, _) => KavaBindings.elements(
			KavaBindings.expression(walk, callee),
			arguments,
		)
		OptionalMember(object, _, _) => KavaBindings.expression(walk, object)
		OptionalIndex(object, key, _) => KavaBindings.expressions(walk, [object, key])
		OptionalCall(callee, arguments, _) => KavaBindings.elements(
			KavaBindings.expression(walk, callee),
			arguments,
		)
		Chain(chain) => KavaBindings.expression(walk, chain)
		Function(definition) => KavaBindings.function(walk, definition.unbox())
		Destructure(assigned, value, at) => KavaBindings.take_apart(
			walk,
			{
				pattern: assigned,
				taken_from: value,
				line: at.line,
			},
		)
		New(callee, arguments, _) => KavaBindings.elements(
			KavaBindings.expression(walk, callee),
			arguments,
		)
		Instance(_, methods) => KavaBindings.expression(walk, methods)
		InstanceOf(value, class, _, _) => KavaBindings.expressions(walk, [value, class])
	}

	## A compound assignment's operator as the program spells it, less its
	## `=`.
	operator_text : Ast.BinaryOperator -> Str
	operator_text = |operator| match operator {
		Add => "+"
		Subtract => "-"
		Multiply => "*"
		Divide => "/"
		Remainder => "%"
		Power => "**"
		BitAnd => "&"
		BitOr => "|"
		BitExclusiveOr => "^"
		ShiftLeft => "<<"
		ShiftRight => ">>"
		ShiftRightUnsigned => ">>>"
		_ => crash "KavaBindings.operator_text: no compound assignment combines by a comparison"
	}

	## The names a value's size comes from, when the value is one of the
	## shapes that keep it: a name (`ys`), its length (`ys.length`), a copy
	## no longer than it (`ys.slice(...)`, `ys.map(...)`, `ys.filter(...)`),
	## the value of a plain assignment (`a = zs = ys`), or a sum or
	## difference of those and numbers. Any other value is fresh.
	sources : Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Fresh],
	)
	sources = |tree| match tree {
		Name(name, _, at) => Ok([{ at, name, lengthed: False }])
		Member(
			Name(name, _, at),
			"length",
			_,
		) => Ok([{ at, name, lengthed: True }])
		Call(
			Member(
				Name(name, _, at),
				method,
				_,
			),
			_,
			_,
		) if ["slice", "map", "filter"].contains(method) => {
			Ok([{ at, name, lengthed: False }])
		}
		Assign(_, Set, value, _) => KavaBindings.sources(value)
		Assign(_, Logically(_), value, _) => KavaBindings.sources(value)
		Binary(Add, left_side, right_side, _) => KavaBindings.sum_sources(left_side, right_side)
		Binary(
			Subtract,
			left_side,
			right_side,
			_,
		) => KavaBindings.sum_sources(left_side, right_side)
		_ => Err(Fresh)
	}

	sum_sources : Ast.Expression,
	Ast.Expression -> Try(
		List(
			{
				at : Ast.Where,
				name : Str,
				lengthed : Bool,
			},
		),
		[Fresh],
	)
	sum_sources = |left_side, right_side| {
		left_found = KavaBindings.sources(left_side) ?? []
		right_found = KavaBindings.sources(right_side) ?? []
		found = left_found.concat(right_found)
		if found.is_empty() {
			Err(Fresh)
		} else {
			Ok(found)
		}
	}

	## A name is its variable, never its spelling: the loop's `ys` is the
	## parameter, which the nested function's own `ys` doesn't hide, and its
	## declaration's value is written to that inner `ys` alone.
	expect {
		text = Str.join_with(
			[
				"function f(ys) {",
				"  function g() {",
				"    const ys = [];",
				"    return ys;",
				"  }",
				"  for (const y of ys) g();",
				"}",
			],
			"\n",
		)
		bindings = match Parser.program_of(text, Core) {
			Ok(tree) => KavaBindings.of(tree)
			Err(_) => crash "KavaBindings: the expect's program parses"
		}
		loop_ys = KavaBindings.place_at(bindings, { at: { line: 6, column: 19 }, name: "ys" })
		inner_ys = KavaBindings.place_at(bindings, { at: { line: 3, column: 11 }, name: "ys" })
		match (loop_ys, inner_ys) {
			(Bound(outer), Bound(inner)) => {
				parameter = KavaBindings.facts_of(bindings, outer)
				local = KavaBindings.facts_of(bindings, inner)
				outer != inner and parameter.origin == Parameter and local.writes.len() == 1
			}
			_ => False
		}
	}

	## A variable's key, the same for the same variable.
	key_of : KavaBindings.Variable -> Str
	key_of = |variable| "${variable.scope.to_str()}.${variable.index.to_str()}"

	## Whether a variable holds a number: it is given a value, and each value
	## it is given plainly is a number (`0`, `xs.length`, a sum of numbers, a
	## difference, a local that holds one); never a string, whose growing
	## costs its length.
	is_numeric : KavaBindings.Bindings, KavaBindings.Variable -> Bool
	is_numeric = |bindings, variable| KavaBindings.numeric_variable(
		bindings,
		{ variable, seen: Set.empty() },
	)

	numeric_variable : KavaBindings.Bindings,
	{
		variable : KavaBindings.Variable,
		seen : Set(Str),
	} -> Bool
	numeric_variable = |bindings, { variable, seen }| {
		key = KavaBindings.key_of(variable)
		if seen.contains(key) {
			return True
		}
		inner = seen.insert(key)
		var $values = []
		for write in KavaBindings.facts_of(bindings, variable).writes {
			match write.assigned {
				Given(value) => {
					$values = $values.append(value)
				}
				Mixed(_, _) => {}
			}
		}
		!$values.is_empty() and $values.all(
			|value| KavaBindings.numeric_value(bindings, { given: value, seen: inner }),
		)
	}

	## Whether a value is a number (`numeric_value`).
	is_numeric_value : KavaBindings.Bindings, Ast.Expression -> Bool
	is_numeric_value = |bindings, given| KavaBindings.numeric_value(
		bindings,
		{ given, seen: Set.empty() },
	)

	numeric_value : KavaBindings.Bindings, { given : Ast.Expression, seen : Set(Str) } -> Bool
	numeric_value = |bindings, { given, seen }| match given {
		Number(_) => True
		Member(_, "length", _) => True
		Unary(Negate, operand, _) => KavaBindings.numeric_value(bindings, { given: operand, seen })
		Binary(Add, left_side, right_side, _) => {
			is_left = KavaBindings.numeric_value(bindings, { given: left_side, seen })
			is_left and KavaBindings.numeric_value(bindings, { given: right_side, seen })
		}
		Binary(_, _, _, _) => True
		Name(name, _, at) => match KavaBindings.place_at(bindings, { at, name }) {
			Bound(variable) => KavaBindings.numeric_variable(bindings, { variable, seen })
			Free(_) => False
		}
		_ => False
	}

	## The places of every name an expression reads, at any depth, the
	## bodies of the functions written in it included.
	places_in : Ast.Expression -> List(Ast.Where)
	places_in = |tree| {
		start = {
			bindings: {
				at: Dict.empty(),
				facts: Dict.empty(),
				functions: [],
				declarations: Dict.empty(),
				parents: Dict.empty(),
			},
			scopes: [0],
			serial: 0,
		}
		KavaBindings.expression(start, tree).bindings.at.keys()
	}

	## The places of the names a write reads.
	reads_of : KavaBindings.VariableWrite -> List(Ast.Where)
	reads_of = |write| match write.assigned {
		Given(value) => KavaBindings.places_in(value)
		Mixed(places, _) => places
	}

	## The line of a write through which a variable's own value comes back
	## to it: a value that names it anywhere (`n = n + 1`, `n = c ? n + k :
	## 0`, `n = Math.max(n, k)`), directly or through other locals (`m = n
	## + k; n = m`). Such a variable is rewritten from itself, so its size
	## can't be traced.
	self_written : KavaBindings.Bindings, KavaBindings.Variable -> Try(U64, [NotSelf])
	self_written = |bindings, variable| {
		start = KavaBindings.key_of(variable)
		var $waiting = [{ variable, line: 0 }]
		var $seen = Set.empty()
		while !$waiting.is_empty() {
			next = $waiting.last() ?? crash "KavaBindings.self_written: one waiting"
			$waiting = $waiting.drop_last(1)
			for write in KavaBindings.facts_of(bindings, next.variable).writes {
				line = if next.line == 0 {
					write.line
				} else {
					next.line
				}
				for at in KavaBindings.reads_of(write) {
					match bindings.at.get(at) ?? Free("") {
						Bound(reached) => {
							key = KavaBindings.key_of(reached)
							if key == start {
								return Ok(line)
							}
							if !$seen.contains(key) {
								$seen = $seen.insert(key)
								$waiting = $waiting.append({ variable: reached, line })
							}
						}
						Free(_) => {}
					}
				}
			}
		}
		Err(NotSelf)
	}
}
