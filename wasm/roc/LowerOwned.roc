## This module is where the wasm lowering (wasm/roc/Lower.roc) frees what
## a code made: rule O1's literals and strings, freed at every `return`
## (`owned_sites`), rule O2's, freed when their site runs again
## (`remade_freed`), and the string sites those rules read (Kinds.roc's
## `owned_strings` holds the proof; PassReset.roc the loops' hand back).

import js.Bytecode
import Arrays
import Kinds
import Objects
import PassReset
import RemadeDead
import Strings
import Wasm
import LowerTypes

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Low : LowerTypes.Low

Shared : LowerTypes.Shared

States : LowerTypes.States

LowerOwned :: [].{

	## **RULE O1, OWNERSHIP'S FREE AT A RETURN.** The literals of a code whose
	## values die when its call returns, each freed at every `return` of the
	## code (`instruction_made`'s `Return`, by Arrays.roc's
	## `owned_freed_instructions`). The rule is an allow-list; a site is freed
	## only when
	## each of these holds:
	## - the escape facts prove its values never outlive the call that made them
	##   (Kinds.roc's `is_owned`: an object or an array literal, `Local` or
	##   `PassedDown` to callees that keep nothing);
	## - the module frees at all (no exports: a page may hold a view);
	## - the code isn't the program's own (its end is the program's, and its
	##   slots may be top-level constants' globals);
	## - the site is in no loop of the code as it is lowered (Kinds.roc's
	##   program, inlined), so it runs at most once a call, and the local that
	##   keeps its value is 0 until it runs, as wasm starts every local; or it
	##   is in loops, and rule O2 proves it;
	## - it is allocated: a scalar replaced literal makes no block.
	## A free at a return inside a pass of a caller's proved loop is above that
	## loop's floor, so the jump back drops it from the lists with the pass's
	## heap; one below the floor is no free at all (Strings.roc's `free`).
	##
	## **RULE O2, OWNERSHIP'S FREE WHEN A SITE RUNS AGAIN.** A site of rule O1's
	## facts inside a loop keeps its latest value in its local, freed at each
	## `return` as O1's are, and frees the value it made before just ahead of
	## making the next (`remade`, the code before the allocation, the local's
	## 0 skipping the first), when both hold:
	## - no loop whose passes hand the heap back (PassReset.roc's proved heads,
	##   `heads`) holds the site: the reset owns those blocks, and the next pass
	##   makes its own over them;
	## - RemadeDead.roc's `remade_dead` proves the earlier value dead there: no
	##   slot live at the site, and no stack place, may hold a value the site
	##   made, by that module's walk of the whole code.
	## Anything else in a loop is left, as before.
	owned_sites : Context,
	{
		shared : Shared,
		heads : List(U64),
		reset : Try(PassReset.Code, [Unwalked]),
	} -> { sites : List(U64), remade : Set(U64) }
	owned_sites = |context, { shared, heads, reset }| {
		none = { sites: [], remade: Set.empty() }
		if !shared.frees or !shared.heap or context.is_main {
			return none
		}
		ops = context.code.ops
		loops = ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
			|(instruction, at)|
				match instruction {
					Loop(back) if back >= 1 and back <= at + 1 => Ok({
						head: at + 1 - back,
						back: at,
					})
					_ => Err(NoLoop)
				},
		)
		inside = |site, each| site >= each.head and site <= each.back
		made_sites = (shared.owned_sites.get(context.index) ?? []).keep_if(
			|site| {
				made = match ops.get(site) {
					Ok(NewObject) | Ok(MakeArray(_)) => True
					_ => False
				}
				made and !context.scalar_sites.contains(site)
			},
		)
		# The string sites (`is_string_site`), from the strings' own facts.
		string_sites = (shared.owned_strings.get(context.index) ?? []).keep_if(
			|site| is_string_site(ops.get(site) ?? Finish),
		)
		in_loop = |site| loops.any(|each| inside(site, each))
		once = made_sites.concat(string_sites).keep_if(|site| !in_loop(site))
		# Every jump back to a proved head bounds its loop.
		reset_loops = loops.keep_if(|each| heads.contains(each.head))
		looped_of = |sites| sites.keep_if(
			|site| in_loop(site) and !reset_loops.any(|each| inside(site, each)),
		)
		looped = looped_of(made_sites)
		looped_strings = looped_of(string_sites)
		remade = match reset {
			Ok(code) =>
				RemadeDead.remade_dead(code, looped)
					.union(RemadeDead.remade_after(code, looped_strings))
			Err(_) => Set.empty()
		}
		{
			sites: once.concat(looped.concat(looped_strings).keep_if(|site| remade.contains(site))),
			remade,
		}
	}

	## Rule O2's free before the owned literal at `at` makes its next value:
	## the value it made before, when `owned_sites` proved it dead there, else
	## nothing.
	remade_freed : Context, { routines : U64, at : U64 } -> List(Wasm.Instruction)
	remade_freed = |context, { routines, at }| {
		# A string site frees after its make (`string_kept`), never before.
		before = context.remade.contains(at) and !is_string_site(context.code.ops.get(at) ?? Finish)
		match context.owned.get(at) {
			Ok(local) if before => {
				inline = match context.code.ops.get(at) {
					Ok(NewObject) => Objects.inline_room
					_ => Arrays.inline_room
				}
				free = routines + Strings.free_routine
				Arrays.owned_freed_instructions({ free, value: local, inline })
			}
			_ => []
		}
	}

	## A code's places where its kinds make a string by a `+` or a `+=`
	## (Kinds.roc's `StringPlace`), for the strings' facts.
	string_places : Bytecode.Code, States -> List(Kinds.StringPlace)
	string_places = |code, states|
		code.ops.map_with_index(|instruction, at| (instruction, at)).keep_oks(
			|(instruction, at)|
				match (instruction, states.get(at)) {
					(
						Binary(Add, _),
						Ok(Seen(seen)),
					) if seen.kinds.take_last(2).contains(Text) => Ok(Joined(at))
					(AppendLocal({ slot, .. }), Ok(Seen(seen))) =>
						match seen.holds.get(slot) {
							Ok(HoldsText) => Ok(Appended(at, slot))
							_ => Err(NoString)
						}
					_ => Err(NoString)
				},
		)

	## Whether a code has a template literal's part, a string site always.
	has_template : Bytecode.Code -> Bool
	has_template = |code|
		code.ops.any(
			|instruction|
				match instruction {
					TemplatePart(_, _) => True
					_ => False
				},
		)

	## Whether an instruction is a string site rules O1 and O2 may free: a `+`,
	## a `+=` or a template's part (the strings' facts, Kinds.roc's
	## `owned_strings`, name only those of strings).
	is_string_site : Bytecode.Op -> Bool
	is_string_site = |instruction|
		match instruction {
			Binary(Add, _) | AppendLocal(_) | TemplatePart(_, _) => True
			_ => False
		}

	## A string site's new string kept for rules O1 and O2 (`owned_sites`): the
	## value it made before freed first when rule O2 proved it dead once the
	## site has made its next (RemadeDead.roc's `remade_after`), then the new
	## one kept in the site's local. A site no rule owns is as it was.
	string_kept : Context, { made : Try(Low, Str), at : U64 } -> Try(Low, Str)
	string_kept = |context, { made, at }| {
		low = made?
		match context.owned.get(at) {
			Ok(local) => {
				freed =
					if context.remade.contains(at) {
						free = low.routines + Strings.free_routine
						Strings.owned_freed_instructions({ free, value: local })
					} else {
						[]
					}
				Ok({ ..low, out: low.out.concat(freed).append(LocalTee(local)) })
			}
			Err(_) => Ok(low)
		}
	}
}
