## This module keeps what a loop can't change out of its trips. The
## lowering reloads an array from the frame and untags it (`shl`, `shr`) at
## each `.length` and each item read or write, and loads its length and its
## items' address again each time; it tests an object's shape (FieldSlots'
## guard, 14 instructions) at each field read and write. A loop that never
## writes the array's or the object's variable, and changes no array's
## length or items and adds no key to an object, finds the same answers
## every trip.
##
## **THE PLAN** (`plans`, from the bytecode, before a function is lowered).
## Each loop (a `Loop` and its head, the outer ones of a nest first) is
## planned when:
##
## - every instruction from its head to its `Loop` is one `keeps_facts`
##   names: reads, arithmetic, the slots' loads and stores, the jumps, new
##   arrays and objects (which no older name reaches), and item and
##   property writes, whose ways in line change no length, no items'
##   address and no key, and whose slow ways find every fact again
##   (`refresh_items`, below); no call, no method but a pure one of the
##   global `Math` (`is_pure_math`: `Math.floor(a / b)` runs no code of the
##   program) or a conversion kava reserves (`is_conversion_call`:
##   `divTrunc(a, b)` runs none either), no `++` of an item or a property,
##   no `for ... of`, no spread,
##   no closure, no `try`;
## - no jump from outside it lands in it, its head included: the head is
##   reached by the fall from before, where the facts are loaded, and by
##   jumps from inside it alone (an outer `for (;;)` whose back jump lands
##   on an inner loop's head would skip the loads); none leaves it
##   backwards (Versioning's rule);
## - no place of it is a versioned loop's generic copy (`excluded`), which a
##   side exit enters mid-loop, past anything placed before its head.
##
## Its **arrays** are the slots a `LoadLocal` in it pushes as an item read's
## or write's receiver or a `.length`'s; its **fields** are each slot and
## key `o.k` reads, for a key FieldSlots expects at some place. A slot the
## loop writes is neither, and so is one a planned loop around it keeps
## already. Each array gets three slots past the frame's (`frame_size`), for
## its untagged record's address, its length and its items' address; each
## field one, for the address of its value in the object's entries, or 0.
##
## **THE LOWERING** (Lowering's `code_walk`). At a planned loop's head that
## only the instruction before falls to (no jump from before it lands
## there), the walk places the facts' loads before the head's label
## (`kept_loads`), for each planned slot whose kind there is an array
## (`is_array_kind`) or may be an object, so only the way in runs them and
## every jump back passes them by. A field's load is FieldSlots' guard: the
## value an object, its entries more than an expected place, and the entry
## there holding the key's literal; the value's address when it holds, 0
## when every guess misses. The loop never writes the slot, so it holds the
## same array or object all through the loop, and no instruction's way in
## line changes a length, an items' address or a key, so each fact holds at
## every instruction of the loop; an instruction's slow way that may (an
## item written past the end, a key added) runs `refresh_items`, the loads
## again, right after the runtime's call. The walk follows which stack
## place came from which slot (`origins_after`, forgotten where two ways
## meet), and a `.length`, an item read or write, and a field read or write
## of a place holding a kept array or field use the kept places
## (LoweringBasics' `kept`): no reload, untag or load of the record, and a
## field's value through its kept address after one `test`, its guard run
## in line only when the address is 0. A planned slot whose kind at the way
## in is neither, and a loop whose head a jump from before reaches, keep the
## code as it was.
##
## Registers renames the facts' places like any other (they are plain
## moves), and FrameValues drops the stack places' stores nothing loads any
## longer.
import js.Ast
import js.Bytecode
import js.Successors
import Assembly
import Boxing
import Emit
import LoweringBasics
import Runtime
import RuntimeBuilders
import ShapeGuards
import TypedLowering
import Versioning
import X86

