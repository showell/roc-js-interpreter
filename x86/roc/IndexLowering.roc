## This module lowers an array's commonest reads and writes in line: its
## `length` (`length_items`), an item read (`item_read_items`) and an item
## written in place (`item_write_items`). Each tests in line what isn't
## known before the program runs (the receiver an array, the index a whole
## number inside the array) and does the work with a load or a store; when a
## test fails it calls the runtime's routine, which does everything else
## (a string, an object, an append, `undefined` past the end, node's
## TypeError of `undefined` or `null`), so the answer is the routine's
## either way.
##
## It stands apart from Lowering because the three share their tests and
## none of them needs the walk: Lowering's dispatch hands each its site, the
## places and the kinds, and the routine's call for the slow way.
##
## **AN INDEX CHECKED ONCE IN A STRAIGHT RUN IS NOT CHECKED AGAIN.** The
## walk carries a `Checked` along a straight run of instructions
## (`checked_after`): where each place of the bytecode's stack came from (a
## variable's slot, by `LoadLocal`, or anything else), and what an item read
## of an array of numbers (`Numbers`) has proved, whose slow way stops the
## program, so after it the fast way's tests held: the index's slot holds a
## whole number, and it is below the length of the array in the receiver's
## slot. A later read or write of an array of numbers whose receiver and
## index came from those same slots (`checks_for`) skips the tests already
## proved. The rule is kept conservative: what was proved is forgotten
## wholly at any place two ways reach (a jump's target that another jump or
## the instruction before also reaches, a loop's head); at a place one jump
## alone reaches, nothing falling to it, what that jump's way proved of the
## slots holds (`proofs_at_target`), as the `else` of an `if` keeps what was
## proved before the test,
## at every instruction but a few that change no variable but the one they
## name and no array's length but by growing it (a push of a number, text, a
## boxed variable's value or a copy; a load of a slot; a store or set of a
## slot, which forgets that slot; `Pop` and `JumpIfFalse`; `+ - * /` and the
## orderings of two known numbers; and an item read or write of an array of
## numbers, whose slow way stops or appends; and a known array's or string's
## `length`, so a counter tested against `a.length` keeps the slot it was
## loaded from, which the ordering narrows), so a call, a method (`push`,
## `pop`, `splice`) and any instruction that makes code run are among those
## that forget it. A length only grows between, so an index below it stays
## below it. Besides an item read, a test proves it: `i < a.length` (or
## `a.length > i`) fused with its `JumpIfFalse`, `i` an `Integer` of no
## negative value, proves `(a, i)` on the way that falls past the jump, as
## a loop's own condition does for its body, and nothing on the jump's way
## (`fall_through_checks`). x86/tests/loop-bounds.js holds it to node.
##
## **A LOOP'S COUNTER IS KNOWN TO HOLD NO FRACTION.** A slot's whole-number
## proof means it holds no fraction: a whole number, or an infinity or a
## NaN, which the range test still sends to the slow way (`cvttsd2si` makes
## either `0x8000000000000000`, at or past any length), so the whole-number
## test can be skipped where it holds and the range test kept. Besides an
## item read, a store or set of a slot proves it from what is stored: a
## whole number literal, a slot already proved, or `+`, `-` or `*` of two
## such known numbers, which overflow to an infinity or a NaN but never to
## a fraction. At a loop's head that only the instruction before falls to
## (no jump comes to it from ahead), the walk takes the slots proved there
## to hold no fraction on every way round (`at_loop_head`) and checks the
## guess at each jump back: a slot one doesn't prove (`unkept_at_back`) is
## doubted, and the function is lowered again without it, as a loop's kinds
## are widened. Nothing but those proofs passes the head. So `let i = 0`
## then `i = i + 1` in a loop proves `i` all through the loop, and `a[i]`
## skips the whole-number test, overflow included, with no guard.
##
## **A `for ... of` OVER AN ARRAY STEPS IN LINE.** A walk's step
## (`IterNext`) is otherwise `runtime_next_item`'s, which tells an array from
## a Map, a Set and an iterator as the program runs. When the walk's slot
## holds a known array (`walk_step_items`), the step is in line: the place,
## a whole number the walk keeps in the slot after the array's, made an
## integer; the walk's end when it is not below the array's length, read
## anew at each step, so items pushed during the walk are walked, as in
## node; else the item loaded, and the place one more. The item of an array
## of numbers is a known number, and the walk only reads it, so walking one
## keeps it an array of numbers (Lowering's `numbers_escaping`).
## x86/tests/array-walks.js holds walks of both kinds of array, empty ones
## and one that grows as it is walked to node.
import js.Ast
import js.Bytecode
import Assembly
import Boxing
import Emit
import HeapElementKinds
import LoweringBasics
import RawArrays
import Remarks
import RuntimeBuilders
import X86

