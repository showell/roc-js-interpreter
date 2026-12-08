## This module holds the types of the compiler's optimization remarks, and
## only the types and their text form: the bounds checks and Inlining are
## the passes that make remarks yet ("THE BOUNDS CHECKS" and "INLINING",
## below), with KavaScript's owned strings ("OWNED KEYS"). A remark
## is one record of what one pass did, or didn't, at one place of the
## program, as data; a readable report, and the golden files the gate holds,
## are made from the records, one line a remark (`line_of`, `remark_of` to
## read one back, and `text_of` for a golden's whole text).
##
## **WHAT A REMARK SAYS.** Its place (`Place`: the function, the bytecode
## instruction, the JavaScript line where the instruction has one, and
## whether it lies in an inlined body), what the pass would change there and
## how it came out (`Act`), how many static instructions the change takes
## out or would have (`saved`), the budget a refusal by budget weighed
## (`budget`), and the counter's dynamic count for the place (`count`),
## joined after the run. Cycles and bytes are the report's to work out, not
## a remark's.
##
## **WHY EACH CHOICE.**
##
## - **An outcome is `Applied(how)`, `Declined(reason)` or
##   `Missed(reason)`.** `Missed` is a fact lacking: the pass couldn't prove
##   the change safe. `Declined` is a change proved safe and refused by
##   policy, budget or cost. The two are apart because they ask for
##   different work: a miss asks for a stronger analysis, a decline for a
##   different policy. So a program with a `try` is a miss (a throw's
##   landing can't be proved safe), and Inlining's leaf rule a decline (a
##   call could be inlined safely; the budget refuses cascades).
## - **The reasons are per pass, and a pass's change and its outcome travel
##   together** (`Act`: one tag a pass, each with its own subject and an
##   `Outcome(applied, declined, missed)` of its own tags), so a bounds
##   check can't carry an inlining reason. `Pass` is the act's tag without
##   its payload, for filtering and ordering.
## - **Only tags a pass can produce.** A tag nothing produces is a quiet
##   lie, so a fine tag comes in only when the walk records why. The bounds
##   checks' unions are what IndexLowering can tell today, and Inlining's
##   what its rules tell (below). **The other passes' unions are sketched;
##   each pass's lane trims its union to what it produces.**
## - **Reasons are tags with no payload, never text.** A tag's spelling is
##   one `match` (`check_word`, `outcome_word` and their kin), exhaustive, so a new tag
##   can't go without a word; each union's `all_` list is what a word is read
##   back by, and an expect holds every listed tag to a round trip and every
##   word to being one tag's. **The gap:** Roc can't count a union's tags, so
##   no expect sees a tag left out of its `all_` list; such a tag writes and
##   doesn't read back. Keep each `all_` list beside its `match`. Numbers a
##   reason weighs (a budget's used and most) are the remark's `budget`,
##   apart from the tag.
## - **A place's label is the counter's**, `code_<f>_<n>` for a bytecode
##   instruction and `code_<f>` for a whole function (Registers and
##   FrameValues decide per function and per frame place), which is how
##   `x86/cost.shale counted=1` names its counts, so the join after the run
##   is a lookup by label. The rule's one home is here
##   (`instruction_label`, `function_label`): `LoweringBasics.place_label`
##   and `LoweringBasics.code_label` call them, so the labels the code marks and the
##   remarks' can't drift apart. A label is made from the place, never
##   stored beside it.
## - **The JavaScript line comes from the instruction**, where the bytecode
##   gives one: `GetIndex(Ast.Where)` and `SetIndex(Ast.Where)` carry their
##   line and column, which the bounds checks need; an instruction with no
##   `Where`, and a function's whole, are `Unknown`, written `-`.
## - **An inlined place says so** (`inlined`: `Direct`, or `From(callee)`):
##   the bytecode index is the inlined program's, which the labels use, but
##   the line is the callee's. Every place is `Direct` until Inlining is
##   threaded; the field is in the text now so the goldens' format won't
##   change then.
## - **The text is nine fields, always all of them, one space apart, in a
##   fixed order**: the pass, the label, the line, `direct` or `from:<f>`,
##   the subject, the outcome, `saved=`, `budget=` and `count=`. A field with
##   nothing to say is `-`, so every line has the same shape and the columns
##   line up for a diff. Words are lowercase with `-`; a subject's number
##   follows a `:` (`inline-call:5`, `promote:472`), and so does an outcome's
##   tag (`applied:by-kind`, `missed:no-proof`).
## - **A golden is sorted** (`text_of`): by the function, then the place (a
##   function's whole before its instructions, the instructions by index),
##   then the pass in `all_passes`' order, so reordering the passes leaves a
##   golden alone.
## - **The count is `Uncounted` until the join**, written `count=-`, so a
##   golden can hold the remarks alone or the joined remarks; the counter's
##   runs are deterministic, so either diffs well.
##
## **THE BOUNDS CHECKS.** An item read or write in line (IndexLowering's
## `item_address_items`) has three tests, each a `BoundsCheck`: the
## receiver's tag (`ArrayTag`), the index a whole number (`Whole`: the
## number test and the round trip through an integer) and the index below
## the length (`InRange`). At the site IndexLowering knows the kinds, the
## stack places' origins and `Checks`, and nothing of where a proof came
## from or why one went:
##
## - applied `ByKind`: the receiver an `Array` (`ArrayTag`), the index an
##   `Integer` (`Whole`); applied `ByProof`: `Checks` says it was proved
##   (`Whole` by a slot proved whole, `InRange` by an earlier read of an
##   array of numbers or a fused `i < a.length`, which `Checked` doesn't tell
##   apart);
## - missed `ReceiverNotArray` and `IndexNotNumber`: a `Value`, so the test
##   stays; `KindsUntested`: no fast way at all (`Untested`);
##   `ReceiverNotNumbers`: no array of numbers, so no proof was asked;
##   `ReceiverNotFromSlot` and `IndexNotFromSlot`: the stack place came from
##   no slot, so no proof could name it; `NoProof`: from slots, and nothing
##   proved it. Finer misses (forgotten at a meeting, a slot written since,
##   a test whose index may be negative) wait for `Checked` to keep why;
## - declined: none. IndexLowering skips every test it has a proof for.
##
## IndexLowering makes them (`IndexLowering.access_remarks`, from the rule
## its code is laid out by), Lowering's walk keeps those of the walk whose
## kinds settled, and `js-x86 "<program>" remarks` prints their text.
##
## **INLINING.** Each direct call gets one remark, but a call of a builtin
## or of a name kava reserves (`divTrunc`), from the rule that decided it
## (Inlining.roc's header, "THE REMARKS"): applied `WithinShare` or
## `SmallLeaf`; declined by the leaf rule, the size, the loop rule, a call
## of the caller itself, or the growth's share or cap; missed by each rule of
## "when in doubt", `InlinedProgramRefused` where the lowering took the
## program as it was, and `CalleeNotFound`, its callee `Unfound`
## (`inline-call:-`), where the walk found no function of the program.
## Its `budget` is the body's growth against what the caller's limit had
## left (the callee's reached instructions against the size limit, for
## `CalleeTooBig`), and `saved` is 0. Its place is the call's in the
## program lowered; a call in a versioned loop has a remark in each copy
## (`Lowering.placed_remarks`).
##
## **OWNED KEYS.** An index write keyed by an owned string (`o[s] = v`,
## `o[s]++`, `o[s] += e`, OwnedLowering.roc's header) copies the key into a
## buffer of its own, since an object's entries keep a key by its address
## and the owned buffer changes in place. The copy is a cost kava's model
## doesn't show, so each gets a remark: applied `Copied`, its subject the
## owned slot the key came from (`owned-key:<slot>`), `saved` 0.
##
## **LAYOUT.** A program whose arrays of a layout LaidOut.roc keeps boxed
## gets one remark for that layout, missed, at the instruction (or the
## function) its rule missed at, the reason its tag (`boolean-bytes` or
## `i64-words`, `saved` 0). A program that lays them out gets none.
##
## **UNROLLING.** Each counted walk Unrolling.roc unrolls gets one remark,
## applied `Unrolled`, at its first copy's item read, its subject the copies
## (`unroll:<trips>`), `saved` 0. A walk left a loop gets none.
##
## **SINKING.** Each frame store Sinking.roc sinks, with its chain, past the
## conditional jumps whose ways never read it, gets one remark, applied
## `Sunk`, at its function's whole (the pass runs on the function's
## statements, after the bytecode's places are gone), its subject the place
## (`sink:<offset>`, the store's `rbp - offset`), `saved` the instructions
## moved, the store's included, which the ways that skip it no longer run.
## A function Sinking leaves as it is gets none.
##
## **SELECTS.** An ordering, `===` or `!==` of two `Integer`s that a
## conditional of two one-instruction arms follows (Lowering's
## `integer_select`) gets one remark, at the ordering's place, its subject
## `integer-select`: applied `Flag` (the arms 1 and 0, a `setcc` and a
## `movzx`) or `Cmov` (any other two, a `cmov`), with `saved` the jumps
## taken out (2); missed `ArmNotInteger` (an arm is neither an integer
## literal, a number held for good, nor an `Integer` slot of the frame) or
## `JoinedInside` (another way reaches a place inside) or `DoubleDestination`
## (a `cmov`'s arms whose answer doesn't go into an integer slot), where the
## branch stays. An arm of more than one instruction (a call, an operator) gets
## none: the shape isn't told from an `if`'s there.
##
## **DIVISIONS.** In a program with kava's traps, each `%`, `divTrunc` and
## `divFloor` of two `Integer`s that divides (Lowering's
## `division_remarks`) gets one remark, its subject `narrow-divide`: by a
## constant, a `%` is applied `Mask` (a dividend at least 0 by a power of
## two up to 2^31) or missed `DividendSigned`, `NotPowerOfTwo` or
## `MaskPastImmediate`, and a `divTrunc` gets none (the magic multiply);
## by any other divisor, applied `Div32` (both ranges within 32 bits,
## x86/INTEGERS.md §3) or missed by the first range that isn't:
## `DividendSigned`, `DividendPast32Bits`, `DivisorSigned`,
## `DivisorPast32Bits`. A `%` that takes a `divTrunc`'s remainder, a
## divisor of size 1 and a divisor that can only be 0 get none.
import ItemLayouts

