## This module takes out the jumps the lowered code doesn't need. A test's
## slow way is lowered where the test is, so an item read of an array of
## numbers is the test's `jae slow`, the fast way's load and its `jmp done`
## over the slow way, `slow: jmp stop`, then `done:`: the fast way, the usual
## one, takes a jump at every access. `thread_jumps` walks the whole program,
## the runtime's routines too (whose rounds RuntimePosts runs once, when
## js-x86 is built, and stands beside a program's as these rounds would),
## and does three things, in rounds until a round changes nothing (the
## second round, unless a chain of jumps is longer than `final_target`
## follows):
##
## - **A jump to a jump goes to its target** (`thread_each_jump`): a jump,
##   or a conditional jump, to a label whose first instruction is a jump goes
##   where that jump goes, so `jae slow` is `jae stop`.
## - **Code no way reaches is taken out** (`reached_labels`, then
##   `unreached_dropped`): one walk finds what is reached, and the rest,
##   but data, goes.
## - **A jump to the place just after it is taken out**
##   (`next_jumps_dropped`): `jmp done` right before `done:`.
##
## **THE RULE, KEPT CONSERVATIVE.** A label is reached only by a reached
## statement that names it (`Assembly.label_named`: a jump, a call, a `lea`
## of it, a distance to it), as Forwarding and Moves hold it, or by falling
## into it from a reached statement that isn't a `jmp` or a `ret`. What is
## reached from the roots (`reached_labels`) stays, and a label only dead
## code names, a dead cycle's included, is reached by no way. Data stays
## wherever it is, since only a label before it is a way to it. A jump is
## followed only to an unconditional jump to a label (`JmpTo`), never into a
## cycle of them, and nothing else changes: no instruction other than a jump
## is taken out or moved.
##
## **WHICH LABELS ARE REACHED IS JUMPS' OWN FACT, FOUND ONCE A ROUND.** A
## round's threading changes which labels are named (a jump to a jump no
## longer names the hop), so its walk reads the statements as the threading
## left them. Taking out changes no kept label's first instruction, so the
## next round finds nothing more to do, and `thread_jumps_beside` holds that
## it doesn't (`settled`). The passes after Jumps read the names as its last
## round left them, found once (`RuntimePosts.posts_of_whole`, and
## RuntimePosts' phases beside the runtime).
import Assembly

