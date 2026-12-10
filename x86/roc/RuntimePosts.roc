## This module runs Lowering's post-passes (Jumps, Forwarding, Moves, then
## Jumps again, then LoopRotation over the program's own code) over a
## program with the runtime's statements done once, when js-x86 is built,
## rather than on every compile. The runtime is most of what a small
## program's passes walk (7,447 statements, about 20 ms of the fib race's
## 45).
##
## **WHAT IS COMPILED IS THE SAME, BYTE FOR BYTE**, as the passes make of
## the whole (`posts_of_program`): the program's own statements
## (`program_statements`: the start and the functions), then the runtime's
## (`RuntimeCode.items`), then `tail_statements` (the texts and the closure records).
##
## **THE RUNTIME IN UNITS.** The runtime is cut after every `jmp` and `ret`,
## so no way falls into a unit: each is entered only at its labels. Jumps
## keeps a unit from its first label that is named (by the program, the
## tail or a unit kept) and drops what comes before it, round after round,
## until the units kept name each other. Forwarding and Moves forget what
## they know at a `jmp` and a `ret`, so a unit's passes see only its own
## statements, which of its labels are named, whose address is taken among
## the labels it jumps to, and what is read at them. So every unit is passed
## once, when js-x86 is built, as if every unit were kept (each unit's first
## labels taken as named, and a seam between units that stops a jump from
## being dropped as one to just after it), and a compile runs Jumps' rounds
## over the program beside the units as Jumps runs them over the whole
## (`phase`), then holds that what each unit kept saw alone is what it sees
## beside this program:
##
## - **Its labels are named as they were** (`named_held`): each label it
##   keeps past the one it is kept from is named exactly when the runtime
##   alone named it.
## - **Its labels' addresses are taken as they were**: each label it jumps
##   to has its address taken (a call, a `lea`, a distance) beside this
##   program exactly when it had in the runtime alone.
## - **No jump of it is to just after it** (`ends_apart`): a unit ending
##   with a `jmp` is not followed, in what is kept, by a unit starting with
##   that `jmp`'s label (Jumps would drop the jump and the two would run
##   together), nor is the program's code.
## - **What it reads at a unit passed with the program is as it was**
##   (`reads_held`, `hops_held`).
##
## **A UNIT THAT DOESN'T FIT IS PASSED WITH THE PROGRAM**: its statements go
## through the passes with the program's, in its place in the whole's
## order, and the compile is run again with it so (`posts_beside`), until
## every unit done once fits. The units that most programs pass are found
## when js-x86 is built (`seed`), so most compiles fit at the first try.
## The allocator's kind entries are such units: each ends with a jump to
## the shared path, and the last one a program keeps runs into it. The
## program's code must end with a `ret` or a `jmp`, and the tail must be
## labels, data and distances; where either isn't so, or the units passed
## keep growing, the whole is passed as before.
##
## The runtime names no label of the program's or the tail's, so the
## program's passes take the runtime's labels as they stand beside it (its
## hops, what is read at them, whose address is taken).
import Assembly
import Forwarding
import Jumps
import LoopRotation
import LoweringBasics
import Moves
import ObjectTable
import Runtime
import RuntimeCode
import StringMethods

RuntimePosts :: [].{

	## The post-passes of `program_statements`, then the runtime's
	## statements, then `tail_statements`, as `posts_of_whole` makes them,
	## and how they were run (`way`): `beside` when the runtime's were taken
	## as done, else why the whole was passed.
	posts : {
		program_statements : List(Assembly.Statement),
		tail_statements : List(Assembly.Statement),
	} -> { statements : List(Assembly.Statement), way : Str }
	posts = |{ program_statements, tail_statements }|
		match posts_beside({ program_statements, tail_statements }) {
			Ok({ statements, tries, passed }) => {
				tries_text = "${tries.to_str()} tries"
				passed_text = "${passed.to_str()} units passed with the program"
				seed_text = "${seed.len().to_str()} from the start"
				{ statements, way: "beside (${tries_text}, ${passed_text}, ${seed_text})" }
			}
			Err(Apart(why)) => {
				rest_statements = RuntimeCode.items.concat(tail_statements)
				{
					statements: RuntimePosts.posts_of_program({
						program_statements,
						rest_statements,
					}),
					way: why,
				}
			}
		}

	## The post-passes over the program's statements and the rest (the
	## runtime's and the tail's), as `posts` makes them: `posts_of_whole`
	## over the two with the seam between them, then LoopRotation over the
	## program's code alone, the part before the seam, and the seam taken
	## out. The seam changes nothing the passes make: the program's code ends
	## with a `ret` or a `jmp`, after which Forwarding and Moves know nothing
	## already, and a `jmp` to just after it, which the seam would keep, is a
	## program `posts` passes this way, never beside (`ends_apart`). Only the
	## program's code is rotated, the runtime's being done once, so a compile
	## walks no more than its own code (LoopRotation's walk over the whole
	## cost the dev build 3% to 12% of a race's compile).
	posts_of_program : {
		program_statements : List(Assembly.Statement),
		rest_statements : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	posts_of_program = |{ program_statements, rest_statements }| {
		done = RuntimePosts.posts_of_whole(program_statements.append(seam).concat(rest_statements))
		at = done.find_first_index(is_seam) ?? crash "RuntimePosts.posts_of_program: the seam"
		LoopRotation.loops_rotated(done.take_first(at)).concat(done.drop_first(at + 1))
	}

	## The post-passes over a whole program's statements: Jumps first, so
	## that the labels its threading leaves unnamed (an item read's `done`) no
	## longer end Forwarding's and Moves' straight runs; then again, for the
	## jumps Moves leaves next to their labels. The labels named after the
	## first Jumps are found once and read by Forwarding and Moves both, as
	## `trial_posts` hands them its phase's (Forwarding changes no label's
	## naming, so Moves sees the same).
	posts_of_whole : List(Assembly.Statement) -> List(Assembly.Statement)
	posts_of_whole = |statements| {
		jumped = Jumps.thread_jumps(statements)
		named = Assembly.named_labels(jumped)
		moved = Moves.trim_moves_named(Forwarding.forward_loads_named(jumped, named), named)
		Jumps.thread_jumps(moved)
	}

}

## A distance to this label, which nothing marks, stands between the units
## while their passes run: no pass takes it out or moves anything past it.
seam_label : Str
seam_label = "runtime_posts_seam"

seam : Assembly.Statement
seam = Distance(seam_label)

## A gap is the seam's mechanism, kept in one home with it: a distance to a
## label nothing marks, which no pass takes out or moves anything past. It
## stands between two own pieces (the program's code, the units passed with
## it) that the units done once from `from` until `until` stand between in
## the whole, so the passes judge a jump to just after an own piece on what
## really follows. Once every one of those units is dropped, the two pieces
## are neighbours in the whole, and a phase takes the gap out (`phase`);
## `own_cut` takes out what is left. Its label names the unit after it.
Gap : { from : U64, until : U64 }

gap_prefix : Str
gap_prefix = "runtime_posts_gap_"

gap_label_of : Gap -> Str
gap_label_of = |{ from: _, until }| "${gap_prefix}${until.to_str()}"

## Whether a statement is a gap between own pieces.
is_gap : Assembly.Statement -> Bool
is_gap = |statement|
	match statement {
		Distance(label) => label.starts_with(gap_prefix)
		_ => False
	}

## Whether a gap's units done once are all dropped as `places` stands
## (a unit of data is never dropped).
gap_closed : Gap, List(U64) -> Bool
gap_closed = |{ from, until }, places|
	{
		var $at = from
		while $at < until {
			unit = units.get($at) ?? crash "RuntimePosts.gap_closed: a unit"
			place = places.get($at) ?? crash "RuntimePosts.gap_closed: a place"
			if !unit.code or place < unit.segments.len() {
				return False
			}
			$at = $at + 1
		}
		True
	}

## Whether a statement is the seam.
is_seam : Assembly.Statement -> Bool
is_seam = |statement|
	match statement {
		Distance(label) => label == seam_label
		_ => False
	}

## The runtime cut after every `jmp` and `ret`.
pieces : List(List(Assembly.Statement))
pieces = {
	var $out = []
	var $now = []
	for statement in RuntimeCode.items {
		$now = $now.append(statement)
		ends = match statement {
			JmpTo(_) | Instruction(Ret) => True
			_ => False
		}
		if ends {
			$out = $out.append($now)
			$now = []
		}
	}
	if $now.is_empty() {
		$out
	} else {
		$out.append($now)
	}
}

## The pieces with the seam between each two.
seamed_statements : List(List(Assembly.Statement)) -> List(Assembly.Statement)
seamed_statements = |parts| {
	var $out = []
	for part in parts {
		if !$out.is_empty() {
			$out = $out.append(seam)
		}
		$out = $out.concat(part)
	}
	$out
}

## Statements cut at each seam, the seams left out.
pieces_between_seams : List(Assembly.Statement) -> List(List(Assembly.Statement))
pieces_between_seams = |statements| {
	var $out = []
	var $now = []
	for statement in statements {
		if is_seam(statement) {
			$out = $out.append($now)
			$now = []
		} else {
			$now = $now.append(statement)
		}
	}
	$out.append($now)
}

## The labels marked before a unit's first statement that isn't a label.
leading_marks : List(Assembly.Statement) -> List(Str)
leading_marks = |statements| {
	var $marks = []
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marks = $marks.append(label)
			}
			_ => return $marks
		}
	}
	$marks
}

