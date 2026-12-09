## This module holds where an operand starts and ends in the program's
## tokens, for the edits the type rules' builds write (KavaTyping.roc): by
## an operator's precedence and its brackets.
import KavaState
import js.Ast
import js.Lexer

KavaTypingOperands :: [].{
	index_at : KavaState.State, Ast.Where -> U64
	index_at = |reader, at| {
		# The tokens are in the program's order, so the first at or past `at`
		# is found by halving.
		is_before = |token| {
			is_on_the_line = token.line == at.line and token.column < at.column
			token.line < at.line or is_on_the_line
		}
		var $low = 0
		var $high = reader.tokens.len()
		while $low < $high {
			middle = ($low + $high) // 2
			if is_before(KavaState.token_at(reader, middle)) {
				$low = middle + 1
			} else {
				$high = middle
			}
		}
		match reader.tokens.get($low) {
			Ok(token) if token.line == at.line and token.column == at.column => $low
			_ => 0
		}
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
		Name(word) => ![
			"return",
			"typeof",
			"void",
			"new",
			"delete",
			"case",
			"throw",
			"else",
			"do",
			"in",
			"of",
			"instanceof",
			"yield",
		].contains(word)
		Number(_, _) => True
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
		precedence = KavaTypingOperands.binary_precedence(KavaState.token_at(reader, index).kind)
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
						$first = KavaTypingOperands.opener_of(reader, $at)
						$at = $first
						$needs_end = False
					}
					Punct("]") => {
						$first = KavaTypingOperands.opener_of(reader, $at)
						$at = $first
						$needs_end = False
					}
					TemplateTail(_) => {
						$first = KavaTypingOperands.opener_of(reader, $at)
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
						if KavaTypingOperands.is_operand_end(kind) {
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
				is_sign = kind == Punct("-") or kind == Punct("+")
				if kind == Punct(".") or kind == Punct("?.") {
					$needs_end = True
				} else if is_called and KavaTypingOperands.is_operand_end(kind) {
					$at = $at + 1
					$needs_end = True
				} else if KavaTypingOperands.is_prefix(kind) and !is_sign {
					$first = $at
				} else if is_sign and !KavaTypingOperands.is_operand_end(before) {
					$first = $at
				} else {
					other = KavaTypingOperands.binary_precedence(kind)
					is_left_bound = other == precedence and precedence != 13 and other != 0
					if other > precedence or is_left_bound {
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
				if KavaTypingOperands.is_prefix(kind) {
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
							if KavaTypingOperands.is_operand_end(kind) {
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
						other = KavaTypingOperands.binary_precedence(kind)
						is_ternary = precedence == 2 and (kind == Punct("?") or kind == Punct(":"))
						is_right_bound = other == precedence and precedence == 13
						if is_ternary or (other != 0 and (other > precedence or is_right_bound)) {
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

	## The first token of the object an item read's `[` at `index` reads:
	## back over its chain of names, `.`s, calls and item reads.
	object_start : KavaState.State, U64 -> U64
	object_start = |reader, index| {
		var $at = index - 1
		var $first = index - 1
		var $done = index == 0
		while !$done {
			kind = KavaState.token_at(reader, $at).kind
			opened = if kind == Punct(")") or kind == Punct("]") {
				KavaTypingOperands.opener_of(reader, $at)
			} else {
				$at
			}
			$first = opened
			before = if opened == 0 {
				Punct(";")
			} else {
				KavaState.token_at(reader, opened - 1).kind
			}
			is_group = opened != $at
			is_member = before == Punct(".") or before == Punct("?.")
			if is_group and KavaTypingOperands.is_operand_end(before) {
				$at = opened - 1
			} else if !is_group and is_member and opened >= 2 {
				$at = opened - 2
			} else {
				$done = True
			}
		}
		$first
	}

	## The first token from `index`, outside the brackets it meets, that is
	## one of `puncts`.
	first_punct : KavaState.State, { index : U64, puncts : List(Str) } -> U64
	first_punct = |reader, { index, puncts }| {
		var $at = index
		var $found = False
		while !$found {
			kind = KavaState.token_at(reader, $at).kind
			is_wanted = match kind {
				Punct(text) => puncts.contains(text)
				_ => False
			}
			if is_wanted or kind == End {
				$found = True
			} else if kind == Punct("(") or kind == Punct("[") {
				$at = KavaState.past_closing(reader, $at)
			} else {
				$at = $at + 1
			}
		}
		$at
	}
}
