## This module holds the types of the compiler's optimization remarks, and
## only the types and their text form: no pass makes a remark yet. A remark
## is one record of what one pass did, or didn't, at one place of the
## program, as data; a readable report, and the golden files the gate holds,
## are made from the records, one line a remark (`line_of`, and `remark_of`
## to read one back).
##
## **WHAT A REMARK SAYS.** Its place (`Place`: the function, the bytecode
## instruction, the JavaScript line where the instruction has one), what the
## pass would change there and how it came out (`Act`), how many static
## instructions the change takes out or would have (`saved`), the budget a
## refusal by budget weighed (`budget`), and the counter's dynamic count for
## the place (`count`), joined after the run.
##
## **WHY EACH CHOICE.**
##
## - **An outcome is `Applied`, `Declined(reason)` or `Missed(reason)`.**
##   `Missed` is a fact lacking: the pass couldn't prove the change safe.
##   `Declined` is a change proved safe and refused by policy, budget or
##   cost. The two are apart because they ask for different work: a miss
##   asks for a stronger analysis, a decline for a different policy.
## - **The reasons are per pass, and a pass's change and its outcome travel
##   together** (`Act`: one tag a pass, each with its own subject and an
##   `Outcome(declined, missed)` of its own reasons), so a bounds check can't
##   carry an inlining reason: the type says which reasons a pass has.
##   `Pass` is the act's tag without its payload, for filtering a report.
## - **Reasons are tags with no payload, never text.** A reason's spelling in
##   the text is one `match` (`bounds_missed_word` and its kin), exhaustive,
##   so a new tag can't go without a word; each union's `all_` list is what a
##   word is read back by, and an expect holds every listed tag to a round
##   trip and every word to being one tag's. Numbers a reason weighs (a
##   budget's used and most) are the remark's `budget`, apart from the tag,
##   so a reason never carries a number that would make two lines of one
##   reason differ in their reason's word.
## - **A place's label is the counter's**, `code_<f>_<n>` for a bytecode
##   instruction and `code_<f>` for a whole function (Registers and
##   FrameValues decide per function and per frame place, not per
##   instruction), which is how `x86/cost.shale counted=1` names its counts,
##   so the join after the run is a lookup by label. The label is made from
##   the place (`label`), never stored beside it, so the two can't disagree.
##   Its rule is the same as `LoweringBasics.place_label`'s and
##   `code_label`'s; an expect holds the spelling.
## - **The JavaScript line comes from the instruction**, where the bytecode
##   gives one: `GetIndex(Ast.Where)` and `SetIndex(Ast.Where)` carry their
##   line and column, which the bounds checks need; an instruction with no
##   `Where`, and a function's whole, are `Unknown`, written `-`.
## - **The text is eight fields, always all of them, one space apart, in a
##   fixed order**: the pass, the label, the line, the subject, the outcome,
##   `saved=`, `budget=` and `count=`. A field with nothing to say is `-`,
##   so every line has the same shape, the columns line up for a diff, and a
##   reader needs no optional parts. Words are lowercase with `-`; a
##   subject's number follows a `:` (`inline-call:5`, `promote:472`), and so
##   does an outcome's reason (`missed:no-proof`).
## - **The count is `Uncounted` until the join**, written `count=-`, so a
##   golden can hold the remarks alone (with every count `-`) or the joined
##   remarks; the counter's runs are deterministic, so either diffs well.
##
## **THE BOUNDS CHECKS, complete.** An item read or write in line
## (IndexLowering's `item_address_items`) has three tests the proofs can take
## out, each a `BoundsCheck`: the receiver's tag (`ArrayTag`, gone when its
## kind is `Array`), the index a whole number (`Whole`: the number test and
## the round trip through an integer, gone when the index is an `Integer` or
## its slot is proved to hold no fraction), and the index below the length
## (`InRange`, gone when `(array, index)` is proved in range: by an earlier
## read of an array of numbers in the straight run, or by a fused
## `i < a.length` with `i` an `Integer` of no negative value). Each reason of
## `BoundsMissed` is one way IndexLowering's rule fails, named after the
## rule's own words. None is declined today: IndexLowering skips every test
## it has a proof for, so `BoundsDeclined` is empty.
##
## **THE OTHER PASSES, sketched** from their headers, so the types fit them
## later: Inlining's budget and its "when in doubt" rules, LoopInvariants'
## plan, FrameValues' two trims, Registers' renaming and Lowering's widening
## of a loop's head. Their reasons will move as each pass is threaded.
##
## **OPEN QUESTIONS, for review.**
##
## 1. `Applied` carries nothing. For the bounds checks the report would read
##    better saying which proof held (the kind, an earlier read, the length
##    test, a loop's counter); that's `Applied(how)`, a third parameter of
##    `Outcome`. Worth it now, or when the report wants it?
## 2. Several misses can't be told apart by IndexLowering today: `Checked`
##    forgets a proof without saying why, so `ForgottenAtMeeting`,
##    `ForgottenAtInstruction`, `SlotWritten` and `NoProof` need the walk to
##    keep why a proof went. Keep the fine tags (and teach `Checked`), or
##    start with `NoProof` alone?
## 3. Which is the ProgramHasTry rule, a miss or a decline? It's written
##    as a miss (a throw's landing can't be proved safe), and Inlining's
##    leaf rule as a decline (a call could be inlined safely; the budget
##    refuses cascades). The line between "can't prove" and "won't" is
##    the reviewer's to hold.
## 4. A remark in an inlined body names the inlined program's bytecode
##    index, which the counter's label also uses (the label is made after
##    inlining), but the JavaScript line is the callee's. Should a place say
##    it was inlined, and from which callee?
## 5. Order: a golden's lines are in the order the passes make them, which
##    is deterministic. Sort them by label instead, so a pass reordered
##    leaves the golden alone?
## 6. `saved` is static instructions at the place; the dynamic saving is
##    `saved` times the count. Should the remark hold bytes too, or
##    llvm-mca's cycles, or leave those to the report?
## 7. Should `Remarks` call `LoweringBasics.place_label` (one home for the
##    rule) once it is threaded, at the cost of importing the lowering?
Remarks :: [].{
	Remark : {
		place : Remarks.Place,
		act : Remarks.Act,
		saved : U64,
		budget : Remarks.Budget,
		count : Remarks.Count,
	}

	## Where a remark is: the function's index in the program's codes, the
	## bytecode instruction (or the function as a whole), and the JavaScript
	## line and column the instruction came from, where it has one.
	Place : {
		function : U64,
		at : [Instruction(U64), Function],
		source : Remarks.Source,
	}

	Source : [At({ line : U64, column : U64 }), Unknown]

	## The budget a refusal weighed: what the change would use, and the most
	## the rule allows. `NoBudget` for every other remark.
	Budget : [Budget({ used : U64, most : U64 }), NoBudget]

	## The counter's dynamic count for the place, joined after the run.
	Count : [Counted(U64), Uncounted]

	Outcome(declined, missed) : [Applied, Declined(declined), Missed(missed)]

	Pass : [Bounds, Inlining, Invariants, FrameValues, Registers, Widening]

	## What a pass would change at the place, and how it came out.
	Act : [
		## An item read's or write's test, taken out or kept.
		Bounds({ check : Remarks.BoundsCheck, outcome : Remarks.Outcome(Remarks.BoundsDeclined, Remarks.BoundsMissed) }),
		## A direct call of the function `callee`, put in line or not.
		Inlining({ callee : U64, outcome : Remarks.Outcome(Remarks.InliningDeclined, Remarks.InliningMissed) }),
		## A loop's array or field fact, kept out of its trips or not.
		Invariants({ kept : Remarks.Kept, outcome : Remarks.Outcome(Remarks.InvariantsDeclined, Remarks.InvariantsMissed) }),
		## A frame place's load made a move, or its store dropped.
		FrameValues({ trim : Remarks.Trim, outcome : Remarks.Outcome(Remarks.FrameDeclined, Remarks.FrameMissed) }),
		## The frame place at `rbp - offset` kept in a register.
		Registers({ offset : U64, outcome : Remarks.Outcome(Remarks.RegistersDeclined, Remarks.RegistersMissed) }),
		## A slot's kind kept at a loop's head, not widened.
		Widening({ slot : U64, outcome : Remarks.Outcome(Remarks.WideningDeclined, Remarks.WideningMissed) }),
	]

	## IndexLowering's three tests (`item_address_items`).
	BoundsCheck : [ArrayTag, Whole, InRange]

	## IndexLowering takes out every test it has a proof for.
	BoundsDeclined : []

	BoundsMissed : [
		## `ArrayTag`: the receiver is a `Value`, not a known array.
		ReceiverNotArray,
		## `Whole`: the index is a `Value`, so its number test stays.
		IndexNotNumber,
		## The kinds take no fast way (`Untested`): the runtime's routine.
		KindsUntested,
		## The receiver's stack place came from no slot (`Origin` not `Local`).
		ReceiverNotFromSlot,
		## The index's stack place came from no slot.
		IndexNotFromSlot,
		## No read, store or test in the run proved it.
		NoProof,
		## An earlier read proved nothing: its array isn't one of numbers.
		ReadNotOfNumbers,
		## A proof was forgotten at a place two ways reach.
		ForgottenAtMeeting,
		## `InRange`: proofs of range don't pass a loop's head.
		ForgottenAtLoopHead,
		## A proof was forgotten at an instruction that may run code.
		ForgottenAtInstruction,
		## The array's or the index's slot was written since.
		SlotWritten,
		## `Whole`: a way back to the loop's head didn't keep the slot whole.
		DoubtedAtLoopBack,
		## `i < a.length` with `i` an `Integer` that may be negative.
		TestIndexMayBeNegative,
		## `i < a.length` with `i` not an `Integer`.
		TestIndexNotInteger,
		## `i <= a.length`: not strict.
		TestNotStrict,
		## `i > a.length`, or `a.length < i`: the test says nothing of range.
		TestWrongWay,
		## The test isn't fused with its `JumpIfFalse`.
		TestNotFused,
	]

	InliningDeclined : [
		## The callee calls, loops or recurses (`leaf_effect`).
		CalleeNotLeaf,
		## Past `most_leaf_instructions`.
		CalleeTooBig,
		## The call isn't inside a loop of the caller.
		CallNotInLoop,
		## Past the caller's share of growth (`most_growth_percent`, `least_growth_instructions`).
		OverGrowthShare,
		## Past `most_growth_instructions`.
		OverGrowthCap,
	]

	InliningMissed : [
		ProgramHasTry,
		CalleeCaptures,
		CalleeMakesCell,
		ArgumentsPacked,
		ParameterCountDiffers,
		ReturnLeavesMore,
		ArgumentsNotStraight,
		JumpIntoArguments,
	]

	## A planned loop's fact: an array's three, or a field's address.
	Kept : [KeptArray({ slot : U64 }), KeptField({ slot : U64, entry : U64 })]

	InvariantsDeclined : [
		## A planned loop around it keeps it already.
		KeptByOuterLoop,
	]

	InvariantsMissed : [
		LoopWritesSlot,
		InstructionMayChangeFacts,
		JumpEntersMidLoop,
		JumpLeavesBackwards,
		VersionedGenericCopy,
		HeadReachedFromBefore,
		KindNotArrayOrObject,
	]

	## FrameValues' two trims of the frame place at `rbp - offset`.
	Trim : [ForwardLoad({ offset : U64 }), DropStore({ offset : U64 })]

	FrameDeclined : []

	FrameMissed : [
		ProgramHasTry,
		FrameAddressTaken,
		PlaceNotTracked,
		LabelReachedFromOutside,
	]

	RegistersDeclined : [
		## Not among the four busiest places.
		NotBusyEnough,
		## The function has no loop and calls a function of the program.
		NoLoopAndCalls,
	]

	RegistersMissed : [
		ProgramHasTry,
		PlaceNotPlainMove,
		RbpNamedOtherwise,
	]

	WideningDeclined : [
		## Past `most_widenings`: the program is refused.
		WideningsExhausted,
		## Past `most_threshold_walks`: widened straight to ±2^53.
		ThresholdWalksExhausted,
	]

	WideningMissed : [
		ProgramHasTry,
		MetOtherKind,
		RangeGrewPastThresholds,
		ComparedWithDouble,
		CapturedInCell,
	]

	## The pass a remark is of.
	pass : Remarks.Remark -> Remarks.Pass
	pass = |remark|
		match remark.act {
			Bounds(_) => Bounds
			Inlining(_) => Inlining
			Invariants(_) => Invariants
			FrameValues(_) => FrameValues
			Registers(_) => Registers
			Widening(_) => Widening
		}

	## The counter's label for a place (`x86/cost.shale counted=1`).
	label : Remarks.Place -> Str
	label = |place|
		match place.at {
			Instruction(at) => "code_${place.function.to_str()}_${at.to_str()}"
			Function => "code_${place.function.to_str()}"
		}

	## A remark as one line of text, with no newline (the header's rule).
	line_of : Remarks.Remark -> Str
	line_of = |remark| {
		(subject, outcome) = act_words(remark.act)
		source = match remark.place.source {
			At({ line, column }) => "${line.to_str()}:${column.to_str()}"
			Unknown => "-"
		}
		budget = match remark.budget {
			Budget({ used, most }) => "${used.to_str()}/${most.to_str()}"
			NoBudget => "-"
		}
		count = match remark.count {
			Counted(n) => n.to_str()
			Uncounted => "-"
		}
		Str.join_with(
			[
				pass_word(Remarks.pass(remark)),
				Remarks.label(remark.place),
				source,
				subject,
				outcome,
				"saved=${remark.saved.to_str()}",
				"budget=${budget}",
				"count=${count}",
			],
			" ",
		)
	}

	## The remark a line holds, as `line_of` writes it.
	remark_of : Str -> Try(Remarks.Remark, [BadRemark(Str)])
	remark_of = |text| {
		bad = Err(BadRemark(text))
		match text.split_on(" ") {
			[pass_text, label_text, source_text, subject, outcome, saved_text, budget_text, count_text] => {
				fields = (
					place_of(label_text, source_text),
					act_of(pass_text, subject, outcome),
					numbered("saved=", saved_text),
					budget_of(budget_text),
					count_of(count_text),
				)
				match fields {
					(Ok(place), Ok(act), Ok(saved), Ok(budget), Ok(count)) => Ok({ place, act, saved, budget, count })
					_ => bad
				}
			}
			_ => bad
		}
	}
}