## The labels marked before the statements' first code (data between
## them passed by).
opening_marks : List(Assembly.Statement) -> List(Str)
opening_marks = |statements| {
	var $marks = []
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marks = $marks.append(label)
			}
			Data(_) | Distance(_) => {}
			_ => return $marks
		}
	}
	$marks
}

## Every label the statements mark.
marks_of : List(Assembly.Statement) -> List(Str)
marks_of = |statements| {
	var $marks = []
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$marks = $marks.append(label)
			}
			_ => {}
		}
	}
	$marks
}

## Every label the statements name, once each.
names_of : List(Assembly.Statement) -> List(Str)
names_of = |statements| Assembly.named_labels(statements).to_list()

## Every label whose address the statements take: by a call, a `lea` or a
## distance.
addressed_of : List(Assembly.Statement) -> Set(Str)
addressed_of = |statements| {
	var $addressed = Set.empty()
	for statement in statements {
		match statement {
			CallTo(label) | Distance(label) | LeaTo({ to: _, label }) => {
				$addressed = $addressed.insert(label)
			}
			_ => {}
		}
	}
	$addressed
}

## Every label the statements jump to.
jumped_of : List(Assembly.Statement) -> List(Str)
jumped_of = |statements| {
	var $jumped = []
	for statement in statements {
		match statement {
			JmpTo(label) | JccTo({ condition: _, label }) => {
				$jumped = $jumped.append(label)
			}
			_ => {}
		}
	}
	$jumped
}

## Whether a unit holds code, not only labels and data.
holds_code : List(Assembly.Statement) -> Bool
holds_code = |statements|
	statements.any(
		|statement|
			match statement {
				Mark(_) | SlowMark(_) | Data(_) | Distance(_) => False
				_ => True
			},
	)

## Whether a unit holds data or a distance.
holds_data : List(Assembly.Statement) -> Bool
holds_data = |statements|
	statements.any(
		|statement|
			match statement {
				Data(_) | Distance(_) => True
				_ => False
			},
	)

## The label of a `jmp` that ends the statements, if one does.
last_jump : List(Assembly.Statement) -> Try(Str, [NoJump])
last_jump = |statements|
	match statements.last() {
		Ok(JmpTo(label)) => Ok(label)
		_ => Err(NoJump)
	}

## Every unit's first labels, taken as named while the runtime is passed
## alone, so that no unit is dropped.
first_labels : Set(Str)
first_labels = {
	var $all = Set.empty()
	for piece in pieces {
		for label in leading_marks(piece) {
			$all = $all.insert(label)
		}
	}
	$all
}

## The labels of both sets.
with_labels : Set(Str), Set(Str) -> Set(Str)
with_labels = |one, other| {
	var $all = one
	for label in other {
		$all = $all.insert(label)
	}
	$all
}

## The runtime through the first Jumps, alone, every unit kept.
first_jumps : { threaded : List(Assembly.Statement), rounds : U64 }
first_jumps = Jumps.thread_jumps_beside(
	seamed_statements(pieces),
	{ named: first_labels, hops: Dict.empty() },
)

## The labels named while the runtime's Forwarding and Moves run alone.
alone_named : Set(Str)
alone_named = with_labels(Assembly.named_labels(first_jumps.threaded), first_labels)

## The runtime through Forwarding, alone.
forwarded : List(Assembly.Statement)
forwarded = Forwarding.forward_loads_named(first_jumps.threaded, alone_named)

## The labels whose address the runtime takes, alone.
alone_addressed : Set(Str)
alone_addressed = addressed_of(forwarded)

## The runtime through Moves, alone, and what its walks found read at its
## labels.
trimmed : { trimmed : List(Assembly.Statement), reads : List(Dict(Str, U32)) }
trimmed = Moves.trim_moves_beside(
	forwarded,
	{ named: alone_named, beside: { addressed: Set.empty(), reads: [Dict.empty(), Dict.empty()] } },
)

## The runtime through the second Jumps, alone, every unit kept.
second_jumps : { threaded : List(Assembly.Statement), rounds : U64 }
second_jumps = Jumps.thread_jumps_beside(
	trimmed.trimmed,
	{ named: first_labels, hops: Dict.empty() },
)

## The hops of the runtime's labels in each Jumps.
first_hops : Dict(Str, Str)
first_hops = Jumps.hops_of(first_jumps.threaded)

second_hops : Dict(Str, Str)
second_hops = Jumps.hops_of(trimmed.trimmed)

## A unit's statements from one label to the next (the first from the
## unit's start to its first label, its `label` empty), as the passes left
## them, and what a compile checks of them. Jumps keeps a unit from its
## first label that is named on, so a unit is kept from one of these on.
Segment : {
	label : Str,

	## Whether the runtime alone took its label as named (a unit's first
	## labels always), and whether its label is one the unit starts with.
	named : Bool,
	leading : Bool,

	## Its label's number (`label_numbers`; `label_count` for none).
	number : U64,

	## Its count of statements after the first Jumps, and after Moves, and
	## each with the counts of the segments after it in its unit.
	first_length : U64,
	trimmed_length : U64,
	first_rest : U64,
	trimmed_rest : U64,

	## The numbers of the labels it names after the first Jumps, and after
	## the second.
	first_names : List(U64),
	second_names : List(U64),

	## The labels it jumps to before Moves, each with its address taken in
	## the runtime alone or not.
	reached : List({ label : Str, addressed : Bool }),

	## Whose address it takes before Moves.
	addressed_labels : List(Str),

	## Its statements after every pass.
	done : List(Assembly.Statement),
}

## One unit of the runtime, as its passes left it.
Unit : {
	## Whether it holds code (else only labels and data, always kept).
	code : Bool,
	segments : List(Segment),

	## The numbers of the labels it marks before its first code, in order
	## (for a unit of data, whose unnamed labels Jumps drops before its first
	## named one).
	opening_numbers : List(U64),

	## Its count of statements before the passes.
	piece_length : U64,

	## The label of a `jmp` it ends with, after each Jumps.
	first_last : Try(Str, [NoJump]),
	second_last : Try(Str, [NoJump]),
}

## A unit's statements cut at each label: the statements before its first
## label (with the label ""), then each label's.
segments_of : List(Assembly.Statement) -> List(
	{ label : Str, statements : List(Assembly.Statement) },
)
segments_of = |statements| {
	var $out = []
	var $label = ""
	var $now = []
	for statement in statements {
		match statement {
			Mark(label) | SlowMark({ label, done: _ }) => {
				$out = $out.append({ label: $label, statements: $now })
				$label = label
				$now = [statement]
			}
			_ => {
				$now = $now.append(statement)
			}
		}
	}
	$out.append({ label: $label, statements: $now })
}

## The runtime's units, in its order.
units : List(Unit)
units = {
	firsts = pieces_between_seams(first_jumps.threaded)
	befores = pieces_between_seams(forwarded)
	thirds = pieces_between_seams(trimmed.trimmed)
	seconds = pieces_between_seams(second_jumps.threaded)
	var $out = []
	for at in 0..<pieces.len() {
		piece = pieces.get(at) ?? crash "RuntimePosts.units: a piece"
		first = firsts.get(at) ?? []
		before = befores.get(at) ?? []
		third = thirds.get(at) ?? []
		second = seconds.get(at) ?? []
		leading = leading_marks(piece)
		first_parts = segments_of(first)
		before_parts = segments_of(before)
		third_parts = segments_of(third)
		second_parts = segments_of(second)
		var $segments = []
		for place in 0..<first_parts.len() {
			one = first_parts.get(place) ?? crash "RuntimePosts.units: a segment"
			was = before_parts.get(place) ?? one
			trim = third_parts.get(place) ?? one
			done = second_parts.get(place) ?? one
			$segments = $segments.append({
				label: one.label,
				named: alone_named.contains(one.label),
				leading: leading.contains(one.label),
				number: label_numbers.get(one.label) ?? label_count,
				first_length: one.statements.len(),
				trimmed_length: trim.statements.len(),
				first_rest: 0,
				trimmed_rest: 0,
				first_names: numbers_of(names_of(one.statements)),
				second_names: numbers_of(names_of(done.statements)),
				reached: jumped_of(was.statements).map(
					|label| { label, addressed: alone_addressed.contains(label) },
				),
				addressed_labels: addressed_of(was.statements).to_list(),
				done: done.statements,
			})
		}
		# Each segment's count with those after it.
		var $rested = []
		var $first_rest = 0
		var $trimmed_rest = 0
		for back in 0..<$segments.len() {
			index = $segments.len() - 1 - back
			segment = $segments.get(index) ?? crash "RuntimePosts.units: a segment"
			$first_rest = $first_rest + segment.first_length
			$trimmed_rest = $trimmed_rest + segment.trimmed_length
			$rested = $rested.append({
				..segment,
				first_rest: $first_rest,
				trimmed_rest: $trimmed_rest,
			})
		}
		var $forward = []
		for back in 0..<$rested.len() {
			index = $rested.len() - 1 - back
			segment = $rested.get(index) ?? crash "RuntimePosts.units: a segment"
			$forward = $forward.append(segment)
		}
		$out = $out.append({
			code: holds_code(piece),
			segments: $forward,
			opening_numbers: numbers_of(opening_marks(piece)),
			piece_length: piece.len(),
			first_last: last_jump(first),
			second_last: last_jump(second),
		})
	}
	$out
}

