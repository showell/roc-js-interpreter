## This module takes out the copies the lowering makes of a variable onto
## the bytecode's stack. A variable's read is a load from its slot and a
## store to the stack's next place, and its user loads it back from there:
## `mov rax, [slot]`, `mov [top], rax`, then later `mov rdi, [top]`. Two
## passes over each of the program's functions, after it is lowered:
##
## - `with_copies` knows, at each statement, which places of the frame hold
##   the same bytes as which (a store of a register just loaded from another
##   place makes the two equal), and makes a load from a copy a load from the
##   place it copies. What is known meets at a label every jump to it shows,
##   by a pass over the function repeated until what each label knows
##   settles; a label something else names (a call, a `lea`, a distance, a
##   jump from another function) knows nothing.
## - `without_dead_stores` then takes out a store to the frame that every
##   way on from it writes again before anything reads it.
##
## Both read only the places below `rbp` (the slots and the bytecode's
## stack), at a displacement with no index. They rest on what the lowering
## does with them: nothing takes such a place's address, so only an
## instruction at `rbp` reads or writes it, and a call leaves the caller's
## frame as it was (the callee's frame is below it). Each forgets, or holds
## a store live, at what it can't see through: a write of `rbp`, a copy of
## `rbp` or `rsp`, a `lea` of a place at `rbp`, a byte stored at `rbp` or
## `rsp`, a store at `rsp`, `rep movsb`. A call holds every store live in a
## function with a `try` (a `lea` of a label of its own), since a throw lands at its handler, which may read
## them; a return or the function's end holds every store live too. A
## function with a raw jump (one with no label) is left as it is.
import Assembly
import X86

StackCopies :: [].{

	## Each of the program's functions with its stack copies taken out, in
	## order; `rest` is every other statement of the program, so the labels
	## named from outside a function are known.
	without_stack_copies : List(List(Assembly.Statement)), List(Assembly.Statement) -> List(Assembly.Statement)
	without_stack_copies = |functions, rest| {
		var $everything = rest
		for function in functions {
			$everything = $everything.concat(function)
		}
		program_namings = namings_of($everything)
		var $out = []
		for function in functions {
			$out = $out.concat(tidied(function, program_namings))
		}
		$out
	}
}

## One function's statements with its loads from copies made loads from
## what they copy, and its dead stores taken out.
tidied : List(Assembly.Statement), Namings -> List(Assembly.Statement)
tidied = |function, program_namings| {
	if function.any(is_raw_jump) {
		return function
	}
	own = namings_of(function)
	open = program_namings.others.union(
		Set.from_list(
			program_namings.jumps
				.to_list()
				.keep_if(|(label, count)| own.jumps.get(label) != Ok(count))
				.map(|(label, _)| label),
		),
	)
	calls = if function.any(|statement| names_own_label(statement, function)) {
		CallsMayRead
	} else {
		CallsReadNothing
	}
	without_dead_stores(with_copies(function, { open, jumps: own.jumps }), calls)
}

## Which labels jumps name, and how often, and the labels anything else
## names (a call, a `lea`, a distance).
Namings : { jumps : Dict(Str, U64), others : Set(Str) }

namings_of : List(Assembly.Statement) -> Namings
namings_of = |statements| {
	var $jumps = Dict.empty()
	var $others = Set.empty()
	for statement in statements {
		match statement {
			JmpTo(label) | JccTo({ condition: _, label }) => {
				$jumps = $jumps.insert(label, ($jumps.get(label) ?? 0) + 1)
			}
			CallTo(label) | Distance(label) | LeaTo({ to: _, label }) => {
				$others = $others.insert(label)
			}
			_ => {}
		}
	}
	{ jumps: $jumps, others: $others }
}

is_raw_jump : Assembly.Statement -> Bool
is_raw_jump = |statement|
	match statement {
		Instruction(Jmp(_)) | Instruction(Jcc(_)) => True
		_ => False
	}

