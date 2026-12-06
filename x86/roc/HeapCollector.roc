## This module holds when a collection runs and its mark: the threshold,
## the roots, and the trace of each block by its kind.
##
## **THE COLLECTOR** (`runtime_gc_collect`) is a mark and a sweep, nothing
## moving, run from the allocator when the bytes taken since the last
## collection, with the bytes it found live, pass the threshold: twice
## those live bytes, and never below `least_threshold`. It keeps every
## register.
##
## - **The roots are conservative.** Every general register and every xmm
##   register is pushed, and the machine stack is read word by word, from
##   `rsp` to the stack's base (the program's entry's `rsp`), and so are the
##   runtime's places past `r13` (`HeapState.runtime_roots_size` bytes: the
##   timers' list is the one that holds a block). A word is a possible
##   pointer as it is, or with its tag cleared when its top 16 bits are a
##   pointer's tag (0xFFFA and up); `HeapPages.block_start` finds its block, or
##   none.
## - **The mark is the header's bit 47**, beside the kind and the size a
##   trace reads anyway, and the sweep, which reads every header, clears it.
##   A block marked is counted in its page's count. A block marked for the
##   first time goes on the mark stack, past `r14`, unless its kind holds no
##   pointer; the stack has room for every block the heap could hold, so it
##   never overflows, and no trace recurses.
## - **A block is traced by its kind** (`HeapKinds.kind_layout`'s `Trace`): its
##   pointer words, then every word of its bytes asked from the first of its
##   values on, each a possible pointer, as a root is. A string and a table
##   hold none. The sweep is HeapSweep's.
import Assembly
import Boxing
import Emit
import HeapChecks
import HeapKinds
import HeapPages
import HeapState
import HeapWalk
import RuntimeBuilders
import X86

