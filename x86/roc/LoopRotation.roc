## This module rotates loops: a loop whose way back is a `jmp` to its head,
## where the head tests and leaves, runs the head's test at its bottom
## instead. The lowering places a loop as `head: test; jcc exit; body...;
## jmp head; exit:`, so every pass takes the `jmp` and then the head's
## test; rotated, the `jmp` is a copy of the head's instructions and its
## jump inverted, to the body, falling to `exit` when the loop ends:
##
##     head: cmp r9, [rbp-16]       head: cmp r9, [rbp-16]
##           jge exit                     jge exit
##     body: ...                    body: ...
##           jmp head                     cmp r9, [rbp-16]
##     exit:                              jl body
##                                  exit:
##
## Each pass then runs one instruction fewer, and the way out one fewer too.
## It runs last, over the program's own code, after the post-passes
## (`RuntimePosts.posts` and `RuntimePosts.posts_of_program`, which cut the program's
## code from the runtime's the same way), so no pass that reads a loop's
## shape (Versioning, LoopInvariants' planned preheader, Registers' depths)
## sees it, and the head stays where it was for the way in.
##
## **THE RULE, AN ALLOW-LIST.** A `jmp head` is rotated only when all hold:
##
## - **It is followed by the head's exit**: a label marked right after the
##   `jmp` is the label of the head's conditional jump, so falling there is
##   leaving the loop as the head's jump would.
## - **The head is entered by falling in**: the statement before the head's
##   labels is an instruction that isn't a `ret` (or a conditional jump), so
##   the head stays reached once its `jmp` is gone, and no jump from before
##   the loop is changed.
## - **The head is short and self-contained**: from its labels, at most
##   `most_head` instructions, then the conditional jump. Each is on the
##   allow-list `is_copyable`: moves, ALU operations, compares and tests between
##   registers and immediates, and loads, operations and compares from the
##   frame (a place at `rbp`, which never faults). None reads the flags, and
##   at least one writes all six (`writes_flags`), so the jump reads flags
##   the head itself set, in the copy as in the head. No call, no stop, no
##   jump and no data is among them, and a label among them (after the
##   head's own) must be one no statement names, so no other way enters the
##   head part-way.
##
## The copy keeps every way the loop has: what it computes is the head's,
## in the same registers, and the state at `exit` is the state the head's
## jump left there. The body's first place gets a label when it has none
## (`loop_rotation_body_<head>`).
import Assembly
import Moves
import X86

LoopRotation :: [].{

	## The statements with each loop the rule above allows rotated.
	loops_rotated : List(Assembly.Statement) -> List(Assembly.Statement)
	loops_rotated = |statements| {
		# The rotations the rule allows but for the labels inside each head,
		# found by a walk that names no label in a set: the program and the
		# runtime are walked at every compile, and the dev build spends
		# thousands of instructions on each hashed label.
		var $found = []
		var $at = 0
		while $at < statements.len() {
			match statements.get($at) {
				Ok(JmpTo(head)) =>
					match rotation_of(statements, { at: $at, head }) {
						Ok(rotation) => {
							$found = $found.append(rotation)
						}
						Err(NotRotated) => {}
					}
				_ => {}
			}
			$at = $at + 1
		}
		if $found.is_empty() {
			return statements
		}
		named = inside_named(statements, $found)
		entered = |rotation| rotation.inside_labels.any(|label| named.contains(label))
		rotations = $found.drop_if(entered)
		edits_made(statements, rotations)
	}

	## The condition that holds exactly when `condition` doesn't.
	inverse_of : X86.Condition -> X86.Condition
	inverse_of = |condition|
		match condition {
			O => No
			No => O
			B => Ae
			Ae => B
			E => Ne
			Ne => E
			Be => A
			A => Be
			S => Ns
			Ns => S
			P => Np
			Np => P
			L => Ge
			Ge => L
			Le => G
			G => Le
		}
}

## The most instructions a head may hold to be copied.
most_head : U64
most_head = 4

