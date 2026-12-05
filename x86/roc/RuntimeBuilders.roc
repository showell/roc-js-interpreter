## This module holds the small statement builders the runtime's routines
## share: a frame's places, a stop at a text, a value's tag tested, boxed
## and unboxed, an array's item addressed, a double's bits, a whole number
## checked, an error passed by. None marks a label of its own or names a
## routine of `Runtime`'s, so it imports no Runtime.
##
## It stands apart from Runtime because Runtime is being split into
## modules of their own (the texts, the timers, the collections, inspect,
## the array methods), each of which imports Runtime for the routines'
## names and uses these builders too: a module they all import, and that
## imports none of them, is the one place the builders can live without
## a cycle.
import Assembly
import Boxing
import Emit
import X86

RuntimeBuilders :: [].{

	## The place `offset` bytes below `rbp`, `[rbp - offset]`, where a
	## routine's frame keeps what it holds.
	local : I64 -> X86.Mem
	local = |offset| Emit.mem(Rbp, 0 - offset)

	## The statements that stop the program with the text at `label`.
	stopping_items : Str -> List(Assembly.Statement)
	stopping_items = |label| [Emit.address_of(Rsi, label), Emit.jmp(RuntimeBuilders.stop)]

	## The routine every stop ends in (`Runtime`'s `stop_items`): it writes
	## what was buffered and the text at `rsi`, walks the heap when the mode
	## asks, and exits 1. It reads no frame's places: the walk reads the
	## heap's pages, not the stack, and nothing it calls comes back to the
	## code that jumped to it.
	stop : Str
	stop = "runtime_stop"

	## The routine kava's traps end in (TypedLowering's "THE TRAP ENDS THE
	## PROGRAM"): what was buffered is written, then the message at `rsi` and
	## a newline to stderr, and the exit is 1. It allocates nothing.
	kava_trap : Str
	kava_trap = "runtime_kava_trap"

	## The exit when the heap can't be mapped (`Runtime`'s `start_items`):
	## its text to stderr, and the exit is 1.
	no_heap : Str
	no_heap = "runtime_no_heap"

	## The exit when a write fails (`Runtime`'s `output_items`): the exit is
	## 1, with nothing written.
	write_failed : Str
	write_failed = "runtime_write_failed"

	## **THE STOPS, DECLARED.** The routines that end the program and read
	## none of a frame's places: no `ret`, nothing that comes back to the
	## code that jumped there, no load or store at `rbp`, and no call but
	## the few that read only the heap and write the output (no allocation,
	## so no collection reads a frame's places as roots). A jump to one reads
	## none of the frame, so FrameValues drops the stores before it that
	## nothing else loads. This list is their one declaration;
	## `stops_checked` holds it to the runtime's code, both ways.
	stop_routines : List(Str)
	stop_routines = [
		RuntimeBuilders.stop,
		RuntimeBuilders.kava_trap,
		RuntimeBuilders.no_heap,
		RuntimeBuilders.write_failed,
	]

	## The labels of `statements` that stop the program: each of
	## `stop_routines`, and each label whose code is `stopping_items`' (the
	## text's address in `rsi`, then the jump to a declared stop, with other
	## labels marked between it and that code). None reads a frame's places,
	## so a jump to one reads none (FrameValues).
	stop_labels : List(Assembly.Statement) -> Set(Str)
	stop_labels = |statements| {
		var $stops = Set.from_list(RuntimeBuilders.stop_routines)
		var $marks = []
		var $leaned = False
		for statement in statements {
			match statement {
				Mark(label) => {
					$marks = if $leaned {
						[label]
					} else {
						$marks.append(label)
					}
					$leaned = False
				}
				LeaTo({ to: Rsi, label: _ }) if !$leaned and !$marks.is_empty() => {
					$leaned = True
				}
				JmpTo(label) if $leaned and RuntimeBuilders.stop_routines.contains(label) => {
					for mark in $marks {
						$stops = $stops.insert(mark)
					}
					$marks = []
					$leaned = False
				}
				_ => {
					$marks = []
					$leaned = False
				}
			}
		}
		$stops
	}

	## The declaration held to the code, both ways: each of `stop_routines`
	## marked in `statements` ends the program as its header says
	## (`NotAStop` names one that doesn't), and each routine of `statements`
	## that ends the program so is among `stop_labels` (`Undeclared` names
	## one that isn't). A routine begins at a label after a `jmp`, a `ret` or
	## an exit. One ends the program when its code, straight on from its
	## label, reaches `exit(1)` (`rdi` 1, `rax` 231, `syscall`) or a jump to a
	## declared stop, with no `ret`, no other `syscall`, no place at `rbp`
	## named, no call but `calls`, no data, and every conditional jump landing
	## further on in that code.
	stops_checked : List(Assembly.Statement),
	{ calls : List(Str) } -> Try(
		{},
		[NotAStop(Str), Undeclared(Str)],
	)
	stops_checked = |statements, { calls }| {
		stops = RuntimeBuilders.stop_labels(statements)
		for routine in RuntimeBuilders.stop_routines {
			marked = |statement|
				match statement {
					Mark(label) => label == routine
					_ => False
				}
			match statements.find_first_index(marked) {
				Ok(at) if ends_program(statements, { at, calls }) => {}
				_ => return Err(NotAStop(routine))
			}
		}
		var $after_end = False
		for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
			match statement {
				Mark(label) => {
					unlisted = $after_end and !stops.contains(label)
					if unlisted and ends_program(statements, { at, calls }) {
						return Err(Undeclared(label))
					}
				}
				JmpTo(_) | Instruction(Ret) | Instruction(Syscall) => {
					$after_end = True
				}
				_ => {
					$after_end = False
				}
			}
		}
		Ok({})
	}

	## The label of an error's key, the one-byte string every error object
	## holds as its first key, which `not_an_error_items` looks for.
	error_mark : Str
	error_mark = "runtime_text_error_mark"

	## The label of an instance's key, the one-byte string every instance of
	## a class holds as its first key (`NewInstance`'s, in Lowering), so console.log,
	## the listings and the spreads stop at one rather than show the keys
	## that name its classes.
	instance_mark : Str
	instance_mark = "runtime_text_instance_mark"

	## The label of the one-byte strings, made once in the read-only segment
	## (RuntimeTexts lays them down): the string of each byte from 0 to 255,
	## in order, each its length (1) in 8 bytes, its byte padded to 8 and its
	## hash's word (`Runtime.string_data`), so the string of byte `b` is at
	## the label plus `24 * b`. A one-byte string made as the
	## program runs (an index or `charAt` of a string, a walk of its
	## characters, a split piece, a slice) is one of them, so it takes no
	## block; the collector never marks one, as it never marks a literal,
	## since `Heap.block_start` finds no block outside the heap.
	one_byte_texts : Str
	one_byte_texts = "runtime_text_one_byte"

	## The statements that put the address of the one-byte string of the
	## byte in `rax` (0 to 255) in `rax`. They change `rcx` too.
	one_byte_text_items : List(Assembly.Statement)
	one_byte_text_items = [
		Emit.lea(
			Rax,
			Based({
				base: Rax,
				index: Scaled({ reg: Rax, scale: Times2 }),
				displacement: 0,
			}),
		),
		Emit.shl(Rax, 3),
		Emit.address_of(Rcx, RuntimeBuilders.one_byte_texts),
		Emit.plus(Rax, Rcx),
	]

	## The statements that jump to `label` when the object at `rdi`
	## (unboxed) is an instance of a class. They change `rcx` and `rdx`.
	instance_jump_items : Str -> List(Assembly.Statement)
	instance_jump_items = |label| [
		Emit.load(Rcx, Emit.mem(Rdi, 0)),
		Emit.test(Rcx, Rcx),
		Emit.jcc(E, "${label}_past"),
		Emit.load(Rcx, Emit.mem(Rdi, 16)),
		Emit.load(Rcx, Emit.mem(Rcx, 0)),
		Emit.address_of(Rdx, RuntimeBuilders.instance_mark),
		Emit.cmp(Rcx, Rdx),
		Emit.jcc(E, label),
		Emit.mark("${label}_past"),
	]

	## The statements that stop the program when the object at `rsi`
	## (unboxed) is an error or a class's instance; `label` names their way
	## past. They change `rcx` and `rdx`.
	not_an_error_items : Str -> List(Assembly.Statement)
	not_an_error_items = |label| [
		Emit.load(Rcx, Emit.mem(Rsi, 0)),
		Emit.test(Rcx, Rcx),
		Emit.jcc(E, label),
		Emit.load(Rcx, Emit.mem(Rsi, 16)),
		Emit.load(Rcx, Emit.mem(Rcx, 0)),
		Emit.address_of(Rdx, RuntimeBuilders.error_mark),
		Emit.cmp(Rcx, Rdx),
		Emit.jcc(E, "runtime_spread_error"),
		Emit.address_of(Rdx, RuntimeBuilders.instance_mark),
		Emit.cmp(Rcx, Rdx),
		Emit.jcc(E, "runtime_instance_listed"),
		Emit.mark(label),
	]

	## The statements that put the tag of the value in `from` in `rcx`.
	tag_load_items : X86.Register -> List(Assembly.Statement)
	tag_load_items = |from| [Emit.mov(Rcx, from), Emit.shr(Rcx, Boxing.tag_shift)]

	## The statements that jump to `label` unless the value in `reg` is a
	## string, with `rcx` its tag after.
	unless_string_items : { reg : X86.Register, label : Str } -> List(Assembly.Statement)
	unless_string_items = |{ reg, label }|
		RuntimeBuilders.tag_load_items(reg).concat([
			Emit.cmp_imm(Rcx, Boxing.string_tag),
			Emit.jcc(Ne, label),
		])

	## The statements that jump to `label` unless the value in `reg` is a
	## number.
	unless_number_items : { reg : X86.Register, label : Str } -> List(Assembly.Statement)
	unless_number_items = |{ reg, label }|
		RuntimeBuilders.tag_load_items(reg).concat([
			Emit.cmp_imm(Rcx, Boxing.first_tag),
			Emit.jcc(Ae, label),
		])

	## The pointer a boxed value holds, its tag cleared, in the same register:
	## the top 16 bits shifted out and back as zeros.
	unboxed_items : X86.Register -> List(Assembly.Statement)
	unboxed_items = |reg| [Emit.shl(reg, 16), Emit.shr(reg, 16)]

	## The statements that put the boxed value of the pointer in `rax`, with
	## `tag`, in `rax`. They change `rcx`.
	boxed_items : I64 -> List(Assembly.Statement)
	boxed_items = |tag| [Emit.imm(Rcx, Boxing.tag_bits(tag)), Emit.plus(Rax, Rcx)]

	## The string at the address in `rax` boxed, in `rax`. It changes `rcx`.
	boxed_string_items : List(Assembly.Statement)
	boxed_string_items = [Emit.imm(Rcx, Boxing.tag_bits(Boxing.string_tag)), Emit.plus(Rax, Rcx)]

	## The address of item `index` of the items whose address is in `r8`.
	listed_item : X86.Register -> X86.Mem
	listed_item = |index| Based({
		base: R8,
		index: Scaled({ reg: index, scale: Times8 }),
		displacement: 0,
	})

	## The byte `r8` of the string at `base` loaded into `reg`.
	text_byte_item : { reg : X86.Register, base : X86.Register } -> Assembly.Statement
	text_byte_item = |{ reg, base }| Emit.byte_load(
		reg,
		Emit.mem_index({ base, index: R8, displacement: 8 }),
	)

	## A double's bits, as an immediate takes them.
	double_bits : F64 -> I64
	double_bits = |value| value.to_bits().to_i64_wrap()

	## A double's bits put in an xmm register, through `rax`.
	double_items : { to : X86.Xmm, value : F64 } -> List(Assembly.Statement)
	double_items = |{ to, value }| [
		Emit.imm(Rax, RuntimeBuilders.double_bits(value)),
		Emit.to_xmm(to, Rax),
	]

	## The statements that leave the number in `reg`, as a whole number of at
	## most 2^53 in size, in `to`, or jump to `label`. They change `rcx`.
	whole_number_items : {
		reg : X86.Register,
		to : X86.Register,
		label : Str,
	} -> List(Assembly.Statement)
	whole_number_items = |{ reg, to, label }| {
		[
			Emit.to_xmm(Xmm0, reg),
			Instruction(Cvttsd2si({ to, from: Xmm0 })),
			Instruction(Cvtsi2sd({ to: Xmm1, from: to })),
			Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
			Emit.jcc(P, label),
			Emit.jcc(Ne, label),
			Emit.imm(Rcx, 9007199254740992),
			Emit.cmp(to, Rcx),
			Emit.jcc(G, label),
			Emit.imm(Rcx, -9007199254740992),
			Emit.cmp(to, Rcx),
			Emit.jcc(L, label),
		]
	}

	## The statements that jump to `label` when the value in `rdi`, a
	## property's or an index's receiver, is `undefined` or `null`. They
	## change `rcx`.
	nullish_jump_items : Str -> List(Assembly.Statement)
	nullish_jump_items = |label| [
		Emit.imm(Rcx, Boxing.undefined_bits),
		Emit.cmp(Rdi, Rcx),
		Emit.jcc(E, label),
		Emit.imm(Rcx, Boxing.null_bits),
		Emit.cmp(Rdi, Rcx),
		Emit.jcc(E, label),
	]

	## The statements that make the place in `rsi` 0 when it is `undefined`,
	## as a string method takes a place not given; `label` names their way
	## past. They change `rcx`.
	unset_place_items : Str -> List(Assembly.Statement)
	unset_place_items = |label| [
		Emit.imm(Rcx, Boxing.undefined_bits),
		Emit.cmp(Rsi, Rcx),
		Emit.jcc(Ne, label),
		Emit.zero(Rsi),
		Emit.mark(label),
	]

	## The statements that stop the program unless the value in `rdi` is an
	## array. They change `rcx`.
	array_check_items : List(Assembly.Statement)
	array_check_items =
		RuntimeBuilders.tag_load_items(Rdi).concat([
			Emit.cmp_imm(Rcx, Boxing.array_tag),
			Emit.jcc(Ne, "runtime_not_an_array"),
		])
}

