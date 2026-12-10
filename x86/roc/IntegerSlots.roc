## This module holds the rule for which slots of a code may keep a typed
## integer as an integer, for js-x86 and js-to-wasm alike (x86/INTEGERS.md,
## §2): its one home. A slot qualifies when the declaration that the
## compiler put in it is one kava's types prove an `i32` or an `i64`
## (`whole_locals_of`), it is no parameter (a parameter's type is its
## signature's), and it is plain (`is_plain_integer`): in the frame, holding
## no box, and no `for ... of`'s array or place, whose step's code is a
## double's.
##
## **IT TAKES PLAIN SETS AND IMPORTS NO KAVA MODULE.** The declaration
## places kava proves an integer come with their ranges on kava's facts
## (`LoweringBasics.Proved`'s `integers`, each range KavaTypes'), and each
## backend hands in its own boxed slots: js-x86 its `cells`, js-to-wasm the
## slots its `SlotUse` doesn't call `Plain`. (x86's package reads kava's
## types where they are named, LoweringBasics' and ItemLayouts', so each
## has one home; this rule needs none of them.)
import js.Ast
import js.Bytecode
import js.Compile
import js.Parser

IntegerSlots :: [].{

	## An integer type's range, as kava's facts carry it.
	TypeRange : { low : I64, high : I64 }

	## **EVERY SIGNED 32-BIT INTEGER, ITS ONE HOME**: an `i32`'s range.
	int32_range : IntegerSlots.TypeRange
	int32_range = { low: -2147483648, high: 2147483647 }

	## A slot a declaration kava proves an integer holds, and its type's
	## range.
	Whole : { slot : U64, range : IntegerSlots.TypeRange }

	## Each code's slots whose declaration kava proves an `i32` or an `i64`,
	## each with its type's range, by the slot js's compiler put the
	## declaration in (Bytecode.Code's `declarations`); `integers` holds the
	## declaration places kava proves an integer.
	whole_locals_of : Bytecode.Program,
	Dict(
		Ast.Where,
		IntegerSlots.TypeRange,
	) -> List(List(IntegerSlots.Whole))
	whole_locals_of = |program, integers|
		program.codes.map(
			|code|
				code.declarations.keep_oks(
					|{ at, slot }| integers.get(at).map_ok(|range| { slot, range }),
				),
		)

	## The slots of a code that keep an integer: those of `wholes` that are
	## no parameter and are plain (`is_plain_integer`).
	integer_locals : Bytecode.Code,
	{
		wholes : List(IntegerSlots.Whole),
		boxed : Set(U64),
		parameters : U64,
	} -> List(IntegerSlots.Whole)
	integer_locals = |code, { wholes, boxed, parameters }|
		wholes.keep_if(
			|{ slot, .. }| slot >= parameters and IntegerSlots.is_plain_integer(
				code,
				{ boxed, slot },
			),
		)

	## The slots of code `index` that an inlined body's parameter took
	## (Inlining.roc's `parameters`), the rule's one home, whose parameter kava proves an `i32` or
	## an `i64` (`range_of` the callee's parameter gives its type's range),
	## each with that range: integer slots, as a typed `let`'s are
	## (x86/INTEGERS.md, §6). The argument set into one is a value kava held
	## to the parameter's type, as at a direct call (kava refuses an untyped
	## argument to a typed parameter), so its store's truncation is exact;
	## without this the slot met its first pass's `undefined` at the loop's
	## head and the parameter was a double all through the body. js-x86 gives
	## `range_of` from its typed parameters (Lowering's `inlined_integers`),
	## js-to-wasm from its signatures (Lower.roc's `parameter_range`).
	inlined_wholes :
		List(
			{
				code : U64,
				slot : U64,
				callee : U64,
				parameter : U64,
			},
		),
		{
			index : U64,
			range_of : U64, U64 -> Try(IntegerSlots.TypeRange, [NotInteger]),
		} -> List(IntegerSlots.Whole)
	inlined_wholes = |parameters, { index, range_of }|
		parameters.keep_oks(
			|{ code, slot, callee, parameter }|
				if code != index {
					Err(NotInteger)
				} else {
					range_of(callee, parameter).map_ok(|range| { slot, range })
				},
		)

	## Whether a slot is a plain variable of the frame that may keep an
	## integer: in the frame, not `boxed`, and no `for ... of`'s array or
	## place (`IterNext`'s slot and the one after it).
	is_plain_integer : Bytecode.Code, { boxed : Set(U64), slot : U64 } -> Bool
	is_plain_integer = |code, { boxed, slot }| {
		walked = code.ops.any(
			|instruction|
				match instruction {
					IterNext({ slot: walk, .. }) => slot == walk or slot == walk + 1
					_ => False
				},
		)
		slot < code.frame_size and !boxed.contains(slot) and !walked
	}
}

## A `let` kava proves an i32 holds an integer slot, with its range, by the
## slot js's compiler gave it; one it proves a number is in no set, so it
## holds none.
expect {
	tree = Parser.program_of(
		"let i = 0; let x = 1.5;",
		Core,
	) ?? crash "IntegerSlots: a program that parses"
	program = Compile.program(tree) ?? crash "IntegerSlots: a program that compiles"
	range = IntegerSlots.int32_range
	integers = Dict.empty().insert({ line: 1, column: 5 }, range)
	IntegerSlots.whole_locals_of(program, integers) == [[{ slot: 0, range }]]
}

## A slot boxed or below the parameters keeps no integer: of two lets kava
## proves integers, the boxed one is left out, and with one parameter so is
## the first.
expect {
	tree = Parser.program_of(
		"let i = 0; let j = 1;",
		Core,
	) ?? crash "IntegerSlots: a program that parses"
	program = Compile.program(tree) ?? crash "IntegerSlots: a program that compiles"
	code = program.codes.get(program.main) ?? crash "IntegerSlots: the program's code"
	range = IntegerSlots.int32_range
	wholes = [{ slot: 0, range }, { slot: 1, range }]
	boxed = IntegerSlots.integer_locals(
		code,
		{
			wholes,
			boxed: Set.from_list([1]),
			parameters: 0,
		},
	)
	given = IntegerSlots.integer_locals(code, { wholes, boxed: Set.empty(), parameters: 1 })
	boxed == [{ slot: 0, range }] and given == [{ slot: 1, range }]
}