pass_word : Remarks.Pass -> Str
pass_word = |pass|
	match pass {
		Bounds => "bounds"
		Inlining => "inlining"
		Invariants => "invariants"
		FrameValues => "frame-values"
		Registers => "registers"
		Widening => "widening"
	}

all_passes : List(Remarks.Pass)
all_passes = [Bounds, Inlining, Invariants, FrameValues, Registers, Widening]

# An outcome's word, its reasons spelled by the pass's own words.
outcome_word : Remarks.Outcome(d, m), (d -> Str), (m -> Str) -> Str
outcome_word = |outcome, declined_word, missed_word|
	match outcome {
		Applied => "applied"
		Declined(reason) => "declined:${declined_word(reason)}"
		Missed(reason) => "missed:${missed_word(reason)}"
	}

# The outcome a word names, its reasons read back from the pass's lists.
outcome_of : Str, List(d), (d -> Str), List(m), (m -> Str) -> Try(Remarks.Outcome(d, m), [NoWord])
outcome_of = |text, all_declined, declined_word, all_missed, missed_word|
	match text.split_on(":") {
		["applied"] => Ok(Applied)
		["declined", word] => tag_of(all_declined, declined_word, word).map_ok(|reason| Declined(reason))
		["missed", word] => tag_of(all_missed, missed_word, word).map_ok(|reason| Missed(reason))
		_ => Err(NoWord)
	}