## Whether the code from the label at `at` on ends the program as
## `RuntimeBuilders.stops_checked` says.
ends_program : List(Assembly.Statement), { at : U64, calls : List(Str) } -> Bool
ends_program = |statements, { at, calls }| {
	var $marked = []
	var $landing = []
	var $before = []
	var $place = at + 1
	while $place < statements.len() {
		statement = statements.get($place) ?? crash "RuntimeBuilders.ends_program: a statement"
		$place = $place + 1
		ended = match statement {
			Mark(label) => {
				$marked = $marked.append(label)
				Ok(False)
			}
			JmpTo(label) =>
				if RuntimeBuilders.stop_routines.contains(label) {
					Ok(True)
				} else {
					Err(NotAStop)
				}
			JccTo({ condition: _, label }) => {
				$landing = $landing.append(label)
				Ok(False)
			}
			CallTo(label) =>
				if calls.contains(label) {
					Ok(False)
				} else {
					Err(NotAStop)
				}
			LeaTo(_) => Ok(False)
			Data(_) | Distance(_) => Err(NotAStop)
			Instruction(Syscall) =>
				if $before == [ExitCode, ExitCall] {
					Ok(True)
				} else {
					Err(NotAStop)
				}
			Instruction(instruction) =>
				if names_frame(instruction) {
					Err(NotAStop)
				} else {
					match instruction {
						Ret | Jmp(_) | Jcc(_) | Call(_) | CallReg(_) => Err(NotAStop)
						_ => Ok(False)
					}
				}
		}
		match ended {
			Ok(True) => return $landing.all(|label| $marked.contains(label))
			Ok(False) => {}
			Err(NotAStop) => return False
		}
		exit_part = match statement {
			Instruction(MovRegImm({ to, value: 1 })) if same_register(to, Rdi) => ExitCode
			Instruction(MovRegImm({ to, value: 231 })) if same_register(to, Rax) => ExitCall
			_ => Other
		}
		$before = $before.append(exit_part).take_last(2)
	}
	False
}

