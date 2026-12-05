## This module is the wasm lowering's pass over a code's places
## (wasm/roc/Lower.roc): the kinds on the stack at each place, the slots
## certainly assigned and what each holds, found by running each
## instruction's lowering (LowerInstructions) with its instructions dropped,
## and each refusal at its place (`walked_states`); and the walks a
## gathering pass found, kept for the last lowering where they are its own
## (`settled_states`).

import js.Bytecode
import js.Successors
import LowerTypes
import LowerStack
import LowerInstructions

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Low : LowerTypes.Low

Refusal : LowerTypes.Refusal

Settled : LowerTypes.Settled

State : LowerTypes.State

States : LowerTypes.States

StatesWalk : LowerTypes.StatesWalk

LowerWalk :: [].{

	## The codes whose signatures a walk that found `states` read: a lowering
	## reads another code's signature only at a `Call` of a `Function` and a
	## `CallMethod` of a `MethodOf` (`call_declaration`, `method_called` and
	## `instruction_lowered`'s `Call`), that kind under the arguments, and a
	## place's kinds are the same at every visit (`merged_state` keeps them), so
	## its state's are those the lowering met there.
	called_codes : Bytecode.Code, States -> List(U64)
	called_codes = |code, states| {
		var $callees = []
		var $at = 0
		while $at < states.len() {
			callee = match (LowerTypes.item_at(states, $at), LowerTypes.item_at(code.ops, $at)) {
				(Seen(state), Call({ count, .. })) if state.kinds.len() > count =>
					match state.kinds.get(state.kinds.len() - 1 - count) {
						Ok(Function(found)) => Ok(found)
						_ => Err(NoCallee)
					}
				(Seen(state), CallMethod({ site, .. })) if state.kinds.len() >= site.count + 2 =>
					match state.kinds.get(state.kinds.len() - 1 - site.count) {
						Ok(MethodOf(found)) => Ok(found)
						_ => Err(NoCallee)
					}
				_ => Err(NoCallee)
			}
			match callee {
				Ok(found) => {
					$callees = $callees.append(found)
				}
				Err(NoCallee) => {}
			}
			$at = $at + 1
		}
		$callees
	}

	## The states of a code's last lowering, as `states_of` finds them: its
	## walk in the pass that settled the signatures where that walk is the same
	## computation (`reads_kept`), and a walk of its own otherwise.
	settled_states : Context, { parameters : U64, settled : Settled } -> Try(States, Refusal)
	settled_states = |context, { parameters, settled }|
		match settled.walks.get(context.index) {
			Ok(Walked(walk)) if walk.clean and reads_kept(
				context,
				{ walk, settled },
			) => Ok(walk.states)
			_ => states_of(context, parameters)
		}

	## Whether the last lowering's walk of a code would take every step its
	## gathering walk took (`walk`, which passed by no refusal), and so find
	## its states. The two contexts differ in the signatures (resolved and made
	## `Integer`s, `integer_signatures`), the hints, the top-level constants'
	## kinds and `gathering`; each read of those is the same here:
	## - its own parameters, rested (`resting_kind`): a walk reads them as the
	##   first state's holds (`holds_of`, a number's for an `Integer` too) and
	##   as `integer_slots`, which makes a read, a write, a `++` or a `+=` of
	##   the slot (`plain_read`, `variable_written`, `update_slot`, `slot_sum`)
	##   answer an `Integer` where it answered a number, with the same holds and
	##   no refusal either way; a state's kinds are rested, and each place a run
	##   of its own, so no other instruction meets that `Integer`;
	## - the class constructors' parameters, rested (`instances` takes an
	##   `Integer` as a number);
	## - the results of the codes it calls (`called_codes`); a call reads their
	##   parameters only to make its arguments `Integer`s or numbers, which
	##   it then takes off, and in the check below;
	## - the top-level constants, the same (`constants_kept`);
	## - no pending site anywhere: none in what it reads and no empty array
	##   literal (the one maker of one, `array_made`), so `hint_items`, the
	##   hints (`item_kind`) and the pending exceptions of `array_made` and
	##   `item_fits` are never read;
	## - the checks a gathering walk skips (`gathering`): a `return`'s result
	##   and a call's arguments against the signature, each reading the kinds
	##   at its place alone, which a walk without a clash sets once, so each is
	##   tried once, at its state.
	## The bound and the rest of the context are the same in both.
	reads_kept : Context, { walk : StatesWalk, settled : Settled } -> Bool
	reads_kept = |context, { walk, settled }| {
		plain = context.scalar_sites.is_empty() and context.unchecked.is_empty()
		if !plain or !settled.constants_kept {
			return False
		}
		rested = |kinds| kinds.map(LowerStack.resting_kind)
		clear = |kinds| !kinds.any(LowerTypes.is_pending_kind)
		gathered_own = LowerTypes.item_at(settled.signatures, context.index).parameters
		own_kept = rested(gathered_own) == rested(context.signature.parameters)
			and clear(gathered_own)
		constructors_kept = context.classes.all(
			|class| {
				was = LowerTypes.item_at(settled.signatures, class.construct).parameters
				clear(was) and rested(was) == rested(
					LowerTypes.item_at(context.signatures, class.construct).parameters,
				)
			},
		)
		results_kept = called_codes(context.code, walk.states).all(
			|callee| {
				was = LowerTypes.item_at(settled.signatures, callee).result
				!LowerTypes.is_pending_kind(was) and was == LowerTypes.item_at(
					context.signatures,
					callee,
				).result
			},
		)
		empty_literal = context.code.ops.any(
			|instruction|
				match instruction {
					MakeArray(0) => True
					_ => False
				},
		)
		if !own_kept or !constructors_kept or !results_kept or empty_literal {
			return False
		}
		# Each `return` and call passes the last lowering's checks at its place's
		# state.
		states = walk.states
		var $at = 0
		while $at < states.len() {
			checked = match (
				LowerTypes.item_at(states, $at),
				LowerTypes.item_at(context.code.ops, $at),
			) {
				(Seen(state), Return) | (Seen(state), Call(_)) | (Seen(state), CallMethod(_)) =>
					successors(context, { at: $at, state }).is_ok()
				_ => True
			}
			if !checked {
				return False
			}
			$at = $at + 1
		}
		True
	}

	## The state at each place of the code, or the first refusal: a worklist
	## over the places until no state changes.
	states_of : Context, U64 -> Try(States, Refusal)
	states_of = |context, parameters| walked_states(context, parameters).map_ok(|walk| walk.states)

	## `states_of`'s walk, and whether it passed by no refusal: while the
	## signatures are gathered a refused instruction or a clash ends its way
	## and the walk goes on (`clean` false); otherwise either ends the walk.
	walked_states : Context, U64 -> Try(StatesWalk, Refusal)
	walked_states = |context, parameters| {
		size = context.code.ops.len()
		frame = context.code.frame_size
		var $assigned = List.repeat(False, frame)
		var $holds = List.repeat(Unset, frame)
		for slot in 0..<parameters {
			if slot < frame {
				$assigned = LowerTypes.item_set($assigned, { index: slot, replacement: True })
				held = match context.signature.parameters.get(slot) {
					Ok(kind) =>
						match LowerTypes.holds_of(kind) {
							Holding(found) => found
							NotHeld => HoldsNumber
						}
					Err(_) => HoldsNumber
				}
				$holds = LowerTypes.item_set($holds, { index: slot, replacement: held })
			}
		}
		var $states = List.repeat(Unseen, size)
		if size == 0 {
			return Ok({ states: $states, clean: True })
		}
		var $clean = True
		first = Seen({ kinds: [], assigned: $assigned, holds: $holds })
		$states = LowerTypes.item_set($states, { index: 0, replacement: first })
		var $work = [0]
		# Each pass of a place can only take slots out of its assigned ones and
		# give a slot that held nothing a kind, so the work ends; the bound is
		# that many passes over every place. A while loop counts them, not a
		# `for` over a range, whose every step cost the dev build thousands of
		# instructions, one a place visited.
		bound = size * (2 * frame + 2) + 1
		var $passes = 0
		while $passes < bound {
			$passes = $passes + 1
			match $work.last() {
				Err(_) => return Ok({ states: $states, clean: $clean })
				Ok(at) => {
					$work = $work.drop_last(1)
					state = LowerStack.state_at($states, at)
					# While signatures are gathered, a refused instruction ends its
					# way and the rest of the code is still walked, so a kind the
					# next pass corrects never hides the calls past it.
					nexts = match successors(context, { at, state }) {
						Ok(found) => found
						Err(_) if context.gathering => {
							$clean = False
							[]
						}
						Err(why) => return Err({ at, why })
					}
					for next in nexts {
						if next.to >= size {
							return Err({ at, why: "code that runs past its end" })
						}
						merged = merged_state(LowerTypes.item_at($states, next.to), next.state)
						match merged {
							Same => {}
							Changed(made) => {
								$states = LowerTypes.item_set(
									$states,
									{ index: next.to, replacement: Seen(made) },
								)
								$work = $work.append(next.to)
							}
							Clash(_) if context.gathering => {
								$clean = False
							}
							Clash(why) => return Err({ at: next.to, why })
						}
					}
				}
			}
		}
		Ok({ states: $states, clean: $clean })
	}

	## A state arriving at a place merged with what the place had: the slots
	## assigned on both ways, each slot's kind from either, and the same kinds
	## on the stack, or a clash and why.
	merged_state : [Unseen, Seen(State)], State -> [Same, Changed(State), Clash(Str)]
	merged_state = |old, arriving_integers| match old {
		Unseen => Changed(arriving_integers)
		Seen(seen) =>
			if seen.kinds != arriving_integers.kinds {
				Clash("values of different kinds meeting at one place")
			} else {
				# A read first, so a meeting that changes nothing (most of them, a
				# loop's head met again) copies neither of a large frame's lists.
				var $changes = False
				for slot in 0..<seen.assigned.len() {
					had = LowerTypes.item_at(seen.holds, slot)
					held = LowerTypes.item_at(arriving_integers.holds, slot)
					if had != Unset and held != Unset and held != had {
						return Clash(LowerTypes.mixed_said(had, held))
					}
					dropped = LowerTypes.item_at(seen.assigned, slot) and !LowerTypes.item_at(
						arriving_integers.assigned,
						slot,
					)
					if dropped or (had == Unset and held != Unset) {
						$changes = True
					}
				}
				if !$changes {
					Same
				} else {
					var $merged = seen.assigned
					var $holds = seen.holds
					for slot in 0..<seen.assigned.len() {
						both = LowerTypes.item_at(seen.assigned, slot) and LowerTypes.item_at(
							arriving_integers.assigned,
							slot,
						)
						$merged = LowerTypes.item_set($merged, { index: slot, replacement: both })
						if LowerTypes.item_at(seen.holds, slot) == Unset {
							held = LowerTypes.item_at(arriving_integers.holds, slot)
							$holds = LowerTypes.item_set($holds, { index: slot, replacement: held })
						}
					}
					Changed({
						kinds: seen.kinds,
						assigned: $merged,
						holds: $holds,
					})
				}
			}
	}

	## The places an instruction goes on to, each with the state there.
	successors : Context, { at : U64, state : State } -> Try(List({ to : U64, state : State }), Str)
	successors = |context, { at, state }| {
		layout = {
			frame: context.code.frame_size,
			texts: 0,
			routines: context.routines,
			integers: 0,
			scalars: Unplaced,
		}
		low = LowerStack.run_start(state, { layout, out: [] })
		instruction = LowerTypes.item_at(context.code.ops, at)
		match instruction {
			Jump(_) | Loop(_) =>
				match Successors.of(instruction, at) {
					Jumps(to) | Loops(At(to)) => Ok([{ to, state }])
					Loops(BeforeStart) => Err("a jump before the code's start")
					Falls | Branches(_) | Steps(_) | Guards(_) | Returns | Throws | Faults =>
						crash "LowerWalk.successors: a Jump or a Loop goes"
				}
			JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) | JumpIfSame(_) | IterNext(_) =>
				match Successors.of(instruction, at) {
					Branches(target) | Steps(target) =>
						branch_successors(context, { low, instruction, at, target, state })
					Falls | Jumps(_) | Loops(_) | Guards(_) | Returns | Throws | Faults =>
						crash "LowerWalk.successors: a conditional jump branches"
				}
			Return | Finish => {
				_ = LowerInstructions.instruction_lowered(context, { at, instruction, low })?
				Ok([])
			}
			_ => {
				after = LowerInstructions.instruction_lowered(context, { at, instruction, low })?
				# A place's kinds are those its run starts with, where every
				# `Integer` rests as a number (`settled_run`), so two ways that meet
				# there hold the same kinds.
				kinds = after.stack_entries.map(|entry| LowerStack.resting_kind(entry.kind))
				Ok([{ to: at + 1, state: { kinds, assigned: after.assigned, holds: after.holds } }])
			}
		}
	}

	## A conditional jump's two ways: its target, with the kinds the jump
	## keeps, and the next place, with those that fall through.
	branch_successors : Context,
	{
		low : Low,
		instruction : Bytecode.Op,
		at : U64,
		target : U64,
		state : State,
	} -> Try(List({ to : U64, state : State }), Str)
	branch_successors = |context, { low, instruction, at, target, state }| {
		jumped = LowerInstructions.jump_lowered(context, { low, instruction })?
		Ok([
			{ to: target, state: { ..state, kinds: jumped.taken_kinds } },
			{ to: at + 1, state: { ..state, kinds: jumped.fall_kinds } },
		])
	}
}
