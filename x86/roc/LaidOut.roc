## This module decides, before the lowering, whether a program lays its
## `boolean[]`s out as bytes (ItemLayouts' `Bytes`, the typed-array design's
## slice B1): the decision's one home (x86/ARRAY_LAYOUTS.md, §2, A7:
## never a lowering's refusal, never a second lowering).
##
## **THE RULE.** kava's types prove which values are `boolean[]`s
## (`LoweringBasics.ProvedKinds`, made with `boolean` on ItemLayouts'
## `laid_out_items`, so they say `Array(Bytes)`). A program keeps them bytes
## only when every place such a value can reach handles bytes, so no code
## that reads it as another layout ever meets one. Each code is walked
## (Escapes' `sources_of`, every slot and stack place by union), following
## the values of the **sources**: each instruction kava proves gives a
## `boolean[]`, and each parameter its signature types one. Then:
##
## - **a source is a maker or a call of program code**: a literal
##   (`MakeArray`, at its `[`), or a direct call of a code the walk knows,
##   whose returns are checked in turn. Any other (an item or a field read,
##   a captured variable, a method's answer) is a place a `boolean[]` was
##   stored, which this slice doesn't allow;
## - **a value that may be a source is read only by an allowed instruction**
##   (`is_allowed`): moved (a slot, a drop, a return), read or written at an
##   index, its `length`, its `push` and `join`, printed by the global
##   `console`'s `log` (LoopInvariants' `is_builtin_call`),
##   or passed to a code whose parameter there is a `boolean[]`. Anything
##   else, a store into an object, an array or a cell, a spread, a `for ...
##   of`, any other method, `===`, an untyped parameter, is off the list;
## - **a value that may be a source or another value** (two ways met) is
##   read by nothing but a move;
## - **a code that takes or gives a `boolean[]` is called directly only**:
##   its function value goes nowhere but a call's callee, slots and the box
##   that holds it for good, each call passes a source at each `boolean[]`
##   parameter, and each call of one that returns a source is proved to give
##   a `boolean[]` itself;
## - **every code's walk settles** (no `try`).
##
## Any miss keeps every `boolean[]` of the program boxed, as before slice
## B1, byte for byte: the proved `Array(Bytes)` kinds are made
## `Array(Boxed)`, and the miss is the program's remark (Remarks' "LAYOUT").
## A program with no `boolean[]` is untouched.
import js.Bytecode
import Escapes
import KnownFunctions
import LoopInvariants
import LoweringBasics
import Remarks

LaidOut :: [].{

	## The decision: the proved kinds the lowering reads, and, when the
	## program keeps its `boolean[]`s boxed, the remark that says where and
	## why.
	Decision : { proved : LoweringBasics.Proved, boxed_by : Try(Remarks.Remark, [LaidOut]) }

	## `proved` as the lowering reads it, by the module's rule.
	decision_of : Bytecode.Program, LoweringBasics.Proved -> LaidOut.Decision
	decision_of = |program, proved| {
		if !has_bytes(proved) {
			return { proved, boxed_by: Err(LaidOut) }
		}
		miss = match first_miss(program, proved) {
			Ok(found) => found
			Err(NoMiss) => return { proved, boxed_by: Err(LaidOut) }
		}
		unbytes = |_, kind|
			if kind == Array(Bytes) {
				Array(Boxed)
			} else {
				kind
			}
		kinds = proved.kinds
		boxed_kinds = {
			operations: kinds.operations.map(unbytes),
			bindings: kinds.bindings.map(unbytes),
			cells: kinds.cells.map(unbytes),
		}
		boxed_signature = |signature| {
			..signature,
			parameters: signature.parameters.map(|p| { ..p, kind: unbytes({}, p.kind) }),
		}
		place = {
			function: miss.function,
			at: miss.at,
			source: Unknown,
			inlined: Direct,
		}
		boxed_by = {
			place,
			act: Layout({ outcome: Missed(miss.why) }),
			saved: 0,
			budget: NoBudget,
			count: Uncounted,
		}
		{
			proved: {
				..proved,
				kinds: boxed_kinds,
				signatures: proved.signatures.map(boxed_signature),
			},
			boxed_by: Ok(boxed_by),
		}
	}
}

## Where the rule missed, and why.
Miss : {
	function : U64,
	at : [Instruction(U64), Function],
	why : Remarks.LayoutMissed,
}

