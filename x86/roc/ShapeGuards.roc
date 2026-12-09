## This module keeps an object's shape for a whole function. FieldSlots
## tests an object's entries at each field read and write (17 instructions,
## nearly all guard), and LoopInvariants keeps that guard's answer through
## a loop with no call. Here a function guards each object slot it never
## writes (a parameter) once at its entry, and each slot it writes once (a
## `const`) right after that write, for every key it reads of it inside a
## loop LoopInvariants can't keep a field through (one with a call), and
## then reads those fields through the addresses the guard found. A key read
## only outside such loops is read about once a call, as often as the guard
## would run, so it is left to FieldSlots.
##
## **THE PLAN** (`plan`, from the bytecode, before a function is lowered).
## A slot is planned when no instruction writes it, or one `StoreLocal` or
## `SetLocal` outside every loop does (so it runs at most once a call, and
## a guard it skips leaves the 0s the entry stored); no instruction makes
## or names a cell in it; and the function reads at least one of its keys
## that FieldSlots expects at some place (`LoadLocal` then `GetProperty`)
## inside a loop with an instruction that may change a shape, more often
## than such instructions appear in those loops (each costs a test, below,
## so a slot read less often there is left alone). A function is planned only when
## no instruction that may change a shape (one LoopInvariants'
## `keeps_facts` doesn't name) also jumps, so each test again below stands
## on every way out of it. A function with a `try` is never planned (the
## caller's rule, as for the loops). Each shape gets two slots past the
## frame's, for its entries' address and their count when guarded, and each
## field one, for its value's address there.
##
## **THE GUARD** (`shape_guards_items`): the slot holds an object, its entries are
## more than an expected place of each key, and the entry there holds the
## key's literal; then every field's value address, the entries' address
## and their count are stored. If any key misses, every address and the
## entries' address are 0, so a shape is kept whole or not at all, and a
## read through 0 takes FieldSlots' guarded way, as before.
##
## **WHY IT STAYS TRUE.** The slot is not written after its guard, so it
## holds the same object. An object's entries change only when a key is
## added (appended, or an index key put in among them, which moves the
## entries after it up one): either way their count grows, and a new
## allocation changes their address. No key is ever deleted (the subset has
## no `delete`, ObjectTable's header), and a write to a key the object has
## is in place. So while the entries' address and count are those the guard
## saw, every address it stored still holds its key's value. After an
## instruction that may add a key (a call, a slow property or index write's
## runtime call), `shape_checks` compares the two and, when either changed,
## gives the shape up for the rest of the call (every address 0, so each
## read takes FieldSlots' guarded way: a shape that changes mid-call is
## rare, and a test kept small at every call is worth more); a call to a
## function that adds no key anywhere (KnownFunctions' `adds_no_key`)
## needs no test at all.
import js.Bytecode
import js.Successors
import js.Compile
import js.Parser
import Assembly
import Boxing
import Emit
import LoweringBasics
import RuntimeBuilders
import Versioning

