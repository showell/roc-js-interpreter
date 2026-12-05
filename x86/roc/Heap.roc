## This module holds the heap and its collector: the pages, the allocator,
## the header every block carries, the mark and the sweep, and the heap walk
## that checks every header and every free list. x86/COLLECTOR.md is the
## collector's design.
##
## **THE HEAP IS 64 KiB PAGES, EACH OF ONE BLOCK SIZE.** A block is 16, 32,
## 64 ... up to 32768 bytes, a power of two, so a page holds 4096 to 2 of
## them and a block starts at an address that is a multiple of its size. A
## block bigger than 32768 bytes takes whole pages of its own, as many as
## it needs, its block starting at its first page. Every block starts with
## its **header**, 8 bytes: its kind's code (`kind_layout`'s, 1 to the
## number of kinds `Heap.kinds` lists) in the top 16 bits, the collector's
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
## **AN ARRAY'S HEADER SAYS WHAT ITS ITEMS ARE** (`Heap.ElementKind`): its
## record's block is an `Int32Array` (every item a double holding a whole
## number from -2^31 to 2^31 - 1, never -0), a `NumbersArray` (every item a
## double) or an `Array` (any values). The items stay NaN-boxed values
## whichever it is, so every routine reads them as it would any array's. A
## kind only falls, from Int32 to Numbers to Values, and every store keeps
## it true (`Heap.kind_kept_items`, `Heap.keep_item_kind`): a store of a
## number that isn't such a whole number lowers Int32 to Numbers, and a
## store of anything but a number lowers either to Values. The kind's code
## fits the header's byte 6, so a lowering is one byte stored. The heap
## walk holds every Int32 and Numbers array's items to its kind.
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
##
## **AN INTERIOR POINTER FINDS ITS BLOCK BY ARITHMETIC** (`Heap.block_start`,
## for the collector's conservative scan): its page is its offset from the
## first page shifted right 16, and the page table names the page's block
## size, so the block's header is the address and-ed with minus the block
## size. A large block's later page walks back the table to its first.
##
## The allocator takes the head of its size class's free list, else sweeps
## the class's next page not swept yet onto it, else the next block of the
## class's page, a bump; a class whose page is full (or that has none) takes
## a free page. Each kind has its own entry
## (`Heap.allocate`), which puts the kind's header bits in `rax` before the
## shared path. Pages are taken from the free pages' runs, first fit, before
## the heap's end is bumped.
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
##   runtime's places past `r13` (`Heap.runtime_roots_size` bytes: the
##   timers' list is the one that holds a block). A word is a possible
##   pointer as it is, or with its tag cleared when its top 16 bits are a
##   pointer's tag (0xFFFA and up); `Heap.block_start` finds its block, or
##   none.
## - **The mark is the header's bit 47**, beside the kind and the size a
##   trace reads anyway, and the sweep, which reads every header, clears it.
##   A block marked is counted in its page's count. A block marked for the
##   first time goes on the mark stack, past `r14`, unless its kind holds no
##   pointer; the stack has room for every block the heap could hold, so it
##   never overflows, and no trace recurses.
## - **A block is traced by its kind** (`kind_layout`'s `Trace`): its
##   pointer words, then every word of its bytes asked from the first of its
##   values on, each a possible pointer, as a root is. A string and a table
##   hold none.
## - **The sweep is lazy.** After the mark, each class's free list and its
##   bump page are dropped, and the pages are read by their counts alone: a
##   page of blocks with none marked becomes a free page, as it is, and so
##   do a large block's pages when it is not marked; a page with a block
##   marked is left, to be swept when its class next needs a block
##   (`lazy_sweep_items`): its marks cleared, every other block's header
##   zeroed and put on the class's free list. Free pages next to each other
##   make one run, and a run at the heap's end gives its pages back to the
##   bump. A collection first finishes the sweep the last one left
##   (`finish_items`), so its mark meets no mark and no dead block.
import Assembly
import Boxing
import Emit
import RuntimeBuilders
import X86

