## This module is **RULE O2's PROOF** (wasm/roc/Lower.roc's `owned_sites`): of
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
import PassReset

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
				MakeArray(0),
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
				MakeArray(0),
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
			MakeArray(0),
			SetLocal(0),
			Loop(5),
			Loop(8),
			Finish,
		]
		walked = code_of(
			[
				MakeArray(0),
				SetLocal(0),
				LoadLocal(0),
			].concat(body),
		)
		own = code_of(
			[
				MakeArray(0),
				SetLocal(0),
				MakeArray(0),
			].concat(body),
		)
		RemadeDead.remade_dead(walked, [6]) == Set.empty()
			and RemadeDead.remade_dead(own, [6]) == Set.from_list([6])
	}
}
