## This module holds the heap walk: every page walked block by block, then
## each class's free list and the free pages' runs checked against the
## free blocks and pages it saw.
import Assembly
import Emit
import HeapChecks
import HeapKinds
import HeapPages
import HeapState
import X86

HeapWalk :: [].{

	## The routine that walks every page block by block and stops the program
	## at the first header that is wrong, counting the blocks, the bytes
	## asked, the bytes their blocks hold and the pages taken; then it checks
	## each class's free list and the free pages' runs against the free
	## blocks and pages it saw. It changes every general register but `rbx`,
	## `rbp`, `rsp` and `r12` to `r15`.
	walk : Str
	walk = "runtime_heap_walk"

	## `runtime_heap_walk`: each page from the first to the next free one, by
	## the table. A page of blocks is walked block by block: each header taken
	## is checked (`runtime_heap_block`), and a block not taken must find no
	## block, and is counted free unless it lies in its class's bump page at or
	## past the class's next block. In a page not swept yet (its count not 0),
	## the marked blocks are checked with their marks cleared, and must be as
	## many as its count; its other blocks, dead or free, are on no list and are
	## passed by. Anywhere else a mark stops the program, and so does a count
	## not 0. A large block's header is checked, and each page after its first
	## must be marked `large_rest`. A free page is counted. Any other mark stops
	## the program. Then `runtime_heap_lists` checks the free lists and the runs.
	## The walk holds the page in `r8`, the block in `r9`, its block size in
	## `r10` and the page's end in `r11`.
	walk_items : List(Assembly.Statement)
	walk_items = [
		[
			Emit.mark(HeapWalk.walk),
			Emit.zero(Rax),
			Emit.store(HeapState.blocks_place, Rax),
			Emit.store(HeapState.asked_place, Rax),
			Emit.store(HeapState.held_place, Rax),
			Emit.store(HeapState.pages_place, Rax),
			Emit.store(HeapState.free_blocks_place, Rax),
			Emit.store(HeapState.free_pages_place, Rax),
			Emit.load(R8, HeapState.first_page_place),
			Emit.mark("runtime_heap_walk_page"),
			Emit.load(Rax, HeapState.next_page_place),
			Emit.cmp(R8, Rax),
			Emit.jcc(Ae, "runtime_heap_lists"),
		],
		HeapState.page_mark_items,
		[
			Emit.test(Rdx, Rdx),
			Emit.jcc(Ne, "runtime_heap_walk_taken"),
			Emit.load(Rax, HeapState.count_entry(Rcx)),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("free_page_counted")),
			Emit.load(Rax, HeapState.free_pages_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(HeapState.free_pages_place, Rax),
			Emit.plus_imm(R8, HeapState.page_size),
			Emit.jmp("runtime_heap_walk_page"),
			Emit.mark("runtime_heap_walk_taken"),
			Emit.load(Rax, HeapState.pages_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(HeapState.pages_place, Rax),
			Emit.cmp_imm(Rdx, HeapState.large_first),
			Emit.jcc(E, "runtime_heap_walk_large"),
			Emit.cmp_imm(Rdx, HeapState.least_class),
			Emit.jcc(B, HeapChecks.bad("page_class")),
			Emit.cmp_imm(Rdx, HeapState.most_class),
			Emit.jcc(A, HeapChecks.bad("page_class")),
			Emit.load(Rax, HeapState.count_entry(Rcx)),
			Emit.store(HeapState.walk_unswept_place, Rax),
			Emit.store(HeapState.walk_marks_left_place, Rax),
			Emit.shl(Rdx, HeapState.class_shift),
			Emit.load(R10, HeapState.class_place({ offset: Rdx, past: 8 })),
			Emit.mov(R9, R8),
			Emit.lea(R11, Emit.mem(R8, HeapState.page_size)),
			Emit.mark("runtime_heap_walk_block"),
			Emit.cmp(R9, R11),
			Emit.jcc(Ae, "runtime_heap_walk_paged"),
			Emit.load(Rax, Emit.mem(R9, 0)),
			Emit.test(Rax, Rax),
			Emit.jcc(E, "runtime_heap_walk_free"),
			# A marked block lies only in a page not swept yet, as many as its
			# count; it is checked with its mark cleared. An unmarked block there
			# is dead, and passed by.
			Emit.imm(Rdi, HeapKinds.mark_bit),
			Emit.test(Rax, Rdi),
			Emit.jcc(E, "runtime_heap_walk_unmarked"),
			Emit.load(Rsi, HeapState.walk_marks_left_place),
			Emit.test(Rsi, Rsi),
			Emit.jcc(E, HeapChecks.bad("marked_past_count")),
			Emit.minus_imm(Rsi, 1),
			Emit.store(HeapState.walk_marks_left_place, Rsi),
			Instruction(
				Alu({
					operation: Xor,
					to: Rax,
					from: Rdi,
				}),
			),
			Emit.jmp("runtime_heap_walk_check"),
			Emit.mark("runtime_heap_walk_unmarked"),
			Emit.load(Rsi, HeapState.walk_unswept_place),
			Emit.test(Rsi, Rsi),
			Emit.jcc(Ne, "runtime_heap_walk_passed"),
			# Asked for more than half the block, but in the least class.
			Emit.mark("runtime_heap_walk_check"),
			Emit.mov(Rdi, R10),
			Emit.shr(Rdi, 1),
			Emit.cmp_imm(R10, HeapState.least_block),
			Emit.jcc(Ne, "runtime_heap_walk_least"),
			Emit.zero(Rdi),
			Emit.mark("runtime_heap_walk_least"),
			Emit.call("runtime_heap_block"),
			Emit.mark("runtime_heap_walk_passed"),
			Emit.plus(R9, R10),
			Emit.jmp("runtime_heap_walk_block"),
			# A block not taken: in no block, and free or in its class's bump;
			# its bytes past its header are whatever it held when it died. In a
			# page not swept yet it is on no list, and passed by.
			Emit.mark("runtime_heap_walk_free"),
			Emit.load(Rsi, HeapState.walk_unswept_place),
			Emit.test(Rsi, Rsi),
			Emit.jcc(Ne, "runtime_heap_walk_passed"),
			Emit.lea(Rdi, Emit.mem(R9, 8)),
			Emit.call(HeapPages.block_start),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("free_in_block")),
		],
		HeapState.page_mark_items,
		[
			Emit.shl(Rdx, HeapState.class_shift),
			Emit.load(Rax, HeapState.class_place({ offset: Rdx, past: 0 })),
			Emit.cmp(Rax, R8),
			Emit.jcc(B, "runtime_heap_walk_listed"),
			Emit.cmp(Rax, R9),
			Emit.jcc(A, "runtime_heap_walk_listed"),
			Emit.jmp("runtime_heap_walk_freed"),
			Emit.mark("runtime_heap_walk_listed"),
			Emit.load(Rax, HeapState.free_blocks_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(HeapState.free_blocks_place, Rax),
			Emit.mark("runtime_heap_walk_freed"),
			Emit.plus(R9, R10),
			Emit.jmp("runtime_heap_walk_block"),
			Emit.mark("runtime_heap_walk_paged"),
			Emit.load(Rax, HeapState.walk_marks_left_place),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("page_marks_left")),
			Emit.mov(R8, R11),
			Emit.jmp("runtime_heap_walk_page"),
			# A large block: its pages, which must lie below the next free one,
			# and asked for more than a page of blocks holds and more than the
			# pages but its last.
			Emit.mark("runtime_heap_walk_large"),
			Emit.load(Rax, HeapState.count_entry(Rcx)),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("large_counted")),
			Emit.load(Rax, Emit.mem(R8, 0)),
			Emit.mov(R10, Rax),
			Emit.shl(R10, 16),
			Emit.shr(R10, 16),
			Emit.plus_imm(R10, 8 + HeapState.page_size - 1),
			Emit.bit_and_imm(R10, 0 - HeapState.page_size),
			Emit.lea(
				R11,
				Emit.mem_index({
					base: R8,
					index: R10,
					displacement: 0,
				}),
			),
			Emit.load(Rcx, HeapState.next_page_place),
			Emit.cmp(R11, Rcx),
			Emit.jcc(A, HeapChecks.bad("large_past_end")),
			Emit.lea(Rdi, Emit.mem(R10, 0 - HeapState.page_size)),
			Emit.cmp_imm(Rdi, HeapState.most_block),
			Emit.jcc(Ae, "runtime_heap_walk_most"),
			Emit.imm(Rdi, HeapState.most_block),
			Emit.mark("runtime_heap_walk_most"),
			Emit.mov(R9, R8),
			Emit.call("runtime_heap_block"),
			Emit.mark("runtime_heap_walk_later"),
			Emit.plus_imm(R8, HeapState.page_size),
			Emit.cmp(R8, R11),
			Emit.jcc(Ae, "runtime_heap_walk_page"),
		],
		HeapState.page_mark_items,
		[
			Emit.cmp_imm(Rdx, HeapState.large_rest),
			Emit.jcc(Ne, HeapChecks.bad("large_rest")),
			Emit.load(Rax, HeapState.pages_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(HeapState.pages_place, Rax),
			Emit.jmp("runtime_heap_walk_later"),
		],
	].join()

	## `runtime_heap_lists`: each class's free list (its offset in `r10`), every
	## block on it below the next free page, its header 0, in a page of its
	## class that is swept (its count 0), at a multiple of its size, and the
	## lists' blocks, counted in `r11` (each listed block in `r9`, each run in
	## `r8`, for a stop's detail), as many as the free blocks the walk saw
	## (never more, so a list that loops stops); then each run of free pages,
	## at a page's start, of at least a page, each page marked 0 in the table,
	## and their pages as many as the free pages the walk saw.
	lists_check_items : List(Assembly.Statement)
	lists_check_items = [
		[
			Emit.mark("runtime_heap_lists"),
			Emit.zero(R11),
			Emit.imm(R10, HeapState.least_class * HeapState.class_bytes),
			Emit.mark("runtime_heap_lists_class"),
			Emit.load(Rsi, HeapState.class_place({ offset: R10, past: 16 })),
			Emit.mark("runtime_heap_lists_block"),
			Emit.test(Rsi, Rsi),
			Emit.jcc(E, "runtime_heap_lists_classed"),
			Emit.mov(R9, Rsi),
			Emit.plus_imm(R11, 1),
			Emit.load(Rax, HeapState.free_blocks_place),
			Emit.cmp(R11, Rax),
			Emit.jcc(A, HeapChecks.bad("list_long")),
			Emit.load(Rax, HeapState.first_page_place),
			Emit.cmp(Rsi, Rax),
			Emit.jcc(B, HeapChecks.bad("list_outside")),
			Emit.load(Rax, HeapState.next_page_place),
			Emit.cmp(Rsi, Rax),
			Emit.jcc(Ae, HeapChecks.bad("list_outside")),
			Emit.load(Rax, Emit.mem(Rsi, 0)),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("list_header")),
		],
		page_number_items(Rcx),
		[
			Emit.byte_load(Rdx, HeapState.table_entry(Rcx)),
			Emit.shl(Rdx, HeapState.class_shift),
			Emit.cmp(Rdx, R10),
			Emit.jcc(Ne, HeapChecks.bad("list_class")),
			Emit.load(Rax, HeapState.count_entry(Rcx)),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("list_unswept")),
			Emit.load(Rax, HeapState.class_place({ offset: R10, past: 8 })),
			Emit.minus_imm(Rax, 1),
			Emit.test(Rax, Rsi),
			Emit.jcc(Ne, HeapChecks.bad("list_aligned")),
			Emit.load(Rsi, Emit.mem(Rsi, 8)),
			Emit.jmp("runtime_heap_lists_block"),
			Emit.mark("runtime_heap_lists_classed"),
			Emit.plus_imm(R10, HeapState.class_bytes),
			Emit.cmp_imm(R10, HeapState.most_class * HeapState.class_bytes),
			Emit.jcc(Be, "runtime_heap_lists_class"),
			Emit.load(Rax, HeapState.free_blocks_place),
			Emit.cmp(R11, Rax),
			Emit.jcc(Ne, HeapChecks.bad("list_count")),
			Emit.zero(R11),
			Emit.load(Rsi, HeapState.runs_place),
			Emit.mark("runtime_heap_lists_run"),
			Emit.test(Rsi, Rsi),
			Emit.jcc(E, "runtime_heap_lists_ran"),
			Emit.mov(R8, Rsi),
			Emit.load(Rax, HeapState.first_page_place),
			Emit.cmp(Rsi, Rax),
			Emit.jcc(B, HeapChecks.bad("run_outside")),
			Emit.load(Rax, HeapState.next_page_place),
			Emit.cmp(Rsi, Rax),
			Emit.jcc(Ae, HeapChecks.bad("run_outside")),
			Emit.mov(Rax, Rsi),
			Emit.bit_and_imm(Rax, HeapState.page_size - 1),
			Emit.jcc(Ne, HeapChecks.bad("run_aligned")),
			Emit.load(R10, Emit.mem(Rsi, 8)),
			Emit.test(R10, R10),
			Emit.jcc(E, HeapChecks.bad("run_empty")),
			Emit.plus(R11, R10),
			Emit.load(Rax, HeapState.free_pages_place),
			Emit.cmp(R11, Rax),
			Emit.jcc(A, HeapChecks.bad("runs_long")),
		],
		page_number_items(Rdx),
		[
			Emit.mark("runtime_heap_lists_page"),
			Emit.byte_load(Rax, HeapState.table_entry(Rdx)),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, HeapChecks.bad("run_page_taken")),
			Emit.plus_imm(Rdx, 1),
			Emit.minus_imm(R10, 1),
			Emit.jcc(Ne, "runtime_heap_lists_page"),
			Emit.load(Rsi, Emit.mem(Rsi, 0)),
			Emit.jmp("runtime_heap_lists_run"),
			Emit.mark("runtime_heap_lists_ran"),
			Emit.load(Rax, HeapState.free_pages_place),
			Emit.cmp(R11, Rax),
			Emit.jcc(Ne, HeapChecks.bad("runs_count")),
			Emit.ret,
		],
	].join()
}

## The page number of the address in `rsi`, in `to`: the free lists' and
## the runs' checks hold their block or run there. It changes `rax`.
page_number_items : X86.Register -> List(Assembly.Statement)
page_number_items = |to| [
	Emit.mov(to, Rsi),
	Emit.load(Rax, HeapState.first_page_place),
	Emit.minus(to, Rax),
	Emit.shr(to, HeapState.page_bits),
]
