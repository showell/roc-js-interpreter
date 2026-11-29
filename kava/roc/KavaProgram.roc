## This module holds a KavaScript program read as a compiler reads it: its
## tokens, the reader's facts (KavaReader.roc), the static rules judged
## (KavaRules.roc, and unless the claims are to be measured the static cost
## check, KavaCostCheck.roc), and the subset's own parse of its text with
## every addition blanked out, each byte where it was, with the ownership
## rules judged on that tree (KavaOwnership.roc), then the type rules
## (KavaTyping.roc), which find each trap an integer's arithmetic makes. kava's own command
## (Kava.roc) writes JavaScript from it, and js-x86 compiles its tree,
## carrying what the rules found (each owned append's place) into its
## lowering: one parser, one tree.
import js.Ast
import js.Lexer
import KavaCostCheck
import KavaFacts
import KavaOwnership
import KavaReader
import KavaRules
import KavaState
import KavaTokens
import KavaTyping

KavaProgram :: [].{

	## A program read: the reader's state, the tree of its text with the
	## additions blanked out, and what the ownership rules found on it.
	Read : {
		reader : KavaState.State,
		tree : Ast.Program,
		found : KavaOwnership.Found,
		typing : KavaTyping.Proved,
		# Each trap the type rules found, with the messages checked mode
		# throws there (KavaFacts), for js-x86.
		traps : List(KavaFacts.Trapped),
	}

	## A program's text and the file it came from; whether an addition whose
	## enforcement isn't built refuses it (`EnforcedOnly`, every mode of kava
	## and js-x86) or is written as checked mode writes it (`Drafts`, the
	## drafts harness alone, KavaDrafts.roc, which keeps that code tested
	## until its enforcement lands); and whether its `cost`
	## claims are checked statically (`Checked`) or left to be measured
	## (`Measured`, the cost runner's counted build, whose measurement is a
	## second opinion of a claim the static check refuses).
	Given : {
		file : Str,
		text : Str,
		claims : [Checked, Measured],
		additions : [EnforcedOnly, Drafts],
	}

	## The program read and judged, or the first refusal.
	read : KavaProgram.Given -> Try(KavaProgram.Read, Lexer.Fault)
	read = |{ file, text, claims, additions }| {
		src = text.to_utf8()
		tokens = KavaTokens.spanned_tokens_of(src)?
		reader = KavaReader.program({
			src: src,
			tokens: tokens,
			file: file,
		})?
		KavaRules.ghosts_kept_apart(reader)?
		KavaRules.handovers_held(reader)?
		if claims == Checked {
			KavaCostCheck.claims_held(reader)?
		}
		judged = KavaOwnership.found_in(reader)?
		# The type rules prove scalar types alone; a draft's other types are
		# never proved, so the drafts harness writes them unjudged.
		typing = if additions == EnforcedOnly {
			KavaRules.enforced_only(reader)?
			KavaTyping.found_in(reader, judged.tree)?
		} else {
			{ traps: [], declared_fields: [] }
		}
		Ok({
			reader: reader,
			tree: judged.tree,
			found: judged.found,
			typing: typing,
			traps: typing.traps.map(|trap| KavaFacts.trap_messages(reader, trap)),
		})
	}
}