## Whether each unit's forms are cut at the same labels as the runtime
## before the passes: no pass took a label out or added one.
labels_kept : Bool
labels_kept = {
	forms = [
		first_jumps.threaded,
		forwarded,
		trimmed.trimmed,
		second_jumps.threaded,
	].map(pieces_between_seams)
	List.map_with_index(
		pieces,
		|piece, at| {
			wanted = segments_of(piece).map(|part| part.label)
			forms.all(
				|form| {
					unit = form.get(at) ?? []
					segments_of(unit).map(|part| part.label) == wanted
				},
			)
		},
	).all(|kept| kept)
}

## The rules checked once, when js-x86 is built (Roc evaluates it then,
## and the expect below holds it): each pass's units are the pieces (no
## seam lost), every pass kept every unit's labels, and each Jumps settled
## in two rounds, one more round leaving it as it was.
closed : Bool
closed = {
	counts = [first_jumps.threaded, forwarded, trimmed.trimmed, second_jumps.threaded].all(
		|statements| pieces_between_seams(statements).len() == pieces.len(),
	)
	settles = |jumps| {
		again = Jumps.thread_jumps_beside(
			jumps.threaded,
			{ named: first_labels, hops: Dict.empty() },
		)
		jumps.rounds <= 2 and same_jumps(again.threaded, jumps.threaded)
	}
	counts and labels_kept and settles(first_jumps) and settles(second_jumps)
}

## The runtime's posts keep their rules (`closed`).
expect closed

## Whether a round of Jumps left statements as they were: the same count
## (a round only drops statements, so none was dropped) and every jump to
## the same label (the threading changes nothing else).
same_jumps : List(Assembly.Statement), List(Assembly.Statement) -> Bool
same_jumps = |later_statements, earlier_statements|
	later_statements.len() == earlier_statements.len() and List.map2(
		later_statements,
		earlier_statements,
		|one, other|
			match (one, other) {
				(JmpTo(late), JmpTo(early)) => late == early
				(JccTo(late), JccTo(early)) => late.label == early.label
				_ => True
			},
	).all(|same| same)

## How many of a unit of data's opening labels a round of Jumps takes
## out, given the labels named: those before the first named one, or all of
## them when none is named.
opening_dropped : Unit, List(Bool) -> U64
opening_dropped = |unit, named| {
	var $count = 0
	for number in unit.opening_numbers {
		if is_named(named, number) {
			return $count
		}
		$count = $count + 1
	}
	$count
}

## A unit's segments from `from` on.
segments_from : Unit, U64 -> List(Segment)
segments_from = |unit, from| unit.segments.drop_first(from)

## Where each unit stands in a phase: a code unit kept from a segment on
## (`places`, past the last when dropped or passed with the program), how
## many opening labels of a unit of data were taken out (`dropped`), and the
## code units done once kept (`kept`, read from `places` by `kept_units`
## each round), in the runtime's order. A code unit not kept has no
## segment kept, so a fit check finds nothing in it and a walk over the
## units as they stand adds nothing for it: the checks and walks go over
## `kept` and `data_units`, not every unit.
Standing : {
	places : List(U64),
	dropped : List(U64),
	kept : List(U64),
}

## The units of data (no code, so always kept), and the units of code, each
## in the runtime's order.
data_units : List(U64)
data_units = listed_units(|unit| !unit.code)

code_units : List(U64)
code_units = listed_units(|unit| unit.code)

listed_units : (Unit -> Bool) -> List(U64)
listed_units = |wanted| {
	var $out = []
	for at in 0..<units.len() {
		unit = units.get(at) ?? crash "RuntimePosts.listed_units: a unit"
		if wanted(unit) {
			$out = $out.append(at)
		}
	}
	$out
}

## The labels whose address the units of data take, before Moves: a unit
## of data is kept from its first segment in every phase.
data_addressed : Set(Str)
data_addressed = {
	var $addressed = Set.empty()
	for at in data_units {
		unit = units.get(at) ?? crash "RuntimePosts.data_addressed: a unit"
		for segment in unit.segments {
			for label in segment.addressed_labels {
				$addressed = $addressed.insert(label)
			}
		}
	}
	$addressed
}

## The code units done once kept as `places` stands them: those whose place
## is before their last segment's end, in the runtime's order (`Standing.kept`,
## its one home).
kept_units : List(U64) -> List(U64)
kept_units = |places|
	code_units.keep_if(
		|at| {
			unit = units.get(at) ?? crash "RuntimePosts.kept_units: a unit"
			place = places.get(at) ?? crash "RuntimePosts.kept_units: a place"
			place < unit.segments.len()
		},
	)

## The units in the whole as a phase leaves them, in its order, each once
## (a unit of data may be passed too): those passed with the program
## (`passed_units`), the code units done once kept and the units of data. A
## code unit dropped is in no piece of the whole.
units_standing : List(U64), Standing -> List(U64)
units_standing = |passed_units, standing| {
	var $out = []
	for at in List.concat(
		passed_units,
		standing.kept.concat(data_units),
	).sort_with(LoweringBasics.place_order) {
		repeated = match $out.last() {
			Ok(before) => before == at
			Err(_) => False
		}
		if !repeated {
			$out = $out.append(at)
		}
	}
	$out
}

## Where a unit stands kept from in a phase (`Standing.places`).
place_of : Standing, U64 -> U64
place_of = |standing, at| standing.places.get(at) ?? crash "RuntimePosts.place_of: a unit"

## How many opening labels of a unit of data a phase took out.
dropped_of : Standing, U64 -> U64
dropped_of = |standing, at| standing.dropped.get(at) ?? crash "RuntimePosts.dropped_of: a unit"

## The units' count of statements as they stand, by `rest`, a segment's
## count with those after it in its unit, in this phase.
standing_length : Standing, (Segment -> U64) -> U64
standing_length = |standing, rest| {
	var $sum = 0
	for at in standing.kept {
		unit = units.get(at) ?? crash "RuntimePosts.standing_length: a unit"
		place = place_of(standing, at)
		segment = unit.segments.get(place) ?? crash "RuntimePosts.standing_length: a segment"
		$sum = $sum + rest(segment)
	}
	for at in data_units {
		unit = units.get(at) ?? crash "RuntimePosts.standing_length: a unit"
		match unit.segments.get(0) {
			Ok(segment) => {
				$sum = $sum + rest(segment) - dropped_of(standing, at)
			}
			Err(_) => {}
		}
	}
	$sum
}

## Which of the runtime's labels the units name as they stand (by `names`,
## the numbers of a segment's in this phase), by their numbers.
standing_named : Standing, (Segment -> List(U64)) -> List(Bool)
standing_named = |standing, names| {
	var $named = List.repeat(False, label_count)
	# While loops, not `for`s over a range, whose every step cost the dev
	# build a thousand instructions and more: this walk runs in every phase
	# of every trial.
	kept_and_data_units = standing.kept.concat(data_units)
	var $at = 0
	while $at < kept_and_data_units.len() {
		at = kept_and_data_units.get($at) ?? crash "RuntimePosts.standing_named: a unit"
		unit = units.get(at) ?? crash "RuntimePosts.standing_named: a unit"
		var $place = if unit.code {
			place_of(standing, at)
		} else {
			0
		}
		while $place < unit.segments.len() {
			segment = unit.segments.get($place) ?? crash "RuntimePosts.standing_named: a segment"
			numbers = names(segment)
			var $each = 0
			while $each < numbers.len() {
				number = numbers.get($each) ?? crash "RuntimePosts.standing_named: a number"
				$named = $named.set(
					number,
					True,
				) ?? crash "RuntimePosts.standing_named: a label's number"
				$each = $each + 1
			}
			$place = $place + 1
		}
		$at = $at + 1
	}
	$named
}

## The runtime's labels named, by their numbers, with those of `labels`.
with_named : List(Bool), Set(Str) -> List(Bool)
with_named = |named, labels| {
	var $named = named
	for label in labels {
		match label_numbers.get(label) {
			Ok(number) => {
				$named = $named.set(
					number,
					True,
				) ?? crash "RuntimePosts.with_named: a label's number"
			}
			Err(_) => {}
		}
	}
	$named
}

## Whether the runtime's label of the number is named.
is_named : List(Bool), U64 -> Bool
is_named = |named, number| named.get(number) ?? False

## The labels of `marks` (the units passed with the program) that `named`
## names.
marks_named : List(Bool), List({ label : Str, number : U64 }) -> Set(Str)
marks_named = |named, marks| {
	var $out = Set.empty()
	for { label, number } in marks {
		if is_named(named, number) {
			$out = $out.insert(label)
		}
	}
	$out
}