## Whether a statement is a `lea` of a label the function marks: a `try`'s
## handler, which a throw from a call may enter.
names_own_label : Assembly.Statement, List(Assembly.Statement) -> Bool
names_own_label = |statement, function|
	match statement {
		LeaTo({ to: _, label }) => function.any(|other| is_mark_of(other, label))
		_ => False
	}

is_mark_of : Assembly.Statement, Str -> Bool
is_mark_of = |statement, label|
	match statement {
		Mark(marked) => marked == label
		_ => False
	}

## Whether a call may read the frame (a throw from it lands at a handler of
## this function's).
Calls : [CallsMayRead, CallsReadNothing]

## The frame's place at `copy` holds the same bytes as the place at
## `source`, which is no place's copy; of a place and its copies, the one
## nearest `rbp` (a slot before a place on the stack) is the source.
Pair : { copy : I32, source : I32 }

## What is known at a statement: nothing reaches it yet, or these pairs.
Known : [Unreached, Pairs(List(Pair))]

## A general register, by number, known to hold the value of the frame's
## place at `offset`.
Holding : { number : U8, offset : I32 }

## The most passes `with_copies` makes before what each label knows must
## have settled; past them the function is left as it was.
most_passes : U64
most_passes = 16

## The function with each load from a copy made a load from its source.
with_copies : List(Assembly.Statement), { open : Set(Str), jumps : Dict(Str, U64) } -> List(Assembly.Statement)
with_copies = |function, labels| {
	var $entries = Dict.empty()
	for _ in 0..<most_passes {
		pass = copies_pass(function, labels, $entries)
		if same_entries(pass.entries, $entries) {
			return pass.statements
		}
		$entries = pass.entries
	}
	function
}

## One pass over the function, each label knowing what `entries` says the
## jumps to it knew on the last pass; the statements as rewritten, and what
## the jumps knew on this one.
copies_pass : List(Assembly.Statement),
{ open : Set(Str), jumps : Dict(Str, U64) },
Dict(Str, Known) -> {
	statements : List(Assembly.Statement),
	entries : Dict(Str, Known),
}
copies_pass = |function, { open, jumps }, entries| {
	var $known = Pairs([])
	var $holdings = []
	var $reached = Dict.empty()
	var $out = List.with_capacity(function.len())
	for statement in function {
		match statement {
			Mark(label) => {
				if open.contains(label) {
					$known = Pairs([])
					$holdings = []
				} else if jumps.contains(label) {
					$known = meet($known, entries.get(label) ?? Unreached)
					$holdings = []
				}
				$out = $out.append(statement)
			}
			JmpTo(label) => {
				$reached = $reached.insert(label, meet($reached.get(label) ?? Unreached, $known))
				$known = Unreached
				$holdings = []
				$out = $out.append(statement)
			}
			JccTo({ condition: _, label }) => {
				$reached = $reached.insert(label, meet($reached.get(label) ?? Unreached, $known))
				$out = $out.append(statement)
			}
			Instruction(instruction) => {
				stepped = step(instruction, { known: $known, holdings: $holdings })
				$known = stepped.known
				$holdings = stepped.holdings
				$out = $out.append(Instruction(stepped.instruction))
			}
			_ => {
				$holdings = []
				$out = $out.append(statement)
			}
		}
	}
	{ statements: $out, entries: $reached }
}

