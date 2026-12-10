## This module gives kava's oracle modes on a KavaScript program (Kava.roc's
## header): the texts the subset's parser reads, and the tree of the first.
## A port of the front end is held to them byte for byte.
##
## THE FORMAT, `kava-blanked 1`. The first line is `kava-blanked 1`. Then,
## for each text KavaOwnership.tree_of hands the parser, in this order,
## `ExpectsAsCode` (each `expect` read as code, its keyword blanked) and
## `ExpectsCut` (each `expect` deleted whole):
##
##   text <TAB> <which> <TAB> <n> \n
##   <the text's n bytes, as they are> \n
##
## A text is printed raw, not escaped: its byte count says where it ends.
import js.Lexer
import KavaOwnership
import KavaReader
import KavaState
import KavaTokens

KavaPortOracles :: [].{
	header : Str
	header = "kava-blanked 1"

	## The program's reader, as KavaProgram.read makes it in every mode of
	## kava, or its refusal. No rule after the reader is judged.
	reader_of : Str, Str -> Try(KavaState.State, Lexer.Fault)
	reader_of = |file, text| {
		src = text.to_utf8()
		tokens = KavaTokens.spanned_tokens_of(src)?
		KavaReader.program({ src, tokens, file, contracts: Proved })
	}

	## The two texts in the format above.
	blanked_lines_of : KavaState.State -> Str
	blanked_lines_of = |reader| {
		as_code = KavaPortOracles.text_lines(
			"ExpectsAsCode",
			KavaOwnership.blanked_text(reader, ExpectsAsCode),
		)
		cut = KavaPortOracles.text_lines(
			"ExpectsCut",
			KavaOwnership.blanked_text(reader, ExpectsCut),
		)
		"${KavaPortOracles.header}\n${as_code}${cut}"
	}

	text_lines : Str, Str -> Str
	text_lines = |which, text| "text\t${which}\t${text.count_utf8_bytes().to_str()}\n${text}\n"
}