## The most statements before a `jmp` back that the walk looks through for
## its head: a loop longer than this stays as it is.
most_body : U64
most_body = 4096

## One rotation: the `jmp` at `at` becomes `copy_statements` (the head's
## instructions and its jump inverted, to the body); `fresh`, when the body
## has no label, is the label marked before the statement at `body_at`;
## `inside_labels` are the labels among the head's instructions, which no statement
## may name.
RotationPlan : {
	at : U64,
	copy_statements : List(Assembly.Statement),
	fresh : Try(Str, [Marked]),
	body_at : U64,
	inside_labels : List(Str),
}

## The rotation of a `jmp head` at `at`, its head's inside labels not yet
## held unnamed, or `NotRotated` when the rule doesn't allow it.
rotation_of : List(Assembly.Statement), { at : U64, head : Str } -> Try(RotationPlan, [NotRotated])
rotation_of = |statements, { at, head }| {
	exits = marks_from(statements, at + 1).labels
	if exits.is_empty() {
		return Err(NotRotated)
	}
	start = head_place(statements, { at, head })?
	if !falls_into(statements, start) {
		return Err(NotRotated)
	}
	# The head's own labels, then its instructions.
	var $place = marks_from(statements, start).after
	var $instructions = []
	var $inside = []
	var $found = Err(NotRotated)
	while $place < statements.len() {
		room = $instructions.len() < most_head
		match statements.get($place) {
			Ok(Instruction(instruction)) if room and is_copyable(instruction) => {
				$instructions = $instructions.append(instruction)
				$place = $place + 1
			}
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) => {
				$inside = $inside.append(label)
				$place = $place + 1
			}
			Ok(JccTo({ condition, label })) if exits.contains(label) => {
				$found = Ok(condition)
				break
			}
			_ => {
				return Err(NotRotated)
			}
		}
	}
	condition = $found?
	if !$instructions.any(writes_flags) {
		return Err(NotRotated)
	}
	body_at = $place + 1
	(body_label, fresh) = match marks_from(statements, body_at).labels.first() {
		Ok(label) => (label, Err(Marked))
		Err(_) => {
			label = "${body_prefix}${head}"
			(label, Ok(label))
		}
	}
	copy_statements = $instructions
		.map(|instruction| Instruction(instruction))
		.append(JccTo({ condition: LoopRotation.inverse_of(condition), label: body_label }))
	Ok({
		at,
		copy_statements,
		fresh,
		body_at,
		inside_labels: $inside,
	})
}

## The prefix of a body's fresh label, which no other label starts with (a
## label marked twice would stop the assembly, never pass unseen).
body_prefix : Str
body_prefix = "loop_rotation_body_"

## Where the head's first label is: the last place before `at`, at most
## `most_body` back, that marks it.
head_place : List(Assembly.Statement), { at : U64, head : Str } -> Try(U64, [NotRotated])
head_place = |statements, { at, head }| {
	var $place = at
	var $looked = 0
	while $place > 0 and $looked < most_body {
		$place = $place - 1
		$looked = $looked + 1
		match statements.get($place) {
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) if label == head => {
				# The first of the labels marked at that place.
				var $first = $place
				var $looking = True
				while $looking and $first > 0 {
					match statements.get($first - 1) {
						Ok(Mark(_)) | Ok(SlowMark(_)) => {
							$first = $first - 1
						}
						_ => {
							$looking = False
						}
					}
				}
				return Ok($first)
			}
			_ => {}
		}
	}
	Err(NotRotated)
}

## The labels inside the rotations' heads that some statement names, found
## by one walk that looks up only what a statement names.
inside_named : List(Assembly.Statement), List(RotationPlan) -> Set(Str)
inside_named = |statements, rotations| {
	inside = Set.from_list(rotations.join_map(|rotation| rotation.inside_labels))
	if inside.is_empty() {
		return inside
	}
	var $named = Set.empty()
	var $at = 0
	while $at < statements.len() {
		statement = statements.get($at) ?? crash "LoopRotation.inside_named: a statement"
		match Assembly.label_named(statement) {
			Ok(label) if inside.contains(label) => {
				$named = $named.insert(label)
			}
			_ => {}
		}
		$at = $at + 1
	}
	$named
}