## Whether two names are one register.
same_register : X86.Register, X86.Register -> Bool
same_register = |one, other| X86.register_index(one) == X86.register_index(other)

## Whether an instruction names a place at `rbp`.
names_frame : X86.Instruction -> Bool
names_frame = |instruction| {
	at_frame = |mem|
		match mem {
			Based({ base, index: _, displacement: _ }) => same_register(base, Rbp)
			Rip(_) => False
		}
	match instruction {
		MovRegMem({ to: _, from }) | Lea({ to: _, from }) => at_frame(from)
		MovzxByteLoad({ to: _, from }) | MovsdLoad({ to: _, from }) => at_frame(from)
		MovMemReg({ to, from: _ }) | MovByteStore({ to, from: _ }) => at_frame(to)
		MovsdStore({ to, from: _ }) => at_frame(to)
		_ => False
	}
}

## Both labels over a stop's code are stops; one over other code isn't.
expect {
	stops = RuntimeBuilders.stop_labels(
		[Emit.mark("a"), Emit.mark("b")]
			.concat(RuntimeBuilders.stopping_items("text"))
			.concat([Emit.mark("c"), Emit.ret]),
	)
	over_stop = stops.contains("a") and stops.contains("b")
	over_stop and !stops.contains("c") and stops.contains(RuntimeBuilders.stop)
}

