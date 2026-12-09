## This module lowers JavaScript's calls and what makes a closure's
## pieces: a call of a function known by its code, directly, or of any
## other value, through it (`call_items`); a closure record made as the
## program runs (`record_items`); a captured variable's cell loaded, stored
## and stepped (`boxed_load_items`, `boxed_store_items`,
## `cell_update_items`); the spreads and rests (`spread_items`); and a
## `try`'s handler pushed (`try_items`).
##
## It stands apart from Lowering because calls and closures are a family
## read whole beside the runtime routines they call, and none of them needs
## the walk: Lowering's dispatch hands each its site and state, and takes
## back what it lowered.
##
## Each lowering that hands its code to `site_items` decides, then emits:
## it decides what to emit as a `CallPlan` of plain data, and
## `call_plan_items` emits that plan, making no decision of its own.
## `record_items`, `boxed_load_items` and `boxed_store_items` still emit
## directly.
import Heap
import js.Bytecode
import Assembly
import Boxing
import BuiltinLowering
import Emit
import LoweringBasics
import Runtime
import RuntimeBuilders
import X86

CallLowering :: [].{

	## A call: of a function known by its code, directly, `rbx` holding its
	## closure record when it has one; of any other value, through it.
	call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	call_items = |site, { state, count }| {
		callee_place = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 1)
		match LoweringBasics.kind_below(state, count) {
			Function(made) => direct_call_items(
				site,
				{
					state,
					count,
					made,
					record: Err(NoRecord),
				},
			)
			Closure(made) => {
				codes = site.context.program.codes
				callee = codes.get(made) ?? crash "CallLowering.call_items: a function's code"
				takes_count = match callee.arguments {
					Each(parameters) => parameters == count
					Packed(_) => True
				}
				if takes_count {
					direct_call_items(
						site,
						{
							state,
							count,
							made,
							record: Ok(callee_place),
						},
					)
				} else {
					value_call_items(site, { state, count, taken: count + 1 })
				}
			}
			Value => value_call_items(site, { state, count, taken: count + 1 })
			TimerFunction(name) => BuiltinLowering.timer_items(site, { state, count, name })
			# node's TypeError for `Map()` or `Set()` without `new`.
			CollectionClass(name) => {
				Ok({
					statements: LoweringBasics.site_items(
						site,
						|_| CallLowering.call_plan_items(
							ConstructorRequired(Runtime.new_required_text(name)),
						),
					),
					falls: Ends,
					branch: NoBranch,
					result: GivesNothing,
				})
			}
			Static("String") => {
				made =
					if count == 0 {
						EmptyString(callee_place)
					} else {
						argument_kind = LoweringBasics.kind_below(state, count - 1)
						if LoweringBasics.is_value_kind(argument_kind) {
							argument = LoweringBasics.stack_place(
								site.code,
								state.stack_kinds.len() - count,
							)
							StringOf({ argument, callee: callee_place })
						} else {
							phrase = LoweringBasics.kind_phrase(argument_kind)
							return LoweringBasics.refusal(site, "`String` of ${phrase}")
						}
					}
				Ok(
					LoweringBasics.falling(
						LoweringBasics.site_items(site, |_| CallLowering.call_plan_items(made)),
						LoweringBasics.with_top(
							LoweringBasics.without_top(state, count + 1),
							String,
						),
					),
				)
			}
			Static(name) if BuiltinLowering.conversion_names.contains(name) =>
				BuiltinLowering.conversion_call_items(site, { state, count, name })
			kind => LoweringBasics.refusal(site, "a call of ${LoweringBasics.kind_phrase(kind)}")
		}
	}

	## A direct call of the function `made`: its closure record, at `record`
	## when it has one, in `rbx`, its arguments pushed, the last first, the
	## call, and its result in the callee's place.
	direct_call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		made : U64,
		record : Try(X86.Mem, [NoRecord]),
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	direct_call_items = |site, { state, count, made, record }| {
		callee = match site.context.program.codes.get(made) {
			Ok(code) => code
			Err(_) => crash "CallLowering.direct_call_items: a function's code"
		}
		counted = match callee.arguments {
			Each(parameters) =>
				if parameters != count {
					given = LoweringBasics.count_text(count, "argument")
					taken = LoweringBasics.count_text(parameters, "parameter")
					return LoweringBasics.refusal(site, "a call with ${given} to ${taken}")
				} else {
					Err(Uncounted)
				}
			Packed(_) => Ok(count.to_i64_wrap())
		}
		base = state.stack_kinds.len() - count - 1
		arguments_checked(site, { state, count })?
		result = site.context.returns.get(made) ?? crash "CallLowering.direct_call_items: a result"
		called = |_|
			CallLowering.call_plan_items(
				DirectCalled({
					record,
					arguments: argument_places(site, { state, count }),
					counted,
					code: LoweringBasics.code_label(made),
					popped: pushed_bytes(count),
					result: LoweringBasics.stack_place(site.code, base),
				}),
			)
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, called),
				LoweringBasics.with_top(LoweringBasics.without_top(state, count + 1), result),
			),
		)
	}

	## The `count` arguments on top of the stack held to what a call can
	## push (`LoweringBasics.is_argument_kind`, an `Integer` as it is): a
	## refusal for a function, `console` or a method among them.
	arguments_checked : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
	} -> Try({}, [Refused(Str)])
	arguments_checked = |site, { state, count }| {
		for back in 0..<count {
			if !LoweringBasics.is_argument_kind(LoweringBasics.kind_below(state, back)) {
				return LoweringBasics.refusal(
					site,
					"a call with a function, `console` or a method as an argument",
				)
			}
		}
		Ok({})
	}

	## The places of the `count` arguments on top of the stack, the last
	## first, the order they are pushed in (`arguments_checked` held them to
	## what a call can push).
	argument_places : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
	} -> List(X86.Mem)
	argument_places = |site, { state, count }| {
		base = state.stack_kinds.len() - count
		var $places = []
		for back in 0..<count {
			$places = $places.append(LoweringBasics.stack_place(site.code, base + count - 1 - back))
		}
		$places
	}

	## The bytes a call's `count` pushed arguments take on the machine's
	## stack, taken off after it: none when it pushed none.
	pushed_bytes : U64 -> Try(I64, [NonePushed])
	pushed_bytes = |count|
		if count > 0 {
			Ok((8 * count).to_i64_wrap())
		} else {
			Err(NonePushed)
		}

	## A call through a value, as `value_call` decides it.
	ValueCall : {
		callee : X86.Mem,
		arguments : List(X86.Mem),
		count : I64,
		receiver : Try(X86.Mem, [NoReceiver]),
		popped : Try(I64, [NonePushed]),
		result : X86.Mem,
	}

	## The call through the value below the `count` arguments on top of the
	## stack (`arguments_checked` held them), its result in the place of the
	## `taken` values on top (the callee and the arguments, and a method
	## call's receiver, which it passes in `rdx`).
	value_call : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		taken : U64,
	} -> CallLowering.ValueCall
	value_call = |site, { state, count, taken }| {
		depth = state.stack_kinds.len()
		# A method's receiver, or `undefined` (Lowering's `entry_items`).
		receiver =
			if taken == count + 2 {
				Ok(receiver_place(site, { state, count }))
			} else {
				Err(NoReceiver)
			}
		{
			callee: LoweringBasics.stack_place(site.code, depth - count - 1),
			arguments: argument_places(site, { state, count }),
			count: count.to_i64_wrap(),
			receiver,
			popped: pushed_bytes(count),
			result: LoweringBasics.stack_place(site.code, depth - taken),
		}
	}

	## The place of a method call's receiver, below its callee and its
	## `count` arguments on top of the stack.
	receiver_place : LoweringBasics.Site, { state : LoweringBasics.State, count : U64 } -> X86.Mem
	receiver_place = |site, { state, count }|
		LoweringBasics.stack_place(site.code, state.stack_kinds.len() - count - 2)

	## A call through the value below the `count` arguments on top of the
	## stack: stopped unless it is a function, else its record in `rbx`, the
	## arguments pushed, their count in `rcx`, and a call of its value entry.
	## The result, a `Value`, takes the place of the `taken` values on top (the
	## callee and the arguments, and a method call's receiver).
	value_call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		taken : U64,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	value_call_items = |site, { state, count, taken }| {
		arguments_checked(site, { state, count })?
		Ok(value_lowered(site, { state, count, taken }))
	}

	## The call through a value `value_call` decides, lowered: its result,
	## a `Value`, in the place of the `taken` values on top.
	value_lowered : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		taken : U64,
	} -> LoweringBasics.Lowered
	value_lowered = |site, { state, count, taken }|
		LoweringBasics.falling(
			LoweringBasics.site_items(
				site,
				|_| CallLowering.call_plan_items(
					ValueCalled(value_call(site, { state, count, taken })),
				),
			),
			LoweringBasics.with_top(LoweringBasics.without_top(state, taken), Value),
		)

	## A method call `o.key(...)` of a `Value` its lookup found: when that
	## value is the closure of one of the codes a class's table may hold
	## under `key` (`MethodTables`), taking the receiver and `count`
	## arguments, a direct call of the code, the receiver its first argument
	## and `rbx` its closure record; any other value, or a receiver that is
	## no object, the call through the value, `value_call_items`. The test is
	## exact: a closure's first word is the distance to its code's value
	## entry, so the same entry is the same code, and the direct entry with
	## every argument given does what the value entry does.
	method_call_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		count : U64,
		key : Str,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	method_call_items = |site, { state, count, key }| {
		arguments_checked(site, { state, count })?
		context = site.context
		takes_count = |made|
			match context.program.codes.get(made) {
				Ok(callee) =>
					callee.arguments == Each(count + 1) and context.escaped_codes.contains(made)
				Err(_) => False
			}
		guessed = (context.methods.codes.get(key) ?? []).keep_if(takes_count)
		receiver_kind = LoweringBasics.kind_below(state, count + 1)
		if guessed.is_empty() or !(receiver_kind == Object or receiver_kind == Value) {
			return Ok(value_lowered(site, { state, count, taken: count + 2 }))
		}
		(first, others) = match guessed {
			[one, .. as rest] => (one, rest)
			[] => crash "CallLowering.method_call_items: a guess, tested above"
		}
		guess = |made| {
			entry: LoweringBasics.value_label(made),
			direct: LoweringBasics.inner_label(site, "method_call_${made.to_str()}"),
			code: LoweringBasics.code_label(made),
		}
		# The guesses' tests and direct calls, then the call through a value.
		guessing = |_|
			CallLowering.call_plan_items(
				MethodGuessed({
					receiver: receiver_place(site, { state, count }),
					first: guess(first),
					others: others.map(guess),
					popped: pushed_bytes(count + 1),
					way: LoweringBasics.slow_way(site, "method_call"),
					slow: value_call(site, { state, count, taken: count + 2 }),
				}),
			)
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, guessing),
				LoweringBasics.with_top(LoweringBasics.without_top(state, count + 2), Value),
			),
		)
	}

	## A closure made as the program runs: its record taken from the heap, the
	## distances to its value entry and its text, and the address of each cell
	## it captures (0 for a function known before the program runs), boxed at
	## `place`.
	record_items : LoweringBasics.Site,
	{
		made : U64,
		captures : List(U64),
		place : X86.Mem,
	} -> List(Assembly.Statement)
	record_items = |site, { made, captures, place }| {
		count = captures.len()
		var $items = [
			Emit.imm(Rdi, (24 + 8 * count).to_i64_wrap()),
			Emit.call(Heap.allocate(Closure)),
			Emit.address_of(Rcx, LoweringBasics.value_label(made)),
			Emit.minus(Rcx, Rax),
			Emit.store(Emit.mem(Rax, 0), Rcx),
			Emit.address_of(Rcx, LoweringBasics.function_text_label(made)),
			Emit.minus(Rcx, Rax),
			Emit.minus_imm(Rcx, 8),
			Emit.store(Emit.mem(Rax, 8), Rcx),
			Emit.imm(Rcx, count.to_i64_wrap()),
			Emit.store(Emit.mem(Rax, 16), Rcx),
		]
		for (capture, from) in captures.map_with_index(|from, capture| (capture, from)) {
			held =
				if site.context.cells.contains(from) {
					Emit.load(Rcx, LoweringBasics.slot_place(from))
				} else {
					Emit.zero(Rcx)
				}
			field = Emit.mem(Rax, (24 + 8 * capture).to_i64_wrap())
			$items = $items.concat([held, Emit.store(field, Rcx)])
		}
		$items.concat([
			Emit.imm(Rcx, Boxing.tag_bits(Boxing.function_tag)),
			Emit.plus(Rax, Rcx),
			Emit.store(place, Rax),
		])
	}

	## A cell's value pushed, or a plain slot's.
	boxed_load_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
	} -> List(Assembly.Statement)
	boxed_load_items = |site, { state, slot }|
		if site.context.cells.contains(slot) {
			CallLowering.cell_load_items({
				cell: LoweringBasics.slot_place(slot),
				to: LoweringBasics.stack_place(site.code, state.stack_kinds.len()),
			})
		} else {
			LoweringBasics.load_items(site, { state, slot })
		}

	## The value on top of the stack stored in a cell, or in a plain slot.
	boxed_store_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
	} -> List(Assembly.Statement)
	boxed_store_items = |site, { state, slot }|
		if site.context.cells.contains(slot) {
			CallLowering.cell_store_items({
				cell: LoweringBasics.slot_place(slot),
				from: LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1),
			})
		} else {
			LoweringBasics.store_items(site, { state, slot })
		}

	## The value of the cell whose address is at `cell` pushed at `to`.
	cell_load_items : { cell : X86.Mem, to : X86.Mem } -> List(Assembly.Statement)
	cell_load_items = |{ cell, to }| [
		Emit.load(Rax, cell),
		Emit.load(Rax, Emit.mem(Rax, 0)),
		Emit.store(to, Rax),
	]

	## The value at `from` stored in the cell whose address is at `cell`.
	cell_store_items : { cell : X86.Mem, from : X86.Mem } -> List(Assembly.Statement)
	cell_store_items = |{ cell, from }| [
		Emit.load(Rcx, cell),
		Emit.load(Rax, from),
		Emit.store(Emit.mem(Rcx, 0), Rax),
	]

	## `++` or `--` of a cell's value, checked a number: the cell stepped, and
	## the old value (postfix) or the new (prefix) pushed.
	cell_update_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		step : Bytecode.Update,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	cell_update_items = |site, { state, slot, step }| {
		_ = LoweringBasics.slot_kind(site, { state, slot, name: "a variable" })?
		stepped = |_|
			CallLowering.call_plan_items(
				CellStepped({
					cell: LoweringBasics.slot_place(slot),
					delta: step.delta.to_bits().to_i64_wrap(),
					top: LoweringBasics.stack_place(site.code, state.stack_kinds.len()),
					pushed: match step.fixity {
						Postfix => Old
						Prefix => New
					},
				}),
			)
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, stepped),
				LoweringBasics.with_top(state, Number),
			),
		)
	}

	## The instructions of spreads and rests: an array literal's items and
	## spreads appended (`[...xs, 1]`), a call's arguments spread (`f(...xs)`,
	## `console.log(...xs)`, `Math.max(...xs)`), an object's properties spread
	## (`{ ...o }`), and an object pattern's rest.
	spread_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		instruction : Bytecode.Op,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	spread_items = |site, { state, instruction }| {
		depth = state.stack_kinds.len()
		top_place = |down| LoweringBasics.stack_place(site.code, depth - 1 - down)
		top_kind = LoweringBasics.kind_below(state, 0)
		if !LoweringBasics.is_value_kind(top_kind) {
			return LoweringBasics.refusal(
				site,
				"a spread or a rest of ${LoweringBasics.kind_phrase(top_kind)}",
			)
		}
		# Each plan is made only where code is written (`site_items`).
		lowered = |planned, after|
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(site, |_| CallLowering.call_plan_items(planned({}))),
					after,
				),
			)
		match instruction {
			AppendItem =>
				lowered(
					|_| ItemAppended({ array: top_place(1), appended: top_place(0) }),
					LoweringBasics.without_top(state, 1),
				)
			AppendSpread(_) =>
				lowered(
					|_| SpreadAppended({ array: top_place(1), spread: top_place(0) }),
					LoweringBasics.without_top(state, 1),
				)
			SpreadFields(_) =>
				lowered(
					|_| FieldsSpread({ object: top_place(1), spread: top_place(0) }),
					LoweringBasics.without_top(state, 1),
				)
			PropertiesLeft({ keys, at: _ }) =>
				lowered(
					|_| RestTaken({
						keys: keys.map(|key| LoweringBasics.text_label(site, key)),
						object: top_place(0),
					}),
					LoweringBasics.with_top(LoweringBasics.without_top(state, 1), Object),
				)
			CallSpread(_) =>
				match LoweringBasics.kind_below(state, 1) {
					Closure(_) | Value =>
						lowered(
							|_| SpreadCalled({
								callee: top_place(1),
								spread: top_place(0),
								receiver: Err(NoReceiver),
								result: top_place(1),
							}),
							LoweringBasics.with_top(LoweringBasics.without_top(state, 2), Value),
						)
					kind => LoweringBasics.refusal(
						site,
						"a call with a spread of ${LoweringBasics.kind_phrase(kind)}",
					)
				}
			CallMethodSpread(_) => {
				receiver = top_place(2)
				after = |kind| LoweringBasics.with_top(LoweringBasics.without_top(state, 3), kind)
				match LoweringBasics.kind_below(state, 1) {
					Log => lowered(|_| SpreadLogged(top_place(0)), after(Undefined))
					StaticMethod({ owner: "Math", name }) if name == "max" or name == "min" => {
						extreme = if name == "max" {
							0
						} else {
							1
						}
						lowered(
							|_| ExtremeSpread({
								spread: top_place(0),
								extreme,
								result: receiver,
							}),
							after(Number),
						)
					}
					Value =>
						lowered(
							|_| SpreadCalled({
								callee: top_place(1),
								spread: top_place(0),
								receiver: Ok(receiver),
								result: receiver,
							}),
							after(Value),
						)
					kind => LoweringBasics.refusal(
						site,
						"a method call with a spread of ${LoweringBasics.kind_phrase(kind)}",
					)
				}
			}
			_ => crash "CallLowering.spread_items: a spread's or a rest's instruction"
		}
	}

	## A `try`'s handler pushed: its record on the machine's stack (the code
	## a throw enters, the frame's `rbp`, the handler before it), the innermost
	## handler made it. The code a throw enters puts the value thrown where the
	## stack's top was, with a `finally`'s line and column under it (0 and 0,
	## which only node's report of an uncaught throw would read), and jumps to
	## the handler's instruction. A throw may come from anywhere in the `try`,
	## after its variables took other kinds, so there each holds a `Value`.
	try_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		skip : U64,
		handling : Bytecode.Handling,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	try_items = |site, { state, skip, handling }| {
		target = LoweringBasics.forward(site, skip)
		depth = state.stack_kinds.len()
		place = |above| LoweringBasics.stack_place(site.code, depth + above)
		widened = {
			..state,
			slots: state.slots.map(
				|slot|
					match slot {
						Ready(kind) if LoweringBasics.is_value_kind(kind) => Ready(Value)
						# A throw may come after its declaration ran.
						Unready => Unsure
						_ => slot
					},
			),
		}
		(thrown, sent) = match handling {
			Catching => (Caught(place(0)), LoweringBasics.with_top(widened, Value))
			Finishing => (
				Finished({
					line: place(0),
					column: place(1),
					exception: place(2),
				}),
				LoweringBasics.with_top(
					LoweringBasics.with_top(LoweringBasics.with_top(widened, Number), Number),
					Value,
				),
			)
		}
		entered = |_|
			CallLowering.call_plan_items(
				TryEntered({
					landing: "${LoweringBasics.place_label(site.context, site.at)}_thrown",
					after: "${LoweringBasics.place_label(site.context, site.at)}_tried",
					thrown,
					handler: LoweringBasics.place_label(site.context, target),
				}),
			)
		Ok({
			statements: LoweringBasics.site_items(site, entered),
			falls: Falls(state),
			branch: Branch({ target, state: sent }),
			result: GivesNothing,
		})
	}

	## What this module's lowerings decided to emit for a call, a cell's
	## step, a spread or a rest, or a `try`'s entry.
	CallPlan : [
		## node's TypeError for a collection class called without `new`, its
		## message the text at the label given, thrown.
		ConstructorRequired(Str),

		## `String()`: the empty string, stored at the place given.
		EmptyString(X86.Mem),

		## `String(x)`: the text of the value at `argument`, stored at `callee`.
		StringOf({ argument : X86.Mem, callee : X86.Mem }),

		## A direct call of the code at `code`: the closure record at `record`
		## in `rbx` when it has one, the `arguments` pushed in order, their
		## count in `rcx` when `counted`, the call, the `popped` bytes taken off
		## the machine's stack, and the result stored at `result`.
		DirectCalled(
			{
				record : Try(X86.Mem, [NoRecord]),
				arguments : List(X86.Mem),
				counted : Try(I64, [Uncounted]),
				code : Str,
				popped : Try(I64, [NonePushed]),
				result : X86.Mem,
			},
		),

		## A call through the value at `callee` (`ValueCall`): stopped unless
		## it is a function, else its record in `rbx`, the arguments pushed,
		## their count in `rcx`, the receiver or `undefined` in `rdx`, a call
		## of its value entry, and the result stored at `result`.
		ValueCalled(CallLowering.ValueCall),

		## A method call that guesses its code: the `slow` call's callee tested
		## a function and its entry each guess's, the `first` guess falling
		## through to its direct call, each of the `others` jumping to its
		## own; each direct call takes the `slow` call's arguments and the
		## receiver at `receiver`, the `popped` bytes taken off after it, its
		## result stored at `receiver`; a miss takes `way`'s slow way, the
		## `slow` call through the value.
		MethodGuessed(
			{
				receiver : X86.Mem,
				first : CallLowering.Guess,
				others : List(CallLowering.Guess),
				popped : Try(I64, [NonePushed]),
				way : { slow : Str, done : Str },
				slow : CallLowering.ValueCall,
			},
		),

		## `++` or `--` of the cell whose address is at `cell`, by the double
		## whose bits are `delta`, checked a number, the `Old` value or the
		## `New` stored at `top`.
		CellStepped(
			{
				cell : X86.Mem,
				delta : I64,
				top : X86.Mem,
				pushed : [Old, New],
			},
		),

		## `[..., x]`: the value at `appended` appended to the array at `array`.
		ItemAppended({ array : X86.Mem, appended : X86.Mem }),

		## `[...xs]`: the items of the value at `spread` appended to the array
		## at `array`.
		SpreadAppended({ array : X86.Mem, spread : X86.Mem }),

		## `{ ...o }`: the fields of the value at `spread` copied to the object
		## at `object`.
		FieldsSpread({ object : X86.Mem, spread : X86.Mem }),

		## An object pattern's rest: an object of the fields of the one at
		## `object` but those named by the texts at the labels `keys`, stored
		## over it.
		RestTaken({ keys : List(Str), object : X86.Mem }),

		## `f(...xs)` or `o.f(...xs)`: the value at `callee` called with the
		## items of the value at `spread`, the receiver at `receiver` or
		## `undefined`, the result stored at `result`.
		SpreadCalled(
			{
				callee : X86.Mem,
				spread : X86.Mem,
				receiver : Try(X86.Mem, [NoReceiver]),
				result : X86.Mem,
			},
		),

		## `console.log(...xs)` of the value at the place given.
		SpreadLogged(X86.Mem),

		## `Math.max(...xs)` (`extreme` 0) or `Math.min(...xs)` (1) of the
		## value at `spread`, stored at `result`.
		ExtremeSpread(
			{
				spread : X86.Mem,
				extreme : I64,
				result : X86.Mem,
			},
		),

		## A `try`'s handler pushed, its throw entering at `landing`, which
		## places the exception as `thrown` says and jumps to `handler`; the
		## code goes on at `after`.
		TryEntered(
			{
				landing : Str,
				after : Str,
				thrown : [
					Caught(X86.Mem),
					Finished(
						{
							line : X86.Mem,
							column : X86.Mem,
							exception : X86.Mem,
						},
					),
				],
				handler : Str,
			},
		),
	]

	## A code a method call guesses: its value entry's label, the label of
	## its direct call here, and its code's label.
	Guess : {
		entry : Str,
		direct : Str,
		code : Str,
	}

	## The statements that carry out a call plan.
	call_plan_items : CallLowering.CallPlan -> List(Assembly.Statement)
	call_plan_items = |plan|
		match plan {
			ConstructorRequired(text) => [
				Emit.address_of(Rsi, text),
				Emit.address_of(Rdi, Runtime.error_name_label("TypeError")),
				Emit.call(Runtime.new_error),
				Emit.jmp(Runtime.throw),
			]
			EmptyString(callee) => [
				Emit.address_of(Rax, "runtime_text_empty"),
				Emit.imm(Rcx, Boxing.tag_bits(Boxing.string_tag)),
				Emit.plus(Rax, Rcx),
				Emit.store(callee, Rax),
			]
			StringOf({ argument, callee }) => [
				Emit.load(Rdi, argument),
				Emit.call(Runtime.text_of_boxed),
				Emit.store(callee, Rax),
			]
			DirectCalled(
				{
					record,
					arguments,
					counted,
					code,
					popped,
					result,
				},
			) => {
				loaded = match record {
					Ok(place) => [
						Emit.load(Rbx, place),
						Emit.shl(Rbx, 16),
						Emit.shr(Rbx, 16),
					]
					Err(NoRecord) => []
				}
				count_items = match counted {
					Ok(count) => [Emit.imm(Rcx, count)]
					Err(Uncounted) => []
				}
				[
					loaded,
					pushed_items(arguments),
					count_items,
					[CallTo(code)],
					popped_items(popped),
					[Instruction(MovMemReg({ to: result, from: Rax }))],
				].join()
			}
			ValueCalled(call) => value_called_items(call)
			MethodGuessed(
				{
					receiver,
					first,
					others,
					popped,
					way,
					slow,
				},
			) => {
				slow_label = way.slow
				opened =
					[Emit.load(Rax, slow.callee)]
						.concat(RuntimeBuilders.tag_load_items(Rax))
						.concat([
							Emit.cmp_imm(Rcx, Boxing.function_tag),
							Emit.jcc(Ne, slow_label),
							Emit.shl(Rax, 16),
							Emit.shr(Rax, 16),
							Emit.mov(Rbx, Rax),
							Emit.load(Rax, Emit.mem(Rbx, 0)),
							Emit.plus(Rax, Rbx),
						])
				entry_test = |guess| [Emit.address_of(Rcx, guess.entry), Emit.cmp(Rax, Rcx)]
				tests =
					others
						.map(|guess| entry_test(guess).append(Emit.jcc(E, guess.direct)))
						.join()
						.concat(entry_test(first))
						.append(Emit.jcc(Ne, slow_label))
				directs =
					[first]
						.concat(others)
						.map(
							|guess|
								[
									[Emit.mark(guess.direct)],
									pushed_items(slow.arguments),
									[
										Emit.load(Rax, receiver),
										Emit.save(Rax),
										CallTo(guess.code),
									],
									popped_items(popped),
									[Emit.store(receiver, Rax), Emit.jmp(way.done)],
								].join(),
						)
						.join()
				opened
					.concat(tests)
					.concat(directs)
					.append(Emit.slow_mark(way))
					.concat(value_called_items(slow))
					.append(Emit.mark(way.done))
			}
			CellStepped({ cell, delta, top, pushed }) => {
				old = [
					Emit.load(Rax, cell),
					Emit.load(Rax, Emit.mem(Rax, 0)),
					Emit.call(Runtime.check_number),
				]
				stepped = [
					Emit.to_xmm(Xmm0, Rax),
					Emit.imm(Rax, delta),
					Emit.to_xmm(Xmm1, Rax),
					Instruction(
						Sse({
							operation: Addsd,
							to: Xmm0,
							from: Xmm1,
						}),
					),
					Emit.load(Rcx, cell),
					Instruction(MovsdStore({ to: Emit.mem(Rcx, 0), from: Xmm0 })),
				]
				match pushed {
					Old => old.append(Emit.store(top, Rax)).concat(stepped)
					New => old.concat(stepped).append(
						Instruction(MovsdStore({ to: top, from: Xmm0 })),
					)
				}
			}
			ItemAppended({ array, appended }) => [
				Emit.load(Rdi, array),
				Emit.shl(Rdi, 16),
				Emit.shr(Rdi, 16),
				Emit.load(Rsi, appended),
				Emit.call("runtime_push_item"),
			]
			SpreadAppended({ array, spread }) => [
				Emit.load(Rdi, spread),
				Emit.call(Runtime.items_of),
				Emit.mov(Rsi, Rax),
				Emit.load(Rdi, array),
				Emit.shl(Rdi, 16),
				Emit.shr(Rdi, 16),
				Emit.call(Runtime.concat_item),
			]
			FieldsSpread({ object, spread }) => [
				Emit.load(Rdi, object),
				Emit.load(Rsi, spread),
				Emit.call(Runtime.spread_fields),
			]
			RestTaken({ keys, object }) => {
				listed = keys.map_with_index(
					|key, at| [
						Emit.address_of(Rcx, key),
						Emit.imm(R8, Boxing.tag_bits(Boxing.string_tag)),
						Emit.plus(Rcx, R8),
						Emit.store(Emit.mem(Rdx, (8 * at).to_i64_wrap()), Rcx),
					],
				)
				[
					[Emit.imm(Rdi, keys.len().to_i64_wrap()), Emit.call(Runtime.new_array)],
					listed.join(),
					[
						Emit.mov(Rsi, Rax),
						Emit.load(Rdi, object),
						Emit.call(Runtime.properties_left),
						Emit.store(object, Rax),
					],
				].join()
			}
			SpreadCalled({ callee, spread, receiver, result }) => [
				Emit.load(Rdi, callee),
				Emit.load(Rsi, spread),
				receiver_item(receiver),
				Emit.call(Runtime.call_spread),
				Emit.store(result, Rax),
			]
			SpreadLogged(spread) => [Emit.load(Rdi, spread), Emit.call(Runtime.log_spread)]
			ExtremeSpread({ spread, extreme, result }) => [
				Emit.load(Rdi, spread),
				Emit.imm(Rsi, extreme),
				Emit.call(Runtime.extreme_of),
				Emit.store(result, Rax),
			]
			TryEntered({ landing, after, thrown, handler }) => {
				placed = match thrown {
					Caught(exception) => [Emit.store(exception, Rax)]
					Finished({ line, column, exception }) => [
						Emit.zero(Rcx),
						Emit.store(line, Rcx),
						Emit.store(column, Rcx),
						Emit.store(exception, Rax),
					]
				}
				[
					[
						Emit.address_of(Rax, landing),
						Emit.save(Rax),
						Emit.save(Rbp),
						Emit.load(Rcx, Runtime.handler_place),
						Emit.save(Rcx),
						Emit.store(Runtime.handler_place, Rsp),
						Emit.jmp(after),
						Emit.mark(landing),
					],
					placed,
					[Emit.jmp(handler), Emit.mark(after)],
				].join()
			}
		}

	## The call through a value `value_call` decided.
	value_called_items : CallLowering.ValueCall -> List(Assembly.Statement)
	value_called_items = |
		{
			callee,
			arguments,
			count,
			receiver,
			popped,
			result,
		},
	| {
		[
			[
				Emit.load(Rax, callee),
				Emit.call(Runtime.check_function),
				Emit.shl(Rax, 16),
				Emit.shr(Rax, 16),
				Emit.mov(Rbx, Rax),
			],
			pushed_items(arguments),
			[
				Emit.load(Rax, Emit.mem(Rbx, 0)),
				Emit.plus(Rax, Rbx),
				Emit.imm(Rcx, count),
				receiver_item(receiver),
				Instruction(CallReg(Rax)),
			],
			popped_items(popped),
			[Emit.store(result, Rax)],
		].join()
	}

	## The arguments at `places` pushed, in order.
	pushed_items : List(X86.Mem) -> List(Assembly.Statement)
	pushed_items = |places| places.join_map(|place| [Emit.load(Rax, place), Emit.save(Rax)])

	## The pushed arguments' bytes taken off the machine's stack, if any.
	popped_items : Try(I64, [NonePushed]) -> List(Assembly.Statement)
	popped_items = |popped|
		match popped {
			Ok(bytes) => [Emit.plus_imm(Rsp, bytes)]
			Err(NonePushed) => []
		}

	## A call's receiver in `rdx`: the one at the place given, or `undefined`.
	receiver_item : Try(X86.Mem, [NoReceiver]) -> Assembly.Statement
	receiver_item = |receiver|
		match receiver {
			Ok(place) => Emit.load(Rdx, place)
			Err(NoReceiver) => Emit.imm(Rdx, Boxing.undefined_bits)
		}
}
