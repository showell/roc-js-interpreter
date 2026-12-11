## This module holds how the code around a value handles it, for the
## ownership rules (KavaOwnership.roc): the methods and operands that keep
## or lend it, and a call's argument by its hold and its callee's parameter.
import js.Ast
import KavaOwnershipTypes
import KavaOwnershipNames
import KavaTypingSyntax

KavaOwnershipHandlings :: [].{

	## Methods that may give back their receiver itself (a string's `slice`
	## of the whole, `trim` of nothing to trim): called on an owned value,
	## they would share it.
	self_giving_methods : List(Str)
	self_giving_methods = [
		"slice",
		"substring",
		"trim",
		"trimStart",
		"trimEnd",
		"concat",
		"padStart",
		"padEnd",
		"replace",
		"replaceAll",
		"repeat",
		"toString",
		"valueOf",
		"toUpperCase",
		"toLowerCase",
		"split",
		"at",
	]

	## Whether an operand of `+` makes the sum a new value whatever the other
	## is: a string of at least one character, or a number.
	is_lengthening : Ast.Expression -> Bool
	is_lengthening = |tree| match tree {
		Text(text) => !text.is_empty()
		Number(_, _) => True
		_ => False
	}

	is_console_log : Ast.Expression -> Bool
	is_console_log = |callee| match callee {
		Member(
			Name("console", Global(_), _),
			"log",
			_,
		) => True
		_ => False
	}

	## Whether an expression names the variable anywhere outside a function
	## written in it.
	names_variable : {
		code : Ast.Expression,
		variable : KavaOwnershipTypes.Variable,
	},
	KavaOwnershipTypes.Walk -> Bool
	names_variable = |{ code, variable }, walk| {
		inside = |inner| KavaOwnershipHandlings.names_variable({ code: inner, variable }, walk)
		element_names = |items| items.any(
			|item| match item {
				Single(inner) => inside(inner)
				Spread(inner, _) => inside(inner)
			},
		)
		match code {
			Name(_, slot, _) => match KavaOwnershipNames.variable_of(walk, slot) {
				Ok(named) => named == variable
				Err(_) => False
			}
			Template(_, parts, _) => parts.any(inside)
			ArrayLit(items, _) => element_names(items)
			Unary(_, operand, _) => inside(operand)
			Binary(_, left, right, _) => inside(left) or inside(right)
			Logical(_, left, right) => inside(left) or inside(right)
			Conditional(test, yes, no) => inside(test) or inside(yes) or inside(no)
			Member(object, _, _) => inside(object)
			Index(object, key, _) => inside(object) or inside(key)
			Call(callee, arguments, _) => inside(callee) or element_names(arguments)
			Chain(chain) => inside(chain)
			_ => False
		}
	}

	## The callee's parameter numbered `number`, when the program declares
	## the callee.
	parameter_of : { callee : Ast.Expression, number : U64 },
	KavaOwnershipTypes.Flow -> Try(
		{
			callee : Str,
			name : Str,
			hold : KavaOwnershipTypes.Hold,
		},
		[Unknown],
	)
	parameter_of = |{ callee, number }, flow| match callee {
		Name(_, slot, _) =>
			match KavaOwnershipNames.variable_of(flow.walk, slot) {
				Ok(variable) =>
					match flow.gathered.callees.get(variable) {
						Ok(found) =>
							match found.holds.get(number) {
								Ok(held) => Ok({
									callee: found.name,
									name: held.name,
									hold: held.hold,
								})
								Err(OutOfBounds) => Err(Unknown)
							}
						Err(KeyNotFound) => Err(Unknown)
					}
				Err(Unplaced) => Err(Unknown)
			}
		_ => Err(Unknown)
	}

	## How a call's argument is handled, given its hold and the callee's
	## parameter: or why the rules refuse it.
	argument_handling : {
		tree : Ast.Expression,
		hold : KavaOwnershipTypes.Hold,
		parameter : Try(
			{
				callee : Str,
				name : Str,
				hold : KavaOwnershipTypes.Hold,
			},
			[Unknown],
		),
	},
	Bool -> Try(KavaOwnershipTypes.Handling, Str)
	argument_handling = |{ tree, hold, parameter }, is_log| {
		written = match tree {
			Name(name, _, _) => name
			_ => "the argument"
		}
		match (hold, parameter) {
			(InOut, Ok(held)) if held.hold != InOut => {
				Err("`${held.callee}`'s parameter `${held.name}` is not `inout`")
			}
			(_, Ok(held)) if held.hold == InOut and hold != InOut => {
				lends = "`${held.callee}` lends its parameter `${held.name}` for change"
				if KavaOwnershipHandlings.is_name(tree) {
					Err("${lends}: write `inout ${written}`")
				} else {
					argument = KavaTypingSyntax.text_of(tree)
					copied = "copy `${argument}` to a local, write `inout` before the local"
					Err("${lends}, and `inout` lends only a variable: ${copied}, and store it back")
				}
			}
			(Shared, Ok(held)) if held.hold == Owned and KavaOwnershipHandlings.is_name(tree) => {
				takes = "`${held.callee}` takes its parameter `${held.name}`"
				Err("${takes}: hand `${written}` over (`own ${written}`)")
			}
			(Lent, Ok(held)) if held.hold == Owned => {
				takes = "`${held.callee}` takes its parameter `${held.name}`, so a loan won't do"
				Err("${takes}: hand `${written}` over (`own ${written}`)")
			}
			(Owned, _) => Ok(Handed)
			(Lent, _) => Ok(Lent)
			(InOut, _) => Ok(LentForChange)
			(Shared, Ok(held)) if held.hold == Lent => Ok(Lent)
			(Shared, _) if is_log => Ok(Lent)
			(Shared, _) => Ok(Kept)
		}
	}

	## Whether a call names the variable of its `inout` argument numbered
	## `number` anywhere else.
	is_lent_twice : {
		callee : Ast.Expression,
		arguments : List(Ast.Element),
		number : U64,
		variable : KavaOwnershipTypes.Variable,
	},
	KavaOwnershipTypes.Walk -> Bool
	is_lent_twice = |{ callee, arguments, number, variable }, walk| {
		names = |inner| KavaOwnershipHandlings.names_variable({ code: inner, variable }, walk)
		others = arguments.drop_at(number)
		is_named_again = others.any(
			|other| match other {
				Single(inner) => names(inner)
				Spread(inner, _) => names(inner)
			},
		)
		is_named_again or names(callee)
	}

	is_name : Ast.Expression -> Bool
	is_name = |tree| match tree {
		Name(_, _, _) => True
		_ => False
	}
}