## An instruction as rewritten, and what is known after it.
step : X86.Instruction,
{ known : Known, holdings : List(Holding) } -> {
	instruction : X86.Instruction,
	known : Known,
	holdings : List(Holding),
}
step = |instruction, { known, holdings }|
	match instruction {
		MovRegMem({ to, from }) => {
			number = X86.register_index(to)
			match frame_offset(from) {
				Ok(offset) if number != rbp_number => {
					source = source_of(known, offset)
					held = without_register(holdings, number).append({ number, offset })
					{
						instruction: MovRegMem({ to, from: frame_place(source) }),
						known,
						holdings: if source == offset {
							held
						} else {
							held.append({ number, offset: source })
						},
					}
				}
				_ => forgotten_register(instruction, { known, holdings }, number)
			}
		}
		MovMemReg({ to, from }) => {
			number = X86.register_index(from)
			match frame_offset(to) {
				Ok(offset) => {
					candidates = holdings.keep_if(|holding| holding.number == number and holding.offset != offset)
					{
						instruction,
						known: stored(known, offset, candidates.map(|holding| holding.offset)),
						holdings: without_place(holdings, offset).append({ number, offset }),
					}
				}
				Err(Elsewhere) => written_elsewhere(instruction, { known, holdings }, to)
			}
		}
		MovsdLoad({ to, from }) =>
			match frame_offset(from) {
				Ok(offset) => {
					instruction: MovsdLoad({ to, from: frame_place(source_of(known, offset)) }),
					known,
					holdings,
				}
				Err(Elsewhere) => { instruction, known, holdings }
			}
		MovsdStore({ to, from: _ }) =>
			match frame_offset(to) {
				Ok(offset) => {
					instruction,
					known: stored(known, offset, []),
					holdings: without_place(holdings, offset),
				}
				Err(Elsewhere) => written_elsewhere(instruction, { known, holdings }, to)
			}
		MovsdRegReg(_) | Sse(_) | Ucomisd(_) | Cvtsi2sd(_) | MovqToXmm(_) => { instruction, known, holdings }
		Test(_) | Push(_) | Call(_) | CallReg(_) => { instruction, known, holdings: [] }
		Ret => { instruction, known: Unreached, holdings: [] }
		_ =>
			if is_frame_unknown(instruction) {
				{ instruction, known: Pairs([]), holdings: [] }
			} else {
				{ instruction, known, holdings: [] }
			}
	}

rbp_number : U8
rbp_number = X86.register_index(Rbp)

rsp_number : U8
rsp_number = X86.register_index(Rsp)

## What is known after an instruction that writes the register numbered
## `number` and no place of the frame.
forgotten_register : X86.Instruction,
{ known : Known, holdings : List(Holding) },
U8 -> {
	instruction : X86.Instruction,
	known : Known,
	holdings : List(Holding),
}
forgotten_register = |instruction, { known, holdings }, number|
	if number == rbp_number {
		{ instruction, known: Pairs([]), holdings: [] }
	} else {
		{ instruction, known, holdings: without_register(holdings, number) }
	}

## What is known after a store to a place that isn't one of the frame's
## below `rbp`: one at `rsp`, or at `rbp` with an index, may be one, so
## everything is forgotten; one elsewhere is not.
written_elsewhere : X86.Instruction,
{ known : Known, holdings : List(Holding) },
X86.Mem -> {
	instruction : X86.Instruction,
	known : Known,
	holdings : List(Holding),
}
written_elsewhere = |instruction, { known, holdings }, place|
	if may_be_frame(place) {
		{ instruction, known: Pairs([]), holdings: [] }
	} else {
		{ instruction, known, holdings }
	}

## Whether a place that is no frame place `frame_offset` reads may still
## be one: at `rsp`, or at `rbp` with an index or at or above it.
may_be_frame : X86.Mem -> Bool
may_be_frame = |place|
	match place {
		Based({ base, index: _, displacement: _ }) =>
			X86.register_index(base) == rsp_number or X86.register_index(base) == rbp_number
		_ => False
	}

## Whether an instruction may change the frame, or what `rbp` points at, in
## a way the passes don't follow.
is_frame_unknown : X86.Instruction -> Bool
is_frame_unknown = |instruction|
	match instruction {
		RepMovsb => True
		MovByteStore({ to, from: _ }) => may_be_frame(to) or frame_offset(to).is_ok()
		Lea({ to, from }) => X86.register_index(to) == rbp_number or may_be_frame(from) or frame_offset(from).is_ok()
		MovRegReg({ to, from }) =>
			X86.register_index(to) == rbp_number or X86.register_index(from) == rbp_number or X86.register_index(from) == rsp_number
		Pop(register) | Neg(register) => X86.register_index(register) == rbp_number
		Alu({ operation: _, to, from: _ }) | AluImm({ operation: _, to, value: _ }) => X86.register_index(to) == rbp_number
		Shift({ operation: _, reg, count: _ }) => X86.register_index(reg) == rbp_number
		_ => False
	}