## A phase of Jumps over the own statements (the program's, the units
## passed with it, the tail's) and the runtime's units done once beside
## them, as `Jumps.thread_jumps` runs it over the whole: round by round, the
## own statements' threading (`Jumps.round_threaded`), one walk of what is
## reached over the own statements and the units together
## (`phase_reached`), then the own statements' taking out
## (`Jumps.round_dropped`), each code unit kept from its first segment the
## walk reached, and the opening labels of each unit of data before the
## first it reached dropped. The rounds stop when the whole's count of
## statements stays the same, as the whole's would; `Jumps.most_rounds`
## unsettled is a crash. `first` is the units' count of statements before
## the phase, `names` a segment's labels after the threading, by their
## numbers, and `rest` a segment's count with those after it, after its
## rounds. `passing` is what is passed with the program, and `roots` the
## walk from the runtime's own roots its rounds may start from.
phase : {
	own_statements : List(Assembly.Statement),
	hops : Dict(Str, Str),
	standing : Standing,
	first : U64,
	names : Segment -> List(U64),
	rest : Segment -> U64,
	passing : Passing,
	roots : Try(RootsWalk, [NotWalked]),
} -> {
	own_statements : List(Assembly.Statement),
	standing : Standing,
	named : Set(Str),
	named_numbers : List(Bool),
}
phase = |
	{
		own_statements,
		hops,
		standing,
		first,
		names,
		rest,
		passing,
		roots,
	},
| {
	marks = passing.marks
	gaps = passing.gaps
	var $own = own_statements
	var $standing = standing
	var $length = own_length(own_statements) + first
	for _ in 0..<Jumps.most_rounds {
		threaded = Jumps.round_threaded($own, hops)
		dropped_before = $standing.dropped
		reached = phase_reached({
			threaded,
			standing: $standing,
			names,
			marked: passing.marked,
			roots,
		})
		# A gap whose units are all dropped goes: its two pieces are
		# neighbours in the whole, whose Jumps judges the jump between them so.
		ungapped = threaded.drop_if(
			|statement|
				match statement {
					Distance(label) =>
						match gaps.get(label) {
							Ok(between) => gap_closed(between, reached.places)
							Err(_) => False
						}
					_ => False
				},
		)
		after = Jumps.round_dropped(ungapped, reached.own)
		# A code unit's count is 0 from the start on: only data units' move.
		var $dropped = dropped_before
		for at in data_units {
			unit = units.get(at) ?? crash "RuntimePosts.phase: a unit"
			was_dropped = dropped_before.get(at) ?? crash "RuntimePosts.phase: a unit"
			now_dropped = opening_dropped(unit, reached.numbers)
			if now_dropped > was_dropped {
				$dropped = $dropped.set(at, now_dropped) ?? crash "RuntimePosts.phase: a unit"
			}
		}
		$own = after
		$standing = {
			places: reached.places,
			dropped: $dropped,
			kept: kept_units(reached.places),
		}
		whole = own_length($own) + standing_length($standing, rest)
		if whole == $length {
			return phase_left({
				own_statements: $own,
				standing: $standing,
				names,
				marks,
			})
		}
		$length = whole
	}
	crash "RuntimePosts.phase: unsettled after Jumps.most_rounds rounds"
}

## Where a phase's walk stands: the own statements' labels reached and
## those waiting to be walked, the runtime's labels reached by their numbers
## and those waiting, the own labels walked, and where each unit is kept
## from (a code unit past its last segment while none of it is reached).
PhaseWalk : {
	own : Set(Str),
	own_labels_to_walk : List(Str),
	walked : Set(Str),
	numbers : List(Bool),
	numbers_to_walk : List(U64),
	places : List(U64),
}

## The walk with a label a reached statement names: an own label, a label of
## the runtime's, or both (a unit passed with the program).
walk_label : PhaseWalk, Str -> PhaseWalk
walk_label = |walk, label| {
	with_own = if walk.own.contains(label) {
		walk
	} else {
		{
			..walk,
			own: walk.own.insert(label),
			own_labels_to_walk: walk.own_labels_to_walk.append(label),
		}
	}
	match label_numbers.get(label) {
		Ok(number) => walk_number(with_own, number)
		Err(_) => with_own
	}
}

## The walk with a label of the runtime's reached, by its number.
walk_number : PhaseWalk, U64 -> PhaseWalk
walk_number = |walk, number|
	if is_named(walk.numbers, number) {
		walk
	} else {
		{
			..walk,
			numbers: walk.numbers.set(number, True) ?? crash "RuntimePosts.walk_number: a number",
			numbers_to_walk: walk.numbers_to_walk.append(number),
		}
	}

## The labels a round of a phase reaches, as `Jumps.reached_labels` finds
## them over the whole: the own statements' (`own`, with `tail_label` when
## the tail is reached past the runtime's last unit), the runtime's by their
## numbers, and where each code unit is kept from (`places`). Its roots, the
## allow-list, are the whole's:
##
## - the start, the own statements' first;
## - each label a distance names: the own statements' distances, and each
##   unit of data's names (a unit holding code and data is always passed
##   with the program, `seed`, so no unit done once holds a distance among
##   its code).
##
## A code unit is entered only at its labels (it follows a `jmp` or a
## `ret`), and runs from there to its end, so a label of it reached keeps it
## from that label's segment on, and that segment's names, and those of the
## segments after it, are reached. A unit is never kept from before where
## it stood (`standing`), since what came before is gone.
##
## The round starts from `roots`, the walk from the units of data's names
## found when js-x86 was built, when it holds for this standing (each
## unit it entered stands no later than its place in it), else from those
## names unwalked (`roots_unwalked`).
phase_reached : {
	threaded : List(Assembly.Statement),
	standing : Standing,
	names : Segment -> List(U64),
	marked : Dict(U64, Str),
	roots : Try(RootsWalk, [NotWalked]),
} -> {
	own : Set(Str),
	numbers : List(Bool),
	places : List(U64),
}
phase_reached = |{ threaded, standing, names, marked, roots }| {
	start = Jumps.walked_run(threaded, { at: 0, walked: Set.empty() })
	var $walk = match roots {
		# The roots' walk holds: each unit it entered stands no later than
		# its place in it.
		Ok(found) if found.entered.all(
			|at| {
				place = found.walk.places.get(at) ?? crash "RuntimePosts.phase_reached: a place"
				place_of(standing, at) <= place
			},
		) => {
			var $from_roots = { ..found.walk, walked: start.walked }
			for label in found.marked_reached {
				$from_roots = walk_label($from_roots, label)
			}
			$from_roots
		}
		_ => roots_unwalked(names, start.walked)
	}
	for label in start.names {
		$walk = walk_label($walk, label)
	}
	var $at = 0
	while $at < threaded.len() {
		match threaded.get($at) {
			Ok(Distance(label)) => {
				$walk = walk_label($walk, label)
			}
			_ => {}
		}
		$at = $at + 1
	}
	walk = walk_closed(
		$walk,
		{
			threaded,
			own_marks: Jumps.mark_places(threaded),
			marked,
			standing,
			names,
		},
	)
	tail_reached = tail_opening_numbers.any(|number| is_named(walk.numbers, number))
	{
		own: if (tail_reached) walk.own.insert(tail_label) else walk.own,
		numbers: walk.numbers,
		places: walk.places,
	}
}

## A round's walk before it walks anything: the runtime's own roots, each
## unit of data's names, reached and waiting, and `walked` the own labels
## walked.
roots_unwalked : (Segment -> List(U64)), Set(Str) -> PhaseWalk
roots_unwalked = |names, walked| {
	var $walk = {
		own: Set.empty(),
		own_labels_to_walk: [],
		walked,
		numbers: List.repeat(False, label_count),
		numbers_to_walk: [],
		places: places_unreached,
	}
	for at in data_units {
		unit = units.get(at) ?? crash "RuntimePosts.roots_unwalked: a unit"
		for segment in unit.segments {
			for number in names(segment) {
				$walk = walk_number($walk, number)
			}
		}
	}
	$walk
}

## What a round's walk reaches from the runtime's own roots (each unit of
## data's names) through the units done once alone, every code unit not
## passed with the program standing from its first segment
## (`Passing.start`): the walk then (`walk`, no own label in it), the code
## units it entered (`entered`), and the labels it reached of the units
## passed with the program (`marked_reached`), which a round walks over its
## own statements. Found for the seed (`seed_passing`) when js-x86 is built.
##
## A round's walk reaches the same whatever order it walks its roots and
## what they reach in: each label is walked once, a code unit is kept from
## the least place reached in it at or past where it stands, every name of
## its segments from there on is reached, and an own label's run stops only
## at a label walked already. So a round may start from this walk, walk its
## own roots, and reach what it would from nothing, when each unit entered
## here stands no later than its place here (`phase_reached`): every label
## reached here is then walked in the round as it was here. It holds in a
## first try's first round, whose standing is `Passing.start`, and in each
## round after a round it held in, whose places are no later than these;
## where it doesn't hold (the second Jumps may stand a unit later), the
## round walks from nothing.
RootsWalk : {
	walk : PhaseWalk,
	entered : List(U64),
	marked_reached : List(Str),
}