IndexLowering :: [].{

	## What a straight run has proved of its index checks, the header's rule:
	## each stack place's origin, bottom first, the slots proved to hold whole
	## numbers, and the (array, index) slots proved in range.
	Checked : {
		origins : List(IndexLowering.Origin),
		whole_slots : List(U64),
		slots_in_range : List((U64, U64)),
		# The lengths the code's unrolled walks read at, for its whole walk
		# (`with_fixed`): a constant index below one is in range.
		fixed : List(LoweringBasics.FixedLength),
	}

	## Where a stack place came from: a variable's slot (`LoadLocal`), a
	## number literal (`PushNumber`), a boxed variable (`LoadBoxed`, which
	## holds a known number for good when `KnownFunctions.constant_numbers`
	## says so), an arithmetic step that keeps whole numbers whole, the
	## `length` of a known array or string in a slot (`Length`), or anything
	## else.
	Origin : [
		Local(U64),
		Length(U64),
		Literal(F64),
		Boxed(U64),
		Whole,
		Other,
	]

	## What an index's checks may skip.
	Checks : { whole : Bool, in_range : Bool }

	## A `for ... of` step over the known array in `slot` (the header's
	## rule): the next item stored at `stored` and the place in `slot + 1`
	## moved on, or a jump to `exit` past the last item. The item is read as
	## its array is `laid`: a boxed value as it is (`Boxed`), or a raw item by
	## its layout's lowering (`Raw`, RawArrays' `valued` at its place), the
	## same read an item read in line makes.
	walk_step_items : {
		slot : U64,
		stored : X86.Mem,
		exit : Str,
		laid : [Boxed, Raw(RawArrays.RawLowering)],
	} -> List(Assembly.Statement)
	walk_step_items = |{ slot, stored, exit, laid }| {
		item_read =
			match laid {
				Boxed => [
					Emit.shl(Rcx, 3),
					Emit.plus(R8, Rcx),
					Emit.load(Rax, Emit.mem(R8, 0)),
				]
				Raw(lowering) => (lowering.valued)(RawArrays.indexed_place(lowering.layout))
			}
		place = LoweringBasics.slot_place(slot + 1)
		[Emit.load(Rdi, LoweringBasics.slot_place(slot))]
			.concat(RuntimeBuilders.unboxed_items(Rdi))
			.concat([
				Instruction(MovsdLoad({ to: Xmm0, from: place })),
				Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
				Emit.load(Rdx, Emit.mem(Rdi, 0)),
				Emit.cmp(Rcx, Rdx),
				Emit.jcc(Ae, exit),
				Emit.lea(Rsi, Emit.mem(Rcx, 1)),
				Instruction(Cvtsi2sd({ to: Xmm0, from: Rsi })),
				Instruction(MovsdStore({ to: place, from: Xmm0 })),
				Emit.load(R8, Emit.mem(Rdi, 16)),
			])
			.concat(item_read)
			.append(Emit.store(stored, Rax))
	}

	## Nothing proved, the stack `depth` places deep.
	nothing_proved : U64 -> IndexLowering.Checked
	nothing_proved = |depth| {
		origins: List.repeat(Other, depth),
		whole_slots: [],
		slots_in_range: [],
		fixed: [],
	}

	## What a run proved, with the code's unrolled walks' lengths, which hold
	## at every place of it (LoweringBasics' `FixedLength`).
	with_fixed : IndexLowering.Checked, List(LoweringBasics.FixedLength) -> IndexLowering.Checked
	with_fixed = |checked, fixed| { ..checked, fixed }

	## What one jump's way proved, at its target with the stack `depth`
	## places deep: the slots' proofs, not the stack places' origins.
	proofs_at_target : IndexLowering.Checked, U64 -> IndexLowering.Checked
	proofs_at_target = |proved, depth| {
		..IndexLowering.nothing_proved(depth),
		whole_slots: proved.whole_slots,
		slots_in_range: proved.slots_in_range,
	}

	## What a loop's head starts with, given what falls to it: the slots
	## proved to hold no fraction, less those `doubted` (some way back to the
	## head didn't keep them so); nothing else.
	at_loop_head : IndexLowering.Checked,
	{
		doubted : List(U64),
		depth : U64,
	} -> IndexLowering.Checked
	at_loop_head = |arriving, { doubted, depth }| {
		..IndexLowering.nothing_proved(depth),
		whole_slots: arriving.whole_slots.drop_if(|slot| doubted.contains(slot)),
	}

	## The slots a loop's head took to hold no fraction (`assumed`) that a
	## way back to it, with `checked` proved, doesn't prove so.
	unkept_at_back : List(U64), IndexLowering.Checked -> List(U64)
	unkept_at_back = |assumed, checked| assumed.drop_if(|slot| checked.whole_slots.contains(slot))

	## Nothing skipped.
	all_checks : IndexLowering.Checks
	all_checks = { whole: False, in_range: False }

	## What an item read or write (`GetIndex`, `SetIndex`) of the stack's
	## places may skip, from what the run has proved.
	checks_for : IndexLowering.Checked, Bytecode.Op -> IndexLowering.Checks
	checks_for = |checked, instruction|
		match sides_of(checked, instruction) {
			Ok((Local(array), Local(index))) => {
				whole: checked.whole_slots.contains(index),
				in_range: checked.slots_in_range.contains((array, index)),
			}
			Ok((Local(array), Literal(index))) if is_fixed_read(checked, { instruction, array, index }) => {
				whole: True,
				in_range: True,
			}
			_ => all_checks
		}

	## An item read's or write's kinds as its tests take them (an array of
	## numbers is an `Array` there), what the run's proofs let it skip, and
	## whether they were asked (`proved`): only an array of numbers' and an
	## array laid out raw's are, the kinds whose item read's slow way stops
	## the program (the header's rule; a raw array's is kava's trap or its
	## layout's outside stop). An `Int32Items` array, in a versioned loop's
	## fast copy, asks none.
	ItemAccess : {
		kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
		checks : IndexLowering.Checks,
		proved : Bool,
	}

	## The access `instruction` makes of the stack's places, as Lowering
	## lowers it in line, before it with `state`: `NoFastWay` for a write
	## into an `Int32Items` array of a value with no value's bits (always the
	## side exit), `NotAccess` for any other instruction, or a receiver
	## Lowering refuses.
	access_of : LoweringBasics.State,
	{
		checked : IndexLowering.Checked,
		instruction : Bytecode.Op,
	} -> Try(IndexLowering.ItemAccess, [NoFastWay, NotAccess])
	access_of = |state, { checked, instruction }| {
		unproved = |kinds| Ok({ kinds, checks: IndexLowering.all_checks, proved: False })
		by_proofs = |kinds| Ok({
			kinds,
			checks: IndexLowering.checks_for(checked, instruction),
			proved: True,
		})
		below = |down| LoweringBasics.kind_below(state, down)
		match instruction {
			GetIndex(_) => {
				receiver = below(1)
				index = below(0)
				as_it_is = unproved((receiver, index))
				match receiver {
					Int32Items => unproved((Array(Boxed), index))
					Integers(
						{
							low: _,
							high: _,
							laid: Words64,
						},
					) => by_proofs((Array(Words64), index))
					Numbers | Integers(_) => by_proofs((Array(Boxed), index))
					Array(Boxed) | String => as_it_is
					Array(_) => by_proofs((receiver, index))
					Object | Value | Null | Undefined => as_it_is
					_ => Err(NotAccess)
				}
			}
			SetIndex(_) => {
				receiver = below(2)
				index = below(1)
				valued = LoweringBasics.is_value_kind(below(0))
				as_it_is = unproved((receiver, index))
				match receiver {
					Int32Items if valued => unproved((Array(Boxed), index))
					Int32Items => Err(NoFastWay)
					Integers(
						{
							low: _,
							high: _,
							laid: Words64,
						},
					) => by_proofs((Array(Words64), index))
					Numbers | Integers(_) => by_proofs((Array(Boxed), index))
					Array(Boxed) | Object | Value | Null | Undefined => as_it_is
					Array(_) => by_proofs((receiver, index))
					_ => Err(NotAccess)
				}
			}
			_ => Err(NotAccess)
		}
	}

	## The remarks of the item read or write `instruction` makes at `site`,
	## before it with `state` and `checked` (Remarks' header, "THE BOUNDS
	## CHECKS"): one for each of its three tests, applied where the kinds or a
	## proof took the test out, missed where it stays, with the instructions
	## the test takes (`saved`). Where the kinds take no fast way at all, each
	## is missed `KindsUntested`, saving nothing. None for any other
	## instruction.
	access_remarks : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
		checked : IndexLowering.Checked,
	} -> List(Remarks.Remark)
	access_remarks = |site, { instruction, state, checked }| {
		source = match instruction {
			GetIndex(written) | SetIndex(written) => At(written)
			_ => return []
		}
		place = {
			function: site.context.index,
			at: Instruction(site.at),
			source,
			inlined: Direct,
		}
		remark = |{ check, outcome, saved }| {
			place,
			act: Bounds({ check, outcome }),
			saved,
			budget: NoBudget,
			count: Uncounted,
		}
		untested = [ArrayTag, Whole, InRange].map(
			|check| remark({
				check,
				outcome: Missed(KindsUntested),
				saved: 0,
			}),
		)
		access = match IndexLowering.access_of(state, { checked, instruction }) {
			Ok(found) => found
			Err(NoFastWay) => return untested
			Err(NotAccess) => return []
		}
		fates = match fates_of(access.kinds, access.checks) {
			Ok(found) => found
			Err(Untested) => return untested
		}
		unproved = proof_missed(checked, { instruction, proved: access.proved })
		outcome = |fate, missed|
			match fate {
				Dropped(how) => Applied(how)
				Kept => Missed(missed)
			}
		whole_missed =
			if access.kinds.1 == Value {
				IndexNotNumber
			} else {
				unproved
			}
		[
			remark({
				check: ArrayTag,
				outcome: outcome(fates.array_tag, ReceiverNotArray),
				saved: receiver_test_items(Emit.mem(Rdi, 0), "").len(),
			}),
			remark({
				check: Whole,
				outcome: outcome(fates.whole, whole_missed),
				saved: whole_items_saved(access.kinds.1),
			}),
			remark({
				check: InRange,
				outcome: outcome(fates.in_range, unproved),
				saved: range_test_items(Emit.mem(Rdi, 0), "").len(),
			}),
		]
	}

	## What is proved after `instruction`, lowered from `before`, falls to the
	## next with the stack `depth` places deep (the header's rule).
	checked_after : IndexLowering.Checked,
	{
		instruction : Bytecode.Op,
		before : LoweringBasics.State,
		depth : U64,
	} -> IndexLowering.Checked
	checked_after = |checked, { instruction, before, depth }| {
		# An array of numbers, or one laid out raw: an item read or write of
		# one runs no code of the program's and never shortens it, so what was
		# proved holds past it.
		is_numbers = |down| {
			deep = before.stack_kinds.len() > down
			kind = LoweringBasics.kind_below(before, down)
			deep and (LoweringBasics.holds_numbers(kind) or LoweringBasics.raw_layout(kind).is_ok())
		}
		# The places below the `count` the instruction pushed keep their
		# origins. An ordering lowered with its `JumpIfFalse` leaves nothing
		# it pushed, so a count past the depth is the depth.
		pushed = |count, origin| {
			made = U64.min(count, depth)
			if checked.origins.len() < depth - made {
				IndexLowering.nothing_proved(depth)
			} else {
				kept = checked.origins.take_first(depth - made)
				{ ..checked, origins: kept.concat(List.repeat(origin, made)) }
			}
		}
		# Whether the stack's place `down` from the top holds no fraction:
		# made whole, or loaded from a slot proved so.
		is_whole = |down| {
			count = checked.origins.len()
			if count <= down {
				False
			} else if LoweringBasics.is_integer(LoweringBasics.kind_below(before, down)) {
				True
			} else {
				match checked.origins.get(count - 1 - down) {
					Ok(Whole) => True
					Ok(Literal(number)) => is_whole_number(number)
					Ok(Local(slot)) => checked.whole_slots.contains(slot)
					_ => False
				}
			}
		}
		both_whole = numbers_on_top(before) and is_whole(0) and is_whole(1)
		length_known = match before.stack_kinds.last() {
			Ok(receiver) => IndexLowering.is_length_known(receiver)
			Err(_) => False
		}
		# A slot set from a place that holds no fraction holds none.
		stored = |slot, kept| {
			forgotten = without_slot(kept, slot)
			if is_whole(0) {
				{ ..forgotten, whole_slots: forgotten.whole_slots.append(slot) }
			} else {
				forgotten
			}
		}
		match instruction {
			PushNumber(number) => pushed(1, Literal(number))
			LoadBoxed({ slot, name: _, at: _ }) => pushed(1, Boxed(slot))
			PushText(_) | Duplicate => pushed(1, Other)
			LoadLocal(slot) => pushed(1, Local(slot))
			StoreLocal(slot) => stored(slot, pushed(1, Other))
			SetLocal(slot) => stored(slot, pushed(0, Other))
			Pop | JumpIfFalse(_) => pushed(0, Other)
			Binary(operator, _) if is_whole_step(operator) and both_whole => pushed(1, Whole)
			# A bitwise operator's answer is a 32-bit integer, whatever it
			# was given.
			Binary(operator, _) if LoweringBasics.is_bitwise(operator) => pushed(1, Whole)
			Binary(
				operator,
				_,
			) if is_arithmetic(operator) and numbers_on_top(before) => pushed(1, Other)
			GetIndex(_) if is_numbers(1) => {
				read = pushed(1, Other)
				count = checked.origins.len()
				if count < 2 {
					read
				} else {
					match (checked.origins.get(count - 2), checked.origins.get(count - 1)) {
						(Ok(Local(array)), Ok(Local(index))) => {
							..read,
							whole_slots: read.whole_slots.append(index),
							slots_in_range: read.slots_in_range.append((array, index)),
						}
						_ => read
					}
				}
			}
			SetIndex(_) if is_numbers(2) => pushed(1, Other)
			# A known array's or string's length is read in line, or by a
			# routine that runs no code of the program's and changes nothing.
			GetProperty("length", _) if length_known =>
				match checked.origins.last() {
					Ok(Local(slot)) => pushed(1, Length(slot))
					_ => pushed(1, Other)
				}
			_ => IndexLowering.nothing_proved(depth)
		}
	}

	## What falls past `instruction` beyond what its jump sends (the
	## header's rule): an ordering fused with its `JumpIfFalse` that says
	## `i < a.length`, or `a.length > i`, with `i` an `Integer` of no negative
	## value, proves the slots in range on the way that falls, where it held,
	## and nothing on the jump's way, where it failed. `after` is what
	## `checked_after` gave, `checked` what held before the instruction.
	fall_through_checks : IndexLowering.Checked,
	{
		checked : IndexLowering.Checked,
		instruction : Bytecode.Op,
		before : LoweringBasics.State,
	} -> IndexLowering.Checked
	fall_through_checks = |after, { checked, instruction, before }| {
		count = checked.origins.len()
		# Fused with its jump, the ordering leaves neither side on the stack.
		fused = count == before.stack_kinds.len() and after.origins.len() + 2 == count
		if !fused {
			return after
		}
		not_negative = |down|
			match LoweringBasics.kind_below(before, down) {
				Integer({ low, high: _ }) => low >= 0
				_ => False
			}
		sides = (checked.origins.get(count - 2), checked.origins.get(count - 1))
		proved = match (instruction, sides) {
			(
				Binary(Less, _),
				(Ok(Local(index)), Ok(Length(array))),
			) if not_negative(1) => Ok((array, index))
			(
				Binary(Greater, _),
				(Ok(Length(array)), Ok(Local(index))),
			) if not_negative(0) => Ok((array, index))
			_ => Err(NoProof)
		}
		match proved {
			Ok(pair) if !after.slots_in_range.contains(pair) => {
				..after,
				slots_in_range: after.slots_in_range.append(pair),
			}
			_ => after
		}
	}

	## Whether a receiver of this kind has a length known to be one: a known
	## array's or string's, an `Integer` of 0 to 2^32 (Lowering's
	## `GetProperty`), which reading changes nothing.
	is_length_known : LoweringBasics.Kind -> Bool
	is_length_known = |kind|
		match kind {
			String | Array(_) => True
			_ => LoweringBasics.holds_numbers(kind)
		}

	## `length` of the value at `place`, in its place: an array's or a
	## string's length (the first 8 bytes of either), kept as an integer
	## (`integer`) or made a double, or `slow_items`, the routine's call, for
	## any other value.
	length_items : LoweringBasics.Site,
	{
		kind : LoweringBasics.Kind,
		place : X86.Mem,
		integer : Bool,
		hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
		slow_items : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	length_items = |site, { kind, place, integer, hoisted, slow_items }| {
		# The length kept as an `Integer` (a known array's or string's,
		# whose slow way is never taken), or made a double.
		stored =
			if integer {
				[Emit.store(place, Rax)]
			} else {
				[
					Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
					Instruction(MovsdStore({ to: place, from: Xmm0 })),
				]
			}
		# A loop that keeps the array's facts hoisted holds its length.
		match (kind, hoisted) {
			(Array(_), Ok(facts)) =>
				return [Emit.load(Rax, facts.length)].concat(stored)
			_ => {}
		}
		way = LoweringBasics.slow_way(site, "")
		slow_label = way.slow
		done_label = way.done
		array_label = LoweringBasics.inner_label(site, "array")
		tested = match kind {
			Array(_) | String => Ok([Emit.load(Rdi, place)])
			Value => Ok([
				Emit.load(Rdi, place),
				Emit.mov(Rcx, Rdi),
				Emit.shr(Rcx, Boxing.tag_shift),
				Emit.cmp_imm(Rcx, Boxing.array_tag),
				Emit.jcc(E, array_label),
				Emit.cmp_imm(Rcx, Boxing.string_tag),
				Emit.jcc(Ne, slow_label),
				Emit.mark(array_label),
			])
			_ => Err(Untested)
		}
		match tested {
			Ok(statements) =>
				statements
					.concat(RuntimeBuilders.unboxed_items(Rdi))
					.concat([Emit.load(Rax, Emit.mem(Rdi, 0))])
					.concat(stored)
					.concat([Emit.jmp(done_label), Emit.slow_mark(way)])
					.concat(slow_items)
					.append(Emit.mark(done_label))
			Err(Untested) => slow_items
		}
	}

	## `receiver[index]`, in the receiver's place: the item, when the
	## receiver is an array and the index a whole number below its length,
	## else `slow_items`, the routine's call.
	item_read_items : LoweringBasics.Site,
	{
		kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
		receiver : X86.Mem,
		index : X86.Mem,
		checks : IndexLowering.Checks,
		hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
		slow_items : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	item_read_items = |
		site,
		{
			kinds,
			receiver,
			index,
			checks,
			hoisted,
			slow_items,
		},
	| {
		way = LoweringBasics.slow_way(site, "")
		slow_label = way.slow
		done_label = way.done
		match item_address_items({
			kinds,
			receiver,
			index,
			checks,
			hoisted,
			label: slow_label,
		}) {
			Ok(addressed) =>
				addressed
					.concat([
						Emit.load(Rax, item_place),
						Emit.store(receiver, Rax),
						Emit.jmp(done_label),
						Emit.slow_mark(way),
					])
					.concat(slow_items)
					.append(Emit.mark(done_label))
			Err(Untested) => slow_items
		}
	}

	## `receiver[index]` of an array laid out raw, by its layout's `lowering`
	## (RawArrays' `lowering_of`), as `used` says: its item made a value of
	## its kind (`valued`: a `boolean[]`'s byte made `false` or `true`)
	## in the receiver's place (`Valued`); or, for a `boolean[]` read for the
	## `JumpIfFalse` after it (`JumpIfZero(target)`, the typed-array design's
	## slice B2), the byte tested where it lies and the jump taken when it is
	## 0, with no boolean made. `slow_items` when the index is no whole number
	## below the length.
	##
	## **THE TEST IS ONE `cmp byte [r8+rcx], 0`**, not a `movzx` into `rax`
	## and a `test`: the `je` reads ZF alone, which both set exactly when
	## the byte is 0; the compare reads the same byte, so it faults where the
	## load would; and `rax`, which the load wrote, is a scratch register no
	## instruction after the jump reads before writing it (the stack place
	## the read made is popped by the `JumpIfFalse`). The other flags agree
	## too while the byte is 0 or 1, as every store here makes it (the
	## `and rax, 1` before `item_write_items`' byte store): SF, CF and OF
	## clear, PF the byte's.
	raw_read_items : LoweringBasics.Site,
	{
		lowering : RawArrays.RawLowering,
		kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
		receiver : X86.Mem,
		index : X86.Mem,
		checks : IndexLowering.Checks,
		hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
		slow_items : List(Assembly.Statement),
		used : [Valued, JumpIfZero(Str)],
	} -> List(Assembly.Statement)
	raw_read_items = |site, read| {
		way = LoweringBasics.slow_way(site, "")
		addressing = {
			kinds: read.kinds,
			receiver: read.receiver,
			index: read.index,
			checks: read.checks,
			hoisted: read.hoisted,
			label: way.slow,
		}
		layout = read.lowering.layout
		item_used =
			match read.used {
				Valued => (read.lowering.valued)(RawArrays.indexed_place(layout)).append(
					Emit.store(read.receiver, Rax),
				)
				# A byte's test, which no other layout has.
				JumpIfZero(target) if layout == Bytes => [
					Instruction(CmpByteMemImm({ left: RawArrays.indexed_place(layout), value: 0 })),
					Emit.jcc(E, target),
				]
				JumpIfZero(_) => crash "IndexLowering.raw_read_items: a fused test of no byte"
			}
		match item_address_items(addressing) {
			Ok(addressed) =>
				[
					addressed,
					item_used,
					[Emit.jmp(way.done), Emit.slow_mark(way)],
					read.slow_items,
					[Emit.mark(way.done)],
				].join()
			Err(Untested) => read.slow_items
		}
	}

	## `receiver[index]` of an array whose header says Int32 (the kind
	## `Int32Items`, in a versioned loop's fast copy), in the receiver's
	## place: the item made the `Integer` it is, or a jump to `exit`, the
	## side exit, when the index is no whole number below the length.
	int32_read_items : {
		access : IndexLowering.ItemAccess,
		receiver : X86.Mem,
		index : X86.Mem,
		hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
		exit : Str,
	} -> List(Assembly.Statement)
	int32_read_items = |{ access, receiver, index, hoisted, exit }|
		match item_address_items({
			kinds: access.kinds,
			receiver,
			index,
			checks: access.checks,
			hoisted,
			label: exit,
		}) {
			Ok(addressed) =>
				addressed.concat([
					Instruction(MovsdLoad({ to: Xmm0, from: item_place })),
					Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
					Emit.store(receiver, Rax),
				])
			Err(Untested) => [Emit.jmp(exit)]
		}

	## `receiver[index] = ` the value at `value_place`, of an array whose
	## header says Int32 (`Int32Items`): the item written in place, or a jump
	## to `exit`, the side exit, when the index is no whole number below the
	## length or the value no whole number of 32 bits, which would lower the
	## kind. `int32` says the value is known to be one, so it isn't tested.
	int32_write_items : {
		access : IndexLowering.ItemAccess,
		receiver : X86.Mem,
		index : X86.Mem,
		value_place : X86.Mem,
		int32 : Bool,
		exit : Str,
	} -> List(Assembly.Statement)
	int32_write_items = |
		{
			access,
			receiver,
			index,
			value_place,
			int32,
			exit,
		},
	| {
		# A whole number of 32 bits, not -0: the round trip through a 32-bit
		# integer gives back its bits (`HeapElementKinds.kind_kept_items`).
		value_tested =
			if int32 {
				[]
			} else {
				[
					Emit.load(Rax, value_place),
					Emit.to_xmm(Xmm0, Rax),
					Instruction(Cvttsd2si32({ to: Rcx, from: Xmm0 })),
					Instruction(Cvtsi2sd32({ to: Xmm1, from: Rcx })),
					Instruction(MovqFromXmm({ to: Rdx, from: Xmm1 })),
					Emit.cmp(Rdx, Rax),
					Emit.jcc(Ne, exit),
				]
			}
		match item_address_items({
			kinds: access.kinds,
			receiver,
			index,
			checks: access.checks,
			hoisted: Err(NotHoisted),
			label: exit,
		}) {
			Ok(addressed) =>
				value_tested
					.concat(addressed)
					.concat([Emit.load(Rax, value_place), Emit.store(item_place, Rax)])
			Err(Untested) => [Emit.jmp(exit)]
		}
	}

	## `receiver[index] = ` the value at `value_place`, the array changed in place, when the
	## receiver is an array and the index a whole number below its length,
	## else `slow_items`, the routine's call (an append among what it does).
	## The array's element kind is kept true of the item by what it is known
	## to be (`stored`, `HeapElementKinds.kind_kept_items`); an array laid
	## out raw makes the value of kind `value_kind` its item.
	item_write_items : LoweringBasics.Site,
	{
		kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
		receiver : X86.Mem,
		index : X86.Mem,
		value_place : X86.Mem,
		value_kind : LoweringBasics.Kind,
		stored : HeapElementKinds.ItemStored,
		checks : IndexLowering.Checks,
		hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
		slow_items : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	item_write_items = |
		site,
		{
			kinds,
			receiver,
			index,
			value_place,
			value_kind,
			stored,
			checks,
			hoisted,
			slow_items,
		},
	| {
		way = LoweringBasics.slow_way(site, "")
		slow_label = way.slow
		done_label = way.done
		# The kind's upkeep takes the record in `rdi`, which a loop's kept
		# facts hold untagged.
		record = match (kinds.0, hoisted) {
			(Array(Boxed), Ok(facts)) => [Emit.load(Rdi, facts.record)]
			_ => []
		}
		addressed = item_address_items({
			kinds,
			receiver,
			index,
			checks,
			hoisted,
			label: slow_label,
		})
		match (addressed, RawArrays.of_kind(kinds.0)) {
			# An array laid out raw: the value's bits made its item's and
			# stored by its layout's lowering (a `boolean[]`'s byte, the low bit
			# of `false`'s or `true`'s bits), with no element kind to keep.
			(Ok(found), Ok(lowering)) =>
				[
					found,
					[Emit.load(Rax, value_place)],
					(lowering.prepared)({ register: Rax, kind: value_kind }),
					(lowering.stored)(RawArrays.indexed_place(lowering.layout)),
					[Emit.jmp(done_label), Emit.slow_mark(way)],
					slow_items,
					[Emit.mark(done_label)],
				].join()
			(Ok(found), Err(NotRaw)) =>
				found
					.concat(record)
					.concat([Emit.load(Rax, value_place), Emit.store(item_place, Rax)])
					.concat(
						HeapElementKinds.kind_kept_items({
							bits: Rax,
							stored,
							label: LoweringBasics.inner_label(site, "item"),
						}),
					)
					.concat([Emit.jmp(done_label), Emit.slow_mark(way)])
					.concat(slow_items)
					.append(Emit.mark(done_label))
			(Err(Untested), _) => slow_items
		}
	}
}

## `checked` with what it proved of `slot` forgotten: the slot was written,
## so a stack place loaded from it before holds its old value.
without_slot : IndexLowering.Checked, U64 -> IndexLowering.Checked
without_slot = |checked, slot| {
	origins: checked.origins.map(
		|origin|
			match origin {
				Local(held) | Length(held) if held == slot => Other
				_ => origin
			},
	),
	whole_slots: checked.whole_slots.drop_if(|held| held == slot),
	slots_in_range: checked.slots_in_range.drop_if(|(array, index)| array == slot or index == slot),
	fixed: checked.fixed,
}

## Whether an operator keeps two numbers with no fraction free of one: `+`,
## `-` and `*` of two whole numbers give a whole number, or an infinity or
## a NaN when they overflow, never a fraction.
is_whole_step : Ast.BinaryOperator -> Bool
is_whole_step = |operator|
	match operator {
		Add | Subtract | Multiply => True
		_ => False
	}

## Whether a literal is a whole number.
is_whole_number : F64 -> Bool
is_whole_number = |number|
	if number.is_nan() or number.is_infinite() {
		False
	} else {
		number.div_trunc_by(1.0) == number
	}

## Whether an operator is one of `+ - * /` or the four orderings, which on
## two known numbers run no code but their own.
is_arithmetic : Ast.BinaryOperator -> Bool
is_arithmetic = |operator|
	match operator {
		Add | Subtract | Multiply | Divide => True
		Less | LessOrEqual | Greater | GreaterOrEqual => True
		_ => False
	}

## Whether the stack's two top places hold known numbers, both doubles or
## both `Integer`s.
numbers_on_top : LoweringBasics.State -> Bool
numbers_on_top = |state| {
	kinds = state.stack_kinds
	if kinds.len() < 2 {
		False
	} else {
		top = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		top == (
			Number,
			Number,
		) or (LoweringBasics.is_integer(top.0) and LoweringBasics.is_integer(top.1))
	}
}

## The item `rcx` of the items whose address is in `r8`.
item_place : X86.Mem
item_place = RuntimeBuilders.listed_item(Rcx)

## The statements that leave the items' address in `r8` and the index in
## `rcx`, for `item_place`, or jump to `label` when the receiver is no array
## or the index no whole number below its length; `Untested` when the kinds
## say the fast way can't be taken. They change `rax`, `rcx`, `rdx`, `rdi`,
## `r8`, `xmm0` and `xmm1`. A test `checks` says was proved before is left
## out (the header's rule).
item_address_items : {
	kinds : (LoweringBasics.Kind, LoweringBasics.Kind),
	receiver : X86.Mem,
	index : X86.Mem,
	checks : IndexLowering.Checks,
	hoisted : Try(LoweringBasics.HoistedArray, [NotHoisted]),
	label : Str,
} -> Try(List(Assembly.Statement), [Untested])
item_address_items = |
	{
		kinds,
		receiver,
		index,
		checks,
		hoisted,
		label,
	},
| {
	fates = fates_of(kinds, checks)?
	receiver_tested =
		if fates.array_tag == Kept {
			receiver_test_items(receiver, label)
		} else {
			[]
		}
	index_tested =
		if fates.whole == Kept {
			LoweringBasics.unless_number_items({ kind: kinds.1, place: index, label })
		} else {
			[]
		}
	# An `Integer` index is a whole number already, its bits the integer: a
	# negative one is a huge unsigned, past every length, as below.
	integer_index = LoweringBasics.is_integer(kinds.1)
	loaded =
		if integer_index {
			[Emit.load(Rcx, index)]
		} else {
			[
				Instruction(MovsdLoad({ to: Xmm0, from: index })),
				Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
			]
		}
	# A whole number survives the round trip through an integer; a negative
	# one is a huge unsigned, past every length.
	whole_tested =
		if fates.whole == Kept {
			whole_test_items(label)
		} else {
			[]
		}
	# A loop that keeps the array's facts hoisted holds its length and its
	# items' address, so the record isn't loaded or untagged.
	kept = match (kinds.0, hoisted) {
		(Array(_), Ok(facts)) => Ok(facts)
		_ => Err(NotHoisted)
	}
	length_place = match kept {
		Ok(facts) => facts.length
		Err(_) => Emit.mem(Rdi, 0)
	}
	range_tested =
		if fates.in_range == Kept {
			range_test_items(length_place, label)
		} else {
			[]
		}
	opened = match kept {
		Ok(facts) => range_tested.append(Emit.load(R8, facts.items_address))
		Err(_) =>
			[Emit.load(Rdi, receiver)]
				.concat(RuntimeBuilders.unboxed_items(Rdi))
				.concat(range_tested)
				.append(Emit.load(R8, Emit.mem(Rdi, 16)))
	}
	Ok(
		receiver_tested
			.concat(index_tested)
			.concat(loaded)
			.concat(whole_tested)
			.concat(opened),
	)
}

## How one of an item access's three tests comes out: left out, by the
## kinds or by a proof, or kept.
Fate : [Dropped(Remarks.BoundsApplied), Kept]

## The fates of an access's three tests, by the test (Remarks.BoundsCheck).
Fates : {
	array_tag : Fate,
	whole : Fate,
	in_range : Fate,
}

## The fates of an access's tests, the one rule `item_address_items` lays
## its code out by and `IndexLowering.access_remarks` reports: the
## receiver's tag goes for an `Array`; the index's number and whole-number
## tests go for an `Integer`, or for a slot proved whole; the range test
## goes where a proof holds. `Untested` when the kinds take no fast way.
fates_of : (
	LoweringBasics.Kind,
	LoweringBasics.Kind,
),
IndexLowering.Checks -> Try(Fates, [Untested])
fates_of = |kinds, checks| {
	by_proof = |proved|
		if proved {
			Dropped(ByProof)
		} else {
			Kept
		}
	array_tag = match kinds.0 {
		Array(_) => Ok(Dropped(ByKind))
		Value => Ok(Kept)
		_ => Err(Untested)
	}?
	whole = match kinds.1 {
		Integer(_) => Ok(Dropped(ByKind))
		Number | Value => Ok(by_proof(checks.whole))
		_ => Err(Untested)
	}?
	Ok({ array_tag, whole, in_range: by_proof(checks.in_range) })
}

## Whether an item read at a constant index reads an unrolled walk's array
## of known length (`Checked`'s `fixed`) below that length.
is_fixed_read : IndexLowering.Checked,
{
	instruction : Bytecode.Op,
	array : U64,
	index : F64,
} -> Bool
is_fixed_read = |checked, { instruction, array, index }|
	match instruction {
		GetIndex(at) =>
			checked.fixed.any(
				|fixed|
					fixed.slot
						== array
						and fixed.at
							== at
						and below_length(index, fixed.length),
			)
		_ => False
	}

## Whether a number is a whole number from 0 below `length`.
below_length : F64, U64 -> Bool
below_length = |number, length| {
	var $found = False
	for k in 0..<length {
		if k.to_f64() == number {
			$found = True
		}
	}
	$found
}

## The constant index `k` of an unrolled copy is in range below its walk's
## length, and only there: at the length, past it, or in another read, not.
expect {
	at = { line: 3, column: 7 }
	elsewhere = { line: 4, column: 1 }
	fixed = [{ code: 0, slot: 2, at, length: 6 }]
	checked = |index| { origins: [Local(2), Literal(index)], whole_slots: [], slots_in_range: [], fixed }
	in_range = |index, place| IndexLowering.checks_for(checked(index), GetIndex(place)).in_range
	in_range(0.0, at)
		and in_range(5.0, at)
		and !in_range(6.0, at)
		and !in_range(7.0, at)
		and !in_range(2.5, at)
		and !in_range(-1.0, at)
		and !in_range(3.0, elsewhere)
}

## The stack places an item read or write takes as its receiver and index,
## by their origins, when the run knows them.
sides_of : IndexLowering.Checked,
Bytecode.Op -> Try(
	(IndexLowering.Origin, IndexLowering.Origin),
	[NoSides],
)
sides_of = |checked, instruction| {
	depth = checked.origins.len()
	below = match instruction {
		GetIndex(_) => 2
		SetIndex(_) => 3
		_ => return Err(NoSides)
	}
	if depth < below {
		return Err(NoSides)
	}
	match (checked.origins.get(depth - below), checked.origins.get(depth - below + 1)) {
		(Ok(receiver), Ok(index)) => Ok((receiver, index))
		_ => Err(NoSides)
	}
}

## Why a test a proof could take out stays (`checks_for`'s rule): the
## access asked no proof, or its receiver or index came from no slot, or
## nothing proved it.
proof_missed : IndexLowering.Checked,
{
	instruction : Bytecode.Op,
	proved : Bool,
} -> Remarks.BoundsMissed
proof_missed = |checked, { instruction, proved }|
	if !proved {
		ReceiverNotNumbers
	} else {
		match sides_of(checked, instruction) {
			Ok((Local(_), Local(_))) => NoProof
			Ok((Local(_), _)) => IndexNotFromSlot
			_ => ReceiverNotFromSlot
		}
	}

## The receiver's tag test: a jump to `label` unless the value at
## `receiver` is an array.
receiver_test_items : X86.Mem, Str -> List(Assembly.Statement)
receiver_test_items = |receiver, label| [
	Emit.load(Rax, receiver),
	Emit.mov(Rcx, Rax),
	Emit.shr(Rcx, Boxing.tag_shift),
	Emit.cmp_imm(Rcx, Boxing.array_tag),
	Emit.jcc(Ne, label),
]

## The whole-number test of the index in `xmm0`, made the integer in `rcx`:
## a whole number survives the round trip.
whole_test_items : Str -> List(Assembly.Statement)
whole_test_items = |label| [
	Instruction(Cvtsi2sd({ to: Xmm1, from: Rcx })),
	Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
	Emit.jcc(P, label),
	Emit.jcc(Ne, label),
]

## The range test of the index in `rcx` against the length at
## `length_place`.
range_test_items : X86.Mem, Str -> List(Assembly.Statement)
range_test_items = |length_place, label| [
	Emit.load(Rdx, length_place),
	Emit.cmp(Rcx, Rdx),
	Emit.jcc(Ae, label),
]

## The instructions an index of `kind` takes for its number and
## whole-number tests when they stay: an `Integer`'s as a double's.
whole_items_saved : LoweringBasics.Kind -> U64
whole_items_saved = |kind| {
	tested =
		if LoweringBasics.is_integer(kind) {
			Number
		} else {
			kind
		}
	number = LoweringBasics.unless_number_items({
		kind: tested,
		place: Emit.mem(Rdi, 0),
		label: "",
	})
	number.len() + whole_test_items("").len()
}

## A run of instructions walked as Lowering walks one with no meeting of
## ways, each with the stack's kinds before it; what it proved after.
walked_checks : List((Bytecode.Op, List(LoweringBasics.Kind), U64)) -> IndexLowering.Checked
walked_checks = |instructions| {
	var $checked = IndexLowering.nothing_proved(0)
	for (instruction, stack_kinds, depth) in instructions {
		$checked = IndexLowering.checked_after(
			$checked,
			{ instruction, before: { slots: [], stack_kinds }, depth },
		)
	}
	$checked
}

## A read's proof carries to a later write and read of the same item.
expect {
	# `a[i]` read, then `a[i] = a[i]` after it: the write's index is
	# proved whole and in range, and so is the second read's.
	at = { line: 1, column: 1 }
	checked = walked_checks([
		(LoadLocal(0), [], 1),
		(LoadLocal(1), [Numbers], 2),
		(GetIndex(at), [Numbers, Number], 1),
		(Pop, [Number], 0),
		(LoadLocal(0), [], 1),
		(LoadLocal(1), [Numbers], 2),
		(PushNumber(7), [Numbers, Number], 3),
	])
	IndexLowering.checks_for(checked, SetIndex(at)) == { whole: True, in_range: True }
}

## A store to the index, a call or another array between proves less.
expect {
	# The same with `i` stored between (from a fraction, or from a whole
	# number), or a call, or with another array: the write proves nothing it
	# needs, or only that `i` is whole.
	at = { line: 1, column: 1 }
	read = [
		(LoadLocal(0), [], 1),
		(LoadLocal(1), [Numbers], 2),
		(GetIndex(at), [Numbers, Number], 1),
		(Pop, [Number], 0),
	]
	write_of = |array| [
		(LoadLocal(array), [], 1),
		(LoadLocal(1), [Numbers], 2),
		(PushNumber(7), [Numbers, Number], 3),
	]
	stored_of = |number| [
		(PushNumber(number), [], 1),
		(StoreLocal(1), [Number], 1),
		(Pop, [Number], 0),
	]
	called = [
		(
			Call({ count: 0, written: "f", at }),
			[],
			0,
		),
	]
	checks = |run| IndexLowering.checks_for(walked_checks(run), SetIndex(at))
	checks(read.concat(stored_of(2.5)).concat(write_of(0))) == IndexLowering.all_checks
		and checks(read.concat(stored_of(2)).concat(write_of(0))) == {
			whole: True,
			in_range: False,
		}
		and checks(read.concat(called).concat(write_of(0))) == IndexLowering.all_checks
		and checks(read.concat(write_of(2))) == { whole: True, in_range: False }
}

## The item tests each pair of kinds and proofs takes out.
expect {
	# The tests' fates: an `Array` and an `Integer` take out the tag and the
	# whole-number tests by their kinds, a proof the range test; two
	# `Value`s keep all three; a string takes no fast way.
	integer = Integer({ low: 0, high: 9 })
	fates_of((Array(Boxed), integer), { whole: False, in_range: True })
		== Ok({
			array_tag: Dropped(ByKind),
			whole: Dropped(ByKind),
			in_range: Dropped(ByProof),
		})
		and fates_of((Array(Boxed), Number), { whole: True, in_range: False })
			== Ok({
				array_tag: Dropped(ByKind),
				whole: Dropped(ByProof),
				in_range: Kept,
			})
		and fates_of((Value, Value), IndexLowering.all_checks)
			== Ok({
				array_tag: Kept,
				whole: Kept,
				in_range: Kept,
			})
		and fates_of((String, Number), IndexLowering.all_checks) == Err(Untested)
}

## Why a proof's range test stays.
expect {
	# Why a proof's test stays: no proof asked, a receiver or an index from
	# no slot, or both from slots and nothing proved.
	at = { line: 1, column: 1 }
	missed = |origins, proved|
		proof_missed(
			{ origins, whole_slots: [], slots_in_range: [], fixed: [] },
			{ instruction: GetIndex(at), proved },
		)
	missed([Local(0), Local(1)], True) == NoProof
		and missed([Local(0), Other], True) == IndexNotFromSlot
		and missed([Other, Local(1)], True) == ReceiverNotFromSlot
		and missed([Local(0), Local(1)], False) == ReceiverNotNumbers
}

## `i < a.length`, or `a.length > i` when `swapped`, fused with its
## `JumpIfFalse`: `i` from slot 1, of `kind`, and `a` from slot 0, an array
## of numbers. What falls past it.
tested_by : {
	operator : Ast.BinaryOperator,
	kind : LoweringBasics.Kind,
	swapped : Bool,
} -> IndexLowering.Checked
tested_by = |{ operator, kind, swapped }| {
	at = { line: 1, column: 1 }
	length = Integer({ low: 0, high: 4294967296 })
	(run, sides) =
		if swapped {
			(
				[
					(LoadLocal(0), [], 1),
					(GetProperty("length", at), [Numbers], 1),
					(LoadLocal(1), [length], 2),
				],
				[length, kind],
			)
		} else {
			(
				[
					(LoadLocal(1), [], 1),
					(LoadLocal(0), [kind], 2),
					(
						GetProperty("length", at),
						[kind, Numbers],
						2,
					),
				],
				[kind, length],
			)
		}
	before = { slots: [], stack_kinds: sides }
	checked = walked_checks(run)
	instruction = Binary(operator, at)
	after = IndexLowering.checked_after(checked, { instruction, before, depth: 0 })
	IndexLowering.fall_through_checks(after, { checked, instruction, before })
}

## A loop's own bound test proves its item reads in range.
expect {
	# The loop's own `i < a.length` proves `a[i]` in range on the way that
	# falls, with `i` an `Integer` of no negative value; so does
	# `a.length > i`. A negative least, a double counter, `<=` and the
	# sides swapped prove nothing.
	counter = Integer({ low: 0, high: 99 })
	in_range = |checked| checked.slots_in_range.contains((0, 1))
	in_range(
		tested_by({
			operator: Less,
			kind: counter,
			swapped: False,
		}),
	)
		and in_range(
			tested_by({
				operator: Greater,
				kind: counter,
				swapped: True,
			}),
		)
		and !in_range(
			tested_by({
				operator: Less,
				kind: Integer({ low: -1, high: 99 }),
				swapped: False,
			}),
		)
		and !in_range(
			tested_by({
				operator: Less,
				kind: Number,
				swapped: False,
			}),
		)
		and !in_range(
			tested_by({
				operator: LessOrEqual,
				kind: counter,
				swapped: False,
			}),
		)
		and !in_range(
			tested_by({
				operator: Greater,
				kind: counter,
				swapped: False,
			}),
		)
		and !in_range(
			tested_by({
				operator: Less,
				kind: counter,
				swapped: True,
			}),
		)
}
