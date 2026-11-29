## This module writes a KavaScript program as one of kava's modes writes
## it (Kava.roc's header): `Strip`, `Check` or `Count`, from the program
## read as js-x86 reads it (KavaProgram.read). Kava.roc, kava's own command,
## writes with `EnforcedOnly`, so an addition whose enforcement isn't built
## refuses the program; KavaDrafts.roc, the drafts harness, writes with
## `Drafts`, so the checked build of a draft runs under node and the code
## that writes it stays tested.
import js.Lexer
import Edits
import KavaChecks
import KavaCost
import KavaOwnership
import KavaProgram
import KavaRules
import KavaState
import KavaTyping

KavaOutput :: [].{
	Writing : [Strip, Check, Count]

	## A program's text, the file it came from, the mode to write it in, and
	## whether additions not yet enforced refuse it.
	Request : {
		file : Str,
		text : Str,
		mode : KavaOutput.Writing,
		additions : [EnforcedOnly, Drafts],
	}

	## The program as `mode` writes it, or why it is refused.
	output_of : KavaOutput.Request -> Try(Str, Lexer.Fault)
	output_of = |request| {
		text = request.text
		src = text.to_utf8()
		# Counted mode is the cost runner's build, which measures a claim the
		# static check refuses: the measurement is the second opinion.
		claims = if request.mode == Count {
			Measured
		} else {
			Checked
		}
		read = KavaProgram.read({
			file: request.file,
			text,
			claims,
			additions: request.additions,
		})?
		reader = read.reader
		takes = taken_edits(reader, read.found)?
		strip_all = reader.strip_edits.concat(KavaTyping.strip_edits(reader, read.typing))
		stripped_text = applied_or_fault(src, strip_all.concat(takes))?
		# Strip mode writes kava's `take` after the program, where it is
		# hoisted, only when the program calls it.
		stripped = if takes.is_empty() {
			stripped_text
		} else if stripped_text.ends_with("\n") {
			"${stripped_text}${KavaChecks.take_method}"
		} else {
			"${stripped_text}\n${KavaChecks.take_method}"
		}
		owned = owned_of(reader, read.found)
		# Each trap's edits go first, so at one byte its call opens before any
		# other edit there.
		live = KavaRules.live_reads(reader, owned.moved)
		written = reader.checked_edits.concat(live)
		ordinary = written.concat(takes)
		checked_edits = List.concat(KavaTyping.checked_edits(reader, read.typing), ordinary)
		helpers = "${KavaChecks.helpers}${KavaTyping.helpers}"
		match request.mode {
			Strip => Ok(stripped)
			Check => {
				if checked_edits.is_empty() {
					Ok(text)
				} else {
					checked = applied_or_fault(src, checked_edits)?
					ended = if checked.ends_with("\n") {
						checked
					} else {
						"${checked}\n"
					}
					Ok("${ended}${helpers}")
				}
			}
			Count => {
				# An owned append is O(1) amortized (it appends in place), so the
				# counter charges it nothing past its loop's trip.
				counted_reader = {
					..reader,
					sites: reader.sites.drop_if(|site| owned.appended.contains(site.index)),
				}
				edits = List.concat(checked_edits, KavaCost.edits(counted_reader))
				counted = applied_or_fault(src, edits)?
				ended = if counted.ends_with("\n") {
					counted
				} else {
					"${counted}\n"
				}
				Ok("${ended}${helpers}${KavaCost.helpers(counted_reader)}")
			}
		}
	}
}

## What the ownership rules found (KavaProgram.read's `found`), as the
## reader's tokens: each hand-over's, and each owned append's name's.
owned_of : KavaState.State, KavaOwnership.Found -> { moved : List(U64), appended : List(U64) }
owned_of = |reader, found| {
	index_of = |place| {
		is_here = |token| token.line == place.line and token.column == place.column
		placed = "Kava.owned_of: the rules place names at tokens"
		reader.tokens.find_first_index(is_here) ?? crash placed
	}
	{ moved: found.moves.map(index_of), appended: found.appends.map(|made| index_of(made.name)) }
}

## Each `take` the ownership rules placed, by its `.` or `?.`, written as
## kava's method: `m.take(k)` as `m[$kava_take()](k)`, `m?.take(k)` as
## `m?.[$kava_take()](k)` (KavaChecks.take_method).
taken_edits : KavaState.State, KavaOwnership.Found -> Try(List(Edits.Edit), Lexer.Fault)
taken_edits = |reader, found| {
	var $edits = []
	for place in found.takes {
		is_here = |token| token.line == place.line and token.column == place.column
		placed = "KavaOutput.taken_edits: the rules place a `take` at its dot"
		index = reader.tokens.find_first_index(is_here) ?? crash placed
		dot = KavaState.token_at(reader, index)
		opened = KavaState.token_at(reader, index + 2)
		if opened.kind != Punct("(") {
			return Err({
				why: "a `take` with no `(` after it, a fault of kava's own",
				line: dot.line,
				column: dot.column,
			})
		}
		start = if dot.kind == Punct("?.") {
			KavaState.token_at(reader, index + 1).start
		} else {
			dot.start
		}
		$edits = $edits.append({
			start: start,
			end: opened.end,
			text: "[$kava_take()](",
		})
	}
	Ok($edits)
}

applied_or_fault : List(U8), List(Edits.Edit) -> Try(Str, Lexer.Fault)
applied_or_fault = |src, edits| match Edits.text_with(src, edits) {
	Ok(text) => Ok(text)
	Err(Overlapping(at)) => Err({
		why: "two of KavaScript's edits overlap at byte ${at.to_str()}, a fault of kava's own",
		line: 0,
		column: 0,
	})
}