Heap :: [].{

	## What a block holds, so a collector can trace it and the heap walk can
	## check it. Every allocation names one.
	BlockKind := [
		# Its length in 8 bytes, then its bytes, then its hash's word
		# (`Runtime.text_hash_place`), which its entry adds to the bytes
		# asked; no pointer.
		String,
		# An array's record: its length, its capacity and its items' address,
		# then room for its first items, the address pointing past the record.
		Array,
		# An array's items, each a value, once they outgrow the record.
		Items,
		# A plain object's record: its count, its capacity, its entries'
		# address, its table's address and the count the table covers, then
		# room for its first entries, the address pointing past the record.
		Object,
		# An object's entries, 16 bytes each: a key's address and a value.
		Entries,
		# An object's or a Map's or a Set's hash table: its mask, then places;
		# no pointer.
		Table,
		# A closure record: two distances, the count of captures, then each
		# capture's cell's address.
		Closure,
		# A captured variable's cell: one value.
		Cell,
		# A Map's or a Set's record: what it is, its size, the entries used,
		# their room and their address, its table's address and the count the
		# table covers, then room for its first entries.
		Collection,
		# A Map's or a Set's entries, 16 bytes each: a key and a value.
		CollectionEntries,
		# An iterator: what it says it is, what it walks, its place and what
		# it gives.
		Iterator,
		# A timer: what it says it is, its time, its callback and the rest
		# `Timers` lays out.
		Timer,
		# A routine's list of strings' addresses, raw, as `join` and
		# console.log keep the texts they put together.
		Texts,
		# An array's record, as `Array`'s, whose items are all numbers.
		NumbersArray,
		# An array's record, as `Array`'s, whose items are all whole numbers
		# of 32 bits.
		Int32Array,
	]

	## Every kind, in the order of their codes.
	kinds : List(Heap.BlockKind)
	kinds = [
		String,
		Array,
		Items,
		Object,
		Entries,
		Table,
		Closure,
		Cell,
		Collection,
		CollectionEntries,
		Iterator,
		Timer,
		Texts,
		NumbersArray,
		Int32Array,
	]

	## A kind's code in a header's top 16 bits (`kind_layout`'s).
	kind_code : Heap.BlockKind -> I64
	kind_code = |kind| kind_layout(kind).code

	## What every item of an array holds, as its record's header says (the
	## module's header): its codes fall as the kind does, Int32 the highest.
	ElementKind := [Int32, Numbers, Values]

	## The code of an element kind's block kind, which its header holds.
	element_code : Heap.ElementKind -> I64
	element_code = |element|
		match element {
			Int32 => Heap.kind_code(Int32Array)
			Numbers => Heap.kind_code(NumbersArray)
			Values => Heap.kind_code(Array)
		}

	## The header's byte that holds the element kind's code, of the array
	## whose record's address is in `rdi` (the header's byte 6, which holds a
	## kind's code below 256 whole). Every routine and store that keeps the
	## kind has the record there.
	element_kind_place : X86.Mem
	element_kind_place = Emit.mem(Rdi, -2)

	## What an item stored in an array is known to be before the program
	## runs, which decides the code that keeps the array's element kind true:
	## `InKind`, an item every element kind holds (an `Integer` within 32
	## bits); `Number`, a double; `Value`, any value; `NotNumber`, a value
	## known to be no number.
	ItemStored : [InKind, Number, Value, NotNumber]

	## The statements that keep the element kind of the array whose record's
	## address is in `rdi` true of the item whose bits are in `bits`, stored
	## or about to be, known to be `stored`: they lower the kind where the
	## item doesn't fit it. `label` starts their labels' names. They change
	## `rcx`, `rdx`, `xmm0` and `xmm1`, so `bits` may be neither `rcx` nor
	## `rdx`.
	kind_kept_items : {
		bits : X86.Register,
		stored : Heap.ItemStored,
		label : Str,
	} -> List(Assembly.Statement)
	kind_kept_items = |{ bits, stored, label }| {
		place = Heap.element_kind_place
		kept = "${label}_kind_kept"
		lowered = "${label}_kind_lowered"
		not_int32 = "${label}_kind_not_int32"
		to_values = "${label}_kind_values"
		# A whole number of 32 bits, not -0, which every kind holds: the
		# double made back from its 32-bit integer has its bits (a value that
		# is no number is a NaN to `cvttsd2si`, as `X86.Cvttsd2si32` says).
		int32_tested = [
			Emit.to_xmm(Xmm0, bits),
			Instruction(Cvttsd2si32({ to: Rcx, from: Xmm0 })),
			Instruction(Cvtsi2sd32({ to: Xmm1, from: Rcx })),
			Instruction(MovqFromXmm({ to: Rdx, from: Xmm1 })),
			Emit.cmp(Rdx, bits),
			Emit.jcc(E, kept),
			Emit.mark(not_int32),
		]
		match stored {
			InKind => []
			NotNumber => [Emit.imm(Rdx, Heap.element_code(Values)), Emit.byte_store(place, Dl)]
			Number =>
				[
					Emit.byte_load(Rdx, place),
					Emit.cmp_imm(Rdx, Heap.element_code(Int32)),
					Emit.jcc(Ne, kept),
				]
					.concat(int32_tested)
					.concat([
						Emit.imm(Rdx, Heap.element_code(Numbers)),
						Emit.byte_store(place, Dl),
						Emit.mark(kept),
					])
			# An Int32 item fits any kind, so it is tested first, with no load
			# of the header: a whole number, the commonest item the SAT race
			# stores, takes 6 instructions. Then Values holds any item, a
			# number keeps Numbers or lowers Int32 to it, and any other value
			# lowers either to Values.
			Value =>
				int32_tested
					.concat([
						Emit.byte_load(Rdx, place),
						Emit.cmp_imm(Rdx, Heap.element_code(Values)),
						Emit.jcc(E, kept),
						Emit.mov(Rcx, bits),
						Emit.shr(Rcx, Boxing.tag_shift),
						Emit.cmp_imm(Rcx, Boxing.first_tag),
						Emit.jcc(Ae, to_values),
						Emit.cmp_imm(Rdx, Heap.element_code(Numbers)),
						Emit.jcc(E, kept),
						Emit.imm(Rdx, Heap.element_code(Numbers)),
						Emit.jmp(lowered),
						Emit.mark(to_values),
						Emit.imm(Rdx, Heap.element_code(Values)),
						Emit.mark(lowered),
						Emit.byte_store(place, Dl),
						Emit.mark(kept),
					])
		}
	}

	## The routine that keeps the element kind of the array whose record's
	## address is in `rdi` true of the value in `rsi`, as
	## `Heap.kind_kept_items` does. It keeps every register.
	keep_item_kind : Str
	keep_item_kind = "runtime_keep_item_kind"

	## The routine that gives the array whose boxed bits are in `rax`, its
	## items just made, the element kind they hold: Int32 when each is a whole
	## number of 32 bits, else Numbers when each is a number, else Values. It
	## keeps `rax`, and changes `rcx`, `rdx`, `rsi`, `rdi`, `r8`, `r9`, `xmm0`
	## and `xmm1`.
	find_element_kind : Str
	find_element_kind = "runtime_find_element_kind"

	## The routine that takes `rdi` bytes of the heap for a block of `kind`,
	## the address past its header in `rax`, the bytes asked all 0. It
	## changes `rax` and `rdi` alone, and may collect.
	allocate : Heap.BlockKind -> Str
	allocate = |kind| "runtime_allocate_${kind_word(kind)}"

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
		kind : Heap.BlockKind,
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
		kind : Heap.BlockKind,
		size : I64,
		label : Str,
		written : I64,
	} -> List(Assembly.Statement)
	allocate_known_written_items = |{ kind, size, label, written }| {
		asked = (size + kind_layout(kind).kept + 7) // 8 * 8
		class = class_of(asked)
		block = class_block(class)
		slow = "${label}_alloc_shared"
		bump = "${label}_alloc_bump"
		header = "${label}_alloc_header"
		done = "${label}_alloc_done"
		called = [Emit.imm(Rdi, size), Emit.call(Heap.allocate(kind))]
		if class > most_class {
			called
		} else {
			next_place = known_class_place({ class, past: 0 })
			free_place = known_class_place({ class, past: 16 })
			[
				Emit.mark("${label}_alloc"),
				Emit.load(Rax, in_use_place),
				Emit.plus_imm(Rax, block),
				Emit.load(Rdi, threshold_place),
				Emit.cmp(Rax, Rdi),
				Emit.jcc(A, slow),
				Emit.load(Rdi, free_place),
				Emit.test(Rdi, Rdi),
				Emit.jcc(E, bump),
				Emit.store(in_use_place, Rax),
				Emit.load(Rax, Emit.mem(Rdi, 8)),
				Emit.store(free_place, Rax),
				Emit.jmp(header),
				# The page is full, or the class has none, when its next block
				# lies at a page's start: its low 16 bits are 0.
				Emit.mark(bump),
				Emit.load(Rdi, next_place),
				Emit.shl(Rdi, 64 - page_bits),
				Emit.jcc(E, slow),
				Emit.store(in_use_place, Rax),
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
					Emit.load(Rax, Heap.allocations_place),
					Emit.plus_imm(Rax, 1),
					Emit.store(Heap.allocations_place, Rax),
					Emit.imm(Rax, Heap.kind_code(kind) * kind_place + asked),
					Emit.store(Emit.mem(Rdi, 0), Rax),
					Emit.lea(Rax, Emit.mem(Rdi, 8)),
					Emit.jmp(done),
					Emit.mark(slow),
				])
				.concat(called)
				.append(Emit.mark(done))
		}
	}

	## The routine that gives the address of the header of the block that
	## holds the address in `rdi` (its header, its contents or the room past
	## them), or 0 when no block taken holds it; with a block, `rcx` holds the
	## number of its header's page. It changes `rax`, `rcx` and `rdx`.
	block_start : Str
	block_start = "runtime_block_start"

	## The routine that walks every page block by block and stops the program
	## at the first header that is wrong, counting the blocks, the bytes
	## asked, the bytes their blocks hold and the pages taken; then it checks
	## each class's free list and the free pages' runs against the free
	## blocks and pages it saw. It changes every general register but `rbx`,
	## `rbp`, `rsp` and `r12` to `r15`.
	walk : Str
	walk = "runtime_heap_walk"

	## The routine that collects: marks from the roots, then sweeps. It
	## keeps every register.
	collect : Str
	collect = "runtime_gc_collect"

	## Where the allocator goes past the end of the heap.
	out_of_memory : Str
	out_of_memory = "runtime_out_of_memory"

	## Where the allocator goes when it is asked for more bytes than the heap
	## holds, before the size can reach the header's kind (`kind_place`).
	too_big : Str
	too_big = "runtime_too_big"

	## The routine that writes, after a heap check's text, the block or the
	## page it found wrong (`detail_items`).
	detail : Str
	detail = "runtime_heap_detail"

	## The routines the detail calls, which a stop's callees must name.
	detail_calls : List(Str)
	detail_calls = [Heap.detail, detail_text, detail_hex]

	## The texts the heap's checks and their detail write, each its label
	## and its text, which RuntimeTexts lays down.
	texts : List((Str, Str))
	texts = {
		checked = heap_checks.map(|{ name, text, subject: _ }| (check_text(name), "x86: ${text}"))
		named = Heap.kinds.map(|kind| (kind_text(kind), "kind ${kind_word(kind)}"))
		[checked, named, detail_texts].join()
	}

	## The walk's mode, which the start sets from the program's first
	## argument: 0 none, 1 a walk at the exit and at a stop (`heapwalk`), 2
	## a walk and its counts written at the exit (`heapstat`), 3 a collection
	## at every allocation, each followed by a walk, and a walk at the exit
	## and at a stop (`gcalways`, the torture tier's), 4 the same but with a
	## collection each time `sample_bytes` more are taken (`gcsample`, the
	## torture tier's for a program too big for a collection at every
	## allocation).
	mode_place : X86.Mem
	mode_place = Emit.mem(R15, 16)

	## The walk's counts, which `Heap.walk` sets: the blocks, the bytes asked,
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
	mapping_size = Heap.mapped_size + Heap.mapped_size // 2

	## The mapping's last 8 bytes, which the mark stack never reaches (a heap
	## of fewer than `mapped_size` bytes holds fewer than `mapped_size // 16`
	## blocks): js-x86's `guardsflip` mode counts there the side exits'
	## tests its programs make (Lowering's `flip_items`). No other program
	## touches it.
	spare_place : X86.Mem
	spare_place = Emit.mem(R14, Heap.mapped_size // 2 - 8)

	## The runtime's places past `r13` that the collector reads as roots:
	## all of them before the output buffer (Runtime's `buffer_place`).
	runtime_roots_size : I64
	runtime_roots_size = 72

	## The stack pointer at the program's entry, which the start keeps: the
	## kernel's argument count is there, then the arguments' addresses, 8
	## bytes each.
	entry_stack_place : X86.Mem
	entry_stack_place = stack_base_place

	## The heap's start: with `r15` at the state and `r14` at the heap's end,
	## the stack's base kept, the first page placed, each class's block size
	## set, the walk's mode taken from the first argument (`[rsp + 16]`, at
	## the program's entry) and the threshold set. It changes `rax` and
	## `rcx`.
	start_items : List(Assembly.Statement)
	start_items = [
		Emit.store(stack_base_place, Rsp),
		Emit.lea(Rax, Emit.mem(R15, state_size + page_size - 1)),
		Emit.bit_and_imm(Rax, 0 - page_size),
		Emit.store(next_page_place, Rax),
		Emit.store(first_page_place, Rax),
		Emit.imm(Rax, least_block),
		Emit.lea(Rcx, Emit.mem(R15, classes_place + 8)),
		Emit.mark("runtime_heap_class_sized"),
		Emit.store(Emit.mem(Rcx, 0), Rax),
		Emit.plus_imm(Rcx, class_bytes),
		Emit.plus(Rax, Rax),
		Emit.cmp_imm(Rax, most_block),
		Emit.jcc(Be, "runtime_heap_class_sized"),
		# No page is left to sweep before the first collection.
		Emit.imm(Rax, swept_all),
		Emit.lea(Rcx, Emit.mem(R15, classes_place + 24)),
		Emit.mark("runtime_heap_class_swept"),
		Emit.store(Emit.mem(Rcx, 0), Rax),
		Emit.plus_imm(Rcx, class_bytes),
		Emit.lea(Rax, Emit.mem(R15, table_place + 24)),
		Emit.cmp(Rcx, Rax),
		Emit.imm(Rax, swept_all),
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
		Emit.store(Heap.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_stat"),
		Emit.imm(Rax, word_bits("heapstat")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_mode_always"),
		Emit.imm(Rax, 2),
		Emit.store(Heap.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_always"),
		Emit.imm(Rax, word_bits("gcalways")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_mode_sample"),
		Emit.imm(Rax, torture_mode),
		Emit.store(Heap.mode_place, Rax),
		Emit.jmp("runtime_heap_moded"),
		Emit.mark("runtime_heap_mode_sample"),
		Emit.imm(Rax, word_bits("gcsample")),
		Emit.cmp(Rcx, Rax),
		Emit.jcc(Ne, "runtime_heap_moded"),
		Emit.imm(Rax, sampled_mode),
		Emit.store(Heap.mode_place, Rax),
		Emit.mark("runtime_heap_moded"),
		Emit.call("runtime_gc_threshold"),
	]

	## Every routine of the heap's: the kinds' entries, the allocator, the
	## block start, the collector and the walk.
	items : List(Assembly.Statement)
	items = [
		entry_items,
		keep_item_kind_items,
		find_element_kind_items,
		allocate_items,
		take_pages_items,
		threshold_items,
		block_start_items,
		collect_items,
		consider_items,
		finish_items,
		sweep_items,
		lazy_sweep_items,
		walk_items,
	].join()
}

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
	if $class < least_class {
		least_class
	} else {
		$class
	}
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
	classes_place + class_bytes * (class - least_class) + past,
)

## An empty block takes the least class's 16 bytes.
expect class_block(class_of(0)) == 16

## A block of 8 bytes and its header fit the least class.
expect class_block(class_of(8)) == 16

## 16 bytes and a header need the next class, 32.
expect class_block(class_of(16)) == 32

## 56 bytes and a header fill a class of 64 exactly.
expect class_block(class_of(56)) == 64

## A new object's 104 bytes and its header take a class of 128.
expect class_block(class_of(104)) == 128

## The biggest block a page of blocks holds is in the most class.
expect class_of(32760) == most_class

## A block past it is in no class of a page: the shared path takes it.
expect class_of(32768) == most_class + 1

## **A BLOCK KIND'S FACTS, THEIR ONE HOME.** Each kind's:
## - `code`, in a header's top 16 bits: 1 and on, so no header is 0, in the
##   order `Heap.kinds` lists them (an expect holds the two together);
## - `word`, in its entry's label;
## - `kept`, the bytes its block keeps past those its caller asks for: a
##   string's hash's word, past its bytes (`Runtime.text_hash_place`), so
##   every caller asks for its length and its bytes alone;
## - `trace`, the words a collection reads as possible pointers (`Trace`).
## The allocator's entries, the trace, the collector's pushes, the walk's
## header check and its pointer checks read it. A new kind is the union's
## tag, its line in `Heap.kinds` and its arm here; one that is an array's
## record also joins `ElementKind` and `element_code` (which the walk's
## items check reads) and `array_trace`'s allowed kinds, and a block its
## record may point into joins that record's allowed kinds.
kind_layout : Heap.BlockKind -> KindLayout
kind_layout = |kind|
	match kind {
		String => {
			code: 1,
			word: "string",
			kept: 8,
			trace: untraced,
		}
		Array => {
			code: 2,
			word: "array",
			kept: 0,
			trace: array_trace,
		}
		Items => {
			code: 3,
			word: "items",
			kept: 0,
			trace: values_from(0),
		}
		Object => {
			code: 4,
			word: "object",
			kept: 0,
			trace: values_from(16),
		}
		Entries => {
			code: 5,
			word: "entries",
			kept: 0,
			trace: values_from(0),
		}
		Table => {
			code: 6,
			word: "table",
			kept: 0,
			trace: untraced,
		}
		Closure => {
			code: 7,
			word: "closure",
			kept: 0,
			trace: values_from(24),
		}
		Cell => {
			code: 8,
			word: "cell",
			kept: 0,
			trace: values_from(0),
		}
		Collection => {
			code: 9,
			word: "collection",
			kept: 0,
			trace: values_from(0),
		}
		CollectionEntries => {
			code: 10,
			word: "collection_entries",
			kept: 0,
			trace: values_from(0),
		}
		Iterator => {
			code: 11,
			word: "iterator",
			kept: 0,
			trace: values_from(0),
		}
		Timer => {
			code: 12,
			word: "timer",
			kept: 0,
			trace: values_from(0),
		}
		Texts => {
			code: 13,
			word: "texts",
			kept: 0,
			trace: values_from(0),
		}
		NumbersArray => {
			code: 14,
			word: "numbers_array",
			kept: 0,
			trace: array_trace,
		}
		Int32Array => {
			code: 15,
			word: "int32_array",
			kept: 0,
			trace: array_trace,
		}
	}

## A block kind's facts, as `kind_layout` gives them.
KindLayout : {
	code : I64,
	word : Str,
	kept : I64,
	trace : Trace,
}

## The words of a block a collection reads as possible pointers, each as a
## root is read (a value, or a raw address of a block), in bytes past its
## header: each of `pointers`, then, when `values` is `From(offset)`, every
## word from that offset to the end of its bytes asked. A record's counts
## and distances hold none; a string's bytes and a table's places are
## never read as pointers. A kind with neither is never pushed on the mark
## stack. The walk holds each of `pointers` to its `Pointer`.
Trace : { pointers : List(Pointer), values : [NoValues, From(I64)] }

## A record's word that holds a raw address: its place in bytes past the
## address the allocator answers (8 past the header), its name in a stop's
## text, the kinds of block it may point into (the walk's allow-list), and
## whether the record's words 0 and 8 are the length and the capacity of
## the items it points at, 8 bytes each, which must fit the room from there
## to the end of its block's bytes asked.
Pointer : {
	at : I64,
	name : Str,
	allowed_kinds : List(Heap.BlockKind),
	counted : [Uncounted, LengthAndCapacity],
}

## An array record's trace: its items' address, then its inline room's
## values. The items lie in an `Items` block once they outgrow the record,
## else in the record's own room past 24; after a splice whose result fits
## that room, in the room of the result's record, an array record of any
## element kind (ArrayMethods' splice).
array_trace : Trace
array_trace = {
	pointers: [
		{
			at: 16,
			name: "items address",
			allowed_kinds: [Items, Array, NumbersArray, Int32Array],
			counted: LengthAndCapacity,
		},
	],
	values: From(24),
}

## A trace of no word.
untraced : Trace
untraced = { pointers: [], values: NoValues }

## A trace of every word from `offset` on.
values_from : I64 -> Trace
values_from = |offset| { pointers: [], values: From(offset) }

## A kind's word in its entry's label.
kind_word : Heap.BlockKind -> Str
kind_word = |kind| kind_layout(kind).word

## What a kind's code is multiplied by in a header: its place, the top 16
## bits.
kind_place : I64
kind_place = 0x1000000000000

## The collector's mark in a header.
mark_bit : I64
mark_bit = 0x800000000000

## The shift that clears a header's kind and mark, left then right, leaving
## its bytes asked.
asked_shift : U8
asked_shift = 17

## The modes of the torture tier: a collection at every allocation, and one
## each time `sample_bytes` more are taken.
torture_mode : I64
torture_mode = 3

sampled_mode : I64
sampled_mode = 4

## The bytes taken between two collections in the sampled mode: a page's
## worth of blocks.
sample_bytes : I64
sample_bytes = page_size

## The threshold's floor: a program that keeps little collects once this
## many bytes are taken since the last collection.
least_threshold : I64
least_threshold = 8 * 1024 * 1024

## How many times the live bytes the last collection found the threshold is,
## when that passes `least_threshold`.
growth : I64
growth = 2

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
## past the walk's (`Heap.mode_place` to `Heap.pages_place`): the bytes taken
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
runs_place = Emit.mem(R15, runs_offset)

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
## address, and what it is (`subject_code`: 0 none, a block or a page).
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
class_count = most_class - least_class + 1

table_place : I64
table_place = classes_place + class_bytes * class_count

## The page table's room: one byte for each page the heap could hold.
table_size : I64
table_size = Heap.mapped_size // page_size

## The page counts' room: 8 bytes for each page the heap could hold, the
## marked blocks the last collection found in the page and the lazy sweep
## has yet to sweep (0 once the page is swept, and for any page but a page
## of blocks).
counts_place : I64
counts_place = table_place + table_size

state_size : I64
state_size = counts_place + table_size * 8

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
	displacement: classes_place - class_bytes * least_class + past,
})

## The page table's byte of the page whose number is in `index`.
table_entry : X86.Register -> X86.Mem
table_entry = |index| Emit.mem_index({ base: R15, index, displacement: table_place })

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

## A register or-ed with another.
or_item : X86.Register, X86.Register -> Assembly.Statement
or_item = |to, from| Instruction(Alu({ operation: Or, to, from }))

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

## The page number of the address in `rsi`, in `to`: the free lists' and
## the runs' checks hold their block or run there. It changes `rax`.
page_number_items : X86.Register -> List(Assembly.Statement)
page_number_items = |to| [
	Emit.mov(to, Rsi),
	Emit.load(Rax, first_page_place),
	Emit.minus(to, Rax),
	Emit.shr(to, page_bits),
]

## The threshold the bytes taken must pass for a collection: `growth` times
## the live bytes the last collection found (0 before one), at least
## `least_threshold`; in the torture tier 0, so every allocation collects,
## or in its sampled mode the live bytes and `sample_bytes`:
## `runtime_gc_threshold`. It changes `rax` and `rcx`.
threshold_items : List(Assembly.Statement)
threshold_items = [
	Emit.mark("runtime_gc_threshold"),
	Emit.load(Rax, live_place),
	Emit.imm(Rcx, growth),
	Instruction(Imul({ to: Rax, from: Rcx })),
	Emit.imm(Rcx, least_threshold),
	Emit.cmp(Rax, Rcx),
	Emit.jcc(Ae, "runtime_gc_threshold_floored"),
	Emit.mov(Rax, Rcx),
	Emit.mark("runtime_gc_threshold_floored"),
	Emit.load(Rcx, Heap.mode_place),
	Emit.cmp_imm(Rcx, torture_mode),
	Emit.jcc(B, "runtime_gc_threshold_set"),
	Emit.jcc(Ne, "runtime_gc_threshold_sampled"),
	Emit.zero(Rax),
	Emit.jmp("runtime_gc_threshold_set"),
	Emit.mark("runtime_gc_threshold_sampled"),
	Emit.load(Rax, live_place),
	Emit.plus_imm(Rax, sample_bytes),
	Emit.mark("runtime_gc_threshold_set"),
	Emit.store(threshold_place, Rax),
	Emit.ret,
]

## `runtime_keep_item_kind`: `Heap.kind_kept_items` of the record in `rdi`
## and the value in `rsi`, with the registers it changes saved around it.
keep_item_kind_items : List(Assembly.Statement)
keep_item_kind_items =
	[
		Emit.mark(Heap.keep_item_kind),
		Emit.save(Rcx),
		Emit.save(Rdx),
		Instruction(MovqFromXmm({ to: Rcx, from: Xmm0 })),
		Emit.save(Rcx),
		Instruction(MovqFromXmm({ to: Rcx, from: Xmm1 })),
		Emit.save(Rcx),
	]
		.concat(
			Heap.kind_kept_items({
				bits: Rsi,
				stored: Value,
				label: Heap.keep_item_kind,
			}),
		)
		.concat([
			Emit.restore(Rcx),
			Emit.to_xmm(Xmm1, Rcx),
			Emit.restore(Rcx),
			Emit.to_xmm(Xmm0, Rcx),
			Emit.restore(Rdx),
			Emit.restore(Rcx),
			Emit.ret,
		])

## `runtime_find_element_kind`: the kind set to Int32, then kept true of
## each item in turn, `r8` the item's address and `r9` the items left.
find_element_kind_items : List(Assembly.Statement)
find_element_kind_items =
	[
		[Emit.mark(Heap.find_element_kind), Emit.mov(Rdi, Rax)],
		RuntimeBuilders.unboxed_items(Rdi),
		[
			Emit.imm(Rcx, Heap.element_code(Int32)),
			Emit.byte_store(Heap.element_kind_place, Cl),
			Emit.load(R8, Emit.mem(Rdi, 16)),
			Emit.load(R9, Emit.mem(Rdi, 0)),
			Emit.mark("runtime_find_element_kind_item"),
			Emit.test(R9, R9),
			Emit.jcc(E, "runtime_find_element_kind_found"),
			Emit.load(Rsi, Emit.mem(R8, 0)),
		],
		Heap.kind_kept_items({
			bits: Rsi,
			stored: Value,
			label: Heap.find_element_kind,
		}),
		[
			Emit.plus_imm(R8, 8),
			Emit.minus_imm(R9, 1),
			Emit.jmp("runtime_find_element_kind_item"),
			Emit.mark("runtime_find_element_kind_found"),
			Emit.ret,
		],
	].join()

## Each kind's entry: the bytes it keeps past those asked
## (`kind_layout`'s `kept`) added, its header bits in `rax`, then the shared path.
entry_items : List(Assembly.Statement)
entry_items = {
	var $out = []
	for kind in Heap.kinds {
		kept = kind_layout(kind).kept
		$out = $out.concat([Emit.mark(Heap.allocate(kind))])
		if kept > 0 {
			$out = $out.append(Emit.plus_imm(Rdi, kept))
		}
		$out = $out.concat([
			Emit.imm(Rax, Heap.kind_code(kind) * kind_place),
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
	Emit.load(Rdx, Heap.allocations_place),
	Emit.plus_imm(Rdx, 1),
	Emit.store(Heap.allocations_place, Rdx),
	Emit.imm(Rdx, Heap.mapped_size),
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
	or_item(Rdi, Rax),
	Emit.cmp_imm(Rcx, most_class),
	Emit.jcc(A, "runtime_allocate_large"),
	Emit.shl(Rcx, class_shift),
	Emit.load(Rax, in_use_place),
	Emit.load(Rdx, class_place({ offset: Rcx, past: 8 })),
	Emit.plus(Rax, Rdx),
	Emit.store(in_use_place, Rax),
	Emit.load(Rdx, threshold_place),
	Emit.cmp(Rax, Rdx),
	Emit.jcc(A, "runtime_allocate_collect"),
	Emit.mark("runtime_allocate_small"),
	Emit.load(Rax, class_place({ offset: Rcx, past: 16 })),
	Emit.test(Rax, Rax),
	Emit.jcc(E, "runtime_allocate_sweep"),
	Emit.mark("runtime_allocate_pop"),
	Emit.load(Rdx, Emit.mem(Rax, 8)),
	Emit.store(class_place({ offset: Rcx, past: 16 }), Rdx),
	Emit.jmp("runtime_allocate_header"),
	# The free list is empty: the class's next page not swept yet, if it
	# has one, is swept for it.
	Emit.mark("runtime_allocate_sweep"),
	Emit.load(Rdx, class_place({ offset: Rcx, past: 24 })),
	Emit.cmp_imm(Rdx, swept_all),
	Emit.jcc(E, "runtime_allocate_bump"),
	Emit.call(lazy_sweep),
	Emit.test(Rax, Rax),
	Emit.jcc(Ne, "runtime_allocate_pop"),
	Emit.mark("runtime_allocate_bump"),
	Emit.load(Rax, class_place({ offset: Rcx, past: 0 })),
	Emit.mov(Rdx, Rax),
	Emit.bit_and_imm(Rdx, page_size - 1),
	Emit.jcc(E, "runtime_allocate_page"),
	Emit.mark("runtime_allocate_block"),
	Emit.load(Rdx, class_place({ offset: Rcx, past: 8 })),
	Emit.plus(Rdx, Rax),
	Emit.store(class_place({ offset: Rcx, past: 0 }), Rdx),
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
	Emit.call(Heap.collect),
	Emit.jmp("runtime_allocate_small"),
	# A page for the class whose offset is in `rcx`, marked in the table
	# with the class's bit.
	Emit.mark("runtime_allocate_page"),
	Emit.imm(Rax, 1),
	Emit.call("runtime_take_pages"),
	Emit.save(Rsi),
	Emit.mov(Rsi, Rax),
	Emit.load(Rdx, first_page_place),
	Emit.minus(Rsi, Rdx),
	Emit.shr(Rsi, page_bits),
	Emit.mov(Rdx, Rcx),
	Emit.shr(Rdx, class_shift),
	Emit.byte_store(table_entry(Rsi), Dl),
	# A page taken may hold what it held before it was freed, so the header
	# of each of its blocks, at the class's stride, is cleared, last first:
	# a block not taken yet must read as none to `Heap.block_start`.
	Emit.load(Rdx, class_place({ offset: Rcx, past: 8 })),
	Emit.lea(Rsi, Emit.mem(Rax, page_size)),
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
	Emit.plus_imm(Rsi, 8 + page_size - 1),
	Emit.bit_and_imm(Rsi, 0 - page_size),
	Emit.load(Rax, in_use_place),
	Emit.plus(Rax, Rsi),
	Emit.store(in_use_place, Rax),
	Emit.load(Rdx, threshold_place),
	Emit.cmp(Rax, Rdx),
	Emit.jcc(Be, "runtime_allocate_large_go"),
	Emit.call(Heap.collect),
	Emit.mark("runtime_allocate_large_go"),
	Emit.mov(Rax, Rsi),
	Emit.shr(Rax, page_bits),
	Emit.call("runtime_take_pages"),
	Emit.store(Emit.mem(Rax, 0), Rdi),
	Emit.mov(Rcx, Rsi),
	Emit.shr(Rcx, page_bits),
	Emit.mov(Rsi, Rax),
	Emit.load(Rdx, first_page_place),
	Emit.minus(Rax, Rdx),
	Emit.shr(Rax, page_bits),
	Emit.imm(Rdx, large_first),
	Emit.byte_store(table_entry(Rax), Dl),
	Emit.imm(Rdx, large_rest),
	Emit.mark("runtime_allocate_large_page"),
	Emit.minus_imm(Rcx, 1),
	Emit.jcc(E, "runtime_allocate_large_done"),
	Emit.plus_imm(Rax, 1),
	Emit.byte_store(table_entry(Rax), Dl),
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
	Emit.lea(Rsi, runs_place),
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
	Emit.shl(Rdx, page_bits),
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
	Emit.shl(Rax, page_bits),
	Emit.load(Rdx, next_page_place),
	Emit.plus(Rax, Rdx),
	Emit.cmp(Rax, R14),
	Emit.jcc(A, Heap.out_of_memory),
	Emit.store(next_page_place, Rax),
	Emit.mov(Rcx, Rax),
	Emit.load(Rsi, first_page_place),
	Emit.minus(Rcx, Rsi),
	Emit.shr(Rcx, page_bits),
	Emit.load(Rsi, Heap.peak_place),
	Emit.cmp(Rcx, Rsi),
	Emit.jcc(Be, "runtime_take_pages_peaked"),
	Emit.store(Heap.peak_place, Rcx),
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
	Emit.mark(Heap.block_start),
	Emit.load(Rax, first_page_place),
	Emit.cmp(Rdi, Rax),
	Emit.jcc(B, "runtime_block_start_none"),
	Emit.load(Rcx, next_page_place),
	Emit.cmp(Rdi, Rcx),
	Emit.jcc(Ae, "runtime_block_start_none"),
	Emit.mov(Rcx, Rdi),
	Emit.minus(Rcx, Rax),
	Emit.shr(Rcx, page_bits),
	Emit.byte_load(Rdx, table_entry(Rcx)),
	Emit.cmp_imm(Rdx, large_first),
	Emit.jcc(Ae, "runtime_block_start_large"),
	Emit.cmp_imm(Rdx, least_class),
	Emit.jcc(B, "runtime_block_start_none"),
	Emit.shl(Rdx, class_shift),
	Emit.load(Rdx, class_place({ offset: Rdx, past: 8 })),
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
	Emit.byte_load(Rdx, table_entry(Rcx)),
	Emit.cmp_imm(Rdx, large_first),
	Emit.jmp("runtime_block_start_large"),
	Emit.mark("runtime_block_start_first"),
	Emit.mov(Rdx, Rcx),
	Emit.shl(Rdx, page_bits),
	Emit.plus(Rax, Rdx),
	Emit.ret,
	Emit.mark("runtime_block_start_none"),
	Emit.zero(Rax),
	Emit.ret,
]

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

## A list's items, last first.
backwards : List(a) -> List(a)
backwards = |list| {
	var $out = []
	for item in list {
		$out = [item].concat($out)
	}
	$out
}

## `runtime_gc_collect`: every register pushed, the last collection's sweep
## finished, the roots read, the mark stack traced to its bottom, the pages
## read by their counts, the threshold set again, and in
## the torture tier a walk; then every register put back. While it marks,
## `rbp` holds the mark bit and `r8` the mark stack's top, which starts at
## `r14`; `runtime_gc_scan` reads the words from `r9` to `r10`.
collect_items : List(Assembly.Statement)
collect_items = {
	pushes = pushed_registers.map(Emit.save)
	pops = backwards(pushed_registers.map(Emit.restore))
	xmm_pushes = xmm_registers.map(
		|xmm| [Instruction(MovqFromXmm({ to: Rax, from: xmm })), Emit.save(Rax)],
	)
	xmm_pops = backwards(xmm_registers.map(|xmm| [Emit.restore(Rax), Emit.to_xmm(xmm, Rax)]))
	[
		[Emit.mark(Heap.collect)],
		pushes,
		xmm_pushes.join(),
		[
			Emit.imm(Rbp, mark_bit),
			Emit.call("runtime_gc_finish"),
			Emit.mov(R8, R14),
			Emit.mov(R9, Rsp),
			Emit.load(R10, stack_base_place),
			Emit.call("runtime_gc_scan"),
			Emit.mov(R9, R13),
			Emit.lea(R10, Emit.mem(R13, Heap.runtime_roots_size)),
			Emit.call("runtime_gc_scan"),
			Emit.mark("runtime_gc_trace"),
			Emit.cmp(R8, R14),
			Emit.jcc(Be, "runtime_gc_traced"),
			Emit.minus_imm(R8, 8),
			Emit.load(Rbx, Emit.mem(R8, 0)),
			Emit.load(Rax, Emit.mem(Rbx, 0)),
			Emit.mov(Rcx, Rax),
			Emit.shr(Rcx, 48),
			Emit.shl(Rax, asked_shift),
			Emit.shr(Rax, asked_shift),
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
			Emit.jmp(bad("unknown_kind")),
			Emit.mark("runtime_gc_trace_words"),
			Emit.call("runtime_gc_scan"),
			Emit.jmp("runtime_gc_trace"),
			Emit.mark("runtime_gc_traced"),
			Emit.call("runtime_gc_sweep"),
			Emit.load(Rax, Heap.mode_place),
			Emit.cmp_imm(Rax, torture_mode),
			Emit.jcc(B, "runtime_gc_walked"),
			Emit.call(Heap.walk),
			Emit.mark("runtime_gc_walked"),
		],
		xmm_pops.join(),
		pops,
		[Emit.ret],
	].join()
}

## The trace's choice by the kind's code in `rcx`, as `trace_chosen_items`
## says for each kind; a code no kind has falls past them all.
trace_dispatch_items : List(Assembly.Statement)
trace_dispatch_items = {
	var $out = []
	for kind in Heap.kinds {
		past = "runtime_gc_trace_past_${kind_word(kind)}"
		$out = $out
			.concat([Emit.cmp_imm(Rcx, Heap.kind_code(kind)), Emit.jcc(Ne, past)])
			.concat(trace_chosen_items(kind_layout(kind).trace))
			.append(Emit.mark(past))
	}
	$out
}

## The trace of the block whose header is at `rbx`, its first word's
## address in `r9` and its end in `r10`: each of its pointer words
## considered, then its values' words read from `r9` moved past the words
## before them, or none.
trace_chosen_items : Trace -> List(Assembly.Statement)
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

## `runtime_gc_scan`: each word from `r9` up to `r10` considered. And
## `runtime_gc_consider`: the word in `rdi` as a possible pointer, its tag
## cleared when its top 16 bits are a pointer's tag; the block it falls in,
## when it falls in one taken and not yet marked, marked, and pushed on the
## mark stack at `r8` unless its kind holds no pointer. They change `rax`,
## `rcx`, `rdx` and `rdi`, and `r9` and `r8` as they say.
consider_items : List(Assembly.Statement)
consider_items = {
	# A kind whose trace reads no word is never pushed on the mark stack.
	pointer_free = Heap.kinds.keep_if(
		|kind| {
			{ pointers, values } = kind_layout(kind).trace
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
			Emit.call(Heap.block_start),
			Emit.test(Rax, Rax),
			Emit.jcc(E, "runtime_gc_considered"),
			Emit.load(Rdx, Emit.mem(Rax, 0)),
			Emit.test(Rdx, Rbp),
			Emit.jcc(Ne, "runtime_gc_considered"),
			or_item(Rdx, Rbp),
			Emit.store(Emit.mem(Rax, 0), Rdx),
			# Counted in its page's count, which the sweep reads.
			Emit.load(Rdi, count_entry(Rcx)),
			Emit.plus_imm(Rdi, 1),
			Emit.store(count_entry(Rcx), Rdi),
			Emit.shr(Rdx, 48),
		],
		pointer_free
			.map(
				|kind| [
					Emit.cmp_imm(Rdx, Heap.kind_code(kind)),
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
	Emit.load(Rdi, next_page_place),
	Emit.load(Rax, first_page_place),
	Emit.minus(Rdi, Rax),
	Emit.shr(Rdi, page_bits),
	Emit.zero(Rcx),
	Emit.mark("runtime_gc_finish_page"),
	Emit.cmp(Rsi, Rdi),
	Emit.jcc(Ae, "runtime_gc_finished"),
	Emit.load(Rax, count_entry(Rsi)),
	Emit.test(Rax, Rax),
	Emit.jcc(E, "runtime_gc_finish_next"),
	Emit.store(count_entry(Rsi), Rcx),
	Emit.mov(R9, Rsi),
	Emit.shl(R9, page_bits),
	Emit.load(Rax, first_page_place),
	Emit.plus(R9, Rax),
	Emit.lea(R11, Emit.mem(R9, page_size)),
	Emit.byte_load(Rdx, table_entry(Rsi)),
	Emit.shl(Rdx, class_shift),
	Emit.load(R10, class_place({ offset: Rdx, past: 8 })),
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
		[Emit.mark(lazy_sweep)],
		saved.map(Emit.save),
		[
			Emit.zero(Rax),
			Emit.load(Rsi, class_place({ offset: Rcx, past: 24 })),
			Emit.load(Rdi, next_page_place),
			Emit.load(Rdx, first_page_place),
			Emit.minus(Rdi, Rdx),
			Emit.shr(Rdi, page_bits),
			Emit.imm(Rdx, mark_bit),
			Emit.load(R10, class_place({ offset: Rcx, past: 8 })),
			Emit.mark("runtime_gc_lazy_page"),
			Emit.cmp(Rsi, Rdi),
			Emit.jcc(Ae, "runtime_gc_lazy_none"),
			Emit.load(R11, count_entry(Rsi)),
			Emit.test(R11, R11),
			Emit.jcc(E, "runtime_gc_lazy_next"),
			Emit.byte_load(R11, table_entry(Rsi)),
			Emit.shl(R11, class_shift),
			Emit.cmp(R11, Rcx),
			Emit.jcc(Ne, "runtime_gc_lazy_next"),
			Emit.zero(R11),
			Emit.store(count_entry(Rsi), R11),
			Emit.mov(R8, Rsi),
			Emit.shl(R8, page_bits),
			Emit.load(R11, first_page_place),
			Emit.plus(R8, R11),
			Emit.lea(R9, Emit.mem(R8, page_size)),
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
			Emit.imm(Rsi, swept_all),
			Emit.mark("runtime_gc_lazy_found"),
			Emit.store(class_place({ offset: Rcx, past: 24 }), Rsi),
			Emit.store(class_place({ offset: Rcx, past: 16 }), Rax),
		],
		backwards(saved.map(Emit.restore)),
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
			Emit.store(live_place, Rax),
			Emit.store(runs_place, Rax),
			Emit.store(run_start_place, Rax),
			Emit.store(run_pages_place, Rax),
			Emit.lea(Rcx, Emit.mem(R15, classes_place)),
			Emit.imm(Rdx, class_count),
			Emit.mark("runtime_gc_sweep_class"),
			Emit.store(Emit.mem(Rcx, 0), Rax),
			Emit.store(Emit.mem(Rcx, 16), Rax),
			Emit.store(Emit.mem(Rcx, 24), Rax),
			Emit.plus_imm(Rcx, class_bytes),
			Emit.minus_imm(Rdx, 1),
			Emit.jcc(Ne, "runtime_gc_sweep_class"),
			Emit.load(R8, first_page_place),
			Emit.mark("runtime_gc_sweep_page"),
			Emit.load(Rax, next_page_place),
			Emit.cmp(R8, Rax),
			Emit.jcc(Ae, "runtime_gc_swept"),
		],
		page_mark_items,
		[
			Emit.test(Rdx, Rdx),
			Emit.jcc(E, "runtime_gc_sweep_free_page"),
			Emit.cmp_imm(Rdx, large_first),
			Emit.jcc(E, "runtime_gc_sweep_large"),
			Emit.load(Rax, count_entry(Rcx)),
			Emit.test(Rax, Rax),
			Emit.jcc(E, "runtime_gc_sweep_emptied"),
			Emit.shl(Rdx, class_shift),
			Emit.load(Rdx, class_place({ offset: Rdx, past: 8 })),
			Instruction(Imul({ to: Rax, from: Rdx })),
			Emit.load(Rdx, live_place),
			Emit.plus(Rdx, Rax),
			Emit.store(live_place, Rdx),
			Emit.call("runtime_gc_run_close"),
			Emit.plus_imm(R8, page_size),
			Emit.jmp("runtime_gc_sweep_page"),
			# No block marked: the page is free.
			Emit.mark("runtime_gc_sweep_emptied"),
			Emit.zero(Rax),
			Emit.byte_store(table_entry(Rcx), Al),
			Emit.mark("runtime_gc_sweep_free_page"),
			Emit.imm(Rax, 1),
			Emit.call("runtime_gc_run_extend"),
			Emit.plus_imm(R8, page_size),
			Emit.jmp("runtime_gc_sweep_page"),
			# A large block, its pages' bytes in `r10`; the count the mark
			# gave its first page cleared.
			Emit.mark("runtime_gc_sweep_large"),
			Emit.zero(Rax),
			Emit.store(count_entry(Rcx), Rax),
			Emit.load(Rax, Emit.mem(R8, 0)),
			Emit.mov(R10, Rax),
			Emit.shl(R10, asked_shift),
			Emit.shr(R10, asked_shift),
			Emit.plus_imm(R10, 8 + page_size - 1),
			Emit.bit_and_imm(R10, 0 - page_size),
			Emit.test(Rax, Rbp),
			Emit.jcc(E, "runtime_gc_sweep_large_dead"),
			unmark_item,
			Emit.store(Emit.mem(R8, 0), Rax),
			Emit.call("runtime_gc_run_close"),
			Emit.load(Rax, live_place),
			Emit.plus(Rax, R10),
			Emit.store(live_place, Rax),
			Emit.plus(R8, R10),
			Emit.jmp("runtime_gc_sweep_page"),
			# Its pages free, as they are: a page is cleared when it is taken.
			Emit.mark("runtime_gc_sweep_large_dead"),
			Emit.mov(Rdx, R10),
			Emit.shr(Rdx, page_bits),
			Emit.zero(Rax),
			Emit.mark("runtime_gc_sweep_large_unmark"),
			Emit.byte_store(table_entry(Rcx), Al),
			Emit.plus_imm(Rcx, 1),
			Emit.minus_imm(Rdx, 1),
			Emit.jcc(Ne, "runtime_gc_sweep_large_unmark"),
			Emit.mov(Rax, R10),
			Emit.shr(Rax, page_bits),
			Emit.call("runtime_gc_run_extend"),
			Emit.plus(R8, R10),
			Emit.jmp("runtime_gc_sweep_page"),
			# A run open at the end gives its pages back to the bump.
			Emit.mark("runtime_gc_swept"),
			Emit.load(Rax, run_start_place),
			Emit.test(Rax, Rax),
			Emit.jcc(E, "runtime_gc_sweep_ended"),
			Emit.store(next_page_place, Rax),
			Emit.zero(Rax),
			Emit.store(run_start_place, Rax),
			Emit.mark("runtime_gc_sweep_ended"),
			Emit.load(Rax, live_place),
			Emit.store(in_use_place, Rax),
			Emit.call("runtime_gc_threshold"),
			Emit.load(Rax, Heap.collections_place),
			Emit.plus_imm(Rax, 1),
			Emit.store(Heap.collections_place, Rax),
			Emit.ret,
			# The free page at `r8` and the `rax` pages after it join the run
			# being made, or start one. It changes `rcx`.
			Emit.mark("runtime_gc_run_extend"),
			Emit.load(Rcx, run_start_place),
			Emit.test(Rcx, Rcx),
			Emit.jcc(Ne, "runtime_gc_run_extended"),
			Emit.store(run_start_place, R8),
			Emit.zero(Rcx),
			Emit.store(run_pages_place, Rcx),
			Emit.mark("runtime_gc_run_extended"),
			Emit.load(Rcx, run_pages_place),
			Emit.plus(Rcx, Rax),
			Emit.store(run_pages_place, Rcx),
			Emit.ret,
			# The run being made, if any, put first in the runs: its first
			# page holds the next run's address and its count of pages. It
			# changes `rax` and `rcx`.
			Emit.mark("runtime_gc_run_close"),
			Emit.load(Rcx, run_start_place),
			Emit.test(Rcx, Rcx),
			Emit.jcc(E, "runtime_gc_run_closed"),
			Emit.load(Rax, runs_place),
			Emit.store(Emit.mem(Rcx, 0), Rax),
			Emit.load(Rax, run_pages_place),
			Emit.store(Emit.mem(Rcx, 8), Rax),
			Emit.store(runs_place, Rcx),
			Emit.zero(Rax),
			Emit.store(run_start_place, Rax),
			Emit.mark("runtime_gc_run_closed"),
			Emit.ret,
		],
	].join()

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
		Emit.mark(Heap.walk),
		Emit.zero(Rax),
		Emit.store(Heap.blocks_place, Rax),
		Emit.store(Heap.asked_place, Rax),
		Emit.store(Heap.held_place, Rax),
		Emit.store(Heap.pages_place, Rax),
		Emit.store(free_blocks_place, Rax),
		Emit.store(free_pages_place, Rax),
		Emit.load(R8, first_page_place),
		Emit.mark("runtime_heap_walk_page"),
		Emit.load(Rax, next_page_place),
		Emit.cmp(R8, Rax),
		Emit.jcc(Ae, "runtime_heap_lists"),
	],
	page_mark_items,
	[
		Emit.test(Rdx, Rdx),
		Emit.jcc(Ne, "runtime_heap_walk_taken"),
		Emit.load(Rax, count_entry(Rcx)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("free_page_counted")),
		Emit.load(Rax, free_pages_place),
		Emit.plus_imm(Rax, 1),
		Emit.store(free_pages_place, Rax),
		Emit.plus_imm(R8, page_size),
		Emit.jmp("runtime_heap_walk_page"),
		Emit.mark("runtime_heap_walk_taken"),
		Emit.load(Rax, Heap.pages_place),
		Emit.plus_imm(Rax, 1),
		Emit.store(Heap.pages_place, Rax),
		Emit.cmp_imm(Rdx, large_first),
		Emit.jcc(E, "runtime_heap_walk_large"),
		Emit.cmp_imm(Rdx, least_class),
		Emit.jcc(B, bad("page_class")),
		Emit.cmp_imm(Rdx, most_class),
		Emit.jcc(A, bad("page_class")),
		Emit.load(Rax, count_entry(Rcx)),
		Emit.store(walk_unswept_place, Rax),
		Emit.store(walk_marks_left_place, Rax),
		Emit.shl(Rdx, class_shift),
		Emit.load(R10, class_place({ offset: Rdx, past: 8 })),
		Emit.mov(R9, R8),
		Emit.lea(R11, Emit.mem(R8, page_size)),
		Emit.mark("runtime_heap_walk_block"),
		Emit.cmp(R9, R11),
		Emit.jcc(Ae, "runtime_heap_walk_paged"),
		Emit.load(Rax, Emit.mem(R9, 0)),
		Emit.test(Rax, Rax),
		Emit.jcc(E, "runtime_heap_walk_free"),
		# A marked block lies only in a page not swept yet, as many as its
		# count; it is checked with its mark cleared. An unmarked block there
		# is dead, and passed by.
		Emit.imm(Rdi, mark_bit),
		Emit.test(Rax, Rdi),
		Emit.jcc(E, "runtime_heap_walk_unmarked"),
		Emit.load(Rsi, walk_marks_left_place),
		Emit.test(Rsi, Rsi),
		Emit.jcc(E, bad("marked_past_count")),
		Emit.minus_imm(Rsi, 1),
		Emit.store(walk_marks_left_place, Rsi),
		Instruction(
			Alu({
				operation: Xor,
				to: Rax,
				from: Rdi,
			}),
		),
		Emit.jmp("runtime_heap_walk_check"),
		Emit.mark("runtime_heap_walk_unmarked"),
		Emit.load(Rsi, walk_unswept_place),
		Emit.test(Rsi, Rsi),
		Emit.jcc(Ne, "runtime_heap_walk_passed"),
		# Asked for more than half the block, but in the least class.
		Emit.mark("runtime_heap_walk_check"),
		Emit.mov(Rdi, R10),
		Emit.shr(Rdi, 1),
		Emit.cmp_imm(R10, least_block),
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
		Emit.load(Rsi, walk_unswept_place),
		Emit.test(Rsi, Rsi),
		Emit.jcc(Ne, "runtime_heap_walk_passed"),
		Emit.lea(Rdi, Emit.mem(R9, 8)),
		Emit.call(Heap.block_start),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("free_in_block")),
	],
	page_mark_items,
	[
		Emit.shl(Rdx, class_shift),
		Emit.load(Rax, class_place({ offset: Rdx, past: 0 })),
		Emit.cmp(Rax, R8),
		Emit.jcc(B, "runtime_heap_walk_listed"),
		Emit.cmp(Rax, R9),
		Emit.jcc(A, "runtime_heap_walk_listed"),
		Emit.jmp("runtime_heap_walk_freed"),
		Emit.mark("runtime_heap_walk_listed"),
		Emit.load(Rax, free_blocks_place),
		Emit.plus_imm(Rax, 1),
		Emit.store(free_blocks_place, Rax),
		Emit.mark("runtime_heap_walk_freed"),
		Emit.plus(R9, R10),
		Emit.jmp("runtime_heap_walk_block"),
		Emit.mark("runtime_heap_walk_paged"),
		Emit.load(Rax, walk_marks_left_place),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("page_marks_left")),
		Emit.mov(R8, R11),
		Emit.jmp("runtime_heap_walk_page"),
		# A large block: its pages, which must lie below the next free one,
		# and asked for more than a page of blocks holds and more than the
		# pages but its last.
		Emit.mark("runtime_heap_walk_large"),
		Emit.load(Rax, count_entry(Rcx)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("large_counted")),
		Emit.load(Rax, Emit.mem(R8, 0)),
		Emit.mov(R10, Rax),
		Emit.shl(R10, 16),
		Emit.shr(R10, 16),
		Emit.plus_imm(R10, 8 + page_size - 1),
		Emit.bit_and_imm(R10, 0 - page_size),
		Emit.lea(
			R11,
			Emit.mem_index({
				base: R8,
				index: R10,
				displacement: 0,
			}),
		),
		Emit.load(Rcx, next_page_place),
		Emit.cmp(R11, Rcx),
		Emit.jcc(A, bad("large_past_end")),
		Emit.lea(Rdi, Emit.mem(R10, 0 - page_size)),
		Emit.cmp_imm(Rdi, most_block),
		Emit.jcc(Ae, "runtime_heap_walk_most"),
		Emit.imm(Rdi, most_block),
		Emit.mark("runtime_heap_walk_most"),
		Emit.mov(R9, R8),
		Emit.call("runtime_heap_block"),
		Emit.mark("runtime_heap_walk_later"),
		Emit.plus_imm(R8, page_size),
		Emit.cmp(R8, R11),
		Emit.jcc(Ae, "runtime_heap_walk_page"),
	],
	page_mark_items,
	[
		Emit.cmp_imm(Rdx, large_rest),
		Emit.jcc(Ne, bad("large_rest")),
		Emit.load(Rax, Heap.pages_place),
		Emit.plus_imm(Rax, 1),
		Emit.store(Heap.pages_place, Rax),
		Emit.jmp("runtime_heap_walk_later"),
	],
	lists_check_items,
	block_check_items,
	checks_items,
	subject_stops_items,
	detail_items,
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
		Emit.imm(R10, least_class * class_bytes),
		Emit.mark("runtime_heap_lists_class"),
		Emit.load(Rsi, class_place({ offset: R10, past: 16 })),
		Emit.mark("runtime_heap_lists_block"),
		Emit.test(Rsi, Rsi),
		Emit.jcc(E, "runtime_heap_lists_classed"),
		Emit.mov(R9, Rsi),
		Emit.plus_imm(R11, 1),
		Emit.load(Rax, free_blocks_place),
		Emit.cmp(R11, Rax),
		Emit.jcc(A, bad("list_long")),
		Emit.load(Rax, first_page_place),
		Emit.cmp(Rsi, Rax),
		Emit.jcc(B, bad("list_outside")),
		Emit.load(Rax, next_page_place),
		Emit.cmp(Rsi, Rax),
		Emit.jcc(Ae, bad("list_outside")),
		Emit.load(Rax, Emit.mem(Rsi, 0)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("list_header")),
	],
	page_number_items(Rcx),
	[
		Emit.byte_load(Rdx, table_entry(Rcx)),
		Emit.shl(Rdx, class_shift),
		Emit.cmp(Rdx, R10),
		Emit.jcc(Ne, bad("list_class")),
		Emit.load(Rax, count_entry(Rcx)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("list_unswept")),
		Emit.load(Rax, class_place({ offset: R10, past: 8 })),
		Emit.minus_imm(Rax, 1),
		Emit.test(Rax, Rsi),
		Emit.jcc(Ne, bad("list_aligned")),
		Emit.load(Rsi, Emit.mem(Rsi, 8)),
		Emit.jmp("runtime_heap_lists_block"),
		Emit.mark("runtime_heap_lists_classed"),
		Emit.plus_imm(R10, class_bytes),
		Emit.cmp_imm(R10, most_class * class_bytes),
		Emit.jcc(Be, "runtime_heap_lists_class"),
		Emit.load(Rax, free_blocks_place),
		Emit.cmp(R11, Rax),
		Emit.jcc(Ne, bad("list_count")),
		Emit.zero(R11),
		Emit.load(Rsi, runs_place),
		Emit.mark("runtime_heap_lists_run"),
		Emit.test(Rsi, Rsi),
		Emit.jcc(E, "runtime_heap_lists_ran"),
		Emit.mov(R8, Rsi),
		Emit.load(Rax, first_page_place),
		Emit.cmp(Rsi, Rax),
		Emit.jcc(B, bad("run_outside")),
		Emit.load(Rax, next_page_place),
		Emit.cmp(Rsi, Rax),
		Emit.jcc(Ae, bad("run_outside")),
		Emit.mov(Rax, Rsi),
		Emit.bit_and_imm(Rax, page_size - 1),
		Emit.jcc(Ne, bad("run_aligned")),
		Emit.load(R10, Emit.mem(Rsi, 8)),
		Emit.test(R10, R10),
		Emit.jcc(E, bad("run_empty")),
		Emit.plus(R11, R10),
		Emit.load(Rax, free_pages_place),
		Emit.cmp(R11, Rax),
		Emit.jcc(A, bad("runs_long")),
	],
	page_number_items(Rdx),
	[
		Emit.mark("runtime_heap_lists_page"),
		Emit.byte_load(Rax, table_entry(Rdx)),
		Emit.test(Rax, Rax),
		Emit.jcc(Ne, bad("run_page_taken")),
		Emit.plus_imm(Rdx, 1),
		Emit.minus_imm(R10, 1),
		Emit.jcc(Ne, "runtime_heap_lists_page"),
		Emit.load(Rsi, Emit.mem(Rsi, 0)),
		Emit.jmp("runtime_heap_lists_run"),
		Emit.mark("runtime_heap_lists_ran"),
		Emit.load(Rax, free_pages_place),
		Emit.cmp(R11, Rax),
		Emit.jcc(Ne, bad("runs_count")),
		Emit.ret,
	],
].join()

## The page table's mark of the page at `r8`, in `rdx`. It changes `rax`
## and `rcx`.
page_mark_items : List(Assembly.Statement)
page_mark_items = [
	Emit.mov(Rcx, R8),
	Emit.load(Rax, first_page_place),
	Emit.minus(Rcx, Rax),
	Emit.shr(Rcx, page_bits),
	Emit.byte_load(Rdx, table_entry(Rcx)),
]

## `runtime_heap_block`: the header `rax` of the block at `r9`, whose block
## size is `r10`, checked: a kind's code, no mark, and asked for more than
## `rdi` bytes with its header and at most the block size. The block's
## first byte past the header and its last byte must each find the block
## by `Heap.block_start`. It counts the block, its bytes asked and its
## block size. Each of its kind's pointer words is held to its `Pointer`
## (`pointers_check_items`). An Int32 or a Numbers array's items, from its items' address
## to its length, must each be a number, and an Int32 array's a whole
## number of 32 bits that isn't -0. It changes `rax`, `rcx`, `rdx`, `rsi`,
## `rdi`, `xmm0` and `xmm1`.
block_check_items : List(Assembly.Statement)
block_check_items = [
	block_header_check_items,
	pointers_check_items,
	[Emit.load(Rax, Emit.mem(R9, 0)), Emit.shr(Rax, 48)],
	items_checked_kinds_items,
	[
		Emit.load(Rcx, Emit.mem(R9, 8)),
		Emit.load(Rdi, Emit.mem(R9, 24)),
		Emit.mark("runtime_heap_block_item"),
		Emit.test(Rcx, Rcx),
		Emit.jcc(E, "runtime_heap_block_checked"),
		Emit.load(Rdx, Emit.mem(Rdi, 0)),
		Emit.mov(Rsi, Rdx),
		Emit.shr(Rsi, Boxing.tag_shift),
		Emit.cmp_imm(Rsi, Boxing.first_tag),
		Emit.jcc(Ae, bad("item_kind")),
		Emit.cmp_imm(Rax, Heap.element_code(Int32)),
		Emit.jcc(Ne, "runtime_heap_block_next"),
		Emit.to_xmm(Xmm0, Rdx),
		Instruction(Cvttsd2si32({ to: Rsi, from: Xmm0 })),
		Instruction(Cvtsi2sd32({ to: Xmm1, from: Rsi })),
		Instruction(MovqFromXmm({ to: Rsi, from: Xmm1 })),
		Emit.cmp(Rsi, Rdx),
		Emit.jcc(Ne, bad("item_kind")),
		Emit.mark("runtime_heap_block_next"),
		Emit.plus_imm(Rdi, 8),
		Emit.minus_imm(Rcx, 1),
		Emit.jmp("runtime_heap_block_item"),
		Emit.mark("runtime_heap_block_checked"),
		Emit.ret,
	],
].join()

## The element kinds whose arrays' items the walk checks: every one but
## `Values`, which holds any item.
items_checked : Heap.ElementKind -> Bool
items_checked = |element|
	match element {
		Int32 => True
		Numbers => True
		Values => False
	}

## Every element kind, highest first.
element_kinds : List(Heap.ElementKind)
element_kinds = [Int32, Numbers, Values]

## The walk's exact test of the kind's code in `rax`: an array whose items
## it checks goes on, and every other code to `runtime_heap_block_checked`.
items_checked_kinds_items : List(Assembly.Statement)
items_checked_kinds_items = {
	codes = element_kinds.keep_if(items_checked).map(Heap.element_code)
	var $out = []
	for code in codes.drop_last(1) {
		$out = $out.concat([Emit.cmp_imm(Rax, code), Emit.jcc(E, "runtime_heap_block_items")])
	}
	tested =
		match codes.last() {
			Ok(code) => $out.concat([
				Emit.cmp_imm(Rax, code),
				Emit.jcc(Ne, "runtime_heap_block_checked"),
			])
			Err(_) => $out.append(Emit.jmp("runtime_heap_block_checked"))
		}
	tested.append(Emit.mark("runtime_heap_block_items"))
}

## The header's checks of `runtime_heap_block`.
block_header_check_items : List(Assembly.Statement)
block_header_check_items = [
	Emit.mark("runtime_heap_block"),
	Emit.mov(Rcx, Rax),
	Emit.shr(Rcx, 48),
	Emit.cmp_imm(Rcx, lowest_code),
	Emit.jcc(B, bad("header_kind")),
	Emit.cmp_imm(Rcx, highest_code),
	Emit.jcc(A, bad("header_kind")),
	Emit.shl(Rax, 16),
	Emit.shr(Rax, 16),
	Emit.mov(Rdx, Rax),
	Emit.bit_and_imm(Rdx, 7),
	Emit.jcc(Ne, bad("header_odd")),
	Emit.lea(Rdx, Emit.mem(Rax, 8)),
	Emit.cmp(Rdx, Rdi),
	Emit.jcc(Be, bad("header_small")),
	Emit.cmp(Rdx, R10),
	Emit.jcc(A, bad("header_big")),
	Emit.load(Rdx, Heap.asked_place),
	Emit.plus(Rdx, Rax),
	Emit.store(Heap.asked_place, Rdx),
	Emit.load(Rdx, Heap.held_place),
	Emit.plus(Rdx, R10),
	Emit.store(Heap.held_place, Rdx),
	Emit.load(Rdx, Heap.blocks_place),
	Emit.plus_imm(Rdx, 1),
	Emit.store(Heap.blocks_place, Rdx),
	Emit.lea(Rdi, Emit.mem(R9, 8)),
	Emit.call(Heap.block_start),
	Emit.cmp(Rax, R9),
	Emit.jcc(Ne, bad("header_start")),
	Emit.lea(
		Rdi,
		Emit.mem_index({
			base: R9,
			index: R10,
			displacement: -1,
		}),
	),
	Emit.call(Heap.block_start),
	Emit.cmp(Rax, R9),
	Emit.jcc(Ne, bad("header_start")),
]

## **THE HEAP'S CHECKS, EACH WITH ITS OWN TEXT.** Each check that can stop
## the program: its name (its label, `bad(name)`), what it found, and its
## subject, which the stop's detail names: the block whose header is at
## `r9`, the page that starts at `r8`, or neither (a count over the whole
## heap). The collector's trace jumps to `unknown_kind`; the walk and its
## lists' and header's checks to the rest.
heap_checks : List(HeapCheck)
heap_checks = fixed_checks.concat(pointer_checks)

## A heap check, as `heap_checks` lists them.
HeapCheck : {
	name : Str,
	text : Str,
	subject : [Block, Page, Address, Whole],
}

## The checks every heap has, whatever its kinds.
fixed_checks : List(HeapCheck)
fixed_checks = [
	{
		name: "unknown_kind",
		text: "the collector traced a block of no known kind",
		subject: Block,
	},
	{
		name: "free_page_counted",
		text: "the heap walk found a free page whose count of marked blocks is not 0",
		subject: Page,
	},
	{
		name: "page_class",
		text: "the heap walk found a page whose table byte names no size class",
		subject: Page,
	},
	{
		name: "marked_past_count",
		text: "the heap walk found a marked block past its page's count of marked blocks",
		subject: Block,
	},
	{
		name: "free_in_block",
		text: "the heap walk found a block not taken that lies inside a block taken",
		subject: Block,
	},
	{
		name: "page_marks_left",
		text: "the heap walk found a page with fewer marked blocks than its count",
		subject: Page,
	},
	{
		name: "large_counted",
		text: "the heap walk found a large block's page whose count of marked blocks is not 0",
		subject: Page,
	},
	{
		name: "large_past_end",
		text: "the heap walk found a large block reaching past the heap's last page",
		subject: Page,
	},
	{
		name: "large_rest",
		text: "the heap walk found a large block's later page not marked as one",
		subject: Page,
	},
	{
		name: "list_long",
		text: "the heap walk found free lists longer than the free blocks it counted",
		subject: Address,
	},
	{
		name: "list_outside",
		text: "the heap walk found a free list's block outside the heap",
		subject: Address,
	},
	{
		name: "list_header",
		text: "the heap walk found a free list's block whose header is not 0",
		subject: Address,
	},
	{
		name: "list_class",
		text: "the heap walk found a free list's block in a page of another size class",
		subject: Address,
	},
	{
		name: "list_unswept",
		text: "the heap walk found a free list's block in a page not swept yet",
		subject: Address,
	},
	{
		name: "list_aligned",
		text: "the heap walk found a free list's block not at a multiple of its size",
		subject: Address,
	},
	{
		name: "list_count",
		text: "the heap walk found free lists holding fewer blocks than it counted free",
		subject: Whole,
	},
	{
		name: "run_outside",
		text: "the heap walk found a run of free pages outside the heap",
		subject: Page,
	},
	{
		name: "run_aligned",
		text: "the heap walk found a run of free pages not at a page's start",
		subject: Page,
	},
	{
		name: "run_empty",
		text: "the heap walk found a run of no free pages",
		subject: Page,
	},
	{
		name: "runs_long",
		text: "the heap walk found runs holding more pages than it counted free",
		subject: Page,
	},
	{
		name: "run_page_taken",
		text: "the heap walk found a run of free pages holding a page taken",
		subject: Page,
	},
	{
		name: "runs_count",
		text: "the heap walk found runs holding fewer pages than it counted free",
		subject: Whole,
	},
	{
		name: "item_kind",
		text: "the heap walk found an array's item that its element kind doesn't hold",
		subject: Block,
	},
	{
		name: "header_kind",
		text: "the heap walk found a block whose header holds no kind's code",
		subject: Block,
	},
	{
		name: "header_odd",
		text: "the heap walk found a block whose bytes asked are not a multiple of 8",
		subject: Block,
	},
	{
		name: "header_small",
		text: "the heap walk found a block whose bytes asked fit a smaller size class",
		subject: Block,
	},
	{
		name: "header_big",
		text: "the heap walk found a block whose bytes asked pass its block's size",
		subject: Block,
	},
	{
		name: "header_start",
		text: "the heap walk found a block the interior pointer search doesn't find",
		subject: Block,
	},
]

## The checks of each kind's pointer words (`Pointer`), for the record at
## `r9`: the word points into a block taken, of a kind it may hold, that
## the last collection marked if its page is not swept yet, and the length
## and capacity it is counted by fit the room it points at.
pointer_checks : List(HeapCheck)
pointer_checks = {
	var $out = []
	for kind in Heap.kinds {
		word = kind_word(kind)
		for { at, name, allowed_kinds: _, counted } in kind_layout(kind).trace.pointers {
			found = "the heap walk found a block of kind ${word}"
			whose = "${found} whose ${name} (its word ${at.to_str()})"
			passed = "${found} whose length (its word 0) passes its capacity (its word 8)"
			$out = $out.concat([
				{
					name: pointer_check({ kind, at, what: "none" }),
					text: "${whose} points into no block taken",
					subject: Block,
				},
				{
					name: pointer_check({ kind, at, what: "kind" }),
					text: "${whose} points into a block of a kind it can't hold",
					subject: Block,
				},
				{
					name: pointer_check({ kind, at, what: "dead" }),
					text: "${whose} points into a block the last collection didn't mark",
					subject: Block,
				},
				{
					name: pointer_check({ kind, at, what: "outside" }),
					text: "${whose} points outside the bytes its block was asked for",
					subject: Block,
				},
			])
			$out = match counted {
				Uncounted => $out
				LengthAndCapacity =>
					$out.concat([
						{
							name: pointer_check({ kind, at, what: "room" }),
							text: "${whose} leaves less room than its capacity (its word 8)",
							subject: Block,
						},
						{
							name: pointer_check({ kind, at, what: "length" }),
							text: passed,
							subject: Block,
						},
					])
			}
		}
	}
	$out
}

## The name of a check of a kind's pointer word at `at`.
pointer_check : {
	kind : Heap.BlockKind,
	at : I64,
	what : Str,
} -> Str
pointer_check = |{ kind, at, what }| "pointer_${what}_${kind_word(kind)}_${at.to_str()}"

## The walk's check of the pointer words of the record at `r9` (the
## header's checks passed): each kind with pointer words goes to its own
## checks, as `pointer_checks` lists them, and every other kind past. It
## changes `rax`, `rcx`, `rdx`, `rsi` and `rdi`, and keeps `r9` and `r10`.
pointers_check_items : List(Assembly.Statement)
pointers_check_items = {
	pointed = Heap.kinds.keep_if(|kind| !kind_layout(kind).trace.pointers.is_empty())
	dispatch =
		pointed
			.map(
				|kind| [
					Emit.cmp_imm(Rax, Heap.kind_code(kind)),
					Emit.jcc(E, "runtime_heap_pointers_${kind_word(kind)}"),
				],
			)
			.join()
	checks =
		pointed
			.map(
				|kind| {
					words =
						kind_layout(kind).trace.pointers
							.map(|pointer| pointer_check_items(kind, pointer))
							.join()
					[
						[Emit.mark("runtime_heap_pointers_${kind_word(kind)}")],
						words,
						[Emit.jmp("runtime_heap_pointers_checked")],
					].join()
				},
			)
			.join()
	[
		[Emit.load(Rax, Emit.mem(R9, 0)), Emit.shr(Rax, 48)],
		dispatch,
		[Emit.jmp("runtime_heap_pointers_checked")],
		checks,
		[Emit.mark("runtime_heap_pointers_checked")],
	].join()
}

## The checks of one pointer word of the record at `r9`, of kind `kind`.
pointer_check_items : Heap.BlockKind, Pointer -> List(Assembly.Statement)
pointer_check_items = |kind, { at, name: _, allowed_kinds, counted }| {
	label = "runtime_heap_pointer_${kind_word(kind)}_${at.to_str()}"
	failed = |what| bad(pointer_check({ kind, at, what }))
	allowed =
		allowed_kinds
			.map(|target| [Emit.cmp_imm(Rdx, Heap.kind_code(target)), Emit.jcc(E, "${label}_kind")])
			.join()
	counts =
		match counted {
			Uncounted => []
			# The room from the address to the end of the bytes asked, in
			# 8-byte items (the address lies within them, so it never wraps),
			# holds the capacity's items; the length is at most the capacity.
			LengthAndCapacity => [
				Emit.minus(Rdx, Rdi),
				Emit.shr(Rdx, 3),
				Emit.load(Rax, Emit.mem(R9, 16)),
				Emit.cmp(Rax, Rdx),
				Emit.jcc(A, failed("room")),
				Emit.load(Rax, Emit.mem(R9, 8)),
				Emit.load(Rcx, Emit.mem(R9, 16)),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(A, failed("length")),
			]
		}
	[
		[
			Emit.load(Rdi, Emit.mem(R9, 8 + at)),
			Emit.call(Heap.block_start),
			Emit.test(Rax, Rax),
			Emit.jcc(E, failed("none")),
			Emit.mov(Rsi, Rax),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.shr(Rdx, 48),
		],
		allowed,
		[
			Emit.jmp(failed("kind")),
			# In a page not swept yet (its count not 0), a block the last
			# collection didn't mark is dead.
			Emit.mark("${label}_kind"),
			Emit.load(Rdx, count_entry(Rcx)),
			Emit.test(Rdx, Rdx),
			Emit.jcc(E, "${label}_live"),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.imm(Rax, mark_bit),
			Emit.test(Rdx, Rax),
			Emit.jcc(E, failed("dead")),
			# The address lies within the block's bytes asked, from the first
			# past its header to their end (an empty room's address), in `rdx`.
			Emit.mark("${label}_live"),
			Emit.lea(Rax, Emit.mem(Rsi, 8)),
			Emit.cmp(Rdi, Rax),
			Emit.jcc(B, failed("outside")),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.shl(Rdx, asked_shift),
			Emit.shr(Rdx, asked_shift),
			Emit.lea(
				Rdx,
				Emit.mem_index({
					base: Rsi,
					index: Rdx,
					displacement: 8,
				}),
			),
			Emit.cmp(Rdi, Rdx),
			Emit.jcc(A, failed("outside")),
		],
		counts,
	].join()
}

## The label a heap check jumps to when it fails.
bad : Str -> Str
bad = |name| "runtime_heap_bad_${name}"

## The label of a heap check's text.
check_text : Str -> Str
check_text = |name| "runtime_text_heap_bad_${name}"

## Each check's stop: its text in `rsi`, then the stop that keeps its
## subject.
checks_items : List(Assembly.Statement)
checks_items =
	heap_checks
		.map(
			|{ name, text: _, subject }| {
				stop =
					match subject {
						Block => RuntimeBuilders.heap_block_stop
						Page => RuntimeBuilders.heap_page_stop
						Address => RuntimeBuilders.heap_address_stop
						Whole => RuntimeBuilders.heap_stop
					}
				[
					Emit.mark(bad(name)),
					Emit.address_of(Rsi, check_text(name)),
					Emit.jmp(stop),
				]
			},
		)
		.join()

## What a check's subject is, in `subject_kind_place`: none (0, as the
## state starts), a block, a page, or a free list's block, whose address
## alone the detail writes (a link may point anywhere, so nothing is read
## there).
subject_code : [Block, Page, Address] -> I64
subject_code = |subject|
	match subject {
		Block => 1
		Page => 2
		Address => 3
	}

## The three stops that keep a check's subject, a block at `r9`, a page at
## `r8` or a free list's block at `r9`, then go to the heap's stop, `rsi`
## kept.
subject_stops_items : List(Assembly.Statement)
subject_stops_items = [
	Emit.mark(RuntimeBuilders.heap_block_stop),
	Emit.store(subject_place, R9),
	Emit.imm(Rax, subject_code(Block)),
	Emit.store(subject_kind_place, Rax),
	Emit.jmp(RuntimeBuilders.heap_stop),
	Emit.mark(RuntimeBuilders.heap_page_stop),
	Emit.store(subject_place, R8),
	Emit.imm(Rax, subject_code(Page)),
	Emit.store(subject_kind_place, Rax),
	Emit.jmp(RuntimeBuilders.heap_stop),
	Emit.mark(RuntimeBuilders.heap_address_stop),
	Emit.store(subject_place, R9),
	Emit.imm(Rax, subject_code(Address)),
	Emit.store(subject_kind_place, Rax),
	Emit.jmp(RuntimeBuilders.heap_stop),
]

## The label of a kind's word, as a stop's detail writes it.
kind_text : Heap.BlockKind -> Str
kind_text = |kind| "runtime_text_heap_kind_${kind_word(kind)}"

## The detail's own texts.
detail_texts : List((Str, Str))
detail_texts = [
	("runtime_text_heap_block", " (the block at 0x"),
	("runtime_text_heap_page", " (the page at 0x"),
	("runtime_text_heap_free_block", " (the free list's block at 0x"),
	("runtime_text_heap_of_kind", ", of "),
	("runtime_text_heap_no_kind", "no known kind"),
	("runtime_text_heap_header", ", its header 0x"),
	("runtime_text_heap_closed", ")\n"),
	("runtime_text_heap_line", "\n"),
]

## The detail's routines: the text whose address is in `rsi` written to
## stderr, and the 16 hex digits of `r8`.
detail_text : Str
detail_text = "runtime_heap_detail_text"

detail_hex : Str
detail_hex = "runtime_heap_detail_hex"

## `runtime_heap_detail`, which a stop calls after a check's text: the
## subject the check kept, a block as its address, its kind's name and its
## header, a page as its address, and the line ended. It reads only the
## state and the subject's header, and writes to stderr: it allocates
## nothing, so a stop may call it (RuntimeBuilders' `stops_checked`). It
## changes `rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8`, `r9` and `r11`.
detail_items : List(Assembly.Statement)
detail_items = {
	written = |label| [Emit.address_of(Rsi, label), Emit.call(detail_text)]
	named =
		Heap.kinds
			.map(
				|kind| {
					past = "runtime_heap_detail_past_${kind_word(kind)}"
					[
						Emit.cmp_imm(Rax, Heap.kind_code(kind)),
						Emit.jcc(Ne, past),
						Emit.address_of(Rsi, kind_text(kind)),
						Emit.jmp("runtime_heap_detail_named"),
						Emit.mark(past),
					]
				},
			)
			.join()
	[
		[
			Emit.mark(Heap.detail),
			Emit.load(Rax, subject_kind_place),
			Emit.cmp_imm(Rax, subject_code(Block)),
			Emit.jcc(E, "runtime_heap_detail_block"),
			Emit.cmp_imm(Rax, subject_code(Page)),
			Emit.jcc(E, "runtime_heap_detail_page"),
			Emit.cmp_imm(Rax, subject_code(Address)),
			Emit.jcc(E, "runtime_heap_detail_address"),
		],
		written("runtime_text_heap_line"),
		[Emit.ret, Emit.mark("runtime_heap_detail_address")],
		written("runtime_text_heap_free_block"),
		[Emit.load(R8, subject_place), Emit.call(detail_hex)],
		written("runtime_text_heap_closed"),
		[Emit.ret, Emit.mark("runtime_heap_detail_page")],
		written("runtime_text_heap_page"),
		[Emit.load(R8, subject_place), Emit.call(detail_hex)],
		written("runtime_text_heap_closed"),
		[Emit.ret, Emit.mark("runtime_heap_detail_block")],
		written("runtime_text_heap_block"),
		[Emit.load(R8, subject_place), Emit.call(detail_hex)],
		written("runtime_text_heap_of_kind"),
		[
			Emit.load(Rax, subject_place),
			Emit.load(Rax, Emit.mem(Rax, 0)),
			Emit.shr(Rax, 48),
		],
		named,
		[
			Emit.address_of(Rsi, "runtime_text_heap_no_kind"),
			Emit.mark("runtime_heap_detail_named"),
			Emit.call(detail_text),
		],
		written("runtime_text_heap_header"),
		[
			Emit.load(R8, subject_place),
			Emit.load(R8, Emit.mem(R8, 0)),
			Emit.call(detail_hex),
		],
		written("runtime_text_heap_closed"),
		[
			Emit.ret,
			Emit.mark(detail_text),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.plus_imm(Rsi, 8),
			Emit.imm(Rdi, 2),
			Emit.call("runtime_write_all"),
			Emit.ret,
			# Each digit from the highest: its character's one-byte string
			# written.
			Emit.mark(detail_hex),
			Emit.imm(R9, 16),
			Emit.mark("runtime_heap_detail_digit"),
			Emit.mov(Rax, R8),
			Emit.shr(Rax, 60),
			Emit.cmp_imm(Rax, 10),
			Emit.jcc(B, "runtime_heap_detail_decimal"),
			Emit.plus_imm(Rax, 0x61 - 0x30 - 10),
			Emit.mark("runtime_heap_detail_decimal"),
			Emit.plus_imm(Rax, 0x30),
		],
		RuntimeBuilders.one_byte_text_items,
		[
			Emit.lea(Rsi, Emit.mem(Rax, 8)),
			Emit.imm(Rdx, 1),
			Emit.imm(Rdi, 2),
			Emit.call("runtime_write_all"),
			Emit.shl(R8, 4),
			Emit.minus_imm(R9, 1),
			Emit.jcc(Ne, "runtime_heap_detail_digit"),
			Emit.ret,
		],
	].join()
}

## The lowest and highest kinds' codes: the codes from the one to the other
## are exactly the kinds' (the expect below), so the header check's two
## compares are an exact test of a kind.
lowest_code : I64
lowest_code = 1

highest_code : I64
highest_code = Heap.kinds.len().to_i64_wrap()

## The kinds' codes are 1 to their number, in the order `Heap.kinds` lists
## them, so no two share a code; and no two kinds share a word.
expect {
	codes = Heap.kinds.map(Heap.kind_code)
	var $counted = []
	for at in 0..<codes.len().to_i64_wrap() {
		$counted = $counted.append(at + 1)
	}
	words = Heap.kinds.map(kind_word)
	codes == $counted and Set.from_list(words).len() == words.len()
}

## A kind only falls, so its codes fall with it, and each fits the header's
## byte that `Heap.element_kind_place` names.
expect {
	codes = element_kinds.map(Heap.element_code)
	codes == [15, 14, 2] and codes.all(|code| code < 256)
}

## A mode's word is its text's 8 bytes, the first the lowest.
expect word_bits("heapwalk") == 0x6b6c617770616568

## The state's places fit before the first page's room, and every
## displacement past `r15` fits 32 bits.
expect state_size == 184 + 32 * 12 + 32768 + 32768 * 8

## A header's bytes asked lie below its mark: the heap holds no block of
## 2^47 bytes.
expect Heap.mapped_size < mark_bit
