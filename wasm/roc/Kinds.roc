import js.Bytecode
import js.Compile
import js.Parser
import x86.Facts
import x86.Lowering

Kinds :: [].{

	analysis_of : Bytecode.Program -> Try(Facts.Analysis, Str)
	analysis_of = |program|
		match Lowering.program_lowering(program) {
			Ok(lowered) => Ok(lowered.analysis)
			Err(Refused(why)) => Err(why)
		}

	facts_text : Str -> Str
	facts_text = |src| {
		tree = match Parser.program_of(src, Core) {
			Ok(parsed) => parsed
			Err(fault) => return fault.why
		}
		program = match Compile.program(tree) {
			Ok(compiled) => compiled
			Err(Unsupported(why)) => return why
		}
		match analysis_of(program) {
			Ok(analysis) => Facts.text_of(analysis)
			Err(why) => why
		}
	}
}
