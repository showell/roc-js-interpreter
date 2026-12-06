## This module holds the ownership rules' check (KavaOwnership.roc) that an
## `expect` only reads, made on the expect's tokens alone.
import js.Lexer
import KavaState
import KavaOwnershipHolds

KavaOwnershipExpects :: [].{

	## Each `expect` only reads, so what it states never changes the program
	## around it: no assignment (`=`, `+=` and the rest), no `++` or `--`, no
	## `own` or `inout`, and no call of a method that changes its receiver
	## (KavaOwnershipHolds.changing_methods, kava's `take` among them). A
	## check of the expect's tokens alone: a write anywhere inside it is
	## refused.
	expects_read_only : KavaState.State -> Try({}, Lexer.Fault)
	expects_read_only = |reader| {
		# Assignment's operators, and the steps.
		writing_operators = [
			"=",
			"+=",
			"-=",
			"*=",
			"/=",
			"%=",
			"**=",
			"<<=",
			">>=",
			">>>=",
			"&=",
			"|=",
			"^=",
			"&&=",
			"||=",
			"??=",
			"++",
			"--",
		]
		changing_methods = KavaOwnershipHolds.changing_methods
		for expected in reader.expects {
			var $at = expected.keyword + 1
			while $at < expected.past {
				is_called = KavaState.token_at(reader, $at + 2).kind == Punct("(")
				is_changing = |method| is_called and changing_methods.contains(method)
				written = match KavaState.token_at(reader, $at).kind {
					Punct(operator) if writing_operators.contains(operator) => Ok("`${operator}`")
					Name(word) if word == "own" or word == "inout" => Ok("`${word}`")
					Punct(".") | Punct("?.") => match KavaState.token_at(reader, $at + 1).kind {
						Name(method) if is_changing(method) => {
							Ok("`.${method}(...)`, which changes what it is called on")
						}
						_ => Err(Reads)
					}
					_ => Err(Reads)
				}
				match written {
					Ok(what) => {
						why = "an `expect` only reads, so it can't hold ${what}"
						return Err(KavaState.fault_here({ ..reader, at: $at }, why))
					}
					Err(Reads) => {}
				}
				$at = $at + 1
			}
		}
		Ok({})
	}
}