## The statements with each rotation made: its fresh label marked before
## its body's place, and its `jmp` replaced by its copy. The edits are
## applied in the order of their places, by one walk.
edits_made : List(Assembly.Statement), List(RotationPlan) -> List(Assembly.Statement)
edits_made = |statements, rotations| {
	marks = rotations.join_map(
		|rotation|
			match rotation.fresh {
				Ok(label) => [{ place: rotation.body_at, kind: Label(label) }]
				Err(Marked) => []
			},
	)
	copies = rotations.map(|rotation| { place: rotation.at, kind: Copy(rotation.copy_statements) })
	# A label before a copy at one place: the body of an empty loop is its `jmp`.
	order = |edit|
		match edit.kind {
			Label(_) => edit.place * 2
			Copy(_) => edit.place * 2 + 1
		}
	edits = marks
		.concat(copies)
		.sort_with(
			|one, other|
				if order(one) < order(other) {
					Before
				} else if order(one) > order(other) {
					After
				} else {
					Same
				},
		)
	var $out = List.with_capacity(statements.len() + 8 * rotations.len())
	var $next = 0
	for edit in edits {
		$out = $out.concat(statements.sublist({ start: $next, len: edit.place - $next }))
		match edit.kind {
			Label(label) => {
				$out = $out.append(Mark(label))
				$next = edit.place
			}
			Copy(copy) => {
				$out = $out.concat(copy)
				$next = edit.place + 1
			}
		}
	}
	$out.concat(statements.sublist({ start: $next, len: statements.len() - $next }))
}

## The labels marked from `place` on before the next statement that isn't a
## label, and the place of that statement.
marks_from : List(Assembly.Statement), U64 -> { labels : List(Str), after : U64 }
marks_from = |statements, place| {
	var $labels = []
	var $at = place
	while $at < statements.len() {
		match statements.get($at) {
			Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) => {
				$labels = $labels.append(label)
				$at = $at + 1
			}
			_ => {
				return { labels: $labels, after: $at }
			}
		}
	}
	{ labels: $labels, after: $at }
}

## Whether the labels starting at `start` are entered by falling in: the
## statement before them (and before any label just before them) is an
## instruction other than `ret` or a jump, or a conditional jump.
falls_into : List(Assembly.Statement), U64 -> Bool
falls_into = |statements, start| {
	var $at = start
	while $at > 0 {
		$at = $at - 1
		match statements.get($at) {
			Ok(Mark(_)) | Ok(SlowMark(_)) => {}
			Ok(Instruction(Ret)) | Ok(Instruction(Jmp(_))) => return False
			Ok(Instruction(_)) | Ok(JccTo(_)) => return True
			_ => return False
		}
	}
	False
}

## Whether a head's instruction may be copied, as an allow-list: moves,
## operations, compares and tests, none of which reads the flags, calls,
## jumps or names a label, and none that may fault (`Moves.never_faults`:
## a memory operand is a place at `rbp`).
is_copyable : X86.Instruction -> Bool
is_copyable = |instruction| {
	listed = match instruction {
		MovRegReg(_) | MovRegImm(_) | MovRegMem(_) | Alu(_) | AluImm(_) | Test(_) => True
		AluMem(_) | CmpMemReg(_) | CmpMemImm(_) | TestMem(_) => True
		_ => False
	}
	listed and Moves.never_faults(instruction)
}

## Whether a head's instruction writes the status flags its jump reads:
## every one `is_copyable` allows but the moves writes all six (`logical`'s AF
## undefined, which no condition reads).
writes_flags : X86.Instruction -> Bool
writes_flags = |instruction|
	match instruction {
		Alu(_) | AluImm(_) | Test(_) | AluMem(_) | CmpMemReg(_) | CmpMemImm(_) | TestMem(_) => True
		_ => False
	}

