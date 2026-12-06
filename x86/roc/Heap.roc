## This module holds the heap's allocator, and the heap's routines and
## texts as the runtime lays them down. x86/COLLECTOR.md is the collector's
## design. The heap's other parts, each a module:
##
## - HeapKinds: the block kinds, each one's facts, and the header's bits.
## - HeapElementKinds: an array's element kind and the code that keeps it
##   true.
## - HeapState: the mapping, the state past `r15`, the page and class
##   geometry it is laid out by, and the start.
## - HeapPages: taking pages, and the block an address falls in.
## - HeapCollector: when a collection runs, and its mark.
## - HeapSweep: the sweep, the lazy sweep and the finish of the last one.
## - HeapWalk: the heap walk, page by page, then the free lists and runs.
## - HeapBlockCheck: the walk's check of one block.
## - HeapChecks: each check that can stop the program, its text and stop.
## - HeapDetail: the detail a check's stop writes.
##
## **THE HEAP IS 64 KiB PAGES, EACH OF ONE BLOCK SIZE.** A block is 16, 32,
## 64 ... up to 32768 bytes, a power of two, so a page holds 4096 to 2 of
## them and a block starts at an address that is a multiple of its size. A
## block bigger than 32768 bytes takes whole pages of its own, as many as
## it needs, its block starting at its first page. Every block starts with
## its **header**, 8 bytes: its kind's code (`HeapKinds.kind_layout`'s, 1 to the
## number of kinds `HeapKinds.kinds` lists) in the top 16 bits, the collector's
## mark in bit 47 (set from a collection's mark until its page is swept),
## and the bytes asked for, rounded up to 8, in the low 47. What the
## allocator answers is the address past the header, so a string's length
## is at the answer, as before, and its header 8 bytes below it. **A block
## not taken has the header 0**, its free list's link 8 bytes in, and past
## that whatever it held when it died: **a block is zeroed when it is handed
## out**, its bytes asked alone, so a block the allocator answers is all 0.
## A page a class takes has the header of each of its blocks cleared then,
## since a free page is left as it was.
##
## The allocator takes the head of its size class's free list, else sweeps
## the class's next page not swept yet onto it, else the next block of the
## class's page, a bump; a class whose page is full (or that has none) takes
## a free page. Each kind has its own entry
## (`Heap.allocate`), which puts the kind's header bits in `rax` before the
## shared path. Pages are taken from the free pages' runs, first fit, before
## the heap's end is bumped.
import Assembly
import Emit
import HeapBlockCheck
import HeapChecks
import HeapCollector
import HeapDetail
import HeapElementKinds
import HeapKinds
import HeapPages
import HeapState
import HeapSweep
import HeapWalk

