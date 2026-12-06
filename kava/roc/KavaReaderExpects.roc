## This module holds the rules of a top-level `expect e;` that need no
## expression read: where an `expect` may stand, the refusal of one misplaced
## or used as a name, and the line an `expect` with no `;` would swallow.
## KavaReader.expect_statement reads the statement itself.
import js.Lexer
import KavaState

KavaReaderExpects :: [].{

	## Why a program may not use `expect` as a name: it is kava's.
	expect_named : Str
	expect_named = Str.concat(
		"`expect` is kava's: it states an example at the top level (`expect e;`), ",
		"so a name can't be `expect`: rename it",
	)

	## Whether the token after `expect` starts the expression it states, as
	## opposed to `expect` used as a name (`expect = 1`, `expect.x`).
	is_expect_start : Lexer.TokenKind -> Bool
	is_expect_start = |kind| match kind {
		Name(word) => !["in", "of", "instanceof"].contains(word)
		Number(_) => True
		Text(_) => True
		TemplateWhole(_) => True
		TemplateHead(_) => True
		Punct("!") => True
		Punct("~") => True
		Punct("(") => True
		Punct("[") => True
		Punct("-") => True
		_ => False
	}

	## The refusal of an `expect` that isn't a statement of the top level:
	## one inside a function, a loop or a block, `expect { ... }`, or
	## `expect` used as a name.
	expect_misplaced : KavaState.State -> Lexer.Fault
	expect_misplaced = |reader| {
		next = KavaState.next_token(reader).kind
		if next == Punct("{") {
			KavaState.fault_here(
				reader,
				Str.concat(
					"`expect { ... }` blocks aren't supported: write `expect e;`, ",
					"one boolean expression, at the program's top level",
				),
			)
		} else if KavaReaderExpects.is_expect_start(next) {
			KavaState.fault_here(
				reader,
				Str.concat(
					"`expect` stands at the program's top level alone: ",
					"move it out of its function or block",
				),
			)
		} else {
			KavaState.fault_here(reader, KavaReaderExpects.expect_named)
		}
	}

	## The first token from `first` to the reader's place that starts a line
	## outside every bracket with `(`, `[`, `+`, `-` or a template: JavaScript
	## joins such a line to the one before, so an `expect` whose `;` is
	## missing swallows it.
	joined_line : KavaState.State, U64 -> Try(U64, [NotFound])
	joined_line = |reader, first| {
		var $depth = 0
		var $at = first
		while $at < reader.at {
			token = KavaState.token_at(reader, $at)
			is_joining = match token.kind {
				Punct("(") | Punct("[") | Punct("+") | Punct("-") => True
				TemplateWhole(_) | TemplateHead(_) => True
				_ => False
			}
			if $at > first and $depth == 0 and token.before == NewLine and is_joining {
				return Ok($at)
			}
			$depth = match token.kind {
				Punct("(") | Punct("[") | Punct("{") => $depth + 1
				Punct(")") | Punct("]") | Punct("}") => $depth - 1
				_ => $depth
			}
			$at = $at + 1
		}
		Err(NotFound)
	}

	## Every `expect` read as a top-level `expect e;`: any other is a name,
	## refused (one after `.`, a property's, is JavaScript's own).
	expect_kept_apart : KavaState.State -> Try({}, Lexer.Fault)
	expect_kept_apart = |reader| {
		stated = Set.from_list(reader.expects.map(|expected| expected.keyword))
		var $at = 0
		count = reader.tokens.len()
		while $at < count {
			if KavaState.token_at(reader, $at).kind == Name("expect") and !stated.contains($at) {
				before = if $at == 0 {
					Punct(";")
				} else {
					KavaState.token_at(reader, $at - 1).kind
				}
				if before != Punct(".") and before != Punct("?.") {
					return Err(
						KavaState.fault_here({ ..reader, at: $at }, KavaReaderExpects.expect_named),
					)
				}
			}
			$at = $at + 1
		}
		Ok({})
	}
}