roots_walked : Passing, (Segment -> List(U64)) -> RootsWalk
roots_walked = |passing, names| {
	walk = walk_closed(
		roots_unwalked(names, Set.empty()),
		{
			threaded: [],
			own_marks: Dict.empty(),
			marked: passing.marked,
			standing: passing.start,
			names,
		},
	)
	entered = code_units.keep_if(
		|at| {
			unit = units.get(at) ?? crash "RuntimePosts.roots_walked: a unit"
			place = walk.places.get(at) ?? crash "RuntimePosts.roots_walked: a place"
			place < unit.segments.len()
		},
	)
	{
		walk: { ..walk, own: Set.empty() },
		entered,
		marked_reached: walk.own.to_list(),
	}
}

## The walk carried on until nothing waits: an own label walked over
## `threaded` from its mark (`own_marks`), a label of the runtime's in its
## unit done once (`unit_walked`), and a label of a unit passed with the
## program (`marked`) both.
walk_closed : PhaseWalk,
{
	threaded : List(Assembly.Statement),
	own_marks : Dict(Str, U64),
	marked : Dict(U64, Str),
	standing : Standing,
	names : Segment -> List(U64),
} -> PhaseWalk
walk_closed = |walk, { threaded, own_marks, marked, standing, names }| {
	var $walk = walk
	var $going = True
	while $going {
		match $walk.own_labels_to_walk.last() {
			Ok(label) => {
				$walk = { ..$walk, own_labels_to_walk: $walk.own_labels_to_walk.drop_last(1) }
				match own_marks.get(label) {
					Ok(place) if !$walk.walked.contains(label) => {
						run = Jumps.walked_run(threaded, { at: place, walked: $walk.walked })
						$walk = { ..$walk, walked: run.walked }
						for name in run.names {
							$walk = walk_label($walk, name)
						}
					}
					_ => {}
				}
			}
			Err(_) =>
				match $walk.numbers_to_walk.last() {
					Ok(number) => {
						$walk = { ..$walk, numbers_to_walk: $walk.numbers_to_walk.drop_last(1) }
						match marked.get(number) {
							Ok(label) => {
								$walk = walk_label($walk, label)
							}
							Err(_) => {}
						}
						$walk = unit_walked($walk, { number, standing, names })
					}
					Err(_) => {
						$going = False
					}
				}
		}
	}
	$walk
}

## The walk with the runtime's label of `number` reached in its unit done
## once: the unit kept from the label's segment, if that is before where it
## was kept from, and the names of each segment newly kept reached.
unit_walked : PhaseWalk,
{
	number : U64,
	standing : Standing,
	names : Segment -> List(U64),
} -> PhaseWalk
unit_walked = |walk, { number, standing, names }|
	match number_places.get(number) {
		Ok({ unit: at, place }) => {
			unit = units.get(at) ?? crash "RuntimePosts.unit_walked: a unit"
			was = walk.places.get(at) ?? crash "RuntimePosts.unit_walked: a place"
			if unit.code and place >= place_of(standing, at) and place < was {
				var $walk = {
					..walk,
					places: walk.places.set(at, place) ?? crash "RuntimePosts.unit_walked: a place",
				}
				for segment in unit.segments.sublist({ start: place, len: was - place }) {
					for name in names(segment) {
						$walk = walk_number($walk, name)
					}
				}
				$walk
			} else {
				walk
			}
		}
		Err(_) => crash "RuntimePosts.unit_walked: a label's number with no place"
	}

## Where each unit is kept from before a walk reaches any of it: a code unit
## past its last segment, a unit of data from its first.
places_unreached : List(U64)
places_unreached = units.map(|unit| if (unit.code) unit.segments.len() else 0)

## Each of the runtime's labels, by its number: its unit and its segment's
## place in it.
number_places : List({ unit : U64, place : U64 })
number_places = {
	var $places = List.repeat({ unit: 0, place: 0 }, label_count)
	for at in 0..<units.len() {
		unit = units.get(at) ?? crash "RuntimePosts.number_places: a unit"
		for place in 0..<unit.segments.len() {
			segment = unit.segments.get(place) ?? crash "RuntimePosts.number_places: a segment"
			if segment.number < label_count {
				$places = $places.set(
					segment.number,
					{ unit: at, place },
				) ?? crash "RuntimePosts.number_places: a label's number"
			}
		}
	}
	$places
}

## The labels of the runtime's last unit when it is data, by their numbers,
## any of which named leaves the tail after it reached.
tail_opening_numbers : List(U64)
tail_opening_numbers =
	match units.last() {
		Ok(unit) if !unit.code => unit.opening_numbers
		_ => []
	}

## The own statements' count, `tail_mark` left out: the whole has none.
own_length : List(Assembly.Statement) -> U64
own_length = |statements| statements.len() - statements.count_if(is_tail_mark)

## A label before the tail, named in a round of Jumps when the runtime's
## last unit leaves the tail reached (`phase`), so the tail's labels that
## nothing names are kept or dropped as the whole would.
tail_label : Str
tail_label = "runtime_posts_tail"

tail_mark : Assembly.Statement
tail_mark = Mark(tail_label)

is_tail_mark : Assembly.Statement -> Bool
is_tail_mark = |statement|
	match statement {
		Mark(label) | SlowMark({ label, done: _ }) => label == tail_label
		_ => False
	}

## A phase's end, with what the next passes see as named: of the own
## statements' labels, those the statements left name or a unit names
## (`named`; no other label of the whole's reaches the own statements'
## walks), and the runtime's labels named, by their numbers.
phase_left : {
	own_statements : List(Assembly.Statement),
	standing : Standing,
	names : Segment -> List(U64),
	marks : List({ label : Str, number : U64 }),
} -> {
	own_statements : List(Assembly.Statement),
	standing : Standing,
	named : Set(Str),
	named_numbers : List(Bool),
}
phase_left = |{ own_statements, standing, names, marks }| {
	units_named = standing_named(standing, names)
	own_named = Assembly.named_labels(own_statements)
	{
		own_statements,
		standing,
		named: with_labels(own_named, marks_named(units_named, marks)),
		named_numbers: with_named(units_named, own_named),
	}
}

## Each label the runtime marks, by its number.
label_numbers : Dict(Str, U64)
label_numbers = {
	var $all = Dict.empty()
	for piece in pieces {
		for label in marks_of(piece) {
			$all = $all.insert(label, $all.len())
		}
	}
	$all
}

## How many labels the runtime marks.
label_count : U64
label_count = label_numbers.len()

## The numbers of the labels that are the runtime's, among `labels`.
numbers_of : List(Str) -> List(U64)
numbers_of = |labels| {
	var $out = []
	for label in labels {
		match label_numbers.get(label) {
			Ok(number) => {
				$out = $out.append(number)
			}
			Err(_) => {}
		}
	}
	$out
}

## Each label the runtime marks, by the unit that marks it.
unit_of : Dict(Str, U64)
unit_of = {
	var $all = Dict.empty()
	for at in 0..<pieces.len() {
		piece = pieces.get(at) ?? crash "RuntimePosts.unit_of: a piece"
		for label in marks_of(piece) {
			$all = $all.insert(label, at)
		}
	}
	$all
}

## The own statements, cut back into the program's code, each unit passed
## with it (by its labels: Jumps keeps a kept unit's first named label, and
## no pass drops a label it keeps) and the tail.
Own : {
	code_statements : List(Assembly.Statement),
	passed : Dict(U64, List(Assembly.Statement)),
	tail_statements : List(Assembly.Statement),
}

own_cut : List(Assembly.Statement) -> Own
own_cut = |statements| {
	var $code = []
	var $passed = Dict.empty()
	var $tail = []
	var $at = Code
	for statement in statements {
		if is_seam(statement) {
			$at = Tail
		} else if is_gap(statement) {
			{}
		} else {
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) =>
					match ($at, unit_of.get(label)) {
						(Tail, _) => {}
						(_, Ok(unit)) => {
							$at = Passed(unit)
						}
						_ => {}
					}
				_ => {}
			}
			match $at {
				Code => {
					$code = $code.append(statement)
				}
				Passed(unit) => {
					$passed = $passed.insert(unit, ($passed.get(unit) ?? []).append(statement))
				}
				Tail => {
					$tail = $tail.append(statement)
				}
			}
		}
	}
	{
		code_statements: $code,
		passed: $passed,
		tail_statements: $tail,
	}
}

## The units passed with the program, in the runtime's order.
passed_list : Set(U64) -> List(U64)
passed_list = |passed| {
	var $out = []
	for at in 0..<units.len() {
		if passed.contains(at) {
			$out = $out.append(at)
		}
	}
	$out
}

