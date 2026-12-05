## This module is what the wasm lowering (wasm/roc/Lower.roc) knows of a
## code before it lowers it: its `Context` (`context_of`: its slots' uses,
## its declarations, its signature, its integer locals and its loop facts),
## how each slot is used, a function declaration's box, a class's table or
## a box a closure captures (`slot_uses_of`), and the program's top-level
## constants (`top_constants_of`).

import js.Bytecode
import Classes
import SlotEffects
import x86.IntegerSlots
import LowerTypes
import LowerLoops
import LowerWalk

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Shared : LowerTypes.Shared

Signature : LowerTypes.Signature

SlotUse : LowerTypes.SlotUse

TopConstant : LowerTypes.TopConstant

Typed : LowerTypes.Typed

LowerContext :: [].{

	## The signatures with each kind kava's types prove in place of the one
	## gathered.
	typed_over : List(Signature), List(Typed) -> List(Signature)
	typed_over = |signatures, code_types|
		signatures.map_with_index(
			|signature, index|
				match code_types.get(index) {
					Ok(types) => {
						parameters: signature.parameters.map_with_index(
							|kind, slot|
								match types.parameters.get(slot) {
									Ok(Typed(proved)) => proved
									_ => kind
								},
						),
						result: match types.result {
							Typed(proved) => proved
							Untyped => signature.result
						},
					}
					Err(_) => signature
				},
		)

	## The top-level constants of a program (`TopConstant`), each with the kind
	## the program's own code sets in it, from a pass over that code: its sets
	## come before any call, so the kinds there need no signature. A constant
	## holding anything but a value (`is_value`) is left out, and a
	## function reading it is refused as a closure. Each that isn't a literal
	## number gets a wasm global, after the heap's.
	top_constants_of : Bytecode.Program,
	{
		unknown : Shared,
		code_types : List(Typed),
	} -> List(TopConstant)
	top_constants_of = |program, { unknown, code_types }| {
		candidates = top_candidates(program, unknown.top_scope)
		if candidates.is_empty() {
			return []
		}
		guessed = candidates.map(
			|each| {
				slot: each.slot,
				kind: Number,
				read_as: Global(0),
			},
		)
		# Kava's signatures, so a constant a call sets has its result's kind.
		first = typed_over(
			program.codes.map(
				|code| { parameters: List.repeat(Number, parameter_count(code)), result: Number },
			),
			code_types,
		)
		made = context_of(
			program,
			{
				index: program.main,
				shared: {
					..unknown,
					top_constants: guessed,
					slot_uses: slot_uses_of(
						program,
						{ top_slots: guessed.map(|each| each.slot), classes: unknown.classes },
					),
				},
				signatures: first,
				gathering: True,
			},
		)
		states = match made {
			Ok({ context, parameters }) =>
				match LowerWalk.states_of(context, parameters) {
					Ok(found) => found
					Err(_) => return []
				}
			Err(_) => return []
		}
		var $found = []
		# Global 0 is the heap's next address in every module (the runtime's
		# area is in every memory), so the constants' globals start at 1.
		var $global = 1
		for each in candidates {
			kind = match states.get(each.at) {
				Ok(Seen(state)) => state.kinds.last() ?? Undefined
				_ => Undefined
			}
			if LowerTypes.is_value(kind) {
				match each.literal {
					Literal(x) => {
						$found = $found.append({
							slot: each.slot,
							kind,
							read_as: Literal(x),
						})
					}
					Computed => {
						$found = $found.append({
							slot: each.slot,
							kind,
							read_as: Global($global),
						})
						$global = $global + 1
					}
				}
			}
		}
		$found
	}

	## The slots of the program's own code that may be top-level constants:
	## each of the program's own scope (its first `scope` slots, as js's
	## compiler lays them out), set by one `SetBoxed`, written nowhere else in
	## that code, captured by a function, and not a function declaration's.
	## Each with its set's place, and the number it sets when the instruction
	## before is a literal.
	top_candidates : Bytecode.Program,
	U64 -> List(
		{
			slot : U64,
			at : U64,
			literal : [Literal(F64), Computed],
		},
	)
	top_candidates = |program, scope| {
		code = LowerTypes.item_at(program.codes, program.main)
		class_slots = (Classes.classes_of(program) ?? []).join_map(
			|class| [class.table_slot, class.construct_slot, class.class_slot],
		)
		declared = declarations(code.ops).map(|each| each.slot).concat(class_slots)
		var $captured = []
		var $writes = List.repeat(0, code.frame_size)
		var $sets = []
		for at in 0..<code.ops.len() {
			instruction = LowerTypes.item_at(code.ops, at)
			match instruction {
				MakeClosure({ captures, .. }) => {
					$captured = $captured.concat(captures)
				}
				_ => {}
			}
			# An instruction SlotEffects.roc doesn't name: no constants.
			written = match SlotEffects.of(instruction) {
				Ok(effect) => effect.writes
				Err(Unnamed) => return []
			}
			for slot in written {
				if slot < code.frame_size {
					$writes = LowerTypes.item_set(
						$writes,
						{ index: slot, replacement: LowerTypes.item_at($writes, slot) + 1 },
					)
				}
			}
			match instruction {
				SetBoxed(slot) if slot < scope => {
					literal = if at == 0 {
						Computed
					} else {
						match LowerTypes.item_at(code.ops, at - 1) {
							PushNumber(x) => Literal(x)
							_ => Computed
						}
					}
					$sets = $sets.append({ slot, at, literal })
				}
				_ => {}
			}
		}
		captured = $captured
		writes = $writes
		$sets.keep_if(
			|each|
				!declared.contains(each.slot)
					and captured.contains(each.slot)
					and LowerTypes.item_at(writes, each.slot) == 1,
		)
	}

	## The count of a code's parameters, or none for packed ones.
	parameter_count : Bytecode.Code -> U64
	parameter_count = |code| match code.arguments {
		Each(count) => count
		Packed(_) => 0
	}

	## The context of the code at `index`, and its parameters' count, or the
	## refusal's line of a code whose parameters aren't compiled.
	context_of : Bytecode.Program,
	{
		index : U64,
		shared : Shared,
		signatures : List(Signature),
		gathering : Bool,
	} -> Try({ context : Context, parameters : U64 }, Str)
	context_of = |program, { index, shared, signatures, gathering }| {
		code = LowerTypes.item_at(program.codes, index)
		is_main = index == program.main
		placed = |at| "code ${index.to_str()}, instruction ${at.to_str()}"
		parameters = match code.arguments {
			Each(count) => count
			Packed(_) => return Err("refused: default, rest or patterned parameters (${placed(0)})")
		}
		if is_main and parameters > 0 {
			return Err("refused: a program with parameters (${placed(0)})")
		}
		slots = LowerTypes.item_at(shared.slot_uses, index)
		signature = LowerTypes.item_at(signatures, index)
		# A parameter whose signature is an `Integer` is an `i64` parameter, read
		# and written as the integer locals are.
		integer_parameters = signature.parameters
			.map_with_index(|kind, slot| (kind, slot))
			.keep_if(|(kind, _)| kind == Integer)
			.map(|(_, slot)| slot)
		# Each class's instances' shape, from its constructor's parameters as the
		# signatures have them so far.
		instances = shared.classes.map_try(
			|class| {
				kinds = LowerTypes.item_at(signatures, class.construct).parameters
				fields = kinds.map(
					|kind| if kind == Integer {
						Ok(Number)
					} else {
						LowerTypes.field_of_kind(kind)
					},
				)
				made = Classes.instance_shape(program, { class, parameters: fields })
				shape = made.map_err(|why| "refused: ${why} (code ${class.construct.to_str()})")?
				Ok({ name: class.name, shape })
			},
		)?
		class_places = if is_main {
			shared.classes.join_map(|class| class.places)
		} else {
			[]
		}
		integer_locals = IntegerSlots.integer_locals(
			code,
			{
				wholes: shared.whole_locals.get(index) ?? [],
				boxed: boxed_slots(slots),
				parameters,
			},
		)
		integer_slots = integer_parameters.concat(integer_locals.map(|whole| whole.slot))
		context = {
			program,
			code,
			slots,
			declared: Set.from_list(
				declarations(code.ops).map(|each| each.place).concat(class_places),
			),
			classes: shared.classes,
			instances: LowerTypes.first_by_key(
				instances,
				{ key: |each| each.name, value: |each| each.shape },
			),
			mark_at: shared.mark_at,
			is_main,
			index,
			hints: shared.hints,
			# Read only once gathered (`array_made`).
			hint_items: if gathering {
				Dict.empty()
			} else {
				LowerTypes.first_by_key(
					shared.hints,
					{ key: |each| each.site, value: |each| each.held },
				)
			},
			constants: shared.constants,
			routines: shared.routines,
			imported: shared.imported,
			top_constants: LowerTypes.first_by_key(
				shared.top_constants,
				{ key: |each| each.slot, value: |each| each },
			),
			signatures,
			signature,
			gathering,
			operations: shared.operations,
			integer_slots: Set.from_list(integer_slots),
			scalar_sites: [],
			traps: shared.traps,
			bounded_steps: LowerLoops.bounded_steps(code.ops, Set.from_list(integer_slots)),
			presized: LowerLoops.presized_loops(code.ops, Set.from_list(integer_slots)),
			unchecked: Set.empty(),
			branch_free: Dict.empty(),
			invariants: LowerLoops.invariant_products(code.ops, Set.from_list(integer_slots)),
			hoisted: Dict.empty(),
			hoists: Dict.empty(),
			resets: Dict.empty(),
			owned: Dict.empty(),
			remade: Set.empty(),
		}
		Ok({ context, parameters })
	}

	## The slots of a code that hold no plain variable (each one `SlotUse`
	## doesn't call `Plain`): the boxed slots IntegerSlots.roc keeps no integer
	## in. The uses cover the frame (`slot_uses`), so a slot of the frame that
	## isn't here is a `Plain` one.
	boxed_slots : List(SlotUse) -> Set(U64)
	boxed_slots = |slots| {
		var $boxed = Set.empty()
		for slot in 0..<slots.len() {
			if LowerTypes.item_at(slots, slot) != Plain {
				$boxed = $boxed.insert(slot)
			}
		}
		$boxed
	}

	## The function declarations at the start of a code: each `MakeClosure`
	## followed by the `SetBoxed` of its box, their place, the box's slot and
	## the code made.
	declarations : List(Bytecode.Op) -> List(
		{
			place : U64,
			slot : U64,
			made : U64,
		},
	)
	declarations = |instructions| {
		var $found = []
		var $at = 0
		# A while loop, not a `for` over a range, whose every step cost the dev
		# build thousands of instructions, at every code's context: each pair
		# read moves on two, so it ends by the code's end.
		var $more = True
		while $more {
			match (instructions.get($at), instructions.get($at + 1)) {
				(Ok(MakeClosure({ code, .. })), Ok(SetBoxed(slot))) => {
					$found = $found.append({ place: $at, slot, made: code })
					$at = $at + 2
				}
				_ => {
					$more = False
				}
			}
		}
		$found
	}

	## How each code uses each slot (`slot_uses`), by the code's index, worked
	## out once for the program. Each code's `Maker` is found first, the
	## program's codes and their instructions read in order once.
	slot_uses_of : Bytecode.Program,
	{
		top_slots : List(U64),
		classes : List(Classes.Class),
	} -> List(List(SlotUse))
	slot_uses_of = |program, { top_slots, classes }| {
		var $makers = List.repeat(Err(NoMaker), program.codes.len())
		for maker in 0..<program.codes.len() {
			for instruction in LowerTypes.item_at(program.codes, maker).ops {
				match instruction {
					MakeClosure({ code, captures, .. }) =>
						if $makers.get(code) == Ok(Err(NoMaker)) {
							$makers = LowerTypes.item_set(
								$makers,
								{ index: code, replacement: Ok({ maker, captures }) },
							)
						}
					_ => {}
				}
			}
		}
		makers = $makers
		fuel = program.codes.len()
		program.codes.map_with_index(
			|_, index| slot_uses(program, { index, fuel, top_slots, classes, makers }),
		)
	}

	## The closure that first makes a code: the code whose instruction makes
	## it and the boxes it captures.
	Maker : Try({ maker : U64, captures : List(U64) }, [NoMaker])

	## How the code at `index` uses each slot, `top_slots` the slots of the
	## program's own code that hold top-level constants. A captured box is
	## followed to the code that made the closure (`makers`), `fuel` codes deep
	## at most.
	slot_uses : Bytecode.Program,
	{
		index : U64,
		fuel : U64,
		top_slots : List(U64),
		classes : List(Classes.Class),
		makers : List(Maker),
	} -> List(SlotUse)
	slot_uses = |program, { index, fuel, top_slots, classes, makers }| {
		code = LowerTypes.item_at(program.codes, index)
		var $uses = List.repeat(Plain, code.frame_size)
		for each in declarations(code.ops) {
			if each.slot < code.frame_size {
				$uses = LowerTypes.item_set(
					$uses,
					{ index: each.slot, replacement: Known(each.made) },
				)
			}
		}
		if index == program.main {
			for slot in top_slots {
				if slot < code.frame_size {
					$uses = LowerTypes.item_set($uses, { index: slot, replacement: Constant(slot) })
				}
			}
			# A class's boxes, each set once before the first call (Classes.roc).
			for class in classes {
				for (slot, held) in [
					(class.table_slot, Table(class.name)),
					(class.construct_slot, Known(class.construct)),
					(class.class_slot, Known(class.maker)),
				] {
					if slot < code.frame_size {
						$uses = LowerTypes.item_set($uses, { index: slot, replacement: held })
					}
				}
			}
		}
		for entry in code.entry {
			match entry {
				CapturedBox({ slot, capture }) =>
					if slot < code.frame_size {
						found = captured_use(
							program,
							{
								index,
								capture,
								fuel,
								top_slots,
								classes,
								makers,
							},
						)
						$uses = LowerTypes.item_set($uses, { index: slot, replacement: found })
					}
				_ => {}
			}
		}
		$uses
	}

	## What a closure's captured box holds: the function its maker's box holds
	## for good, the top-level constant it holds, or `Captured`.
	captured_use : Bytecode.Program,
	{
		index : U64,
		capture : U64,
		fuel : U64,
		top_slots : List(U64),
		classes : List(Classes.Class),
		makers : List(Maker),
	} -> SlotUse
	captured_use = |
		program,
		{
			index,
			capture,
			fuel,
			top_slots,
			classes,
			makers,
		},
	| {
		if fuel == 0 {
			return Captured
		}
		match makers.get(index) {
			Ok(Ok({ maker, captures })) =>
				match captures.get(capture) {
					Ok(slot) =>
						match slot_uses(
							program,
							{
								index: maker,
								fuel: fuel - 1,
								top_slots,
								classes,
								makers,
							},
						).get(slot) {
							Ok(Known(made)) => Known(made)
							Ok(Constant(held)) => Constant(held)
							Ok(Table(name)) => Table(name)
							_ => Captured
						}
					Err(_) => Captured
				}
			_ => Captured
		}
	}
}
