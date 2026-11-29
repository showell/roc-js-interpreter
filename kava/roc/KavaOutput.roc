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
		stripped = applied_or_fault(
			src,
			List.concat(reader.strip_edits, KavaTyping.strip_edits(reader, read.typing)),
		)?
		owned = owned_of(reader, read.found)
		# Each trap's edits go first, so at one byte its call opens before any
		# other edit there.
		ordinary = List.concat(reader.checked_edits, KavaRules.live_reads(reader, owned.moved))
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

applied_or_fault : List(U8), List(Edits.Edit) -> Try(Str, Lexer.Fault)
applied_or_fault = |src, edits| match Edits.text_with(src, edits) {
	Ok(text) => Ok(text)
	Err(Overlapping(at)) => Err({
		why: "two of KavaScript's edits overlap at byte ${at.to_str()}, a fault of kava's own",
		line: 0,
		column: 0,
	})
}