## A place of the frame, for the expects.
slot : I32 -> X86.Mem
slot = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## The usual loop, entered by falling in: its `jmp` back becomes the head's
## compare and the inverted jump to the body, a fresh label marking it.
expect {
	loop = [
		Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 })),
		Mark("head"),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R9,
				from: slot(-16),
			}),
		),
		JccTo({ condition: Ge, label: "exit" }),
		Instruction(
			AluImm({
				operation: Add,
				to: R9,
				value: 1,
			}),
		),
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	Assembly.assemble(LoopRotation.loops_rotated(loop)) == Assembly.assemble([
		Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 })),
		Mark("head"),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R9,
				from: slot(-16),
			}),
		),
		JccTo({ condition: Ge, label: "exit" }),
		Mark("loop_rotation_body_head"),
		Instruction(
			AluImm({
				operation: Add,
				to: R9,
				value: 1,
			}),
		),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R9,
				from: slot(-16),
			}),
		),
		JccTo({ condition: L, label: "loop_rotation_body_head" }),
		Mark("exit"),
		Instruction(Ret),
	])
}

## The plants: each loop the rule refuses stays as it was.
expect {
	entry = Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 }))
	compare = Assembly.Statement.Instruction(
		AluMem({
			operation: Cmp,
			to: R9,
			from: slot(-16),
		}),
	)
	step = Assembly.Statement.Instruction(
		AluImm({
			operation: Add,
			to: R9,
			value: 1,
		}),
	)
	unchanged = |loop| {
		rotated = LoopRotation.loops_rotated(loop)
		Assembly.assemble(rotated) == Assembly.assemble(loop)
	}
	# A label inside the head that another jump names.
	entered_inside = [
		entry,
		JccTo({ condition: E, label: "inside" }),
		Mark("head"),
		Instruction(MovRegReg({ to: R11, from: R9 })),
		Mark("inside"),
		compare,
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	# A head whose jump reads flags set before it: no instruction of the
	# head writes them.
	flags_before = [
		compare,
		Mark("head"),
		Instruction(MovRegReg({ to: R11, from: R9 })),
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	# A head that loads from outside the frame, which may fault.
	faulting = [
		entry,
		Mark("head"),
		Instruction(
			MovRegMem({
				to: Rdx,
				from: Based({
					base: Rdi,
					index: NoIndex,
					displacement: 0,
				}),
			}),
		),
		Instruction(
			Alu({
				operation: Cmp,
				to: R9,
				from: Rdx,
			}),
		),
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	# A head with a call in it.
	calling = [
		entry,
		Mark("head"),
		CallTo("routine"),
		compare,
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	# A `jmp` back that isn't followed by the head's exit.
	elsewhere = [
		entry,
		Mark("head"),
		compare,
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("other"),
		Instruction(Ret),
		Mark("exit"),
		Instruction(Ret),
	]
	# A head entered only by a jump, not by falling in.
	jumped_into = [
		JmpTo("head"),
		Mark("head"),
		compare,
		JccTo({ condition: Ge, label: "exit" }),
		step,
		JmpTo("head"),
		Mark("exit"),
		Instruction(Ret),
	]
	unchanged(entered_inside)
		and unchanged(flags_before)
		and unchanged(faulting)
		and unchanged(calling)
		and unchanged(elsewhere)
		and unchanged(jumped_into)
}

## Each condition's inverse is the one whose code differs in the lowest
## bit (the manual's pairs), as `setcc`'s second opcode byte shows.
expect {
	all = [O, No, B, Ae, E, Ne, Be, A, S, Ns, P, Np, L, Ge, Le, G]
	code = |condition| {
		bytes = X86.instruction_bytes(Setcc({ condition, to: Al }))
		bytes.get(1) ?? crash "LoopRotation: setcc's second opcode byte"
	}
	all.all(
		|condition| {
			inverse = code(LoopRotation.inverse_of(condition))
			inverse == U8.bitwise_xor(code(condition), 1)
		},
	)
}
