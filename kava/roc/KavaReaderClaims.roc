## This module holds a `cost` claim's words: which name a class, which are
## drafted, how a fault spells the claims, and how a claim is carried, deleted
## in strip mode and a comment in a checked build. The claim and its size are
## read by KavaReaderGrammar's `cost_clause`, since a size is an expression.
import js.Lexer
import Edits
import KavaReaderSyntax
import KavaState

KavaReaderClaims :: [].{

	## The class a `cost` claim's word names: `constant`, a class over a
	## size, or none. The one home of which words name a class.
	class_named : Str -> Try([Constant, Sized(KavaState.SizedClass)], [NoClass])
	class_named = |word| match word {
		"constant" => Ok(Constant)
		"logarithmic" => Ok(Sized(Logarithmic))
		"linear" => Ok(Sized(Linear))
		"linearithmic" => Ok(Sized(Linearithmic))
		"quadratic" => Ok(Sized(Quadratic))
		"cubic" => Ok(Sized(Cubic))
		_ => Err(NoClass)
	}

	## Whether a class is read but refused until the static check enforces
	## it (KavaRules.enforced_only).
	is_drafted : KavaState.SizedClass -> Bool
	is_drafted = |class| match class {
		Logarithmic => False
		Linear => False
		Linearithmic => False
		Quadratic => False
		Cubic => True
	}

	## Whether the `cost` here starts a claim after a loop's head or where a
	## statement goes: a name follows it on its line, which JavaScript reads
	## as an error.
	is_cost_start : KavaState.State -> Bool
	is_cost_start = |reader| {
		is_named = match KavaState.next_token(reader).kind {
			Name(word) => !KavaReaderSyntax.is_infix_word(word)
			_ => False
		}
		KavaState.is_word(reader, "cost") and KavaState.is_next_on_line(reader) and is_named
	}

	## The claims the static check enforces, as a fault names them.
	enforced_spellings : Str
	enforced_spellings = Str.concat(
		"`cost constant`, `cost logarithmic(size)`, `cost linear(size)`, ",
		"`cost linearithmic(size)` or `cost quadratic(size)`",
	)

	## What a fault says of the classes a claim may name, after `lead`.
	classes_named : Str -> Str
	classes_named = |lead| "${lead}: write ${KavaReaderClaims.enforced_spellings}"

	## The reader having carried the addition `first` up to `past`: deleted
	## in strip mode, a comment in a checked build, and kept as written.
	## An addition carried, by its tokens, and which spaces its deletion
	## takes.
	Carrying : {
		first : U64,
		past : U64,
		side : Edits.Side,
	}

	carry : KavaState.State, KavaReaderClaims.Carrying -> Try(KavaState.State, Lexer.Fault)
	carry = |reader, carrying| {
		first = carrying.first
		past = carrying.past
		side = carrying.side
		start = KavaState.token_at(reader, first).start
		end = KavaState.token_at(reader, past - 1).end
		text = Str.from_utf8(
			reader.src.sublist({ start: start, len: end - start }),
		) ?? crash "KavaReader.carry: tokens hold whole characters"
		if text.contains("*/") {
			return Err(
				KavaState.fault_here({ ..reader, at: first }, "a carried addition can't hold `*/`"),
			)
		}
		cut = Edits.deletion(
			reader.src,
			{
				start: start,
				end: end,
				side: side,
			},
		)
		kept = {
			..reader,
			carried: reader.carried.append({
				text: text,
				line: KavaState.token_at(reader, first).line,
			}),
		}
		Ok(
			KavaState.with_edits(
				kept,
				{
					strip_edits: [cut],
					checked_edits: [Edits.insertion(start, "/* "), Edits.insertion(end, " */")],
				},
			),
		)
	}

	## The new spelling of a claim written the old way, `cost O(claim) where
	## n = size`: its class by `claim`, over `size`.
	ported_spelling : Str, Str -> Str
	ported_spelling = |claim, size| {
		sized = |word| "`cost ${word}(${size})`"
		if claim == "1" {
			"`cost constant`"
		} else if claim == "n" {
			sized("linear")
		} else if claim == "n^2" or claim == "n²" or claim == "n * n" {
			sized("quadratic")
		} else if claim == "log n" {
			sized("logarithmic")
		} else if claim == "n log n" {
			sized("linearithmic")
		} else if claim == "n^3" or claim == "n³" {
			sized("cubic")
		} else {
			KavaReaderClaims.enforced_spellings
		}
	}
}
