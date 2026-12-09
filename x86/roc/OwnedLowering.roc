## This module compiles KavaScript's owned strings: `own let s = ""`, then
## `s = s + piece` (or `s += piece`), appends into s's own buffer, with no
## copy while it has room, growing by Roc's own rule when it hasn't.
##
## **WHY NOTHING ELSE SEES THE BUFFER CHANGE.** Strings are otherwise never
## changed once made, and the collector moves nothing, so a string may be
## shared by any number of places. A buffer an append changes in place must
## be held by its variable alone, and two things make it so:
##
## - **kava's ownership rules** (kava/roc/KavaOwnership.roc) prove, before
##   anything is compiled, that an owned variable's value has one owner: a
##   use of it is a lend that keeps nothing (a property read, a method that
##   can't give it back, an operator whose answer is new, console.log), a
##   hand-over after which the variable is spent until a plain assignment
##   gives it a new value, or a refusal. Each owned append is found there,
##   by the place of its `+` (`LoweringBasics.Owned`'s `appends`).
## - **every way a value enters an owned slot copies it** into a fresh
##   buffer of its own (`runtime_owned_take`), so no string the program
##   holds elsewhere (a literal, a string a `+` gave back unchanged, an
##   argument the caller still sees) is ever the buffer: each store to the
##   slot that isn't an owned append's own (a declaration, a plain
##   assignment, an argument Inlining sets), and each owned parameter at its
##   function's entry. The slots are found on the code the lowering is
##   handed, after CountedWalks, Inlining and Versioning have placed it: an
##   owned append's `+` keeps its place through all three, and the slot its
##   sum is stored to is the slot as renumbered. Versioning's fast copy of a
##   loop moves the buffer between its slots by the guard's and the exits'
##   copies, which are moves of the one value, never stores of another.
##
## One lend keeps something in js-x86 that kava's model doesn't: an index
## write's key (`o[s] = v`, `o[s]++`, `o[s] += e`), whose string an object's
## entries keep by its address. So a key that comes from an owned slot is
## copied at the write (`runtime_owned_take`), and a remark says so
## (`key_remarks`, Remarks.roc's "OWNED KEYS"), so the copy shows in
## `js-x86 kava "<program>" remarks`.
##
## An owned variable a closure's scope boxes is refused by name: its slot
## holds a cell, and the append isn't compiled through one yet.
##
## **THE BUFFER.** A string is its length's word, its bytes, then its hash's
## word (`Runtime.text_hash_place`); a block's header (8 bytes below it)
## holds the bytes asked for, so a buffer's capacity is those, less the
## length's word and the hash's. An append with room writes the piece past
## the bytes, sets the length and zeroes the hash's word at its new place
## (it may hold a hash of the shorter string, or bytes the block held). One
## without room takes a block of `max(needed, growth(capacity))` bytes, Roc's
## `utils.geometricGrowth` with an element of one byte (roc-lang/roc,
## src/builtins/utils.zig): 64 from nothing, twice below 4,096, `(c * 3 + 1)
## / 2` up to 131,072, twice past that.
import js.Ast
import js.Bytecode
import Assembly
import Emit
import Heap
import LoweringBasics
import Remarks
import Runtime
import RuntimeBuilders
import X86

