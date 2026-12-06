## This module holds each declared function's summary, its cost as its
## callers take it, for the static cost check (KavaCostCheck.roc): its
## claim, or its cost inferred from its body once its callees' are known
## (`summaries`), the calls between the functions and what each one
## reaches (`function_reaches`), and whether each top-level function keeps
## or holds what a parameter is given (`with_summaries`).

import KavaBindings
import KavaState
import KavaCostTypes
import KavaCostSyntax
import KavaCostPoints
import KavaCostTexts
import KavaCostEscape
import KavaCostGrowth

KavaCostSummaries :: [].{

	## Each declared function's summary: its claim, or its cost inferred from
	## its body once its callees' are known; a function that reaches itself,
	## or reaches one that does, has none.
	summaries : KavaState.State,
	{
		index : KavaCostTypes.Index,
		calls : Dict(Str, List(Str)),
		reaches : Dict(Str, Set(Str)),
		bindings : KavaBindings.Bindings,
		flow : KavaCostTypes.ProgramFlow,
	} -> Dict(Str, KavaCostTypes.Summary)
	summaries = |reader, found| {
		# A name's first summary is its summary.
		var $known = Dict.empty()
		for costed in reader.cost_claims {
			if costed.name != "" and !$known.contains(costed.name) {
				$known = $known.insert(costed.name, Claimed(costed.claim))
			}
		}
		for declared in reader.functions {
			reached = KavaCostSummaries.reached_by(found.reaches, declared.name)
			if !$known.contains(declared.name) and reached.contains(declared.name) {
				$known = $known.insert(declared.name, Recursive(declared.name))
			}
		}
		# Each function is summed after its callees: a function in a cycle
		# was summed above, and every other one's callees come before it.
		for declared in KavaCostSummaries.callee_first_functions(reader, found.calls) {
			if !$known.contains(declared.name) {
				judging = {
					reader: reader,
					summaries: $known,
					reaches: found.reaches,
					index: found.index,
					bindings: found.bindings,
					flow: found.flow,
					walked: Dict.empty(),
				}
				summary = inferred_summary(judging, { first: declared.first, past: declared.past })
				$known = $known.insert(declared.name, summary)
			}
		}
		$known
	}

	## The declared functions, each after the functions it calls (but in a
	## cycle): the order a walk over the calls from each one finishes them.
	callee_first_functions : KavaState.State,
	Dict(
		Str,
		List(Str),
	) -> List(KavaCostTypes.FunctionSpan)
	callee_first_functions = |reader, calls| {
		var $by_name = Dict.empty()
		for declared in reader.functions {
			if !$by_name.contains(declared.name) {
				$by_name = $by_name.insert(
					declared.name,
					{
						name: declared.name,
						first: declared.first,
						past: declared.past,
					},
				)
			}
		}
		by_name = $by_name
		var $seen = Set.empty()
		var $order = []
		for declared in reader.functions {
			var $waiting = [{ name: declared.name, is_finished: False }]
			while !$waiting.is_empty() {
				next = $waiting.last()
					?? crash "KavaCostSummaries.callee_first_functions: one waiting"
				$waiting = $waiting.drop_last(1)
				if next.is_finished {
					match by_name.get(next.name) {
						Ok(finished) => {
							$order = $order.append(finished)
						}
						Err(_) => {}
					}
				} else if !$seen.contains(next.name) {
					$seen = $seen.insert(next.name)
					$waiting = $waiting.append({ name: next.name, is_finished: True })
					for callee in calls.get(next.name) ?? [] {
						if !$seen.contains(callee) {
							$waiting = $waiting.append({ name: callee, is_finished: False })
						}
					}
				}
			}
		}
		$order
	}

	## Each declared function's callees, found once a program.
	calls_of : KavaState.State,
	{
		index : KavaCostTypes.Index,
		bindings : KavaBindings.Bindings,
		flow : KavaCostTypes.ProgramFlow,
	} -> Dict(Str, List(Str))
	calls_of = |reader, { index, bindings, flow }| {
		var $callees = Dict.empty()
		for declared in reader.functions {
			$callees = $callees.insert(
				declared.name,
				callees_of(reader, { index, bindings, flow, declared }),
			)
		}
		$callees
	}

	## Each declared function and every function its calls reach.
	## Made once a program, by a walk from each function over the calls, each
	## function's callees found once.
	function_reaches : KavaState.State, Dict(Str, List(Str)) -> Dict(Str, Set(Str))
	function_reaches = |reader, calls| {
		var $reaches = Dict.empty()
		for declared in reader.functions {
			var $seen = Set.empty()
			var $waiting = calls.get(declared.name) ?? []
			while !$waiting.is_empty() {
				next = $waiting.last()
					?? crash "KavaCostSummaries.function_reaches: a waiting callee"
				$waiting = $waiting.drop_last(1)
				if !$seen.contains(next) {
					$seen = $seen.insert(next)
					$waiting = $waiting.concat(calls.get(next) ?? [])
				}
			}
			$reaches = $reaches.insert(declared.name, $seen)
		}
		$reaches
	}

	reached_by : Dict(Str, Set(Str)), Str -> Set(Str)
	reached_by = |reaches, name| reaches.get(name) ?? Set.empty()

	## The judging with each top-level function's summaries made, callees
	## first, so a caller's read finds its callees' summaries made: whether
	## it keeps, and holds, what each parameter is given, read with that
	## parameter's family alone (a top-level function captures no caller's
	## local).
	with_summaries : KavaCostTypes.Judging, Dict(Str, List(Str)) -> KavaCostTypes.Judging
	with_summaries = |judging, calls| {
		ordered = KavaCostSummaries.callee_first_functions(judging.reader, calls)
		var $judging = judging
		for declared in ordered {
			name = declared.name
			match $judging.flow.scopes.get(name) ?? [] {
				[scope] if $judging.flow.top_functions.contains(name) => {
					var $position = 0
					while $position < scope.parameters.len() {
						nothing = {
							arrays: Set.empty(),
							holders: Set.empty(),
							numbers: Set.empty(),
							guarded: Set.empty(),
						}
						kept = KavaCostGrowth.callee_keeps(
							$judging,
							{
								callee: name,
								position: $position,
								growth: nothing,
								visited: Set.empty(),
							},
						)
						held = KavaCostEscape.callee_holds(
							$judging,
							{
								callee: name,
								position: $position,
								members: Set.empty(),
								walked: Set.empty(),
								visited: Set.empty(),
							},
						)
						flow = $judging.flow
						at = $position.to_str()
						$judging = {
							..$judging,
							flow: {
								..flow,
								keeps: flow.keeps.insert("${name}@${at}", kept),
								holds: flow.holds.insert("${name}#${at}", held),
							},
						}
						$position = $position + 1
					}
				}
				_ => {}
			}
		}
		$judging
	}
}

