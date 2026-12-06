## This module holds the heap's mapping and its state past `r15`, the page
## and size-class geometry they are laid out by, and the start that sets
## them.
##
## `r15` holds the heap's state for the whole run (`state_size` bytes,
## mapped with the rest), laid out as these places say: the next free page,
## the first page, the walk's mode, the walk's counts, the collector's
## counts and its threshold, the free pages' runs, the walk's two places
## for a page not swept yet, the subject of a check that failed (its
## address and what it is), then each size class's next block, block size,
## free list and sweep's cursor, 32 bytes a class, then the page table, one
## byte a page: 0 a page not taken, 3 to 14 a page of blocks of 2 << that
## many bytes, `large_first` a large block's first page and `large_rest`
## each page after it; then the page counts, 8 bytes a page, the blocks the
## last collection marked in a page not swept yet. The pages start at the first multiple
## of 64 KiB past the state; `r14` is the end of the heap, and the mark
## stack lies past it, in the same mapping.
import Assembly
import Emit
import HeapKinds
import X86

HeapState :: [].{

	## The walk's mode, which the start sets from the program's first
	## argument: 0 none, 1 a walk at the exit and at a stop (`heapwalk`), 2
	## a walk and its counts written at the exit (`heapstat`), 3 a collection
	## at every allocation, each followed by a walk, and a walk at the exit
	## and at a stop (`gcalways`, the torture tier's), 4 the same but with a
	## collection each time HeapCollector's sample_bytes more are taken (`gcsample`, the
	## torture tier's for a program too big for a collection at every
	## allocation).
	mode_place : X86.Mem
	mode_place = Emit.mem(R15, 16)

	## The walk's counts, which `HeapWalk.walk` sets: the blocks, the bytes asked,
	## the bytes their blocks hold, and the pages taken.
	blocks_place : X86.Mem
	blocks_place = Emit.mem(R15, 24)

	asked_place : X86.Mem
	asked_place = Emit.mem(R15, 32)

	held_place : X86.Mem
	held_place = Emit.mem(R15, 40)

	pages_place : X86.Mem
	pages_place = Emit.mem(R15, 48)

	## The most pages the heap has reached, free pages among them, and the
	## collections run.
	peak_place : X86.Mem
	peak_place = Emit.mem(R15, 112)

	collections_place : X86.Mem
	collections_place = Emit.mem(R15, 104)

	## The blocks allocated in the whole run, large ones among them.
	allocations_place : X86.Mem
	allocations_place = Emit.mem(R15, 144)

	## The bytes of the heap: the program stops, out of memory, past them.
	## The mapping reserves nothing (`MAP_NORESERVE`), so only the pages a
	## program touches are memory.
	mapped_size : I64
	mapped_size = 0x80000000

	## The bytes mapped: the state and the heap, then the mark stack, 8 bytes
	## for each 16 of the heap, room for a mark of every block.
	mapping_size : I64
	mapping_size = HeapState.mapped_size + HeapState.mapped_size // 2

	## The mapping's last 8 bytes, which the mark stack never reaches (a heap
	## of fewer than `mapped_size` bytes holds fewer than `mapped_size // 16`
	## blocks): js-x86's `guardsflip` mode counts there the side exits'
	## tests its programs make (Lowering's `flip_items`). No other program
	## touches it.
	spare_place : X86.Mem
	spare_place = Emit.mem(R14, HeapState.mapped_size // 2 - 8)

	## The runtime's places past `r13` that the collector reads as roots:
	## all of them before the output buffer (Runtime's `buffer_place`).
	runtime_roots_size : I64
	runtime_roots_size = 96

	## The stack pointer at the program's entry, which the start keeps: the
	## kernel's argument count is there, then the arguments' addresses, 8
	## bytes each.
	entry_stack_place : X86.Mem
	entry_stack_place = HeapState.stack_base_place

	## The heap's start: with `r15` at the state and `r14` at the heap's end,
	## the stack's base kept, the first page placed, each class's block size
	## set, the walk's mode taken from the first argument (`[rsp + 16]`, at
	## the program's entry) and the threshold set. It changes `rax` and

	start_items : List(Assembly.Statement)
	start_items = [
		Emit.store(HeapState.stack_base_place, Rsp),
		Emit.lea(Rax, Emit.mem(R15, state_size + HeapState.page_size - 1)),
		Emit.bit_and_imm(Rax, 0 - HeapState.page_size),
		Emit.store(HeapState.next_page_place, Rax),
		Emit.store(HeapState.first_page_place, Rax),
		Emit.imm(Rax, HeapState.least_block),
		Emit.lea(Rcx, Emit.mem(R15, HeapState.classes_place + 8)),
		Emit.mark("runtime_heap_class_sized"),
		Emit.store(Emit.mem(Rcx, 0), Rax),
		Emit.plus_imm(Rcx, HeapState.class_bytes),
		Emit.plus(Rax, Rax),
		Emit.cmp_imm(Rax, HeapState.most_block),
		Emit.jcc(Be, "runtime_heap_class_sized"),
		# No page is left to sweep before the first collection.
		Emit.imm(Rax, HeapState.swept_all),
		Emit.lea(Rcx, Emit.mem(R15, HeapState.classes_place + 24)),
		Emit.mark("runtime_heap_class_swept"),
		Emit.store(Emit.mem(Rcx, 0), Rax),
		Emit.plus_imm(Rcx, HeapState.class_bytes),
		Emit.lea(Rax, Emit.mem(R15, table_place + 24)),
		Emit.cmp(Rcx, Rax),
		Emit.imm(Rax, HeapState.swept_all),
		Emit.jcc(B, "runtime_heap_class_swept"),
		Emit.load(Rcx, Emit.mem(Rsp, 0)),
		Emit.cmp_imm(Rcx, 2),
		Emit.jcc(B, "runtime_heap_moded"),
		Emit.load(Rcx, Emit.mem(Rsp, 16)),
		Emit.byte_load(Rax, Emit.mem(Rcx, 8)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, "runtime_heap_moded"),
		Emit.load(Rcx, Emit.mem(Rcx, 0)),
		Emit.imm(Rax, word_bits("heapwalk")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_mode_stat"),
		Emit.imm(Rax, 1),
		Emit.store(HeapState.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_stat"),
		Emit.imm(Rax, word_bits("heapstat")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_mode_always"),
		Emit.imm(Rax, 2),
		Emit.store(HeapState.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_always"),
		Emit.imm(Rax, word_bits("gcalways")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_mode_sample"),
		Emit.imm(Rax, HeapState.torture_mode),
		Emit.store(HeapState.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_sample"),
		Emit.imm(Rax, word_bits("gcsample")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_moded"),
		Emit.imm(Rax, HeapState.sampled_mode),
		Emit.store(HeapState.mode_place, Rax),
		Emit.mark("runtime_heap_moded"),
		Emit.call("runtime_gc_threshold"),
	]

	## The class of a block of `asked` bytes, rounded to 8, as the shared path
	## takes it: the highest bit of `asked + 7`, or-ed with 8 so it is at least
	## `least_class`.
	class_of : I64 -> I64
	class_of = |asked| {
		var $class = 0
		var $power = 1
		while $power * 2 <= asked + 7 {
			$power = $power * 2
			$class = $class + 1
		}
		if $class < HeapState.least_class {
			HeapState.least_class
		} else {
			$class
		}
	}

	## The block size of a class: 2 times 2 to its power.
	class_block : I64 -> I64
	class_block = |class| {
		var $block = 2
		for _ in 0..<class {
			$block = $block * 2
		}
		$block
	}

	## The place `past` bytes into `class`'s places in the heap's state.
	known_class_place : { class : I64, past : I64 } -> X86.Mem
	known_class_place = |{ class, past }| Emit.mem(
		R15,
		HeapState.classes_place + HeapState.class_bytes * (class - HeapState.least_class) + past,
	)

	## The modes of the torture tier: a collection at every allocation, and one
	## each time HeapCollector's sample_bytes more are taken.
	torture_mode : I64
	torture_mode = 3

	sampled_mode : I64
	sampled_mode = 4

	## A page's size, and the bits an address within one takes.
	page_size : I64
	page_size = 0x10000

	page_bits : U8
	page_bits = 16

	## The least block and the most a page of blocks holds; past it a block
	## takes pages of its own. A class is named by its block size's highest
	## bit, `least_class` to `most_class`.
	least_block : I64
	least_block = 16

	most_block : I64
	most_block = 32768

	least_class : I64
	least_class = 3

	most_class : I64
	most_class = 14

	## The page table's marks of a large block's pages.
	large_first : I64
	large_first = 0x80

	large_rest : I64
	large_rest = 0x81

	## The state's places past `r15`, as the module's header lays them out,
	## past the walk's (`HeapState.mode_place` to `HeapState.pages_place`): the bytes taken
	## since the last collection with those it found live, the threshold, the
	## live bytes the last collection found, the first free pages' run, the
	## sweep's run being made and its pages, the collections run, the most
	## pages reached, the walk's free blocks and free pages, the stack's base
	## and the blocks allocated.
	next_page_place : X86.Mem
	next_page_place = Emit.mem(R15, 0)

	first_page_place : X86.Mem
	first_page_place = Emit.mem(R15, 8)

	in_use_place : X86.Mem
	in_use_place = Emit.mem(R15, 56)

	threshold_place : X86.Mem
	threshold_place = Emit.mem(R15, 64)

	live_place : X86.Mem
	live_place = Emit.mem(R15, 72)

	runs_offset : I64
	runs_offset = 80

	runs_place : X86.Mem
	runs_place = Emit.mem(R15, HeapState.runs_offset)

	run_start_place : X86.Mem
	run_start_place = Emit.mem(R15, 88)

	run_pages_place : X86.Mem
	run_pages_place = Emit.mem(R15, 96)

	free_blocks_place : X86.Mem
	free_blocks_place = Emit.mem(R15, 120)

	free_pages_place : X86.Mem
	free_pages_place = Emit.mem(R15, 128)

	stack_base_place : X86.Mem
	stack_base_place = Emit.mem(R15, 136)

	## The walk's two places for a page of blocks not swept yet: its count of
	## marked blocks, and how many of them the walk has still to meet.
	walk_unswept_place : X86.Mem
	walk_unswept_place = Emit.mem(R15, 152)

	walk_marks_left_place : X86.Mem
	walk_marks_left_place = Emit.mem(R15, 160)

	## The subject of a heap check that failed, for the stop's detail: its
	## address, and what it is (HeapDetail's subject_code: 0 none, a block or a page).
	subject_place : X86.Mem
	subject_place = Emit.mem(R15, 168)

	subject_kind_place : X86.Mem
	subject_kind_place = Emit.mem(R15, 176)

	## Each class's 32 bytes: its next block (0), its block size (8), its free
	## list's first block (16) and its sweep's cursor (24), the number of the
	## page the lazy sweep looks at next for a page of the class not swept yet,
	## or `swept_all` once it has found none left.
	classes_place : I64
	classes_place = 184

	## The sweep's cursor of a class that has no page left to sweep: past every
	## page the heap could hold.
	swept_all : I64
	swept_all = table_size

	class_bytes : I64
	class_bytes = 32

	class_shift : U8
	class_shift = 5

	class_count : I64
	class_count = HeapState.most_class - HeapState.least_class + 1

	## The count of the page whose number is in `index`.
	count_entry : X86.Register -> X86.Mem
	count_entry = |index| Based({
		base: R15,
		index: Scaled({ reg: index, scale: Times8 }),
		displacement: counts_place.to_i32_wrap(),
	})

	## The place of a class's next block, the class's offset (its highest bit
	## times 32) in `offset`; its block size is 8 bytes on, its free list 16.
	class_place : { offset : X86.Register, past : I64 } -> X86.Mem
	class_place = |{ offset, past }| Emit.mem_index({
		base: R15,
		index: offset,
		displacement: HeapState.classes_place
			- HeapState.class_bytes * HeapState.least_class
			+ past,
	})

	## The page table's byte of the page whose number is in `index`.
	table_entry : X86.Register -> X86.Mem
	table_entry = |index| Emit.mem_index({ base: R15, index, displacement: table_place })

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

	## A list's items, last first.
	backwards : List(a) -> List(a)
	backwards = |list| {
		var $out = []
		for item in list {
			$out = [item].concat($out)
		}
		$out
	}
}

table_place : I64
table_place = HeapState.classes_place + HeapState.class_bytes * HeapState.class_count

## The page table's room: one byte for each page the heap could hold.
table_size : I64
table_size = HeapState.mapped_size // HeapState.page_size

## The page counts' room: 8 bytes for each page the heap could hold, the
## marked blocks the last collection found in the page and the lazy sweep
## has yet to sweep (0 once the page is swept, and for any page but a page
## of blocks).
counts_place : I64
counts_place = table_place + table_size

state_size : I64
state_size = counts_place + table_size * 8

## The eight bytes of a word of 8 letters as a little-endian integer.
word_bits : Str -> I64
word_bits = |word| {
	var $last_first = []
	for byte in word.to_utf8() {
		$last_first = [byte].concat($last_first)
	}
	var $bits = 0
	for byte in $last_first {
		$bits = $bits * 256 + byte.to_i64()
	}
	$bits
}

## An empty block takes the least class's 16 bytes.
expect HeapState.class_block(HeapState.class_of(0)) == 16

## A block of 8 bytes and its header fit the least class.
expect HeapState.class_block(HeapState.class_of(8)) == 16

## 16 bytes and a header need the next class, 32.
expect HeapState.class_block(HeapState.class_of(16)) == 32

## 56 bytes and a header fill a class of 64 exactly.
expect HeapState.class_block(HeapState.class_of(56)) == 64

## A new object's 104 bytes and its header take a class of 128.
expect HeapState.class_block(HeapState.class_of(104)) == 128

## The biggest block a page of blocks holds is in the most class.
expect HeapState.class_of(32760) == HeapState.most_class

## A block past it is in no class of a page: the shared path takes it.
expect HeapState.class_of(32768) == HeapState.most_class + 1

## A mode's word is its text's 8 bytes, the first the lowest.
expect word_bits("heapwalk") == 0x6b6c617770616568

## The state's places fit before the first page's room, and every
## displacement past `r15` fits 32 bits.
expect state_size == 184 + 32 * 12 + 32768 + 32768 * 8

## A header's bytes asked lie below its mark: the heap holds no block of
## 2^47 bytes.
expect HeapState.mapped_size < HeapKinds.mark_bit
