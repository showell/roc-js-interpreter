## This module holds what the type rules proved, as js-x86 reads it beside
## the ownership rules' `Found` (KavaProgram.Read's `traps`): each place an
## integer's operation traps (KavaTyping's `Trap`), with the messages
## checked mode throws there, word for word, so compiled code throws the
## same Error a checked build does.
##
## A message's text is checked mode's (`KavaTyping.helpers`): `kava: i32
## overflow: <what> (<file>, line <n>)`, `kava: i32 remainder by zero: ...`,
## `kava: i64 division by zero: ...`, an item read's `kava: item read outside
## the array: xs[i] (<file>, line <n>)`, and a conversion's `kava: toI32 of
## <value> traps: no i32 holds it (<file>, line <n>)`, whose value is only
## known as the program runs, so it comes as the text before it and the
## text after. `<what>` is the expression's own text on one line, the span
## `KavaTyping.patches_of` wraps for the same trap (its twin: a change to
## one span is a change to look at in the other).
import KavaState
import KavaTyping

KavaFacts :: [].{

	## A trap with what checked mode throws there: `overflow` past the type's
	## range, `zero` for a zero divisor (`%` and `divTrunc`), and `before`
	## and `after` a conversion's value; each "" where the trap has none.
	Trapped : {
		trap : KavaTyping.Trap,
		overflow : Str,
		zero : Str,
		before : Str,
		after : Str,
	}

	## A trap with its messages.
	trap_messages : KavaState.State, KavaTyping.Trap -> KavaFacts.Trapped
	trap_messages = |reader, trap| {
		index = KavaTyping.index_at(reader, trap.at)
		here = KavaState.token_at(reader, index)
		named = KavaTyping.name_of(trap.scalar)
		place = "${reader.file}, line ${here.line.to_str()}"
		said = |first, last| KavaState.one_line(reader, { first, past: last + 1 })
		message = |what, spoken| "kava: ${named} ${what}: ${spoken} (${place})"
		blank = {
			trap,
			overflow: "",
			zero: "",
			before: "",
			after: "",
		}
		match trap.kind {
			Overflow => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(
					reader,
					{ index, precedence: KavaTyping.binary_precedence(here.kind) },
				)
				{ ..blank, overflow: message("overflow", said(first, last)) }
			}
			Remainder => {
				first = KavaTyping.left_start(reader, index)
				last = KavaTyping.right_end(reader, { index, precedence: 12 })
				{ ..blank, zero: message("remainder by zero", said(first, last)) }
			}
			Negated => {
				last = KavaTyping.right_end(reader, { index, precedence: 14 })
				{ ..blank, overflow: message("overflow", said(index, last)) }
			}
			Compound(operator_text) => {
				operator_index = KavaTyping.first_punct(reader, { index, puncts: [operator_text] })
				last = KavaTyping.right_end(reader, { index: operator_index, precedence: 2 })
				spoken = said(index, last)
				if operator_text == "%=" {
					{ ..blank, zero: message("remainder by zero", spoken) }
				} else {
					{ ..blank, overflow: message("overflow", spoken) }
				}
			}
			Stepped(_, fixity) => {
				last = match fixity {
					Postfix => KavaTyping.first_punct(reader, { index, puncts: ["++", "--"] })
					Prefix => KavaTyping.right_end(reader, { index, precedence: 14 })
				}
				{ ..blank, overflow: message("overflow", said(index, last)) }
			}
			Divided => {
				close_index = KavaState.past_closing(reader, index + 1) - 1
				spoken = said(index, close_index)
				{
					..blank,
					overflow: message("overflow", spoken),
					zero: message("division by zero", spoken),
				}
			}
			Converted(target) => {
				converted = KavaTyping.name_of(target)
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
				close_index = KavaState.past_closing(reader, index) - 1
				{ ..blank, overflow: message("overflow", said(index - 3, close_index)) }
			}
			# Thrown as the read lands outside the array: `overflow` is the
			# message past the range, as js-x86 reads it.
			Indexed => {
				close_index = KavaState.past_closing(reader, index) - 1
				first = KavaTyping.object_start(reader, index)
				read = said(first, close_index)
				{ ..blank, overflow: "kava: item read outside the array: ${read} (${place})" }
			}
		}
	}
}
