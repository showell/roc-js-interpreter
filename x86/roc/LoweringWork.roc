## This module holds the lowering's work as facts on its result (`Work`),
## and their text, which `js-x86 "<program>" work` prints and
## x86/lowering_work.shale reads: each lowering of the program tried, in
## the order tried (`Attempt`), each rule for arrays of numbers it ran with
## how it came out (`RuleRun`), and Versioning's lowering. A run that was
## refused is work thrown away; so is a kept run whose code a later one
## replaced.
##
## **WHAT A RUN COUNTS.** A run is one call of Lowering's `items_passes`:
## its passes, and each code's walk at each pass, which is walked anew,
## kept from the pass before when the kinds it reads are unchanged
## (`kept`), taken from the rule before's trail (`trailed`), or carried
## from the unversioned lowering's settled pass, for a code Versioning left
## as it was (`carried`). Each count
## is the lowering's own, counted where the walk is chosen, so the counts
## are exact and change no byte of the code.
##
## **WHY A RUN WAS REFUSED** is decided where the passes decide it
## (`PassesRefusal`): an array of numbers escaping to a parameter that may hold
## another value (Lowering's `numbers_escape`), a code's walk refused (the
## first refused code of the settled pass, with the walk's words, which
## name the function), or a
## counted walk over a value not known to be an array.

import LoweringBasics
import Facts