## The declared stops, each ending the program, pass; a routine that ends
## it undeclared, a declared one that returns, one that names a place of the
## frame and one that calls a routine not allowed are each refused.
expect {
	exit = [
		Emit.imm(Rdi, 1),
		Emit.imm(Rax, 231),
		Emit.syscall,
	]
	declared = |rest|
		[
			[Emit.mark(RuntimeBuilders.stop), Emit.call("write")],
			rest,
			[Emit.mark(RuntimeBuilders.kava_trap), Emit.jmp(RuntimeBuilders.stop)],
			[Emit.mark(RuntimeBuilders.no_heap), Emit.jmp(RuntimeBuilders.stop)],
			[Emit.mark(RuntimeBuilders.write_failed)],
			exit,
		].join()
	check = |statements| RuntimeBuilders.stops_checked(statements, { calls: ["write"] })
	good = check(declared(exit))
	quit = [[Emit.mark("quit")], exit].join()
	undeclared = check([declared(exit), quit].join())
	returns = check(declared([Emit.ret]))
	frame_load = [[Emit.load(Rax, RuntimeBuilders.local(8))], exit].join()
	framed = check(declared(frame_load))
	concat_call = [[Emit.call("runtime_concat")], exit].join()
	called = check(declared(concat_call))
	good == Ok({})
		and undeclared == Err(Undeclared("quit"))
		and returns == Err(NotAStop(RuntimeBuilders.stop))
		and framed == Err(NotAStop(RuntimeBuilders.stop))
		and called == Err(NotAStop(RuntimeBuilders.stop))
}