## What a compile's checks found: the post-passes, or units to pass with
## the program instead (`Grow`), or a rule no unit's passing would meet.
posts_beside : {
	program_statements : List(Assembly.Statement),
	tail_statements : List(Assembly.Statement),
} -> Try(
	{
		statements : List(Assembly.Statement),
		tries : U64,
		passed : U64,
	},
	[Apart(Str)],
)
posts_beside = |{ program_statements, tail_statements }| {
	tail_ok = tail_statements.all(
		|statement|
			match statement {
				Mark(_) | SlowMark(_) | Data(_) | Distance(_) => True
				_ => False
			},
	)
	if !tail_ok {
		return Err(Apart("the tail holds code"))
	}
	var $passing = seed_passing
	for try in 0..<most_tries {
		match trial_posts({ program_statements, tail_statements, passing: $passing }) {
			Ok(done) => return Ok({
				statements: done,
				tries: try + 1,
				passed: $passing.passed.len(),
			})
			Err(Grow(more)) => {
				$passing = passing_of(with_units($passing.passed, more))
			}
			Err(Apart(why)) => return Err(Apart(why))
		}
	}
	counts = "${$passing.passed.len().to_str()} of ${units.len().to_str()}"
	Err(Apart("the units passed with the program grew for too long: ${counts}"))
}

## The units passed with the program from a compile's first try: those a
## program of the start, a function's stack check, the calls of a
## property's and a method's lookup (an object's read and a method's call
## lower to them) and a jump to the timers' loop has passed, found when
## js-x86 is built. Most programs pass these and few more, so most compiles
## take one try; a unit passed that would have fit costs only its passes.
seed : Set(U64)
seed = {
	start = Runtime.start_items(seed_main).concat([
		Mark(seed_main),
		JccTo({ condition: B, label: Runtime.stack_overflow }),
	])
	plain = start.append(JmpTo(Runtime.run_timers))
	objects = start.concat([
		CallTo(ObjectTable.get_property_hashed),
		CallTo(ObjectTable.get_method_hashed),
		JmpTo(Runtime.run_timers),
	])
	# A unit holding both code and data (the profiler's return, its path,
	# then `runtime_write`) is always passed with the program: Jumps keeps
	# its data wherever it drops its code, which a unit done once doesn't.
	# So is a shared path's every unit (`shared_paths`), and the units of
	# the string methods' dispatch and of `filter`, which a program calling
	# a method of a value whose kind isn't known (city) doesn't fit
	# beside.
	var $always = shared_paths
	for at in 0..<pieces.len() {
		piece = pieces.get(at) ?? crash "RuntimePosts.seed: a piece"
		mixed = holds_code(piece) and holds_data(piece)
		dispatch = leading_marks(piece).any(|label| always_passed.contains(label))
		if mixed or dispatch {
			$always = $always.insert(at)
		}
	}
	seed_over([plain, objects], $always)
}

## The labels whose units are always passed with the program, beside the
## shared paths' (`seed`).
always_passed : List(Str)
always_passed = [StringMethods.listed_dispatch, StringMethods.method_dispatch, Runtime.filter]

## The units of each shared path: two or more entries, each a unit ending
## with a jump to the label the unit after them starts with, and that unit
## (the allocator's kind entries and its shared path, the trims and
## theirs). The last entry a program keeps runs into
## the path, and which that is depends on the entries it uses, so all are
## passed with the program.
shared_paths : Set(U64)
shared_paths = {
	var $units = Set.empty()
	for at in 0..<pieces.len() {
		piece = pieces.get(at) ?? crash "RuntimePosts.shared_paths: a piece"
		starts = leading_marks(piece)
		var $entries = []
		var $back = at
		var $open = True
		while $open and $back > 0 {
			$back = $back - 1
			before = pieces.get($back) ?? crash "RuntimePosts.shared_paths: a piece"
			match last_jump(before) {
				Ok(label) if starts.contains(label) => {
					$entries = $entries.append($back)
				}
				_ => {
					$open = False
				}
			}
		}
		if $entries.len() >= 2 {
			$units = with_units($units.insert(at), $entries)
		}
	}
	$units
}

## The units passed with each program, each's growth from what the others
## left, until none grows them.
seed_over : List(List(Assembly.Statement)), Set(U64) -> Set(U64)
seed_over = |programs, first| {
	var $passed = first
	for _ in 0..<most_tries {
		before = $passed.len()
		for program in programs {
			$passed = seed_of(program, $passed)
		}
		if $passed.len() == before {
			return $passed
		}
	}
	$passed
}

## The units passed with `program`, from `passed`, or `passed` when its
## passes don't go beside the runtime's.
seed_of : List(Assembly.Statement), Set(U64) -> Set(U64)
seed_of = |program_statements, passed| {
	var $passed = passed
	for _ in 0..<most_tries {
		match trial_posts({
			program_statements,
			tail_statements: [],
			passing: passing_of($passed),
		}) {
			Ok(_) => return $passed
			Err(Grow(more)) => {
				$passed = with_units($passed, more)
			}
			Err(Apart(_)) => return passed
		}
	}
	passed
}

## The empty program's main, for `seed`.
seed_main : Str
seed_main = "runtime_posts_seed_main"

## How many times a compile may grow the units passed with the program.
most_tries : U64
most_tries = 6

## The units of both.
with_units : Set(U64), List(U64) -> Set(U64)
with_units = |one, more_units| {
	var $all = one
	for at in more_units {
		$all = $all.insert(at)
	}
	$all
}

## The runtime's count of statements before the passes.
pieces_length : U64
pieces_length = {
	var $sum = 0
	for piece in pieces {
		$sum = $sum + piece.len()
	}
	$sum
}

## What a trial reads of the units passed with the program, which depends
## on that set alone (`passing_of`): the units in the runtime's order, their
## statements as they follow the program's code (each with a gap before it
## that doesn't follow the one before, the first with one unless it is the
## runtime's first), the gaps, their count of statements, their labels
## (`marks`, and `marked` by number), and where every unit stands before the
## first Jumps (`start`). The seed's are found when js-x86 is built
## (`seed_passing`), so a compile's first try finds none of them.
Passing : {
	passed : Set(U64),
	passed_units : List(U64),
	statements : List(Assembly.Statement),
	gaps : Dict(Str, Gap),
	length : U64,
	marks : List({ label : Str, number : U64 }),
	marked : Dict(U64, Str),
	start : Standing,
	first_roots : Try(RootsWalk, [NotWalked]),
	second_roots : Try(RootsWalk, [NotWalked]),
}

passing_of : Set(U64) -> Passing
passing_of = |passed| {
	passed_units = passed_list(passed)
	var $statements = []
	var $length = 0
	# The unit after the last own piece in the whole's order.
	var $next = 0
	var $gaps = Dict.empty()
	var $marks = []
	var $marked = Dict.empty()
	for at in passed_units {
		piece = pieces.get(at) ?? crash "RuntimePosts.passing_of: a piece"
		$statements = if at == $next {
			$statements.concat(piece)
		} else {
			between = { from: $next, until: at }
			$gaps = $gaps.insert(gap_label_of(between), between)
			$statements.append(Distance(gap_label_of(between))).concat(piece)
		}
		$next = at + 1
		$length = $length + piece.len()
		for label in marks_of(piece) {
			number = label_numbers.get(label) ?? label_count
			$marks = $marks.append({ label, number })
			$marked = $marked.insert(number, label)
		}
	}
	start_places = List.map_with_index(
		units,
		|unit, at|
			if passed.contains(at) {
				unit.segments.len()
			} else {
				0
			},
	)
	{
		passed,
		passed_units,
		statements: $statements,
		gaps: $gaps,
		length: $length,
		marks: $marks,
		marked: $marked,
		start: {
			places: start_places,
			dropped: units.map(|_| 0),
			kept: kept_units(start_places),
		},
		first_roots: Err(NotWalked),
		second_roots: Err(NotWalked),
	}
}

## The seed's `Passing`, with its roots' walks, found when js-x86 is built.
seed_passing : Passing
seed_passing = {
	passing = passing_of(seed)
	{
		..passing,
		first_roots: Ok(roots_walked(passing, |segment| segment.first_names)),
		second_roots: Ok(roots_walked(passing, |segment| segment.second_names)),
	}
}

