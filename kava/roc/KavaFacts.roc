## This module holds what the type rules proved, as js-x86 reads it beside
## the ownership rules' `Found` (KavaProgram.Read's `traps`): each place an
## integer's operation traps (KavaTypingProved's `Trap`), with the messages
## checked mode throws there, word for word, so compiled code throws the
## same Error a checked build does.
##
## A message's text is checked mode's (`KavaTypingEdits.helpers`): `kava: i32
## overflow: `+` (<file>, line <n>, column <n>)`, `kava: i32 remainder by
## zero: ...`, `kava: i64 division by zero: ...`, an item read's `kava: item
## read outside the array: `[]` (<file>, line <n>, column <n>)`, and a
## conversion's `kava: toI32 of <value> traps: no i32 holds it (<file>, line
## <n>, column <n>)`, whose value is only known as the program runs, so it
## comes as the text before it and the text after. The operator and its
## place are the ones `KavaTypingPatches.patches_of` names for the same
## trap (its twin: a change to one is a change to look at in the other).
import KavaState
import KavaTypingOperands
import KavaTypingPatches
import KavaTypingProved
import KavaTypingShapes

KavaFacts :: [].{

	## A trap with what checked mode throws there: `overflow` past the type's
	## range, `zero` for a zero divisor (`%` and `divTrunc`), `negative` for
	## a negative exponent of a base other than 1 and -1 (`**`), and `before`
	## and `after` a conversion's value; each "" where the trap has none.
	Trapped : {
		trap : KavaTypingProved.Trap,
		overflow : Str,
		zero : Str,
		negative : Str,
		before : Str,
		after : Str,
	}

	## A trap with its messages.
	trap_messages : KavaState.State, KavaTypingProved.Trap -> KavaFacts.Trapped
	trap_messages = |reader, trap| {
		index = KavaTypingOperands.index_at(reader, trap.at)
		named = KavaTypingShapes.name_of(trap.scalar)
		placed = |at| {
			token = KavaState.token_at(reader, at)
			"${reader.file}, line ${token.line.to_str()}, column ${token.column.to_str()}"
		}
		place = placed(index)
		# The operator alone, at its token: quoting the whole operation made a
		# message's size grow with its expression (compile/long_expression.kava).
		message_at = |what, { operator, at }| {
			spoken = "`${operator}`"
			"kava: ${named} ${what}: ${spoken} (${placed(at)})"
		}
		message = |what, operator| message_at(what, { operator, at: index })
		blank = {
			trap,
			overflow: "",
			zero: "",
			negative: "",
			before: "",
			after: "",
		}
		match trap.kind {
			Overflow => {
				spoken = KavaState.one_line(reader, { first: index, past: index + 1 })
				{ ..blank, overflow: message("overflow", spoken) }
			}
			Remainder => { ..blank, zero: message("remainder by zero", "%") }
			Negated => { ..blank, overflow: message("overflow", "-") }
			Compound(operator_text) => {
				operator_index = KavaTypingOperands.first_punct(
					reader,
					{ index, puncts: [operator_text] },
				)
				spoken = { operator: operator_text, at: operator_index }
				if operator_text == "%=" {
					{ ..blank, zero: message_at("remainder by zero", spoken) }
				} else {
					{ ..blank, overflow: message_at("overflow", spoken) }
				}
			}
			Stepped(step, fixity) => {
				operator_index = match fixity {
					Postfix => KavaTypingOperands.first_punct(
						reader,
						{ index, puncts: ["++", "--"] },
					)
					Prefix => index
				}
				operator = if step == Increment {
					"++"
				} else {
					"--"
				}
				{ ..blank, overflow: message_at("overflow", { operator, at: operator_index }) }
			}
			Divided => {
				{
					..blank,
					overflow: message("overflow", "divTrunc"),
					zero: message("division by zero", "divTrunc"),
				}
			}
			Floored => {
				{
					..blank,
					overflow: message("overflow", "divFloor"),
					zero: message("division by zero", "divFloor"),
				}
			}
			Powered => {
				{
					..blank,
					overflow: message("overflow", "**"),
					negative: message("power with a negative exponent", "**"),
				}
			}
			Wrapped => blank
			Converted(target) => {
				converted = KavaTypingShapes.name_of(target)
				function_name = if target == Whole32 {
					"toI32"
				} else {
					"toI64"
				}
				{
					..blank,
					before: "kava: ${function_name} of ",
					after: " traps: no ${converted} holds it (${place})",
				}
			}
			Kept => blank
			Absolute => {
				absolute = { operator: "Math.abs", at: index - 3 }
				{ ..blank, overflow: message_at("overflow", absolute) }
			}
			# Thrown as the read lands outside the array: `overflow` is the
			# message past the range, as js-x86 reads it.
			Indexed => {
				{ ..blank, overflow: "kava: item read outside the array: `[]` (${place})" }
			}
			# An item store's (R1), placed at its target's `[`, as checked
			# mode's patch places it.
			Stored => {
				bracket = KavaTypingPatches.store_parts(reader, index).bracket
				{
					..blank,
					overflow: "kava: item stored outside the array: `[]` (${placed(bracket)})",
				}
			}
			# A Map's `get` or `take` of a key it doesn't hold, placed at the
			# method's name.
			Missing => {
				method = KavaState.one_line(reader, { first: index - 1, past: index })
				got = placed(index - 1)
				{
					..blank,
					overflow: "kava: ${method} of a key the Map doesn't hold: `${method}` (${got})",
				}
			}
		}
	}
}
