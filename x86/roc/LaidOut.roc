## This module decides, before the lowering, which of a program's typed
## arrays keep their layout (ItemLayouts' `laid_out_items`: a `boolean[]` as
## bytes, slice B1; an `i64[]` as words, slice W1a): the decision's one home
## (x86/ARRAY_LAYOUTS.md, §2, A7: never a lowering's refusal, never a second
## lowering). Each layout is decided on its own (D2), from one walk.
##
## **THE RULE.** kava's types prove which values are a layout's arrays
## (`LoweringBasics.ProvedKinds`, made with each type on `laid_out_items`,
## so they say `Array(Bytes)` or `Array(Words64)`). A program keeps a layout
## only when every place such a value can reach handles it, so no code that
## reads it as another layout ever meets one. Each code is walked once
## (Escapes' `sources_of`, every slot and stack place by union), following
## the values of the **sources**: each instruction kava proves gives a laid
## out array, each tagged with its layout, and each parameter its signature
## types one. Then, for each layout:
##
## - **a source is a maker or a call of program code**: a literal
##   (`MakeArray`, at its `[`), or a direct call of a code the walk knows,
##   whose returns are checked in turn. Any other (an item or a field read,
##   a walked item, a captured variable, a method's answer) is a place such
##   an array was stored, which these slices don't allow;
## - **a value that may be a source is read only by an allowed instruction**
##   (`is_allowed`): moved (a slot, a drop, a return), read or written at an
##   index, its `length`, the methods its layout takes (ItemLayouts'
##   `methods`), printed by the global `console`'s `log` where its layout
##   prints (`prints`), or passed to a code whose parameter there is typed
##   so, or walked by `for ... of` where its layout walks (ItemLayouts'
##   `walks`: bytes, slice W1b). Anything else, a store into
##   an object, an array or a cell, a spread, any other method, `===`, an
##   untyped parameter, is off the list;
## - **a value that may be a source or another value** (two ways met) is
##   read by nothing but a move;
## - **a code that takes or gives such an array is called directly only**:
##   its function value goes nowhere but a call's callee, slots and the box
##   that holds it for good, each call passes a source at each typed
##   parameter, and a call is proved to give such an array exactly where its
##   callee returns one;
## - **every code's walk settles** (no `try`: `ProgramHasTry`).
##
## A miss keeps every array of that layout boxed, as before its slice, byte
## for byte: the proved `Array(layout)` kinds are made `Array(Boxed)`, and
## the miss is the program's remark (Remarks' "LAYOUT"). A layout no value of
## the program has is untouched.
import js.Bytecode
import Escapes
import ItemLayouts
import KnownFunctions
import LoopInvariants
import LoweringBasics
import Remarks

LaidOut :: [].{

	## The decision: the proved kinds the lowering reads, and, for each
	## layout the program keeps boxed, the remark that says where and why.
	Decision : { proved : LoweringBasics.Proved, boxed_by : List(Remarks.Remark) }

	## `proved` as the lowering reads it, by the module's rule.
	decision_of : Bytecode.Program, LoweringBasics.Proved -> LaidOut.Decision
	decision_of = |program, proved| {
		present = laid_layouts.keep_if(|layout| has_layout(proved, layout))
		if present.is_empty() {
			return { proved, boxed_by: [] }
		}
		misses = layout_misses(program, { proved, layouts: present })
		if misses.is_empty() {
			return { proved, boxed_by: [] }
		}
		missed = misses.map(|miss| miss.layout)
		unlaid = |_, kind|
			match kind {
				Array(layout) if missed.contains(layout) => Array(Boxed)
				_ => kind
			}
		kinds = proved.kinds
		boxed_kinds = {
			operations: kinds.operations.map(unlaid),
			bindings: kinds.bindings.map(unlaid),
			cells: kinds.cells.map(unlaid),
		}
		boxed_signature = |signature| {
			..signature,
			parameters: signature.parameters.map(|p| { ..p, kind: unlaid({}, p.kind) }),
		}
		remark = |miss| {
			place: {
				function: miss.function,
				at: miss.at,
				source: Unknown,
				inlined: Direct,
			},
			act: Layout({ layout: miss.layout, outcome: Missed(miss.why) }),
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
			boxed_by: misses.map(remark),
		}
	}

	## The kind kava proves an instruction gives, as Lowering's `proved_after`
	## reads it, or none: `walked_items` are the kinds of the code's walked
	## items (LoweringBasics' `proved_items`), which a `for ... of`'s step
	## gives. CountedWalks reads it too.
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
}

