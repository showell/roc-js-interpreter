## This module finds the runtime's routines that keep the spare registers,
## `r9`, `r10`, `r11` and `rbx`, where Registers keeps a function's busiest
## places: a call of one needs no store of those registers before it and no
## load after. It is worked out from the routines' statements each time the
## runtime is put together, never written by hand, so a routine changed to
## use one of them loses its mark the same day.
##
## **THE RULE.** A routine keeps the spare registers when no way through it
## from its label to a `ret` of its own passes an instruction that writes one
## of them, or a call that may come back and isn't to a routine that keeps
## them. The ways are followed through the statements: one runs into the
## next, a jump goes to its label, and a call goes on past itself only when
## the routine it calls may come back (a way from its label reaches a `ret`).
## A way that ends the program (exit_group or exit, its number put in
## `rax` just before the `syscall`) never comes back, so what it writes on
## the way is no caller's loss: the stops, whose writes and flush spoil
## `r11`, don't cost the routines that may stop their marks. Nor does a
## caught throw's way, which sets `rsp` to its handler's record and leaves
## for the handler: only a program with a `try` sets a handler, and such a
## program renames no place (`Lowering.code_walk`), so no caller there
## trusts a mark.
##
## A call through a register (a callback, the program's code), a call of a
## label the runtime doesn't mark (the program's), and any other `syscall`
## (which spoils `r11` and `rcx`) count as writing them. A jump or a call by
## a bare offset, a jump to a label the runtime doesn't mark, and a way that
## runs into data or off the end can't be followed, and spoil every routine
## that may reach them.
##
## The marks are a greatest fixed point: every routine starts kept, and
## loses its mark while some way through it spoils, its calls judged by
## the marks so far, so routines that call each other keep theirs when none
## of them writes. Whether a routine may come back is the least one: none
## may at the start, and a routine may once a way through it reaches a `ret`
## by the calls that may so far.
import Assembly
import Registers
import X86

SpareKeeping :: [].{

	## The labels of `statements`, the runtime's code, whose routines keep the
	## spare registers by the rule above.
	spare_keeping_labels : List(Assembly.Statement) -> Set(Str)
	spare_keeping_labels = |statements| {
		marks = marks_of(statements)
		marked = marks.to_list()
		returning = returning_labels({ statements, marks, marked })
		var $keeping = label_set(marked)
		var $settled = False
		while !$settled {
			steps = steps_of({
				statements,
				marks,
				calls: { returning, keeping: $keeping },
			})
			returning_steps = reaching_steps(steps, steps.map(is_ending_in_return))
			spoiling = steps.map(|step| is_spoiling_before_return(step, returning_steps))
			spoiled = reaching_steps(steps, spoiling)
			kept = marked.keep_if(
				|(label, at)| $keeping.contains(label) and !(spoiled.get(at) ?? True),
			)
			$settled = kept.len() == $keeping.len()
			$keeping = label_set(kept)
		}
		$keeping
	}
}

## Where each label of `statements` is marked.
marks_of : List(Assembly.Statement) -> Dict(Str, U64)
marks_of = |statements| {
	var $marks = Dict.empty()
	var $at = 0
	for statement in statements {
		match statement {
			Mark(label) => {
				$marks = $marks.insert(label, $at)
			}
			_ => {}
		}
		$at = $at + 1
	}
	$marks
}

## The labels whose routines may come back: a way from the label reaches a
## `ret`, each call going on past itself once its routine may. A way that
## can't be followed counts as coming back.
returning_labels : {
	statements : List(Assembly.Statement),
	marks : Dict(Str, U64),
	marked : List((Str, U64)),
} -> Set(Str)
returning_labels = |{ statements, marks, marked }| {
	every = label_set(marked)
	var $returning = Set.empty()
	var $settled = False
	while !$settled {
		steps = steps_of({
			statements,
			marks,
			calls: { returning: $returning, keeping: every },
		})
		returning_steps = reaching_steps(steps, steps.map(is_ending_in_return))
		found = marked.keep_if(|(_, at)| returning_steps.get(at) ?? True)
		$settled = found.len() == $returning.len()
		$returning = label_set(found)
	}
	$returning
}

## What the calls of the steps are judged by: the labels whose routines may
## come back, and those whose routines keep the spare registers.
Calls : { returning : Set(Str), keeping : Set(Str) }

## One statement's place in the ways through the runtime: the statements a
## way goes on to from it, and what it is to the rule. `Returns` is a `ret`,
## `Spoils` writes a spare register and goes on, `Unknown` can't be
## followed, and `Runs` is anything else, an end of the program among them.
Step : { successors : List(U64), kind : [Runs, Returns, Spoils, Unknown] }

