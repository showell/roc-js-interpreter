## This module is **RULE O2's PROOF** (wasm/roc/LowerOwned.roc's `owned_sites`): of
## the sites given, those whose earlier value is dead each time the site runs
## again, so the lowering may free that value just before the site makes its
## next. The walk is PassReset.roc's over the whole code (`whole_walk`: from
## the code's start, every slot `unknown`, its callees kept), so it refuses
## what the pass walk refuses: an instruction it doesn't name, and a write
## into an object or an array the code didn't make. A site is proved when,
## at its place, no slot live there (`live_slots`) and no stack place may
## hold a value the site made (its tag names the site).
##
## That is enough only for a site whose values the escape facts prove stay
## in the frame's slots and stack (Kinds.roc's `is_owned`): the walk follows
## every move between them (a load, a store, the stack's shuffles, a jump's
## kept values, a join's union), and every instruction it tags `unknown`
## makes a new value, which can't be such a site's (an item or a field read
## can't give a value never stored, and a callee that returned its argument
## would keep it, an escape). Which slots each instruction reads and writes
## is SlotEffects.roc's.
##
## **ITS STRINGS' FORM, `remade_after`**, proves a string site's earlier
## value dead once the site has made its next, so the lowering frees it just
## after the make: `s += "x"` reads `s`, so the earlier value is live at the
## site and `remade_dead` can't prove it. What the site consumes is left out
## of the check, since no place holds it after: the slots it both reads and
## writes (SlotEffects.roc's, `s` of `s += e`) and the stack places it takes
## (`taken_places`). Every other live slot and stack place must hold no value
## the site made.
import js.Bytecode
import PassReset
import SlotEffects