## Whether kava proves any value a `boolean[]` laid out as bytes.
has_bytes : LoweringBasics.Proved -> Bool
has_bytes = |proved| {
	is_bytes = |kind| kind == Array(Bytes)
	kinds = proved.kinds
	kinds.operations.to_list().any(|(_, kind)| is_bytes(kind))
		or kinds.bindings.to_list().any(|(_, kind)| is_bytes(kind))
		or kinds.cells.to_list().any(|(_, kind)| is_bytes(kind))
		or proved.signatures.any(|signature| signature.parameters.any(|p| is_bytes(p.kind)))
}

## The kind kava proves an instruction gives, as Lowering's `proved_after`
## reads it, or none: `walked_items` are the kinds of the code's walked
## items (LoweringBasics' `proved_items`), which a `for ... of`'s step gives.
proved_given :
	LoweringBasics.Proved,
	{
		instruction : Bytecode.Op,
		walked_items : Dict(U64, LoweringBasics.Kind),
	} -> Try(LoweringBasics.Kind, [None])
proved_given = |proved, { instruction, walked_items }| {
	operation = |node, at| proved.kinds.operations.get({ node, at }).map_err(|_| None)
	match instruction {
		IterNext({ slot, exit: _ }) => walked_items.get(slot).map_err(|_| None)
		MakeArray({ count: _, at }) => operation(ArrayLit, at)
		Call(call) => operation(Call, call.at)
		CallMethod({ name: _, site: call }) => operation(Call, call.at)
		GetProperty(_, at) => operation(Member, at)
		GetIndex(at) => operation(Index, at)
		LoadBoxed(named) => proved.kinds.cells.get(named.name).map_err(|_| None)
		_ => Err(None)
	}
}

## One code's walk, with the parameters its signature types `boolean[]`
## and where its jumps land (LoopInvariants' `landings`).
WalkedCode : {
	index : U64,
	code : Bytecode.Code,
	walked : Dict(U64, List(Escapes.StackSource)),
	typed : List(Bool),
	landed : List(Bool),
}

## The first place the rule misses at, or none (the module's header).
first_miss : Bytecode.Program, LoweringBasics.Proved -> Try(Miss, [NoMiss])
first_miss = |program, proved| {
	makers = match KnownFunctions.makers_of(program) {
		Ok(found) => found
		Err(_) => return Ok({
			function: 0,
			at: Function,
			why: FunctionsUnknown,
		})
	}
	known = {
		program,
		makers,
		statics: KnownFunctions.statics_of(program, makers),
	}
	typed = typed_parameters(program, proved)
	var $walks = []
	for index in 0..<program.codes.len() {
		code = program.codes.get(index) ?? crash "LaidOut.first_miss: a code"
		var $sources = []
		walked_items = LoweringBasics.proved_items(proved.kinds, code)
		for at in 0..<code.ops.len() {
			instruction = code.ops.get(at) ?? crash "LaidOut.first_miss: an instruction"
			if proved_given(proved, { instruction, walked_items }) == Ok(Array(Bytes)) {
				match instruction {
					MakeArray(_) | Call(_) => {
						$sources = $sources.append(at)
					}
					_ => return Ok({
						function: index,
						at: Instruction(at),
						why: MadeElsewhere,
					})
				}
			}
		}
		walked = match Escapes.sources_of(known, { index, sites: $sources }) {
			Ok(states) => states
			Err(Unknown) => return Ok({
				function: index,
				at: Function,
				why: WalkUnfollowed,
			})
		}
		$walks = $walks.append({
			index,
			code,
			walked,
			typed: typed.get(index) ?? [],
			landed: LoopInvariants.landings(code.ops),
		})
	}
	walks = $walks
	returners = walks.keep_if(gives_source).map(|walk| walk.index)
	for walk in walks {
		for (at, sources) in walk.walked.to_list() {
			context = {
				walk,
				at,
				sources,
				typed,
				returners,
				known,
				proved,
			}
			match place_miss(context) {
				Ok(why) => return Ok({
					function: walk.index,
					at: Instruction(at),
					why,
				})
				Err(NoMiss) => {}
			}
		}
	}
	Err(NoMiss)
}

## Whether a source may be a `boolean[]` the rule follows in `walk`.
is_source : WalkedCode, Escapes.StackSource -> Bool
is_source = |walk, source|
	!source.sites.is_empty() or source.parameters.any(|p| walk.typed.get(p) ?? False)

