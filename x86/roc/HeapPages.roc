## This module holds the heap's pages: taking them, from the free pages'
## runs or the heap's end, reading a page's mark in the page table, and
## finding the block an address falls in.
##
## **AN INTERIOR POINTER FINDS ITS BLOCK BY ARITHMETIC** (`HeapPages.block_start`,
## for the collector's conservative scan): its page is its offset from the
## first page shifted right 16, and the page table names the page's block
## size, so the block's header is the address and-ed with minus the block
## size. A large block's later page walks back the table to its first.
import Assembly
import Emit
import HeapState

HeapPages :: [].{

	## The routine that gives the address of the header of the block that
	## holds the address in `rdi` (its header, its contents or the room past
	## them), or 0 when no block taken holds it; with a block, `rcx` holds the
	## number of its header's page. It changes `rax`, `rcx` and `rdx`.
	block_start : Str
	block_start = "runtime_block_start"

	## Where the allocator goes past the end of the heap.
	out_of_memory : Str
	out_of_memory = "runtime_out_of_memory"

	## The page table's mark of the page at `r8`, in `rdx`. It changes `rax`
	## and `rcx`.
	page_mark_items : List(Assembly.Statement)
	page_mark_items = [
		Emit.mov(Rcx, R8),
		Emit.load(Rax, HeapState.first_page_place),
		Emit.minus(Rcx, Rax),
		Emit.shr(Rcx, HeapState.page_bits),
		Emit.byte_load(Rdx, HeapState.table_entry(Rcx)),
	]

	## `runtime_take_pages`: `rax` pages, their first's address in `rax`. The
	## free pages' runs are searched first, in order, each run's first page
	## holding the next run's address and its count of pages: a run of just
	## that many is taken whole, its words cleared, and a longer one gives its
	## last pages. With none, the heap's end is bumped, and the most pages
	## reached kept. A page taken holds what it held when it was freed, if it
	## was: its taker clears what it needs. It keeps every register but `rax`.
	take_pages_items : List(Assembly.Statement)
	take_pages_items = [
		Emit.mark("runtime_take_pages"),
		Emit.save(Rcx),
		Emit.save(Rdx),
		Emit.save(Rsi),
		# `rsi` is the address of the link to the run being looked at.
		Emit.lea(Rsi, HeapState.runs_place),
		Emit.mark("runtime_take_pages_next"),
		Emit.load(Rcx, Emit.mem(Rsi, 0)),
		Emit.test(Rcx, Rcx),
		Emit.jcc(E, "runtime_take_pages_bump"),
		Emit.load(Rdx, Emit.mem(Rcx, 8)),
		Emit.cmp(Rdx, Rax),
		Emit.jcc(Ae, "runtime_take_pages_fit"),
		Emit.mov(Rsi, Rcx),
		Emit.jmp("runtime_take_pages_next"),
		Emit.mark("runtime_take_pages_fit"),
		Emit.jcc(E, "runtime_take_pages_whole"),
		Emit.minus(Rdx, Rax),
		Emit.store(Emit.mem(Rcx, 8), Rdx),
		Emit.shl(Rdx, HeapState.page_bits),
		Emit.lea(
			Rax,
			Emit.mem_index({
				base: Rcx,
				index: Rdx,
				displacement: 0,
			}),
		),
		Emit.jmp("runtime_take_pages_taken"),
		Emit.mark("runtime_take_pages_whole"),
		Emit.load(Rdx, Emit.mem(Rcx, 0)),
		Emit.store(Emit.mem(Rsi, 0), Rdx),
		Emit.zero(Rdx),
		Emit.store(Emit.mem(Rcx, 0), Rdx),
		Emit.store(Emit.mem(Rcx, 8), Rdx),
		Emit.mov(Rax, Rcx),
		Emit.jmp("runtime_take_pages_taken"),
		Emit.mark("runtime_take_pages_bump"),
		Emit.shl(Rax, HeapState.page_bits),
		Emit.load(Rdx, HeapState.next_page_place),
		Emit.plus(Rax, Rdx),
		Emit.cmp(Rax, R14),
		Emit.jcc(A, HeapPages.out_of_memory),
		Emit.store(HeapState.next_page_place, Rax),
		Emit.mov(Rcx, Rax),
		Emit.load(Rsi, HeapState.first_page_place),
		Emit.minus(Rcx, Rsi),
		Emit.shr(Rcx, HeapState.page_bits),
		Emit.load(Rsi, HeapState.peak_place),
		Emit.cmp(Rcx, Rsi),
		Emit.jcc(Be, "runtime_take_pages_peaked"),
		Emit.store(HeapState.peak_place, Rcx),
		Emit.mark("runtime_take_pages_peaked"),
		Emit.mov(Rax, Rdx),
		Emit.mark("runtime_take_pages_taken"),
		Emit.restore(Rsi),
		Emit.restore(Rdx),
		Emit.restore(Rcx),
		Emit.ret,
	]

	## `runtime_block_start`: the interior pointer's block, by its page's class
	## (the address and-ed with minus the block size), or by walking a large
	## block's pages back to its first; 0 for an address in no page taken, or
	## in a block not taken (its header 0).
	block_start_items : List(Assembly.Statement)
	block_start_items = [
		Emit.mark(HeapPages.block_start),
		Emit.load(Rax, HeapState.first_page_place),
		Emit.cmp(Rdi, Rax),
		Emit.jcc(B, "runtime_block_start_none"),
		Emit.load(Rcx, HeapState.next_page_place),
		Emit.cmp(Rdi, Rcx),
		Emit.jcc(Ae, "runtime_block_start_none"),
		Emit.mov(Rcx, Rdi),
		Emit.minus(Rcx, Rax),
		Emit.shr(Rcx, HeapState.page_bits),
		Emit.byte_load(Rdx, HeapState.table_entry(Rcx)),
		Emit.cmp_imm(Rdx, HeapState.large_first),
		Emit.jcc(Ae, "runtime_block_start_large"),
		Emit.cmp_imm(Rdx, HeapState.least_class),
		Emit.jcc(B, "runtime_block_start_none"),
		Emit.shl(Rdx, HeapState.class_shift),
		Emit.load(Rdx, HeapState.class_place({ offset: Rdx, past: 8 })),
		Instruction(Neg(Rdx)),
		Instruction(
			Alu({
				operation: And,
				to: Rdx,
				from: Rdi,
			}),
		),
		Emit.load(Rax, Emit.mem(Rdx, 0)),
		Emit.test(Rax, Rax),
		Emit.jcc(E, "runtime_block_start_none"),
		Emit.mov(Rax, Rdx),
		Emit.ret,
		Emit.mark("runtime_block_start_large"),
		Emit.jcc(E, "runtime_block_start_first"),
		Emit.minus_imm(Rcx, 1),
		Emit.byte_load(Rdx, HeapState.table_entry(Rcx)),
		Emit.cmp_imm(Rdx, HeapState.large_first),
		Emit.jmp("runtime_block_start_large"),
		Emit.mark("runtime_block_start_first"),
		Emit.mov(Rdx, Rcx),
		Emit.shl(Rdx, HeapState.page_bits),
		Emit.plus(Rax, Rdx),
		Emit.ret,
		Emit.mark("runtime_block_start_none"),
		Emit.zero(Rax),
		Emit.ret,
	]
}
