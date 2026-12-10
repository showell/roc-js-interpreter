app [main!] { js: "../../js/roc/main.roc", pf: platform "../../native/platform/main.roc" }

# KavaScript as a command: a program's text in, JavaScript out. KavaScript
# is the subset's JavaScript with additions (contracts, ghosts, types,
# ownership and costs: KavaReader.roc's header), and every JavaScript
# program the subset accepts is a KavaScript program, unchanged, except the
# constructs refused by name (kava/LANGUAGE.md, section 2.18).
#
#   kava strip <file> "<program>"
#   kava checked <file> "<program>"
#   kava counted <file> "<program>"
#   kava test <file> "<program>"
#   kava tokens <file> "<program>"
#   kava tree <file> "<program>"
#   kava tree-unresolved <file> "<program>"
#   kava blanked <file.kava> "<program>"
#
# `strip` writes the program with every addition taken out, each line where
# it was; a program with none comes out byte for byte the same. `checked`
# writes it with the checks written in (KavaChecks.roc), each failure an
# Error whose message names the clause, `<file>` and the line, and the
# functions the checks call after it. `counted` writes the checked build
# with a counter of its work (KavaCost.roc), which kava/cost.shale reads to
# check each `cost` claim. `test` writes the checked build with each
# top-level `expect` kept as a check, run where it is written; once the top
# level has run, each that failed prints `expect failed (<file>, line <n>):
# <e>`, and the run exits 1 if any did (KavaOutput.expect_edits). Strip, checked and
# counted modes erase every `expect`. Each writes JavaScript for node, which
# is the oracle and gives the benchmarks.
#
# The program is read as js-x86 reads it (KavaProgram.roc): the reader's
# facts (KavaReader.roc), its static rules judged (KavaRules.roc, and in
# strip and checked modes KavaCostCheck.roc), and its text with the
# additions blanked out read by the subset's own parser (so what isn't an
# addition is held to the subset) and its ownership rules judged on that
# tree (KavaOwnership.roc), and last, any addition whose enforcement isn't
# built refused (KavaRules.enforced_only). A program refused at any of these ends with a
# line `kava: <why> (line <n>, column <n>)` and exit 1.
# It runs on the native platform (native/README.md), whose one effect,
# Echo.write!, writes text to stdout, so the program comes as an argument
# (kava/kava.shale reads the file and writes the output).
#
# The oracle modes print what the front end reads, as lines that a port of
# it to another language is held to byte for byte (js/port_oracles.shale
# holds them): `tokens` the lexer's tokens of the text as given, any file
# (js/roc/TokenLines.roc says the format); `tree` the parser's tree
# (Parser.program_of), and `tree-unresolved` its tree before Resolve runs
# (Parser.unresolved_program_of), of a `.js` file's text as given, or of a
# `.kava` file's text with its additions blanked and each `expect` read as
# code, its fault's why as the parser gives it (js/roc/AstLines.roc says
# the format); and `blanked`, a `.kava` file's two texts the parser reads
# (KavaPortOracles.roc says the format). Each exits 0 when it printed, a
# fault included; a `.kava` program its reader refuses ends as the modes
# above end, and a file of the wrong kind is refused, exit 2.
#
# **THE PROGRAM MAY COME IN SEVERAL ARGUMENTS (SPLIT),** joined in order
# with nothing between: Linux holds one argument to 131,072 bytes
# (MAX_ARG_STRLEN), so a program past that comes split at its lines' ends,
# as js-to-wasm's does (the prelude's `program_argv`).
import pf.Echo
import KavaOutput
import KavaOwnership
import KavaPortOracles
import js.AstLines
import js.Lexer
import js.TokenLines

main! = |arguments| {
	# The program is every argument after <file>, joined in order with
	# nothing between (the header's `SPLIT`).
	text = Str.join_with(arguments.drop_first(2), "")
	match (
		arguments.get(0),
		arguments.get(1),
		arguments.len() > 2,
	) {
		(Ok("strip"), Ok(file), True) => write_output!({ file, text, mode: Strip })
		(Ok("checked"), Ok(file), True) => write_output!({ file, text, mode: Check })
		(Ok("counted"), Ok(file), True) => write_output!({ file, text, mode: Count })
		(Ok("test"), Ok(file), True) => write_output!({ file, text, mode: Test })
		(Ok("tokens"), Ok(_), True) => {
			Echo.write!(TokenLines.lines_of(text))
			Ok({})
		}
		(Ok("tree"), Ok(file), True) => write_tree!({ file, text, stop: Resolved })
		(Ok("tree-unresolved"), Ok(file), True) => write_tree!({ file, text, stop: Unresolved })
		(Ok("blanked"), Ok(file), True) => write_blanked!({ file, text })
		_ => {
			Echo.write!("usage: kava strip|checked|counted|test|tokens|tree|tree-unresolved|blanked <file> \"<program>\"...\n")
			Err(Exit(2))
		}
	}
}

## The program written in `mode`, with every addition not yet enforced
## refused (KavaRules.enforced_only), or kava's refusal.
write_output! : {
	file : Str,
	text : Str,
	mode : KavaOutput.Writing,
} => Try({}, [Exit(I8)])
write_output! = |{ file, text, mode }| {
	written = KavaOutput.output_of({ file, text, mode, additions: EnforcedOnly })
	match written {
		Ok(output) => {
			Echo.write!(output)
			Ok({})
		}
		Err(fault) => {
			place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
			Echo.write!("kava: ${fault.why} (${place})\n")
			Err(Exit(1))
		}
	}
}

## The tree of a `.js` file's text, or of a `.kava` file's text as its
## parse reads it (the expects read as code), resolved or not.
write_tree! : {
	file : Str,
	text : Str,
	stop : [Resolved, Unresolved],
} => Try({}, [Exit(I8)])
write_tree! = |{ file, text, stop }| {
	parsed_text = if file.ends_with(".kava") {
		match KavaPortOracles.reader_of(file, text) {
			Ok(reader) => Ok(KavaOwnership.blanked_text(reader, ExpectsAsCode))
			Err(fault) => Err(fault)
		}
	} else if file.ends_with(".js") {
		Ok(text)
	} else {
		Echo.write!("kava: tree takes a .js or a .kava file, not ${file}\n")
		return Err(Exit(2))
	}
	match parsed_text {
		Ok(parsed) => {
			lines = match stop {
				Resolved => AstLines.resolved_lines_of(parsed)
				Unresolved => AstLines.unresolved_lines_of(parsed)
			}
			Echo.write!(lines)
			Ok({})
		}
		Err(fault) => refused!(fault)
	}
}

## A `.kava` file's two texts its parse reads.
write_blanked! : { file : Str, text : Str } => Try({}, [Exit(I8)])
write_blanked! = |{ file, text }| {
	if !file.ends_with(".kava") {
		Echo.write!("kava: blanked takes a .kava file, not ${file}\n")
		return Err(Exit(2))
	}
	match KavaPortOracles.reader_of(file, text) {
		Ok(reader) => {
			Echo.write!(KavaPortOracles.blanked_lines_of(reader))
			Ok({})
		}
		Err(fault) => refused!(fault)
	}
}

## kava's refusal line, exit 1.
refused! : Lexer.Fault => Try({}, [Exit(I8)])
refused! = |fault| {
	place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
	Echo.write!("kava: ${fault.why} (${place})\n")
	Err(Exit(1))
}