## The names of the declared functions a body calls.
callees_of : KavaState.State,
{
	index : KavaCostTypes.Index,
	bindings : KavaBindings.Bindings,
	flow : KavaCostTypes.ProgramFlow,
	declared : KavaCostTypes.FunctionSpan,
} -> List(Str)
callees_of = |reader, { index, bindings, flow, declared }| {
	span = { first: declared.first, past: declared.past }
	var $names = []
	var $met = Set.empty()
	for met in KavaCostSyntax.uses_in(index, span) {
		is_called = KavaCostSyntax.is_call(reader, met)
		is_reached = is_called or KavaCostSyntax.is_value_use(reader, met)
		is_named = is_reached and index.declared.contains(met.name)
		key = KavaCostSyntax.name_key(reader, { bindings, at: met.index })
		is_callee = is_named and flow.functions.contains(key)
		if is_callee and !$met.contains(met.name) {
			$names = $names.append(met.name)
			$met = $met.insert(met.name)
		}
	}
	$names
}

## A function's cost inferred from its body: its dearest point, and that
## point described; or none, when it calls one with none.
inferred_summary : KavaCostTypes.Judging, KavaCostTypes.Span -> KavaCostTypes.Summary
inferred_summary = |judging, span| {
	repeats = KavaCostPoints.repeats_in(judging, span)
	var $degree = KavaCostTypes.constant
	var $why = ""
	for point in KavaCostPoints.points(judging, span) {
		match point.kind {
			Calls(name) => match KavaCostTypes.summary_of(judging, name) {
				Ok(Recursive(reached)) => {
					return Recursive(reached)
				}
				Ok(Unknown(unpriced)) => {
					return Unknown(unpriced)
				}
				_ => {}
			}
			Unpriced(unpriced) => {
				return Unknown(unpriced)
			}
			_ => {}
		}
		var $trips = KavaCostTypes.constant
		for repeat in repeats {
			if KavaCostTypes.is_within({ first: repeat.first, past: repeat.past }, point.index) {
				$trips = KavaCostTypes.plus($trips, repeat.trips)
			}
		}
		cost = KavaCostTypes.plus($trips, point.degree)
		if KavaCostTypes.is_past(cost, $degree) {
			$degree = cost
			$why = KavaCostTexts.point_text(judging, point)
		}
	}
	Inferred($degree, $why)
}
