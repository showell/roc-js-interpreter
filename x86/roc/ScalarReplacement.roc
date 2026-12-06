## This module scalar replaces object literals in the bytecode, before
## js-x86's analysis: each site ScalarSites decides (its one home of every
## rule) has its object made nowhere and each of its fields kept in a slot
## of its own, past the code's frame, as Inlining appends a callee's slots.
## The lowering then walks those slots as any variable's: their kinds,
## integers, registers, a versioned loop's twins and side exits, and the
## collector's roots (every frame slot and register is scanned) are what
## they are for a `let`.
##
## **THE OBJECT IS A PLACEHOLDER.** It stays on the stack and in slots as
## `undefined`, moved where the object moved, so every stack depth, every
## declaration and every other literal's reading (ObjectLiterals) is as it
## was; only the site's own instructions change:
##
## | the site's instruction | becomes |
## |---|---|
## | `NewObject` | `PushUndefined` |
## | its literal's `SetField(k)` | `SetLocal(k's slot)` |
## | `GetProperty(k)` | `Pop`, `LoadLocal(k's slot)` |
## | `SetProperty(k)` | `StoreLocal(k's slot)`, `Nip` |
## | `UpdateProperty(k, step)` | `Pop`, `UpdateLocal(k's slot, step)` |
##
## ScalarSites' rules let a placeholder reach no instruction that could tell
## it from the object: anything else that sees a decided site's value
## refuses the site.
##
## **EVERY SITE IS DECIDED BEFORE ANY INSTRUCTION MOVES.** The plans are made
## whole (`ScalarSites.plans_of`), then each code is rewritten from its
## plan alone, every jump aimed again at its target's new place (Successors'
## `target_of`, Versioning's `aimed_at`). A code with no decided site is
## left as it was, byte for byte.
import js.Bytecode
import js.Compile
import js.Parser
import js.Successors
import Escapes
import KnownFunctions
import ScalarSites
import Versioning

ScalarReplacement :: [].{

	## A program with its decided sites replaced, how many sites, and where
	## each code's old places went (`placed`: each old place's new one, the
	## code's end's last; empty for a code left as it was), for the remarks
	## made before the rewrite (Inlining's).
	Replaced : {
		program : Bytecode.Program,
		sites : U64,
		placed : List(List(U64)),
	}

	## The program with every site ScalarSites decides replaced (the header).
	replaced_program : Bytecode.Program -> ScalarReplacement.Replaced
	replaced_program = |program| {
		unchanged = {
			program,
			sites: 0,
			placed: program.codes.map(|_| []),
		}
		makers = match KnownFunctions.makers_of(program) {
			Ok(found) => found
			Err(_) => return unchanged
		}
		known = {
			program,
			makers,
			statics: KnownFunctions.statics_of(program, makers),
		}
		# The escape facts, a fixed point over the whole program, are found only
		# when some code makes an object literal.
		makes_objects = program.codes.any(
			|code| code.ops.any(|instruction| instruction == NewObject),
		)
		if !makes_objects {
			return unchanged
		}
		plans = ScalarSites.plans_of(known, Escapes.sites_of({ known, states: [] }))
		sites = plans.map(|plan| plan.sites.len()).sum()
		if sites == 0 {
			return unchanged
		}
		rewritten = program.codes.map2(plans, code_replaced)
		{
			program: { ..program, codes: rewritten.map(|done| done.code) },
			sites,
			placed: rewritten.map(|done| done.placed),
		}
	}

}

## The code rewritten by its plan (the header's table), its fields' slots
## after its frame, in the plan's order of sites and keys, and each old
## place's new one (`Replaced`'s `placed`).
code_replaced : Bytecode.Code, ScalarSites.Decided -> { code : Bytecode.Code, placed : List(U64) }
code_replaced = |code, plan| {
	if plan.sites.is_empty() {
		return { code, placed: [] }
	}
	var $slots = Dict.empty()
	var $next = code.frame_size
	for decided in plan.sites {
		for key in decided.keys {
			$slots = $slots.insert((decided.site, key), $next)
			$next = $next + 1
		}
	}
	slots = $slots
	slot_of = |field|
		slots.get((
			field.site,
			field.key,
		)) ?? crash "ScalarReplacement.code_replaced: a field's slot"
	pieces = code.ops.map_with_index(
		|instruction, at|
			match plan.actions.get(at) {
				Err(_) => [instruction]
				Ok(Made(_)) => [PushUndefined]
				Ok(FieldSet(field)) => [SetLocal(slot_of(field))]
				Ok(FieldGet(field)) => [Pop, LoadLocal(slot_of(field))]
				Ok(FieldStore(field)) => [StoreLocal(slot_of(field)), Nip]
				Ok(FieldUpdate(field)) =>
					match instruction {
						UpdateProperty({ key: _, step }) => [
							Pop,
							UpdateLocal({ slot: slot_of(field), step }),
						]
						_ => crash "ScalarReplacement: an update, not one"
					}
			},
	)
	# Each old place's new one, and the code's end's.
	var $starts = []
	var $placed = 0
	for placed_instructions in pieces {
		$starts = $starts.append($placed)
		$placed = $placed + placed_instructions.len()
	}
	starts = $starts.append($placed)
	rewritten = pieces.map_with_index(
		|placed_instructions, at| aimed_piece(placed_instructions, { at, starts }),
	)
	{ code: { ..code, ops: rewritten.join(), frame_size: $next }, placed: starts }
}