HeapCollector :: [].{

	## The routine that collects: marks from the roots, then sweeps. It
	## keeps every register.
	collect : Str
	collect = "runtime_gc_collect"

	## The threshold the bytes taken must pass for a collection: `growth` times
	## the live bytes the last collection found (0 before one), at least
	## `least_threshold`; in the torture tier 0, so every allocation collects,
	## or in its sampled mode the live bytes and `sample_bytes`:
	## `runtime_gc_threshold`. It changes `rax` and `rcx`.
	threshold_items : List(Assembly.Statement)
	threshold_items = [
		Emit.mark("runtime_gc_threshold"),
		Emit.load(Rax, HeapState.live_place),
		Emit.imm(Rcx, growth),
		Instruction(Imul({ to: Rax, from: Rcx })),
		Emit.imm(Rcx, least_threshold),
		Emit.cmp(Rax, Rcx),
		Emit.jcc(Ae, "runtime_gc_threshold_floored"),
		Emit.mov(Rax, Rcx),
		Emit.mark("runtime_gc_threshold_floored"),
		Emit.load(Rcx, HeapState.mode_place),
		Emit.cmp_imm(Rcx, HeapState.torture_mode),
		Emit.jcc(B, "runtime_gc_threshold_set"),
		Emit.jcc(Ne, "runtime_gc_threshold_sampled"),
		Emit.zero(Rax),
		Emit.jmp("runtime_gc_threshold_set"),
		Emit.mark("runtime_gc_threshold_sampled"),
		Emit.load(Rax, HeapState.live_place),
		Emit.plus_imm(Rax, sample_bytes),
		Emit.mark("runtime_gc_threshold_set"),
		Emit.store(HeapState.threshold_place, Rax),
		Emit.ret,
	]

	## `runtime_gc_collect`: every register pushed, the last collection's sweep
	## finished, the roots read, the mark stack traced to its bottom, the pages
	## read by their counts, the threshold set again, and in
	## the torture tier a walk; then every register put back. While it marks,
	## `rbp` holds the mark bit and `r8` the mark stack's top, which starts at
	## `r14`; `runtime_gc_scan` reads the words from `r9` to `r10`.
	collect_items : List(Assembly.Statement)
	collect_items = {
		pushes = pushed_registers.map(Emit.save)
		pops = HeapState.backwards(pushed_registers.map(Emit.restore))
		xmm_pushes = xmm_registers.map(
			|xmm| [Instruction(MovqFromXmm({ to: Rax, from: xmm })), Emit.save(Rax)],
		)
		xmm_pops = HeapState.backwards(
			xmm_registers.map(|xmm| [Emit.restore(Rax), Emit.to_xmm(xmm, Rax)]),
		)
		[
			[Emit.mark(HeapCollector.collect)],
			pushes,
			xmm_pushes.join(),
			[
				Emit.imm(Rbp, HeapKinds.mark_bit),
				Emit.call("runtime_gc_finish"),
				Emit.mov(R8, R14),
				Emit.mov(R9, Rsp),
				Emit.load(R10, HeapState.stack_base_place),
				Emit.call("runtime_gc_scan"),
				Emit.mov(R9, R13),
				Emit.lea(R10, Emit.mem(R13, HeapState.runtime_roots_size)),
				Emit.call("runtime_gc_scan"),
				Emit.mark("runtime_gc_trace"),
				Emit.cmp(R8, R14),
				Emit.jcc(Be, "runtime_gc_traced"),
				Emit.minus_imm(R8, 8),
				Emit.load(Rbx, Emit.mem(R8, 0)),
				Emit.load(Rax, Emit.mem(Rbx, 0)),
				Emit.mov(Rcx, Rax),
				Emit.shr(Rcx, 48),
				Emit.shl(Rax, HeapKinds.asked_shift),
				Emit.shr(Rax, HeapKinds.asked_shift),
				Emit.lea(
					R10,
					Emit.mem_index({
						base: Rbx,
						index: Rax,
						displacement: 8,
					}),
				),
				Emit.lea(R9, Emit.mem(Rbx, 8)),
			],
			trace_dispatch_items,
			[
				Emit.mov(R9, Rbx),
				Emit.jmp(HeapChecks.bad("unknown_kind")),
				Emit.mark("runtime_gc_trace_words"),
				Emit.call("runtime_gc_scan"),
				Emit.jmp("runtime_gc_trace"),
				Emit.mark("runtime_gc_traced"),
				Emit.call("runtime_gc_sweep"),
				Emit.load(Rax, HeapState.mode_place),
				Emit.cmp_imm(Rax, HeapState.torture_mode),
				Emit.jcc(B, "runtime_gc_walked"),
				Emit.call(HeapWalk.walk),
				Emit.mark("runtime_gc_walked"),
			],
			xmm_pops.join(),
			pops,
			[Emit.ret],
		].join()
	}

	## `runtime_gc_scan`: each word from `r9` up to `r10` considered. And
	## `runtime_gc_consider`: the word in `rdi` as a possible pointer, its tag
	## cleared when its top 16 bits are a pointer's tag; the block it falls in,
	## when it falls in one taken and not yet marked, marked, and pushed on the
	## mark stack at `r8` unless its kind holds no pointer. They change `rax`,
	## `rcx`, `rdx` and `rdi`, and `r9` and `r8` as they say.
	consider_items : List(Assembly.Statement)
	consider_items = {
		# A kind whose trace reads no word is never pushed on the mark stack.
		pointer_free = HeapKinds.kinds.keep_if(
			|kind| {
				{ pointers, values } = HeapKinds.kind_layout(kind).trace
				match values {
					NoValues => pointers.is_empty()
					From(_) => False
				}
			},
		)
		[
			[
				Emit.mark("runtime_gc_scan"),
				Emit.cmp(R9, R10),
				Emit.jcc(Ae, "runtime_gc_scanned"),
				Emit.load(Rdi, Emit.mem(R9, 0)),
				Emit.call("runtime_gc_consider"),
				Emit.plus_imm(R9, 8),
				Emit.jmp("runtime_gc_scan"),
				Emit.mark("runtime_gc_scanned"),
				Emit.ret,
				Emit.mark("runtime_gc_consider"),
				Emit.mov(Rax, Rdi),
				Emit.shr(Rax, 48),
				Emit.cmp_imm(Rax, Boxing.string_tag),
				Emit.jcc(B, "runtime_gc_consider_raw"),
			],
			RuntimeBuilders.unboxed_items(Rdi),
			[
				Emit.mark("runtime_gc_consider_raw"),
				Emit.call(HeapPages.block_start),
				Emit.test(Rax, Rax),
				Emit.jcc(E, "runtime_gc_considered"),
				Emit.load(Rdx, Emit.mem(Rax, 0)),
				Emit.test(Rdx, Rbp),
				Emit.jcc(Ne, "runtime_gc_considered"),
				Emit.bit_or(Rdx, Rbp),
				Emit.store(Emit.mem(Rax, 0), Rdx),
				# Counted in its page's count, which the sweep reads.
				Emit.load(Rdi, HeapState.count_entry(Rcx)),
				Emit.plus_imm(Rdi, 1),
				Emit.store(HeapState.count_entry(Rcx), Rdi),
				Emit.shr(Rdx, 48),
			],
			pointer_free
				.map(
					|kind| [
						Emit.cmp_imm(Rdx, HeapKinds.kind_code(kind)),
						Emit.jcc(E, "runtime_gc_considered"),
					],
				)
				.join(),
			[
				Emit.store(Emit.mem(R8, 0), Rax),
				Emit.plus_imm(R8, 8),
				Emit.mark("runtime_gc_considered"),
				Emit.ret,
			],
		].join()
	}
}

