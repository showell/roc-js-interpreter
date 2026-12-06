## This module reads `own` and `inout` before a call's argument, and `own`
## after an assignment's `=`: their edits in both modes, the use and hold
## they record, and the refusal of `own`, `lent` or `inout` before a literal
## or a `(`. A `lent` argument reads an expression, so KavaReaderGrammar
## reads it.
import js.Lexer
import Edits
import KavaChecks
import KavaReaderSyntax
import KavaState
import KavaTokens

KavaReaderHolds :: [].{

	## Whether `own`, `lent` or `inout` stands before an array or an object
	## literal (`f(lent [1])`), which JavaScript would read as an index into,
	## or a stray block after, a name nothing declares; or before a `(`
	## (`f(lent (a))`, `own(xs)`), which JavaScript reads as a call of a
	## function of that name. A line's end between them changes nothing
	## (`f(lent` then `[1])` on the next line is still an index): each
	## refused, since the word goes before a variable's bare name (LANGUAGE.md
	## 2.9) and only a variable has an owner to hand over or lend from. A
	## property of that name (`o.lent[0]`, `o.own(x)`) and a function's own
	## name (`function lent(`) are no such word.
	is_held_opener : KavaState.State, Str -> Bool
	is_held_opener = |reader, word| {
		next = KavaState.next_token(reader).kind
		is_literal = next == Punct("[") or next == Punct("{")
		is_call = next == Punct("(")
		is_named = if reader.at == 0 {
			False
		} else {
			previous = KavaState.previous_token(reader).kind
			previous == Punct(".") or previous == Punct("?.") or previous == Name("function")
		}
		is_word = ["own", "lent", "inout"].contains(word)
		is_word and (is_literal or is_call) and !is_named
	}

	## The refusal of `word` before the literal or the parenthesis `opener`
	## opens.
	held_opener_fault : Str, Lexer.TokenKind -> Str
	held_opener_fault = |word, opener| {
		named = if (opener == Punct("[")) "`const xs = [...]`" else "`const o = {...}`"
		no_owner = "a literal has no owner to lend from"
		does = match word {
			"own" => "hands over a variable: a literal has no owner to hand it over"
			"inout" => "lends a variable for change: ${no_owner}; name it first (${named})"
			_ => "lends a variable: ${no_owner}"
		}
		bare = "name it first (${named}) or pass it bare"
		if opener == Punct("(") {
			placed = "`${word}` goes before a variable's bare name, `${word} a`"
			call = "JavaScript reads `${word}(...)` as a call of a function `${word}`"
			"${placed}: ${call}, which KavaScript doesn't allow: drop the parentheses"
		} else if word == "inout" {
			"`inout` ${does}"
		} else {
			"`${word}` ${does}; ${bare}"
		}
	}

	## `own a` among a call's arguments: strip mode deletes `own`; a checked
	## build hands `a`'s value over and leaves a poison in `a`, which throws
	## at any use (KavaChecks.helpers' `$kava_poison`).
	handover : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	handover = |reader| {
		after = KavaState.token_at(reader, reader.at + 2).kind
		is_whole = after == Punct(",") or after == Punct(")")
		fix = "`own` hands over a variable: write `own <name>`"
		KavaReaderHolds.handed_name(reader, { is_whole, fix })
	}

	## `= own a`, a variable handed over by an assignment or a declaration
	## (`o.k = own v`), read as a call's `own a` is.
	assigned_handover : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	assigned_handover = |reader| {
		after = KavaState.token_at(reader, reader.at + 2)
		is_end = match after.kind {
			Punct(";") => True
			Punct(",") => True
			Punct(")") => True
			Punct("}") => True
			End => True
			_ => after.before == NewLine
		}
		fix = "`own` after `=` hands over a variable: write `= own <name>`"
		KavaReaderHolds.handed_name(reader, { is_whole: is_end, fix })
	}

	## `own a`, its name whole when `is_whole`, or the fault `fix` names.
	handed_name : KavaState.State,
	{
		is_whole : Bool,
		fix : Str,
	} -> Try(KavaState.State, Lexer.Fault)
	handed_name = |reader, { is_whole, fix }| {
		keyword = KavaState.token(reader)
		named = KavaState.next_token(reader)
		name = match named.kind {
			Name(word) if is_whole => Ok(word)
			_ => Err(KavaState.fault_here(reader, fix))
		}?
		if reader.code != Ordinary {
			return Err(KavaState.fault_here(reader, "a ghost or a clause can't hand a value over"))
		}
		poisoned = {
			start: keyword.start,
			end: named.end,
			text: KavaChecks.handed_over({
				file: reader.file,
				name: name,
				line: keyword.line,
			}),
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [poisoned] })
		handed = KavaState.with_use(
			edited,
			{
				index: from + 1,
				name: name,
				role: Handed,
			},
		)
		held = handed.argument_holds.append({ index: from + 1, hold: Owned })
		Ok({
			..handed,
			at: from + 2,
			argument_holds: held,
		})
	}

	## `inout a` among a call's arguments, a variable lent for change: both
	## modes delete `inout` (KavaOwnership holds the loan to its rules).
	lending_for_change : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	lending_for_change = |reader| {
		keyword = KavaState.token(reader)
		named = KavaState.next_token(reader)
		after = KavaState.token_at(reader, reader.at + 2).kind
		name = match named.kind {
			Name(word) if after == Punct(",") or after == Punct(")") => Ok(word)
			_ => Err(
				KavaState.fault_here(
					reader,
					"`inout` lends a variable for change: write `inout <name>`",
				),
			)
		}?
		if reader.code != Ordinary {
			return Err(
				KavaState.fault_here(reader, "a ghost or a clause can't lend a value for change"),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [cut] })
		used = KavaState.with_use(
			edited,
			{
				index: from + 1,
				name: name,
				role: Read,
			},
		)
		held = used.argument_holds.append({ index: from + 1, hold: InOut })
		Ok({
			..used,
			at: from + 2,
			argument_holds: held,
		})
	}

	## `own let` or `own const` at the reader's place, of one name: `own`
	## deleted in both modes, a `const` declared as a `let` in a checked build,
	## and the declaration marked owned; the reader stays at `own`.
	owned_marked : KavaState.State -> Try(KavaState.State, Lexer.Fault)
	owned_marked = |reader| {
		keyword = KavaState.token(reader)
		declaring = KavaState.next_token(reader)
		is_const = declaring.kind == Name("const")
		if reader.code != Ordinary {
			return Err(
				KavaState.fault_here(reader, "a ghost or a clause can't declare an owned value"),
			)
		}
		is_named = match KavaState.token_at(reader, reader.at + 2).kind {
			Name(word) => !KavaReaderSyntax.is_keyword(word)
			_ => False
		}
		if !is_named {
			return Err(
				KavaState.fault_here(
					reader,
					"`own let` and `own const` declare a name: write `own let <name> = ...`",
				),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		as_let = {
			start: declaring.start,
			end: declaring.end,
			text: "let",
		}
		checked = if is_const {
			[cut, as_let]
		} else {
			[cut]
		}
		from = reader.at
		edited = KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: checked })
		Ok({
			..edited,
			owned_declared: edited.owned_declared.append({ index: from + 2, fixed: is_const }),
		})
	}

	## The hold word, `own`, `lent` or `inout`, at a call's argument here: the
	## word, with a name or a literal after it on its line.
	held_word : KavaState.State -> [Own, Lent, InOut, Unheld]
	held_word = |reader| {
		next = KavaState.next_token(reader)
		is_held = KavaState.is_next_on_line(reader) and KavaReaderSyntax.is_clause_start(next.kind)
		if !is_held {
			Unheld
		} else if KavaState.is_word(reader, "own") {
			Own
		} else if KavaState.is_word(reader, "lent") {
			Lent
		} else if KavaState.is_word(reader, "inout") {
			InOut
		} else {
			Unheld
		}
	}

	## A parameter's hold, read from its word (`own`, `lent` or `inout`
	## before a name or a pattern on its line), deleted in both modes, and the
	## reader past it; `Shared` and the reader as it was for none.
	parameter_held : KavaState.State -> { reader : KavaState.State, hold : KavaState.Hold }
	parameter_held = |reader| {
		first = KavaState.token(reader)
		is_hold_word = KavaState.is_word(reader, "own") or KavaState.is_word(
			reader,
			"lent",
		) or KavaState.is_word(reader, "inout")
		held_kind = KavaState.next_token(reader).kind
		is_pattern = [
			Punct("{"),
			Punct("["),
			Punct("..."),
		].contains(held_kind)
		is_binding = KavaReaderSyntax.is_clause_start(held_kind) or is_pattern
		is_held = is_hold_word and KavaState.is_next_on_line(reader) and is_binding
		hold = if !is_held {
			Shared
		} else if KavaState.is_word(reader, "own") {
			Owned
		} else if KavaState.is_word(reader, "inout") {
			InOut
		} else {
			Lent
		}
		if is_held {
			cut = Edits.deletion(
				reader.src,
				{
					start: first.start,
					end: first.end,
					side: SpacesAfter,
				},
			)
			{
				reader: KavaState.advance(
					KavaState.with_edits(reader, { strip_edits: [cut], checked_edits: [cut] }),
				),
				hold,
			}
		} else {
			{ reader, hold }
		}
	}

	## The reader past `lent e`, from `keyword`, `e` its tokens from `first`
	## up to the reader's place: strip mode deletes `lent`; a checked build
	## passes a view of `e` that throws at any write, its fault naming `place`.
	lent_marked : KavaState.State,
	{
		keyword : KavaTokens.Spanned,
		first : U64,
		place : Str,
		first_start : U64,
		src : List(U8),
	} -> KavaState.State
	lent_marked = |lent, { keyword, first, place, first_start, src }| {
		text = KavaState.one_line(lent, { first: first, past: lent.at })
		said = KavaChecks.string_literal("kava: lent ${text} failed: it was written (${place})")
		opened = {
			start: keyword.start,
			end: first_start,
			text: "$kava_lend(",
		}
		closed = Edits.insertion(KavaState.previous_token(lent).end, ", ${said})")
		cut = Edits.deletion(
			src,
			{
				start: keyword.start,
				end: keyword.end,
				side: SpacesAfter,
			},
		)
		marked = KavaState.with_edits(lent, { strip_edits: [cut], checked_edits: [opened, closed] })
		{ ..marked, argument_holds: marked.argument_holds.append({ index: first, hold: Lent }) }
	}
}