# The tag of `all` whose word is `word`.
tag_of : List(a), (a -> Str), Str -> Try(a, [NoWord])
tag_of = |all, word_of, word|
	all.find_first(|tag| word_of(tag) == word).map_err(|_| NoWord)

# The subject's word and the outcome's word of an act.
act_words : Remarks.Act -> (Str, Str)
act_words = |act|
	match act {
		Bounds({ check, outcome }) => (check_word(check), outcome_word(outcome, never_word, bounds_missed_word))
		Inlining({ callee, outcome }) => ("inline-call:${callee.to_str()}", outcome_word(outcome, inlining_declined_word, inlining_missed_word))
		Invariants({ kept, outcome }) => {
			subject = match kept {
				KeptArray({ slot }) => "kept-array:${slot.to_str()}"
				KeptField({ slot, entry }) => "kept-field:${slot.to_str()}:${entry.to_str()}"
			}
			(subject, outcome_word(outcome, invariants_declined_word, invariants_missed_word))
		}
		FrameValues({ trim, outcome }) => {
			subject = match trim {
				ForwardLoad({ offset }) => "forward-load:${offset.to_str()}"
				DropStore({ offset }) => "drop-store:${offset.to_str()}"
			}
			(subject, outcome_word(outcome, never_word, frame_missed_word))
		}
		Registers({ offset, outcome }) => ("promote:${offset.to_str()}", outcome_word(outcome, registers_declined_word, registers_missed_word))
		Widening({ slot, outcome }) => ("keep-kind:${slot.to_str()}", outcome_word(outcome, widening_declined_word, widening_missed_word))
	}