## Each statement as a step, its calls judged by `calls`.
steps_of : {
	statements : List(Assembly.Statement),
	marks : Dict(Str, U64),
	calls : Calls,
} -> List(Step)
steps_of = |{ statements, marks, calls }|
	statements.map_with_index(
		|statement, at| {
			next_statements = if at + 1 < statements.len() {
				[at + 1]
			} else {
				[]
			}
			step_of({
				statement,
				next_statements,
				marks,
				calls,
				is_exit: is_exit_number(statements, at),
			})
		},
	)

## One statement as a step: `next_statements` the statement after it (none at the
## end), and `is_exit` whether a `syscall` there ends the program.
step_of : {
	statement : Assembly.Statement,
	next_statements : List(U64),
	marks : Dict(Str, U64),
	calls : Calls,
	is_exit : Bool,
} -> Step
step_of = |{ statement, next_statements, marks, calls, is_exit }| {
	going_on = |kind|
		if next_statements.is_empty() {
			{ successors: [], kind: Unknown }
		} else {
			{ successors: next_statements, kind }
		}
	writing = |is_writing|
		if is_writing {
			going_on(Spoils)
		} else {
			going_on(Runs)
		}
	ending = { successors: [], kind: Runs }
	unknown = { successors: [], kind: Unknown }
	match statement {
		Instruction(Ret) => { successors: [], kind: Returns }
		Instruction(Syscall) => if is_exit {
			ending
		} else {
			going_on(Spoils)
		}
		Instruction(Jmp(_)) | Instruction(Jcc(_)) | Instruction(Call(_)) => unknown
		Instruction(CallReg(_)) => going_on(Spoils)
		Instruction(MovRegReg({ to: Rsp, from })) if !is_same(from, Rbp) => ending
		Instruction(instruction) => writing(registers_written(instruction).any(Registers.is_spare))
		Mark(_) => going_on(Runs)
		JmpTo(label) =>
			match marks.get(label) {
				Ok(target) => { successors: [target], kind: Runs }
				Err(_) => unknown
			}
		JccTo({ condition: _, label }) =>
			match marks.get(label) {
				Ok(target) => { successors: next_statements.append(target), kind: Runs }
				Err(_) => unknown
			}
		CallTo(label) =>
			if !marks.contains(label) {
				going_on(Spoils)
			} else if calls.returning.contains(label) {
				writing(!calls.keeping.contains(label))
			} else {
				ending
			}
		LeaTo({ to, label: _ }) => writing(Registers.is_spare(to))
		Data(_) | Distance(_) => unknown
	}
}

## Whether a way from the step ends at a `ret` as far as it can be told: it
## is one, or it can't be followed.
is_ending_in_return : Step -> Bool
is_ending_in_return = |step|
	match step.kind {
		Returns | Unknown => True
		Runs | Spoils => False
	}

## Whether the step spoils a caller's registers by itself: it can't be
## followed, or it writes one and a way after it comes back, by
## `returning_steps`.
is_spoiling_before_return : Step, List(Bool) -> Bool
is_spoiling_before_return = |step, returning_steps|
	match step.kind {
		Unknown => True
		Spoils => step.successors.any(|next| returning_steps.get(next) ?? True)
		Runs | Returns => False
	}

## Whether the `syscall` at `at` ends the program: exit_group (231) or exit
## (60) put in `rax` by the instruction just before it.
is_exit_number : List(Assembly.Statement), U64 -> Bool
is_exit_number = |statements, at|
	if at == 0 {
		False
	} else {
		match statements.get(at - 1) {
			Ok(Instruction(MovRegImm({ to: Rax, value }))) => value == 231 or value == 60
			_ => False
		}
	}

## For each step, whether a way from it reaches one that `seeds` holds.
## The sweeps run from the last step back, so a way that runs on is found in
## one, and each jump back takes one more.
reaching_steps : List(Step), List(Bool) -> List(Bool)
reaching_steps = |steps, seeds| {
	count = steps.len()
	missing = "SpareKeeping.reaching_steps: a step at its place"
	var $reached = seeds
	var $changed = True
	while $changed {
		$changed = False
		for back in 0..<count {
			at = count - 1 - back
			if !($reached.get(at) ?? True) {
				step = steps.get(at) ?? crash missing
				if step.successors.any(|next| $reached.get(next) ?? True) {
					$reached = $reached.set(at, True) ?? crash missing
					$changed = True
				}
			}
		}
	}
	$reached
}

## The set of the labels of `marked`, each with where it is marked.
label_set : List((Str, U64)) -> Set(Str)
label_set = |marked| {
	var $set = Set.empty()
	for (label, _) in marked {
		$set = $set.insert(label)
	}
	$set
}

## Whether two registers are the same.
is_same : X86.Register, X86.Register -> Bool
is_same = |one, other| X86.register_index(one) == X86.register_index(other)

