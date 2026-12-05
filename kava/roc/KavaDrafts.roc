app [main!] { js: "../../js/roc/main.roc", pf: platform "../../native/platform/main.roc" }

# The drafts harness: a program of kava/tests/drafts/ written in strip or
# checked mode, though it uses an addition kava refuses until its
# enforcement is built (kava/README.md, "The principles"). kava's own
# command (Kava.roc) and js-x86 refuse every draft; this command writes it
# (KavaOutput.roc's `Drafts`), so kava/programs.shale can run the checked
# build of each draft under node and hold it to its golden, and the code
# that writes types', contracts' and invariants' checks stays tested until
# their checkers land. Nothing else runs it.
#
#   kava-drafts strip <file> "<program>"
#   kava-drafts checked <file> "<program>"
import pf.Echo
import KavaOutput

main! = |arguments| {
	mode = match arguments.get(0) {
		Ok("strip") => Strip
		Ok("checked") => Check
		_ => return write_usage!()
	}
	match (arguments.get(1), arguments.get(2)) {
		(Ok(file), Ok(text)) =>
			match KavaOutput.output_of({ file, text, mode, additions: Drafts }) {
				Ok(written) => {
					Echo.write!(written)
					Ok({})
				}
				Err(fault) => {
					place = "line ${fault.line.to_str()}, column ${fault.column.to_str()}"
					Echo.write!("kava: ${fault.why} (${place})\n")
					Err(Exit(1))
				}
			}
		_ => write_usage!()
	}
}

write_usage! : () => Try({}, [Exit(I8)])
write_usage! = || {
	Echo.write!("usage: kava-drafts strip|checked <file> \"<program>\"\n")
	Err(Exit(2))
}