Jumps :: [].{

	## The statements with each jump to a jump made a jump to its target,
	## each statement no way reaches and each jump to just after it taken out.
	thread_jumps : List(Assembly.Statement) -> List(Assembly.Statement)
	thread_jumps = |statements| Jumps.thread_jumps_beside(statements, alone).threaded

	## `thread_jumps` of statements that run beside others it doesn't see
	## (RuntimePosts): `beside.named` are labels the others reach (roots of
	## the walk), and `beside.hops` the others' labels whose first
	## instruction is a jump, by their targets. It says how many rounds it
	## ran; a round that took nothing out ends them, and one always does
	## within `most_rounds` (a crash says otherwise).
	thread_jumps_beside : List(Assembly.Statement),
	Jumps.Others -> {
		threaded : List(Assembly.Statement),
		rounds : U64,
	}
	thread_jumps_beside = |statements, beside| {
		var $now = statements
		for round in 0..<most_rounds {
			once = Jumps.round_beside($now, beside)
			if once.len() == $now.len() {
				return { threaded: once, rounds: round + 1 }
			}
			$now = once
		}
		crash "Jumps.thread_jumps_beside: unsettled after most_rounds rounds"
	}

	## One round of `thread_jumps_beside`: the statements after it.
	round_beside : List(Assembly.Statement), Jumps.Others -> List(Assembly.Statement)
	round_beside = |statements, beside| {
		threaded = Jumps.round_threaded(statements, beside.hops)
		Jumps.round_dropped(threaded, Jumps.reached_labels(threaded, beside.named))
	}

	## A round's threading: each jump to a jump made a jump to its target,
	## the hops of the labels beside taken too.
	round_threaded : List(Assembly.Statement), Dict(Str, Str) -> List(Assembly.Statement)
	round_threaded = |statements, hops| thread_each_jump(statements, hops)

	## A round's taking out, after its threading: what no way reaches (each
	## label of `reached` starts a reached run), then each jump to just
	## after it.
	round_dropped : List(Assembly.Statement), Set(Str) -> List(Assembly.Statement)
	round_dropped = |threaded, reached| next_jumps_dropped(unreached_dropped(threaded, reached))

	## The labels a walk of the statements reaches. Its roots, the allow-list:
	##
	## - the start, the first statement, which the program is entered at;
	## - each label of `beside`, reached by statements this walk doesn't see
	##   (RuntimePosts' units, or the runtime's names of the program's);
	## - each label a distance names: a distance is data, which stays
	##   wherever it stands, so what it names is reached whether or not a
	##   run reaches it.
	##
	## From each root it walks a run (`walked_run`), and each label a run's
	## statements name (`Assembly.label_named`) is reached and walked in turn.
	## Each statement is walked at most once.
	reached_labels : List(Assembly.Statement), Set(Str) -> Set(Str)
	reached_labels = |statements, beside| {
		marks = Jumps.mark_places(statements)
		var $reached = beside
		var $waiting = beside.to_list()
		var $at = 0
		while $at < statements.len() {
			match statements.get($at) {
				Ok(Distance(label)) if !$reached.contains(label) => {
					$reached = $reached.insert(label)
					$waiting = $waiting.append(label)
				}
				_ => {}
			}
			$at = $at + 1
		}
		var $walked = Set.empty()
		var $next = Ok(0)
		var $going = True
		while $going {
			match $next {
				Ok(start) => {
					run = Jumps.walked_run(statements, { at: start, walked: $walked })
					$walked = run.walked
					for label in run.names {
						if !$reached.contains(label) {
							$reached = $reached.insert(label)
							$waiting = $waiting.append(label)
						}
					}
				}
				Err(NoRun) => {}
			}
			match $waiting.last() {
				Ok(label) => {
					$waiting = $waiting.drop_last(1)
					$next = if $walked.contains(label) {
						Err(NoRun)
					} else {
						marks.get(label).map_err(|_| NoRun)
					}
				}
				Err(_) => {
					$going = False
				}
			}
		}
		$reached
	}

	## A run of the walk from the statement at `at`: each statement on to a
	## `jmp` or a `ret`, or to a label `walked` already holds (what follows
	## it was walked). It gives the labels the run's statements name, and
	## `walked` with the labels it passed.
	walked_run : List(Assembly.Statement),
	{ at : U64, walked : Set(Str) } -> {
		names : List(Str),
		walked : Set(Str),
	}
	walked_run = |statements, { at, walked }| {
		var $names = []
		var $walked = walked
		var $place = at
		while $place < statements.len() {
			statement = statements.get($place) ?? crash "Jumps.walked_run: a statement"
			$place = $place + 1
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					if $walked.contains(label) {
						return { names: $names, walked: $walked }
					}
					$walked = $walked.insert(label)
				}
				_ => {
					match Assembly.label_named(statement) {
						Ok(label) => {
							$names = $names.append(label)
						}
						Err(NamesNone) => {}
					}
					match statement {
						JmpTo(_) | Instruction(Ret) => return { names: $names, walked: $walked }
						_ => {}
					}
				}
			}
		}
		{ names: $names, walked: $walked }
	}

	## Each label the statements mark, by its place.
	mark_places : List(Assembly.Statement) -> Dict(Str, U64)
	mark_places = |statements| {
		var $places = Dict.empty()
		var $at = 0
		while $at < statements.len() {
			match statements.get($at) {
				Ok(Mark(label)) | Ok(SlowMark({ label, done: _ })) => {
					$places = $places.insert(label, $at)
				}
				_ => {}
			}
			$at = $at + 1
		}
		$places
	}

	## The most rounds `thread_jumps` runs.
	most_rounds : U64
	most_rounds = 8

	## What `thread_jumps_beside` takes of the labels beside.
	Others : { named : Set(Str), hops : Dict(Str, Str) }

	## Each label's first instruction that is an unconditional jump to a
	## label, by the label.
	hops_of : List(Assembly.Statement) -> Dict(Str, Str)
	hops_of = |statements| jump_labels(statements)
}