## The place `offset` copies, or `offset` when it copies none.
source_of : Known, I32 -> I32
source_of = |known, offset|
	match known {
		Pairs(pairs) =>
			match pairs.find_first(|pair| pair.copy == offset) {
				Ok(pair) => pair.source
				Err(_) => offset
			}
		Unreached => offset
	}

## What is known after the place at `offset` is written with a value that
## the places `equals` hold too.
stored : Known, I32, List(I32) -> Known
stored = |known, offset, equals|
	match known {
		Unreached => Unreached
		Pairs(pairs) => {
			kept = pairs.drop_if(|pair| pair.copy == offset or pair.source == offset)
			match equals.first() {
				Ok(other) => Pairs(joined(kept, offset, source_of(Pairs(kept), other)))
				Err(_) => Pairs(kept)
			}
		}
	}

## The pairs with the place at `offset`, which copies nothing and is no
## source, made equal to `source`, the source of its own copies.
joined : List(Pair), I32, I32 -> List(Pair)
joined = |pairs, offset, source|
	if offset > source {
		pairs
			.map(
				|pair| if pair.source == source {
					{ copy: pair.copy, source: offset }
				} else {
					pair
				},
			)
			.append({ copy: source, source: offset })
	} else {
		pairs.append({ copy: offset, source })
	}

## What is known where two ways meet: what both know.
meet : Known, Known -> Known
meet = |first, second|
	match (first, second) {
		(Unreached, _) => second
		(_, Unreached) => first
		(Pairs(ones), Pairs(others)) => Pairs(ones.keep_if(|pair| others.contains(pair)))
	}

## Whether two passes' entries know the same at every label.
same_entries : Dict(Str, Known), Dict(Str, Known) -> Bool
same_entries = |first, second|
	first.len() == second.len()
		and first.to_list().all(
			|(label, known)|
				match second.get(label) {
					Ok(other) => same_known(known, other)
					Err(_) => False
				},
		)

same_known : Known, Known -> Bool
same_known = |first, second|
	match (first, second) {
		(Unreached, Unreached) => True
		(Pairs(ones), Pairs(others)) => ones.len() == others.len() and ones.all(|pair| others.contains(pair))
		_ => False
	}

without_register : List(Holding), U8 -> List(Holding)
without_register = |holdings, number| holdings.drop_if(|holding| holding.number == number)

without_place : List(Holding), I32 -> List(Holding)
without_place = |holdings, offset| holdings.drop_if(|holding| holding.offset == offset)

## A place's offset from `rbp`, when it is one of the frame's below `rbp`
## with no index.
frame_offset : X86.Mem -> Try(I32, [Elsewhere])
frame_offset = |place|
	match place {
		Based({ base, index: NoIndex, displacement }) =>
			if X86.register_index(base) == rbp_number and displacement < 0 {
				Ok(displacement)
			} else {
				Err(Elsewhere)
			}
		_ => Err(Elsewhere)
	}

frame_place : I32 -> X86.Mem
frame_place = |displacement| Based({ base: Rbp, index: NoIndex, displacement })

## The most statements `without_dead_stores` walks from one store before it
## takes the store as live.
most_steps : U64
most_steps = 400

## The function without the stores to the frame that every way on from
## them writes again before anything reads them.
without_dead_stores : List(Assembly.Statement), Calls -> List(Assembly.Statement)
without_dead_stores = |function, calls| {
	var $marks = Dict.empty()
	for at in 0..<function.len() {
		match function.get(at) {
			Ok(Mark(label)) => {
				$marks = $marks.insert(label, at)
			}
			_ => {}
		}
	}
	var $out = List.with_capacity(function.len())
	for at in 0..<function.len() {
		statement = function.get(at) ?? crash "StackCopies.without_dead_stores: a statement"
		fate = match statement {
			Instruction(MovMemReg({ to, from: _ })) | Instruction(MovsdStore({ to, from: _ })) =>
				match frame_offset(to) {
					Ok(offset) => store_fate({ function, marks: $marks, calls }, at, offset)
					Err(Elsewhere) => Live
				}
			_ => Live
		}
		if fate == Live {
			$out = $out.append(statement)
		}
	}
	$out
}