RemadeDead :: [].{

	## The sites whose earlier value is dead each time they run again.
	remade_dead : PassReset.Code, List(U64) -> Set(U64)
	remade_dead = |code, sites| {
		if sites.is_empty() {
			return Set.empty()
		}
		frames = match PassReset.whole_walk(code) {
			Ok(found) => found.frames
			Err(_) => return Set.empty()
		}
		live = PassReset.live_slots(code)
		Set.from_list(
			sites.keep_if(
				|site|
					match frames.get(site) {
						Ok(frame) => {
							live_here = (live.get(site) ?? code.pointer_slots).to_list()
							slots_clear = live_here.all(
								|slot|
									match frame.slots.get(slot) {
										Ok(tag) => !tag.sites.contains(site)
										Err(_) => False
									},
							)
							stack_clear = frame.stack_tags.all(|tag| !tag.sites.contains(site))
							slots_clear and stack_clear
						}
						Err(_) => False
					},
			),
		)
	}

	## The string sites whose earlier value is dead each time they have made
	## their next (the header's strings' form).
	remade_after : PassReset.Code, List(U64) -> Set(U64)
	remade_after = |code, sites| {
		if sites.is_empty() {
			return Set.empty()
		}
		frames = match PassReset.whole_walk(code) {
			Ok(found) => found.frames
			Err(_) => return Set.empty()
		}
		live = PassReset.live_slots(code)
		Set.from_list(
			sites.keep_if(
				|site| {
					instruction = code.ops.get(site) ?? Refuse("no instruction")
					consumed_slots = match SlotEffects.of(instruction) {
						Ok(effect) => effect.reads.keep_if(|slot| effect.writes.contains(slot))
						Err(Unnamed) => return False
					}
					taken = match taken_places(instruction) {
						Ok(count) => count
						Err(NotAString) => return False
					}
					match frames.get(site) {
						Ok(frame) => {
							live_here = (live.get(site) ?? code.pointer_slots).to_list()
							others = live_here.keep_if(|slot| !consumed_slots.contains(slot))
							slots_clear = others.all(
								|slot|
									match frame.slots.get(slot) {
										Ok(tag) => !tag.sites.contains(site)
										Err(_) => False
									},
							)
							kept = frame.stack_tags.take_first(frame.stack_tags.len() - taken)
							stack_clear = kept.all(|tag| !tag.sites.contains(site))
							taken <= frame.stack_tags.len() and slots_clear and stack_clear
						}
						Err(_) => False
					}
				},
			),
		)
	}

	## Rule O2's proof: a literal whose slot is set again before any read is
	## proved where it runs again; one whose earlier value a live slot still
	## holds there (read after the literal, before the slot is set) is not.
	expect {
		code_of = |ops, places| {
			ops,
			places,
			pointer_slots: Set.from_list([0]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 1,
		}
		set_first = code_of(
			[
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
				SetLocal(0),
				LoadLocal(0),
				Pop,
				Loop(5),
				Finish,
			],
			[
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
			],
		)
		read_first = code_of(
			[
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
				LoadLocal(0),
				Pop,
				SetLocal(0),
				Loop(5),
				Finish,
			],
			[
				Reached([]),
				Reached([Pointer]),
				Reached([Pointer, Pointer]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
			],
		)
		RemadeDead.remade_dead(set_first, [0]) == Set.from_list([0])
			and RemadeDead.remade_dead(read_first, [0]) == Set.empty()
	}

	## Rule O2 through a `for ... of` (`IterNext` reads its array's slot and
	## writes the place in the slot after): a literal remade inside the walk
	## of an array it made before (slot 1 takes `cur`, slot 0) is not proved,
	## since `IterNext` still reads that array; with slot 1 taking a literal of
	## its own, the remade one is proved.
	expect {
		code_of = |ops| {
			ops,
			places: [
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([Value]),
				Reached([]),
				Reached([Pointer]),
				Reached([]),
				Reached([]),
				Reached([]),
			],
			pointer_slots: Set.from_list([0, 1]),
			global_slots: Set.empty(),
			presized: [],
			frame_size: 3,
		}
		body = [
			SetLocal(1),
			IterNext({ slot: 1, exit: 4 }),
			Pop,
			MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			SetLocal(0),
			Loop(5),
			Loop(8),
			Finish,
		]
		walked = code_of(
			[
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
				SetLocal(0),
				LoadLocal(0),
			].concat(body),
		)
		own = code_of(
			[
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
				SetLocal(0),
				MakeArray({ count: 0, at: { line: 0, column: 0 } }),
			].concat(body),
		)
		RemadeDead.remade_dead(walked, [6]) == Set.empty()
			and RemadeDead.remade_dead(own, [6]) == Set.from_list([6])
	}
}

## The stack places a string site takes, which its new string replaces: a
## `+`'s and a template part's two operands, and a `+=`'s one. An allow-list:
## any other instruction is no string site of `remade_after`'s.
taken_places : Bytecode.Op -> Try(U64, [NotAString])
taken_places = |instruction|
	match instruction {
		Binary(Add, _) | TemplatePart(_, _) => Ok(2)
		AppendLocal(_) => Ok(1)
		_ => Err(NotAString)
	}

## The strings' form: `s += "x"` in a loop is proved, its earlier value read
## by the `+=` alone; with `t = s` read after it, it is not.
expect {
	code_of = |ops, places| {
		ops,
		places,
		pointer_slots: Set.from_list([0, 1]),
		global_slots: Set.empty(),
		presized: [],
		frame_size: 2,
	}
	appended = code_of(
		[
			PushText("x"),
			AppendLocal({ slot: 0, at: { line: 1, column: 1 } }),
			Pop,
			Loop(4),
			Finish,
		],
		[
			Reached([]),
			Reached([Pointer]),
			Reached([Pointer]),
			Reached([]),
			Reached([]),
		],
	)
	aliased = code_of(
		[
			LoadLocal(0),
			SetLocal(1),
			PushText("x"),
			AppendLocal({ slot: 0, at: { line: 1, column: 1 } }),
			Pop,
			LoadLocal(1),
			Pop,
			Loop(8),
			Finish,
		],
		[
			Reached([]),
			Reached([Pointer]),
			Reached([]),
			Reached([Pointer]),
			Reached([Pointer]),
			Reached([]),
			Reached([Pointer]),
			Reached([]),
			Reached([]),
		],
	)
	RemadeDead.remade_after(appended, [1]) == Set.from_list([1])
		and RemadeDead.remade_after(aliased, [3]) == Set.empty()
}
