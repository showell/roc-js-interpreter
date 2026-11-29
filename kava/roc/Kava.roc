app [main!] { js: "../../js/roc/main.roc" }

# KavaScript as a command: a program's text in, JavaScript out. KavaScript
# is the subset's JavaScript with additions (contracts, ghosts, types,
# ownership and costs: KavaReader.roc's header), and every JavaScript
# program the subset accepts is a KavaScript program, unchanged.
#
#   kava strip <file> "<program>"
#   kava checked <file> "<program>"
#   kava counted <file> "<program>"
#
# `strip` writes the program with every addition taken out, each line where
# it was; a program with none comes out byte for byte the same. `checked`
# writes it with the checks written in (KavaChecks.roc), each failure an
# Error whose message names the clause, `<file>` and the line, and the
# functions the checks call after it. `counted` writes the checked build
# with a counter of its work (KavaCost.roc), which kava/cost.shale reads to
# check each `cost` claim. Each writes JavaScript for node, which is the
# oracle and gives the benchmarks.
#
# The program is read as js-x86 reads it (KavaProgram.roc): the reader's
# facts (KavaReader.roc), its static rules judged (KavaRules.roc, and in
# strip and checked modes KavaCostCheck.roc), and its text with the
# additions blanked out read by the subset's own parser (so what isn't an
# addition is held to the subset) and its ownership rules judged on that
# tree (KavaOwnership.roc), and last, any addition whose enforcement isn't
# built refused (KavaRules.enforced_only). A program refused at any of these ends with a
# line `kava: <why> (line <n>, column <n>)` and exit 1.
# It runs on Roc's default platform, whose one effect writes text to
# stdout, so the program comes as an argument (kava/kava.shale reads the
# file and writes the output).
import KavaOutput

main! = |arguments| {
	match (
		arguments.get(0),
		arguments.get(1),
		arguments.get(2),
	) {
		(
			Ok("strip"),
			Ok(file),
			Ok(src),
		) => write_output!({
			file: file,
			text: src,
			mode: Strip,
		})
		(
			Ok("checked"),
			Ok(file),
			Ok(src),
		) => write_output!({
			file: file,
			text: src,
			mode: Check,
		})
		(
			Ok("counted"),
			Ok(file),
			Ok(src),
		) => write_output!({
			file: file,
			text: src,
			mode: Count,
		})
		_ => {
			echo!("usage: kava strip|checked|counted <file> \"<program>\"\n")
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
			echo!(output)
			Ok({})
		}
		Err(fault) => {
			place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
			echo!("kava: ${fault.why} (${place})\n")
			Err(Exit(1))
		}
	}
}