LoopInvariants :: [].{

	## A planned loop: its head's place, its `Loop`'s, and what it keeps.
	LoopPlan : {
		head : U64,
		back : U64,
		kept : LoweringBasics.Kept,
	}

	## The code's planned loops (the header's rules), and its frame's size
	## with their slots. `field_slots` is FieldSlots' places for each key;
	## `held` the fields the function keeps already (ShapeGuards), which no
	## loop keeps again.
	plans : Bytecode.Code,
	{
		excluded : List(U64),
		field_slots : Dict(Str, List(U64)),
		held : List(LoweringBasics.KeptField),
		products : Set(U64),
	} -> { plans : List(LoopInvariants.LoopPlan), frame_size : U64 }
	plans = |code, { excluded, field_slots, held, products }| {
		var $plans = []
		var $frame = code.frame_size
		landed = LoopInvariants.landings(code.ops)
		for (head, back) in Versioning.loop_ranges(code) {
			if is_planned(code, { head, back, excluded, landed }) {
				body = code.ops.sublist({ start: head, len: back - head + 1 })
				written = Versioning.slots_written(body)
				around = $plans.keep_if(|plan| plan.head <= head and plan.back >= back)
				var $arrays = []
				var $fields = []
				var $products = []
				for (instruction, at) in body.map_with_index(|instruction, at| (instruction, at)) {
					# A product whose factors the loop never writes (`products`, the
					# allow-list TypedLowering's `hoistable_products` names): made
					# once before the head, into a slot of its own.
					place = head + at
					product_kept = |kept| kept.products.any(|product| product.at == place)
					back_by = |count|
						if at >= count {
							body.get(at - count)
						} else {
							Err(OutOfBounds)
						}
					match (instruction, back_by(2), back_by(1)) {
						(
							Binary(Multiply, _),
							Ok(LoadLocal(left)),
							Ok(LoadLocal(right)),
						)
						if products.contains(place)
							and !written.contains(left)
							and !written.contains(right)
							and !around.any(|plan| product_kept(plan.kept)) => {
							$products = $products.append({
								at: place,
								left,
								right,
								slot: $frame,
							})
							$frame = $frame + 1
						}
						_ => {}
					}
					match instruction {
						LoadLocal(slot) if !written.contains(slot) => {
							array_kept = |kept| kept.arrays.any(|array| array.slot == slot)
							new_array = !$arrays.any(|array| array.slot == slot)
							if new_array and is_array_use(
								body,
								at,
							) and !around.any(|plan| array_kept(plan.kept)) {
								$arrays = $arrays.append({
									slot,
									record: $frame,
									length: $frame + 1,
									items: $frame + 2,
								})
								$frame = $frame + 3
							}
							match body.get(at + 1) {
								Ok(GetProperty(key, _)) if key != "length" =>
									match field_slots.get(key) {
										Ok(guesses) => {
											named = { slot, key }
											kept_around = around.any(
												|plan| holds_field(plan.kept.fields, named),
											)
											kept_before = kept_around or holds_field(held, named)
											if !holds_field($fields, named) and !kept_before {
												$fields = $fields.append({
													slot,
													key,
													guesses,
													value_address: $frame,
												})
												$frame = $frame + 1
											}
										}
										Err(_) => {}
									}
								_ => {}
							}
						}
						_ => {}
					}
				}
				if !$arrays.is_empty() or !$fields.is_empty() or !$products.is_empty() {
					$plans = $plans.append({
						head,
						back,
						kept: {
							arrays: $arrays,
							fields: $fields,
							shapes: [],
							products: $products,
						},
					})
				}
			}
		}
		{ plans: $plans, frame_size: $frame }
	}

	## Whether the loop from `head` to `back` may be planned (the header's
	## rules), no place excluded (for CountedWalks).
	is_plannable : Bytecode.Code, { head : U64, back : U64 } -> Bool
	is_plannable = |code, { head, back }|
		is_planned(
			code,
			{
				head,
				back,
				excluded: [],
				landed: LoopInvariants.landings(code.ops),
			},
		)

	## What of a plan the way into its loop keeps, given the kinds there: its
	## arrays whose slot holds an array, its fields whose slot may hold an
	## object, and its products whose factors both hold `Integer`s.
	kept_at_entry : LoweringBasics.Kept, LoweringBasics.State -> LoweringBasics.Kept
	kept_at_entry = |kept, state| {
		kind_of = |slot|
			match state.slots.get(slot) {
				Ok(Ready(kind)) => Ok(kind)
				_ => Err(NotReady)
			}
		{
			arrays: kept.arrays.keep_if(
				|array|
					match kind_of(array.slot) {
						Ok(kind) => LoopInvariants.is_array_kind(kind)
						Err(_) => False
					},
			),
			fields: kept.fields.keep_if(
				|field|
					match kind_of(field.slot) {
						Ok(Object) | Ok(Value) => True
						_ => False
					},
			),
			shapes: kept.shapes,
			products: kept.products.keep_if(
				|product|
					match (kind_of(product.left), kind_of(product.right)) {
						(Ok(Integer(_)), Ok(Integer(_))) => True
						_ => False
					},
			),
		}
	}

	## The loads of the facts kept, before a loop's head (`piece` "in") or
	## after a slow way that may have changed them (`piece` "again"): each
	## array's record untagged, its length and its items' address, and each
	## field's guard, and on the way in, each product's `imul` (no test: its
	## `*` tests it, or the item read its sum indexes, TypedLowering's
	## `index_sums_of`; a slow way changes no factor, so it isn't made
	## again). Their labels are the site's. `kept_loads_items` emits them.
	kept_loads : LoweringBasics.Site,
	{
		kept : LoweringBasics.Kept,
		piece : Str,
	} -> LoopInvariants.KeptLoads
	kept_loads = |site, { kept, piece }| {
		in_shape = |field| kept.shapes.any(|shape| shape.fields.contains(field))
		# FieldSlots' guard of each kept field, `label` starting its labels.
		field_load = |field, at| {
			label = "kept_${piece}_${at.to_str()}"
			next_of = |guess| LoweringBasics.inner_label(site, "${label}_next_${guess.to_str()}")
			{
				field,
				key_label: LoweringBasics.text_label(site, field.key),
				guesses: field.guesses.map(|guess| { guess, next: next_of(guess) }),
				missed: LoweringBasics.inner_label(site, "${label}_missed"),
				found: LoweringBasics.inner_label(site, "${label}_found"),
			}
		}
		fields = kept.fields.drop_if(in_shape).map_with_index(field_load)
		products =
			if piece == "in" {
				kept.products
			} else {
				[]
			}
		{ arrays: kept.arrays, fields, products }
	}

	## The loads of the facts kept (`kept_loads`): each array's, each
	## field's guard (`FieldLoad`), and each product's `imul`, on the way in
	## alone.
	KeptLoads : {
		arrays : List(LoweringBasics.KeptArray),
		fields : List(LoopInvariants.FieldLoad),
		products : List(LoweringBasics.KeptProduct),
	}

	## FieldSlots' guard of a kept `field` (`field_guard_items`): the key's
	## literal at `key_label`, the label each guess's miss goes to
	## (`guesses`), and the labels where every guess `missed` and where one
	## was `found`.
	FieldLoad : {
		field : LoweringBasics.KeptField,
		key_label : Str,
		guesses : List({ guess : U64, next : Str }),
		missed : Str,
		found : Str,
	}

	## The statements of the facts' loads (`kept_loads`). They change `rax`,
	## `rcx`, `rdx` and `rdi`, which hold nothing between two instructions or
	## after the runtime's call of a slow way.
	kept_loads_items : LoopInvariants.KeptLoads -> List(Assembly.Statement)
	kept_loads_items = |
		{
			arrays: kept_arrays,
			fields: kept_fields,
			products: kept_products,
		},
	| {
		arrays = kept_arrays.join_map(
			|array|
				[Emit.load(Rdi, LoweringBasics.slot_place(array.slot))]
					.concat(RuntimeBuilders.unboxed_items(Rdi))
					.concat([
						Emit.store(LoweringBasics.slot_place(array.record), Rdi),
						Emit.load(Rax, Emit.mem(Rdi, 0)),
						Emit.store(LoweringBasics.slot_place(array.length), Rax),
						Emit.load(Rax, Emit.mem(Rdi, 16)),
						Emit.store(LoweringBasics.slot_place(array.items), Rax),
					]),
		)
		fields = kept_fields.join_map(field_guard_items)
		products = kept_products.join_map(
			|product| [
				Emit.load(Rax, LoweringBasics.slot_place(product.left)),
				Emit.load(Rcx, LoweringBasics.slot_place(product.right)),
				Instruction(Imul({ to: Rax, from: Rcx })),
				Emit.store(LoweringBasics.slot_place(product.slot), Rax),
			],
		)
		[arrays, fields, products].join()
	}

	## What a slow way whose runtime's call may change the kept facts does
	## after the call (`refresh`): the loads again of every fact the loops
	## around its site keep (`loads`), and the function's kept shapes tested
	## again (`checks`, ShapeGuards); nothing outside them.
	Refresh : { loads : LoopInvariants.KeptLoads, checks : List(ShapeGuards.ShapeCheck) }

	## The `Refresh` of a slow way at the site.
	refresh : LoweringBasics.Site -> LoopInvariants.Refresh
	refresh = |site| {
		loads: LoopInvariants.kept_loads(site, { kept: site.kept, piece: "again" }),
		checks: ShapeGuards.shape_checks(site, { shapes: site.kept.shapes, piece: "again" }),
	}

	## The statements of a slow way's `Refresh`.
	refresh_items : LoopInvariants.Refresh -> List(Assembly.Statement)
	refresh_items = |{ loads, checks }|
		LoopInvariants.kept_loads_items(loads).concat(ShapeGuards.shape_checks_items(checks))

	## Whether an instruction keeps every fact (the header's list, and
	## `keeps_facts_of` below).
	keeps_facts : Bytecode.Op -> Bool
	keeps_facts = |instruction| keeps_facts_of(instruction)

	## Whether a slot's kind says it holds an array, whose record has a
	## length and an items' address.
	is_array_kind : LoweringBasics.Kind -> Bool
	is_array_kind = |kind|
		match kind {
			Array(_) | Numbers | Integers(_) | Int32Items => True
			_ => False
		}

	## What the planned loops `plans` that hold `at` keep there, those the
	## walk loaded at their way in (`active`, each its plan's head and what
	## it kept).
	kept_at : List(LoopInvariants.LoopPlan), U64 -> LoweringBasics.Kept
	kept_at = |active_plans, at| {
		holding = active_plans.keep_if(|plan| plan.head <= at and at <= plan.back)
		{
			arrays: holding.join_map(|plan| plan.kept.arrays),
			fields: holding.join_map(|plan| plan.kept.fields),
			shapes: [],
			products: holding.join_map(|plan| plan.kept.products),
		}
	}

	## Whether anything is kept.
	is_kept : LoweringBasics.Kept -> Bool
	is_kept = |kept| !kept.arrays.is_empty() or !kept.fields.is_empty() or !kept.products.is_empty()

	## For each place of the code, and the place past its end, whether a jump
	## lands there: found once for the code, so each call's test of its run
	## looks at those places alone.
	landings : List(Bytecode.Op) -> List(Bool)
	landings = |instructions| {
		var $landed = List.repeat(False, instructions.len() + 1)
		for (instruction, at) in instructions.map_with_index(|instruction, at| (instruction, at)) {
			match Successors.target_of(Successors.of(instruction, at)) {
				Ok(target) => {
					$landed = $landed.set(
						target,
						True,
					) ?? crash "LoopInvariants.landings: a jump past the code"
				}
				Err(NoJump) => {}
			}
		}
		$landed
	}

	## Whether the `CallMethod` at `at` calls one of `names` on the global
	## `owner` (`Math`, `console`), as the lowering finds it: its look-up is
	## found back through the straight run of instructions that make its
	## arguments, where no jump lands (`landed`, from `landings`), and is of
	## one of `names` on the builtin itself, `LoadBuiltin` of the place
	## `Ast.global_names_of(Core)` names `owner` (BuiltinLowering's
	## `builtin_items`). No program can shadow or assign the builtin: a local
	## or a parameter of that name is a `LoadLocal`, and an assignment to the
	## builtin throws.
	is_builtin_call : List(Bytecode.Op),
	{
		at : U64,
		landed : List(Bool),
		owner : Str,
		names : List(Str),
	} -> Bool
	is_builtin_call = |instructions, { at, landed, owner, names }|
		match instructions.get(at) {
			Ok(CallMethod({ name, site: { count, written: _, at: _ } })) =>
				match callee_of_call(instructions, { at, count }) {
					Ok(lookup) =>
						match instructions.get(lookup) {
							Ok(MethodLookup(_, _)) =>
								lookup > 0
									and is_builtin_load(instructions, { at: lookup - 1, owner })
									and names.contains(name)
									and !landed.sublist({
										start: lookup,
										len: at - lookup + 1,
									}).any(|lands| lands)
							_ => False
						}
					Err(_) => False
				}
			_ => False
		}

	## A field read in line through its kept address (`value_address`),
	## into `receiver`, when it isn't 0; else, at `full`, `guarded`,
	## FieldSlots' read as it was, which ends at the label `done`.
	field_read_items : {
		value_address : X86.Mem,
		full : Str,
		receiver : X86.Mem,
		done : Str,
		guarded : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	field_read_items = |{ value_address, full, receiver, done, guarded }| {
		[
			Emit.load(Rdi, value_address),
			Emit.test(Rdi, Rdi),
			Emit.jcc(E, full),
			Emit.load(Rax, Emit.mem(Rdi, 0)),
			Emit.store(receiver, Rax),
			Emit.jmp(done),
			Emit.mark(full),
		]
			.concat(guarded)
	}

	## A field written in line through its kept address (`value_address`),
	## from `value_place`, when it isn't 0; else, at `full`, `guarded`,
	## FieldSlots' write as it was, which ends at the label `done`.
	field_write_items : {
		value_address : X86.Mem,
		full : Str,
		value_place : X86.Mem,
		done : Str,
		guarded : List(Assembly.Statement),
	} -> List(Assembly.Statement)
	field_write_items = |{ value_address, full, value_place, done, guarded }| {
		[
			Emit.load(Rdi, value_address),
			Emit.test(Rdi, Rdi),
			Emit.jcc(E, full),
			Emit.load(Rax, value_place),
			Emit.store(Emit.mem(Rdi, 0), Rax),
			Emit.jmp(done),
			Emit.mark(full),
		]
			.concat(guarded)
	}

	## Where each stack place came from after `instruction`, `after` places
	## deep after it, given where they came from before it. An instruction
	## whose effect on the stack isn't one of those below, or doesn't leave
	## it `after` deep, leaves every place unknown.
	origins_after : List(LoweringBasics.StackOrigin),
	{
		instruction : Bytecode.Op,
		after : U64,
	} -> List(LoweringBasics.StackOrigin)
	origins_after = |origins, { instruction, after }| {
		depth = origins.len()
		top = |down| origins.get(depth - 1 - down) ?? Unknown
		replaced = |taken, given|
			if depth < taken {
				Err(Unsure)
			} else {
				Ok(origins.take_first(depth - taken).concat(List.repeat(Unknown, given)))
			}
		stale = |slot|
			origins.map(
				|origin|
					match origin {
						Slot(held) if held == slot => Unknown
						_ => origin
					},
			)
		made = match instruction {
			LoadLocal(slot) => Ok(origins.append(Slot(slot)))
			Duplicate if depth >= 1 => Ok(origins.append(top(0)))
			DuplicatePair if depth >= 2 => Ok(origins.append(top(1)).append(top(0)))
			Swap if depth >= 2 => Ok(origins.take_first(depth - 2).append(top(0)).append(top(1)))
			Nip if depth >= 2 => Ok(origins.take_first(depth - 2).append(top(0)))
			Rotate if depth >= 3 => {
				below = origins.take_first(depth - 3)
				Ok(below.append(top(1)).append(top(0)).append(top(2)))
			}
			StoreLocal(slot) => Ok(stale(slot))
			SetLocal(slot) if depth >= 1 => Ok(stale(slot).take_first(depth - 1))
			Pop | JumpIfFalse(_) => replaced(1, 0)
			PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => replaced(
				0,
				1,
			)
			LoadBoxed(_) | LoadBuiltin(_) => replaced(0, 1)
			Unary(_, _) | GetProperty(_, _) => replaced(1, 1)
			Binary(_, _) | GetIndex(_) | SetProperty(_, _) => replaced(2, 1)
			SetIndex(_) => replaced(3, 1)
			MethodLookup(_, _) => replaced(1, 2)
			CallMethod({ name: _, site: { count, written: _, at: _ } }) => replaced(count + 2, 1)
			_ => Err(Unsure)
		}
		match made {
			Ok(list) if list.len() == after => list
			_ => List.repeat(Unknown, after)
		}
	}
}

## FieldSlots' guard of a kept field, from its slot: the address of the
## key's value at the first expected place whose entry holds the key's
## literal, or 0, stored in the field's slot.
field_guard_items : LoopInvariants.FieldLoad -> List(Assembly.Statement)
field_guard_items = |{ field, key_label, guesses, missed, found }| {
	tests = guesses.join_map(
		|{ guess, next }| {
			entry = 16 * guess.to_i64_wrap()
			[
				Emit.cmp_imm(Rcx, guess.to_i64_wrap()),
				Emit.jcc(Be, next),
				Emit.load(Rax, Emit.mem(Rdi, entry)),
				Emit.cmp(Rax, Rdx),
				Emit.jcc(Ne, next),
				Emit.lea(Rax, Emit.mem(Rdi, entry + 8)),
				Emit.jmp(found),
				Emit.mark(next),
			]
		},
	)
	[Emit.load(Rdi, LoweringBasics.slot_place(field.slot))]
		.concat(RuntimeBuilders.tag_load_items(Rdi))
		.concat([Emit.cmp_imm(Rcx, Boxing.object_tag), Emit.jcc(Ne, missed)])
		.concat(RuntimeBuilders.unboxed_items(Rdi))
		.concat([
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
			Emit.load(Rdi, Emit.mem(Rdi, 16)),
			Emit.address_of(Rdx, key_label),
		])
		.concat(tests)
		.concat([
			Emit.mark(missed),
			Emit.zero(Rax),
			Emit.mark(found),
			Emit.store(LoweringBasics.slot_place(field.value_address), Rax),
		])
}

## Whether the fields hold one of `slot` and `key`.
holds_field : List(LoweringBasics.KeptField), { slot : U64, key : Str } -> Bool
holds_field = |fields, { slot, key }| fields.any(|field| field.slot == slot and field.key == key)

## Whether a loop may be planned: at least one instruction besides its
## `Loop`, each one `keeps_facts` names, no jump from outside it to any of
## its places, its head included (so the head is reached by the fall from
## before and by jumps from inside it alone), none out backwards, and no
## place excluded. `landed` is the code's
## `landings`.
is_planned : Bytecode.Code,
{
	head : U64,
	back : U64,
	excluded : List(U64),
	landed : List(Bool),
} -> Bool
is_planned = |code, { head, back, excluded, landed }| {
	if back < head + 1 {
		return False
	}
	inside = |place| place >= head and place <= back
	if excluded.any(inside) {
		return False
	}
	for (instruction, at) in code.ops.map_with_index(|instruction, at| (instruction, at)) {
		keeps =
			keeps_facts_of(instruction)
				or is_pure_math(code.ops, { at, landed })
				or is_conversion_call(code.ops, { at, landed })
		if inside(at) and !keeps {
			return False
		}
		crossing = match Successors.target_of(Successors.of(instruction, at)) {
			Ok(target) => {
				leaves_backwards = inside(at) and target < head
				# The head too: its way in is the fall from before alone, the one
				# way the kept facts are loaded on (Lowering's `code_walk`), so a
				# jump from outside to the head (an outer `for (;;)`'s back
				# jump, a forward jump past what comes before) refuses the plan.
				enters = !inside(at) and inside(target)
				leaves_backwards or enters
			}
			Err(NoJump) => False
		}
		if crossing {
			return False
		}
	}
	True
}

## Whether the value the `LoadLocal` at `at` pushes is next an item read's
## or write's receiver, or the receiver of a `.length`.
is_array_use : List(Bytecode.Op), U64 -> Bool
is_array_use = |body_instructions, at|
	match body_instructions.get(at + 1) {
		Ok(GetProperty("length", _)) => True
		_ => Versioning.receiver_use(body_instructions, at)
	}

## Whether an instruction's way in line changes no array's length or items'
## address and adds no key to an object, whatever it is given, and runs no
## code of the program: what changes them is a slow way's runtime call,
## after which the facts are loaded again (the header's list).
keeps_facts_of : Bytecode.Op -> Bool
keeps_facts_of = |instruction|
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => True
		Pop | Duplicate | DuplicatePair | Nip | Swap | Rotate => True
		LoadLocal(_) | StoreLocal(_) | SetLocal(_) => True
		LoadBoxed(_) | PeekBoxed(_) | StoreBoxed(_) | LoadBuiltin(_) => True
		MissingName(_) | ThrowUnready(_) | ThrowConstant(_) | Refuse(_) => True
		AppendLocal(_) | UpdateLocal(_) => True
		Unary(_, _) | Binary(_, _) | TemplatePart(_, _) => True
		Jump(_) | Loop(_) | JumpIfFalse(_) | JumpIfSame(_) | ShortIfNullish(_) => True
		SkipIfFalsy(_) | SkipIfTruthy(_) | SkipIfDefined(_) | SkipIfNotUndefined(_) => True
		MakeArray(_) | NewObject | SetField(_) | InstanceOf(_) => True
		GetProperty(_, _) | GetIndex(_) | SetProperty(_, _) | SetIndex(_) => True
		Return | Throw(_) | Finish => True
		_ => False
	}