OwnedLowering :: [].{

	## `runtime_owned_append`: the string `rdi` with `rsi`'s text appended,
	## in place when `rdi` has room, boxed in `rax`. `rdi` that isn't a
	## string is added as `+` adds, and the sum taken (`take_routine`).
	append_routine : Str
	append_routine = "runtime_owned_append"

	## `runtime_owned_take`: the value `rdi` in `rax`, a string copied into a
	## fresh buffer with room first.
	take_routine : Str
	take_routine = "runtime_owned_take"

	## A code's owned appends, of the places `appends` names, and the slots
	## they store to.
	owned_of : Bytecode.Code, List(Ast.Where) -> LoweringBasics.Owned
	owned_of = |code, appends| {
		var $here = []
		var $slots = []
		if !appends.is_empty() {
			for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
				stored = match instruction {
					Binary(Add, plus_at) if appends.contains(plus_at) => {
						$here = $here.append(plus_at)
						match code.ops.get(at + 1) {
							Ok(StoreLocal(slot)) | Ok(SetLocal(slot)) => Ok(slot)
							_ => Err(NotStored)
						}
					}
					AppendLocal({ slot, at: plus_at }) if appends.contains(plus_at) => {
						$here = $here.append(plus_at)
						Ok(slot)
					}
					_ => Err(NotStored)
				}
				match stored {
					Ok(slot) if !$slots.contains(slot) => {
						$slots = $slots.append(slot)
					}
					_ => {}
				}
			}
		}
		{ appends: $here, slots: $slots }
	}

	## How an instruction touching an owned slot is lowered: whole here
	## (`Lowered`), as the lowering lowers it with statements of its own
	## before (`Before`), or as the lowering lowers it (`Plain`).
	Treatment(others) : [
		Lowered(OwnedLowering.Lowered(others)),
		Before(LoweringBasics.Emitted([Owned(OwnedLowering.OwnedPlan), Step(LoweringBasics.StepPlan), ..others])),
		Plain,
	]

	## The owned lowering of `instruction`, the header's rules.
	lowering_way : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
	} -> Try(OwnedLowering.Treatment(others), [Refused(Str)])
	lowering_way = |site, { instruction, state }| {
		owned = site.context.owned
		if owned.slots.is_empty() and owned.appends.is_empty() {
			return Ok(Plain)
		}
		depth = state.stack_kinds.len()
		match instruction {
			Binary(Add, plus_at) if owned.appends.contains(plus_at) => {
				left = LoweringBasics.kind_below(state, 1)
				if is_unowned_kind(left) {
					return Ok(Plain)
				}
				match site.code.ops.get(site.at + 1) {
					Ok(StoreLocal(_)) | Ok(SetLocal(_)) => {}
					Ok(StoreBoxed({ name, .. })) => {
						boxed = "a variable a closure's scope boxes"
						return LoweringBasics.refusal(
							site,
							"an owned append to `${name}`, ${boxed}, isn't compiled in place yet",
						)
					}
					_ => {
						unstored = "an owned append whose sum isn't stored to its variable"
						return LoweringBasics.refusal(site, unstored)
					}
				}
				match LoweringBasics.added_kind((left, LoweringBasics.kind_below(state, 0))) {
					Ok(kind) => {
						after = LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind)
						string = LoweringBasics.stack_place(site.code, depth - 2)
						piece = LoweringBasics.stack_place(site.code, depth - 1)
						Ok(
							Lowered(
								LoweringBasics.falling(
									OwnedLowering.owned_at(
										site,
										AppendedOnStack({ string, piece }),
									),
									after,
								),
							),
						)
					}
					Err(Unadded) => Ok(Plain)
				}
			}
			AppendLocal({ slot, at: plus_at }) if owned.appends.contains(plus_at) => {
				held = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
				if is_unowned_kind(held) {
					return Ok(Plain)
				}
				match LoweringBasics.added_kind((held, LoweringBasics.kind_below(state, 0))) {
					Ok(kind) => {
						slots = state.slots.set(slot, Ready(kind)) ?? crash "OwnedLowering: a slot"
						after = LoweringBasics.with_top(
							LoweringBasics.without_top({ ..state, slots }, 1),
							kind,
						)
						piece = LoweringBasics.stack_place(site.code, depth - 1)
						Ok(
							Lowered(
								LoweringBasics.falling(
									OwnedLowering.owned_at(
										site,
										AppendedToSlot({ slot, piece }),
									),
									after,
								),
							),
						)
					}
					Err(Unadded) => Ok(Plain)
				}
			}
			StoreLocal(slot) | SetLocal(slot) if owned.slots.contains(slot) => {
				appended = site.at > 0 and match site.code.ops.get(site.at - 1) {
					Ok(Binary(Add, plus_at)) => owned.appends.contains(plus_at)
					_ => False
				}
				if appended or is_unowned_kind(LoweringBasics.kind_below(state, 0)) {
					Ok(Plain)
				} else {
					Ok(
						Before(
							OwnedLowering.owned_at(
								site,
								Taken(LoweringBasics.stack_place(site.code, depth - 1)),
							),
						),
					)
				}
			}
			SetIndex(_) if depth >= 3 and is_owned_origin(site, { owned, place: depth - 2 }) =>
				Ok(
					Before(
						OwnedLowering.owned_at(
							site,
							Taken(LoweringBasics.stack_place(site.code, depth - 2)),
						),
					),
				)
			UpdateIndex(_) if depth >= 2 and is_owned_origin(site, { owned, place: depth - 1 }) =>
				Ok(
					Before(
						OwnedLowering.owned_at(
							site,
							Taken(LoweringBasics.stack_place(site.code, depth - 1)),
						),
					),
				)
			_ => Ok(Plain)
		}
	}

	## What `lowering_way` decided to emit for an owned string: an append
	## in place, or a copy into a buffer of its own.
	OwnedPlan : [
		## `string + piece`, both on the stack, appended in place, the sum
		## replacing the string.
		AppendedOnStack({ string : X86.Mem, piece : X86.Mem }),

		## `s += piece`, the piece on top, appended in place to the slot `s`
		## holds, the sum in the slot and in the piece's place.
		AppendedToSlot({ slot : U64, piece : X86.Mem }),

		## The value at a place copied into a buffer of its own, before it is
		## stored to an owned slot or kept as an index write's key.
		Taken(X86.Mem),
	]

	## What this module's lowerings give: its plans, and the step plans of the lowerings it asks.
	Lowered(others) : LoweringBasics.Lowered([Owned(OwnedLowering.OwnedPlan), Step(LoweringBasics.StepPlan), ..others])

	## An owned plan at a site (`LoweringBasics.site_items`).
	owned_at : LoweringBasics.Site, OwnedLowering.OwnedPlan -> LoweringBasics.Emitted([Owned(OwnedLowering.OwnedPlan), ..others])
	owned_at = |site, plan| LoweringBasics.site_items(site, Owned(plan), |_| OwnedLowering.owned_items(plan))

	## The statements that carry out an owned plan.
	owned_items : OwnedLowering.OwnedPlan -> List(Assembly.Statement)
	owned_items = |plan|
		match plan {
			AppendedOnStack({ string, piece }) => [
				Emit.load(Rdi, string),
				Emit.load(Rsi, piece),
				Emit.call(OwnedLowering.append_routine),
				Emit.store(string, Rax),
			]
			AppendedToSlot({ slot, piece }) => [
				Emit.load(Rdi, LoweringBasics.slot_place(slot)),
				Emit.load(Rsi, piece),
				Emit.call(OwnedLowering.append_routine),
				Emit.store(LoweringBasics.slot_place(slot), Rax),
				Emit.store(piece, Rax),
			]
			Taken(place) => taken_items(place)
		}

	## The remark of an index write at `site` whose key comes from an owned
	## slot, which `lowering_way` copies at the write: none for any other
	## instruction.
	key_remarks : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
	} -> List(Remarks.Remark)
	key_remarks = |site, { instruction, state }| {
		owned = site.context.owned
		depth = state.stack_kinds.len()
		keyed = match instruction {
			SetIndex(written) if depth >= 3 => Ok((written, depth - 2))
			UpdateIndex({ at: written, .. }) if depth >= 2 => Ok((written, depth - 1))
			_ => Err(NoKey)
		}
		match keyed {
			Ok((written, place)) =>
				match site.origins.get(place) {
					Ok(Slot(slot)) if owned.slots.contains(slot) => [
						{
							place: {
								function: site.context.index,
								at: Instruction(site.at),
								source: At(written),
								inlined: Direct,
							},
							act: Owned({ slot, outcome: Applied(Copied) }),
							saved: 0,
							budget: NoBudget,
							count: Uncounted,
						},
					]
					_ => []
				}
			Err(NoKey) => []
		}
	}

	## The statements that copy each owned parameter into a buffer of its own
	## at its function's entry: the slots of `owned` below `parameters`, but
	## those `entered` makes whole numbers, which hold no string.
	entry_items : LoweringBasics.Owned,
	{
		parameters : U64,
		entered : List(U64),
	} -> List(Assembly.Statement)
	entry_items = |owned, { parameters, entered }|
		owned.slots
			.keep_if(|slot| slot < parameters and !entered.contains(slot))
			.join_map(|slot| taken_items(LoweringBasics.slot_place(slot)))

	## The runtime's two routines (the header's "THE BUFFER"). A program
	## that names neither has neither: the post-passes drop a routine no
	## label of the program reaches (RuntimePosts.roc).
	routine_items : List(Assembly.Statement)
	routine_items = {
		label = |name| "${OwnedLowering.append_routine}_${name}"
		append = [Emit.mark(OwnedLowering.append_routine)]
			.concat(RuntimeBuilders.unless_string_items({ reg: Rdi, label: label("other") }))
			.concat([
				Emit.save(Rdi),
				Emit.mov(Rdi, Rsi),
				Emit.call("runtime_text_of"),
				Emit.mov(Rsi, Rax),
				Emit.restore(Rdi),
				Emit.mov(Rax, Rdi),
			])
			.concat(RuntimeBuilders.unboxed_items(Rdi))
			.concat([
				Emit.load(Rdx, Emit.mem(Rsi, 0)),
				Emit.test(Rdx, Rdx),
				Emit.jcc(E, label("done")),
				Emit.load(Rcx, Emit.mem(Rdi, 0)),
				Emit.lea(
					R8,
					Emit.mem_index({
						base: Rcx,
						index: Rdx,
						displacement: 0,
					}),
				),
				# The capacity: the bytes the header says were asked for, less
				# the length's word and the hash's.
				Emit.load(R9, Emit.mem(Rdi, -8)),
				Emit.shl(R9, 17),
				Emit.shr(R9, 17),
				Emit.minus_imm(R9, 16),
				Emit.cmp(R8, R9),
				Emit.jcc(A, label("grow")),
				# `rdi` the buffer, `rcx` its length, `rsi` the piece, `rdx`
				# its length, `r8` the length after.
				Emit.mark(label("copy")),
				Emit.store(Emit.mem(Rdi, 0), R8),
				Emit.save(Rdi),
				Emit.lea(
					Rdi,
					Emit.mem_index({
						base: Rdi,
						index: Rcx,
						displacement: 8,
					}),
				),
				Emit.plus_imm(Rsi, 8),
				Emit.mov(Rcx, Rdx),
				Instruction(RepMovsb),
				Emit.restore(Rax),
				Emit.mov(Rcx, R8),
				Emit.plus_imm(Rcx, 7),
				Emit.bit_and_imm(Rcx, -8),
				Emit.zero(Rdx),
				Emit.store(
					Emit.mem_index({
						base: Rax,
						index: Rcx,
						displacement: 8,
					}),
					Rdx,
				),
			])
			.concat(RuntimeBuilders.boxed_string_items)
			.concat([
				Emit.mark(label("done")),
				Emit.ret,
				# No room: Roc's growth of the capacity in `r9`, at least the
				# length after.
				Emit.mark(label("grow")),
				Emit.test(R9, R9),
				Emit.jcc(Ne, label("some")),
				Emit.imm(R10, 64),
				Emit.jmp(label("grown")),
				Emit.mark(label("some")),
				Emit.mov(R10, R9),
				Emit.plus(R10, R9),
				Emit.cmp_imm(R9, 4096),
				Emit.jcc(B, label("grown")),
				Emit.cmp_imm(R9, 131072),
				Emit.jcc(A, label("grown")),
				Emit.plus(R10, R9),
				Emit.plus_imm(R10, 1),
				Emit.shr(R10, 1),
				Emit.mark(label("grown")),
				Emit.cmp(R10, R8),
				Emit.jcc(Ae, label("room")),
				Emit.mov(R10, R8),
				Emit.mark(label("room")),
				Emit.save(Rdi),
				Emit.save(Rsi),
				Emit.save(Rdx),
				Emit.save(R8),
				Emit.lea(Rdi, Emit.mem(R10, 8)),
				Emit.call(Heap.allocate(String)),
				Emit.restore(R8),
				Emit.restore(Rdx),
				Emit.restore(Rsi),
				Emit.restore(R10),
				# The old bytes into the new buffer, then the piece as with room.
				Emit.save(Rsi),
				Emit.load(Rcx, Emit.mem(R10, 0)),
				Emit.lea(Rdi, Emit.mem(Rax, 8)),
				Emit.lea(Rsi, Emit.mem(R10, 8)),
				Instruction(RepMovsb),
				Emit.restore(Rsi),
				Emit.load(Rcx, Emit.mem(R10, 0)),
				Emit.mov(Rdi, Rax),
				Emit.jmp(label("copy")),
				# Not a string: added as `+` adds, and the sum taken.
				Emit.mark(label("other")),
				Emit.call(Runtime.add),
				Emit.mov(Rdi, Rax),
				Emit.jmp(OwnedLowering.take_routine),
			])
		take_label = |name| "${OwnedLowering.take_routine}_${name}"
		take = [Emit.mark(OwnedLowering.take_routine), Emit.mov(Rax, Rdi)]
			.concat(RuntimeBuilders.unless_string_items({ reg: Rdi, label: take_label("done") }))
			.concat(RuntimeBuilders.unboxed_items(Rdi))
			.concat([
				Emit.load(R8, Emit.mem(Rdi, 0)),
				Emit.mov(R10, R8),
				Emit.cmp_imm(R10, 64),
				Emit.jcc(Ae, take_label("room")),
				Emit.imm(R10, 64),
				Emit.mark(take_label("room")),
				Emit.save(Rdi),
				Emit.save(R8),
				Emit.lea(Rdi, Emit.mem(R10, 8)),
				Emit.call(Heap.allocate(String)),
				Emit.restore(R8),
				Emit.restore(Rsi),
				Emit.store(Emit.mem(Rax, 0), R8),
				Emit.save(Rax),
				Emit.lea(Rdi, Emit.mem(Rax, 8)),
				Emit.plus_imm(Rsi, 8),
				Emit.mov(Rcx, R8),
				Instruction(RepMovsb),
				Emit.restore(Rax),
			])
			.concat(RuntimeBuilders.boxed_string_items)
			.concat([Emit.mark(take_label("done")), Emit.ret])
		append.concat(take)
	}
}

## Whether a kind holds no string to own: a number's sum is a number.
is_unowned_kind : LoweringBasics.Kind -> Bool
is_unowned_kind = |kind|
	match kind {
		Number | Boolean => True
		_ => LoweringBasics.is_integer(kind)
	}

## Whether the stack's place `place`, from the bottom, was loaded from an
## owned slot.
is_owned_origin : LoweringBasics.Site, { owned : LoweringBasics.Owned, place : U64 } -> Bool
is_owned_origin = |site, { owned, place }|
	match site.origins.get(place) {
		Ok(Slot(slot)) => owned.slots.contains(slot)
		_ => False
	}

## The statements that copy the value at `place` into a buffer of its own.
taken_items : X86.Mem -> List(Assembly.Statement)
taken_items = |place| [
	Emit.load(Rdi, place),
	Emit.call(OwnedLowering.take_routine),
	Emit.store(place, Rax),
]
