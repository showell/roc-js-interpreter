## This module holds the patches a trap writes in checked and counted
## builds (KavaTyping.roc, KavaTypingEdits.roc): each checked call's
## opening and closing text by its token.
import Edits
import KavaChecks
import KavaState
import KavaTypingOperands
import KavaTypingProved
import KavaTypingShapes

KavaTypingPatches :: [].{
	Patch : [
		Open(U64, U64, Str),
		Close(U64, U64, Str),
		Swap(Edits.Edit),
	]

	patches_of : KavaState.State, KavaTypingProved.Trap -> List(KavaTypingPatches.Patch)
	patches_of = |reader, trap| {
		index = KavaTypingOperands.index_at(reader, trap.at)
		here = KavaState.token_at(reader, index)
		named = KavaTypingShapes.name_of(trap.scalar)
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
				first = KavaTypingOperands.left_start(reader, index)
				last = KavaTypingOperands.right_end(
					reader,
					{ index, precedence: KavaTypingOperands.binary_precedence(here.kind) },
				)
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said(spoken, index)})"),
				]
			}
			Remainder => {
				first = KavaTypingOperands.left_start(reader, index)
				last = KavaTypingOperands.right_end(reader, { index, precedence: 12 })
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
			Powered => {
				# `a ** b` as `$kava_pow_i32(a, b, ...)`: Roc's square and multiply
				# (`helpers`), each product checked.
				first = KavaTypingOperands.left_start(reader, index)
				last = KavaTypingOperands.right_end(
					reader,
					{ index, precedence: KavaTypingOperands.binary_precedence(here.kind) },
				)
				whole = span(first, last)
				[
					Open(whole.start, whole.size, "$kava_pow_${named}("),
					Swap({
						start: here.start,
						end: here.end,
						text: ",",
					}),
					Close(whole.end, whole.size, ", ${said("**", index)})"),
				]
			}
			Negated => {
				last = KavaTypingOperands.right_end(reader, { index, precedence: 14 })
				whole = span(index, last)
				[
					Open(whole.start, whole.size, "$kava_${named}("),
					Close(whole.end, whole.size, ", ${said("-", index)})"),
				]
			}
			Compound(operator_text) => {
				# `x += e` or `r.n += e` at its target, its operator after it.
				operator_index = KavaTypingOperands.first_punct(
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
				last = KavaTypingOperands.right_end(
					reader,
					{ index: operator_index, precedence: 2 },
				)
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
						operator_index = KavaTypingOperands.first_punct(
							reader,
							{ index, puncts: ["++", "--"] },
						)
						(index, operator_index, operator_index, operator_index)
					}
					Prefix => {
						target_end = KavaTypingOperands.right_end(reader, { index, precedence: 14 })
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
					# Its size is the whole call's, so a trap on its last argument
					# that ends at the same byte closes first (an inner check's
					# labels before the division's).
					Close(
						closed.start,
						span(index, close_index).size,
						", ${said("divTrunc", index)}",
					),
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
					Close(
						closed.start,
						span(index, close_index).size,
						", ${said("divFloor", index)}",
					),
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
						text: "$kava_to_${KavaTypingShapes.name_of(target)}",
					}),
					Close(closed.start, span(index, close_index).size, ", ${place}"),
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
				first = KavaTypingOperands.object_start(reader, index)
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
				KavaTypingPatches.held_patches(reader, { index, said: said(method, index - 1) })
			}
			Stored => {
				# `xs[i] = v` as `$kava_slot(xs, (i), ...).item = v`: the slot's
				# setter tests the index when the store lands, after `v` is
				# walked, against the length then, as JavaScript's store does.
				parts = KavaTypingPatches.store_parts(reader, index)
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
			if is_paren and KavaTypingOperands.opener_of(reader, $closing) == index + $wrapped {
				$wrapped = $wrapped + 1
				$closing = $closing - 1
			} else {
				$unwrapping = False
			}
		}
		{ first: index + $wrapped, bracket: KavaTypingOperands.opener_of(reader, $closing) }
	}

	## A Map's `get`, its trap at its `(`, as `$kava_held(m.get(k), ...)`:
	## a typed Map holds no `undefined`, so its answer is one exactly when
	## the key isn't there.
	held_patches : KavaState.State, { index : U64, said : Str } -> List(KavaTypingPatches.Patch)
	held_patches = |reader, { index, said }| {
		first = KavaTypingOperands.object_start(reader, index - 2)
		close_index = KavaState.past_closing(reader, index) - 1
		start = KavaState.token_at(reader, first).start
		end = KavaState.token_at(reader, close_index).end
		[Open(start, end - start, "$kava_held("), Close(end, end - start, ", ${said})")]
	}
}