## The functions of `Math` that only compute a number from numbers: the
## runtime's routines and `pow`.
pure_math_names : List(Str)
pure_math_names = Runtime.math_functions.append("pow")

## Whether the instruction at `at` is a look-up or a call of one of
## `pure_math_names` on the global `Math` (a call as `is_builtin_call` finds
## it), which keeps every fact. Such a call runs no code of the program: the
## lowering takes each argument as a number, an `Integer` as it is, and
## stops the program at any other value before the call (BuiltinLowering's
## `static_call_items`), so no `valueOf` runs; and the routine reads only
## the numbers it is given.
is_pure_math : List(Bytecode.Op), { at : U64, landed : List(Bool) } -> Bool
is_pure_math = |instructions, { at, landed }|
	match instructions.get(at) {
		Ok(MethodLookup(name, _)) =>
			at > 0
				and is_builtin_load(instructions, { at: at - 1, owner: "Math" })
				and pure_math_names.contains(name)
		Ok(CallMethod(_)) =>
			LoopInvariants.is_builtin_call(
				instructions,
				{
					at,
					landed,
					owner: "Math",
					names: pure_math_names,
				},
			)
		_ => False
	}

## Whether the instruction at `at` is a `Call` of a conversion kava
## reserves (TypedLowering's `conversion_names`: `divTrunc`, `toI64`, ...),
## its callee the `MissingName` of that name found back through the straight
## run of instructions that make its arguments, where no jump lands. Such a
## call runs no code of the program and keeps every fact: in a program with
## kava's traps it is lowered in line (TypedLowering's `conversion_way`), its
## arguments numbers kava proved, and its only way out is a trap's stop; in
## one without, the `MissingName` throws node's ReferenceError first, so the
## call is never reached. A program's own function of that name is no
## `MissingName`: kava refuses the name, and plain code loads it as a local.
is_conversion_call : List(Bytecode.Op), { at : U64, landed : List(Bool) } -> Bool
is_conversion_call = |instructions, { at, landed }|
	match instructions.get(at) {
		Ok(Call({ count, written: _, at: _ })) =>
			match callee_of_call(instructions, { at, count }) {
				Ok(callee) =>
					match instructions.get(callee) {
						Ok(MissingName({ name, at: _ })) =>
							TypedLowering.conversion_names.contains(name)
								and !landed.sublist({
									start: callee + 1,
									len: at - callee,
								}).any(|lands| lands)
						_ => False
					}
				Err(_) => False
			}
		_ => False
	}

