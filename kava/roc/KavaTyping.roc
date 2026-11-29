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
## **AN UNTYPED LOCAL HAS THE TYPE ITS VALUES AGREE ON**, everywhere in the
## program. The walk runs to a fixed point: first optimistically, a local
## whose values are integer literals so far taking the type its use wants (so
## `let total = 0; total += i` makes `total` an `i32`), then strictly, where
## such a local fits nothing; the last walk, at the strict fixed point,
## judges.
##
## **AN INTEGER'S ARITHMETIC TRAPS** past its type's range, as Roc's does:
## each place found (`Trap`) is written as a checked call in checked and
## counted builds (`checked_edits`), and strip mode writes the plain
## operators. The conversions `toI32`, `toI64`, `toNumber` and
## `divTrunc(a, b)` are kava's names, written as plain JavaScript by strip
## mode (`strip_edits`). js-x86 doesn't compile a trap yet, so it refuses a
## program with one (`uncompiled`).
import js.Ast
import js.Lexer
import Edits
import KavaChecks
import KavaState
import KavaTypes

KavaTyping :: [].{
	Scalar : [Number, I32, I64, Text, Boolean, Big]

	Known : [Declared(KavaTyping.Scalar), Plain(KavaTyping.Scalar), Literal, Unassigned, Unknown({ subject : Str, why : Str })]

	Signature : {
		name : Str,
		parameters : List({ name : Str, scalar : [Typed(KavaTyping.Scalar), Untyped] }),
		result : [Typed(KavaTyping.Scalar), Untyped],
	}

	Binding : [Typed(KavaTyping.Scalar), Local(KavaTyping.Known), Parameter, Callable(KavaTyping.Signature)]

	Variable : { scope : U64, index : U64 }

	Entry : { variable : KavaTyping.Variable, name : Str, binding : KavaTyping.Binding }

	## A place an integer's operation traps, by the token that places it.
	Trap : {
		at : Ast.Where,
		kind : [Overflow, Remainder, Negated, Compound(Str), Stepped(Ast.Step, Ast.Fixity), Divided, Converted(KavaTyping.Scalar), Kept],
		scalar : KavaTyping.Scalar,
	}

	Facts : {
		names : List({ line : U64, column : U64, scalar : KavaTyping.Scalar }),
		signatures : List({ line : U64, column : U64, signature : KavaTyping.Signature }),
	}

	Mode : [Optimistic, Strict, Judging]

	Walk : {
		facts : KavaTyping.Facts,
		previous : List(KavaTyping.Entry),
		table : List(KavaTyping.Entry),
		scopes : List(U64),
		serial : U64,
		results : List({ name : Str, result : [Typed(KavaTyping.Scalar), Untyped] }),
		mode : KavaTyping.Mode,
		faults : List(Lexer.Fault),
		traps : List(KavaTyping.Trap),
		here : Ast.Where,
	}

	Want : [Want(KavaTyping.Scalar), Free]

	## What the pass found: each trap's place.
	Found : { traps : List(KavaTyping.Trap) }

	reserved : List(Str)
	reserved = ["toI32", "toI64", "toNumber", "divTrunc"]

	scalar_of : KavaTypes.Shape -> [Typed(KavaTyping.Scalar), Untyped]
	scalar_of = |shape| match shape {
		Number => Typed(Number)
		Whole32 => Typed(I32)
		Whole64 => Typed(I64)
		Text => Typed(Text)
		Boolean => Typed(Boolean)
		Big => Typed(Big)
		_ => Untyped
	}

	name_of : KavaTyping.Scalar -> Str
	name_of = |scalar| match scalar {
		Number => "number"
		I32 => "i32"
		I64 => "i64"
		Text => "string"
		Boolean => "boolean"
		Big => "bigint"
	}

	is_numeric : KavaTyping.Scalar -> Bool
	is_numeric = |scalar| scalar == Number or scalar == I32 or scalar == I64

	is_integer : KavaTyping.Scalar -> Bool
	is_integer = |scalar| scalar == I32 or scalar == I64

	# ---- the whole program -----------------------------------------------------

	## The program's types judged: the traps found, or the first fault.
	found_in : KavaState.State, Ast.Program -> Try(KavaTyping.Found, Lexer.Fault)
	found_in = |reader, tree| {
		for met in reader.uses {
			if met.role == Bound and KavaTyping.reserved.contains(met.name) {
				return Err({
					why: "type: `${met.name}` is kava's own conversion: a program may not declare it",
					line: met.line,
					column: met.column,
				})
			}
		}
		uses_conversion = reader.uses.any(|met| KavaTyping.reserved.contains(met.name))
		if reader.typed_names.is_empty() and reader.signatures.is_empty() and !uses_conversion {
			return Ok({ traps: [] })
		}
		placed = |index| {
			here = KavaState.token_at(reader, index)
			{ line: here.line, column: here.column }
		}
		facts = {
			names: reader.typed_names.keep_if(|typed| KavaTyping.scalar_of(typed.shape) != Untyped).map(
				|typed| {
					here = placed(typed.index)
					scalar = match KavaTyping.scalar_of(typed.shape) {
						Typed(found) => found
						Untyped => Number
					}
					{ line: here.line, column: here.column, scalar: scalar }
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
								},
							),
							result: match signature.result {
								Typed(shape, _) => KavaTyping.scalar_of(shape)
								Untyped => Untyped
							},
						},
					}
				},
			),
		}
		optimistic = KavaTyping.fixed_point(tree, { facts, previous: [], mode: Optimistic })?
		strict = KavaTyping.fixed_point(tree, { facts, previous: optimistic, mode: Strict })?
		judged = KavaTyping.walked(tree, { facts, previous: strict, mode: Judging })
		match judged.faults.first() {
			Ok(fault) => Err(fault)
			Err(ListWasEmpty) => Ok({ traps: judged.traps })
		}
	}

	## The table of the untyped locals' types at the walk's fixed point.
	fixed_point : Ast.Program,
	{
		facts : KavaTyping.Facts,
		previous : List(KavaTyping.Entry),
		mode : KavaTyping.Mode,
	} -> Try(List(KavaTyping.Entry), Lexer.Fault)
	fixed_point = |tree, start| {
		var $previous = start.previous
		var $rounds = 0
		while $rounds < 40 {
			walk = KavaTyping.walked(tree, { ..start, previous: $previous })
			if walk.table == $previous {
				return Ok($previous)
			}
			$previous = walk.table
			$rounds = $rounds + 1
		}
		Err({
			why: "type: the untyped locals' types didn't settle in 40 walks, a fault of kava's own",
			line: 0,
			column: 0,
		})
	}

	walked : Ast.Program,
	{
		facts : KavaTyping.Facts,
		previous : List(KavaTyping.Entry),
		mode : KavaTyping.Mode,
	} -> KavaTyping.Walk
	walked = |tree, start| {
		walk = {
			facts: start.facts,
			previous: start.previous,
			table: [],
			scopes: [],
			serial: 0,
			results: [],
			mode: start.mode,
			faults: [],
			traps: [],
			here: { line: 1, column: 1 },
		}
		KavaTyping.block(walk, tree)
	}

	# ---- the table -------------------------------------------------------------

	variable_of : KavaTyping.Walk, Ast.Slot -> Try(KavaTyping.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				serial = walk.scopes.get(count - 1 - hops) ?? 0
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	binding_of : KavaTyping.Walk, KavaTyping.Variable -> KavaTyping.Binding
	binding_of = |walk, variable| match walk.previous.find_first(|entry| entry.variable == variable) {
		Ok(entry) => entry.binding
		Err(NotFound) => Local(Unassigned)
	}

	## The walk with a variable's binding set, as its declaration sets it.
	bound : KavaTyping.Walk, KavaTyping.Entry -> KavaTyping.Walk
	bound = |walk, entry| {
		kept = walk.table.drop_if(|other| other.variable == entry.variable)
		merged = match (entry.binding, walk.table.find_first(|other| other.variable == entry.variable)) {
			(Local(known), Ok({ binding: Local(before), .. })) => { ..entry, binding: Local(KavaTyping.join(before, known)) }
			_ => entry
		}
		{ ..walk, table: kept.append(merged) }
	}

	## The walk with a value given to a variable: an untyped local's values
	## joined.
	value_given : KavaTyping.Walk, { variable : KavaTyping.Variable, name : Str, known : KavaTyping.Known } -> KavaTyping.Walk
	value_given = |walk, { variable, name, known }| match walk.table.find_first(|other| other.variable == variable) {
		Ok({ binding: Local(before), .. }) => {
			kept = walk.table.drop_if(|other| other.variable == variable)
			{ ..walk, table: kept.append({ variable, name, binding: Local(KavaTyping.join(before, known)) }) }
		}
		Ok(_) => walk
		Err(NotFound) => { ..walk, table: walk.table.append({ variable, name, binding: Local(known) }) }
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
		(Declared(a), Declared(b)) if a == b => one
		(Declared(a), Plain(b)) if a == b => one
		(Plain(a), Declared(b)) if a == b => other
		(Plain(a), Plain(b)) if a == b => one
		_ => Unknown({
			subject: "",
			why: "is given both ${KavaTyping.described(one)} and ${KavaTyping.described(other)}",
		})
	}

	described : KavaTyping.Known -> Str
	described = |known| match known {
		Declared(scalar) => KavaTyping.name_of(scalar)
		Plain(scalar) => KavaTyping.name_of(scalar)
		Literal => "an integer literal"
		Unassigned => "nothing"
		Unknown(_) => "a value with no known type"
	}

	# ---- faults and traps ------------------------------------------------------

	refused : KavaTyping.Walk, Ast.Where, Str -> KavaTyping.Walk
	refused = |walk, at, why|
		if walk.mode == Judging {
			{ ..walk, faults: walk.faults.append({ why: "type: ${why}", line: at.line, column: at.column }) }
		} else {
			walk
		}

	with_trap : KavaTyping.Walk, KavaTyping.Trap -> KavaTyping.Walk
	with_trap = |walk, trap|
		if walk.mode == Judging {
			{ ..walk, traps: walk.traps.append(trap) }
		} else {
			walk
		}

	## Whether a value fits a typed place, and the refusal's words when not.
	fit_why : KavaTyping.Known, { text : Str, place : Str, scalar : KavaTyping.Scalar } -> Try({}, Str)
	fit_why = |known, { text, place, scalar }| {
		wanted = "${place} is ${KavaTyping.name_of(scalar)}"
		match known {
			Declared(found) if found == scalar => Ok({})
			Plain(found) if found == scalar => Ok({})
			Declared(found) => Err("`${text}` is ${KavaTyping.name_of(found)}, and ${wanted}")
			Plain(found) => Err("`${text}` is ${KavaTyping.name_of(found)}, and ${wanted}")
			Literal => Err("`${text}` is a number, and ${wanted}")
			Unassigned => Err("`${text}` has no known type (it is never given a value), and ${wanted}")
			Unknown({ subject, why }) => {
				said = if subject == "" or subject == text {
					"it ${why}"
				} else {
					"`${subject}` ${why}"
				}
				Err("`${text}` has no known type (${said}), and ${wanted}")
			}
		}
	}

	## An expression held to a typed place: the walk, the fault recorded when
	## it doesn't fit.
	held_to : KavaTyping.Walk, { code : Ast.Expression, place : Str, scalar : KavaTyping.Scalar } -> KavaTyping.Walk
	held_to = |walk, { code, place, scalar }| {
		(after, known) = KavaTyping.expression(walk, code, Want(scalar))
		at = KavaTyping.place_of(code, walk.here)
		match KavaTyping.fit_why(known, { text: KavaTyping.text_of(code), place, scalar }) {
			Ok({}) => after
			Err(why) => KavaTyping.refused(after, at, why)
		}
	}

	## Where an expression starts, or `fallback` for one the tree doesn't
	## place.
	place_of : Ast.Expression, Ast.Where -> Ast.Where
	place_of = |code, fallback| match code {
		Name(_, _, at) => at
		Binary(_, left, _, at) => KavaTyping.place_of(left, at)
		Unary(_, _, at) => at
		Assign(_, _, _, at) => at
		Update(_, _, _, at) => at
		Member(object, _, at) => KavaTyping.place_of(object, at)
		Index(object, _, at) => KavaTyping.place_of(object, at)
		Call(callee, _, at) => KavaTyping.place_of(callee, at)
		Logical(_, left, _) => KavaTyping.place_of(left, fallback)
		Conditional(test, _, _) => KavaTyping.place_of(test, fallback)
		New(_, _, at) => at
		_ => fallback
	}

	# ---- text ------------------------------------------------------------------

	number_text : F64 -> Str
	number_text = |value|
		if value >= 0.0 and value.div_trunc_by(1.0) == value and value < 18446744073709551615.0 {
			(value.to_u64_try() ?? 0).to_str()
		} else {
			value.to_str()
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
			ArrayLit(_) => "[...]"
			ObjectLit(_) => "{ ... }"
			Unary(Not, value, _) => "!${inner(value)}"
			Unary(Negate, value, _) => "-${inner(value)}"
			Unary(Plus, value, _) => "+${inner(value)}"
			Unary(TypeOf, value, _) => "typeof ${inner(value)}"
			Unary(BitNot, value, _) => "~${inner(value)}"
			Binary(operator, left, right, _) => "${inner(left)} ${KavaTyping.operator_spelling(operator)} ${inner(right)}"
			Logical(And, left, right) => "${inner(left)} && ${inner(right)}"
			Logical(Or, left, right) => "${inner(left)} || ${inner(right)}"
			Logical(Nullish, left, right) => "${inner(left)} ?? ${inner(right)}"
			Conditional(test, yes, no) => "${inner(test)} ? ${inner(yes)} : ${inner(no)}"
			Assign(target, Set, value, _) => "${KavaTyping.target_text(target)} = ${inner(value)}"
			Assign(target, Combine(operator), value, _) => "${KavaTyping.target_text(target)} ${KavaTyping.operator_spelling(operator)}= ${inner(value)}"
			Assign(target, _, value, _) => "${KavaTyping.target_text(target)} ??= ${inner(value)}"
			Update(target, Increment, Prefix, _) => "++${KavaTyping.target_text(target)}"
			Update(target, Decrement, Prefix, _) => "--${KavaTyping.target_text(target)}"
			Update(target, Increment, Postfix, _) => "${KavaTyping.target_text(target)}++"
			Update(target, Decrement, Postfix, _) => "${KavaTyping.target_text(target)}--"
			Member(object, key, _) => "${inner(object)}.${key}"
			Index(object, key, _) => "${inner(object)}[${KavaTyping.text_of(key)}]"
			Call(callee, arguments, _) => "${inner(callee)}(${listed(arguments)})"
			New(callee, arguments, _) => "new ${inner(callee)}(${listed(arguments)})"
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

	scope_entered : KavaTyping.Walk -> KavaTyping.Walk
	scope_entered = |walk| {
		serial = walk.serial + 1
		{ ..walk, serial: serial, scopes: walk.scopes.append(serial) }
	}

	scope_left : KavaTyping.Walk, List(U64) -> KavaTyping.Walk
	scope_left = |walk, scopes| { ..walk, scopes: scopes }

	block : KavaTyping.Walk, Ast.Block -> KavaTyping.Walk
	block = |walk, code| match code.scoping {
		Scoped(_) => {
			inside = KavaTyping.statements(KavaTyping.scope_entered(walk), code.statements)
			KavaTyping.scope_left(inside, walk.scopes)
		}
		Unscoped => KavaTyping.statements(walk, code.statements)
	}

	## The statements in order, the functions they declare bound first (a
	## declaration is hoisted).
	statements : KavaTyping.Walk, List(Ast.Statement) -> KavaTyping.Walk
	statements = |walk, codes| {
		var $walk = walk
		for each in codes {
			match each {
				FunctionDeclaration(boxed, slot) => {
					definition = boxed.unbox()
					match KavaTyping.variable_of($walk, slot) {
						Ok(variable) => {
							signature = { ..KavaTyping.signature_at($walk, definition.at), name: definition.name }
							$walk = KavaTyping.bound($walk, { variable, name: definition.name, binding: Callable(signature) })
						}
						Err(Unplaced) => {}
					}
				}
				_ => {}
			}
		}
		for each in codes {
			$walk = KavaTyping.statement($walk, each)
		}
		$walk
	}

	signature_at : KavaTyping.Walk, Ast.Where -> KavaTyping.Signature
	signature_at = |walk, at| {
		is_here = |fact| fact.line == at.line and fact.column == at.column
		match walk.facts.signatures.find_first(is_here) {
			Ok(fact) => fact.signature
			Err(NotFound) => { name: "", parameters: [], result: Untyped }
		}
	}

	has_typed_parameter : KavaTyping.Signature -> Bool
	has_typed_parameter = |signature| signature.parameters.any(|parameter| parameter.scalar != Untyped)

	statement : KavaTyping.Walk, Ast.Statement -> KavaTyping.Walk
	statement = |walk, code| match code {
		Expression(value) => KavaTyping.expression(walk, value, Free).0
		Declare(binding, declarators) => {
			var $walk = walk
			for declarator in declarators {
				$walk = KavaTyping.declaration($walk, { binding, declarator })
			}
			$walk
		}
		FunctionDeclaration(boxed, _) => KavaTyping.function(walk, boxed.unbox())
		If(test, yes, no) => {
			tested = KavaTyping.expression(walk, test, Free).0
			KavaTyping.statement(KavaTyping.statement(tested, yes), no)
		}
		While(loop) => KavaTyping.statement(KavaTyping.expression(walk, loop.test, Free).0, loop.body)
		For(loop) => {
			inside = KavaTyping.scope_entered(walk)
			started = KavaTyping.statement(inside, loop.init)
			tested = match loop.test {
				Tested(test) => KavaTyping.expression(started, test, Free).0
				Always => started
			}
			stepped_on = match loop.update {
				Updated(each_update) => KavaTyping.expression(tested, each_update, Free).0
				NoUpdate => tested
			}
			KavaTyping.scope_left(KavaTyping.statement(stepped_on, loop.body), walk.scopes)
		}
		ForOf(loop) => {
			iterated = KavaTyping.expression(walk, loop.iterable, Free).0
			inside = KavaTyping.scope_entered(iterated)
			named = KavaTyping.pattern_unknown(inside, loop.pattern, "is an item of a value with no known type")
			KavaTyping.scope_left(KavaTyping.statement(named, loop.body), walk.scopes)
		}
		BlockStatement(inner) => KavaTyping.block(walk, inner)
		Return(value) => KavaTyping.returned(walk, value)
		Throw(value, _) => KavaTyping.expression(walk, value, Free).0
		Try({ block: tried, handler, finalizer }) => {
			after_try = KavaTyping.block(walk, tried)
			after_catch = match handler {
				Caught(clause) =>
					match clause.parameter {
						Bound(pattern) => {
							inside = KavaTyping.scope_entered(after_try)
							named = KavaTyping.pattern_unknown(inside, pattern, "is what a `catch` caught")
							KavaTyping.scope_left(KavaTyping.block(named, clause.body), after_try.scopes)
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
			compared = KavaTyping.expression(walk, switch.discriminant, Free).0
			inside = match switch.scoping {
				Scoped(_) => KavaTyping.scope_entered(compared)
				Unscoped => compared
			}
			var $walk = inside
			for each in switch.cases {
				$walk = match each.test {
					Matches(test) => KavaTyping.expression($walk, test, Free).0
					Otherwise => $walk
				}
				$walk = KavaTyping.statements($walk, each.statements)
			}
			KavaTyping.scope_left($walk, compared.scopes)
		}
		Labelled(_, body) => KavaTyping.statement(walk, body)
		_ => walk
	}

	## Each name a pattern binds, untyped and unknown.
	pattern_unknown : KavaTyping.Walk, Ast.Pattern, Str -> KavaTyping.Walk
	pattern_unknown = |walk, pattern, why| {
		var $walk = walk
		for leaf in KavaTyping.pattern_leaves(pattern) {
			$walk = match leaf {
				ToName(name, slot, at) =>
					match KavaTyping.variable_of($walk, slot) {
						Ok(variable) =>
							match KavaTyping.binding_of($walk, variable) {
								Typed(scalar) => KavaTyping.refused(
									$walk,
									at,
									"`${name}` is ${KavaTyping.name_of(scalar)}, and a pattern gives it a value with no known type",
								)
								_ => KavaTyping.value_given($walk, { variable, name, known: Unknown({ subject: name, why }) })
							}
						Err(Unplaced) => $walk
					}
				ToMember(object, _) => KavaTyping.expression($walk, object, Free).0
				ToIndex(object, key) => KavaTyping.expression(KavaTyping.expression($walk, object, Free).0, key, Free).0
			}
		}
		$walk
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

	typed_at : KavaTyping.Walk, Ast.Where -> [Typed(KavaTyping.Scalar), Untyped]
	typed_at = |walk, at| {
		is_here = |fact| fact.line == at.line and fact.column == at.column
		match walk.facts.names.find_first(is_here) {
			Ok(fact) => Typed(fact.scalar)
			Err(NotFound) => Untyped
		}
	}

	## A `let`'s or a `const`'s declarator.
	declaration : KavaTyping.Walk, { binding : Ast.Binding, declarator : Ast.Declarator } -> KavaTyping.Walk
	declaration = |walk, { binding, declarator }| {
		here = { ..walk, here: declarator.at }
		match declarator.pattern {
			Leaf(ToName(name, slot, at)) => {
				variable = match KavaTyping.variable_of(here, slot) {
					Ok(found) => found
					Err(Unplaced) => {
						return match declarator.init {
							Initialized(value) => KavaTyping.expression(here, value, Free).0
							Uninitialized => here
						}
					}
				}
				match KavaTyping.typed_at(here, at) {
					Typed(scalar) => {
						typed = KavaTyping.bound(here, { variable, name, binding: Typed(scalar) })
						match declarator.init {
							Initialized(value) => KavaTyping.held_to(typed, { code: value, place: "`${name}`", scalar })
							Uninitialized => KavaTyping.refused(
								typed,
								at,
								"`${name}` is ${KavaTyping.name_of(scalar)}, and it is declared with no value",
							)
						}
					}
					Untyped =>
						match declarator.init {
							Initialized(Function(boxed)) if binding == Const => {
								definition = boxed.unbox()
								signature = { ..KavaTyping.signature_at(here, definition.at), name: name }
								callable = KavaTyping.bound(here, { variable, name, binding: Callable(signature) })
								KavaTyping.function(callable, definition)
							}
							Initialized(value) => {
								(after, known) = KavaTyping.expression(here, value, Free)
								KavaTyping.bound(after, { variable, name, binding: Local(KavaTyping.subject_named(known, name)) })
							}
							Uninitialized => KavaTyping.bound(here, { variable, name, binding: Local(Unassigned) })
						}
				}
			}
			pattern =>
				match declarator.init {
					Initialized(value) => {
						after = KavaTyping.expression(here, value, Free).0
						KavaTyping.pattern_unknown(after, pattern, "is bound by a pattern")
					}
					Uninitialized => KavaTyping.pattern_unknown(here, pattern, "is bound by a pattern")
				}
		}
	}

	subject_named : KavaTyping.Known, Str -> KavaTyping.Known
	subject_named = |known, _name| known

	## A function: its parameters bound with their types, its body walked
	## with its result's type, and its end refused when it can be reached
	## and the result is typed.
	function : KavaTyping.Walk, Ast.FunctionDefinition -> KavaTyping.Walk
	function = |walk, definition| {
		signature = KavaTyping.signature_at(walk, definition.at)
		name = if definition.name == "" {
			"the function"
		} else {
			"`${definition.name}`"
		}
		inside = { ..KavaTyping.scope_entered(walk), here: definition.at }
		serial = inside.serial
		var $walk = inside
		for parameter_name in definition.parameters {
			index = definition.names.find_first_index(|each| each == parameter_name) ?? 0
			variable = { scope: serial, index: index }
			typed = signature.parameters.find_first(|parameter| parameter.name == parameter_name)
			binding = match typed {
				Ok({ scalar: Typed(scalar), .. }) => Typed(scalar)
				_ => Parameter
			}
			$walk = KavaTyping.bound($walk, { variable, name: parameter_name, binding })
		}
		results = $walk.results
		$walk = { ..$walk, results: results.append({ name, result: signature.result }) }
		$walk = KavaTyping.statements($walk, definition.statements)
		$walk = match signature.result {
			Typed(scalar) if !KavaTyping.ends(definition.statements) => KavaTyping.refused(
				$walk,
				definition.at,
				"${name} can reach its end, which gives `undefined`, and its result is ${KavaTyping.name_of(scalar)}",
			)
			_ => $walk
		}
		{ ..KavaTyping.scope_left($walk, walk.scopes), results: results, here: walk.here }
	}

	## Whether no way reaches the end of the statements.
	ends : List(Ast.Statement) -> Bool
	ends = |codes| match codes.last() {
		Ok(last) => KavaTyping.statement_ends(last)
		Err(ListWasEmpty) => False
	}

	statement_ends : Ast.Statement -> Bool
	statement_ends = |code| match code {
		Return(_) => True
		Throw(_, _) => True
		If(_, yes, no) => KavaTyping.statement_ends(yes) and KavaTyping.statement_ends(no)
		BlockStatement(inner) => KavaTyping.ends(inner.statements)
		Try({ block: tried, handler: Caught(clause), .. }) => KavaTyping.ends(tried.statements) and KavaTyping.ends(clause.body.statements)
		Labelled(_, body) => KavaTyping.statement_ends(body)
		_ => False
	}

	returned : KavaTyping.Walk, Ast.Expression -> KavaTyping.Walk
	returned = |walk, value| match walk.results.last() {
		Ok({ name, result: Typed(scalar), .. }) => {
			place = if name == "the function" {
				"the function's result"
			} else {
				"${name}'s result"
			}
			KavaTyping.held_to(walk, { code: value, place, scalar })
		}
		_ => KavaTyping.expression(walk, value, Free).0
	}

	# ---- expressions -----------------------------------------------------------

	unknown : Str, Str -> KavaTyping.Known
	unknown = |subject, why| Unknown({ subject, why })

	## An expression's type, `want` the type its place gives an integer
	## literal.
	expression : KavaTyping.Walk, Ast.Expression, KavaTyping.Want -> (KavaTyping.Walk, KavaTyping.Known)
	expression = |walk, code, want| match code {
		Number(value) => KavaTyping.literal(walk, { value, want })
		Text(_) => (walk, Plain(Text))
		Template(_, parts) => {
			var $walk = walk
			for part in parts {
				$walk = KavaTyping.expression($walk, part, Free).0
			}
			($walk, Plain(Text))
		}
		Boolean(_) => (walk, Plain(Boolean))
		Null => (walk, KavaTyping.unknown("null", "fits no type"))
		Undefined => (walk, KavaTyping.unknown("undefined", "fits no type"))
		Name(name, slot, at) => KavaTyping.name_read(walk, { name, slot, at, want })
		ArrayLit(items) => (KavaTyping.elements_walked(walk, items), KavaTyping.unknown("", "is an array, whose types aren't proved yet"))
		ObjectLit(parts) => {
			var $walk = walk
			for part in parts {
				$walk = match part {
					Field(property) => KavaTyping.expression($walk, property.value, Free).0
					Spread(value, _) => KavaTyping.expression($walk, value, Free).0
				}
			}
			($walk, KavaTyping.unknown("", "is an object, whose types aren't proved yet"))
		}
		Unary(operator, value, at) => KavaTyping.unary(walk, { operator, value, at, want })
		Binary(operator, left, right, at) => KavaTyping.binary(walk, { operator, left, right, at, want, trap: Operator })
		Logical(_, left, right) => {
			(after_left, left_known) = KavaTyping.expression(walk, left, Free)
			(after_right, right_known) = KavaTyping.expression(after_left, right, Free)
			KavaTyping.either(after_right, { left, left_known, right, right_known, want })
		}
		Conditional(test, yes, no) => {
			tested = KavaTyping.expression(walk, test, Free).0
			(after_yes, yes_known) = KavaTyping.expression(tested, yes, Free)
			(after_no, no_known) = KavaTyping.expression(after_yes, no, Free)
			KavaTyping.either(after_no, { left: yes, left_known: yes_known, right: no, right_known: no_known, want })
		}
		Assign(target, operator, value, at) => KavaTyping.assigned(walk, { target, operator, value, at })
		Update(target, step, fixity, at) => KavaTyping.update(walk, { target, step, fixity, at })
		Member(object, key, _) => {
			(after, known) = KavaTyping.expression(walk, object, Free)
			text = KavaTyping.text_of(code)
			match (known, key) {
				(Declared(Text), "length") => (after, Declared(I64))
				(Plain(Text), "length") => (after, Plain(I64))
				_ =>
					match object {
						Name("Math", Global(_), _) => (after, Plain(Number))
						_ => (after, KavaTyping.unknown(text, "is a property, whose type isn't known"))
					}
			}
		}
		Index(object, key, _) => {
			after = KavaTyping.expression(KavaTyping.expression(walk, object, Free).0, key, Free).0
			(after, KavaTyping.unknown(KavaTyping.text_of(code), "is an item read, which may be `undefined`"))
		}
		Call(callee, arguments, at) => KavaTyping.called(walk, { code, callee, arguments, at })
		OptionalMember(object, _, _) => (KavaTyping.expression(walk, object, Free).0, KavaTyping.unknown("", "is an optional chain"))
		OptionalIndex(object, key, _) => (KavaTyping.expression(KavaTyping.expression(walk, object, Free).0, key, Free).0, KavaTyping.unknown("", "is an optional chain"))
		OptionalCall(callee, arguments, _) => (KavaTyping.elements_walked(KavaTyping.expression(walk, callee, Free).0, arguments), KavaTyping.unknown("", "is an optional chain"))
		Chain(inner) => (KavaTyping.expression(walk, inner, Free).0, KavaTyping.unknown("", "is an optional chain"))
		Function(boxed) => {
			definition = boxed.unbox()
			signature = KavaTyping.signature_at(walk, definition.at)
			taken = if KavaTyping.has_typed_parameter(signature) {
				KavaTyping.refused(
					walk,
					definition.at,
					"a function with a typed parameter is called only by its name, so it can't be taken as a value here",
				)
			} else {
				walk
			}
			(KavaTyping.function(taken, definition), KavaTyping.unknown("", "is a function"))
		}
		Destructure(pattern, value, _) => {
			after = KavaTyping.expression(walk, value, Free).0
			(KavaTyping.pattern_unknown(after, pattern, "is given a value by a pattern"), KavaTyping.unknown("", "is a destructuring"))
		}
		New(callee, arguments, _) => (KavaTyping.elements_walked(KavaTyping.expression(walk, callee, Free).0, arguments), KavaTyping.unknown(KavaTyping.text_of(code), "is an instance, whose types aren't proved yet"))
		Instance(_, methods) => (KavaTyping.expression(walk, methods, Free).0, KavaTyping.unknown("", "is an instance"))
		InstanceOf(value, _, _, _) => (KavaTyping.expression(walk, value, Free).0, Plain(Boolean))
	}

	elements_walked : KavaTyping.Walk, List(Ast.Element) -> KavaTyping.Walk
	elements_walked = |walk, items| {
		var $walk = walk
		for item in items {
			$walk = match item {
				Single(value) => KavaTyping.expression($walk, value, Free).0
				Spread(value, _) => KavaTyping.expression($walk, value, Free).0
			}
		}
		$walk
	}

	## An integer literal, or a number's.
	literal : KavaTyping.Walk, { value : F64, want : KavaTyping.Want } -> (KavaTyping.Walk, KavaTyping.Known)
	literal = |walk, { value, want }| {
		is_whole = value.div_trunc_by(1.0) == value and value <= 9007199254740991.0 and value >= -9007199254740991.0
		if !is_whole {
			(walk, Plain(Number))
		} else {
			match want {
				Want(Number) => (walk, Declared(Number))
				Want(I32) =>
					if value >= -2147483648.0 and value <= 2147483647.0 {
						(walk, Declared(I32))
					} else {
						why = "`${KavaTyping.signed_text(value)}` is out of i32's range, from -2147483648 to 2147483647"
						(KavaTyping.refused(walk, walk.here, why), Declared(I32))
					}
				Want(I64) => (walk, Declared(I64))
				_ => (walk, Literal)
			}
		}
	}

	signed_text : F64 -> Str
	signed_text = |value|
		if value < 0.0 {
			"-${KavaTyping.number_text(-value)}"
		} else {
			KavaTyping.number_text(value)
		}

	name_read : KavaTyping.Walk, { name : Str, slot : Ast.Slot, at : Ast.Where, want : KavaTyping.Want } -> (KavaTyping.Walk, KavaTyping.Known)
	name_read = |walk, { name, slot, at, want }| match KavaTyping.variable_of(walk, slot) {
		Err(Unplaced) =>
			match slot {
				Global(_) => (walk, KavaTyping.unknown(name, "is a builtin"))
				_ => (walk, KavaTyping.unknown(name, "is declared nowhere"))
			}
		Ok(variable) =>
			match KavaTyping.binding_of(walk, variable) {
				Typed(scalar) => (walk, Declared(scalar))
				Parameter => (walk, KavaTyping.unknown(name, "is a parameter with no type"))
				Callable(signature) =>
					if KavaTyping.has_typed_parameter(signature) {
						why = "`${name}` has a typed parameter, so it is called only by its name: it can't be taken as a value"
						(KavaTyping.refused(walk, at, why), KavaTyping.unknown(name, "is a function"))
					} else {
						(walk, KavaTyping.unknown(name, "is a function"))
					}
				Local(Literal) => KavaTyping.literal_local(walk, { name, want })
				Local(Unassigned) => KavaTyping.literal_local(walk, { name, want })
				Local(Unknown({ subject, why })) =>
					if subject == "" {
						(walk, KavaTyping.unknown(name, why))
					} else {
						(walk, Unknown({ subject, why }))
					}
				Local(known) => (walk, known)
			}
	}

	## A local whose values so far are integer literals alone: the type its
	## use wants while the walk is optimistic, and none once it is strict.
	literal_local : KavaTyping.Walk, { name : Str, want : KavaTyping.Want } -> (KavaTyping.Walk, KavaTyping.Known)
	literal_local = |walk, { name, want }| match (walk.mode, want) {
		(Optimistic, Want(scalar)) if KavaTyping.is_numeric(scalar) => (walk, Declared(scalar))
		(Optimistic, _) => (walk, Literal)
		_ => (walk, KavaTyping.unknown(name, "is given integer literals alone, which take their type from where they go"))
	}

	## The type two values agree on, of `&&`, `||`, `??` or `?:`.
	either : KavaTyping.Walk,
	{
		left : Ast.Expression,
		left_known : KavaTyping.Known,
		right : Ast.Expression,
		right_known : KavaTyping.Known,
		want : KavaTyping.Want,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	either = |walk, { left, left_known, right, right_known, want }| match (left_known, right_known) {
		(Literal, Literal) =>
			match want {
				Want(scalar) if KavaTyping.is_numeric(scalar) => {
					after = KavaTyping.expression(KavaTyping.expression(walk, left, want).0, right, want).0
					(after, Declared(scalar))
				}
				_ => (walk, Literal)
			}
		(Literal, Declared(scalar)) if KavaTyping.is_numeric(scalar) => (KavaTyping.expression(walk, left, Want(scalar)).0, right_known)
		(Declared(scalar), Literal) if KavaTyping.is_numeric(scalar) => (KavaTyping.expression(walk, right, Want(scalar)).0, left_known)
		_ =>
			match KavaTyping.join(left_known, right_known) {
				Unknown(_) => (walk, KavaTyping.unknown("", "is one of two values that differ"))
				Literal => (walk, Literal)
				agreed => (walk, agreed)
			}
	}

	# The type an operand's value is, when it is one: whether it was declared.
	shape_of : KavaTyping.Known -> [Shaped(KavaTyping.Scalar, Bool), Literally, Shapeless]
	shape_of = |known| match known {
		Declared(scalar) => Shaped(scalar, True)
		Plain(scalar) => Shaped(scalar, False)
		Literal => Literally
		_ => Shapeless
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
	is_comparison = |operator| [StrictEqual, StrictNotEqual, Less, LessOrEqual, Greater, GreaterOrEqual].contains(operator)

	is_bitwise : Ast.BinaryOperator -> Bool
	is_bitwise = |operator| [BitAnd, BitOr, BitExclusiveOr, ShiftLeft, ShiftRight, ShiftRightUnsigned].contains(operator)

	## How a binary operation's trap is written: at its operator, or as the
	## compound assignment or the step it stands for.
	TrapAs : [Operator, AsCompound(Str, Ast.Where), AsStep(Ast.Step, Ast.Fixity, Ast.Where), NoTrap]

	binary : KavaTyping.Walk,
	{
		operator : Ast.BinaryOperator,
		left : Ast.Expression,
		right : Ast.Expression,
		at : Ast.Where,
		want : KavaTyping.Want,
		trap : KavaTyping.TrapAs,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	binary = |walk, { operator, left, right, at, want, trap }| {
		(after_left, left_known) = KavaTyping.expression({ ..walk, here: at }, left, Free)
		(after_right, right_known) = KavaTyping.expression(after_left, right, Free)
		text = "${KavaTyping.text_of(left)} ${KavaTyping.operator_spelling(operator)} ${KavaTyping.text_of(right)}"
		place = KavaTyping.place_of(left, at)
		is_text = |known| match known {
			Declared(Text) => True
			Plain(Text) => True
			_ => False
		}
		if operator == Add and (is_text(left_known) or is_text(right_known)) {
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
				if one == other {
					Settled(one, one_declared or other_declared, after_right)
				} else if one_declared or other_declared {
					Mixed(one, other)
				} else {
					Loose
				}
			(Shaped(one, declared), Literally) =>
				if KavaTyping.is_numeric(one) {
					Settled(one, declared, KavaTyping.expression(after_right, right, Want(one)).0)
				} else if declared {
					Mixed(one, Number)
				} else {
					Loose
				}
			(Literally, Shaped(other, declared)) =>
				if KavaTyping.is_numeric(other) {
					Settled(other, declared, KavaTyping.expression(after_right, left, Want(other)).0)
				} else if declared {
					Mixed(Number, other)
				} else {
					Loose
				}
			(Literally, Literally) =>
				match want {
					Want(scalar) if KavaTyping.is_numeric(scalar) and !KavaTyping.is_comparison(operator) => {
						relit = KavaTyping.expression(KavaTyping.expression(after_right, left, want).0, right, want).0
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
						_ => (after_right, KavaTyping.unknown(text, "is JavaScript's own arithmetic on values of no one type"))
					}
				}
			Mixed(one, other) => {
				narrow = if one == I32 or (one == I64 and other == Number) {
					left
				} else {
					right
				}
				convert = if one == Number or other == Number {
					"toNumber"
				} else {
					"toI64"
				}
				why = "`${text}` ${KavaTyping.verb_of(operator)} ${KavaTyping.name_of(one)} and ${KavaTyping.name_of(other)}: convert one (`${convert}(${KavaTyping.text_of(narrow)})`)"
				(KavaTyping.refused(after_right, place, why), KavaTyping.unknown(text, "mixes two types"))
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
					if scalar == I32 {
						if operator == ShiftRightUnsigned {
							(given, made(I64))
						} else {
							(given, made(I32))
						}
					} else if declared and KavaTyping.is_numeric(scalar) {
						why = "`${text}` takes i32s, and its operands are ${named}: JavaScript would cut their bits to 32"
						(KavaTyping.refused(given, place, why), KavaTyping.unknown(text, "is refused"))
					} else {
						(given, KavaTyping.unknown(text, "is JavaScript's own bitwise arithmetic"))
					}
				} else if !KavaTyping.is_numeric(scalar) {
					if declared {
						why = "`${text}` ${KavaTyping.verb_of(operator)} ${named}s, which aren't numbers"
						(KavaTyping.refused(given, place, why), KavaTyping.unknown(text, "is refused"))
					} else {
						(given, KavaTyping.unknown(text, "is JavaScript's own arithmetic"))
					}
				} else if KavaTyping.is_integer(scalar) and declared and operator == Divide {
					why = "`${text}` divides ${named}s, and its answer is a fraction: write `divTrunc(${KavaTyping.text_of(left)}, ${KavaTyping.text_of(right)})`, or convert both (`toNumber`)"
					(KavaTyping.refused(given, place, why), Declared(Number))
				} else if KavaTyping.is_integer(scalar) and declared and operator == Power {
					why = "`${text}` raises an ${named}, and an integer's `**` isn't built yet: it needs range proofs"
					(KavaTyping.refused(given, place, why), Declared(scalar))
				} else if KavaTyping.is_integer(scalar) and !declared {
					# JavaScript's own arithmetic on a builtin's answer: no type.
					(given, KavaTyping.unknown(text, "is JavaScript's own arithmetic on a builtin's answer"))
				} else if KavaTyping.is_integer(scalar) {
					kind = if operator == Remainder {
						Remainder
					} else {
						Overflow
					}
					trapped = match trap {
						Operator => KavaTyping.with_trap(given, { at, kind, scalar })
						AsCompound(operator_text, assigned_at) => KavaTyping.with_trap(given, { at: assigned_at, kind: Compound(operator_text), scalar })
						AsStep(step, fixity, stepped_at) => KavaTyping.with_trap(given, { at: stepped_at, kind: Stepped(step, fixity), scalar })
						NoTrap => given
					}
					(trapped, Declared(scalar))
				} else {
					(given, made(scalar))
				}
			}
		}
	}

	unary : KavaTyping.Walk,
	{
		operator : Ast.UnaryOperator,
		value : Ast.Expression,
		at : Ast.Where,
		want : KavaTyping.Want,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	unary = |walk, { operator, value, at, want }| {
		here = { ..walk, here: at }
		match (operator, value) {
			(Negate, Number(number)) => KavaTyping.literal(here, { value: -number, want })
			(Negate, _) => {
				(after, known) = KavaTyping.expression(here, value, want)
				match known {
					Declared(I32) => (KavaTyping.with_trap(after, { at, kind: Negated, scalar: I32 }), known)
					Declared(scalar) if KavaTyping.is_numeric(scalar) => (after, known)
					Plain(Number) => (after, known)
					Literal => (after, Literal)
					_ => (after, KavaTyping.unknown(KavaTyping.text_of(value), "has no known type"))
				}
			}
			(BitNot, _) => {
				(after, known) = KavaTyping.expression(here, value, want)
				match known {
					Declared(I32) => (after, known)
					Declared(scalar) if KavaTyping.is_numeric(scalar) => {
						why = "`~${KavaTyping.text_of(value)}` takes an i32, and `${KavaTyping.text_of(value)}` is ${KavaTyping.name_of(scalar)}: JavaScript would cut its bits to 32"
						(KavaTyping.refused(after, at, why), Declared(I32))
					}
					Literal => (after, Literal)
					_ => (after, KavaTyping.unknown("", "is JavaScript's own bitwise arithmetic"))
				}
			}
			(Not, _) => (KavaTyping.expression(here, value, Free).0, Plain(Boolean))
			(TypeOf, _) => (KavaTyping.expression(here, value, Free).0, Plain(Text))
			(Plus, _) => {
				(after, known) = KavaTyping.expression(here, value, Free)
				match known {
					Declared(Number) => (after, known)
					Plain(Number) => (after, known)
					_ => (after, KavaTyping.unknown("", "is JavaScript's own conversion to a number"))
				}
			}
		}
	}

	compound_text : Ast.BinaryOperator -> Str
	compound_text = |operator| "${KavaTyping.operator_spelling(operator)}="

	assigned : KavaTyping.Walk,
	{
		target : Ast.Target,
		operator : Ast.AssignmentOperator,
		value : Ast.Expression,
		at : Ast.Where,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	assigned = |walk, { target, operator, value, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Err(Unplaced) => KavaTyping.expression(here, value, Free)
					Ok(variable) => {
						binding = KavaTyping.binding_of(here, variable)
						whole = match operator {
							Combine(combined) => Combined(Binary(combined, Name(name, slot, name_at), value, at), combined)
							_ => Alone
						}
						match binding {
							Typed(scalar) =>
								match whole {
									Combined(Binary(combined, left, right, _), _) => {
										(after, known) = KavaTyping.binary(
											here,
											{ operator: combined, left, right, at, want: Want(scalar), trap: AsCompound(KavaTyping.compound_text(combined), at) },
										)
										text = "${name} ${KavaTyping.compound_text(combined)} ${KavaTyping.text_of(value)}"
										match KavaTyping.fit_why(known, { text, place: "`${name}`", scalar }) {
											Ok({}) => (after, known)
											Err(why) => (KavaTyping.refused(after, at, why), known)
										}
									}
									_ => {
										held = KavaTyping.held_to(here, { code: value, place: "`${name}`", scalar })
										(held, Declared(scalar))
									}
								}
							Callable(signature) if KavaTyping.has_typed_parameter(signature) => {
								why = "`${name}` has a typed parameter, so it can't be given a new value"
								(KavaTyping.refused(KavaTyping.expression(here, value, Free).0, at, why), KavaTyping.unknown(name, "is a function"))
							}
							Local(_) => {
								(after, known) = match whole {
									Combined(Binary(combined, left, right, _), _) => KavaTyping.binary(
										here,
										{ operator: combined, left, right, at, want: Free, trap: AsCompound(KavaTyping.compound_text(combined), at) },
									)
									_ => KavaTyping.expression(here, value, Free)
								}
								(KavaTyping.value_given(after, { variable, name, known }), known)
							}
							_ => KavaTyping.expression(here, value, Free)
						}
					}
				}
			ToMember(object, _) => {
				after = KavaTyping.expression(KavaTyping.expression(here, object, Free).0, value, Free).0
				(after, KavaTyping.unknown("", "is a property's new value"))
			}
			ToIndex(object, key) => {
				after = KavaTyping.expression(KavaTyping.expression(KavaTyping.expression(here, object, Free).0, key, Free).0, value, Free).0
				(after, KavaTyping.unknown("", "is an item's new value"))
			}
		}
	}

	update : KavaTyping.Walk,
	{
		target : Ast.Target,
		step : Ast.Step,
		fixity : Ast.Fixity,
		at : Ast.Where,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	update = |walk, { target, step, fixity, at }| {
		here = { ..walk, here: at }
		match target {
			ToName(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Err(Unplaced) => (here, KavaTyping.unknown(name, "is declared nowhere"))
					Ok(variable) => {
						operator = if step == Increment {
							Add
						} else {
							Subtract
						}
						stepped = |want| { operator, left: Name(name, slot, name_at), right: Number(1.0), at, want, trap: AsStep(step, fixity, at) }
						match KavaTyping.binding_of(here, variable) {
							Typed(scalar) =>
								if KavaTyping.is_numeric(scalar) {
									(after, _) = KavaTyping.binary(here, stepped(Want(scalar)))
									(after, Declared(scalar))
								} else {
									why = "`${KavaTyping.text_of(Update(target, step, fixity, at))}` steps a number, and `${name}` is ${KavaTyping.name_of(scalar)}"
									(KavaTyping.refused(here, at, why), Declared(scalar))
								}
							Local(_) => {
								(after, known) = KavaTyping.binary(here, stepped(Free))
								(KavaTyping.value_given(after, { variable, name, known }), known)
							}
							_ => (here, KavaTyping.unknown(name, "has no known type"))
						}
					}
				}
			ToMember(object, _) => (KavaTyping.expression(here, object, Free).0, KavaTyping.unknown("", "is a property's new value"))
			ToIndex(object, key) => (KavaTyping.expression(KavaTyping.expression(here, object, Free).0, key, Free).0, KavaTyping.unknown("", "is an item's new value"))
		}
	}

	## The builtins with a known answer, by the method's name on a string.
	text_method : Str -> [Answers(KavaTyping.Scalar), Unlisted]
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
		"indexOf" => Answers(I64)
		"lastIndexOf" => Answers(I64)
		"charCodeAt" => Answers(Number)
		"startsWith" => Answers(Boolean)
		"endsWith" => Answers(Boolean)
		"includes" => Answers(Boolean)
		_ => Unlisted
	}

	called : KavaTyping.Walk,
	{
		code : Ast.Expression,
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	called = |walk, { code, callee, arguments, at }| {
		here = { ..walk, here: at }
		text = KavaTyping.text_of(code)
		match callee {
			Name(name, slot, name_at) =>
				match KavaTyping.variable_of(here, slot) {
					Ok(variable) =>
						match KavaTyping.binding_of(here, variable) {
							Callable(signature) => KavaTyping.direct_call(here, { name, signature, arguments, at: name_at })
							_ => {
								after = KavaTyping.elements_walked(KavaTyping.expression(here, callee, Free).0, arguments)
								(after, KavaTyping.unknown(text, "has no known type: `${name}` has no result type"))
							}
						}
					Err(Unplaced) =>
						if KavaTyping.reserved.contains(name) {
							KavaTyping.converted(here, { name, arguments, at: name_at, text })
						} else {
							after = KavaTyping.elements_walked(here, arguments)
							match (name, slot) {
								("String", Global(_)) => (after, Plain(Text))
								("Number", Global(_)) => (after, Plain(Number))
								_ => (after, KavaTyping.unknown(text, "has no known type: `${name}` is a builtin with no known result"))
							}
						}
				}
			Member(Name("Math", Global(_), _), _, _) => {
				var $walk = here
				var $all = True
				var $declared = False
				for argument in arguments {
					match argument {
						Single(value) => {
							(after, known) = KavaTyping.expression($walk, value, Free)
							$walk = after
							match known {
								Declared(Number) => {
									$declared = True
								}
								Plain(Number) => {}
								Literal => {}
								_ => {
									$all = False
								}
							}
						}
						Spread(value, _) => {
							$walk = KavaTyping.expression($walk, value, Free).0
							$all = False
						}
					}
				}
				if !$all {
					($walk, KavaTyping.unknown(text, "is `Math` on a value that isn't a number"))
				} else if $declared {
					($walk, Declared(Number))
				} else {
					($walk, Plain(Number))
				}
			}
			Member(Name("Array", Global(_), _), "isArray", _) => (KavaTyping.elements_walked(here, arguments), Plain(Boolean))
			Member(object, method, _) => {
				(after, known) = KavaTyping.expression(here, object, Free)
				passed = KavaTyping.elements_walked(after, arguments)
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
					_ => (passed, KavaTyping.unknown(text, "has no known type: `${method}` isn't among the builtins with a known result"))
				}
			}
			_ => {
				after = KavaTyping.elements_walked(KavaTyping.expression(here, callee, Free).0, arguments)
				(after, KavaTyping.unknown(text, "has no known type: what it calls has no result type"))
			}
		}
	}

	## A call of a function the program declares: each argument held to its
	## parameter's type, the answer its result's.
	direct_call : KavaTyping.Walk,
	{
		name : Str,
		signature : KavaTyping.Signature,
		arguments : List(Ast.Element),
		at : Ast.Where,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	direct_call = |walk, { name, signature, arguments, at }| {
		var $walk = walk
		var $index = 0
		for argument in arguments {
			typed = signature.parameters.get($index)
			$walk = match (argument, typed) {
				(Single(value), Ok({ name: parameter, scalar: Typed(scalar), .. })) => KavaTyping.held_to(
					$walk,
					{ code: value, place: "`${name}`'s parameter `${parameter}`", scalar },
				)
				(Spread(value, spread_at), Ok({ scalar: Typed(_), .. })) => KavaTyping.refused(
					KavaTyping.expression($walk, value, Free).0,
					spread_at,
					"a spread can't give `${name}`'s typed parameters their values",
				)
				(Single(value), _) => KavaTyping.expression($walk, value, Free).0
				(Spread(value, _), _) => KavaTyping.expression($walk, value, Free).0
			}
			$index = $index + 1
		}
		var $missing = $index
		while $missing < signature.parameters.len() {
			match signature.parameters.get($missing) {
				Ok({ name: parameter, scalar: Typed(scalar), .. }) => {
					$walk = KavaTyping.refused(
						$walk,
						at,
						"`${name}`'s parameter `${parameter}` is ${KavaTyping.name_of(scalar)}, and this call gives it no value",
					)
				}
				_ => {}
			}
			$missing = $missing + 1
		}
		match signature.result {
			Typed(scalar) => ($walk, Declared(scalar))
			Untyped => ($walk, KavaTyping.unknown("", "is a call of `${name}`, which has no result type"))
		}
	}

	## A conversion, `toI32(x)`, `toI64(x)` or `toNumber(x)`, or
	## `divTrunc(a, b)`.
	converted : KavaTyping.Walk,
	{
		name : Str,
		arguments : List(Ast.Element),
		at : Ast.Where,
		text : Str,
	} -> (KavaTyping.Walk, KavaTyping.Known)
	converted = |walk, { name, arguments, at, text }| {
		if name == "divTrunc" {
			return match arguments {
				[Single(left), Single(right)] => {
					(after, known) = KavaTyping.binary(walk, { operator: Subtract, left, right, at, want: Free, trap: NoTrap })
					match known {
						Declared(scalar) if KavaTyping.is_integer(scalar) => (KavaTyping.with_trap(after, { at, kind: Divided, scalar }), known)
						_ => {
							why = "`${text}` divides two i32s or two i64s, and ${KavaTyping.described(known)} isn't one: write `Math.floor(a / b)` on numbers"
							(KavaTyping.refused(after, at, why), Declared(I64))
						}
					}
				}
				_ => (KavaTyping.refused(KavaTyping.elements_walked(walk, arguments), at, "`divTrunc` takes two values, `divTrunc(a, b)`"), Declared(I64))
			}
		}
		target = match name {
			"toI32" => I32
			"toI64" => I64
			_ => Number
		}
		match arguments {
			[Single(value)] => {
				(after, known) = KavaTyping.expression(walk, value, Free)
				source = match known {
					Declared(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
					Plain(scalar) if KavaTyping.is_numeric(scalar) => Ok(scalar)
					Literal => Ok(Number)
					_ => Err({})
				}
				match source {
					Ok(scalar) => {
						kept = target == Number or target == scalar or (target == I64 and scalar == I32)
						kind = if kept {
							Kept
						} else {
							Converted(target)
						}
						(KavaTyping.with_trap(after, { at, kind, scalar: target }), Declared(target))
					}
					Err({}) => {
						said = match KavaTyping.fit_why(known, { text: KavaTyping.text_of(value), place: "`${name}`'s value", scalar: Number }) {
							Err(why) => why
							Ok({}) => "`${KavaTyping.text_of(value)}` is no number"
						}
						(KavaTyping.refused(after, at, "${said}: `${name}` takes an i32, an i64 or a number"), Declared(target))
					}
				}
			}
			_ => (KavaTyping.refused(KavaTyping.elements_walked(walk, arguments), at, "`${name}` takes one value"), Declared(target))
		}
	}

	# ---- what the builds write -------------------------------------------------

	index_at : KavaState.State, Ast.Where -> U64
	index_at = |reader, at| {
		is_here = |token| token.line == at.line and token.column == at.column
		reader.tokens.find_first_index(is_here) ?? 0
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
		Name(word) => !["return", "typeof", "void", "new", "delete", "case", "throw", "else", "do", "in", "of", "instanceof", "yield"].contains(word)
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
				if kind == Punct(".") or kind == Punct("?.") {
					$needs_end = True
				} else if is_called and KavaTyping.is_operand_end(kind) {
					$at = $at + 1
					$needs_end = True
				} else if KavaTyping.is_prefix(kind) and !(kind == Punct("-") or kind == Punct("+")) {
					$first = $at
				} else if (kind == Punct("-") or kind == Punct("+")) and !KavaTyping.is_operand_end(before) {
					$first = $at
				} else {
					other = KavaTyping.binary_precedence(kind)
					if other > precedence or (other == precedence and precedence != 13 and other != 0) {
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
						if is_ternary or (other != 0 and (other > precedence or (other == precedence and precedence == 13))) {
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

	Patch : [Open(U64, U64, Str), Close(U64, U64, Str), Swap(Edits.Edit)]

	## The checked and counted builds' edits: each trap written as a checked
	## call, each conversion as its checked function.
	checked_edits : KavaState.State, KavaTyping.Found -> List(Edits.Edit)
	checked_edits = |reader, found| {
		var $patches = []
		for trap in found.traps {
			$patches = List.concat($patches, KavaTyping.patches_of(reader, trap))
		}
		KavaTyping.edits_of($patches)
	}

	## Strip mode's edits: each conversion written as the plain JavaScript it
	## stands for.
	strip_edits : KavaState.State, KavaTyping.Found -> List(Edits.Edit)
	strip_edits = |reader, found| {
		var $edits = []
		for trap in found.traps {
			name_index = KavaTyping.index_at(reader, trap.at)
			named = KavaState.token_at(reader, name_index)
			match trap.kind {
				Converted(_) => {
					$edits = $edits.append({ start: named.start, end: named.end, text: "" })
				}
				Kept => {
					$edits = $edits.append({ start: named.start, end: named.end, text: "" })
				}
				Divided => {
					$edits = List.concat($edits, KavaTyping.division_edits(reader, name_index))
				}
				_ => {}
			}
		}
		$edits
	}

	## `divTrunc(a, b)` as `Math.trunc((a) / (b))`.
	division_edits : KavaState.State, U64 -> List(Edits.Edit)
	division_edits = |reader, name_index| {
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
			{ start: named.start, end: opened.end, text: "Math.trunc((" },
			{ start: comma.start, end: comma.end, text: ") / (" },
			{ start: closed.start, end: closed.end, text: "))" },
		]
	}

	patches_of : KavaState.State, KavaTyping.Trap -> List(KavaTyping.Patch)
	patches_of = |reader, trap| {
		index = KavaTyping.index_at(reader, trap.at)
		here = KavaState.token_at(reader, index)
		named = KavaTyping.name_of(trap.scalar)
		place = KavaChecks.string_literal("${reader.file}, line ${here.line.to_str()}")
		said = |first, last| KavaChecks.string_literal(KavaState.one_line(reader, { first, past: last + 1 }))
		span = |first, last| {
			start = KavaState.token_at(reader, first).start
			end = KavaState.token_at(reader, last).end
			{ start, end, size: end - start }
		}
		match trap.kind {
			Overflow => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(reader, { index, precedence: KavaTyping.binary_precedence(here.kind) })
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said(first, last)}, ${place})"),
				]
			}
			Remainder => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(reader, { index, precedence: 12 })
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_rem_${named}("),
					Swap({ start: here.start, end: here.end, text: "," }),
					Close(whole.end, whole.size, ", ${said(first, last)}, ${place})"),
				]
			}
			Negated => {
				last = KavaTyping.right_end(reader, { index, precedence: 14 })
				whole = span(index, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said(index, last)}, ${place})"),
				]
			}
			Compound(operator_text) => {
				# `x += e` at the name `x`, its operator the next token.
				operator_index = index + 1
				operator_token = KavaState.token_at(reader, operator_index)
				name = KavaState.one_line(reader, { first: index, past: index + 1 })
				last = KavaTyping.right_end(reader, { index: operator_index, precedence: 2 })
				whole = span(index, last)
				opened = if operator_text == "%=" {
					"= $kava_rem_${named}(${name}, ("
				} else {
					plain = Str.drop_suffix(operator_text, "=")
					"= $kava_${named}(${name} ${plain} ("
				}
				[
					Swap({ start: operator_token.start, end: operator_token.end, text: opened }),
					Close(whole.end, whole.size, "), ${said(index, last)}, ${place})"),
				]
			}
			Stepped(step, fixity) => {
				(name_index, last) = match fixity {
					Postfix => (index, index + 1)
					Prefix => (index + 1, index + 1)
				}
				name = KavaState.one_line(reader, { first: name_index, past: name_index + 1 })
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
				written = "${name} = $kava_${named}(${name} ${sign} 1, ${said(index, last)}, ${place})"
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
					Swap({ start: here.start, end: here.end, text: "$kava_div_${named}" }),
					Close(closed.start, 0, ", ${said(index, close_index)}, ${place}"),
				]
			}
			Converted(target) => {
				close_index = KavaState.past_closing(reader, index + 1) - 1
				closed = KavaState.token_at(reader, close_index)
				[
					Swap({ start: here.start, end: here.end, text: "$kava_to_${KavaTyping.name_of(target)}" }),
					Close(closed.start, 0, ", ${place}"),
				]
			}
			Kept => [Swap({ start: here.start, end: here.end, text: "" })]
		}
	}

	## The patches as edits: at one byte, the closings first, the innermost
	## first, then the openings, the outermost first; each swap after them.
	edits_of : List(KavaTyping.Patch) -> List(Edits.Edit)
	edits_of = |patches| {
		var $offsets = []
		for patch in patches {
			match patch {
				Open(at, _, _) => {
					$offsets = $offsets.append(at)
				}
				Close(at, _, _) => {
					$offsets = $offsets.append(at)
				}
				Swap(_) => {}
			}
		}
		var $edits = []
		for offset in $offsets.sort_with(
			|a, b| if a < b {
				Before
			} else if a > b {
				After
			} else {
				Same
			},
		) {
			if !$edits.any(|edit| edit.start == offset and edit.end == offset) {
				size_of = |patch| match patch {
					Open(_, size, _) => size
					Close(_, size, _) => size
					Swap(_) => 0
				}
				is_close_here = |patch| match patch {
					Close(at, _, _) => at == offset
					_ => False
				}
				is_open_here = |patch| match patch {
					Open(at, _, _) => at == offset
					_ => False
				}
				closes = patches.keep_if(is_close_here).sort_with(
					|a, b| if size_of(a) < size_of(b) {
						Before
					} else if size_of(a) > size_of(b) {
						After
					} else {
						Same
					},
				)
				opens = patches.keep_if(is_open_here).sort_with(
					|a, b| if size_of(a) > size_of(b) {
						Before
					} else if size_of(a) < size_of(b) {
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

	## Why js-x86 refuses the program, when the pass found a trap: js-x86
	## doesn't compile one yet, and compiled code must mean what checked
	## mode means.
	uncompiled : KavaTyping.Found -> Try({}, Lexer.Fault)
	uncompiled = |found| match found.traps.first() {
		Ok(trap) => {
			named = KavaTyping.name_of(trap.scalar)
			why = match trap.kind {
				Remainder => "${named} `%` isn't compiled yet: it must trap on a zero divisor"
				Divided => "`divTrunc` isn't compiled yet: it must trap on a zero divisor and on overflow"
				Converted(_) => "a conversion to ${named} isn't compiled yet: it must trap when no ${named} holds the value"
				Kept => "kava's conversions aren't compiled yet"
				_ => "${named} arithmetic isn't compiled yet: it must trap on overflow"
			}
			Err({ why, line: trap.at.line, column: trap.at.column })
		}
		Err(ListWasEmpty) => Ok({})
	}

	## The functions a checked build's traps call, after the program.
	helpers : Str
	helpers = Str.join_with(
		[
			"function $kava_i32(v, what, place) {",
			"  if (v >= -2147483648 && v <= 2147483647) return v;",
			"  $kava_fail(\"kava: i32 overflow: \" + what + \" (\" + place + \")\");",
			"}",
			"function $kava_i64(v, what, place) {",
			"  if (v >= -9007199254740991 && v <= 9007199254740991) return v;",
			"  $kava_fail(\"kava: i64 overflow: \" + what + \" (\" + place + \")\");",
			"}",
			"function $kava_rem_i32(a, b, what, place) {",
			"  if (b === 0) $kava_fail(\"kava: i32 remainder by zero: \" + what + \" (\" + place + \")\");",
			"  return a % b;",
			"}",
			"function $kava_rem_i64(a, b, what, place) {",
			"  if (b === 0) $kava_fail(\"kava: i64 remainder by zero: \" + what + \" (\" + place + \")\");",
			"  return a % b;",
			"}",
			"function $kava_div_i32(a, b, what, place) {",
			"  if (b === 0) $kava_fail(\"kava: i32 division by zero: \" + what + \" (\" + place + \")\");",
			"  return $kava_i32(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_div_i64(a, b, what, place) {",
			"  if (b === 0) $kava_fail(\"kava: i64 division by zero: \" + what + \" (\" + place + \")\");",
			"  return $kava_i64(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_to_i32(v, place) {",
			"  if (Number.isInteger(v) && v >= -2147483648 && v <= 2147483647) return v;",
			"  $kava_fail(\"kava: toI32 of \" + v + \" traps: no i32 holds it (\" + place + \")\");",
			"}",
			"function $kava_to_i64(v, place) {",
			"  if (Number.isSafeInteger(v)) return v;",
			"  $kava_fail(\"kava: toI64 of \" + v + \" traps: no i64 holds it (\" + place + \")\");",
			"}",
			"",
		],
		"\n",
	)
}