## Where the rule missed for a layout, and why.
Miss : {
	layout : ItemLayouts.ItemLayout,
	function : U64,
	at : [Instruction(U64), Function],
	why : Remarks.LayoutMissed,
}

## The layouts a typed array may be laid out in (ItemLayouts'
## `laid_out_items`, each by its layout), in their order there.
laid_layouts : List(ItemLayouts.ItemLayout)
laid_layouts =
	ItemLayouts.laid_out_items
		.map(ItemLayouts.stored_layout)
		.drop_if(|layout| layout == Boxed)

## Whether kava proves any value an array laid out as `layout`.
has_layout : LoweringBasics.Proved, ItemLayouts.ItemLayout -> Bool
has_layout = |proved, layout| {
	is_laid = |kind| kind == Array(layout)
	kinds = proved.kinds
	kinds.operations.to_list().any(|(_, kind)| is_laid(kind))
		or kinds.bindings.to_list().any(|(_, kind)| is_laid(kind))
		or kinds.cells.to_list().any(|(_, kind)| is_laid(kind))
		or proved.signatures.any(|signature| signature.parameters.any(|p| is_laid(p.kind)))
}

## One code's walk, seen for one layout: the sites of its sources of that
## layout, the parameters its signature types an array of it, and where its
## jumps land (LoopInvariants' `landings`).
WalkedCode : {
	index : U64,
	code : Bytecode.Code,
	walked : Dict(U64, List(Escapes.StackSource)),
	own_sites : List(U64),
	typed : List(Bool),
	landed : List(Bool),
}

## One code's walk, every layout's sources tagged by their layout.
TaggedWalk : {
	index : U64,
	code : Bytecode.Code,
	walked : Dict(U64, List(Escapes.StackSource)),
	sites : List({ at : U64, layout : ItemLayouts.ItemLayout }),
	landed : List(Bool),
}

## What the rule is asked of a program: kava's proofs, and the layouts its
## values have.
LayoutsAsked : { proved : LoweringBasics.Proved, layouts : List(ItemLayouts.ItemLayout) }

## The first place the rule misses at for each of `layouts` that misses, in
## `layouts`' order (the module's header): one walk of each code, its sources
## tagged by layout, then each layout's rule over it.
layout_misses : Bytecode.Program, LayoutsAsked -> List(Miss)
layout_misses = |program, { proved, layouts }| {
	makers = match KnownFunctions.makers_of(program) {
		Ok(found) => found
		Err(_) => return layouts.map(
			|layout| {
				layout,
				function: 0,
				at: Function,
				why: FunctionsUnknown,
			},
		)
	}
	known = {
		program,
		makers,
		statics: KnownFunctions.statics_of(program, makers),
	}
	var $early = []
	var $walks = []
	for index in 0..<program.codes.len() {
		code = program.codes.get(index) ?? crash "LaidOut.layout_misses: a code"
		var $sites = []
		walked_items = LoweringBasics.proved_items(proved.kinds, code)
		for at in 0..<code.ops.len() {
			instruction = code.ops.get(at) ?? crash "LaidOut.layout_misses: an instruction"
			match LaidOut.proved_given(proved, { instruction, walked_items }) {
				Ok(Array(layout)) if layouts.contains(layout) =>
					match instruction {
						MakeArray(_) | Call(_) => {
							$sites = $sites.append({ at, layout })
						}
						_ => {
							$early = $early.append({
								layout,
								function: index,
								at: Instruction(at),
								why: MadeElsewhere,
							})
						}
					}
				_ => {}
			}
		}
		sites = $sites
		match Escapes.sources_of(known, { index, sites: sites.map(|site| site.at) }) {
			Ok(walked) => {
				$walks = $walks.append({
					index,
					code,
					walked,
					sites,
					landed: LoopInvariants.landings(code.ops),
				})
			}
			Err(Unknown) => {
				why = if code.ops.any(is_try) {
					ProgramHasTry
				} else {
					WalkUnfollowed
				}
				$early = $early.concat(
					layouts.map(
						|layout| {
							layout,
							function: index,
							at: Function,
							why,
						},
					),
				)
			}
		}
	}
	early = $early
	walks = $walks
	typed_kinds = LoweringBasics.typed_parameters_of(program, proved.signatures)
	var $misses = []
	for layout in layouts {
		match early.find_first(|miss| miss.layout == layout) {
			Ok(miss) => {
				$misses = $misses.append(miss)
			}
			Err(_) => {
				typed = typed_kinds.map(|kinds| kinds.map(|kind| kind == Array(layout)))
				seen = walks.map(
					|walk| {
						index: walk.index,
						code: walk.code,
						walked: walk.walked,
						own_sites: walk.sites
							.keep_if(|site| site.layout == layout)
							.map(|site| site.at),
						typed: typed.get(walk.index) ?? [],
						landed: walk.landed,
					},
				)
				# The first reached place the rule misses at, code by code.
				returners = seen.keep_if(gives_source).map(|walk| walk.index)
				var $missed = []
				for walk in seen {
					for (at, sources) in walk.walked.to_list() {
						if $missed.is_empty() {
							context = {
								walk,
								at,
								sources,
								layout,
								typed,
								returners,
								known,
								proved,
							}
							match place_miss(context) {
								Ok(why) => {
									$missed = [
										{
											layout,
											function: walk.index,
											at: Instruction(at),
											why,
										},
									]
								}
								Err(NoMiss) => {}
							}
						}
					}
				}
				$misses = $misses.concat($missed)
			}
		}
	}
	$misses
}

