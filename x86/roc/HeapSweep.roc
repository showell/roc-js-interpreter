## This module holds the collector's sweep: the sweep after the mark, the
## lazy sweep of a class's pages, and the finish of the sweep the last
## collection left.
##
## **The sweep is lazy.** After the mark, each class's free list and its
## bump page are dropped, and the pages are read by their counts alone: a
## page of blocks with none marked becomes a free page, as it is, and so
## do a large block's pages when it is not marked; a page with a block
## marked is left, to be swept when its class next needs a block
## (`lazy_sweep_items`): its marks cleared, every other block's header
## zeroed and put on the class's free list. Free pages next to each other
## make one run, and a run at the heap's end gives its pages back to the
## bump. A collection first finishes the sweep the last one left
## (`finish_items`), so its mark meets no mark and no dead block.
import Assembly
import Emit
import HeapKinds
import HeapPages
import HeapState

HeapSweep :: [].{

	## `runtime_gc_finish`, run before the mark: the sweep left undone. Every
	## page of blocks whose count says it is not swept yet has its marks
	## cleared and every other header zeroed, so the mark starts from blocks
	## all unmarked and takes no dead block for a live one; its count is set to
	## 0. Its free blocks join no list: the sweep after the mark frees the page,
	## or leaves it to be swept again. `rsi` is the page's number, `rdi` the
	## next free page's, `r9` the block, `r10` its block size, `r11` the page's
	## end and `rcx` 0; `rbp` holds the mark.
	finish_items : List(Assembly.Statement)
	finish_items = [
		Emit.mark("runtime_gc_finish"),
		Emit.zero(Rsi),
		Emit.load(Rdi, HeapState.next_page_place),
		Emit.load(Rax, HeapState.first_page_place),
		Emit.minus(Rdi, Rax),
		Emit.shr(Rdi, HeapState.page_bits),
		Emit.zero(Rcx),
		Emit.mark("runtime_gc_finish_page"),
		Emit.cmp(Rsi, Rdi),
		Emit.jcc(Ae, "runtime_gc_finished"),
		Emit.load(Rax, HeapState.count_entry(Rsi)),
		Emit.test(Rax, Rax),
		Emit.jcc(E, "runtime_gc_finish_next"),
		Emit.store(HeapState.count_entry(Rsi), Rcx),
		Emit.mov(R9, Rsi),
		Emit.shl(R9, HeapState.page_bits),
		Emit.load(Rax, HeapState.first_page_place),
		Emit.plus(R9, Rax),
		Emit.lea(R11, Emit.mem(R9, HeapState.page_size)),
		Emit.byte_load(Rdx, HeapState.table_entry(Rsi)),
		Emit.shl(Rdx, HeapState.class_shift),
		Emit.load(R10, HeapState.class_place({ offset: Rdx, past: 8 })),
		Emit.mark("runtime_gc_finish_block"),
		Emit.load(Rax, Emit.mem(R9, 0)),
		Emit.test(Rax, Rbp),
		Emit.jcc(E, "runtime_gc_finish_dead"),
		unmark_item,
		Emit.store(Emit.mem(R9, 0), Rax),
		Emit.jmp("runtime_gc_finish_step"),
		Emit.mark("runtime_gc_finish_dead"),
		Emit.store(Emit.mem(R9, 0), Rcx),
		Emit.mark("runtime_gc_finish_step"),
		Emit.plus(R9, R10),
		Emit.cmp(R9, R11),
		Emit.jcc(B, "runtime_gc_finish_block"),
		Emit.mark("runtime_gc_finish_next"),
		Emit.plus_imm(Rsi, 1),
		Emit.jmp("runtime_gc_finish_page"),
		Emit.mark("runtime_gc_finished"),
		Emit.ret,
	]

	## The routine that sweeps a class's pages, as `lazy_sweep_items` says.
	lazy_sweep : Str
	lazy_sweep = "runtime_gc_lazy_sweep"

	## `runtime_gc_lazy_sweep`: the pages of the class whose offset is in `rcx`,
	## from the class's sweep's cursor on, until one gives a free block or none
	## is left (the cursor then `swept_all`). A page the last collection left
	## not swept (its count not 0, its table's byte the class's) has its marks
	## cleared and every other block's header zeroed and put on the class's free
	## list, which is empty when it is called; its count is set to 0, and the
	## cursor to the page after it. The free list's first block is in `rax`, or
	## 0. `rsi` is the page's number, `rdi` the next free page's, `rdx` the
	## mark, `r8` the block, `r9` the page's end, `r10` the block size. It keeps
	## every register but `rax`.
	lazy_sweep_items : List(Assembly.Statement)
	lazy_sweep_items = {
		saved = [Rdx, Rsi, Rdi, R8, R9, R10, R11]
		[
			[Emit.mark(HeapSweep.lazy_sweep)],
			saved.map(Emit.save),
			[
				Emit.zero(Rax),
				Emit.load(Rsi, HeapState.class_place({ offset: Rcx, past: 24 })),
				Emit.load(Rdi, HeapState.next_page_place),
				Emit.load(Rdx, HeapState.first_page_place),
				Emit.minus(Rdi, Rdx),
				Emit.shr(Rdi, HeapState.page_bits),
				Emit.imm(Rdx, HeapKinds.mark_bit),
				Emit.load(R10, HeapState.class_place({ offset: Rcx, past: 8 })),
				Emit.mark("runtime_gc_lazy_page"),
				Emit.cmp(Rsi, Rdi),
				Emit.jcc(Ae, "runtime_gc_lazy_none"),
				Emit.load(R11, HeapState.count_entry(Rsi)),
				Emit.test(R11, R11),
				Emit.jcc(E, "runtime_gc_lazy_next"),
				Emit.byte_load(R11, HeapState.table_entry(Rsi)),
				Emit.shl(R11, HeapState.class_shift),
				Emit.cmp(R11, Rcx),
				Emit.jcc(Ne, "runtime_gc_lazy_next"),
				Emit.zero(R11),
				Emit.store(HeapState.count_entry(Rsi), R11),
				Emit.mov(R8, Rsi),
				Emit.shl(R8, HeapState.page_bits),
				Emit.load(R11, HeapState.first_page_place),
				Emit.plus(R8, R11),
				Emit.lea(R9, Emit.mem(R8, HeapState.page_size)),
				Emit.mark("runtime_gc_lazy_block"),
				Emit.load(R11, Emit.mem(R8, 0)),
				Emit.test(R11, Rdx),
				Emit.jcc(E, "runtime_gc_lazy_free"),
				Instruction(
					Alu({
						operation: Xor,
						to: R11,
						from: Rdx,
					}),
				),
				Emit.store(Emit.mem(R8, 0), R11),
				Emit.jmp("runtime_gc_lazy_step"),
				# Dead, or free already: its header 0, and first on the list.
				Emit.mark("runtime_gc_lazy_free"),
				Emit.zero(R11),
				Emit.store(Emit.mem(R8, 0), R11),
				Emit.store(Emit.mem(R8, 8), Rax),
				Emit.mov(Rax, R8),
				Emit.mark("runtime_gc_lazy_step"),
				Emit.plus(R8, R10),
				Emit.cmp(R8, R9),
				Emit.jcc(B, "runtime_gc_lazy_block"),
				Emit.plus_imm(Rsi, 1),
				Emit.test(Rax, Rax),
				Emit.jcc(E, "runtime_gc_lazy_page"),
				Emit.jmp("runtime_gc_lazy_found"),
				Emit.mark("runtime_gc_lazy_next"),
				Emit.plus_imm(Rsi, 1),
				Emit.jmp("runtime_gc_lazy_page"),
				Emit.mark("runtime_gc_lazy_none"),
				Emit.imm(Rsi, HeapState.swept_all),
				Emit.mark("runtime_gc_lazy_found"),
				Emit.store(HeapState.class_place({ offset: Rcx, past: 24 }), Rsi),
				Emit.store(HeapState.class_place({ offset: Rcx, past: 16 }), Rax),
			],
			HeapState.backwards(saved.map(Emit.restore)),
			[Emit.ret],
		].join()
	}

	## `runtime_gc_sweep`, run once the mark is done, which sweeps no block:
	## every class's free list and bump page dropped and its sweep's cursor set
	## to the first page, then each page from the first to the next free one,
	## by the table (`r8` the page, `rcx` its number). A page of blocks with a
	## block marked is left as it is, to be swept when its class next needs a
	## block (`lazy_sweep_items`): its count times its block size is the bytes
	## it keeps. One with none becomes a free page as it is, since a page is
	## cleared when it is taken. A large block is kept, its mark cleared, or its
	## pages are freed. Free pages make runs (`runtime_gc_run_extend` and
	## `runtime_gc_run_close`), the last given back to the bump. Then the bytes
	## kept are the bytes taken, and the threshold is set again from them.
	sweep_items : List(Assembly.Statement)
	sweep_items =
		[
			[
				Emit.mark("runtime_gc_sweep"),
				Emit.zero(Rax),
				Emit.store(HeapState.live_place, Rax),
				Emit.store(HeapState.runs_place, Rax),
				Emit.store(HeapState.run_start_place, Rax),
				Emit.store(HeapState.run_pages_place, Rax),
				Emit.lea(Rcx, Emit.mem(R15, HeapState.classes_place)),
				Emit.imm(Rdx, HeapState.class_count),
				Emit.mark("runtime_gc_sweep_class"),
				Emit.store(Emit.mem(Rcx, 0), Rax),
				Emit.store(Emit.mem(Rcx, 16), Rax),
				Emit.store(Emit.mem(Rcx, 24), Rax),
				Emit.plus_imm(Rcx, HeapState.class_bytes),
				Emit.minus_imm(Rdx, 1),
				Emit.jcc(Ne, "runtime_gc_sweep_class"),
				Emit.load(R8, HeapState.first_page_place),
				Emit.mark("runtime_gc_sweep_page"),
				Emit.load(Rax, HeapState.next_page_place),
				Emit.cmp(R8, Rax),
				Emit.jcc(Ae, "runtime_gc_swept"),
			],
			HeapPages.page_mark_items,
			[
				Emit.test(Rdx, Rdx),
				Emit.jcc(E, "runtime_gc_sweep_free_page"),
				Emit.cmp_imm(Rdx, HeapState.large_first),
				Emit.jcc(E, "runtime_gc_sweep_large"),
				Emit.load(Rax, HeapState.count_entry(Rcx)),
				Emit.test(Rax, Rax),
				Emit.jcc(E, "runtime_gc_sweep_emptied"),
				Emit.shl(Rdx, HeapState.class_shift),
				Emit.load(Rdx, HeapState.class_place({ offset: Rdx, past: 8 })),
				Instruction(Imul({ to: Rax, from: Rdx })),
				Emit.load(Rdx, HeapState.live_place),
				Emit.plus(Rdx, Rax),
				Emit.store(HeapState.live_place, Rdx),
				Emit.call("runtime_gc_run_close"),
				Emit.plus_imm(R8, HeapState.page_size),
				Emit.jmp("runtime_gc_sweep_page"),
				# No block marked: the page is free.
				Emit.mark("runtime_gc_sweep_emptied"),
				Emit.zero(Rax),
				Emit.byte_store(HeapState.table_entry(Rcx), Al),
				Emit.mark("runtime_gc_sweep_free_page"),
				Emit.imm(Rax, 1),
				Emit.call("runtime_gc_run_extend"),
				Emit.plus_imm(R8, HeapState.page_size),
				Emit.jmp("runtime_gc_sweep_page"),
				# A large block, its pages' bytes in `r10`; the count the mark
				# gave its first page cleared.
				Emit.mark("runtime_gc_sweep_large"),
				Emit.zero(Rax),
				Emit.store(HeapState.count_entry(Rcx), Rax),
				Emit.load(Rax, Emit.mem(R8, 0)),
				Emit.mov(R10, Rax),
				Emit.shl(R10, HeapKinds.asked_shift),
				Emit.shr(R10, HeapKinds.asked_shift),
				Emit.plus_imm(R10, 8 + HeapState.page_size - 1),
				Emit.bit_and_imm(R10, 0 - HeapState.page_size),
				Emit.test(Rax, Rbp),
				Emit.jcc(E, "runtime_gc_sweep_large_dead"),
				unmark_item,
				Emit.store(Emit.mem(R8, 0), Rax),
				Emit.call("runtime_gc_run_close"),
				Emit.load(Rax, HeapState.live_place),
				Emit.plus(Rax, R10),
				Emit.store(HeapState.live_place, Rax),
				Emit.plus(R8, R10),
				Emit.jmp("runtime_gc_sweep_page"),
				# Its pages free, as they are: a page is cleared when it is taken.
				Emit.mark("runtime_gc_sweep_large_dead"),
				Emit.mov(Rdx, R10),
				Emit.shr(Rdx, HeapState.page_bits),
				Emit.zero(Rax),
				Emit.mark("runtime_gc_sweep_large_unmark"),
				Emit.byte_store(HeapState.table_entry(Rcx), Al),
				Emit.plus_imm(Rcx, 1),
				Emit.minus_imm(Rdx, 1),
				Emit.jcc(Ne, "runtime_gc_sweep_large_unmark"),
				Emit.mov(Rax, R10),
				Emit.shr(Rax, HeapState.page_bits),
				Emit.call("runtime_gc_run_extend"),
				Emit.plus(R8, R10),
				Emit.jmp("runtime_gc_sweep_page"),
				# A run open at the end gives its pages back to the bump.
				Emit.mark("runtime_gc_swept"),
				Emit.load(Rax, HeapState.run_start_place),
				Emit.test(Rax, Rax),
				Emit.jcc(E, "runtime_gc_sweep_ended"),
				Emit.store(HeapState.next_page_place, Rax),
				Emit.zero(Rax),
				Emit.store(HeapState.run_start_place, Rax),
				Emit.mark("runtime_gc_sweep_ended"),
				Emit.load(Rax, HeapState.live_place),
				Emit.store(HeapState.in_use_place, Rax),
				Emit.call("runtime_gc_threshold"),
				Emit.load(Rax, HeapState.collections_place),
				Emit.plus_imm(Rax, 1),
				Emit.store(HeapState.collections_place, Rax),
				Emit.ret,
				# The free page at `r8` and the `rax` pages after it join the run
				# being made, or start one. It changes `rcx`.
				Emit.mark("runtime_gc_run_extend"),
				Emit.load(Rcx, HeapState.run_start_place),
				Emit.test(Rcx, Rcx),
				Emit.jcc(Ne, "runtime_gc_run_extended"),
				Emit.store(HeapState.run_start_place, R8),
				Emit.zero(Rcx),
				Emit.store(HeapState.run_pages_place, Rcx),
				Emit.mark("runtime_gc_run_extended"),
				Emit.load(Rcx, HeapState.run_pages_place),
				Emit.plus(Rcx, Rax),
				Emit.store(HeapState.run_pages_place, Rcx),
				Emit.ret,
				# The run being made, if any, put first in the runs: its first
				# page holds the next run's address and its count of pages. It
				# changes `rax` and `rcx`.
				Emit.mark("runtime_gc_run_close"),
				Emit.load(Rcx, HeapState.run_start_place),
				Emit.test(Rcx, Rcx),
				Emit.jcc(E, "runtime_gc_run_closed"),
				Emit.load(Rax, HeapState.runs_place),
				Emit.store(Emit.mem(Rcx, 0), Rax),
				Emit.load(Rax, HeapState.run_pages_place),
				Emit.store(Emit.mem(Rcx, 8), Rax),
				Emit.store(HeapState.runs_place, Rcx),
				Emit.zero(Rax),
				Emit.store(HeapState.run_start_place, Rax),
				Emit.mark("runtime_gc_run_closed"),
				Emit.ret,
			],
		].join()
}

## The mark, which `rbp` holds while a collection runs, cleared from the
## header in `rax`.
unmark_item : Assembly.Statement
unmark_item = Instruction(
	Alu({
		operation: Xor,
		to: Rax,
		from: Rbp,
	}),
)
