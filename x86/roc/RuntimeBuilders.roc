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
import kava.KavaTypes
import Assembly
import Boxing
import Emit
import X86

RuntimeBuilders :: [].{

	## The place `offset` bytes below `rbp`, `[rbp - offset]`, where a
	## routine's frame keeps what it holds.
	local : I64 -> X86.Mem
	local = |offset| Emit.mem(Rbp, 0 - offset)

	## A walk record: an entry of a list of the walks under way, which a walk
	## that may meet its own value again keeps in its frame (console.log's,
	## `Runtime.inspected_place`, and join's, `Runtime.joins_place`, the
	## list's head naming the innermost, 0 none). A record holds the record
	## before it at its address and the value walked 8 bytes above. A walk's
	## search of the list holds a record's address in `rax`:
	## `walk_record_previous` and `walk_record_walked` are its places, and a
	## frame's record at `[rbp - at]` is pushed by `walk_record_pushed_items`
	## and popped by `walk_record_popped_items`.
	walk_record_previous : X86.Mem
	walk_record_previous = Emit.mem(Rax, 0)

	## The value walked, of the record at `rax`.
	walk_record_walked : X86.Mem
	walk_record_walked = Emit.mem(Rax, 8)

	## The value walked, of the frame's record at `[rbp - at]`.
	walk_record_walked_local : I64 -> X86.Mem
	walk_record_walked_local = |at| RuntimeBuilders.local(at - 8)

	## The frame's record at `[rbp - at]` made the head of the list at
	## `head`, the value it walks `walked`, where `rax` holds the head before
	## it (and holds the record's address after).
	walk_record_pushed_items : {
		head : X86.Mem,
		at : I64,
		walked : X86.Register,
	} -> List(Assembly.Statement)
	walk_record_pushed_items = |{ head, at, walked }| [
		Emit.store(RuntimeBuilders.local(at), Rax),
		Emit.store(RuntimeBuilders.walk_record_walked_local(at), walked),
		Emit.lea(Rax, RuntimeBuilders.local(at)),
		Emit.store(head, Rax),
	]

	## The frame's record at `[rbp - at]` taken off the list at `head`: the
	## record before it the head again, in `rdx` too.
	walk_record_popped_items : { head : X86.Mem, at : I64 } -> List(Assembly.Statement)
	walk_record_popped_items = |{ head, at }| [
		Emit.load(Rdx, RuntimeBuilders.local(at)),
		Emit.store(head, Rdx),
	]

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

	## The heap's stop (`Runtime`'s `stop_items`): a stop's text at `rsi`,
	## then Heap's `runtime_heap_detail` names the block or the page the
	## check found wrong, then the exit is 1.
	heap_stop : Str
	heap_stop = "runtime_heap_stop"

	## The heap's stops for a block whose header is at `r9`, for a page that
	## starts at `r8`, and for a free list's block at `r9`, whose address
	## alone is written: each keeps its subject for the detail, then goes to
	## `heap_stop` (Heap's `subject_stops_items`).
	heap_block_stop : Str
	heap_block_stop = "runtime_heap_block_stop"

	heap_page_stop : Str
	heap_page_stop = "runtime_heap_page_stop"

	heap_address_stop : Str
	heap_address_stop = "runtime_heap_address_stop"

	## **THE STOPS, DECLARED.** The routines that end the program and read
	## none of a frame's places: no `ret`, nothing that comes back to the
	## code that jumped there, no load or store at `rbp`, and no call but
	## the few that read only the heap and write the output (no allocation,
	## so no collection reads a frame's places as roots). A jump to one reads
	## none of the frame, so FrameValues drops the stores before it that
	## nothing else loads. This list is their one declaration;
	## `stops_checked` holds it to the runtime's code, both ways.
	##
	## **WHAT EACH STOP READS** of the registers a jump to it hands over: its
	## argument (the text at `rsi`, a heap check's subject at `r8` or `r9`),
	## or none. Besides these, every stop reads the runtime's own registers
	## (`runtime_registers`), which hold the heap's state. So a jump to one
	## reads only these (Moves), and a move into any other register just
	## before it is dead.
	stop_declarations : List({ label : Str, reads : List(X86.Register) })
	stop_declarations = [
		{ label: RuntimeBuilders.stop, reads: [Rsi] },
		{ label: RuntimeBuilders.kava_trap, reads: [Rsi] },
		{ label: RuntimeBuilders.no_heap, reads: [] },
		{ label: RuntimeBuilders.write_failed, reads: [] },
		{ label: RuntimeBuilders.heap_stop, reads: [Rsi] },
		{ label: RuntimeBuilders.heap_block_stop, reads: [Rsi, R9] },
		{ label: RuntimeBuilders.heap_page_stop, reads: [Rsi, R8] },
		{ label: RuntimeBuilders.heap_address_stop, reads: [Rsi, R9] },
	]

	## **THE ROUTINES A CALL LEAVES RSI OR RDI TO**: those that save and
	## restore an argument register around their work, so a value written
	## to it before the call is still there for a call after. Every other
	## call writes both. Moves' busy fact reads this one list (a call reads
	## the argument registers some way has written since a call that didn't
	## keep them); `StartingWith` names a family of labels (the allocator's,
	## one a kind).
	argument_keepers : List(
		{ label : [Exactly(Str), StartingWith(Str)], keeps : List(X86.Register) },
	)
	argument_keepers = [
		{ label: StartingWith("runtime_allocate_"), keeps: [Rsi] },
		{ label: Exactly("runtime_keep_item_kind"), keeps: [Rsi, Rdi] },
		{ label: Exactly("runtime_conversion_check"), keeps: [Rsi, Rdi] },
	]

	stop_routines : List(Str)
	stop_routines = RuntimeBuilders.stop_declarations.map(|declared| declared.label)

	## The registers the runtime keeps for itself from the start (`r12` the
	## stack's limit, `r13` its own places and the output buffer, `r14` the
	## heap's end, `r15` the heap's state), which every stop reads.
	runtime_registers : List(X86.Register)
	runtime_registers = [R12, R13, R14, R15]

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
				Mark(label) | SlowMark({ label, done: _ }) => {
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
	## an exit. One ends the program when every way from its label, its
	## jumps followed, reaches `exit(1)` (`rdi` 1, `rax` 231, `syscall`) or a
	## jump to a declared stop, with no `ret`, no other `syscall`, no data,
	## each instruction one the allow-list names (`registers_of`) naming no
	## register that may hold a stack address (`stack_registers`), and no
	## call but `calls`. Each routine called, and each it calls in turn, is
	## one of `calls` and keeps the same rule, except that its ways may also
	## `ret` and write (`rax` 1, `syscall`): nothing in the call graph under
	## a stop can reach a frame's place or allocate.
	stops_checked : List(Assembly.Statement),
	{ calls : List(Str) } -> Try(
		{},
		[
			NotAStop(Str),
			CalleeBroken(Str),
			Undeclared(Str),
		],
	)
	stops_checked = |statements, { calls }| {
		stops = RuntimeBuilders.stop_labels(statements)
		var $places = Dict.empty()
		for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					$places = $places.insert(label, at)
				}
				_ => {}
			}
		}
		places = $places
		walked = |label, role|
			match places.get(label) {
				Ok(entry) => ways_kept(statements, { entry, role, places })
				Err(_) => Err(Broken)
			}
		for routine in RuntimeBuilders.stop_routines {
			var $callees = match walked(routine, Stop) {
				Ok(called) => called
				Err(Broken) => return Err(NotAStop(routine))
			}
			var $checked = []
			while !$callees.is_empty() {
				callee = $callees.last() ?? crash "RuntimeBuilders.stops_checked: a callee"
				$callees = $callees.drop_last(1)
				if !calls.contains(callee) {
					return Err(CalleeBroken(callee))
				}
				if !$checked.contains(callee) {
					$checked = $checked.append(callee)
					match walked(callee, Callee) {
						Ok(called) => {
							$callees = $callees.concat(called)
						}
						Err(Broken) => return Err(CalleeBroken(callee))
					}
				}
			}
		}
		var $after_end = False
		for (statement, at) in statements.map_with_index(|statement, at| (statement, at)) {
			match statement {
				Mark(label) | SlowMark({ label, done: _ }) => {
					# A routine that ends the program by its own straight code,
					# calling only `calls`, is a stop (the callees' own code is
					# held for the declared stops alone).
					unlisted = $after_end and !stops.contains(label)
					straight = ways_kept(statements, { entry: at, role: Straight, places })
					ends = match straight {
						Ok(called) => called.all(|callee| calls.contains(callee))
						Err(Broken) => False
					}
					if unlisted and ends {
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
	## since `HeapPages.block_start` finds no block outside the heap.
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
			Emit.imm(Rcx, KavaTypes.exact_double_limit),
			Emit.cmp(to, Rcx),
			Emit.jcc(G, label),
			Emit.imm(Rcx, 0 - KavaTypes.exact_double_limit),
			Emit.cmp(to, Rcx),
			Emit.jcc(L, label),
		]
	}

	## The statements that make the number in `reg` a whole one, in `reg`, as
	## JavaScript's ToIntegerOrInfinity makes a place: cut toward zero, NaN
	## 0, and held to 2^53 in size, so that an infinity, or any number past
	## every length, stays past it (`cvttsd2si` alone makes them all -2^63).
	## `label` names their way past. They change `rcx`, `xmm0` and `xmm1`.
	integer_place_items : { reg : X86.Register, label : Str } -> List(Assembly.Statement)
	integer_place_items = |{ reg, label }| [
		Emit.to_xmm(Xmm0, reg),
		Emit.zero(reg),
		Instruction(Ucomisd({ left: Xmm0, right: Xmm0 })),
		Emit.jcc(P, label),
		Emit.imm(Rcx, RuntimeBuilders.double_bits(KavaTypes.exact_double_limit.to_f64())),
		Emit.to_xmm(Xmm1, Rcx),
		Emit.imm(reg, KavaTypes.exact_double_limit),
		Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
		Emit.jcc(Ae, label),
		Emit.imm(Rcx, RuntimeBuilders.double_bits((0 - KavaTypes.exact_double_limit).to_f64())),
		Emit.to_xmm(Xmm1, Rcx),
		Emit.imm(reg, 0 - KavaTypes.exact_double_limit),
		Instruction(Ucomisd({ left: Xmm1, right: Xmm0 })),
		Emit.jcc(Ae, label),
		Instruction(Cvttsd2si({ to: reg, from: Xmm0 })),
		Emit.mark(label),
	]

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

	## **THE CALLBACK WALK'S BOUND**, the one home of the spec's rule for
	## every array method that calls a function per item (`map`, `filter`,
	## `forEach`, `reduce`, `some`, `every`, `find`, `findIndex`): the length
	## is read once, at the start, so items the callback pushes are never
	## visited; and an index the callback left missing (the array shortened
	## under the walk) is skipped. This runtime's arrays have no holes, so
	## every index from the live length on is missing, and stays missing,
	## since no callback runs for a missing one. Each such routine's frame
	## holds the array (boxed) at `[rbp - 8]` and the place at `[rbp - 32]`.
	## The statements load the place into `rdx` and jump to `ended` when it
	## reaches the length kept at `[rbp - start]`, then load the array
	## unboxed into `rdi` and its live length into `rcx`, and jump to
	## `missing` when the place is past it. They change `rcx`, `rdx` and
	## `rdi`.
	walk_bound_items : {
		start : I64,
		ended : Str,
		missing : Str,
	} -> List(Assembly.Statement)
	walk_bound_items = |{ start, ended, missing }|
		[
			[
				Emit.load(Rdx, RuntimeBuilders.local(32)),
				Emit.load(Rcx, RuntimeBuilders.local(start)),
				Emit.cmp(Rdx, Rcx),
				Emit.jcc(Ae, ended),
				Emit.load(Rdi, RuntimeBuilders.local(8)),
			],
			RuntimeBuilders.unboxed_items(Rdi),
			[
				Emit.load(Rcx, Emit.mem(Rdi, 0)),
				Emit.cmp(Rdx, Rcx),
				Emit.jcc(Ae, missing),
			],
		]
			.join()
}

## The general registers that may hold an address on the stack: the
## stack's top, the frame's base, and the stack's limit (`r12`, Runtime's
## `start_items`). A stop and every routine it calls name none of them, as
## an operand, a base or an index, so nothing they do can reach a frame's
## places; `push`, `pop`, `call` and `ret` move `rsp` by their nature.
stack_registers : List(X86.Register)
stack_registers = [Rsp, Rbp, R12]

## The general registers an instruction names, for the instructions a stop
## or its callees may hold (the allow-list); `Unlisted` for any other.
registers_of : X86.Instruction -> Try(List(X86.Register), [Unlisted])
registers_of = |instruction| {
	of_mem = |mem|
		match mem {
			Based({ base, index: NoIndex, displacement: _ }) => [base]
			Based(
				{
					base,
					index: Scaled({ reg, scale: _ }),
					displacement: _,
				},
			) => [base, reg]
			Rip(_) => []
		}
	match instruction {
		MovRegReg({ to, from }) | Alu({ operation: _, to, from }) => Ok([to, from])
		Imul({ to, from }) | Bsr({ to, from }) => Ok([to, from])
		Movsxd({ to, from }) | Mov32({ to, from }) => Ok([to, from])
		Cmov({ condition: _, to, from }) => Ok([to, from])
		Test({ left, right }) => Ok([left, right])
		MovRegImm({ to, value: _ }) | AluImm({ operation: _, to, value: _ }) => Ok([to])
		Shift({ operation: _, reg, count: _ }) | ShiftCl({ operation: _, reg }) => Ok([reg])
		Not(reg) | Neg(reg) | Push(reg) | Pop(reg) => Ok([reg])
		MovzxByte({ to, from: _ }) => Ok([to])
		Setcc(_) | Cqo | RepMovsb => Ok([])
		Div(reg) | Idiv(reg) | Div32(reg) | ImulWide(reg) => Ok([reg])
		MovRegMem({ to, from }) | Lea({ to, from }) => Ok([to].concat(of_mem(from)))
		MovzxByteLoad({ to, from }) => Ok([to].concat(of_mem(from)))
		AluMem({ operation: _, to, from }) | ImulMem({ to, from }) => Ok([to].concat(of_mem(from)))
		CmpMemReg({ left, right }) | TestMem({ left, right }) => Ok([right].concat(of_mem(left)))
		CmpMemImm({ left, value: _ }) | CmpByteMemImm({ left, value: _ }) => Ok(of_mem(left))
		MovMemReg({ to, from }) => Ok([from].concat(of_mem(to)))
		MovByteStore({ to, from: _ }) | MovsdStore({ to, from: _ }) => Ok(of_mem(to))
		MovsdLoad({ to: _, from }) => Ok(of_mem(from))
		MovsdRegReg(_) | Sse(_) | Ucomisd(_) => Ok([])
		Cvtsi2sd({ to: _, from }) | Cvtsi2sd32({ to: _, from }) => Ok([from])
		MovqToXmm({ to: _, from }) => Ok([from])
		Cvttsd2si({ to, from: _ }) | Cvttsd2si32({ to, from: _ }) => Ok([to])
		MovqFromXmm({ to, from: _ }) => Ok([to])
		_ => Err(Unlisted)
	}
}

## Whether an instruction is on the allow-list and names no stack register.
is_stop_safe : X86.Instruction -> Bool
is_stop_safe = |instruction|
	match registers_of(instruction) {
		Ok(named) => !named.any(is_stack_register)
		Err(Unlisted) => False
	}

## Whether every way from the label at `entry` keeps
## `RuntimeBuilders.stops_checked`'s rule for its `role`, and the routines its
## ways call, or `Broken`. Every way of a `Stop` ends in `exit(1)` or a
## jump to a declared stop; a `Callee`'s may also end in a `ret`, and may
## write (`rax` 1, then `syscall`). A jump goes on at its label; a way that
## comes back to a place it passed is done (a loop never returns). A
## `Straight` way is a `Stop`'s held to its own code, as the scan for
## undeclared stops reads one: no `jmp` but to a declared stop, and no
## conditional jump backwards.
ways_kept : List(Assembly.Statement),
{
	entry : U64,
	role : [Stop, Straight, Callee],
	places : Dict(Str, U64),
} -> Try(List(Str), [Broken])
ways_kept = |statements, { entry, role, places }| {
	var $waiting = [entry]
	var $passed = Set.empty()
	var $called = []
	while !$waiting.is_empty() {
		start = $waiting.last() ?? crash "RuntimeBuilders.ways_kept: a way"
		$waiting = $waiting.drop_last(1)
		var $place = start
		var $before = []
		var $going = True
		while $going {
			if $passed.contains($place) {
				$going = False
			} else {
				$passed = $passed.insert($place)
				statement = statements.get($place) ?? return Err(Broken)
				$place = $place + 1
				goes = |label|
					if RuntimeBuilders.stop_routines.contains(label) {
						Ok(Ended)
					} else {
						match places.get(label) {
							Ok(at) => Ok(Jumps(at))
							Err(_) => Err(Broken)
						}
					}
				step = match statement {
					Mark(_) | SlowMark(_) => Ok(On)
					LeaTo({ to, label: _ }) =>
						if is_stack_register(to) {
							Err(Broken)
						} else {
							Ok(On)
						}
					JmpTo(label) =>
						match goes(label)? {
							Jumps(_) if role == Straight => Err(Broken)
							Jumps(at) => Ok(Branches({ at, ends: True }))
							_ => Ok(Ended)
						}
					JccTo({ condition: _, label }) =>
						match goes(label)? {
							Jumps(at) if role == Straight and at < $place => Err(Broken)
							Jumps(at) => Ok(Branches({ at, ends: False }))
							_ => Ok(On)
						}
					CallTo(label) => {
						$called = $called.append(label)
						Ok(On)
					}
					Data(_) | Distance(_) => Err(Broken)
					Instruction(Syscall) =>
						if $before == [ExitCode, ExitCall] {
							Ok(Ended)
						} else if role == Callee and $before.last() == Ok(WriteCall) {
							Ok(On)
						} else {
							Err(Broken)
						}
					Instruction(Ret) =>
						if role == Callee {
							Ok(Ended)
						} else {
							Err(Broken)
						}
					Instruction(instruction) =>
						if is_stop_safe(instruction) {
							Ok(On)
						} else {
							Err(Broken)
						}
				}
				match step? {
					On => {}
					Ended => {
						$going = False
					}
					Branches({ at, ends }) => {
						$waiting = $waiting.append(at)
						$going = !ends
					}
				}
				exit_part = match statement {
					Instruction(MovRegImm({ to, value: 1 })) if same_register(to, Rdi) => ExitCode
					Instruction(MovRegImm({ to, value: 231 })) if same_register(to, Rax) => ExitCall
					Instruction(MovRegImm({ to, value: 1 })) if same_register(to, Rax) => WriteCall
					_ => Other
				}
				$before = $before.append(exit_part).take_last(2)
			}
		}
	}
	Ok($called)
}

## Whether a register is one of `stack_registers`.
is_stack_register : X86.Register -> Bool
is_stack_register = |reg| stack_registers.any(|stack| same_register(reg, stack))

## Whether two names are one register.
same_register : X86.Register, X86.Register -> Bool
same_register = |one, other| X86.register_index(one) == X86.register_index(other)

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
## frame, one that copies `rbp` and reads through the copy (the review's
## plant), one that calls a routine not allowed, and one whose allowed
## callee names the frame or calls a routine not allowed are each refused.
expect {
	exit = [
		Emit.imm(Rdi, 1),
		Emit.imm(Rax, 231),
		Emit.syscall,
	]
	program = |{ rest, written }|
		[
			[Emit.mark(RuntimeBuilders.stop), Emit.call("write")],
			rest,
			[Emit.mark(RuntimeBuilders.kava_trap), Emit.jmp(RuntimeBuilders.stop)],
			[Emit.mark(RuntimeBuilders.no_heap), Emit.jmp(RuntimeBuilders.stop)],
			[
				Emit.mark(RuntimeBuilders.heap_stop),
				Emit.mark(RuntimeBuilders.heap_block_stop),
				Emit.mark(RuntimeBuilders.heap_page_stop),
				Emit.mark(RuntimeBuilders.heap_address_stop),
				Emit.jmp(RuntimeBuilders.stop),
			],
			[Emit.mark(RuntimeBuilders.write_failed)],
			exit,
			[Emit.mark("write")],
			written,
			[Emit.ret],
		].join()
	declared = |rest| program({ rest, written: [] })
	check = |statements| RuntimeBuilders.stops_checked(statements, { calls: ["write"] })
	refused = Err(NotAStop(RuntimeBuilders.stop))
	good = check(declared(exit))
	quit = [[Emit.mark("quit")], exit].join()
	undeclared = check([declared(exit), quit].join())
	returns = check(declared([Emit.ret]))
	frame_load = [[Emit.load(Rax, RuntimeBuilders.local(8))], exit].join()
	framed = check(declared(frame_load))
	copied_base = [[Emit.mov(Rax, Rbp), Emit.load(Rcx, Emit.mem(Rax, -8))], exit].join()
	copied = check(declared(copied_base))
	concat_call = [[Emit.call("runtime_concat")], exit].join()
	called = check(declared(concat_call))
	frame_read = Emit.load(Rax, RuntimeBuilders.local(8))
	callee_framed = check(program({ rest: exit, written: [frame_read] }))
	callee_called = check(program({ rest: exit, written: [Emit.call("runtime_concat")] }))
	good == Ok({})
		and undeclared == Err(Undeclared("quit"))
		and returns == refused
		and framed == refused
		and copied == refused
		and called == Err(CalleeBroken("runtime_concat"))
		and callee_framed == Err(CalleeBroken("write"))
		and callee_called == Err(CalleeBroken("runtime_concat"))
}
