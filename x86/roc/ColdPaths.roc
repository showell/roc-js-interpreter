## This module moves a function's slow ways out of line, to the end of its
## code, so its fast ways fall through. A guarded operation is lowered as its
## test's `jcc slow`, the fast way, the fast way's `jmp done` over the slow
## way, `slow:`, the slow way, then `done:`, and the fast way, the usual one,
## takes that jump every time. Moved, the fast way runs straight into
## `done:`, and the slow way ends with its own `jmp done` at the function's
## end.
##
## **What is moved.** A slow way is the statements from a label whose name
## ends in `slow` (an inner label, `LoweringBasics.inner_label(site,
## "field_slow")`) up to its `done`, when the statement just before that
## label is a `jmp done` and `done` is marked later in the function. Nothing
## falls into it (the jump before it is unconditional), and only its end falls
## out, into `done`, which the moved copy reaches by a jump instead. A slow way
## inside another stays with it.
##
## **Where.** After the function's last statement, which must be a `ret` or
## an unconditional jump, so no way falls into the moved code; a function that
## ends otherwise is left as it was. Labels are labels, so every jump into the
## moved code still reaches it, and the post-passes (Jumps, Forwarding,
## Moves) see ordinary jumps.
import Assembly

ColdPaths :: [].{

	## The function's statements with each slow way moved after its end.
	moved : List(Assembly.Statement) -> List(Assembly.Statement)
	moved = |statements| {
		var $marks = Dict.empty()
		for at in 0..<statements.len() {
			match statements.get(at) {
				Ok(Mark(label)) => {
					$marks = $marks.insert(label, at)
				}
				_ => {}
			}
		}
		var $kept = List.with_capacity(statements.len())
		var $cold = []
		var $at = 0
		while $at < statements.len() {
			statement = statements.get($at) ?? crash "ColdPaths.moved: a statement"
			way = match (statement, $kept.last()) {
				(Mark(label), Ok(JmpTo(done))) if label.ends_with("slow") =>
					match $marks.get(done) {
						Ok(end) if end > $at => Ok({ done, end })
						_ => Err(NotSlow)
					}
				_ => Err(NotSlow)
			}
			match way {
				Ok({ done, end }) => {
					block = statements.sublist({ start: $at, len: end - $at })
					$cold = $cold.concat(block)
					if !ends_unconditionally(block) {
						$cold = $cold.append(JmpTo(done))
					}
					# The fast way's `jmp done` now lies just before `done:`.
					$kept = $kept.drop_last(1)
					$at = end
				}
				Err(NotSlow) => {
					$kept = $kept.append(statement)
					$at = $at + 1
				}
			}
		}
		if $cold.is_empty() or !ends_unconditionally($kept) {
			statements
		} else {
			$kept.concat($cold)
		}
	}
}

## Whether the last statement never falls through: a `ret` or a jump.
ends_unconditionally : List(Assembly.Statement) -> Bool
ends_unconditionally = |statements|
	match statements.last() {
		Ok(JmpTo(_)) | Ok(Instruction(Ret)) | Ok(Instruction(Jmp(_))) => True
		_ => False
	}

# A fast way's jump over its slow way: the slow way moves after the `ret`,
# with a jump back to `done`, and the fast way falls through.
expect
	Assembly.assemble(
		ColdPaths.moved([
			JccTo({ condition: Ae, label: "p_slow" }),
			Instruction(Syscall),
			JmpTo("p_done"),
			Mark("p_slow"),
			Instruction(Push(Rax)),
			Mark("p_done"),
			Instruction(Ret),
		]),
	)
		== Assembly.assemble([
			JccTo({ condition: Ae, label: "p_slow" }),
			Instruction(Syscall),
			Mark("p_done"),
			Instruction(Ret),
			Mark("p_slow"),
			Instruction(Push(Rax)),
			JmpTo("p_done"),
		])

# A function that may fall off its end keeps its slow ways where they are.
expect {
	statements = [
		JmpTo("p_done"),
		Mark("p_slow"),
		Instruction(Push(Rax)),
		Mark("p_done"),
	]
	Assembly.assemble(ColdPaths.moved(statements)) == Assembly.assemble(statements)
}