## A piece of the rewritten code: a jump, alone in its piece (no action
## rewrites one), aimed at its target's new place.
aimed_piece : List(Bytecode.Op), { at : U64, starts : List(U64) } -> List(Bytecode.Op)
aimed_piece = |instructions, { at, starts }| {
	start_of = |place| starts.get(place) ?? crash "ScalarReplacement.aimed_piece: past the end"
	match instructions {
		[instruction] =>
			match Successors.target_of(Successors.of(instruction, at)) {
				Ok(target) => [
					Versioning.aimed_at(
						instruction,
						{ at: start_of(at), target: start_of(target) },
					),
				]
				Err(NoJump) => instructions
			}
		_ => instructions
	}
}

## The program of a text, for the expects.
program_of : List(Str) -> Bytecode.Program
program_of = |source_lines| {
	src = Str.join_with(source_lines, "\n")
	tree = Parser.program_of(
		src,
		Core,
	) ?? crash "ScalarReplacement.program_of: a program that parses"
	match Compile.program(tree) {
		Ok(compiled) => compiled
		Err(_) => crash "ScalarReplacement.program_of: a program that compiles"
	}
}

## A replaced literal's code: its object a placeholder, each field a slot
## past the frame, read, set and stepped there, and no `NewObject` left.
expect {
	program = program_of([
		"function f(n) { const p = { x: n, y: 2 }; p.y++; p.x = p.x + p.y; return p.x; }",
		"console.log(f(1));",
	])
	before = program.codes.get(0) ?? crash "a code"
	replaced = ScalarReplacement.replaced_program(program)
	after = replaced.program.codes.get(0) ?? crash "a code"
	x = before.frame_size
	y = before.frame_size + 1
	made = after.ops.any(|instruction| instruction == NewObject)
	replaced.sites == 1
		and !made
		and after.frame_size == before.frame_size + 2
		and after.ops.contains(SetLocal(x))
		and after.ops.contains(SetLocal(y))
		and after.ops.contains(LoadLocal(x))
		and after.ops.contains(StoreLocal(x))
}

## Two sites in one code, one refused (`===`): the refused one's
## instructions are as they were, whole, and the other's all rewritten, so
## no half-rewritten site reaches the lowering; and every jump of the loop
## still lands on its own instruction.
expect {
	program = program_of([
		"function f(n) { let s = 0; for (let i = 0; i < n; i++) {",
		"const a = { v: i }; const b = { w: i };",
		"s += a.v; if (b === b) { s += b.w; } } return s; }",
		"console.log(f(3));",
	])
	before = program.codes.get(0) ?? crash "a code"
	replaced = ScalarReplacement.replaced_program(program)
	after = replaced.program.codes.get(0) ?? crash "a code"
	count = |listed, wanted| listed.keep_if(|instruction| instruction == wanted).len()
	placed = replaced.placed.get(0) ?? []
	new_place = |old| placed.get(old) ?? crash "a place the rewrite placed"
	# Each jump of the code before lands, after, on the same instruction.
	landed = before.ops.map_with_index(|instruction, at| (instruction, at)).all(
		|(instruction, at)|
			match Successors.target_of(Successors.of(instruction, at)) {
				Ok(target) => {
					new_at = new_place(at)
					moved = after.ops.get(new_at) ?? Finish
					new_target = Successors.target_of(Successors.of(moved, new_at))
					new_target == Ok(new_place(target))
						and after.ops.get(new_place(target)) == before.ops.get(target)
				}
				Err(NoJump) => True
			},
	)
	replaced.sites == 1
		and count(after.ops, NewObject) == 1
		and count(after.ops, SetField("w")) == 1
		and count(after.ops, SetField("v")) == 0
		and after.frame_size == before.frame_size + 1
		and landed
}