## Nothing beside.
alone : Jumps.Others
alone = { named: Set.empty(), hops: Dict.empty() }

## Each label's first instruction that is an unconditional jump to a label,
## by the label: the jump's target. A while loop walks the statements, not a
## `for`, whose every step cost the dev build over a thousand instructions
## on this hot walk.
jump_labels : List(Assembly.Statement) -> Dict(Str, Str)
jump_labels = |statements| {
	var $hops = Dict.empty()
	# The labels marked since the last instruction.
	var $marks = []
	var $at = 0
	while $at < statements.len() {
		statement = statements.get($at) ?? crash "Jumps.jump_labels: a statement"
		$at = $at + 1
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marks = $marks.append(label)
			}
			JmpTo(target) => {
				for label in $marks {
					$hops = $hops.insert(label, target)
				}
				$marks = []
			}
			_ => {
				$marks = []
			}
		}
	}
	$hops
}

## Where a jump to `label` ends up, following jumps to jumps, at most
## eight of them, so a cycle of jumps ends. A while loop counts them, not a
## `for` over a range, whose every step cost the dev build thousands of
## instructions at every jump.
final_target : { hops : Dict(Str, Str), outside : Dict(Str, Str) }, Str -> Str
final_target = |{ hops, outside }, label| {
	var $at = label
	var $hops_followed = 0
	while $hops_followed < 8 {
		$hops_followed = $hops_followed + 1
		hop = match hops.get($at) {
			Ok(next) => Ok(next)
			Err(_) => outside.get($at)
		}
		match hop {
			Ok(next) if next != label => {
				$at = next
			}
			_ => return $at
		}
	}
	$at
}

## The statements with each jump to a jump made a jump to its target.
thread_each_jump : List(Assembly.Statement), Dict(Str, Str) -> List(Assembly.Statement)
thread_each_jump = |statements, outside| {
	hops = jump_labels(statements)
	statements.map(
		|statement|
			match statement {
				JmpTo(label) => JmpTo(final_target({ hops, outside }, label))
				JccTo({ condition, label }) => {
					landing = final_target({ hops, outside }, label)
					JccTo({ condition, label: landing })
				}
				_ => statement
			},
	)
}

## The statements with what follows a jump or a `ret`, up to the next label
## of `reached`, taken out, data kept. A while loop walks them, not a `for`,
## whose every step cost the dev build over a thousand instructions on this
## hot walk.
unreached_dropped : List(Assembly.Statement), Set(Str) -> List(Assembly.Statement)
unreached_dropped = |statements, reached_labels| {
	var $kept = List.with_capacity(statements.len())
	var $reached = True
	var $at = 0
	while $at < statements.len() {
		statement = statements.get($at) ?? crash "Jumps.unreached_dropped: a statement"
		$at = $at + 1
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) if reached_labels.contains(label) => {
				$reached = True
				$kept = $kept.append(statement)
			}
			Data(_) | Distance(_) => {
				$kept = $kept.append(statement)
			}
			_ =>
				if $reached {
					$kept = $kept.append(statement)
					$reached = match statement {
						JmpTo(_) | Instruction(Ret) => False
						_ => True
					}
				}
		}
	}
	$kept
}