## The post-passes with every unit but those `passing` passes with the
## program done already; or the units whose passes done once don't fit
## beside this program (`Grow`), or `Apart` naming the rule above it doesn't
## meet.
trial_posts : {
	program_statements : List(Assembly.Statement),
	tail_statements : List(Assembly.Statement),
	passing : Passing,
} -> Try(List(Assembly.Statement), [Apart(Str), Grow(List(U64))])
trial_posts = |{ program_statements, tail_statements, passing }| {
	passed = passing.passed
	passed_units = passing.passed_units
	with_passed = program_statements.concat(passing.statements)
	own = with_passed.append(seam).append(tail_mark).concat(tail_statements)

	# The first Jumps.
	first = phase({
		own_statements: own,
		hops: first_hops,
		standing: passing.start,
		first: pieces_length - passing.length,
		names: |segment| segment.first_names,
		rest: |segment| segment.first_rest,
		passing,
		roots: passing.first_roots,
	})
	first_cut = own_cut(first.own_statements)
	# Every unit the first Jumps finds that doesn't fit, found at once, so
	# that a compile tries again as few times as it can.
	apart = units_to_grow(
		ends_apart(
			first_cut,
			{
				standing: first.standing,
				passed,
				passed_units,
				last: |unit| unit.first_last,
				length: |segment| segment.first_length,
			},
		),
	)?

	# Whose address is taken: no pass but Jumps' dropping changes that.
	var $addressed = with_labels(addressed_of(first.own_statements), data_addressed)
	for at in first.standing.kept {
		unit = units.get(at) ?? crash "RuntimePosts.trial_posts: a unit"
		for segment in segments_from(unit, place_of(first.standing, at)) {
			for label in segment.addressed_labels {
				$addressed = $addressed.insert(label)
			}
		}
	}
	addressed = $addressed
	# A kept code unit done once that doesn't hold both rules below is passed
	# with the program.
	var $grow = []
	for at in first.standing.kept {
		unit = units.get(at) ?? crash "RuntimePosts.trial_posts: a unit"
		kept_segments = segments_from(unit, place_of(first.standing, at))
		# Its labels are named as the runtime alone took them: the one it is
		# kept from (named, so the runtime alone must have taken it so), and
		# each past it but those it starts with, which stand beside the first.
		named_held = kept_segments.all(
			|segment| segment.leading or segment.named == is_named(
				first.named_numbers,
				segment.number,
			),
		)
		# Its labels' addresses are taken as they were.
		addressed_held = kept_segments.all(
			|segment| segment.reached.all(
				|
					{ label, addressed: was },
				| addressed.contains(label) == was,
			),
		)
		if !(named_held and addressed_held) {
			$grow = $grow.append(at)
		}
	}
	# What the runtime alone found read at a label whose address it took
	# was never walked for: that label's unit is passed with the program.
	for label in jumped_of(first.own_statements) {
		if alone_addressed.contains(label) and !addressed.contains(label) {
			match unit_of.get(label) {
				Ok(at) if !passed.contains(at) => {
					$grow = $grow.append(at)
				}
				_ => {}
			}
		}
	}
	all_grown = apart.concat($grow)
	if !all_grown.is_empty() {
		return Err(Grow(all_grown))
	}

	# Forwarding and Moves.
	own_forwarded = Forwarding.forward_loads_named(first.own_statements, first.named)
	own_moved = Moves.trim_moves_beside(
		own_forwarded,
		{ named: first.named, beside: { addressed, reads: trimmed.reads } },
	)
	reads_held(own_moved.reads, { standing: first.standing, passed, addressed })?
	hops_held(Jumps.hops_of(own_moved.trimmed), { standing: first.standing, passed })?

	# The second Jumps.
	second = phase({
		own_statements: own_moved.trimmed,
		hops: second_hops,
		standing: first.standing,
		first: standing_length(first.standing, |segment| segment.trimmed_rest),
		names: |segment| segment.second_names,
		rest: |segment| segment.trimmed_rest,
		passing,
		roots: passing.second_roots,
	})
	second_cut = own_cut(second.own_statements)
	ends_apart(
		second_cut,
		{
			standing: second.standing,
			passed,
			passed_units,
			last: |unit| unit.second_last,
			length: |segment| segment.trimmed_length,
		},
	)?

	# The program's code, the units as they stand or as they were passed
	# with it, then the tail.
	var $out = LoopRotation.loops_rotated(second_cut.code_statements)
	for at in units_standing(passed_units, second.standing) {
		unit = units.get(at) ?? crash "RuntimePosts.trial_posts: a unit"
		if passed.contains(at) {
			$out = $out.concat(second_cut.passed.get(at) ?? [])
		} else if unit.code {
			for segment in segments_from(unit, place_of(second.standing, at)) {
				$out = $out.concat(segment.done)
			}
		} else {
			# A unit of data keeps its data; the opening labels Jumps took out
			# (each the mark that starts a segment past the first) go.
			dropped = dropped_of(second.standing, at)
			for place in 0..<unit.segments.len() {
				segment = unit.segments.get(place) ?? crash "RuntimePosts: a data segment"
				$out = $out.concat(
					if place >= 1 and place <= dropped {
						segment.done.drop_first(1)
					} else {
						segment.done
					},
				)
			}
		}
	}
	Ok($out.concat(second_cut.tail_statements.drop_if(is_tail_mark)))
}

## Whether what the own statements' walks found read at the labels of the
## units passed with them is what the runtime alone found, wherever a unit
## done once jumps to one of them.
reads_held : List(Dict(Str, U32)),
{
	standing : Standing,
	passed : Set(U64),
	addressed : Set(Str),
} -> Try({}, [Apart(Str), Grow(List(U64))])
reads_held = |reads, { standing, passed, addressed }| {
	var $grow = []
	for at in standing.kept {
		unit = units.get(at) ?? crash "RuntimePosts.reads_held: a unit"
		for segment in segments_from(unit, place_of(standing, at)) {
			for { label, addressed: _ } in segment.reached {
				passed_to = match unit_of.get(label) {
					Ok(target) => passed.contains(target)
					Err(_) => False
				}
				if passed_to and !addressed.contains(label) {
					same = List.map2(
						reads,
						trimmed.reads,
						|own, alone| own.get(label) == alone.get(label),
					).all(|held| held)
					if !same and !$grow.contains(at) {
						$grow = $grow.append(at)
					}
				}
			}
		}
	}
	if $grow.is_empty() {
		Ok({})
	} else {
		Err(Grow($grow))
	}
}

## The units a check found that don't fit, or none; a rule no unit's
## passing would meet stays `Apart`.
units_to_grow : Try({}, [Apart(Str), Grow(List(U64))]) -> Try(
	List(U64),
	[Apart(Str), Grow(List(U64))],
)
units_to_grow = |checked|
	match checked {
		Ok({}) => Ok([])
		Err(Grow(more)) => Ok(more)
		Err(Apart(why)) => Err(Apart(why))
	}

## Whether the labels of the units passed with the program hop after Moves
## as they did in the runtime alone, wherever a unit done once jumps to one.
hops_held : Dict(Str, Str),
{
	standing : Standing,
	passed : Set(U64),
} -> Try({}, [Apart(Str), Grow(List(U64))])
hops_held = |hops, { standing, passed }| {
	var $grow = []
	for at in standing.kept {
		unit = units.get(at) ?? crash "RuntimePosts.hops_held: a unit"
		for segment in segments_from(unit, place_of(standing, at)) {
			for { label, addressed: _ } in segment.reached {
				passed_to = match unit_of.get(label) {
					Ok(target) => passed.contains(target)
					Err(_) => False
				}
				hop_moved = hops.get(label) != second_hops.get(label)
				if passed_to and hop_moved and !$grow.contains(at) {
					$grow = $grow.append(at)
				}
			}
		}
	}
	if $grow.is_empty() {
		Ok({})
	} else {
		Err(Grow($grow))
	}
}

## The labels a kept code unit starts with as it stands: its first kept
## segment's, and those of the segments right after that hold only their
## label.
starting_labels : Unit, { from : U64, length : Segment -> U64 } -> List(Str)
starting_labels = |unit, { from, length }| {
	var $labels = []
	for segment in segments_from(unit, from) {
		$labels = $labels.append(segment.label)
		if length(segment) > 1 {
			return $labels
		}
	}
	$labels
}

## One piece of the whole in its order, for `ends_apart`: the program's
## code, a unit passed with it, or a unit done once.
Piece : [Code, Passed(U64), Done(U64)]

## Whether no `jmp` ending one piece of the whole is to a label the next
## kept piece starts with, which Jumps would drop: between two units done
## once, or one done once and one passed with the program (both are passed
## with it then, `Grow`); and between two pieces passed with the program
## with a kept unit done once between them, which the program's own Jumps
## wouldn't see (that unit is passed too). The program's code must end with
## a `ret` or a `jmp`.
ends_apart : Own,
{
	standing : Standing,
	passed : Set(U64),
	passed_units : List(U64),
	last : Unit -> Try(Str, [NoJump]),
	length : Segment -> U64,
} -> Try({}, [Apart(Str), Grow(List(U64))])
ends_apart = |cut, { standing, passed, passed_units, last, length }| {
	match cut.code_statements.last() {
		Ok(JmpTo(_)) | Ok(Instruction(Ret)) => {}
		_ => return Err(Apart("the program's code doesn't end with a ret or a jmp"))
	}
	# The kept pieces in the whole's order, each with the label of the
	# `jmp` it ends with and the labels it starts with.
	var $kept = [
		{
			piece: Code,
			ending: last_jump(cut.code_statements),
			starting: [],
		},
	]
	for at in units_standing(passed_units, standing) {
		unit = units.get(at) ?? crash "RuntimePosts.ends_apart: a unit"
		if passed.contains(at) {
			statements = cut.passed.get(at) ?? []
			if !statements.is_empty() {
				$kept = $kept.append({
					piece: Passed(at),
					ending: last_jump(statements),
					starting: leading_marks(statements),
				})
			}
		} else if unit.code {
			from = place_of(standing, at)
			if from < unit.segments.len() {
				$kept = $kept.append({
					piece: Done(at),
					ending: last(unit),
					starting: starting_labels(unit, { from, length }),
				})
			}
		} else {
			$kept = $kept.append({
				piece: Done(at),
				ending: Err(NoJump),
				starting: [],
			})
		}
	}
	var $grow = []
	for place in 1..<$kept.len() {
		before = $kept.get(place - 1) ?? crash "RuntimePosts.ends_apart: a piece"
		after = $kept.get(place) ?? crash "RuntimePosts.ends_apart: a piece"
		joined = match before.ending {
			Ok(label) => after.starting.contains(label)
			Err(_) => False
		}
		if joined {
			match before.piece {
				Done(at) => {
					$grow = $grow.append(at)
				}
				_ => {}
			}
			match after.piece {
				Done(at) => {
					$grow = $grow.append(at)
				}
				_ => {}
			}
		}
	}
	# Two own pieces with units done once between them: the program's own
	# Jumps sees them side by side.
	var $own_before = Err(NoPiece)
	var $between = []
	for kept in $kept {
		match kept.piece {
			Done(at) => {
				$between = $between.append(at)
			}
			_ => {
				match $own_before {
					Ok(earlier_piece) =>
						match earlier_piece.ending {
							Ok(label) if kept.starting.contains(label) and !$between.is_empty() => {
								$grow = $grow.concat($between)
							}
							_ => {}
						}
					Err(_) => {}
				}
				$own_before = Ok(kept)
				$between = []
			}
		}
	}
	if $grow.is_empty() {
		Ok({})
	} else {
		Err(Grow($grow))
	}
}

