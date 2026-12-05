## This module moves a function's slow ways out of line, to the end of its
## code, so its fast ways fall through. A guarded operation is lowered as its
## test's `jcc slow`, the fast way, the fast way's `jmp done` over the slow
## way, `slow:`, the slow way, then `done:`, and the fast way, the usual one,
## takes that jump every time. Moved, the fast way runs straight into
## `done:`, and the slow way ends with its own `jmp done` at the function's
## end.
##
## **What is moved.** A slow way is the statements from its `SlowMark` (the
## lowering's `LoweringBasics.slow_way` and `Emit.slow_mark`, the one place a
## slow way is known) up to its `done`. Its layout is asserted, not tested:
## the last statement before the mark that isn't a label is the fast way's
## `jmp done`, and `done` is marked later in the function; a slow way laid
## out otherwise stops the compiler. The labels between go with it (a field read's last miss, its
## `entry_miss_<n>`, is marked with its slow label). Nothing falls into it
## (the jump before it is unconditional), and only its end falls
## out, into `done`, which the moved copy reaches by a jump instead. A slow way
## inside another stays with it.
##
## **Where.** After the function's last instruction, which must be a `ret` or
## an unconditional jump, so no way falls into the moved code, and before the
## labels that end the function, which stay last; a function that ends
## otherwise is left as it was. Labels are labels, so every jump into the
## moved code still reaches it, and the post-passes (Jumps, Forwarding,
## Moves) see ordinary jumps.
import Assembly

ColdPaths :: [].{

	## The function's statements with each slow way moved after its end.
	slow_ways_last : List(Assembly.Statement) -> List(Assembly.Statement)
	slow_ways_last = |statements| {
		var $marks = Dict.empty()
		for at in 0..<statements.len() {
			match statements.get(at) {
				Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) => {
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
			labels_before = trailing_marks($kept)
			jump_at = $kept.len() - labels_before
			before = if (jump_at == 0) Err(OutOfBounds) else $kept.get(jump_at - 1)
			way = match statement {
				SlowMark({ label, done }) =>
					match (before, $marks.get(done)) {
						(
							Ok(JmpTo(jumped)),
							Ok(end),
						) if jumped == done and end > $at => Ok({ done, end })
						_ => crash "ColdPaths: ${label} follows `jmp ${done}`, marked later"
					}
				_ => Err(NotSlow)
			}
			match way {
				Ok({ done, end }) => {
					block = $kept
						.drop_first(jump_at)
						.concat(statements.sublist({ start: $at, len: end - $at }))
					$cold = $cold.concat(block)
					if !ends_unconditionally(block) {
						$cold = $cold.append(JmpTo(done))
					}
					# The fast way's `jmp done` now lies just before `done:`.
					$kept = $kept.take_first(jump_at - 1)
					$at = end
				}
				Err(NotSlow) => {
					$kept = $kept.append(statement)
					$at = $at + 1
				}
			}
		}
		# The labels that end the function stay at its end.
		body_end = $kept.len() - trailing_marks($kept)
		body = $kept.take_first(body_end)
		if $cold.is_empty() or !ends_unconditionally(body) {
			statements
		} else {
			[body, $cold, $kept.drop_first(body_end)].join()
		}
	}
}

## How many statements at the end of `statements` are labels.
trailing_marks : List(Assembly.Statement) -> U64
trailing_marks = |statements| {
	var $count = 0
	var $at = statements.len()
	while $at > 0 {
		match statements.get($at - 1) {
			Ok(Mark(_)) | Ok(SlowMark(_)) => {
				$count = $count + 1
				$at = $at - 1
			}
			_ => return $count
		}
	}
	$count
}

## Whether the last statement never falls through: a `ret` or a jump.
ends_unconditionally : List(Assembly.Statement) -> Bool
ends_unconditionally = |statements|
	match statements.last() {
		Ok(JmpTo(_)) | Ok(Instruction(Ret)) | Ok(Instruction(Jmp(_))) => True
		_ => False
	}

## A fast way's jump over its slow way: the slow way moves after the `ret`,
## with a jump back to `done`, and the fast way falls through.
expect
	Assembly.assemble(
		ColdPaths.slow_ways_last([
			JccTo({ condition: Ae, label: "p_slow" }),
			Instruction(Syscall),
			JmpTo("p_done"),
			SlowMark({ label: "p_slow", done: "p_done" }),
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

## A field read's shape: the last miss's label is marked with the slow way's,
## and moves with it.
expect
	Assembly.assemble(
		ColdPaths.slow_ways_last([
			JccTo({ condition: Ne, label: "p_miss" }),
			Instruction(Syscall),
			JmpTo("p_done"),
			Mark("p_miss"),
			SlowMark({ label: "p_field_slow", done: "p_done" }),
			Instruction(Push(Rax)),
			Mark("p_done"),
			Instruction(Ret),
		]),
	)
		== Assembly.assemble([
			JccTo({ condition: Ne, label: "p_miss" }),
			Instruction(Syscall),
			Mark("p_done"),
			Instruction(Ret),
			Mark("p_miss"),
			Mark("p_field_slow"),
			Instruction(Push(Rax)),
			JmpTo("p_done"),
		])

## A function that may fall off its end keeps its slow ways where they are.
expect {
	statements = [
		JmpTo("p_done"),
		SlowMark({ label: "p_slow", done: "p_done" }),
		Instruction(Push(Rax)),
		Mark("p_done"),
	]
	Assembly.assemble(ColdPaths.slow_ways_last(statements)) == Assembly.assemble(statements)
}