Remarks :: [].{
	Remark : {
		place : Remarks.Place,
		act : Remarks.Act,
		saved : U64,
		budget : Remarks.Budget,
		count : Remarks.Count,
	}

	## Where a remark is: the function's index in the program's codes, the
	## bytecode instruction (or the function as a whole), the JavaScript line
	## and column the instruction came from, where it has one, and the callee
	## whose body it is when it was inlined.
	Place : {
		function : U64,
		at : [Instruction(U64), Function],
		source : Remarks.Source,
		inlined : [Direct, From(U64)],
	}

	Source : [At({ line : U64, column : U64 }), Unknown]

	## The budget a refusal weighed: what the change would use, and the most
	## the rule allows. `NoBudget` for every other remark.
	Budget : [Budget({ used : U64, most : U64 }), NoBudget]

	## The counter's dynamic count for the place, joined after the run.
	Count : [Counted(U64), Uncounted]

	Outcome(applied, declined, missed) : [
		Applied(applied),
		Declined(declined),
		Missed(missed),
	]

	Pass : [
		Bounds,
		Inlining,
		Invariants,
		FrameValues,
		Registers,
		Widening,
		Owned,
		Layout,
		Sinking,
		Select,
		Division,
		Unrolling,
	]

	## What a pass would change at the place, and how it came out.
	Act : [
		## An item read's or write's test, taken out or kept.
		Bounds(
			{
				check : Remarks.BoundsCheck,
				outcome : Remarks.Outcome(
					Remarks.BoundsApplied,
					Remarks.BoundsDeclined,
					Remarks.BoundsMissed,
				),
			},
		),

		## A direct call of the function `callee`, put in line or not; `Unfound`
		## where the walk couldn't find the function it calls.
		Inlining(
			{
				callee : [Callee(U64), Unfound],
				outcome : Remarks.Outcome(
					Remarks.InliningApplied,
					Remarks.InliningDeclined,
					Remarks.InliningMissed,
				),
			},
		),

		## A loop's array or field fact, kept out of its trips or not.
		Invariants(
			{
				kept : Remarks.KeptFact,
				outcome : Remarks.Outcome(
					Remarks.InvariantsApplied,
					Remarks.InvariantsDeclined,
					Remarks.InvariantsMissed,
				),
			},
		),

		## A frame place's load made a move, or its store dropped.
		FrameValues(
			{
				trim : Remarks.Trim,
				outcome : Remarks.Outcome(
					Remarks.FrameApplied,
					Remarks.FrameDeclined,
					Remarks.FrameMissed,
				),
			},
		),

		## The frame place at `rbp - offset` kept in a register.
		Registers(
			{
				offset : U64,
				outcome : Remarks.Outcome(
					Remarks.RegistersApplied,
					Remarks.RegistersDeclined,
					Remarks.RegistersMissed,
				),
			},
		),

		## A slot's kind kept at a loop's head, not widened.
		Widening(
			{
				slot : U64,
				outcome : Remarks.Outcome(
					Remarks.WideningApplied,
					Remarks.WideningDeclined,
					Remarks.WideningMissed,
				),
			},
		),

		## An index write's key, from owned slot `slot`, copied at the write.
		Owned(
			{
				slot : U64,
				outcome : Remarks.Outcome(
					Remarks.OwnedApplied,
					Remarks.OwnedDeclined,
					Remarks.OwnedMissed,
				),
			},
		),

		## The program's arrays of a layout kept boxed, by the instruction (or
		## the function) LaidOut.roc's rule missed at.
		Layout(
			{
				layout : ItemLayouts.ItemLayout,
				outcome : Remarks.Outcome(
					Remarks.LayoutApplied,
					Remarks.LayoutDeclined,
					Remarks.LayoutMissed,
				),
			},
		),

		## The store to the frame place at `rbp - offset`, with its chain,
		## sunk onto the way that reads it.
		Sinking(
			{
				offset : U64,
				outcome : Remarks.Outcome(
					Remarks.SinkingApplied,
					Remarks.SinkingDeclined,
					Remarks.SinkingMissed,
				),
			},
		),

		## A counted walk over an array of known length made `trips` copies
		## of its body (Unrolling.roc), at its first copy's item read.
		Unrolling(
			{
				trips : U64,
				outcome : Remarks.Outcome(
					Remarks.UnrollingApplied,
					Remarks.UnrollingDeclined,
					Remarks.UnrollingMissed,
				),
			},
		),

		## A conditional of two integer arms after an integer test, made
		## with no jump.
		Select(
			{
				outcome : Remarks.Outcome(
					Remarks.SelectApplied,
					Remarks.SelectDeclined,
					Remarks.SelectMissed,
				),
			},
		),

		## A typed integer's `%`, `divTrunc` or `divFloor` done narrow.
		Division(
			{
				outcome : Remarks.Outcome(
					Remarks.DivisionApplied,
					Remarks.DivisionDeclined,
					Remarks.DivisionMissed,
				),
			},
		),
	]

	## IndexLowering's three tests (`IndexLowering.item_address_items`).
	BoundsCheck : [ArrayTag, Whole, InRange]

	## A test left out because of the kinds, or because `Checks` proved it.
	BoundsApplied : [ByKind, ByProof]

	## IndexLowering skips every test it has a proof for.
	BoundsDeclined : []

	BoundsMissed : [
		## The receiver is a `Value`, not a known array.
		ReceiverNotArray,

		## The index is a `Value`, so its number test stays.
		IndexNotNumber,

		## The kinds take no fast way (`Untested`): the runtime's routine.
		KindsUntested,

		## The receiver's stack place came from no slot (`Origin` not `Local`).
		ReceiverNotFromSlot,

		## The index's stack place came from no slot.
		IndexNotFromSlot,

		## Both from slots, and nothing in the run proved it.
		NoProof,

		## The receiver is no array of numbers (`Numbers`, `Integers`), the
		## one kind whose proofs the walk asks; an `Int32Items` array, in a
		## versioned loop's fast copy, asks none either.
		ReceiverNotNumbers,
	]

	## Within the caller's share of growth, or past it as a small leaf
	## (`Inlining.always_leaf_instructions`).
	InliningApplied : [WithinShare, SmallLeaf]

	InliningDeclined : [
		## The callee calls, loops or recurses (`Inlining.leaf_effect`).
		CalleeNotLeaf,

		## Past `Inlining.most_leaf_instructions`.
		CalleeTooBig,

		## The call isn't inside a loop of the caller.
		CallNotInLoop,

		## The callee is the caller.
		CallsItself,

		## Past the caller's share of growth (`Inlining.most_growth_percent`,
		## `Inlining.least_growth_instructions`).
		OverGrowthShare,

		## Past `Inlining.most_growth_instructions`.
		OverGrowthCap,
	]

	InliningMissed : [
		## The program has a `try`: a throw lands with every variable a value.
		ProgramHasTry,

		## The callee captures something but a number held for good.
		CalleeCaptures,

		## The callee's entry makes a cell.
		CalleeMakesCell,

		## The callee's arguments are packed.
		ArgumentsPacked,

		## The call's count of arguments isn't the callee's count of parameters.
		ParameterCountDiffers,

		## A `return` of the callee leaves more than its result on the stack.
		ReturnLeavesMore,

		## Two ways reach an instruction of the callee with two depths.
		DepthsDisagree,

		## An instruction of the callee takes from below its entry's stack.
		TakesBelowEntry,

		## A way through the callee runs past its code's end.
		RunsPastEnd,

		## The arguments aren't a straight run that leaves the call's count.
		ArgumentsNotStraight,

		## Another jump of the caller lands among the arguments.
		JumpIntoArguments,

		## The lowering refused the inlined program and took it as it was.
		InlinedProgramRefused,

		## The walk back from the call found no load of a function of the
		## program: an argument made by an instruction it doesn't know, or a
		## callee that is a value (a parameter, a call's result) and no
		## function known before the program runs.
		CalleeNotFound,
	]

	# The unions below are sketched; each pass's lane trims its union to
	# what it produces.

	## A planned loop's fact: an array's three, or a field's address.
	KeptFact : [KeptArray({ slot : U64 }), KeptField({ slot : U64, entry : U64 })]

	## The facts' loads placed before the head (`LoopInvariants.preheader_items`).
	InvariantsApplied : [AtPreheader]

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

	## The trim made; the `Trim` says which.
	FrameApplied : [Trimmed]

	FrameDeclined : []

	FrameMissed : [ProgramHasTry, FrameAddressTaken, PlaceNotTracked, LabelReachedFromOutside]

	## Chosen as an innermost loop's carried place, or by its count of moves.
	RegistersApplied : [LoopCarried, Busiest]

	RegistersDeclined : [
		## Not among the four busiest places.
		NotBusyEnough,

		## The function has no loop and calls a function of the program.
		NoLoopAndCalls,
	]

	RegistersMissed : [ProgramHasTry, PlaceNotPlainMove, RbpNamedOtherwise]

	## The kind settled as it was, or an `Integer`'s range at a threshold.
	WideningApplied : [Settled, AtThreshold]

	WideningDeclined : [
		## Past `Lowering.most_widenings`: the program is refused.
		WideningsExhausted,

		## Past `Lowering.most_threshold_walks`: widened straight to ±2^53.
		ThresholdWalksExhausted,
	]

	WideningMissed : [
		ProgramHasTry,
		MetOtherKind,
		RangeGrewPastThresholds,
		ComparedWithDouble,
		CapturedInCell,
	]

	## The key copied into a buffer of its own (`OwnedLowering.take_routine`).
	OwnedApplied : [Copied]

	OwnedDeclined : []

	OwnedMissed : []

	## LaidOut.roc's rule makes a remark only where it keeps a program's
	## `boolean[]`s boxed.
	LayoutApplied : []

	LayoutDeclined : []

	LayoutMissed : [
		## A `boolean[]` is made by no literal and no direct call: an item, a
		## field, a captured variable or a method gives it.
		MadeElsewhere,

		## An instruction off the allow-list reads one.
		ReadOffList,

		## A place that may hold one may hold another value too.
		MayBeOtherValue,

		## A function that takes or gives one is used as a value.
		FunctionAsValue,

		## A call passes a `boolean[]` parameter a value that may be another.
		ArgumentUnproved,

		## A call of a function that gives one isn't proved to give one.
		AnswerUnproved,

		## The walk can't follow the function.
		WalkUnfollowed,

		## The function has a `try`, whose landings no walk follows.
		ProgramHasTry,

		## The program's functions aren't all known.
		FunctionsUnknown,
	]

	## Sinking.roc's rule makes a remark only where it sinks a store.
	SinkingApplied : [Sunk]

	SinkingDeclined : []

	SinkingMissed : []

	## Unrolling.roc makes a remark only where it unrolls a walk.
	UnrollingApplied : [Unrolled]

	UnrollingDeclined : []

	UnrollingMissed : []

	## The arms 1 and 0 (`setcc`, `movzx`), or any other two (`cmov`).
	SelectApplied : [Flag, Cmov]

	SelectDeclined : []

	SelectMissed : [
		## An arm is neither an integer literal, a number held for good, nor
		## an `Integer` slot of the frame.
		ArmNotInteger,

		## Another way reaches a place inside the conditional.
		JoinedInside,

		## Arms other than 1 and 0 whose answer goes on as a double, not
		## into an integer slot: a `cmov` would cost more than the branch.
		DoubleDestination,
	]

	## A 32-bit unsigned `div` (`TypedLowering.fits_div32`), or a remainder
	## by a constant power of two made an `and`.
	DivisionApplied : [Div32, Mask]

	DivisionDeclined : []

	DivisionMissed : [
		## The dividend may be negative.
		DividendSigned,

		## The dividend may be 2^32 or more.
		DividendPast32Bits,

		## The divisor may be negative.
		DivisorSigned,

		## The divisor may be 2^32 or more.
		DivisorPast32Bits,

		## A constant divisor that is no power of two: the magic multiply.
		NotPowerOfTwo,

		## A power of two past 2^31, whose mask is no `and`'s immediate.
		MaskPastImmediate,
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
			Owned(_) => Owned
			Layout(_) => Layout
			Sinking(_) => Sinking
			Select(_) => Select
			Division(_) => Division
			Unrolling(_) => Unrolling
		}

	## The label of function `function`'s code, as the code marks it and
	## the counter names it.
	function_label : U64 -> Str
	function_label = |function| "code_${function.to_str()}"

	## The label of instruction `at` of function `function`'s code.
	instruction_label : U64, U64 -> Str
	instruction_label = |function, at| "${Remarks.function_label(function)}_${at.to_str()}"

	## The counter's label for a place (`x86/cost.shale counted=1`).
	label : Remarks.Place -> Str
	label = |place|
		match place.at {
			Instruction(at) => Remarks.instruction_label(place.function, at)
			Function => Remarks.function_label(place.function)
		}

	## A remark as one line of text, with no newline (the header's rule).
	line_of : Remarks.Remark -> Str
	line_of = |remark| {
		(subject, outcome) = act_words(remark.act)
		source = match remark.place.source {
			At({ line, column }) => "${line.to_str()}:${column.to_str()}"
			Unknown => "-"
		}
		inlined = match remark.place.inlined {
			Direct => "direct"
			From(callee) => "from:${callee.to_str()}"
		}
		budget = match remark.budget {
			Budget({ used, most }) => "${used.to_str()}/${most.to_str()}"
			NoBudget => "-"
		}
		count = match remark.count {
			Counted(total) => total.to_str()
			Uncounted => "-"
		}
		Str.join_with(
			[
				pass_word(Remarks.pass(remark)),
				Remarks.label(remark.place),
				source,
				inlined,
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
			[
				pass_text,
				label_text,
				source_text,
				inlined_text,
				subject,
				outcome,
				saved_text,
				budget_text,
				count_text,
			] => {
				fields = (
					place_of({ label_text, source_text, inlined_text }),
					act_of({ pass_text, subject, outcome_text: outcome }),
					number_after_key("saved=", saved_text),
					budget_of(budget_text),
					count_of(count_text),
				)
				match fields {
					(
						Ok(place),
						Ok(act),
						Ok(saved),
						Ok(budget),
						Ok(count),
					) => Ok({ place, act, saved, budget, count })
					_ => bad
				}
			}
			_ => bad
		}
	}

	## A golden's text: the remarks sorted (the header's rule), a line each,
	## each ending in a newline.
	text_of : List(Remarks.Remark) -> Str
	text_of = |remarks|
		remarks
			.sort_with(order)
			.map(|remark| "${Remarks.line_of(remark)}\n")
			.fold("", |text, line| "${text}${line}")
}

# Before, after or the same as `other`, by function, place and pass.
order : Remarks.Remark, Remarks.Remark -> [Before, Same, After]
order = |one, other| {
	key = |remark| {
		at = match remark.place.at {
			Function => 0
			Instruction(index) => index + 1
		}
		rank = all_passes.find_first_index(|pass| pass == Remarks.pass(remark)) ?? 0
		(remark.place.function, at, rank)
	}
	(f1, a1, r1) = key(one)
	(f2, a2, r2) = key(other)
	compare = |x, y|
		if x < y {
			Before
		} else if x > y {
			After
		} else {
			Same
		}
	match compare(f1, f2) {
		Same => match compare(a1, a2) {
			Same => compare(r1, r2)
			by_place => by_place
		}
		by_function => by_function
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
		Owned => "owned"
		Layout => "layout"
		Sinking => "sinking"
		Select => "select"
		Division => "division"
		Unrolling => "unrolling"
	}

all_passes : List(Remarks.Pass)
all_passes = [
	Bounds,
	Inlining,
	Invariants,
	FrameValues,
	Registers,
	Widening,
	Owned,
	Layout,
	Sinking,
	Select,
	Division,
	Unrolling,
]

# A pass's words for its outcome's tags, and the tags they read back as.
Words(a, d, m) : {
	applied : List(a),
	applied_word : a -> Str,
	declined : List(d),
	declined_word : d -> Str,
	missed : List(m),
	missed_word : m -> Str,
}

# An outcome's word, its tag spelled by the pass's own words.
outcome_word : Remarks.Outcome(a, d, m), Words(a, d, m) -> Str
outcome_word = |outcome, words|
	match outcome {
		Applied(how) => "applied:${(words.applied_word)(how)}"
		Declined(reason) => "declined:${(words.declined_word)(reason)}"
		Missed(reason) => "missed:${(words.missed_word)(reason)}"
	}

# The outcome a word names, its tag read back from the pass's lists.
outcome_of : Str, Words(a, d, m) -> Try(Remarks.Outcome(a, d, m), [NoWord])
outcome_of = |text, words|
	match text.split_on(":") {
		["applied", word] => tag_of({
			tags: words.applied,
			word_of: words.applied_word,
			word,
		}).map_ok(|how| Applied(how))
		["declined", word] => tag_of({
			tags: words.declined,
			word_of: words.declined_word,
			word,
		}).map_ok(|reason| Declined(reason))
		["missed", word] => tag_of({
			tags: words.missed,
			word_of: words.missed_word,
			word,
		}).map_ok(|reason| Missed(reason))
		_ => Err(NoWord)
	}

# The tag of `tags` whose word is `word`.
tag_of : {
	tags : List(a),
	word_of : a -> Str,
	word : Str,
} -> Try(a, [NoWord])
tag_of = |{ tags, word_of, word }|
	tags.find_first(|tag| word_of(tag) == word).map_err(|_| NoWord)

# The subject's word and the outcome's word of an act.
act_words : Remarks.Act -> (Str, Str)
act_words = |act|
	match act {
		Bounds({ check, outcome }) => (check_word(check), outcome_word(outcome, bounds_words))
		Inlining({ callee, outcome }) => (
			match callee {
				Callee(made) => "inline-call:${made.to_str()}"
				Unfound => "inline-call:-"
			},
			outcome_word(outcome, inlining_words),
		)
		Invariants({ kept, outcome }) => {
			subject = match kept {
				KeptArray({ slot }) => "kept-array:${slot.to_str()}"
				KeptField({ slot, entry }) => "kept-field:${slot.to_str()}:${entry.to_str()}"
			}
			(subject, outcome_word(outcome, invariants_words))
		}
		FrameValues({ trim, outcome }) => {
			subject = match trim {
				ForwardLoad({ offset }) => "forward-load:${offset.to_str()}"
				DropStore({ offset }) => "drop-store:${offset.to_str()}"
			}
			(subject, outcome_word(outcome, frame_words))
		}
		Registers({ offset, outcome }) => (
			"promote:${offset.to_str()}",
			outcome_word(outcome, registers_words),
		)
		Widening({ slot, outcome }) => (
			"keep-kind:${slot.to_str()}",
			outcome_word(outcome, widening_words),
		)
		Owned({ slot, outcome }) => (
			"owned-key:${slot.to_str()}",
			outcome_word(outcome, owned_words),
		)
		Layout({ layout, outcome }) => (layout_subject(layout), outcome_word(outcome, layout_words))
		Sinking({ offset, outcome }) => (
			"sink:${offset.to_str()}",
			outcome_word(outcome, sinking_words),
		)
		Select({ outcome }) => ("integer-select", outcome_word(outcome, select_words))
		Division({ outcome }) => ("narrow-divide", outcome_word(outcome, division_words))
		Unrolling({ trips, outcome }) => (
			"unroll:${trips.to_str()}",
			outcome_word(outcome, unrolling_words),
		)
	}

# The act a pass's word, a subject and an outcome name.
act_of : {
	pass_text : Str,
	subject : Str,
	outcome_text : Str,
} -> Try(Remarks.Act, [NoWord])
act_of = |{ pass_text, subject, outcome_text }| {
	pass = tag_of({
		tags: all_passes,
		word_of: pass_word,
		word: pass_text,
	})?
	parts = subject.split_on(":")
	match (pass, parts) {
		(Bounds, [word]) => {
			check = tag_of({ tags: all_checks, word_of: check_word, word })?
			outcome = outcome_of(outcome_text, bounds_words)?
			Ok(Bounds({ check, outcome }))
		}
		(Inlining, ["inline-call", "-"]) => {
			outcome = outcome_of(outcome_text, inlining_words)?
			Ok(Inlining({ callee: Unfound, outcome }))
		}
		(Inlining, ["inline-call", callee_text]) => {
			callee = U64.from_str(callee_text).map_ok(|made| Callee(made)).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, inlining_words)?
			Ok(Inlining({ callee, outcome }))
		}
		(Invariants, ["kept-array", slot_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, invariants_words)?
			Ok(Invariants({ kept: KeptArray({ slot: slot }), outcome }))
		}
		(Invariants, ["kept-field", slot_text, entry_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			entry = U64.from_str(entry_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, invariants_words)?
			Ok(Invariants({ kept: KeptField({ slot, entry }), outcome }))
		}
		(FrameValues, [trim_word, offset_text]) => {
			offset = U64.from_str(offset_text).map_err(|_| NoWord)?
			trim = match trim_word {
				"forward-load" => Ok(ForwardLoad({ offset: offset }))
				"drop-store" => Ok(DropStore({ offset: offset }))
				_ => Err(NoWord)
			}?
			outcome = outcome_of(outcome_text, frame_words)?
			Ok(FrameValues({ trim, outcome }))
		}
		(Registers, ["promote", offset_text]) => {
			offset = U64.from_str(offset_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, registers_words)?
			Ok(Registers({ offset, outcome }))
		}
		(Widening, ["keep-kind", slot_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, widening_words)?
			Ok(Widening({ slot, outcome }))
		}
		(Owned, ["owned-key", slot_text]) => {
			slot = U64.from_str(slot_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, owned_words)?
			Ok(Owned({ slot, outcome }))
		}
		(Layout, [layout_word]) => {
			layouts = [Bytes, Words64, Words32, Doubles, Boxed]
			named = |each| layout_subject(each) == layout_word
			layout = layouts.find_first(named).map_err(|_| NoWord)?
			missed = outcome_of(outcome_text, layout_words)?
			Ok(Layout({ layout, outcome: missed }))
		}
		(Sinking, ["sink", offset_text]) => {
			offset = U64.from_str(offset_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, sinking_words)?
			Ok(Sinking({ offset, outcome }))
		}
		(Select, ["integer-select"]) => {
			chosen = outcome_of(outcome_text, select_words)?
			Ok(Select({ outcome: chosen }))
		}
		(Division, ["narrow-divide"]) => {
			chosen = outcome_of(outcome_text, division_words)?
			Ok(Division({ outcome: chosen }))
		}
		(Unrolling, ["unroll", trips_text]) => {
			trips = U64.from_str(trips_text).map_err(|_| NoWord)?
			outcome = outcome_of(outcome_text, unrolling_words)?
			Ok(Unrolling({ trips, outcome }))
		}
		_ => Err(NoWord)
	}
}

# The place a label, a line and an inlining's word name.
place_of : {
	label_text : Str,
	source_text : Str,
	inlined_text : Str,
} -> Try(Remarks.Place, [NoWord])
place_of = |{ label_text, source_text, inlined_text }| {
	source = match source_text.split_on(":") {
		["-"] => Ok(Unknown)
		[line_text, column_text] => match (U64.from_str(line_text), U64.from_str(column_text)) {
			(Ok(line), Ok(column)) => Ok(At({ line, column }))
			_ => Err(NoWord)
		}
		_ => Err(NoWord)
	}?
	inlined = match inlined_text.split_on(":") {
		["direct"] => Ok(Direct)
		[
			"from",
			callee_text,
		] => U64.from_str(callee_text).map_ok(|callee| From(callee)).map_err(|_| NoWord)
		_ => Err(NoWord)
	}?
	match label_text.split_on("_") {
		["code", function_text] => {
			function = U64.from_str(function_text).map_err(|_| NoWord)?
			Ok({ function, at: Function, source, inlined })
		}
		["code", function_text, at_text] => {
			function = U64.from_str(function_text).map_err(|_| NoWord)?
			at = U64.from_str(at_text).map_err(|_| NoWord)?
			Ok({
				function,
				at: Instruction(at),
				source,
				inlined,
			})
		}
		_ => Err(NoWord)
	}
}

# The number after `key` in `text`.
number_after_key : Str, Str -> Try(U64, [NoWord])
number_after_key = |key, text|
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
		["count", number] => U64.from_str(number).map_ok(|total| Counted(total)).map_err(|_| NoWord)
		_ => Err(NoWord)
	}

# The word of a tag no remark can hold (an empty union's).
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

bounds_words : Words(Remarks.BoundsApplied, Remarks.BoundsDeclined, Remarks.BoundsMissed)
bounds_words = {
	applied: [ByKind, ByProof],
	applied_word: |how|
		match how {
			ByKind => "by-kind"
			ByProof => "by-proof"
		},
	declined: [],
	declined_word: never_word,
	missed: [
		ReceiverNotArray,
		IndexNotNumber,
		KindsUntested,
		ReceiverNotFromSlot,
		IndexNotFromSlot,
		NoProof,
		ReceiverNotNumbers,
	],
	missed_word: |reason|
		match reason {
			ReceiverNotArray => "receiver-not-array"
			IndexNotNumber => "index-not-number"
			KindsUntested => "kinds-untested"
			ReceiverNotFromSlot => "receiver-not-from-slot"
			IndexNotFromSlot => "index-not-from-slot"
			NoProof => "no-proof"
			ReceiverNotNumbers => "receiver-not-numbers"
		},
}

inlining_words : Words(Remarks.InliningApplied, Remarks.InliningDeclined, Remarks.InliningMissed)
inlining_words = {
	applied: [WithinShare, SmallLeaf],
	applied_word: |how|
		match how {
			WithinShare => "within-share"
			SmallLeaf => "small-leaf"
		},
	declined: [
		CalleeNotLeaf,
		CalleeTooBig,
		CallNotInLoop,
		CallsItself,
		OverGrowthShare,
		OverGrowthCap,
	],
	declined_word: |reason|
		match reason {
			CalleeNotLeaf => "callee-not-leaf"
			CalleeTooBig => "callee-too-big"
			CallNotInLoop => "call-not-in-loop"
			CallsItself => "calls-itself"
			OverGrowthShare => "over-growth-share"
			OverGrowthCap => "over-growth-cap"
		},
	missed: [
		ProgramHasTry,
		CalleeCaptures,
		CalleeMakesCell,
		ArgumentsPacked,
		ParameterCountDiffers,
		ReturnLeavesMore,
		DepthsDisagree,
		TakesBelowEntry,
		RunsPastEnd,
		ArgumentsNotStraight,
		JumpIntoArguments,
		InlinedProgramRefused,
		CalleeNotFound,
	],
	missed_word: |reason|
		match reason {
			ProgramHasTry => "program-has-try"
			CalleeCaptures => "callee-captures"
			CalleeMakesCell => "callee-makes-cell"
			ArgumentsPacked => "arguments-packed"
			ParameterCountDiffers => "parameter-count-differs"
			ReturnLeavesMore => "return-leaves-more"
			DepthsDisagree => "depths-disagree"
			TakesBelowEntry => "takes-below-entry"
			RunsPastEnd => "runs-past-end"
			ArgumentsNotStraight => "arguments-not-straight"
			JumpIntoArguments => "jump-into-arguments"
			InlinedProgramRefused => "inlined-program-refused"
			CalleeNotFound => "callee-not-found"
		},
}

invariants_words : Words(
	Remarks.InvariantsApplied,
	Remarks.InvariantsDeclined,
	Remarks.InvariantsMissed,
)
invariants_words = {
	applied: [AtPreheader],
	applied_word: |how|
		match how {
			AtPreheader => "at-preheader"
		},
	declined: [KeptByOuterLoop],
	declined_word: |reason|
		match reason {
			KeptByOuterLoop => "kept-by-outer-loop"
		},
	missed: [
		LoopWritesSlot,
		InstructionMayChangeFacts,
		JumpEntersMidLoop,
		JumpLeavesBackwards,
		VersionedGenericCopy,
		HeadReachedFromBefore,
		KindNotArrayOrObject,
	],
	missed_word: |reason|
		match reason {
			LoopWritesSlot => "loop-writes-slot"
			InstructionMayChangeFacts => "instruction-may-change-facts"
			JumpEntersMidLoop => "jump-enters-mid-loop"
			JumpLeavesBackwards => "jump-leaves-backwards"
			VersionedGenericCopy => "versioned-generic-copy"
			HeadReachedFromBefore => "head-reached-from-before"
			KindNotArrayOrObject => "kind-not-array-or-object"
		},
}

frame_words : Words(Remarks.FrameApplied, Remarks.FrameDeclined, Remarks.FrameMissed)
frame_words = {
	applied: [Trimmed],
	applied_word: |how|
		match how {
			Trimmed => "trimmed"
		},
	declined: [],
	declined_word: never_word,
	missed: [ProgramHasTry, FrameAddressTaken, PlaceNotTracked, LabelReachedFromOutside],
	missed_word: |reason|
		match reason {
			ProgramHasTry => "program-has-try"
			FrameAddressTaken => "frame-address-taken"
			PlaceNotTracked => "place-not-tracked"
			LabelReachedFromOutside => "label-reached-from-outside"
		},
}

registers_words : Words(
	Remarks.RegistersApplied,
	Remarks.RegistersDeclined,
	Remarks.RegistersMissed,
)
registers_words = {
	applied: [LoopCarried, Busiest],
	applied_word: |how|
		match how {
			LoopCarried => "loop-carried"
			Busiest => "busiest"
		},
	declined: [NotBusyEnough, NoLoopAndCalls],
	declined_word: |reason|
		match reason {
			NotBusyEnough => "not-busy-enough"
			NoLoopAndCalls => "no-loop-and-calls"
		},
	missed: [ProgramHasTry, PlaceNotPlainMove, RbpNamedOtherwise],
	missed_word: |reason|
		match reason {
			ProgramHasTry => "program-has-try"
			PlaceNotPlainMove => "place-not-plain-move"
			RbpNamedOtherwise => "rbp-named-otherwise"
		},
}

widening_words : Words(Remarks.WideningApplied, Remarks.WideningDeclined, Remarks.WideningMissed)
widening_words = {
	applied: [Settled, AtThreshold],
	applied_word: |how|
		match how {
			Settled => "settled"
			AtThreshold => "at-threshold"
		},
	declined: [WideningsExhausted, ThresholdWalksExhausted],
	declined_word: |reason|
		match reason {
			WideningsExhausted => "widenings-exhausted"
			ThresholdWalksExhausted => "threshold-walks-exhausted"
		},
	missed: [
		ProgramHasTry,
		MetOtherKind,
		RangeGrewPastThresholds,
		ComparedWithDouble,
		CapturedInCell,
	],
	missed_word: |reason|
		match reason {
			ProgramHasTry => "program-has-try"
			MetOtherKind => "met-other-kind"
			RangeGrewPastThresholds => "range-grew-past-thresholds"
			ComparedWithDouble => "compared-with-double"
			CapturedInCell => "captured-in-cell"
		},
}

owned_words : Words(Remarks.OwnedApplied, Remarks.OwnedDeclined, Remarks.OwnedMissed)
owned_words = {
	applied: [Copied],
	applied_word: |how|
		match how {
			Copied => "copied"
		},
	declined: [],
	declined_word: never_word,
	missed: [],
	missed_word: never_word,
}

## A laid-out layout's word in a remark's subject.
layout_subject : ItemLayouts.ItemLayout -> Str
layout_subject = |layout|
	match layout {
		Bytes => "boolean-bytes"
		Words64 => "i64-words"
		Words32 => "i32-words"
		Doubles => "number-doubles"
		Boxed => "boxed"
	}

layout_words : Words(Remarks.LayoutApplied, Remarks.LayoutDeclined, Remarks.LayoutMissed)
layout_words = {
	applied: [],
	applied_word: never_word,
	declined: [],
	declined_word: never_word,
	missed: [
		MadeElsewhere,
		ReadOffList,
		MayBeOtherValue,
		FunctionAsValue,
		ArgumentUnproved,
		AnswerUnproved,
		WalkUnfollowed,
		ProgramHasTry,
		FunctionsUnknown,
	],
	missed_word: |why|
		match why {
			MadeElsewhere => "made-elsewhere"
			ReadOffList => "read-off-list"
			MayBeOtherValue => "may-be-other-value"
			FunctionAsValue => "function-as-value"
			ArgumentUnproved => "argument-unproved"
			AnswerUnproved => "answer-unproved"
			WalkUnfollowed => "walk-unfollowed"
			ProgramHasTry => "program-has-try"
			FunctionsUnknown => "functions-unknown"
		},
}

unrolling_words : Words(Remarks.UnrollingApplied, Remarks.UnrollingDeclined, Remarks.UnrollingMissed)
unrolling_words = {
	applied: [Unrolled],
	applied_word: |how|
		match how {
			Unrolled => "unrolled"
		},
	declined: [],
	declined_word: never_word,
	missed: [],
	missed_word: never_word,
}

sinking_words : Words(Remarks.SinkingApplied, Remarks.SinkingDeclined, Remarks.SinkingMissed)
sinking_words = {
	applied: [Sunk],
	applied_word: |how|
		match how {
			Sunk => "sunk"
		},
	declined: [],
	declined_word: never_word,
	missed: [],
	missed_word: never_word,
}

division_words : Words(Remarks.DivisionApplied, Remarks.DivisionDeclined, Remarks.DivisionMissed)
division_words = {
	applied: [Div32, Mask],
	applied_word: |how|
		match how {
			Div32 => "div32"
			Mask => "and-mask"
		},
	declined: [],
	declined_word: never_word,
	missed: [
		DividendSigned,
		DividendPast32Bits,
		DivisorSigned,
		DivisorPast32Bits,
		NotPowerOfTwo,
		MaskPastImmediate,
	],
	missed_word: |why|
		match why {
			DividendSigned => "dividend-signed"
			DividendPast32Bits => "dividend-past-32-bits"
			DivisorSigned => "divisor-signed"
			DivisorPast32Bits => "divisor-past-32-bits"
			NotPowerOfTwo => "not-power-of-two"
			MaskPastImmediate => "mask-past-immediate"
		},
}

select_words : Words(Remarks.SelectApplied, Remarks.SelectDeclined, Remarks.SelectMissed)
select_words = {
	applied: [Flag, Cmov],
	applied_word: |how|
		match how {
			Flag => "flag"
			Cmov => "cmov"
		},
	declined: [],
	declined_word: never_word,
	missed: [ArmNotInteger, JoinedInside, DoubleDestination],
	missed_word: |why|
		match why {
			ArmNotInteger => "arm-not-integer"
			JoinedInside => "joined-inside"
			DoubleDestination => "double-destination"
		},
}

# Whether each word of `tags` reads back as its own tag, and no two are one.
words_round_trip : List(a), (a -> Str) -> Bool
words_round_trip = |tags, word_of| {
	words = tags.map(word_of)
	words.all(|word| words.count_if(|other| other == word) == 1)
		and words.all(|word| tag_of({ tags, word_of, word }).map_ok(word_of) == Ok(word))
}

# Whether a pass's three lists of words each round trip.
outcome_words_round_trip : Words(a, d, m) -> Bool
outcome_words_round_trip = |words|
	words_round_trip(words.applied, words.applied_word)
		and words_round_trip(words.declined, words.declined_word)
		and words_round_trip(words.missed, words.missed_word)

# A bounds remark at instruction `at` of function 3, line 4, column 12.
bounds_remark : {
	at : U64,
	check : Remarks.BoundsCheck,
	outcome : Remarks.Outcome(Remarks.BoundsApplied, Remarks.BoundsDeclined, Remarks.BoundsMissed),
} -> Remarks.Remark
bounds_remark = |{ at, check, outcome }| {
	place: {
		function: 3,
		at: Instruction(at),
		source: At({ line: 4, column: 12 }),
		inlined: Direct,
	},
	act: Bounds({ check, outcome }),
	saved: 3,
	budget: NoBudget,
	count: Uncounted,
}

## A range test a loop's `i < a.length` proved away, counted.
expect {
	remark = {
		..bounds_remark({
			at: 17,
			check: InRange,
			outcome: Applied(ByProof),
		}),
		count: Counted(99999),
	}
	line = "bounds code_3_17 4:12 direct in-range applied:by-proof saved=3 budget=- count=99999"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## A range test kept: nothing proved it, not yet counted.
expect {
	remark = bounds_remark({
		at: 21,
		check: InRange,
		outcome: Missed(NoProof),
	})
	line = "bounds code_3_21 4:12 direct in-range missed:no-proof saved=3 budget=- count=-"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## An inlining refused by its growth cap, a function's whole place, no line.
expect {
	remark = {
		place: {
			function: 2,
			at: Function,
			source: Unknown,
			inlined: Direct,
		},
		act: Inlining({ callee: Callee(5), outcome: Declined(OverGrowthCap) }),
		saved: 0,
		budget: Budget({ used: 300, most: 256 }),
		count: Counted(1),
	}
	line = Str.join_with(
		[
			"inlining code_2 - direct inline-call:5",
			"declined:over-growth-cap saved=0 budget=300/256 count=1",
		],
		" ",
	)
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## A call whose callee the walk couldn't find, round trip.
expect {
	remark = {
		place: {
			function: 1,
			at: Instruction(40),
			source: At({ line: 40, column: 33 }),
			inlined: Direct,
		},
		act: Inlining({ callee: Unfound, outcome: Missed(CalleeNotFound) }),
		saved: 0,
		budget: NoBudget,
		count: Uncounted,
	}
	line = Str.join_with(
		[
			"inlining code_1_40 40:33 direct inline-call:-",
			"missed:callee-not-found saved=0 budget=- count=-",
		],
		" ",
	)
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## A field kept out of a loop in an inlined body, and a frame place's
## dropped store, round trip.
expect {
	kept = {
		place: {
			function: 0,
			at: Instruction(9),
			source: Unknown,
			inlined: From(6),
		},
		act: Invariants({
			kept: KeptField({ slot: 4, entry: 2 }),
			outcome: Missed(LoopWritesSlot),
		}),
		saved: 14,
		budget: NoBudget,
		count: Uncounted,
	}
	dropped = {
		place: {
			function: 1,
			at: Function,
			source: Unknown,
			inlined: Direct,
		},
		act: FrameValues({ trim: DropStore({ offset: 472 }), outcome: Applied(Trimmed) }),
		saved: 1,
		budget: NoBudget,
		count: Counted(7),
	}
	kept_line = Str.join_with(
		[
			"invariants code_0_9 - from:6 kept-field:4:2",
			"missed:loop-writes-slot saved=14 budget=- count=-",
		],
		" ",
	)
	Remarks.line_of(kept) == kept_line
		and [kept, dropped].all(|remark| Remarks.remark_of(Remarks.line_of(remark)) == Ok(remark))
}

## A golden is sorted by function, then place (the whole first), then pass.
expect {
	whole = {
		place: {
			function: 3,
			at: Function,
			source: Unknown,
			inlined: Direct,
		},
		act: Registers({ offset: 16, outcome: Applied(LoopCarried) }),
		saved: 2,
		budget: NoBudget,
		count: Uncounted,
	}
	late = bounds_remark({
		at: 21,
		check: InRange,
		outcome: Missed(NoProof),
	})
	early = bounds_remark({
		at: 17,
		check: ArrayTag,
		outcome: Applied(ByKind),
	})
	first = {
		..bounds_remark({
			at: 40,
			check: Whole,
			outcome: Applied(ByKind),
		}),
		place: {
			function: 1,
			at: Instruction(40),
			source: Unknown,
			inlined: Direct,
		},
	}
	Remarks.text_of([late, whole, early, first])
		== Str.join_with(
			[first, whole, early, late].map(|remark| "${Remarks.line_of(remark)}\n"),
			"",
		)
}

## Every tag's word is its own and reads back as it.
expect {
	words_round_trip(all_passes, pass_word)
		and words_round_trip(all_checks, check_word)
		and outcome_words_round_trip(bounds_words)
		and outcome_words_round_trip(inlining_words)
		and outcome_words_round_trip(invariants_words)
		and outcome_words_round_trip(frame_words)
		and outcome_words_round_trip(registers_words)
		and outcome_words_round_trip(widening_words)
		and outcome_words_round_trip(owned_words)
		and outcome_words_round_trip(layout_words)
		and outcome_words_round_trip(sinking_words)
		and outcome_words_round_trip(select_words)
		and outcome_words_round_trip(division_words)
		and outcome_words_round_trip(unrolling_words)
}

## An owned key's copy at an index write round trips.
expect {
	remark = {
		place: {
			function: 1,
			at: Instruction(12),
			source: At({ line: 27, column: 7 }),
			inlined: Direct,
		},
		act: Owned({ slot: 0, outcome: Applied(Copied) }),
		saved: 0,
		budget: NoBudget,
		count: Uncounted,
	}
	line = "owned code_1_12 27:7 direct owned-key:0 applied:copied saved=0 budget=- count=-"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## A program's `boolean[]`s kept boxed, at the instruction that kept them,
## round trips.
expect {
	remark = {
		place: {
			function: 2,
			at: Instruction(5),
			source: Unknown,
			inlined: Direct,
		},
		act: Layout({ layout: Bytes, outcome: Missed(ReadOffList) }),
		saved: 0,
		budget: NoBudget,
		count: Uncounted,
	}
	line = "layout code_2_5 - direct boolean-bytes missed:read-off-list saved=0 budget=- count=-"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## A store sunk in function 4, three instructions moved, round trips.
expect {
	remark = {
		place: {
			function: 4,
			at: Function,
			source: Unknown,
			inlined: Direct,
		},
		act: Sinking({ offset: 72, outcome: Applied(Sunk) }),
		saved: 3,
		budget: NoBudget,
		count: Uncounted,
	}
	line = "sinking code_4 - direct sink:72 applied:sunk saved=3 budget=- count=-"
	Remarks.line_of(remark) == line and Remarks.remark_of(line) == Ok(remark)
}

## An integer select made with a `cmov`, and one missed, round trip.
expect {
	made = {
		place: {
			function: 0,
			at: Instruction(38),
			source: Unknown,
			inlined: Direct,
		},
		act: Select({ outcome: Applied(Cmov) }),
		saved: 2,
		budget: NoBudget,
		count: Uncounted,
	}
	missed = {
		..made,
		act: Select({ outcome: Missed(ArmNotInteger) }),
		saved: 0,
	}
	line = "select code_0_38 - direct integer-select applied:cmov saved=2 budget=- count=-"
	Remarks.line_of(made) == line
		and [made, missed].all(|remark| Remarks.remark_of(Remarks.line_of(remark)) == Ok(remark))
}

## A narrow divide and a missed one round trip.
expect {
	made = {
		place: {
			function: 1,
			at: Instruction(12),
			source: Unknown,
			inlined: Direct,
		},
		act: Division({ outcome: Applied(Div32) }),
		saved: 0,
		budget: NoBudget,
		count: Uncounted,
	}
	missed = { ..made, act: Division({ outcome: Missed(DivisorPast32Bits) }) }
	line = "division code_1_12 - direct narrow-divide applied:div32 saved=0 budget=- count=-"
	Remarks.line_of(made) == line
		and [made, missed].all(|remark| Remarks.remark_of(Remarks.line_of(remark)) == Ok(remark))
}

## The labels are the counter's.
expect Remarks.instruction_label(16, 76) == "code_16_76" and Remarks.function_label(16) == "code_16"

## A line that isn't a remark is refused: a field short, a tag unknown, a
## tag of another pass, a bad label, an applied with no how.
expect {
	refused = [
		"bounds code_3_17 4:12 direct in-range applied:by-proof saved=3 budget=-",
		"bounds code_3_17 4:12 direct in-range missed:no-such-reason saved=3 budget=- count=-",
		"bounds code_3_17 4:12 direct in-range declined:over-growth-cap saved=3 budget=- count=-",
		"bounds code_x_17 4:12 direct in-range applied:by-kind saved=3 budget=- count=-",
		"bounds code_3_17 4:12 direct in-range applied saved=3 budget=- count=-",
	]
	refused.all(|line| Remarks.remark_of(line).is_err())
}