LoweringWork :: [].{

	## A program's lowering's work: every lowering tried before Versioning,
	## and Versioning's.
	Work : { attempts : List(LoweringWork.Attempt), versioning : LoweringWork.Versioning }

	## How the program a lowering tried was made, in order: its walks counted
	## (CountedWalks), its calls inlined (Inlining), its walks counted again
	## after inlining (`Counted` twice), its object literals scalar replaced
	## (ScalarReplacement). None is the program as it was threaded.
	ProgramStep : [Counted, Inlined, Replaced]

	## One lowering tried (Lowering's `rules_items`): the program's form, and
	## its setup's refusal or each rule it ran, in order.
	Attempt : {
		steps : List(LoweringWork.ProgramStep),
		setup : [SetupRefused(Str), Ruled(List(LoweringWork.RuleRun))],
	}

	## One rule's run.
	RuleRun : { rule : LoweringBasics.ArrayRule, run : LoweringWork.PassesRun }

	## One run of the passes: how it came out, and what it walked.
	PassesRun : {
		outcome : [Kept, Refused(LoweringWork.PassesRefusal)],
		passes : LoweringWork.Passes,
	}

	## Why the passes refused a run.
	PassesRefusal : [
		NumbersEscape,
		WalkRefused({ function : U64, why : Str }),
		Uncountable,
	]

	## A run's passes, and its codes' walks: `walked` anew, `kept` from the
	## pass before, `trailed` from the rule before's, `carried` from the
	## unversioned lowering's.
	Passes : {
		passes : U64,
		walked : U64,
		kept : U64,
		trailed : U64,
		carried : U64,
	}

	## No walks yet.
	passes_at_start : LoweringWork.Passes
	passes_at_start = {
		passes: 0,
		walked: 0,
		kept: 0,
		trailed: 0,
		carried: 0,
	}

	## Versioning's part: its known functions refused, no loop to place
	## twice, or the loops it placed and the versioned program's run (or its
	## setup's refusal).
	Versioning : [
		MakersRefused(Str),
		NoLoops,
		Versioned({ loops : U64, setup : [SetupRefused(Str), Ran(LoweringWork.PassesRun)] }),
	]

	## The work's text: a line each attempt's rule (or setup), Versioning's
	## line, the totals, and `posts`, how the post-passes ran
	## (RuntimePosts), as its `posts` mode prints it.
	text_of : LoweringWork.Work, Str -> Str
	text_of = |work, posts| {
		var $text = ""
		var $totals = LoweringWork.totals_at_start
		for attempt in work.attempts {
			form = LoweringWork.steps_text(attempt.steps)
			$totals = { ..$totals, setups: $totals.setups + 1 }
			match attempt.setup {
				SetupRefused(why) => {
					$text = $text.concat("lowering ${form}: setup refused: ${why}\n")
				}
				Ruled(rules) =>
					for ruled in rules {
						$totals = LoweringWork.with_run($totals, ruled.run)
						rule = Facts.rule_word(ruled.rule)
						$text = $text.concat(
							"lowering ${form}: rule ${rule} ${LoweringWork.run_text(ruled.run)}\n",
						)
					}
			}
		}
		versioning = match work.versioning {
			MakersRefused(why) => "makers refused: ${why}"
			NoLoops => "no loops"
			Versioned({ loops, setup: SetupRefused(why) }) => {
				$totals = { ..$totals, setups: $totals.setups + 1 }
				"${loops.to_str()} loops, setup refused: ${why}"
			}
			Versioned({ loops, setup: Ran(run) }) => {
				$totals = LoweringWork.with_run({ ..$totals, setups: $totals.setups + 1 }, run)
				"${loops.to_str()} loops ${LoweringWork.run_text(run)}"
			}
		}
		summed = $totals
		runs = "${summed.setups.to_str()} setups, ${summed.runs.to_str()} runs"
		totals = "${runs}, ${LoweringWork.passes_text(summed.run_passes)}"
		refused_runs = summed.refused_runs.to_str()
		refusals = "${refused_runs} runs, ${LoweringWork.passes_text(summed.refused_passes)}"
		closing = [
			"versioning: ${versioning}\n",
			"total: ${totals}\n",
			"refused: ${refusals}\n",
			"posts: ${posts}\n",
		]
		$text.concat(Str.join_with(closing, ""))
	}

	## The work's totals: its setups, its runs and theirs, and its refused
	## runs and theirs.
	Totals : {
		setups : U64,
		runs : U64,
		run_passes : LoweringWork.Passes,
		refused_runs : U64,
		refused_passes : LoweringWork.Passes,
	}

	totals_at_start : LoweringWork.Totals
	totals_at_start = {
		setups: 0,
		runs: 0,
		run_passes: LoweringWork.passes_at_start,
		refused_runs: 0,
		refused_passes: LoweringWork.passes_at_start,
	}

	## The totals with one more run.
	with_run : LoweringWork.Totals, LoweringWork.PassesRun -> LoweringWork.Totals
	with_run = |totals, run| {
		counted = {
			..totals,
			runs: totals.runs + 1,
			run_passes: LoweringWork.passes_sum(totals.run_passes, run.passes),
		}
		match run.outcome {
			Kept => counted
			Refused(_) => {
				..counted,
				refused_runs: counted.refused_runs + 1,
				refused_passes: LoweringWork.passes_sum(counted.refused_passes, run.passes),
			}
		}
	}

	## A form's words, `plain` for none.
	steps_text : List(LoweringWork.ProgramStep) -> Str
	steps_text = |steps|
		if steps.is_empty() {
			"plain"
		} else {
			Str.join_with(
				steps.map(
					|step|
						match step {
							Counted => "counted"
							Inlined => "inlined"
							Replaced => "replaced"
						},
				),
				" ",
			)
		}

	## A run's outcome, then its passes.
	run_text : LoweringWork.PassesRun -> Str
	run_text = |run| {
		outcome = match run.outcome {
			Kept => "kept"
			Refused(NumbersEscape) => "refused (numbers escape)"
			Refused(Uncountable) => "refused (uncountable walk)"
			Refused(WalkRefused({ function: _, why })) => "refused (${why})"
		}
		"${outcome}: ${LoweringWork.passes_text(run.passes)}"
	}

	## Passes and walks, as one line's words.
	passes_text : LoweringWork.Passes -> Str
	passes_text = |counted| {
		walks = counted.walked + counted.kept + counted.trailed + counted.carried
		walked = "${counted.walked.to_str()} walked"
		taken = "${counted.trailed.to_str()} trailed, ${counted.carried.to_str()} carried"
		each = "${walked}, ${counted.kept.to_str()} kept, ${taken}"
		"${counted.passes.to_str()} passes, ${walks.to_str()} walks (${each})"
	}

	## Two runs' passes and walks together.
	passes_sum : LoweringWork.Passes, LoweringWork.Passes -> LoweringWork.Passes
	passes_sum = |one, other| {
		passes: one.passes + other.passes,
		walked: one.walked + other.walked,
		kept: one.kept + other.kept,
		trailed: one.trailed + other.trailed,
		carried: one.carried + other.carried,
	}
}
