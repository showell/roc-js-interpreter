## This module reads a KavaScript program: JavaScript, as the subset writes
## it, with KavaScript's additions. It reads statements by recursive descent
## and expressions only as far as it must, by their brackets: what it needs
## of them is where they end, the functions written inside them, and every
## name each one meets (`KavaState.Use`). Everything else about the
## JavaScript is the subset's own parser's to judge, which Kava.roc runs on
## the program once its additions are taken out.
##
## Each addition stands where today's JavaScript has a syntax error, or
## where TypeScript writes a type, so no JavaScript program changes meaning:
##
## - **Contracts,** between a function's parameters (and its result's type)
##   and its body: `requires e`, `ensures e` (which reads `result` and
##   `old(x)`, `x` as it was at entry), and a cost claim: `cost constant`,
##   `cost linear(e)` or `cost quadratic(e)`, `e` one expression, the size
##   the claim is over (`cost_clause` has the rest).
## - **Loops:** `invariant e` and a cost claim after a `while`'s or a
##   `for`'s head, its expression on the keyword's line and not starting
##   with `(`, `+` or `-` (or JavaScript would read a call or an operator).
## - **Classes:** `invariant e;` among the members, holding after the
##   constructor and every method that isn't static.
## - **Ghosts:** `ghost let x = e;`, `ghost <statement>`, `ghost { ... }`
##   and, in a class, `ghost f = e;`, the next token on the keyword's line.
## - **Types,** after a `:`: a parameter's, a result's (after the
##   parameters), and a `let`'s or a `const`'s (KavaTypes has their grammar);
##   and an alias, `type Name = T;` at the top level, which names `T`
##   wherever a type is written (KavaTypingAliases).
## - **`own` and `lent`,** before a parameter, and before a call's argument
##   (`push(own a, 4)`, `total(lent xs)`); `own` also after an assignment's
##   or a declaration's `=`, before a name the expression is (`o.k = own v`).
##
## The reader writes the edits of both output modes as it reads (KavaState),
## and KavaChecks writes each function's checks once its body is read.
## KavaReaderGrammar reads every statement and expression; the KavaReader*
## modules beside it hold what that descent reads without recursing.
import js.Lexer
import KavaReaderExpects
import KavaReaderGrammar
import KavaReaderSyntax
import KavaState
import KavaTypingAliases

KavaReader :: [].{

	## The whole program, read.
	program : KavaState.Source -> Try(KavaState.State, Lexer.Fault)
	program = |source| {
		scanned = KavaTypingAliases.scanned_in(source.tokens)?
		var $reader = {
			..KavaState.start_of(source),
			aliases: scanned.aliases,
			alias_starts: scanned.starts,
		}
		while KavaState.token($reader).kind != End {
			if KavaState.is_punct($reader, "}") {
				return Err(KavaState.fault_here($reader, "a `}` that closes nothing"))
			}
			$reader = if KavaState.is_word($reader, "expect") {
				KavaReader.expect_statement($reader)?
			} else {
				KavaReaderGrammar.statement($reader)?
			}
		}
		KavaReaderExpects.expect_kept_apart($reader)?
		Ok($reader)
	}

	## Where an expect's expression stops: at the end of its statement.
	expect_stop : KavaReaderSyntax.Stop
	expect_stop = AtStatementEnd

	## `expect e;` at the top level: the passes read `e;` in its place, as
	## ordinary code of the top level (KavaOwnership.tree_of), and strip,
	## checked and counted modes erase it whole. An expression that starts
	## with `(`, `[` or `-` follows a `;`, so the statement before can't run
	## on into it once `expect` is blanked out, and the expect ends with its
	## own `;` (`joined_line`).
	expect_statement : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	expect_statement = |reader| {
		next = KavaState.next_token(reader).kind
		if next == Punct("{") or !KavaReaderExpects.is_expect_start(next) {
			return Err(KavaReaderExpects.expect_misplaced(reader))
		}
		follows_semicolon = reader.at == 0 or KavaState.previous_token(reader).kind == Punct(";")
		is_joining = next == Punct("(") or next == Punct("[") or next == Punct("-")
		if is_joining and !follows_semicolon {
			first = KavaState.spelling(reader, reader.at + 1)
			why = "an `expect` whose expression starts with ${first} follows a `;`"
			return Err(KavaState.fault_here(reader, "${why}: end the statement before it with `;`"))
		}
		# The keyword's place and token, taken before the reader is handed on.
		keyword = reader.at
		word = KavaState.token(reader)
		read = KavaReaderGrammar.expression(KavaState.advance(reader), KavaReader.expect_stop)?
		# Every expect ends with its own `;`, so none ends where JavaScript
		# would insert one, and none runs on into the line after it.
		missing = "an `expect` ends with `;`"
		match KavaReaderExpects.joined_line(read, keyword + 1) {
			Ok(at) => {
				first = KavaState.spelling(read, at)
				joins = "reads as part of the `expect` above it"
				why = "${missing}: the line starting with ${first} ${joins}"
				return Err(KavaState.fault_here({ ..read, at }, why))
			}
			Err(NotFound) => {}
		}
		if !KavaState.is_punct(read, ";") {
			found = KavaState.spelling(read, read.at)
			return Err(KavaState.fault_here(read, "${missing}, not ${found}"))
		}
		ended = KavaState.advance(read)
		# The expect's span, read once here (KavaState.ExpectSpan).
		semicolon = KavaState.token(read)
		span = {
			start: word.start,
			end: semicolon.end,
			first: { line: word.line, column: word.column },
			# A `;` is one column wide.
			past: { line: semicolon.line, column: semicolon.column + 1 },
		}
		expected = { keyword, past: ended.at, span }
		Ok({ ..ended, expects: ended.expects.append(expected) })
	}
}