## Whether every way on from the store at `at` writes the place at `offset`
## again before anything may read it.
store_fate : { function : List(Assembly.Statement), marks : Dict(Str, U64), calls : Calls }, U64, I32 -> [Dead, Live]
store_fate = |walked, at, offset| {
	var $ways = [at + 1]
	var $seen = Set.empty()
	var $steps = 0
	while $steps < most_steps {
		match $ways.last() {
			Err(_) => return Dead
			Ok(start) => {
				$ways = $ways.drop_last(1)
				if !$seen.contains(start) {
					$seen = $seen.insert(start)
					match way_from(walked, start, offset) {
						Read => return Live
						Ends({ steps, next }) => {
							$steps = $steps + steps
							$ways = $ways.concat(next)
						}
					}
				}
			}
		}
	}
	Live
}

## One way from `start` straight on, to a write of the place at `offset`
## (no more ways), a jump (its target), or a read or what may be one:
## `Ends` with the statements walked and the places to go on from, the
## targets of the conditional jumps on the way among them.
way_from : { function : List(Assembly.Statement), marks : Dict(Str, U64), calls : Calls }, U64, I32 -> [Read, Ends({ steps : U64, next : List(U64) })]
way_from = |{ function, marks, calls }, start, offset| {
	var $next = []
	var $at = start
	while $at - start < most_steps {
		match function.get($at) {
			Err(_) => return Read
			Ok(statement) =>
				match statement {
					Mark(_) | LeaTo(_) => {}
					JmpTo(label) =>
						match marks.get(label) {
							Ok(target) => return Ends({ steps: $at - start + 1, next: $next.append(target) })
							Err(_) => return Read
						}
					JccTo({ condition: _, label }) =>
						match marks.get(label) {
							Ok(target) => {
								$next = $next.append(target)
							}
							Err(_) => return Read
						}
					CallTo(_) =>
						if calls == CallsMayRead {
							return Read
						}
					Instruction(instruction) =>
						match instruction_effect(instruction, offset, calls) {
							Writes => return Ends({ steps: $at - start + 1, next: $next })
							MayRead => return Read
							Passes => {}
						}
					_ => return Read
				}
		}
		$at = $at + 1
	}
	Read
}

## What an instruction does with the frame's place at `offset`.
instruction_effect : X86.Instruction, I32, Calls -> [Writes, MayRead, Passes]
instruction_effect = |instruction, offset, calls|
	match instruction {
		MovMemReg({ to, from: _ }) | MovsdStore({ to, from: _ }) =>
			match frame_offset(to) {
				Ok(written) if written == offset => Writes
				Ok(_) => Passes
				Err(Elsewhere) => if may_be_frame(to) {
					MayRead
				} else {
					Passes
				}
			}
		MovRegMem({ to: _, from }) | MovsdLoad({ to: _, from }) | MovzxByteLoad({ to: _, from }) =>
			match frame_offset(from) {
				Ok(read) if read > offset - 8 and read < offset + 8 => MayRead
				Ok(_) => Passes
				Err(Elsewhere) => if may_be_frame(from) {
					MayRead
				} else {
					Passes
				}
			}
		Call(_) | CallReg(_) => if calls == CallsMayRead {
			MayRead
		} else {
			Passes
		}
		Ret | Syscall | Jmp(_) | Jcc(_) => MayRead
		_ => if is_frame_unknown(instruction) {
			MayRead
		} else {
			Passes
		}
	}

## Whether the passes make of `statements` the code of `expected`, as one
## function, beside a routine `elsewhere` and a literal's `text`; the code
## must assemble.
tidies_to : List(Assembly.Statement), List(Assembly.Statement) -> Bool
tidies_to = |statements, expected| {
	outside = [Mark("elsewhere"), Instruction(Ret), Mark("text"), Data([0])]
	tidied_code = Assembly.assemble(StackCopies.without_stack_copies([statements], outside).concat(outside))
	tidied_code.is_ok() and tidied_code == Assembly.assemble(expected.concat(outside))
}