## The general registers an instruction writes, those it writes by its
## nature among them. Every instruction is named, so a new one must say.
registers_written : X86.Instruction -> List(X86.Register)
registers_written = |instruction|
	match instruction {
		MovRegReg({ to, from: _ }) | MovRegImm({ to, value: _ }) => [to]
		MovRegMem({ to, from: _ }) | Lea({ to, from: _ }) | Imul({ to, from: _ }) => [to]
		Cmov({ condition: _, to, from: _ }) => [to]
		Alu({ operation, to, from: _ }) => written_registers(operation, to)
		AluImm({ operation, to, value: _ }) => written_registers(operation, to)
		ImulWide(_) | Div(_) | Idiv(_) | Div32(_) | Cqo => [Rax, Rdx]
		Neg(register) | Pop(register) => [register]
		Shift({ operation: _, reg, count: _ }) => [reg]
		Setcc({ condition: _, to }) =>
			match to {
				Al => [Rax]
				Cl => [Rcx]
				Dl => [Rdx]
				Bl => [Rbx]
			}
		MovzxByte({ to, from: _ }) | MovzxByteLoad({ to, from: _ }) => [to]
		Cvttsd2si({ to, from: _ }) | MovqFromXmm({ to, from: _ }) => [to]
		RepMovsb => [Rcx, Rsi, Rdi]
		Push(_) => [Rsp]
		Syscall => [Rax, Rcx, R11]
		Jmp(_) | Jcc(_) | Call(_) | CallReg(_) | Ret => []
		MovMemReg(_) | MovByteStore(_) | Test(_) => []
		MovsdRegReg(_) | MovsdLoad(_) | MovsdStore(_) | Sse(_) | Ucomisd(_) => []
		Cvtsi2sd(_) | MovqToXmm(_) => []
	}

## `to`, written by an operation unless it only sets the flags.
written_registers : X86.AluOperation, X86.Register -> List(X86.Register)
written_registers = |operation, to|
	match operation {
		Cmp => []
		Add | Or | And | Sub | Xor => [to]
	}

## Whether the labels of `statements` that keep the spare registers are
## `expected`, for the expects.
is_kept_set : List(Assembly.Statement), List(Str) -> Bool
is_kept_set = |statements, expected| {
	kept = SpareKeeping.spare_keeping_labels(statements)
	kept.len() == expected.len() and expected.all(|label| kept.contains(label))
}

expect {
	# A routine that writes only rax keeps them; one that writes r10 doesn't,
	# nor does one that calls it, nor one that calls back through a register;
	# one that calls the first keeps them.
	statements = [
		Assembly.Statement.Mark("plain"),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		Instruction(Ret),
		Mark("writer"),
		Instruction(MovRegImm({ to: R10, value: 1 })),
		Instruction(Ret),
		Mark("caller_of_writer"),
		CallTo("writer"),
		Instruction(Ret),
		Mark("caller_back"),
		Instruction(CallReg(Rax)),
		Instruction(Ret),
		Mark("caller_of_plain"),
		CallTo("plain"),
		Instruction(Ret),
	]
	is_kept_set(statements, ["caller_of_plain", "plain"])
}

expect {
	# A write on a way that ends the program, or after a call of a routine
	# that never comes back, costs nothing; a write before a jump to a `ret`
	# does, and so does a `syscall` that isn't an exit.
	statements = [
		Assembly.Statement.Mark("stops"),
		Instruction(MovRegImm({ to: Rbx, value: 1 })),
		Instruction(MovRegImm({ to: Rax, value: 231 })),
		Instruction(Syscall),
		Mark("may_stop"),
		JccTo({ condition: E, label: "stops" }),
		Instruction(Ret),
		Mark("after_stop"),
		CallTo("stops"),
		Instruction(MovRegImm({ to: R9, value: 1 })),
		Instruction(Ret),
		Mark("jumps_back"),
		Instruction(Pop(R11)),
		JmpTo("may_stop"),
		Mark("writes"),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		Instruction(Syscall),
		Instruction(Ret),
	]
	is_kept_set(statements, ["after_stop", "may_stop", "stops"])
}

expect {
	# Two routines that call each other keep them when neither writes; a way
	# into data, or a call by a bare offset, spoils the routine that has it.
	statements = [
		Assembly.Statement.Mark("ping"),
		JccTo({ condition: E, label: "ping_done" }),
		CallTo("pong"),
		Mark("ping_done"),
		Instruction(Ret),
		Mark("pong"),
		CallTo("ping"),
		Instruction(Ret),
		Mark("raw"),
		Instruction(Call(0)),
		Instruction(Ret),
		Mark("into_data"),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		Data([0]),
	]
	is_kept_set(statements, ["ping", "ping_done", "pong"])
}
