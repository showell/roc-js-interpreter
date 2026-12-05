## This module is the wasm lowering's branch-free `if`s
## (wasm/roc/Lower.roc): an `if` whose arms only set a slot from leaves
## that can't trap or allocate is found (`branch_free_tests`) and lowered
## as a `select` with no branch (`branch_free_lowered`).

import Arrays
import LowerTypes
import LowerStack
import LowerTraps
import LowerLoops
import LowerInstructions

## The lowering's types, each in its one home, LowerTypes.roc.
BranchFree : LowerTypes.BranchFree

Context : LowerTypes.Context

FreeOperand : LowerTypes.FreeOperand

Low : LowerTypes.Low

Settled : LowerTypes.Settled

States : LowerTypes.States

LowerBranchFree :: [].{

	## The `if`s of a code whose test is a value `a` and then `&&` of reads on
	## the allow-list (`free_operand`), and whose one statement steps an
	## `Integer` local by 1: `a`, then before each read a `SkipIfFalsy` to the
	## next jump or a `JumpIfFalse` past the step, the last `JumpIfFalse`, the
	## `UpdateLocal` and its `Pop`. `a` is a boolean alone on the stack, made by
	## reads with no effect (loads, literals, operators, items, `.length`), and
	## no jump from elsewhere lands inside. Any other `if` keeps its branches.
	## Each `JumpIfFalse(2)` reads back over its statement once.
	branch_free_tests : Context, States -> List(BranchFree)
	branch_free_tests = |context, states| {
		ops = context.code.ops
		var $landed = Dict.empty()
		for target in LowerLoops.jump_targets(ops) {
			# Taken out before it grows (QUADRATIC.md's class B).
			earlier = $landed.get(target) ?? []
			$landed = $landed.insert(target, [])
			$landed = $landed.insert(target, earlier.append(target))
		}
		landed = $landed
		var $found = []
		var $at = 0
		count = ops.len()
		while $at + 2 < count {
			match (
				LowerTypes.item_at(ops, $at),
				LowerTypes.item_at(ops, $at + 1),
				LowerTypes.item_at(ops, $at + 2),
			) {
				(
					JumpIfFalse(2),
					UpdateLocal({ slot, step }),
					Pop,
				) if step.delta == 1.0 or step.delta == -1.0 =>
					if LowerStack.slot_use(
						context,
						slot,
					) == Plain and context.integer_slots.contains(slot) {
						made = branch_free_test(
							context,
							{
								states,
								landed,
								jump: $at,
								counter: slot,
							},
						)
						match made {
							Ok(test) => {
								$found = $found.append(test)
							}
							Err(NotFree) => {}
						}
					}
				_ => {}
			}
			$at = $at + 1
		}
		$found
	}

	## The branch-free `if` whose `JumpIfFalse(2)` is at `jump`, read back from
	## it, or `NotFree`.
	branch_free_test : Context,
	{
		states : States,
		landed : Dict(U64, List(U64)),
		jump : U64,
		counter : U64,
	} -> Try(BranchFree, [NotFree])
	branch_free_test = |context, { states, landed, jump, counter }| {
		ops = context.code.ops
		var $operands = []
		var $jumps = [jump]
		# Where the test's `SkipIfFalsy`s land: each on the next jump.
		var $own = []
		var $next = jump
		var $more = True
		while $more {
			match free_operand(context, { states, end: $next }) {
				Ok({ operand, start }) if start >= 1 =>
					match ops.get(start - 1) {
						# Read back, so each goes before those found.
						Ok(SkipIfFalsy(skip)) if start + skip == $next => {
							$operands = [operand].concat($operands)
							$jumps = $jumps.append(start - 1)
							$own = $own.append($next)
							$next = start - 1
						}
						# Or a test's own jump past the step.
						Ok(JumpIfFalse(skip)) if start + skip == jump + 3 => {
							$operands = [operand].concat($operands)
							$jumps = $jumps.append(start - 1)
							$next = start - 1
						}
						_ => {
							$more = False
						}
					}
				_ => {
					$more = False
				}
			}
		}
		first = $next
		last = jump + 2
		# `a` reads alone too: back from the first jump to the statement's start,
		# where the stack is empty, each instruction a read with no effect, and
		# no jump landing between.
		var $start = first
		var $reading = True
		while $reading and $start > 0 {
			empty = match states.get($start) {
				Ok(Seen(seen)) => seen.kinds.is_empty()
				_ => False
			}
			if empty {
				$reading = False
			} else {
				$start = $start - 1
				read_alone = match LowerTypes.item_at(ops, $start) {
					LoadLocal(_) | PushNumber(_) | PushBoolean(_) | GetIndex(_) => True
					Binary(_, _) | Unary(_, _) | GetProperty("length", _) => True
					_ => False
				}
				landed_inside = $start + 1 < first and landed.get($start + 1).is_ok()
				if !read_alone or landed_inside {
					return Err(NotFree)
				}
			}
		}
		alone = match states.get(first) {
			Ok(Seen(seen)) => seen.kinds == [Boolean]
			_ => False
		}
		# Past the first, a place is landed on by the test's own jumps alone.
		own = Set.from_list($own)
		var $foreign = False
		for at in (first + 1)..<(last + 1) {
			expected = if own.contains(at) {
				1
			} else {
				0
			}
			if (landed.get(at) ?? []).len() != expected {
				$foreign = True
			}
		}
		if !alone or $foreign {
			return Err(NotFree)
		}
		Ok({
			first,
			last,
			jumps: $jumps,
			operands: $operands,
			counter,
			step_at: jump + 1,
			step: LowerTypes.item_at(ops, jump + 1),
		})
	}

	## The read on the allow-list whose instructions end just before `end`, and
	## the place it starts, or `NotFree`.
	free_operand : Context,
	{
		states : States,
		end : U64,
	} -> Try({ operand : FreeOperand, start : U64 }, [NotFree])
	free_operand = |context, { states, end }| {
		ops = context.code.ops
		at = |back| if end >= back {
			ops.get(end - back)
		} else {
			Err(OutOfBounds)
		}
		holds_at = |slot, place|
			match states.get(place) {
				Ok(Seen(seen)) => seen.holds.get(slot) ?? Unset
				_ => Unset
			}
		plain = |slot| LowerStack.slot_use(context, slot) == Plain
		integer = |slot| plain(slot) and context.integer_slots.contains(slot)
		leaf = |instruction|
			match instruction {
				Ok(LoadLocal(slot)) if integer(slot) => Ok(Slot(slot))
				Ok(PushNumber(x)) if LowerLoops.is_safe_whole(x) =>
					match x.to_i64_try() {
						Ok(whole) => Ok(Whole(whole))
						Err(_) => Err(NotFree)
					}
				_ => Err(NotFree)
			}
		match (
			at(3),
			at(2),
			at(1),
		) {
			(
				Ok(LoadLocal(array)),
				Ok(LoadLocal(index)),
				Ok(GetIndex(site)),
			) if plain(array) and integer(index) =>
				if holds_at(array, end - 3) == HoldsArray(Settled(Boolean)) {
					Ok({ operand: Item({ array, index, site }), start: end - 3 })
				} else {
					Err(NotFree)
				}
			(
				left,
				right,
				Ok(Binary(operator, _)),
			) if LowerInstructions.is_comparison(operator) =>
				match (leaf(left), leaf(right)) {
					(Ok(one), Ok(other)) =>
						Ok({
							operand: Compared({ left: one, right: other, operator }),
							start: end - 3,
						})
					_ => Err(NotFree)
				}
			(
				_,
				_,
				Ok(LoadLocal(slot)),
			) if plain(slot) and holds_at(slot, end - 1) == HoldsBoolean =>
				Ok({ operand: Flag(slot), start: end - 1 })
			_ => Err(NotFree)
		}
	}

	## Where a branch-free test's item read outside its array loads from: byte
	## 0, in the memory's first page, which every module has, and before the
	## constants, which start at 8 (README.md, "Memory"). Nothing is written
	## there, and what is read is and-ed with a test of 0.
	free_scratch_address : I32
	free_scratch_address = 0

	## A branch-free `if`'s code, from its first jump, `a` on the stack, to its
	## step's end: the test made an `i32` in `a`'s local, each read after `a`
	## and-ed into it, and the counter stepped by it. An item's read outside its
	## array still traps, with checked mode's message, where the test would have
	## read it: when every read before it was true. An index outside the array
	## loads from `free_scratch_address` instead, whatever room the array has,
	## and the test is 0 then. The step's range trap is the step's, after it:
	## the counter passes its range only where the step would have run.
	branch_free_lowered : Context, { low : Low, test : BranchFree } -> Low
	branch_free_lowered = |context, { low, test }| {
		ready = LowerStack.spill(low)
		tested = LowerStack.depth_local(ready, { depth: 0, kind: Boolean })
		inside = LowerStack.depth_local(ready, { depth: 1, kind: Boolean })
		and_in = [LocalGet(tested), I32And, LocalSet(tested)]
		leaf_code = |side|
			match side {
				Slot(slot) => LocalGet(slot)
				Whole(whole) => I64Const(whole)
			}
		var $out = ready.out
		rest = { ..ready, out: [] }
		for operand in test.operands {
			code = match operand {
				Flag(slot) => [LocalGet(slot)].concat(and_in)
				Compared({ left, right, operator }) => {
					compared = match operator {
						Less => I64LtS
						LessOrEqual => I64LeS
						Greater => I64GtS
						GreaterOrEqual => I64GeS
						StrictEqual => I64Eq
						_ => I64Ne
					}
					[leaf_code(left), leaf_code(right), compared].concat(and_in)
				}
				Item({ array, index, site }) => {
					bounds = [
						LocalGet(index),
						LocalGet(array),
						I32WrapI64,
						I64Load(Arrays.length_place),
						I64LtU,
						LocalSet(inside),
					]
					trapped = match LowerTraps.traps_at(
						context,
						site,
					).find_first(|each| each.kind == Indexed) {
						Ok(found) =>
							List.join([
								[
									LocalGet(tested),
									LocalGet(inside),
									I32Eqz,
									I32And,
									If(Empty),
								],
								LowerTraps.trap_call_instructions(
									context,
									{ low: rest, message: found.overflow },
								),
								[End],
							])
						Err(_) => []
					}
					List.join([
						bounds,
						trapped,
						[
							LocalGet(array),
							I32WrapI64,
							I32Load(Arrays.items_place),
							LocalGet(index),
							I32WrapI64,
							I32Add,
							I32Const(free_scratch_address),
							LocalGet(inside),
							Select,
						],
						Arrays.item_load_instructions(Boolean),
						and_in,
					])
				}
			}
			$out = $out.concat(code)
		}
		stepped = match test.step {
			UpdateLocal({ step, .. }) if step.delta < 0.0 => I64Sub
			_ => I64Add
		}
		$out = $out.concat([
			LocalGet(test.counter),
			LocalGet(tested),
			I64ExtendI32U,
			stepped,
			LocalSet(test.counter),
		])
		done = { ..rest, stack_entries: [], out: $out }
		trap = LowerTraps.trap_of(context, test.step)
		bounded = match trap {
			Ok(found) => found.scalar == Whole64 and context.bounded_steps.contains(test.step_at)
			Err(_) => False
		}
		if bounded {
			done
		} else {
			LowerTraps.range_guarded(context, { low: done, trap, instruction: test.step })
		}
	}
}