## The bytes taken between two collections in the sampled mode: a page's
## worth of blocks.
sample_bytes : I64
sample_bytes = HeapState.page_size

## The threshold's floor: a program that keeps little collects once this
## many bytes are taken since the last collection.
least_threshold : I64
least_threshold = 8 * 1024 * 1024

## How many times the live bytes the last collection found the threshold is,
## when that passes `least_threshold`.
growth : I64
growth = 2

## The general registers the collector pushes, and so reads as roots and
## puts back; `r12` to `r15` are the runtime's and hold no block.
pushed_registers : List(X86.Register)
pushed_registers = [Rax, Rcx, Rdx, Rbx, Rbp, Rsi, Rdi, R8, R9, R10, R11]

## The xmm registers, which a value may sit in across a routine's call.
xmm_registers : List(X86.Xmm)
xmm_registers = [
	Xmm0,
	Xmm1,
	Xmm2,
	Xmm3,
	Xmm4,
	Xmm5,
	Xmm6,
	Xmm7,
	Xmm8,
	Xmm9,
	Xmm10,
	Xmm11,
	Xmm12,
	Xmm13,
	Xmm14,
	Xmm15,
]

## The trace's choice by the kind's code in `rcx`, as `trace_chosen_items`
## says for each kind; a code no kind has falls past them all.
trace_dispatch_items : List(Assembly.Statement)
trace_dispatch_items = {
	var $out = []
	for kind in HeapKinds.kinds {
		past = "runtime_gc_trace_past_${HeapKinds.kind_word(kind)}"
		$out = $out
			.concat([Emit.cmp_imm(Rcx, HeapKinds.kind_code(kind)), Emit.jcc(Ne, past)])
			.concat(trace_chosen_items(HeapKinds.kind_layout(kind).trace))
			.append(Emit.mark(past))
	}
	$out
}

## The trace of the block whose header is at `rbx`, its first word's
## address in `r9` and its end in `r10`: each of its pointer words
## considered, then its values' words read from `r9` moved past the words
## before them, or none.
trace_chosen_items : HeapKinds.Trace -> List(Assembly.Statement)
trace_chosen_items = |{ pointers, values }| {
	considered =
		pointers
			.map(
				|
					{
						at,
						name: _,
						allowed_kinds: _,
						counted: _,
					},
				| [Emit.load(Rdi, Emit.mem(Rbx, 8 + at)), Emit.call("runtime_gc_consider")],
			)
			.join()
	scanned =
		match values {
			NoValues => [Emit.jmp("runtime_gc_trace")]
			From(0) => [Emit.jmp("runtime_gc_trace_words")]
			From(offset) => [Emit.plus_imm(R9, offset), Emit.jmp("runtime_gc_trace_words")]
		}
	considered.concat(scanned)
}

## A kind of one pointer word among raw words (a typed array's record, its
## items' address at 16) considers that word alone, and reads no run.
expect {
	ends = [Emit.mark("runtime_gc_consider"), Emit.mark("runtime_gc_trace")]
	pointer = {
		at: 16,
		name: "items address",
		allowed_kinds: [Items],
		counted: Uncounted,
	}
	chosen = Assembly.assemble(
		trace_chosen_items({ pointers: [pointer], values: NoValues }).concat(ends),
	)
	written = Assembly.assemble(
		[
			Emit.load(Rdi, Emit.mem(Rbx, 24)),
			Emit.call("runtime_gc_consider"),
			Emit.jmp("runtime_gc_trace"),
		].concat(ends),
	)
	chosen.map_ok(X86.hex_text) == written.map_ok(X86.hex_text) and chosen.is_ok()
}