## The place of the instruction that pushed the function a call at `at`
## calls, `count` arguments above it (a `CallMethod`'s `MethodLookup`, a
## `Call`'s `MissingName`), followed back through the straight run of
## instructions that make the arguments: the first whose value is the one
## at that depth, as the first value it pushes.
callee_of_call : List(Bytecode.Op), { at : U64, count : U64 } -> Try(U64, [NotFound])
callee_of_call = |instructions, { at, count }| {
	var $depth = count
	var $place = at
	while $place > 0 {
		$place = $place - 1
		instruction = instructions.get($place) ?? crash "LoopInvariants.callee_of_call: a place"
		effect = straight_effect(instruction)?
		if $depth < effect.given {
			return if $depth == 0 {
				Ok($place)
			} else {
				Err(NotFound)
			}
		}
		$depth = $depth - effect.given + effect.taken
	}
	Err(NotFound)
}

## Whether the instruction at `at` reads the global `owner`.
is_builtin_load : List(Bytecode.Op), { at : U64, owner : Str } -> Bool
is_builtin_load = |instructions, { at, owner }|
	match instructions.get(at) {
		Ok(LoadBuiltin(place)) => Ast.global_names_of(Core).get(place) == Ok(owner)
		_ => False
	}

## How an instruction that may make a call's arguments moves the stack, for
## straight instructions alone: no jump.
straight_effect : Bytecode.Op -> Try({ taken : U64, given : U64 }, [NotFound])
straight_effect = |instruction| {
	pushed = Ok({ taken: 0, given: 1 })
	match instruction {
		PushNumber(_) | PushText(_) | PushBoolean(_) | PushNull | PushUndefined => pushed
		LoadLocal(_) | LoadBoxed(_) | LoadBuiltin(_) | MissingName(_) => pushed
		Unary(_, _) | GetProperty(_, _) => Ok({ taken: 1, given: 1 })
		Binary(_, _) | GetIndex(_) => Ok({ taken: 2, given: 1 })
		Duplicate => Ok({ taken: 1, given: 2 })
		Swap => Ok({ taken: 2, given: 2 })
		MethodLookup(_, _) => Ok({ taken: 1, given: 2 })
		CallMethod({ name: _, site: { count, written: _, at: _ } }) =>
			Ok({ taken: count + 2, given: 1 })
		_ => Err(NotFound)
	}
}
