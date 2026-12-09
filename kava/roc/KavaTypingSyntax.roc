## This module holds what the type rules (KavaTyping.roc) read of the
## program's tree alone: an expression's text and place as a message writes
## them, an operator's kind, and whether a body ends before its end.
import KavaChecks
import js.Ast

KavaTypingSyntax :: [].{

	## What a refused `**` says it takes: the allow-list (LANGUAGE.md, 2.2),
	## in every program's refusal, typed or not.
	power_allowed : Str
	power_allowed = Str.concat(
		"`**` takes two i32s or two i64s (an integer literal takes the other side's type); ",
		"any other power needs a function of your own, with no operator",
	)

	## The value an item read reads from at its root: `xs` of `xs[i][j]`.
	indexed_root : Ast.Expression -> Ast.Expression
	indexed_root = |code| match code {
		Index(object, _, _) => KavaTypingSyntax.indexed_root(object)
		_ => code
	}

	## Whether an expression is a quotient, `a / b`.
	is_quotient : Ast.Expression -> Bool
	is_quotient = |code| match code {
		Binary(Divide, _, _, _) => True
		_ => False
	}

	## Where an expression starts, or `fallback` for one the tree doesn't
	## place.
	place_of : Ast.Expression, Ast.Where -> Ast.Where
	place_of = |code, fallback| KavaTypingSyntax.first_place(code) ?? fallback

	## Where an expression starts, or `Unplaced` for one the tree doesn't
	## place (a literal, or a logical or conditional one that starts with
	## one).
	first_place : Ast.Expression -> Try(Ast.Where, [Unplaced])
	first_place = |code| {
		within = |inner, at| Ok(KavaTypingSyntax.first_place(inner) ?? at)
		match code {
			Name(_, _, at) => Ok(at)
			Binary(_, left, _, at) => within(left, at)
			Unary(_, _, at) => Ok(at)
			Assign(_, _, _, at) => Ok(at)
			Update(_, _, _, at) => Ok(at)
			Member(object, _, at) => within(object, at)
			Index(object, _, at) => within(object, at)
			Call(callee, _, at) => within(callee, at)
			Logical(_, left, _) => KavaTypingSyntax.first_place(left)
			Conditional(test, _, _) => KavaTypingSyntax.first_place(test)
			New(_, _, at) => Ok(at)
			_ => Err(Unplaced)
		}
	}

	number_text : F64 -> Str
	number_text = |value| {
		limit = 18446744073709551615.0
		is_whole = value.div_trunc_by(1.0) == value and value > -limit and value < limit
		if !is_whole {
			value.to_str()
		} else if value < 0.0 {
			"-${KavaTypingSyntax.number_text(-value)}"
		} else {
			why = "KavaTypingSyntax.number_text: a whole number under 2^64 is a U64"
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
			Binary(_, _, _, _) => "(${KavaTypingSyntax.text_of(part)})"
			Logical(_, _, _) => "(${KavaTypingSyntax.text_of(part)})"
			Conditional(_, _, _) => "(${KavaTypingSyntax.text_of(part)})"
			Assign(_, _, _, _) => "(${KavaTypingSyntax.text_of(part)})"
			_ => KavaTypingSyntax.text_of(part)
		}
		listed = |items| Str.join_with(
			items.map(
				|item| match item {
					Single(value) => KavaTypingSyntax.text_of(value)
					Spread(value, _) => "...${KavaTypingSyntax.text_of(value)}"
				},
			),
			", ",
		)
		match code {
			Number(value, _) => KavaTypingSyntax.number_text(value)
			Text(text) => KavaChecks.string_literal(text)
			Template(_, _, _) => "a template"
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
			) => "${inner(left)} ${KavaTypingSyntax.operator_spelling(operator)} ${inner(right)}"
			Logical(And, left, right) => "${inner(left)} && ${inner(right)}"
			Logical(Or, left, right) => "${inner(left)} || ${inner(right)}"
			Logical(Nullish, left, right) => "${inner(left)} ?? ${inner(right)}"
			Conditional(test, yes, no) => "${inner(test)} ? ${inner(yes)} : ${inner(no)}"
			Assign(
				target,
				Set,
				value,
				_,
			) => "${KavaTypingSyntax.target_text(target)} = ${inner(value)}"
			Assign(target, Combine(operator), value, _) => {
				spelled = KavaTypingSyntax.operator_spelling(operator)
				"${KavaTypingSyntax.target_text(target)} ${spelled}= ${inner(value)}"
			}
			Assign(
				target,
				_,
				value,
				_,
			) => "${KavaTypingSyntax.target_text(target)} ??= ${inner(value)}"
			Update(target, Increment, Prefix, _) => "++${KavaTypingSyntax.target_text(target)}"
			Update(target, Decrement, Prefix, _) => "--${KavaTypingSyntax.target_text(target)}"
			Update(target, Increment, Postfix, _) => "${KavaTypingSyntax.target_text(target)}++"
			Update(target, Decrement, Postfix, _) => "${KavaTypingSyntax.target_text(target)}--"
			Member(object, key, _) => "${inner(object)}.${key}"
			Index(object, key, _) => "${inner(object)}[${KavaTypingSyntax.text_of(key)}]"
			Call(callee, arguments, _) => "${inner(callee)}(${listed(arguments)})"
			New(callee, arguments, _) => "new ${inner(callee)}(${listed(arguments)})"
			OptionalMember(object, key, _) => "${inner(object)}?.${key}"
			OptionalIndex(object, key, _) => "${inner(object)}?.[${KavaTypingSyntax.text_of(key)}]"
			OptionalCall(callee, arguments, _) => "${inner(callee)}?.(${listed(arguments)})"
			Chain(chain) => KavaTypingSyntax.text_of(chain)
			Function(_) => "a function"
			_ => "an expression"
		}
	}

	target_text : Ast.Target -> Str
	target_text = |target| match target {
		ToName(name, _, _) => name
		ToMember(object, key) => "${KavaTypingSyntax.text_of(object)}.${key}"
		ToIndex(
			object,
			key,
		) => "${KavaTypingSyntax.text_of(object)}[${KavaTypingSyntax.text_of(key)}]"
	}

	pattern_leaves : Ast.Pattern -> List(Ast.Target)
	pattern_leaves = |pattern| {
		rest_leaves = |rest| match rest {
			RestOf(inner) => KavaTypingSyntax.pattern_leaves(inner)
			NoRest => []
		}
		match pattern {
			Leaf(target) => [target]
			ArrayPattern(items, rest) => {
				var $leaves = []
				for item in items {
					match item {
						Item(inner, _) => {
							$leaves = List.concat($leaves, KavaTypingSyntax.pattern_leaves(inner))
						}
						Hole => {}
					}
				}
				List.concat($leaves, rest_leaves(rest))
			}
			ObjectPattern(properties, rest) => {
				var $leaves = []
				for property in properties {
					$leaves = List.concat(
						$leaves,
						KavaTypingSyntax.pattern_leaves(property.pattern),
					)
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

	## Whether a declared name is a class's table or constructor, as its
	## desugaring names them.
	is_class_part : Str -> Bool
	is_class_part = |name| name.starts_with("#methods ") or name.starts_with("#construct ")

	## Whether no way reaches the end of the statements. A function declared
	## among them is hoisted to their start, not run where it is written, so
	## the last statement that runs decides: one declared after a final
	## `return` leaves the `return` last.
	ends : List(Ast.Statement) -> Bool
	ends = |codes| match codes.drop_if(KavaTypingSyntax.is_hoisted).last() {
		Ok(last) => KavaTypingSyntax.statement_ends(last)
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
		If(
			_,
			yes,
			no,
		) => KavaTypingSyntax.statement_ends(yes) and KavaTypingSyntax.statement_ends(no)
		BlockStatement(inner) => KavaTypingSyntax.ends(inner.statements)
		Try({ block: tried, handler: Caught(clause), .. }) => {
			tried_ends = KavaTypingSyntax.ends(tried.statements)
			tried_ends and KavaTypingSyntax.ends(clause.body.statements)
		}
		# A `switch` with a `default` ends when its last case ends and no
		# `break` leaves it: every case falls through to the last.
		Switch(switch) => {
			has_default = switch.cases.any(|each| each.test == Otherwise)
			last_ends = match switch.cases.last() {
				Ok(final_case) => KavaTypingSyntax.ends(final_case.statements)
				Err(ListWasEmpty) => False
			}
			broken = switch.cases.any(|each| each.statements.any(KavaTypingSyntax.breaks_out))
			has_default and last_ends and !broken
		}
		# A `break` to its label leaves it, and the code after it runs.
		Labelled(label, body) => {
			KavaTypingSyntax.statement_ends(body) and !KavaTypingSyntax.breaks_to(body, label)
		}
		_ => False
	}

	## Whether an unlabelled `break` in the statement leaves the `switch` or
	## the loop around it. A loop or a `switch` inside has its own.
	breaks_out : Ast.Statement -> Bool
	breaks_out = |code| {
		inside = |codes| codes.any(KavaTypingSyntax.breaks_out)
		match code {
			Break(Unlabelled) => True
			If(_, yes, no) => KavaTypingSyntax.breaks_out(yes) or KavaTypingSyntax.breaks_out(no)
			BlockStatement(inner) => inside(inner.statements)
			Labelled(_, body) => KavaTypingSyntax.breaks_out(body)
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
			_ => False
		}
	}

	## Whether a `break` inside the statement leaves the statement labelled
	## `label`, by its number. A function written inside is another
	## function's code, and no `break` leaves it.
	breaks_to : Ast.Statement, U64 -> Bool
	breaks_to = |code, label| {
		inside = |codes| codes.any(|each| KavaTypingSyntax.breaks_to(each, label))
		match code {
			Break(Named(named)) => named == label
			If(
				_,
				yes,
				no,
			) => KavaTypingSyntax.breaks_to(yes, label) or KavaTypingSyntax.breaks_to(no, label)
			While(loop) => KavaTypingSyntax.breaks_to(loop.body, label)
			For(loop) => KavaTypingSyntax.breaks_to(loop.body, label)
			ForOf(loop) => KavaTypingSyntax.breaks_to(loop.body, label)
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
			Labelled(_, body) => KavaTypingSyntax.breaks_to(body, label)
			_ => False
		}
	}

	## The name a method is called on, `text` of `text.indexOf(".")`.
	method_receiver : Ast.Expression -> Try(Str, [NoReceiver])
	method_receiver = |code| match code {
		Call(callee, _, _) =>
			match callee {
				Member(object, _, _) =>
					match object {
						Name(name, _, _) => Ok(name)
						_ => Err(NoReceiver)
					}
				_ => Err(NoReceiver)
			}
		_ => Err(NoReceiver)
	}

	## Whether a function's statements return a closure: a function, or an
	## object holding one (`return { add(x) { ... }, value: () => sum }`).
	## A function written inside is another function's code, and its
	## `return`s are its own.
	returns_closure : List(Ast.Statement) -> Bool
	returns_closure = |codes| codes.any(KavaTypingSyntax.statement_returns_closure)

	statement_returns_closure : Ast.Statement -> Bool
	statement_returns_closure = |code| {
		inside = |block| KavaTypingSyntax.returns_closure(block.statements)
		match code {
			Return(Function(_)) => True
			Return(ObjectLit(parts)) => parts.any(
				|part|
					match part {
						Field({ value: Function(_), .. }) => True
						_ => False
					},
			)
			If(_, yes, no) => {
				yes_returns = KavaTypingSyntax.statement_returns_closure(yes)
				yes_returns or KavaTypingSyntax.statement_returns_closure(no)
			}
			While(loop) => KavaTypingSyntax.statement_returns_closure(loop.body)
			For(loop) => KavaTypingSyntax.statement_returns_closure(loop.body)
			ForOf(loop) => KavaTypingSyntax.statement_returns_closure(loop.body)
			BlockStatement(block) => inside(block)
			Try({ block: tried, handler, finalizer }) => {
				caught = match handler {
					Caught(clause) => inside(clause.body)
					Uncaught => False
				}
				finally_returns = match finalizer {
					Finally(final_block) => inside(final_block)
					NoFinally => False
				}
				inside(tried) or caught or finally_returns
			}
			Switch(switch) => switch.cases.any(
				|each| KavaTypingSyntax.returns_closure(each.statements),
			)
			Labelled(_, body) => KavaTypingSyntax.statement_returns_closure(body)
			_ => False
		}
	}

	## F25: an optional chain's tree with each `?.` step made its plain
	## step, at the same places, down the chain's object and callee.
	plain_of : Ast.Expression -> Ast.Expression
	plain_of = |code| match code {
		OptionalMember(object, key, at) => Member(KavaTypingSyntax.plain_of(object), key, at)
		OptionalIndex(object, key, at) => Index(KavaTypingSyntax.plain_of(object), key, at)
		OptionalCall(callee, arguments, at) => Call(
			KavaTypingSyntax.plain_of(callee),
			arguments,
			at,
		)
		Member(object, key, at) => Member(KavaTypingSyntax.plain_of(object), key, at)
		Index(object, key, at) => Index(KavaTypingSyntax.plain_of(object), key, at)
		Call(callee, arguments, at) => Call(KavaTypingSyntax.plain_of(callee), arguments, at)
		_ => code
	}

	comparator_name : Str
	comparator_name = "the comparator"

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

	compound_text : Ast.BinaryOperator -> Str
	compound_text = |operator| "${KavaTypingSyntax.operator_spelling(operator)}="

	## Whether a call's first argument is a spread.
	is_spread_first : List(Ast.Element) -> Bool
	is_spread_first = |arguments| match arguments.first() {
		Ok(Spread(_, _)) => True
		_ => False
	}
}