## A jump of a unit passed with the program to the next unit passed with
## it stays when a unit done once and kept stands between them in the
## whole (`gap`): the allocator's text entry keeps its
## `jmp runtime_allocate_kind`, not running into
## `runtime_find_element_kind`, which the program also calls.
expect {
	main = "runtime_posts_gap_main"
	program_statements = Runtime.start_items(main).concat([
		Mark(main),
		CallTo("runtime_allocate_texts"),
		CallTo("runtime_find_element_kind"),
		JmpTo(Runtime.run_timers),
	])
	done = RuntimePosts.posts({ program_statements, tail_statements: [] })
	entry = done.statements.find_first_index(
		|statement|
			match statement {
				Mark(label) => label == "runtime_allocate_texts"
				_ => False
			},
	)
	jumps_on = match entry {
		Ok(at) =>
			match done.statements.get(at + 2) {
				Ok(JmpTo(label)) => label == "runtime_allocate_kind"
				_ => False
			}
		Err(_) => False
	}
	done.way.starts_with("beside") and jumps_on
}

## The beside path makes what the whole path makes, byte for byte,
## on a program whose own code each pass changes: Forwarding turns a load
## of what was just stored into a move, Moves folds a load through rax into
## r9 and drops a move written again before it is read, and Jumps threads a
## test's slow way, a jump to the runtime, and drops the fast way's jump
## over it. The program calls a runtime routine and ends by jumping into
## the runtime, so units are kept and dropped beside it.
expect {
	main = "runtime_posts_same_main"
	slot = |displacement| Based({ base: Rbp, index: NoIndex, displacement })
	program_statements = Runtime.start_items(main).concat([
		Mark(main),
		CallTo("runtime_allocate_texts"),
		Instruction(MovMemReg({ to: slot(-8), from: Rax })),
		Instruction(MovRegMem({ to: Rdi, from: slot(-8) })),
		Instruction(MovRegMem({ to: Rax, from: slot(-16) })),
		Instruction(MovRegReg({ to: R9, from: Rax })),
		Instruction(MovRegMem({ to: Rax, from: slot(-24) })),
		Instruction(MovMemReg({ to: slot(-32), from: Rax })),
		Instruction(MovMemReg({ to: slot(-40), from: R9 })),
		Instruction(MovMemReg({ to: slot(-48), from: Rdi })),
		Instruction(MovRegImm({ to: R10, value: 1 })),
		Instruction(MovRegImm({ to: R10, value: 2 })),
		Instruction(MovMemReg({ to: slot(-56), from: R10 })),
		JccTo({ condition: Ae, label: "runtime_posts_same_slow" }),
		Instruction(MovRegImm({ to: Rax, value: 1 })),
		JmpTo("runtime_posts_same_done"),
		Mark("runtime_posts_same_slow"),
		JmpTo(Runtime.run_timers),
		Mark("runtime_posts_same_done"),
		JmpTo(Runtime.run_timers),
	])
	tail_statements = [Mark("runtime_posts_same_text"), Data([104, 105])]
	{ done, same } = posted_both_ways(program_statements, tail_statements)
	# The program's own code: from its main label to its first `jmp`, the
	# one into the runtime its end leaves.
	start = done.statements.find_first_index(
		|statement|
			match statement {
				Mark(label) => label == main
				_ => False
			},
	)
	from_main = done.statements.drop_first(start ?? done.statements.len())
	ending = from_main.find_first_index(
		|statement|
			match statement {
				JmpTo(_) => True
				_ => False
			},
	)
	own = from_main.take_first(ending ?? 0)
	loads_forwarded = !own.any(
		|statement|
			match statement {
				Instruction(MovRegMem({ to: Rdi, from: _ })) => True
				_ => False
			},
	)
	moves_folded = !own.any(
		|statement|
			match statement {
				Instruction(MovRegReg({ to: R9, from: Rax })) => True
				_ => False
			},
	)
	move_dropped = !own.any(
		|statement|
			match statement {
				Instruction(MovRegImm({ to: R10, value: 1 })) => True
				_ => False
			},
	)
	test_threaded = own.any(
		|statement|
			match statement {
				JccTo({ condition: Ae, label }) => label == Runtime.run_timers
				_ => False
			},
	)
	found = start.is_ok() and ending.is_ok()
	passes_ran = loads_forwarded and moves_folded and move_dropped and test_threaded
	done.way.starts_with("beside") and same and found and passes_ran
}

## The beside path is the whole path's too when units go through the passes
## with the program: the allocator's text entry and
## `runtime_find_element_kind`, which the program calls, stand apart in the
## whole with a unit done once between them (`gap`), so `posts_beside`
## passes units with the program.
expect {
	main = "runtime_posts_retry_main"
	program_statements = Runtime.start_items(main).concat([
		Mark(main),
		CallTo("runtime_allocate_texts"),
		CallTo("runtime_find_element_kind"),
		JmpTo(Runtime.run_timers),
	])
	{ done, same } = posted_both_ways(program_statements, [])
	retried = done.way.starts_with("beside") and !done.way.starts_with("beside (1 tries")
	same and retried and !done.way.contains(" 0 units passed")
}

## A program posted both ways: `posts`' answer, and whether it assembles to
## the bytes `posts_of_program` makes of the whole.
posted_both_ways : List(Assembly.Statement),
List(Assembly.Statement) -> {
	done : { statements : List(Assembly.Statement), way : Str },
	same : Bool,
}
posted_both_ways = |program_statements, tail_statements| {
	done = RuntimePosts.posts({ program_statements, tail_statements })
	rest_statements = RuntimeCode.items.concat(tail_statements)
	whole = RuntimePosts.posts_of_program({ program_statements, rest_statements })
	{ done, same: Assembly.assemble(done.statements) == Assembly.assemble(whole) }
}

## A program with a loop is rotated beside the runtime as over the whole.
expect {
	main = "runtime_posts_loop_main"
	frame = Assembly.Statement.Instruction(MovRegImm({ to: R9, value: 0 }))
	program_statements = Runtime.start_items(main).concat([
		Mark(main),
		frame,
		Mark("loop_head"),
		Instruction(
			AluMem({
				operation: Cmp,
				to: R9,
				from: Based({
					base: Rbp,
					index: NoIndex,
					displacement: -16,
				}),
			}),
		),
		JccTo({ condition: Ge, label: "loop_exit" }),
		Instruction(
			AluImm({
				operation: Add,
				to: R9,
				value: 1,
			}),
		),
		JmpTo("loop_head"),
		Mark("loop_exit"),
		Instruction(
			MovMemReg({
				to: Based({
					base: Rbp,
					index: NoIndex,
					displacement: -24,
				}),
				from: R9,
			}),
		),
		JmpTo(Runtime.run_timers),
	])
	{ done, same } = posted_both_ways(program_statements, [])
	rotated = done.statements.any(
		|statement|
			match statement {
				Mark(label) => label == "loop_rotation_body_loop_head"
				_ => False
			},
	)
	same and rotated and done.way.starts_with("beside")
}

## A round's walk started from the seed's roots' walk reaches what it
## reaches from nothing (`RootsWalk`), in both phases' names, for a first
## try of a program that calls into the runtime.
expect {
	main = "runtime_posts_roots_main"
	program_statements = Runtime.start_items(main).concat([
		Mark(main),
		CallTo("runtime_allocate_texts"),
		JmpTo(Runtime.run_timers),
	])
	with_passed = program_statements.concat(seed_passing.statements)
	threaded = with_passed.append(seam).append(tail_mark)
	reached_from = |names, roots|
		phase_reached({
			threaded,
			standing: seed_passing.start,
			names,
			marked: seed_passing.marked,
			roots,
		})
	first_names = |segment| segment.first_names
	second_names = |segment| segment.second_names
	same_both_ways = |names, roots| {
		from_nothing = reached_from(names, Err(NotWalked))
		reached_from(names, roots) == from_nothing
	}
	first_same = same_both_ways(first_names, seed_passing.first_roots)
	second_same = same_both_ways(second_names, seed_passing.second_roots)
	first_same and second_same
}