## The statements with each jump to the labels right after it taken out,
## after any jumps between taken out too: a walk from the last statement
## back keeps the labels marked right after each place in what is kept, so
## `jmp b; a: jmp b; b:` loses both jumps at once. While loops walk them,
## not `for`s over a range, whose every step cost the dev build thousands of
## instructions on one of the lowering's hottest walks.
next_jumps_dropped : List(Assembly.Statement) -> List(Assembly.Statement)
next_jumps_dropped = |statements| {
	var $dropped = List.repeat(False, statements.len())
	var $ahead = []
	var $back = statements.len()
	while $back > 0 {
		$back = $back - 1
		statement = statements.get($back) ?? crash "Jumps.next_jumps_dropped: a statement"
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$ahead = $ahead.append(label)
			}
			JmpTo(label) if $ahead.contains(label) => {
				$dropped = $dropped.set($back, True) ?? crash "Jumps.next_jumps_dropped: a place"
			}
			_ => {
				$ahead = []
			}
		}
	}
	var $kept = List.with_capacity(statements.len())
	var $at = 0
	while $at < statements.len() {
		statement = statements.get($at) ?? crash "Jumps.next_jumps_dropped: a statement"
		if !($dropped.get($at) ?? crash "Jumps.next_jumps_dropped: a place") {
			$kept = $kept.append(statement)
		}
		$at = $at + 1
	}
	$kept
}

## Whether `thread_jumps` makes of `statements` the code of `expected`.
threads_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
threads_to = |statements, expected|
	Assembly.assemble(Jumps.thread_jumps(statements)) == Assembly.assemble(expected)

## A test's slow way that is a jump elsewhere: the test jumps there, and the
## fast way's jump over the slow way goes.
expect {
	threads_to(
		[
			JccTo({ condition: Ae, label: "slow" }),
			Instruction(MovRegImm({ to: Rax, value: 1 })),
			JmpTo("done"),
			Mark("slow"),
			JmpTo("stop"),
			Mark("done"),
			Instruction(Ret),
			Mark("stop"),
			Instruction(Ret),
		],
		[
			JccTo({ condition: Ae, label: "stop" }),
			Instruction(MovRegImm({ to: Rax, value: 1 })),
			Mark("done"),
			Instruction(Ret),
			Mark("stop"),
			Instruction(Ret),
		],
	)
}

## A cycle of jumps ends, and code another way reaches stays.
expect {
	body = [
		Assembly.Statement.Mark("one"),
		JmpTo("two"),
		Mark("two"),
		JmpTo("one"),
		Mark("other"),
		Instruction(Ret),
		JccTo({ condition: E, label: "other" }),
	]
	Assembly.assemble(Jumps.thread_jumps(body)).is_ok()
}

## A dead cycle goes: a routine nothing reached calls calls itself, and a
## loop of it jumps back to its own label, yet neither keeps it.
expect {
	threads_to(
		[
			Instruction(Ret),
			Mark("dead"),
			CallTo("dead"),
			Mark("loop"),
			JccTo({ condition: E, label: "loop" }),
			Instruction(Ret),
		],
		[Instruction(Ret)],
	)
}

## A dead call tree goes in one round: a routine nothing calls, the one only
## it calls, and the one only that calls.
expect {
	body = [
		Assembly.Statement.Instruction(Ret),
		Mark("one"),
		CallTo("two"),
		Instruction(Ret),
		Mark("two"),
		CallTo("three"),
		Instruction(Ret),
		Mark("three"),
		Instruction(Ret),
	]
	Assembly.assemble(Jumps.round_beside(body, alone)) == Assembly.assemble([Instruction(Ret)])
}

## A label only a `lea` reached names is kept, with what follows it, and
## what that names.
expect {
	body = [
		Assembly.Statement.LeaTo({ to: Rax, label: "entry" }),
		Instruction(Ret),
		Mark("entry"),
		CallTo("helper"),
		Instruction(Ret),
		Mark("helper"),
		Instruction(Ret),
	]
	Assembly.assemble(Jumps.round_beside(body, alone)) == Assembly.assemble(body)
}