## Whether a code returns a `boolean[]` the rule follows.
gives_source : WalkedCode -> Bool
gives_source = |walk|
	walk.walked.to_list().any(
		|(at, sources)|
			match (walk.code.ops.get(at), sources.last()) {
				(Ok(Return), Ok(top)) => is_source(walk, top)
				_ => False
			},
	)

## What one reached place reads, for the rule.
PlaceContext : {
	walk : WalkedCode,
	at : U64,
	sources : List(Escapes.StackSource),
	typed : List(List(Bool)),
	returners : List(U64),
	known : LoweringBasics.Known,
	proved : LoweringBasics.Proved,
}

## Why the rule misses at one reached place, or none.
place_miss : PlaceContext -> Try(Remarks.LayoutMissed, [NoMiss])
place_miss = |context| {
	{
		walk,
		at,
		sources,
		typed,
		returners,
		known,
		proved: _,
	} = context
	instruction = walk.code.ops.get(at) ?? crash "LaidOut.place_miss: a reached place"
	is_carrying = |code| returners.contains(code) or (typed.get(code) ?? []).any(|p| p)
	depth = sources.len()
	read = read_count(instruction)
	reach =
		if read < depth {
			read
		} else {
			depth
		}
	for down in 0..<reach {
		source = sources.get(depth - 1 - down) ?? crash "LaidOut.place_miss: a stack place"
		if is_source(walk, source) {
			if source.unknown and !is_move(instruction) {
				return Ok(MayBeOtherValue)
			}
			if !is_allowed({ walk, at, down, sources, typed }) {
				return Ok(ReadOffList)
			}
		}
		match source.function {
			Ok(callee) if is_carrying(callee) and !is_move(instruction) => {
				held = is_held(known, { index: walk.index, instruction, callee })
				if !is_callee(instruction, down) and !held {
					return Ok(FunctionAsValue)
				}
			}
			_ => {}
		}
	}
	match instruction {
		Call(call) if depth > call.count => call_miss(context, { call, is_carrying })
		_ => Err(NoMiss)
	}
}

## A call the rule checks, and which codes take or give a `boolean[]`.
CallChecked : { call : Bytecode.CallSite, is_carrying : U64 -> Bool }

## Why a direct call of a code that takes or gives a `boolean[]` misses:
## an argument at a `boolean[]` parameter that may be another value, or an
## answer kava doesn't prove a `boolean[]`.
call_miss : PlaceContext, CallChecked -> Try(Remarks.LayoutMissed, [NoMiss])
call_miss = |context, { call, is_carrying }| {
	{
		walk,
		sources,
		typed,
		returners,
		proved,
		at: _,
		known: _,
	} = context
	depth = sources.len()
	callee_source = sources.get(depth - 1 - call.count) ?? crash "LaidOut.call_miss: a callee"
	# A call kava proves gives a `boolean[]` is a source (`first_miss`), so
	# its callee must be a code the walk knows returns one.
	gives_array = proved.kinds.operations.get({ node: Call, at: call.at }) == Ok(Array(Bytes))
	callee = match callee_source.function {
		Ok(code) if is_carrying(code) => code
		_ if gives_array => return Ok(AnswerUnproved)
		_ => return Err(NoMiss)
	}
	parameters = typed.get(callee) ?? []
	for p in 0..<call.count {
		argument = sources.get(depth - call.count + p) ?? crash "LaidOut.call_miss: an argument"
		is_typed = parameters.get(p) ?? False
		if is_typed and (!is_source(walk, argument) or argument.unknown) {
			return Ok(ArgumentUnproved)
		}
	}
	# A code that returns a `boolean[]` is called where kava proves the
	# answer one, and only there.
	if returners.contains(callee) != gives_array {
		Ok(AnswerUnproved)
	} else {
		Err(NoMiss)
	}
}

## Each code's parameters, whether each is a `boolean[]` its signature
## proves, as the lowering types them (LoweringBasics' `typed_parameters_of`,
## the one home): a rest parameter, a destructured one or a method's is
## none, so no call is trusted to pass one.
typed_parameters : Bytecode.Program, LoweringBasics.Proved -> List(List(Bool))
typed_parameters = |program, proved|
	LoweringBasics.typed_parameters_of(program, proved.signatures)
		.map(|kinds| kinds.map(|kind| kind == Array(Bytes)))