# The act a pass's word, a subject and an outcome name.
act_of : Str, Str, Str -> Try(Remarks.Act, [NoWord])
act_of = |pass_text, subject, outcome_text| {
	pass = tag_of(all_passes, pass_word, pass_text)?
	parts = subject.split_on(":")
	match (pass, parts) {
		(Bounds, [word]) => {
			check = tag_of(all_checks, check_word, word)?
			outcome = outcome_of(outcome_text, [], never_word, all_bounds_missed, bounds_missed_word)?
			Ok(Bounds({ check, outcome }))
		}
		(Inlining, ["inline-call", callee_text]) => {
			callee = U64.from_str(callee_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, all_inlining_declined, inlining_declined_word, all_inlining_missed, inlining_missed_word)?
			Ok(Inlining({ callee, outcome }))
		}
		(Invariants, ["kept-array", slot_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, all_invariants_declined, invariants_declined_word, all_invariants_missed, invariants_missed_word)?
			Ok(Invariants({ kept: KeptArray({ slot: slot }), outcome }))
		}
		(Invariants, ["kept-field", slot_text, entry_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			entry = U64.from_str(entry_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, all_invariants_declined, invariants_declined_word, all_invariants_missed, invariants_missed_word)?
			Ok(Invariants({ kept: KeptField({ slot, entry }), outcome }))
		}
		(FrameValues, [trim_word, offset_text]) => {
			offset = U64.from_str(offset_text).map_err(|_| NoWord)?
			trim = match trim_word {
				"forward-load" => Ok(ForwardLoad({ offset: offset }))
				"drop-store" => Ok(DropStore({ offset: offset }))
				_ => Err(NoWord)
			}?
			outcome = outcome_of(outcome_text, [], never_word, all_frame_missed, frame_missed_word)?
			Ok(FrameValues({ trim, outcome }))
		}
		(Registers, ["promote", offset_text]) => {
			offset = U64.from_str(offset_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, all_registers_declined, registers_declined_word, all_registers_missed, registers_missed_word)?
			Ok(Registers({ offset, outcome }))
		}
		(Widening, ["keep-kind", slot_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, all_widening_declined, widening_declined_word, all_widening_missed, widening_missed_word)?
			Ok(Widening({ slot, outcome }))
		}
		_ => Err(NoWord)
	}
}

# The place a label and a line name.
place_of : Str, Str -> Try(Remarks.Place, [NoWord])
place_of = |label_text, source_text| {
	source = match source_text.split_on(":") {
		["-"] => Ok(Unknown)
		[line_text, column_text] => match (U64.from_str(line_text), U64.from_str(column_text)) {
			(Ok(line), Ok(column)) => Ok(At({ line, column }))
			_ => Err(NoWord)
		}
		_ => Err(NoWord)
	}?
	match label_text.split_on("_") {
		["code", function_text] => {
			function = U64.from_str(function_text).map_err(|_| NoWord)?
			Ok({ function, at: Function, source })
		}
		["code", function_text, at_text] => {
			function = U64.from_str(function_text).map_err(|_| NoWord)?
			at = U64.from_str(at_text).map_err(|_| NoWord)?
			Ok({ function, at: Instruction(at), source })
		}
		_ => Err(NoWord)
	}
}

# The number after `key` in `text`.
numbered : Str, Str -> Try(U64, [NoWord])
numbered = |key, text|
	match text.split_on(key) {
		["", number] => U64.from_str(number).map_err(|_| NoWord)
		_ => Err(NoWord)
	}

budget_of : Str -> Try(Remarks.Budget, [NoWord])
budget_of = |text|
	match text.split_on("=") {
		["budget", "-"] => Ok(NoBudget)
		["budget", numbers] => match numbers.split_on("/") {
			[used_text, most_text] => match (U64.from_str(used_text), U64.from_str(most_text)) {
				(Ok(used), Ok(most)) => Ok(Budget({ used, most }))
				_ => Err(NoWord)
			}
			_ => Err(NoWord)
		}
		_ => Err(NoWord)
	}

count_of : Str -> Try(Remarks.Count, [NoWord])
count_of = |text|
	match text.split_on("=") {
		["count", "-"] => Ok(Uncounted)
		["count", number] => U64.from_str(number).map_ok(|n| Counted(n)).map_err(|_| NoWord)
		_ => Err(NoWord)
	}

# The word of a reason no remark can hold (an empty union's).
never_word : [] -> Str
never_word = |_| "never"

check_word : Remarks.BoundsCheck -> Str
check_word = |check|
	match check {
		ArrayTag => "array-tag"
		Whole => "whole"
		InRange => "in-range"
	}

all_checks : List(Remarks.BoundsCheck)
all_checks = [ArrayTag, Whole, InRange]

bounds_missed_word : Remarks.BoundsMissed -> Str
bounds_missed_word = |reason|
	match reason {
		ReceiverNotArray => "receiver-not-array"
		IndexNotNumber => "index-not-number"
		KindsUntested => "kinds-untested"
		ReceiverNotFromSlot => "receiver-not-from-slot"
		IndexNotFromSlot => "index-not-from-slot"
		NoProof => "no-proof"
		ReadNotOfNumbers => "read-not-of-numbers"
		ForgottenAtMeeting => "forgotten-at-meeting"
		ForgottenAtLoopHead => "forgotten-at-loop-head"
		ForgottenAtInstruction => "forgotten-at-instruction"
		SlotWritten => "slot-written"
		DoubtedAtLoopBack => "doubted-at-loop-back"
		TestIndexMayBeNegative => "test-index-may-be-negative"
		TestIndexNotInteger => "test-index-not-integer"
		TestNotStrict => "test-not-strict"
		TestWrongWay => "test-wrong-way"
		TestNotFused => "test-not-fused"
	}

all_bounds_missed : List(Remarks.BoundsMissed)
all_bounds_missed = [
	ReceiverNotArray,
	IndexNotNumber,
	KindsUntested,
	ReceiverNotFromSlot,
	IndexNotFromSlot,
	NoProof,
	ReadNotOfNumbers,
	ForgottenAtMeeting,
	ForgottenAtLoopHead,
	ForgottenAtInstruction,
	SlotWritten,
	DoubtedAtLoopBack,
	TestIndexMayBeNegative,
	TestIndexNotInteger,
	TestNotStrict,
	TestWrongWay,
	TestNotFused,
]

inlining_declined_word : Remarks.InliningDeclined -> Str
inlining_declined_word = |reason|
	match reason {
		CalleeNotLeaf => "callee-not-leaf"
		CalleeTooBig => "callee-too-big"
		CallNotInLoop => "call-not-in-loop"
		OverGrowthShare => "over-growth-share"
		OverGrowthCap => "over-growth-cap"
	}

all_inlining_declined : List(Remarks.InliningDeclined)
all_inlining_declined = [CalleeNotLeaf, CalleeTooBig, CallNotInLoop, OverGrowthShare, OverGrowthCap]

inlining_missed_word : Remarks.InliningMissed -> Str
inlining_missed_word = |reason|
	match reason {
		ProgramHasTry => "program-has-try"
		CalleeCaptures => "callee-captures"
		CalleeMakesCell => "callee-makes-cell"
		ArgumentsPacked => "arguments-packed"
		ParameterCountDiffers => "parameter-count-differs"
		ReturnLeavesMore => "return-leaves-more"
		ArgumentsNotStraight => "arguments-not-straight"
		JumpIntoArguments => "jump-into-arguments"
	}

all_inlining_missed : List(Remarks.InliningMissed)
all_inlining_missed = [
	ProgramHasTry,
	CalleeCaptures,
	CalleeMakesCell,
	ArgumentsPacked,
	ParameterCountDiffers,
	ReturnLeavesMore,
	ArgumentsNotStraight,
	JumpIntoArguments,
]

invariants_declined_word : Remarks.InvariantsDeclined -> Str
invariants_declined_word = |reason|
	match reason {
		KeptByOuterLoop => "kept-by-outer-loop"
	}

all_invariants_declined : List(Remarks.InvariantsDeclined)
all_invariants_declined = [KeptByOuterLoop]

invariants_missed_word : Remarks.InvariantsMissed -> Str
invariants_missed_word = |reason|
	match reason {
		LoopWritesSlot => "loop-writes-slot"
		InstructionMayChangeFacts => "instruction-may-change-facts"
		JumpEntersMidLoop => "jump-enters-mid-loop"
		JumpLeavesBackwards => "jump-leaves-backwards"
		VersionedGenericCopy => "versioned-generic-copy"
		HeadReachedFromBefore => "head-reached-from-before"
		KindNotArrayOrObject => "kind-not-array-or-object"
	}

all_invariants_missed : List(Remarks.InvariantsMissed)
all_invariants_missed = [
	LoopWritesSlot,
	InstructionMayChangeFacts,
	JumpEntersMidLoop,
	JumpLeavesBackwards,
	VersionedGenericCopy,
	HeadReachedFromBefore,
	KindNotArrayOrObject,
]

frame_missed_word : Remarks.FrameMissed -> Str
frame_missed_word = |reason|
	match reason {
		ProgramHasTry => "program-has-try"
		FrameAddressTaken => "frame-address-taken"
		PlaceNotTracked => "place-not-tracked"
		LabelReachedFromOutside => "label-reached-from-outside"
	}

all_frame_missed : List(Remarks.FrameMissed)
all_frame_missed = [ProgramHasTry, FrameAddressTaken, PlaceNotTracked, LabelReachedFromOutside]

registers_declined_word : Remarks.RegistersDeclined -> Str
registers_declined_word = |reason|
	match reason {
		NotBusyEnough => "not-busy-enough"
		NoLoopAndCalls => "no-loop-and-calls"
	}

all_registers_declined : List(Remarks.RegistersDeclined)
all_registers_declined = [NotBusyEnough, NoLoopAndCalls]

registers_missed_word : Remarks.RegistersMissed -> Str
registers_missed_word = |reason|
	match reason {
		ProgramHasTry => "program-has-try"
		PlaceNotPlainMove => "place-not-plain-move"
		RbpNamedOtherwise => "rbp-named-otherwise"
	}

all_registers_missed : List(Remarks.RegistersMissed)
all_registers_missed = [ProgramHasTry, PlaceNotPlainMove, RbpNamedOtherwise]

widening_declined_word : Remarks.WideningDeclined -> Str
widening_declined_word = |reason|
	match reason {
		WideningsExhausted => "widenings-exhausted"
		ThresholdWalksExhausted => "threshold-walks-exhausted"
	}

all_widening_declined : List(Remarks.WideningDeclined)
all_widening_declined = [WideningsExhausted, ThresholdWalksExhausted]

widening_missed_word : Remarks.WideningMissed -> Str
widening_missed_word = |reason|
	match reason {
		ProgramHasTry => "program-has-try"
		MetOtherKind => "met-other-kind"
		RangeGrewPastThresholds => "range-grew-past-thresholds"
		ComparedWithDouble => "compared-with-double"
		CapturedInCell => "captured-in-cell"
	}

all_widening_missed : List(Remarks.WideningMissed)
all_widening_missed = [ProgramHasTry, MetOtherKind, RangeGrewPastThresholds, ComparedWithDouble, CapturedInCell]

# Whether each word of `all` reads back as its own tag, and no two are one.
words_round_trip : List(a), (a -> Str) -> Bool
words_round_trip = |all, word_of| {
	words = all.map(word_of)
	distinct = words.fold([], |seen, word| if seen.contains(word) { seen } else { seen.append(word) })
	distinct.len() == words.len()
		and words.all(|word| tag_of(all, word_of, word).map_ok(word_of) == Ok(word))
}

# A bounds remark at instruction `at` of function 3, line 4, column 12.
bounds_remark : U64, Remarks.BoundsCheck, Remarks.Outcome(Remarks.BoundsDeclined, Remarks.BoundsMissed) -> Remarks.Remark
bounds_remark = |at, check, outcome| {
	place: { function: 3, at: Instruction(at), source: At({ line: 4, column: 12 }) },
	act: Bounds({ check, outcome }),
	saved: 3,
	budget: NoBudget,
	count: Uncounted,
}

# A range test a loop's `i < a.length` proved away, counted.
expect {
	remark = { ..bounds_remark(17, InRange, Applied), count: Counted(99999) }
	line = "bounds code_3_17 4:12 in-range applied saved=3 budget=- count=99999"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

# A range test kept: the counter may be negative, not yet counted.
expect {
	remark = bounds_remark(21, InRange, Missed(TestIndexMayBeNegative))
	line = "bounds code_3_21 4:12 in-range missed:test-index-may-be-negative saved=3 budget=- count=-"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

# An inlining refused by its growth cap, a function's whole place, no line.
expect {
	remark = {
		place: { function: 2, at: Function, source: Unknown },
		act: Inlining({ callee: 5, outcome: Declined(OverGrowthCap) }),
		saved: 0,
		budget: Budget({ used: 300, most: 256 }),
		count: Counted(1),
	}
	line = "inlining code_2 - inline-call:5 declined:over-growth-cap saved=0 budget=300/256 count=1"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

# A field kept out of a loop, and a frame place's dropped store, round trip.
expect {
	kept = {
		place: { function: 0, at: Instruction(9), source: Unknown },
		act: Invariants({ kept: KeptField({ slot: 4, entry: 2 }), outcome: Missed(LoopWritesSlot) }),
		saved: 14,
		budget: NoBudget,
		count: Uncounted,
	}
	dropped = {
		place: { function: 1, at: Function, source: Unknown },
		act: FrameValues({ trim: DropStore({ offset: 472 }), outcome: Applied }),
		saved: 1,
		budget: NoBudget,
		count: Counted(7),
	}
	[kept, dropped].all(|remark| Remarks.remark_of(Remarks.line_of(remark)) == Ok(remark))
}

# Every reason's word is its own and reads back as it.
expect {
	words_round_trip(all_passes, pass_word)
		and words_round_trip(all_checks, check_word)
		and words_round_trip(all_bounds_missed, bounds_missed_word)
		and words_round_trip(all_inlining_declined, inlining_declined_word)
		and words_round_trip(all_inlining_missed, inlining_missed_word)
		and words_round_trip(all_invariants_declined, invariants_declined_word)
		and words_round_trip(all_invariants_missed, invariants_missed_word)
		and words_round_trip(all_frame_missed, frame_missed_word)
		and words_round_trip(all_registers_declined, registers_declined_word)
		and words_round_trip(all_registers_missed, registers_missed_word)
		and words_round_trip(all_widening_declined, widening_declined_word)
		and words_round_trip(all_widening_missed, widening_missed_word)
}

# A line that isn't a remark is refused: a field short, a reason unknown, a
# reason of another pass.
expect {
	refused = [
		"bounds code_3_17 4:12 in-range applied saved=3 budget=-",
		"bounds code_3_17 4:12 in-range missed:no-such-reason saved=3 budget=- count=-",
		"bounds code_3_17 4:12 in-range declined:over-growth-cap saved=3 budget=- count=-",
		"bounds code_x_17 4:12 in-range applied saved=3 budget=- count=-",
	]
	refused.all(|line| Remarks.remark_of(line).is_err())
}