Heap :: [].{

	## The routine that takes `rdi` bytes of the heap for a block of `kind`,
	## the address past its header in `rax`, the bytes asked all 0. It
	## changes `rax` and `rdi` alone, and may collect.
	allocate : HeapKinds.BlockKind -> Str
	allocate = |kind| "runtime_allocate_${HeapKinds.kind_word(kind)}"

	## The statements that take `size` bytes of the heap for a block of
	## `kind`, as a call of `Heap.allocate(kind)` with `rdi` holding `size`
	## does, the address past the header in `rax`, for a site whose size is
	## known before the program runs. The block's class and its header are
	## chosen here, so the usual way is in line: the bytes counted against
	## the threshold, then the class's free list popped or its page bumped,
	## the bytes asked zeroed, and the header and the count of allocations
	## written, as the shared path writes them. A block past the threshold
	## (always, in the torture tier, whose threshold is 0), or a class whose
	## page is full or that has none, calls the shared path, which counts it
	## from the start; so does a block too big for a page of blocks. `label`
	## starts their labels' names. They change `rax` and `rdi` alone, as the
	## call does, and may collect.
	allocate_known_items : {
		kind : HeapKinds.BlockKind,
		size : I64,
		label : Str,
	} -> List(Assembly.Statement)
	allocate_known_items = |{ kind, size, label }|
		Heap.allocate_known_written_items({ kind, size, label, written: 0 })

	## `allocate_known_items`, for a site that writes the block's first
	## `written` words itself before anything can collect: those are not
	## zeroed. A new object's record writes its five words of counts and
	## addresses (Runtime's new object routine).
	allocate_known_written_items : {
		kind : HeapKinds.BlockKind,
		size : I64,
		label : Str,
		written : I64,
	} -> List(Assembly.Statement)
	allocate_known_written_items = |{ kind, size, label, written }| {
		asked = (size + HeapKinds.kind_layout(kind).kept + 7) // 8 * 8
		class = HeapState.class_of(asked)
		block = HeapState.class_block(class)
		slow = "${label}_alloc_shared"
		bump = "${label}_alloc_bump"
		header = "${label}_alloc_header"
		done = "${label}_alloc_done"
		called = [Emit.imm(Rdi, size), Emit.call(Heap.allocate(kind))]
		if class > HeapState.most_class {
			called
		} else {
			next_place = HeapState.known_class_place({ class, past: 0 })
			free_place = HeapState.known_class_place({ class, past: 16 })
			[
				Emit.mark("${label}_alloc"),
				Emit.load(Rax, HeapState.in_use_place),
				Emit.plus_imm(Rax, block),
				Emit.load(Rdi, HeapState.threshold_place),
				Emit.cmp(Rax, Rdi),
				Emit.jcc(A, slow),
				Emit.load(Rdi, free_place),
				Emit.test(Rdi, Rdi),
				Emit.jcc(E, bump),
				Emit.store(HeapState.in_use_place, Rax),
				Emit.load(Rax, Emit.mem(Rdi, 8)),
				Emit.store(free_place, Rax),
				Emit.jmp(header),
				# The page is full, or the class has none, when its next block
				# lies at a page's start: its low 16 bits are 0.
				Emit.mark(bump),
				Emit.load(Rdi, next_place),
				Emit.shl(Rdi, 64 - HeapState.page_bits),
				Emit.jcc(E, slow),
				Emit.store(HeapState.in_use_place, Rax),
				Emit.load(Rdi, next_place),
				Emit.lea(Rax, Emit.mem(Rdi, block)),
				Emit.store(next_place, Rax),
				# The block's bytes asked are zeroed as it is handed out: a
				# block swept lazily still holds what it held when it died.
				Emit.mark(header),
				Emit.zero(Rax),
			]
				.concat(zeroed_words_items({ from: written, words: asked // 8 }))
				.concat([
					Emit.load(Rax, HeapState.allocations_place),
					Emit.plus_imm(Rax, 1),
					Emit.store(HeapState.allocations_place, Rax),
					Emit.imm(Rax, HeapKinds.kind_code(kind) * HeapKinds.kind_place + asked),
					Emit.store(Emit.mem(Rdi, 0), Rax),
					Emit.lea(Rax, Emit.mem(Rdi, 8)),
					Emit.jmp(done),
					Emit.mark(slow),
				])
				.concat(called)
				.append(Emit.mark(done))
		}
	}

	## Where the allocator goes when it is asked for more bytes than the heap
	## holds, before the size can reach the header's kind (`kind_place`).
	too_big : Str
	too_big = "runtime_too_big"

	## The texts the heap's checks and their detail write, each its label
	## and its text, which RuntimeTexts lays down.
	texts : List((Str, Str))
	texts = {
		checked = HeapChecks.heap_checks.map(
			|{ name, text, subject: _ }| (HeapChecks.check_text(name), "x86: ${text}"),
		)
		named = HeapKinds.kinds.map(
			|kind| (HeapDetail.kind_text(kind), "kind ${HeapKinds.kind_word(kind)}"),
		)
		[checked, named, HeapDetail.detail_texts].join()
	}

	## `rcx`.

	## Every routine of the heap's: the kinds' entries, the allocator, the
	## block start, the collector and the walk.
	items : List(Assembly.Statement)
	items = [
		entry_items,
		HeapElementKinds.keep_item_kind_items,
		HeapElementKinds.find_element_kind_items,
		allocate_items,
		HeapPages.take_pages_items,
		HeapCollector.threshold_items,
		HeapPages.block_start_items,
		HeapCollector.collect_items,
		HeapCollector.consider_items,
		HeapSweep.finish_items,
		HeapSweep.sweep_items,
		HeapSweep.lazy_sweep_items,
		HeapWalk.walk_items,
		HeapWalk.lists_check_items,
		HeapBlockCheck.block_check_items,
		HeapChecks.checks_items,
		HeapDetail.subject_stops_items,
		HeapDetail.detail_items,
	].join()
}

## The stores of `rax`, which holds 0, to the words from `from` up to
## `words` past the header of the block whose header is at `rdi`.
zeroed_words_items : { from : I64, words : I64 } -> List(Assembly.Statement)
zeroed_words_items = |{ from, words }| {
	var $out = []
	for word in from..<words {
		$out = $out.append(Emit.store(Emit.mem(Rdi, 8 + 8 * word), Rax))
	}
	$out
}

## Each kind's entry: the bytes it keeps past those asked
## (`HeapKinds.kind_layout`'s `kept`) added, its header bits in `rax`, then the shared path.
entry_items : List(Assembly.Statement)
entry_items = {
	var $out = []
	for kind in HeapKinds.kinds {
		kept = HeapKinds.kind_layout(kind).kept
		$out = $out.concat([Emit.mark(Heap.allocate(kind))])
		if kept > 0 {
			$out = $out.append(Emit.plus_imm(Rdi, kept))
		}
		$out = $out.concat([
			Emit.imm(Rax, HeapKinds.kind_code(kind) * HeapKinds.kind_place),
			Emit.jmp("runtime_allocate_kind"),
		])
	}
	$out
}

## The allocator: `rdi` rounded up to 8, the header that and the kind in
## `rax` make, and the class whose block holds them both (the highest bit
## of `rdi + 7`, at least 3). The block's bytes are counted as taken, and
## past the threshold the heap is collected first. The class's free list's
## first block is taken; with none, the class's next page not swept yet is
## swept onto the list (unless its sweep's cursor says none is left); else
## its next block, unless that lies at a page's start, which says its page
## is full or it has none: then a page is taken first, and each of its
## blocks' headers cleared. A block past the most a page of blocks holds
## takes pages of its own. The header is written and the bytes asked zeroed.
## An ask of more than the heap's bytes stops the program (`Heap.too_big`)
## before it is rounded, so its high bits never reach the mark or the kind.
## It keeps every register but `rax` and `rdi`.
allocate_items : List(Assembly.Statement)
allocate_items = [
	Emit.mark("runtime_allocate_kind"),
	Emit.save(Rcx),
	Emit.save(Rdx),
	Emit.load(Rdx, HeapState.allocations_place),
	Emit.plus_imm(Rdx, 1),
	Emit.store(HeapState.allocations_place, Rdx),
	Emit.imm(Rdx, HeapState.mapped_size),
	Emit.cmp(Rdi, Rdx),
	Emit.jcc(Ae, Heap.too_big),
	Emit.plus_imm(Rdi, 7),
	Emit.bit_and_imm(Rdi, -8),
	Emit.lea(Rcx, Emit.mem(Rdi, 7)),
	Instruction(
		AluImm({
			operation: Or,
			to: Rcx,
			value: 8,
		}),
	),
	Instruction(Bsr({ to: Rcx, from: Rcx })),
	Emit.bit_or(Rdi, Rax),
	Emit.cmp_imm(Rcx, HeapState.most_class),
	Emit.jcc(A, "runtime_allocate_large"),
	Emit.shl(Rcx, HeapState.class_shift),
	Emit.load(Rax, HeapState.in_use_place),
	Emit.load(Rdx, HeapState.class_place({ offset: Rcx, past: 8 })),
	Emit.plus(Rax, Rdx),
	Emit.store(HeapState.in_use_place, Rax),
	Emit.load(Rdx, HeapState.threshold_place),
	Emit.cmp(Rax, Rdx),
	Emit.jcc(A, "runtime_allocate_collect"),
	Emit.mark("runtime_allocate_small"),
	Emit.load(Rax, HeapState.class_place({ offset: Rcx, past: 16 })),
	Emit.test(Rax, Rax),
	Emit.jcc(E, "runtime_allocate_sweep"),
	Emit.mark("runtime_allocate_pop"),
	Emit.load(Rdx, Emit.mem(Rax, 8)),
	Emit.store(HeapState.class_place({ offset: Rcx, past: 16 }), Rdx),
	Emit.jmp("runtime_allocate_header"),
	# The free list is empty: the class's next page not swept yet, if it
	# has one, is swept for it.
	Emit.mark("runtime_allocate_sweep"),
	Emit.load(Rdx, HeapState.class_place({ offset: Rcx, past: 24 })),
	Emit.cmp_imm(Rdx, HeapState.swept_all),
	Emit.jcc(E, "runtime_allocate_bump"),
	Emit.call(HeapSweep.lazy_sweep),
	Emit.test(Rax, Rax),
	Emit.jcc(Ne, "runtime_allocate_pop"),
	Emit.mark("runtime_allocate_bump"),
	Emit.load(Rax, HeapState.class_place({ offset: Rcx, past: 0 })),
	Emit.mov(Rdx, Rax),
	Emit.bit_and_imm(Rdx, HeapState.page_size - 1),
	Emit.jcc(E, "runtime_allocate_page"),
	Emit.mark("runtime_allocate_block"),
	Emit.load(Rdx, HeapState.class_place({ offset: Rcx, past: 8 })),
	Emit.plus(Rdx, Rax),
	Emit.store(HeapState.class_place({ offset: Rcx, past: 0 }), Rdx),
	# The header written, then the bytes asked zeroed, last first: a block
	# swept lazily still holds what it held when it died.
	Emit.mark("runtime_allocate_header"),
	Emit.store(Emit.mem(Rax, 0), Rdi),
	Emit.mov(Rdx, Rdi),
	Emit.shl(Rdx, 16),
	Emit.shr(Rdx, 16),
	Emit.jcc(E, "runtime_allocate_zeroed"),
	Emit.zero(Rcx),
	Emit.mark("runtime_allocate_zero"),
	Emit.store(
		Emit.mem_index({
			base: Rax,
			index: Rdx,
			displacement: 0,
		}),
		Rcx,
	),
	Emit.minus_imm(Rdx, 8),
	Emit.jcc(Ne, "runtime_allocate_zero"),
	Emit.mark("runtime_allocate_zeroed"),
	Emit.plus_imm(Rax, 8),
	Emit.restore(Rdx),
	Emit.restore(Rcx),
	Emit.ret,
	Emit.mark("runtime_allocate_collect"),
	Emit.call(HeapCollector.collect),
	Emit.jmp("runtime_allocate_small"),
	# A page for the class whose offset is in `rcx`, marked in the table
	# with the class's bit.
	Emit.mark("runtime_allocate_page"),
	Emit.imm(Rax, 1),
	Emit.call("runtime_take_pages"),
	Emit.save(Rsi),
	Emit.mov(Rsi, Rax),
	Emit.load(Rdx, HeapState.first_page_place),
	Emit.minus(Rsi, Rdx),
	Emit.shr(Rsi, HeapState.page_bits),
	Emit.mov(Rdx, Rcx),
	Emit.shr(Rdx, HeapState.class_shift),
	Emit.byte_store(HeapState.table_entry(Rsi), Dl),
	# A page taken may hold what it held before it was freed, so the header
	# of each of its blocks, at the class's stride, is cleared, last first:
	# a block not taken yet must read as none to `HeapPages.block_start`.
	Emit.load(Rdx, HeapState.class_place({ offset: Rcx, past: 8 })),
	Emit.lea(Rsi, Emit.mem(Rax, HeapState.page_size)),
	Emit.save(Rdi),
	Emit.zero(Rdi),
	Emit.mark("runtime_allocate_page_clear"),
	Emit.minus(Rsi, Rdx),
	Emit.store(Emit.mem(Rsi, 0), Rdi),
	Emit.cmp(Rsi, Rax),
	Emit.jcc(Ne, "runtime_allocate_page_clear"),
	Emit.restore(Rdi),
	Emit.restore(Rsi),
	Emit.jmp("runtime_allocate_block"),
	# A large block: the pages its header and its bytes fill, counted as
	# taken, the first marked `large_first` and the rest `large_rest`; `rsi`
	# holds their bytes, then the block.
	Emit.mark("runtime_allocate_large"),
	Emit.save(Rsi),
	Emit.mov(Rsi, Rdi),
	Emit.shl(Rsi, 16),
	Emit.shr(Rsi, 16),
	Emit.plus_imm(Rsi, 8 + HeapState.page_size - 1),
	Emit.bit_and_imm(Rsi, 0 - HeapState.page_size),
	Emit.load(Rax, HeapState.in_use_place),
	Emit.plus(Rax, Rsi),
	Emit.store(HeapState.in_use_place, Rax),
	Emit.load(Rdx, HeapState.threshold_place),
	Emit.cmp(Rax, Rdx),
	Emit.jcc(Be, "runtime_allocate_large_go"),
	Emit.call(HeapCollector.collect),
	Emit.mark("runtime_allocate_large_go"),
	Emit.mov(Rax, Rsi),
	Emit.shr(Rax, HeapState.page_bits),
	Emit.call("runtime_take_pages"),
	Emit.store(Emit.mem(Rax, 0), Rdi),
	Emit.mov(Rcx, Rsi),
	Emit.shr(Rcx, HeapState.page_bits),
	Emit.mov(Rsi, Rax),
	Emit.load(Rdx, HeapState.first_page_place),
	Emit.minus(Rax, Rdx),
	Emit.shr(Rax, HeapState.page_bits),
	Emit.imm(Rdx, HeapState.large_first),
	Emit.byte_store(HeapState.table_entry(Rax), Dl),
	Emit.imm(Rdx, HeapState.large_rest),
	Emit.mark("runtime_allocate_large_page"),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(E, "runtime_allocate_large_done"),
	Emit.plus_imm(Rax, 1),
	Emit.byte_store(HeapState.table_entry(Rax), Dl),
	Emit.jmp("runtime_allocate_large_page"),
	# Its bytes asked zeroed, last first: its pages may hold what they held
	# before they were freed.
	Emit.mark("runtime_allocate_large_done"),
	Emit.mov(Rdx, Rdi),
	Emit.shl(Rdx, 16),
	Emit.shr(Rdx, 16),
	Emit.zero(Rcx),
	Emit.mark("runtime_allocate_large_zero"),
	Emit.store(
		Emit.mem_index({
			base: Rsi,
			index: Rdx,
			displacement: 0,
		}),
		Rcx,
	),
	Emit.minus_imm(Rdx, 8),
	Emit.jcc(Ne, "runtime_allocate_large_zero"),
	Emit.lea(Rax, Emit.mem(Rsi, 8)),
	Emit.restore(Rsi),
	Emit.restore(Rdx),
	Emit.restore(Rcx),
	Emit.ret,
]