## How many of the stack's top places an instruction reads, as the walk
## lays its moves out (Escapes' `step_of`): what it takes, and what it
## reads and leaves (a method's receiver, a walk's array, a stored copy).
read_count : Bytecode.Op -> U64
read_count = |instruction|
	match instruction {
		Pop | SetLocal(_) | SetBoxed(_) | StoreBoxed(_) | Return | Throw(_) | AppendLocal(_) => 1
		JumpIfFalse(_) | SkipIfFalsy(_) | SkipIfTruthy(_) => 1
		SkipIfDefined(_) | SkipIfNotUndefined(_) | ShortIfNullish(_) => 1
		Unary(_, _) | MethodLookup(_, _) | GetProperty(_, _) | UpdateProperty(_) => 1
		IterStart(_) | DestructureItems(_) | CheckDestructurable(_) => 1
		ItemOf(_) | ItemsFrom(_) | PropertiesLeft(_) => 1
		AppendItem | SetField(_) | AppendSpread(_) | SpreadFields(_) | NewInstance(_) => 2
		Binary(_, _) | TemplatePart(_, _) | JumpIfSame(_) | GetIndex(_) => 2
		InstanceOf(_) | UpdateIndex(_) | SetProperty(_, _) | CallSpread(_) => 2
		SetIndex(_) | CallMethodSpread(_) => 3
		MakeArray(made) => made.count
		Call(call) => call.count + 1
		Construct(made) => made.count + 1
		CallMethod({ name: _, site }) => site.count + 2
		CallIndexed(call) => call.count + 2
		# What only copies the top places is a move (`is_move`).
		_ => 0
	}

## Whether an instruction only moves what it reads.
is_move : Bytecode.Op -> Bool
is_move = |instruction|
	match instruction {
		Pop | SetLocal(_) | StoreLocal(_) | Duplicate | DuplicatePair | Nip | Swap | Rotate => True
		_ => False
	}

## Whether the place `down` from the top is a call's callee.
is_callee : Bytecode.Op, U64 -> Bool
is_callee = |instruction, down|
	match instruction {
		Call(call) => down == call.count
		_ => False
	}

## Whether `instruction` stores the function `callee` into the box of a
## slot that holds it for good (KnownFunctions' `held_function`): every read
## of that box is then known to be `callee`, so a call through it is a
## direct call the rule checks.
is_held : LoweringBasics.Known,
{
	index : U64,
	instruction : Bytecode.Op,
	callee : U64,
} -> Bool
is_held = |known, { index, instruction, callee }| {
	slot = match instruction {
		StoreBoxed(assigned) => assigned.slot
		SetBoxed(stored) => stored
		_ => return False
	}
	KnownFunctions.held_function(known, { code: index, slot }) == Ok(callee)
}

## **THE ALLOW-LIST.** Whether the instruction at `at` in `walk`'s code may
## read a `boolean[]` laid out as bytes at the place `down` from the stack's
## top (0 the top).
is_allowed : {
	walk : WalkedCode,
	at : U64,
	down : U64,
	sources : List(Escapes.StackSource),
	typed : List(List(Bool)),
} -> Bool
is_allowed = |{ walk, at, down, sources, typed }| {
	instruction = walk.code.ops.get(at) ?? crash "LaidOut.is_allowed: a reached place"
	match instruction {
		Pop | SetLocal(_) | Return => True
		GetIndex(_) => down == 1
		SetIndex(_) => down == 2
		GetProperty("length", _) => True
		MethodLookup("push", _) | MethodLookup("join", _) => True
		CallMethod({ name: "push", site }) => site.count == 1 and down == 2
		CallMethod({ name: "join", site }) => down == site.count + 1
		# `console.log`'s arguments, above its receiver and the method: a
		# call of the global `console`'s `log` alone (Inspect's writer reads
		# bytes), found as the lowering finds it; any other `log` is a
		# method of the program's own.
		CallMethod({ name: _, site }) if down < site.count =>
			LoopInvariants.is_builtin_call(
				walk.code.ops,
				{
					at,
					landed: walk.landed,
					owner: "console",
					names: ["log"],
				},
			)
		Call(call) if down < call.count => {
			parameter = call.count - 1 - down
			match sources.get(sources.len() - 1 - call.count) {
				Ok(callee) =>
					match callee.function {
						Ok(code) => (typed.get(code) ?? []).get(parameter) ?? False
						Err(NoCode) => False
					}
				Err(_) => False
			}
		}
		_ => False
	}
}