## Whether an instruction enters, leaves or rethrows from a `try`, which no
## walk follows (Escapes' `sources_of`).
is_try : Bytecode.Op -> Bool
is_try = |instruction|
	match instruction {
		EnterTry(_) | LeaveTry | Rethrow => True
		_ => False
	}

## Whether a source may be an array of the layout the rule follows in
## `walk`.
is_source : WalkedCode, Escapes.StackSource -> Bool
is_source = |walk, source|
	source.sites.any(|site| walk.own_sites.contains(site))
		or source.parameters.any(|p| walk.typed.get(p) ?? False)

## Whether a code returns an array of the layout the rule follows.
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
	layout : ItemLayouts.ItemLayout,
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
		layout,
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
			if !is_allowed({
				walk,
				at,
				down,
				sources,
				layout,
				typed,
			}) {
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

## A call the rule checks, and which codes take or give an array of the
## layout.
CallChecked : { call : Bytecode.CallSite, is_carrying : U64 -> Bool }

## Why a direct call of a code that takes or gives an array of the layout
## misses: an argument at a typed parameter that may be another value, or
## an answer kava proves one where the callee gives none, or the reverse.
call_miss : PlaceContext, CallChecked -> Try(Remarks.LayoutMissed, [NoMiss])
call_miss = |context, { call, is_carrying }| {
	{
		walk,
		sources,
		layout,
		typed,
		returners,
		proved,
		at: _,
		known: _,
	} = context
	depth = sources.len()
	callee_source = sources.get(depth - 1 - call.count) ?? crash "LaidOut.call_miss: a callee"
	# A call kava proves gives an array of the layout is a source
	# (`layout_misses`), so its callee must be a code the walk knows returns
	# one.
	gives_array = proved.kinds.operations.get({ node: Call, at: call.at }) == Ok(Array(layout))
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
	# A code that returns an array of the layout is called where kava
	# proves the answer one, and only there.
	if returners.contains(callee) != gives_array {
		Ok(AnswerUnproved)
	} else {
		Err(NoMiss)
	}
}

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
## read an array laid out as `layout` at the place `down` from the stack's
## top (0 the top): the methods it takes, and `console.log` where it prints,
## by its layout's uses (ItemLayouts' `uses_of`, which both backends handle).
is_allowed : {
	walk : WalkedCode,
	at : U64,
	down : U64,
	sources : List(Escapes.StackSource),
	layout : ItemLayouts.ItemLayout,
	typed : List(List(Bool)),
} -> Bool
is_allowed = |
	{
		walk,
		at,
		down,
		sources,
		layout,
		typed,
	},
| {
	instruction = walk.code.ops.get(at) ?? crash "LaidOut.is_allowed: a reached place"
	uses = ItemLayouts.uses_of(layout)
	takes = |name| uses.methods.contains(name)
	match instruction {
		Pop | SetLocal(_) | Return => True
		GetIndex(_) => down == 1
		SetIndex(_) => down == 2
		GetProperty("length", _) => True
		# A `for ... of` walks its array in place: its step reads the hidden
		# slot alone, by the layout's lowering (IndexLowering's
		# `walk_step_items`), or as the counted loop's item read.
		IterStart(_) => uses.walks and down == 0
		MethodLookup(name, _) if name == "push" or name == "join" => takes(name)
		CallMethod({ name: "push", site }) => takes("push") and site.count == 1 and down == 2
		CallMethod({ name: "join", site }) => takes("join") and down == site.count + 1
		# `console.log`'s arguments, above its receiver and the method: a
		# call of the global `console`'s `log` alone (Inspect's writer reads
		# the layout's boxed copy), found as the lowering finds it; any other
		# `log` is a method of the program's own.
		CallMethod({ name: _, site }) if down < site.count =>
			uses.prints
				and LoopInvariants.is_builtin_call(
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
