## This module holds the ownership rules (KavaOwnership.roc) on a name: the
## variable it stands for, and a use of it, a new value given it, or its
## declaration, each judged by how the variable is held; and the fault the
## rules give at a place (`fault_at`), which every part refuses with.
import js.Ast
import js.Lexer
import KavaOwnershipTypes
import KavaOwnershipPaths

KavaOwnershipNames :: [].{

	## A refusal at a place in the program's text.
	fault_at : Ast.Where, Str -> Lexer.Fault
	fault_at = |at, why| {
		why: why,
		line: at.line,
		column: at.column,
	}

	variable_of : KavaOwnershipTypes.Walk, Ast.Slot -> Try(KavaOwnershipTypes.Variable, [Unplaced])
	variable_of = |walk, slot| match slot {
		Local({ hops, index }) => {
			count = walk.scopes.len()
			if hops < count {
				why = "KavaOwnershipNames.variable_of: a local's scope is among the walk's"
				serial = walk.scopes.get(count - 1 - hops) ?? crash why
				Ok({ scope: serial, index: index })
			} else {
				Err(Unplaced)
			}
		}
		_ => Err(Unplaced)
	}

	## The hold an argument at `at` was written with.
	argument_hold : KavaOwnershipTypes.Walk, Ast.Where -> KavaOwnershipTypes.Hold
	argument_hold = |walk, at| {
		is_here = |fact| KavaOwnershipTypes.is_place(at, { line: fact.line, column: fact.column })
		match walk.facts.arguments.find_first(is_here) {
			Ok(fact) => fact.hold
			Err(NotFound) => Shared
		}
	}

	spent_why : Str, KavaOwnershipTypes.Status -> Try({}, Str)
	spent_why = |name, status| match status {
		Live => Ok({})
		Spent(line) => Err("`${name}` is spent: it was handed over at line ${line.to_str()}")
		MaybeSpent(line) => {
			handed = "it was handed over at line ${line.to_str()}"
			Err("`${name}` may be spent here: ${handed} on a way that reaches here")
		}
	}

	## A name read in its handling: the flow after, or why the rules refuse
	## it.
	name_used : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
		handling : KavaOwnershipTypes.Handling,
	},
	KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	name_used = |used, flow| {
		{ name, slot, at, handling } = used
		walk = flow.walk
		named = "`${name}`"
		refused = |why| Err(KavaOwnershipNames.fault_at(at, why))
		variable = match KavaOwnershipNames.variable_of(walk, slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(flow)
		}
		match KavaOwnershipPaths.tracked_of(flow.path, variable) {
			Err(NotFound) =>
				if handling == Handed {
					tracked = {
						variable: variable,
						name: name,
						mode: Plain,
						status: Live,
						owner: walk.function,
						shape: Untyped,
					}
					Ok(KavaOwnershipPaths.spend(flow, { tracked, line: at.line }))
				} else {
					Ok(flow)
				}
			Ok(tracked) => {
				is_outer = tracked.owner != walk.function
				if !is_outer {
					match KavaOwnershipNames.spent_why(name, tracked.status) {
						Ok({}) => {}
						Err(why) => {
							return refused(why)
						}
					}
				}
				hand_or_lend = "hand it over (`own ${name}`) or lend it (`lent ${name}`)"
				shares = "${named} is owned, and this use would share it: ${hand_or_lend}"
				lent_change = "${named} is lent for change (`inout`)"
				no_loan = "a closure can't take a loan"
				belongs = "${named} belongs to the closure that took it, which may run again"
				closure_hands = "${belongs}: it can't be handed over there"
				match (tracked.mode, handling) {
					(Plain, Handed) if !is_outer => Ok(
						KavaOwnershipPaths.spend(flow, { tracked, line: at.line }),
					)
					(Plain, _) => Ok(flow)
					(InOut, _) if is_outer => refused("${lent_change}, and ${no_loan}")
					(LentParameter, _) if is_outer => refused("${named} is lent, and ${no_loan}")
					(InOut, Moved) => refused("${lent_change}: it can't be handed over")
					(InOut, Handed) => refused("${lent_change}: it can't be handed over")
					(InOut, Kept) => refused("${lent_change}, and this use would share it")
					(InOut, _) => Ok(flow)
					(LentParameter, Moved) => refused("${named} is lent: it can't be handed over")
					(LentParameter, Handed) => refused("${named} is lent: it can't be handed over")
					(
						LentParameter,
						LentForChange,
					) => refused("${named} is lent: it can't be lent for change")
					(LentParameter, Kept) => refused("${named} is lent, and this use would keep it")
					(LentParameter, _) => Ok(flow)
					(Part(container), _) if is_outer => {
						refused("${named} is an item lent by `${container.name}`, and ${no_loan}")
					}
					(
						Part(container),
						Kept,
					) => refused(KavaOwnershipNames.item_kept(name, container.name))
					(
						Part(container),
						Moved,
					) => refused(KavaOwnershipNames.item_kept(name, container.name))
					(
						Part(container),
						Handed,
					) => refused(KavaOwnershipNames.item_kept(name, container.name))
					(Part(_), _) => Ok(flow)
					(_, Kept) => refused(shares)
					(_, Moved) if is_outer => refused(closure_hands)
					(_, Handed) if is_outer => refused(closure_hands)
					(_, _) if is_outer => {
						gathered = flow.gathered
						captured = if gathered.captured.contains(variable) {
							gathered.captured
						} else {
							gathered.captured.append(variable)
						}
						Ok({ ..flow, gathered: { ..gathered, captured: captured } })
					}
					(_, Moved) => {
						spent = KavaOwnershipPaths.spend(flow, { tracked, line: at.line })
						gathered = spent.gathered
						moves = gathered.moves.append(KavaOwnershipTypes.place_of(at))
						Ok({ ..spent, gathered: { ..gathered, moves: moves } })
					}
					(_, Handed) => Ok(KavaOwnershipPaths.spend(flow, { tracked, line: at.line }))
					(_, _) => Ok(flow)
				}
			}
		}
	}

	## Why a use that would keep a loop's or a callback's item is refused,
	## with the fix.
	item_kept : Str, Str -> Str
	item_kept = |name, container| {
		kept = "`${name}` is an item lent by `${container}`, and this use would keep it"
		"${kept}: use it in place, or take it out of `${container}` (`${container}.take(...)`)"
	}

	## A name given a new value: refused for an owned `const` and an `inout`
	## parameter, and otherwise live again.
	name_assigned : {
		name : Str,
		slot : Ast.Slot,
		at : Ast.Where,
	},
	KavaOwnershipTypes.Flow -> Try(KavaOwnershipTypes.Flow, Lexer.Fault)
	name_assigned = |assigned, flow| {
		variable = match KavaOwnershipNames.variable_of(flow.walk, assigned.slot) {
			Ok(found) => found
			Err(Unplaced) => return Ok(flow)
		}
		named = "`${assigned.name}`"
		match KavaOwnershipPaths.tracked_of(flow.path, variable) {
			Ok(tracked) =>
				match tracked.mode {
					OwnedConst => {
						why = "${named} is an owned `const`: it can't be given a new value"
						Err(KavaOwnershipNames.fault_at(assigned.at, why))
					}
					InOut => {
						lost = "a new value wouldn't reach the caller, so change it in place"
						why = "${named} is lent for change (`inout`): ${lost}"
						Err(KavaOwnershipNames.fault_at(assigned.at, why))
					}
					_ => Ok(
						KavaOwnershipPaths.with_path(
							flow,
							KavaOwnershipPaths.renew(flow.path, variable),
						),
					)
				}
			Err(NotFound) => Ok(flow)
		}
	}

	## The flow with the variable of a name tracked from here with `mode`,
	## live.
	declared_in : {
		name : Str,
		slot : Ast.Slot,
		mode : KavaOwnershipTypes.Mode,
		shape : KavaOwnershipTypes.Typing,
	},
	KavaOwnershipTypes.Flow -> KavaOwnershipTypes.Flow
	declared_in = |declaring, flow| match KavaOwnershipNames.variable_of(
		flow.walk,
		declaring.slot,
	) {
		Ok(variable) => {
			tracked = {
				variable: variable,
				name: declaring.name,
				mode: declaring.mode,
				status: Live,
				owner: flow.walk.function,
				shape: declaring.shape,
			}
			KavaOwnershipPaths.with_path(flow, KavaOwnershipPaths.with_tracked(flow.path, tracked))
		}
		Err(Unplaced) => flow
	}

	## The owned variable an assignment's name stands for, when it is one of
	## the walk's own function.
	owned_variable : Ast.Slot,
	KavaOwnershipTypes.Flow -> Try(
		KavaOwnershipTypes.Variable,
		[NotOwned],
	)
	owned_variable = |slot, flow| match KavaOwnershipNames.variable_of(flow.walk, slot) {
		Ok(variable) =>
			match KavaOwnershipPaths.tracked_of(flow.path, variable) {
				Ok(tracked) => {
					is_owned = tracked.mode == Owned or tracked.mode == OwnedConst
					if is_owned and tracked.owner == flow.walk.function {
						Ok(variable)
					} else {
						Err(NotOwned)
					}
				}
				Err(NotFound) => Err(NotOwned)
			}
		Err(Unplaced) => Err(NotOwned)
	}

	with_append : KavaOwnershipTypes.Flow, KavaOwnershipTypes.Append -> KavaOwnershipTypes.Flow
	with_append = |flow, made| {
		gathered = flow.gathered
		if gathered.appends.contains(made) {
			flow
		} else {
			{ ..flow, gathered: { ..gathered, appends: gathered.appends.append(made) } }
		}
	}
}
