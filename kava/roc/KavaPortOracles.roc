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
import js.AstLines
import js.Lexer
import KavaOwnership
import KavaReader
import KavaTokens

KavaPortOracles :: [].{

	## A mode's lines for the program in `file`: `Tree` and `TreeUnresolved`
	## take a `.js` file's text as given, or a `.kava` file's ExpectsAsCode
	## text; `Blanked` takes a `.kava` file and gives both texts (the format
	## above). A `.kava` program its reader refuses is `Refused`, as
	## KavaProgram.read reads it in every mode of kava, no rule after the
	## reader judged.
	lines_of : {
		file : Str,
		text : Str,
		mode : [Tree, TreeUnresolved, Blanked],
	} -> Try(Str, [Refused(Lexer.Fault), WrongKind(Str)])
	lines_of = |{ file, text, mode }| {
		is_kava = file.ends_with(".kava")
		match mode {
			Blanked => {
				if !is_kava {
					return Err(WrongKind("blanked takes a .kava file, not ${file}"))
				}
				{ as_code, cut } = KavaPortOracles.texts_of(file, text)?
				as_code_lines = KavaPortOracles.text_lines("ExpectsAsCode", as_code)
				cut_lines = KavaPortOracles.text_lines("ExpectsCut", cut)
				Ok("kava-blanked 1\n${as_code_lines}${cut_lines}")
			}
			Tree | TreeUnresolved => {
				parsed = if is_kava {
					KavaPortOracles.texts_of(file, text)?.as_code
				} else if file.ends_with(".js") {
					text
				} else {
					return Err(WrongKind("tree takes a .js or a .kava file, not ${file}"))
				}
				if mode == Tree {
					Ok(AstLines.resolved_lines_of(parsed))
				} else {
					Ok(AstLines.unresolved_lines_of(parsed))
				}
			}
		}
	}

	## The two texts KavaOwnership.tree_of hands the parser, or the reader's
	## refusal.
	texts_of : Str, Str -> Try({ as_code : Str, cut : Str }, [Refused(Lexer.Fault)])
	texts_of = |file, text| {
		src = text.to_utf8()
		read = match KavaTokens.spanned_tokens_of(src) {
			Ok(tokens) => KavaReader.program({ src, tokens, file, contracts: Proved })
			Err(fault) => Err(fault)
		}
		match read {
			Ok(reader) => Ok({
				as_code: KavaOwnership.blanked_text(reader, ExpectsAsCode),
				cut: KavaOwnership.blanked_text(reader, ExpectsCut),
			})
			Err(fault) => Err(Refused(fault))
		}
	}

	text_lines : Str, Str -> Str
	text_lines = |which, text| "text\t${which}\t${text.count_utf8_bytes().to_str()}\n${text}\n"
}