load : X86.Register, I32 -> Assembly.Statement
load = |to, displacement| Instruction(MovRegMem({ to, from: frame_place(displacement) }))

store : I32, X86.Register -> Assembly.Statement
store = |displacement, from| Instruction(MovMemReg({ to: frame_place(displacement), from }))

# A variable's copy on the stack is read from the variable, and the copy's
# store, written again before any read, goes.
expect
	tidies_to(
		[load(Rax, -8), store(-24, Rax), load(Rdi, -24), store(-24, Rdi), Instruction(Ret)],
		[load(Rax, -8), load(Rdi, -8), store(-24, Rdi), Instruction(Ret)],
	)

# The variable written after its copy was made: the copy is read as it was.
expect {
	made = [load(Rax, -8), store(-24, Rax), Instruction(MovRegImm({ to: Rcx, value: 1 })), store(-8, Rcx), load(Rdi, -24), Instruction(Ret)]
	tidies_to(made, made)
}

# What every jump to a label knows is known there.
expect
	tidies_to(
		[
			load(Rax, -8),
			store(-24, Rax),
			JccTo({ condition: E, label: "there" }),
			Instruction(MovRegImm({ to: Rcx, value: 1 })),
			Mark("there"),
			load(Rdi, -24),
			store(-24, Rdi),
			Instruction(Ret),
		],
		[
			load(Rax, -8),
			JccTo({ condition: E, label: "there" }),
			Instruction(MovRegImm({ to: Rcx, value: 1 })),
			Mark("there"),
			load(Rdi, -8),
			store(-24, Rdi),
			Instruction(Ret),
		],
	)

# A way to a label that writes the variable: the label knows nothing, and
# the copy's store stays.
expect {
	made = [
		load(Rax, -8),
		store(-24, Rax),
		JccTo({ condition: E, label: "there" }),
		store(-8, Rcx),
		Mark("there"),
		load(Rdi, -24),
		Instruction(Ret),
	]
	tidies_to(made, made)
}

# A loop's back edge that writes the variable: its head knows nothing.
expect {
	made = [
		load(Rax, -8),
		store(-24, Rax),
		Mark("head"),
		load(Rsi, -8),
		load(Rdi, -24),
		store(-8, Rcx),
		load(Rax, -16),
		store(-24, Rax),
		JmpTo("head"),
	]
	tidies_to(made, made)
}

# A label a call names knows nothing.
expect {
	made = [
		load(Rax, -8),
		store(-24, Rax),
		Mark("entry"),
		load(Rdi, -24),
		Instruction(Ret),
		CallTo("entry"),
	]
	tidies_to(made, made)
}

# In a function with a `try`, a call may read every place: the store stays.
expect {
	made = [
		LeaTo({ to: Rax, label: "handler" }),
		store(-24, Rax),
		CallTo("elsewhere"),
		store(-24, Rcx),
		Mark("handler"),
		Instruction(Ret),
	]
	tidies_to(made, made)
}

# Without one, a call reads no place of the frame: the store goes.
expect
	tidies_to(
		[store(-24, Rax), CallTo("elsewhere"), store(-24, Rcx), Instruction(Ret)],
		[CallTo("elsewhere"), store(-24, Rcx), Instruction(Ret)],
	)

# A `lea` of a label elsewhere (a literal's text) is no handler: the store
# goes.
expect
	tidies_to(
		[store(-24, Rax), LeaTo({ to: Rsi, label: "text" }), CallTo("elsewhere"), store(-24, Rcx), Instruction(Ret)],
		[LeaTo({ to: Rsi, label: "text" }), CallTo("elsewhere"), store(-24, Rcx), Instruction(Ret)],
	)

# A store read by a `lea`'s address, or one at `rsp`, stays.
expect {
	made = [store(-24, Rax), Instruction(Lea({ to: Rdi, from: frame_place(-24) })), store(-24, Rcx), Instruction(Ret)]
	tidies_to(made, made)
}