ShapeGuards :: [].{

	## A function's planned shapes, whether each slot is written once (so
	## guarded after that write, not at the entry), and its frame's size with
	## their slots.
	ShapePlan : {
		shapes : List(LoweringBasics.KeptShape),
		written_once_slots : List(U64),
		frame_size : U64,
	}

	## The planned shapes of `code` (the header's rules). `keeps_facts` is
	## LoopInvariants', `field_slots` FieldSlots' places for each key.
	plan : Bytecode.Code,
	{
		field_slots : Dict(Str, List(U64)),
		keeps_facts : Bytecode.Op -> Bool,
	} -> ShapeGuards.ShapePlan
	plan = |code, { field_slots, keeps_facts }| {
		nothing = { shapes: [], written_once_slots: [], frame_size: code.frame_size }
		loops = Versioning.loop_ranges(code)
		# The loops LoopInvariants can't keep a field through: those with an
		# instruction that may change a shape.
		changing = loops.keep_if(
			|(head, back)|
				code.ops.sublist({
					start: head,
					len: back - head + 1,
				}).any(|instruction| !keeps_facts(instruction)),
		)
		hot = |at| changing.any(|(head, back)| head <= at and at <= back)
		# Most functions read no field in such a loop: they stop here, before
		# any walk of a slot's own.
		# A slot's reads in those loops must outnumber the instructions there
		# that may change a shape, each of which costs a test.
		changers = code.ops.map_with_index(|instruction, at| (instruction, at)).count_if(
			|(instruction, at)| hot(at) and !keeps_facts(instruction),
		)
		candidates = hot_read_slots(code.ops, { field_slots, hot }).keep_if(
			|slot| hot_reads(code.ops, { slot, field_slots, hot }) > changers,
		)
		if candidates.is_empty() {
			return nothing
		}
		jumping_change = code.ops.map_with_index(|instruction, at| (instruction, at)).any(
			|(instruction, at)| !keeps_facts(instruction) and has_target(instruction, at),
		)
		if jumping_change {
			return nothing
		}
		var $frame = code.frame_size
		var $shapes = []
		var $once = []
		for slot in candidates {
			writes = code.ops.count_if(|instruction| writes_slot(instruction, slot))
			plain = code.ops.count_if(|instruction| plainly_writes(instruction, slot))
			celled = names_cell(code, slot)
			looped = code.ops.map_with_index(|instruction, at| (instruction, at)).any(
				|(instruction, at)|
					plainly_writes(instruction, slot)
						and loops.any(|(head, back)| head <= at and at <= back),
			)
			once = writes == 1 and plain == 1 and !looped
			if !celled and (writes == 0 or once) {
				keys = read_keys(code.ops, { slot, field_slots, hot })
				if !keys.is_empty() {
					entries_seen = $frame
					count_seen = $frame + 1
					fields = keys.map_with_index(
						|(key, guesses), at| {
							slot,
							key,
							guesses,
							value_address: $frame + 2 + at,
						},
					)
					$frame = $frame + 2 + keys.len()
					$shapes = $shapes.append({ slot, entries_seen, count_seen, fields })
					if writes == 1 {
						$once = $once.append(slot)
					}
				}
			}
		}
		{
			shapes: $shapes,
			written_once_slots: $once,
			frame_size: $frame,
		}
	}

	## What a function keeps for its plan: the shapes and their fields.
	kept_of : ShapeGuards.ShapePlan -> LoweringBasics.Kept
	kept_of = |planned| {
		arrays: [],
		fields: planned.shapes.join_map(|shape| shape.fields),
		shapes: planned.shapes,
		products: [],
	}

	## The function's entry: each shape of a slot no instruction writes
	## guarded when its kind there may be an object, and every other one's
	## addresses 0. `kind_of` gives a slot's kind at the entry.
	entry_guards : LoweringBasics.Site,
	{
		planned : ShapeGuards.ShapePlan,
		kind_of : U64 -> LoweringBasics.Kind,
	} -> List(ShapeGuards.ShapeGuard)
	entry_guards = |site, { planned, kind_of }|
		planned.shapes.map_with_index(
			|shape, at| {
				once = planned.written_once_slots.contains(shape.slot)
				if !once and may_be_object(kind_of(shape.slot)) {
					Guarded(guard_of(site, { shape, label: "shape_in_${at.to_str()}" }))
				} else {
					Zeroed(shape)
				}
			},
		)

	## After the one write of a slot written once: its shape guarded when the
	## kind written may be an object, else its addresses 0; nothing for any
	## other slot.
	written_guards : LoweringBasics.Site,
	{
		planned : ShapeGuards.ShapePlan,
		slot : U64,
		kind : LoweringBasics.Kind,
	} -> List(ShapeGuards.ShapeGuard)
	written_guards = |site, { planned, slot, kind }|
		match planned.shapes.find_first(|shape| shape.slot == slot) {
			Ok(shape) if planned.written_once_slots.contains(slot) =>
				if may_be_object(kind) {
					[Guarded(guard_of(site, { shape, label: "shape_set" }))]
				} else {
					[Zeroed(shape)]
				}
			_ => []
		}

	## How a shape is set where it is guarded (`entry_guards`,
	## `written_guards`): by its guard's tests (`Guarded`), or its addresses
	## 0 (`Zeroed`), where the slot may hold no object or is written later.
	ShapeGuard : [Guarded(ShapeGuards.ShapeTest), Zeroed(LoweringBasics.KeptShape)]

	## A shape's guard (the header's), with its labels: where a miss goes
	## (`missed`), where the guard ends (`done`), and each field's test.
	ShapeTest : {
		shape : LoweringBasics.KeptShape,
		fields : List(ShapeGuards.FieldTest),
		missed : Str,
		done : Str,
	}

	## A field's test in a shape's guard: its key's literal at `key_label`,
	## the label each guess's miss goes to (`guesses`), and `found`, where a
	## hit stores the address of its value at `value_address`.
	FieldTest : {
		value_address : U64,
		key_label : Str,
		guesses : List({ guess : U64, next : Str }),
		found : Str,
	}

	## The statements of the guards (`ShapeGuard`): each guard checks the
	## slot holds an object, then every field's value address, the entries'
	## address and count, or 0 in each address when the slot holds no object
	## or any key misses. They change `rax`, `rcx`, `rdx` and `rdi`.
	shape_guards_items : List(ShapeGuards.ShapeGuard) -> List(Assembly.Statement)
	shape_guards_items = |guards|
		guards.join_map(
			|guarded|
				match guarded {
					Guarded({ shape, fields, missed, done }) => {
						tests = fields.join_map(
							|{ value_address, key_label, guesses, found }| {
								guessed = guesses.join_map(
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
								[Emit.address_of(Rdx, key_label)]
									.concat(guessed)
									.concat([
										Emit.jmp(missed),
										Emit.mark(found),
										Emit.store(LoweringBasics.slot_place(value_address), Rax),
									])
							},
						)
						[Emit.load(Rdi, LoweringBasics.slot_place(shape.slot))]
							.concat(RuntimeBuilders.tag_load_items(Rdi))
							.concat([Emit.cmp_imm(Rcx, Boxing.object_tag), Emit.jcc(Ne, missed)])
							.concat(RuntimeBuilders.unboxed_items(Rdi))
							.concat([
								Emit.load(Rcx, Emit.mem(Rdi, 0)),
								Emit.load(Rdi, Emit.mem(Rdi, 16)),
							])
							.concat(tests)
							.concat([
								Emit.store(LoweringBasics.slot_place(shape.entries_seen), Rdi),
								Emit.store(LoweringBasics.slot_place(shape.count_seen), Rcx),
								Emit.jmp(done),
								Emit.mark(missed),
							])
							.concat(zero_items(shape))
							.append(Emit.mark(done))
					}
					Zeroed(shape) => zero_items(shape)
				},
		)

	## The slot an instruction writes plainly (`StoreLocal`, `SetLocal`).
	plain_write : Bytecode.Op -> Try(U64, [NoWrite])
	plain_write = |instruction|
		match instruction {
			StoreLocal(slot) | SetLocal(slot) => Ok(slot)
			_ => Err(NoWrite)
		}

	## After an instruction that may add a key: each shape whose guard held
	## (its entries' address not 0) and whose entries' address or count
	## changed since is given up, its addresses 0, for the rest of the call
	## (the header's rule): each shape's `ShapeCheck` at the site, `piece`
	## naming its labels.
	shape_checks : LoweringBasics.Site,
	{
		shapes : List(LoweringBasics.KeptShape),
		piece : Str,
	} -> List(ShapeGuards.ShapeCheck)
	shape_checks = |site, { shapes, piece }|
		shapes.map_with_index(
			|shape, at| {
				label = "shape_${piece}_${at.to_str()}"
				{
					shape,
					same: LoweringBasics.inner_label(site, "${label}_same"),
					again: LoweringBasics.inner_label(site, "${label}_again"),
				}
			},
		)

	## The check of a kept `shape` after an instruction that may add a key
	## (`shape_checks`): its labels where it stays the `same` and where it
	## changed and is given up (`again`).
	ShapeCheck : {
		shape : LoweringBasics.KeptShape,
		same : Str,
		again : Str,
	}

	## The statements of the checks (`shape_checks`). They change `rax`,
	## `rcx` and `rdi`.
	shape_checks_items : List(ShapeGuards.ShapeCheck) -> List(Assembly.Statement)
	shape_checks_items = |checks|
		checks.join_map(
			|{ shape, same, again }| {
				[
					Emit.load(Rax, LoweringBasics.slot_place(shape.entries_seen)),
					Emit.test(Rax, Rax),
					Emit.jcc(E, same),
					Emit.load(Rdi, LoweringBasics.slot_place(shape.slot)),
				]
					.concat(RuntimeBuilders.unboxed_items(Rdi))
					.concat([
						Emit.load(Rcx, Emit.mem(Rdi, 16)),
						Emit.cmp(Rax, Rcx),
						Emit.jcc(Ne, again),
						Emit.load(Rcx, Emit.mem(Rdi, 0)),
						Emit.load(Rax, LoweringBasics.slot_place(shape.count_seen)),
						Emit.cmp(Rax, Rcx),
						Emit.jcc(E, same),
						Emit.mark(again),
					])
					.concat(zero_items(shape))
					.append(Emit.mark(same))
			},
		)
}

## The `ShapeTest` of `shape` at the site, `label` starting its labels.
guard_of : LoweringBasics.Site,
{
	shape : LoweringBasics.KeptShape,
	label : Str,
} -> ShapeGuards.ShapeTest
guard_of = |site, { shape, label }| {
	field_test = |field, at| {
		next_of = |guess|
			LoweringBasics.inner_label(site, "${label}_next_${at.to_str()}_${guess.to_str()}")
		{
			value_address: field.value_address,
			key_label: LoweringBasics.text_label(site, field.key),
			guesses: field.guesses.map(|guess| { guess, next: next_of(guess) }),
			found: LoweringBasics.inner_label(site, "${label}_found_${at.to_str()}"),
		}
	}
	{
		shape,
		fields: shape.fields.map_with_index(field_test),
		missed: LoweringBasics.inner_label(site, "${label}_missed"),
		done: LoweringBasics.inner_label(site, "${label}_done"),
	}
}

## Every address of a shape 0, its entries' address among them.
zero_items : LoweringBasics.KeptShape -> List(Assembly.Statement)
zero_items = |shape|
	[Emit.zero(Rax), Emit.store(LoweringBasics.slot_place(shape.entries_seen), Rax)].concat(
		shape.fields.map(|field| Emit.store(LoweringBasics.slot_place(field.value_address), Rax)),
	)

## Whether a slot of this kind may hold an object.
may_be_object : LoweringBasics.Kind -> Bool
may_be_object = |kind|
	match kind {
		Object | Value => True
		_ => False
	}

## The slots whose key some place `hot` names reads (`LoadLocal` then
## `GetProperty`, a key FieldSlots expects at some place), each once, in
## order.
hot_read_slots : List(Bytecode.Op),
{
	field_slots : Dict(Str, List(U64)),
	hot : U64 -> Bool,
} -> List(U64)
hot_read_slots = |instructions, { field_slots, hot }| {
	var $out = []
	for at in 0..<instructions.len() {
		match (instructions.get(at), instructions.get(at + 1)) {
			(Ok(LoadLocal(slot)), Ok(GetProperty(key, _))) if key != "length" and hot(at) =>
				if !$out.contains(slot) and field_slots.contains(key) {
					$out = $out.append(slot)
				}
			_ => {}
		}
	}
	$out
}

## The keys read of `slot` (`LoadLocal` then `GetProperty`, not `length`)
## at a place `hot` names that FieldSlots expects at some place, each once,
## with those places.
read_keys : List(Bytecode.Op),
{
	slot : U64,
	field_slots : Dict(Str, List(U64)),
	hot : U64 -> Bool,
} -> List((Str, List(U64)))
read_keys = |instructions, { slot, field_slots, hot }| {
	var $keys = []
	for at in 0..<instructions.len() {
		match (instructions.get(at), instructions.get(at + 1)) {
			(
				Ok(LoadLocal(read)),
				Ok(GetProperty(key, _)),
			) if read == slot and key != "length" and hot(at) =>
				match field_slots.get(key) {
					Ok(guesses) if !$keys.any(|(held, _)| held == key) => {
						$keys = $keys.append((key, guesses))
					}
					_ => {}
				}
			_ => {}
		}
	}
	$keys
}

## How many reads of `slot`'s keys (`LoadLocal` then `GetProperty`, a key
## FieldSlots expects) there are at places `hot` names.
hot_reads : List(Bytecode.Op),
{
	slot : U64,
	field_slots : Dict(Str, List(U64)),
	hot : U64 -> Bool,
} -> U64
hot_reads = |instructions, { slot, field_slots, hot }|
	instructions.map_with_index(|instruction, at| (instruction, at)).count_if(
		|(instruction, at)|
			match (instruction, instructions.get(at + 1)) {
				(LoadLocal(read), Ok(GetProperty(key, _))) =>
					read == slot and key != "length" and hot(at) and field_slots.contains(key)
				_ => False
			},
	)

## Whether an instruction writes a slot of the frame in any way.
writes_slot : Bytecode.Op, U64 -> Bool
writes_slot = |instruction, slot|
	match instruction {
		StoreLocal(written) | SetLocal(written) => written == slot
		UpdateLocal({ slot: written, step: _ }) => written == slot
		AppendLocal({ slot: written, at: _ }) => written == slot
		IterNext({ slot: written, exit: _ }) => written == slot
		_ => False
	}

## Whether an instruction is a plain write of the slot.
plainly_writes : Bytecode.Op, U64 -> Bool
plainly_writes = |instruction, slot|
	match ShapeGuards.plain_write(instruction) {
		Ok(written) => written == slot
		Err(NoWrite) => False
	}

## Whether a code makes, names or captures a cell in the slot.
names_cell : Bytecode.Code, U64 -> Bool
names_cell = |code, slot| {
	captured = code.entry.any(
		|step|
			match step {
				CapturedBox({ slot: held, capture: _ }) => held == slot
				FreshBox(held) | FilledBox(held) => held == slot
			},
	)
	captured
		or code.ops.any(
			|instruction|
				match instruction {
					NewBox(held) | CopyBox(held) | SetBoxed(held) | PeekBoxed(held) => held == slot
					LoadBoxed(named) => named.slot == slot
					StoreBoxed(assigned) => assigned.slot == slot
					UpdateBoxed(updated) => updated.slot == slot
					MakeClosure({ code: _, captures, definition: _ }) => captures.contains(slot)
					_ => False
				},
		)
}

## Whether an instruction may jump (anything but falling to the next).
has_target : Bytecode.Op, U64 -> Bool
has_target = |instruction, at| Successors.target_of(Successors.of(instruction, at)).is_ok()

## The keys every code of a program keeps the shape of, each code's in
## order, for the expects: `a` and `b` expected at places 0 and 1, and a
## call the one instruction that may change a shape.
planned_keys : List(Str) -> List(Str)
planned_keys = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(src, Core) ?? crash "ShapeGuards.planned_keys: a program"
	program = match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "ShapeGuards.planned_keys: a program that compiles"
	}
	field_slots = Dict.empty().insert("a", [0]).insert("b", [1])
	keeps_facts = |instruction|
		match instruction {
			Call(_) => False
			_ => True
		}
	program.codes.join_map(
		|code|
			ShapeGuards.plan(code, { field_slots, keeps_facts }).shapes.join_map(
				|shape| shape.fields.map(|field| field.key),
			),
	)
}

## A parameter's key read in a loop with a call is kept, read there more
## often than the call is made; one read only outside it is not.
expect planned_keys([
	"function g() { return 1; }",
	"function f(st, n) {",
	"  let s = st.b;",
	"  for (let i = 0; i < n; i++) { s = s + st.a * st.a + g(); }",
	"  return s;",
	"}",
	"console.log(f({ a: 1, b: 2 }, 3));",
]) == ["a"]

## A loop with no call is LoopInvariants' to keep: nothing here.
expect planned_keys([
	"function f(st, n) {",
	"  let s = 0;",
	"  for (let i = 0; i < n; i++) { s = s + st.a; }",
	"  return s;",
	"}",
	"console.log(f({ a: 1, b: 2 }, 3));",
]) == []

## A parameter written again is not kept.
expect planned_keys([
	"function g() { return 1; }",
	"function f(st, n) {",
	"  let s = 0;",
	"  for (let i = 0; i < n; i++) { s = s + st.a + g(); st = { a: 2 }; }",
	"  return s;",
	"}",
	"console.log(f({ a: 1, b: 2 }, 3));",
]) == []
