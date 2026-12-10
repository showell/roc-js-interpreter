## This module holds the heap walk's check of one block: its header, each
## of its kind's pointer words, an Int32 or a Numbers array's items, and a
## raw array's items by its layout (HeapKinds' `raw_records`).
import Assembly
import Boxing
import Emit
import HeapChecks
import HeapElementKinds
import HeapKinds
import HeapPages
import HeapState
import ItemLayouts
import kava.KavaTypes

HeapBlockCheck :: [].{

	## `runtime_heap_block`: the header `rax` of the block at `r9`, whose block
	## size is `r10`, checked: a kind's code, no mark, and asked for more than
	## `rdi` bytes with its header and at most the block size. The block's
	## first byte past the header and its last byte must each find the block
	## by `HeapPages.block_start`. It counts the block, its bytes asked and its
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
			Emit.jcc(Ae, HeapChecks.bad("item_kind")),
			Emit.cmp_imm(Rax, HeapElementKinds.element_code(Int32)),
			Emit.jcc(Ne, "runtime_heap_block_next"),
			Emit.to_xmm(Xmm0, Rdx),
			Instruction(Cvttsd2si32({ to: Rsi, from: Xmm0 })),
			Instruction(Cvtsi2sd32({ to: Xmm1, from: Rsi })),
			Instruction(MovqFromXmm({ to: Rsi, from: Xmm1 })),
			Emit.cmp(Rsi, Rdx),
			Emit.jcc(Ne, HeapChecks.bad("item_kind")),
			Emit.mark("runtime_heap_block_next"),
			Emit.plus_imm(Rdi, 8),
			Emit.minus_imm(Rcx, 1),
			Emit.jmp("runtime_heap_block_item"),
			Emit.mark("runtime_heap_block_checked"),
			Emit.ret,
		],
		HeapKinds.raw_records.map(raw_items_check_items).join(),
	].join()
}

## The element kinds whose arrays' items the walk checks: every one but
## `Values`, which holds any item.
items_checked : HeapElementKinds.ElementKind -> Bool
items_checked = |element|
	match element {
		Int32 => True
		Numbers => True
		Values => False
	}

## The walk's exact test of the kind's code in `rax`: an array whose items
## it checks goes on, and every other code to `runtime_heap_block_checked`.
items_checked_kinds_items : List(Assembly.Statement)
items_checked_kinds_items = {
	codes = HeapElementKinds.element_kinds.keep_if(items_checked).map(HeapElementKinds.element_code)
	# A raw record has its items checked by its layout's rule
	# (`raw_items_check_items`).
	var $out =
		HeapKinds.raw_records
			.map(
				|raw| [
					Emit.cmp_imm(Rax, HeapKinds.kind_code(raw.record)),
					Emit.jcc(E, raw_check_label(raw.record)),
				],
			)
			.join()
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
	Emit.cmp_imm(Rcx, HeapKinds.lowest_code),
	Emit.jcc(B, HeapChecks.bad("header_kind")),
	Emit.cmp_imm(Rcx, HeapKinds.highest_code),
	Emit.jcc(A, HeapChecks.bad("header_kind")),
	Emit.shl(Rax, 16),
	Emit.shr(Rax, 16),
	Emit.mov(Rdx, Rax),
	Emit.bit_and_imm(Rdx, 7),
	Emit.jcc(Ne, HeapChecks.bad("header_odd")),
	Emit.lea(Rdx, Emit.mem(Rax, 8)),
	Emit.cmp(Rdx, Rdi),
	Emit.jcc(Be, HeapChecks.bad("header_small")),
	Emit.cmp(Rdx, R10),
	Emit.jcc(A, HeapChecks.bad("header_big")),
	Emit.load(Rdx, HeapState.asked_place),
	Emit.plus(Rdx, Rax),
	Emit.store(HeapState.asked_place, Rdx),
	Emit.load(Rdx, HeapState.held_place),
	Emit.plus(Rdx, R10),
	Emit.store(HeapState.held_place, Rdx),
	Emit.load(Rdx, HeapState.blocks_place),
	Emit.plus_imm(Rdx, 1),
	Emit.store(HeapState.blocks_place, Rdx),
	Emit.lea(Rdi, Emit.mem(R9, 8)),
	Emit.call(HeapPages.block_start),
	Emit.cmp(Rax, R9),
	Emit.jcc(Ne, HeapChecks.bad("header_start")),
	Emit.lea(
		Rdi,
		Emit.mem_index({
			base: R9,
			index: R10,
			displacement: -1,
		}),
	),
	Emit.call(HeapPages.block_start),
	Emit.cmp(Rax, R9),
	Emit.jcc(Ne, HeapChecks.bad("header_start")),
]

## The walk's check of the pointer words of the record at `r9` (the
## header's checks passed): each kind with pointer words goes to its own
## checks, as `pointer_checks` lists them, and every other kind past. It
## changes `rax`, `rcx`, `rdx`, `rsi` and `rdi`, and keeps `r9` and `r10`.
pointers_check_items : List(Assembly.Statement)
pointers_check_items = {
	pointed = HeapKinds.kinds.keep_if(|kind| !HeapKinds.kind_layout(kind).trace.pointers.is_empty())
	dispatch =
		pointed
			.map(
				|kind| [
					Emit.cmp_imm(Rax, HeapKinds.kind_code(kind)),
					Emit.jcc(E, "runtime_heap_pointers_${HeapKinds.kind_word(kind)}"),
				],
			)
			.join()
	checks =
		pointed
			.map(
				|kind| {
					words =
						HeapKinds.kind_layout(kind).trace.pointers
							.map(|pointer| pointer_check_items(kind, pointer))
							.join()
					[
						[Emit.mark("runtime_heap_pointers_${HeapKinds.kind_word(kind)}")],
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
pointer_check_items : HeapKinds.BlockKind, HeapKinds.Pointer -> List(Assembly.Statement)
pointer_check_items = |kind, { at, name: _, allowed_kinds, counted }| {
	label = "runtime_heap_pointer_${HeapKinds.kind_word(kind)}_${at.to_str()}"
	failed = |what| HeapChecks.bad(HeapChecks.pointer_check({ kind, at, what }))
	allowed =
		allowed_kinds
			.map(
				|target| [
					Emit.cmp_imm(Rdx, HeapKinds.kind_code(target)),
					Emit.jcc(E, "${label}_kind"),
				],
			)
			.join()
	counted_items =
		match counted {
			Uncounted => []
			LengthAndCapacity => counted_check_items(kind, { at, item_shift: 3 })
			LengthAndCapacityBytes => counted_check_items(kind, { at, item_shift: 0 })
		}
	[
		[
			Emit.load(Rdi, Emit.mem(R9, 8 + at)),
			Emit.call(HeapPages.block_start),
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
			Emit.load(Rdx, HeapState.count_entry(Rcx)),
			Emit.test(Rdx, Rdx),
			Emit.jcc(E, "${label}_live"),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.imm(Rax, HeapKinds.mark_bit),
			Emit.test(Rdx, Rax),
			Emit.jcc(E, failed("dead")),
			# The address lies within the block's bytes asked, from the first
			# past its header to their end (an empty room's address), in `rdx`.
			Emit.mark("${label}_live"),
			Emit.lea(Rax, Emit.mem(Rsi, 8)),
			Emit.cmp(Rdi, Rax),
			Emit.jcc(B, failed("outside")),
			Emit.load(Rdx, Emit.mem(Rsi, 0)),
			Emit.shl(Rdx, HeapKinds.asked_shift),
			Emit.shr(Rdx, HeapKinds.asked_shift),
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
		counted_items,
	].join()
}

## The counts' checks of the pointer word at `at` of the record at `r9`, of
## kind `kind`, its items `1 << item_shift` bytes each: the room from the
## address to the end of the bytes asked (the address lies within them, so it
## never wraps) holds the capacity's items; the length is at most the
## capacity.
counted_check_items : HeapKinds.BlockKind, { at : I64, item_shift : U8 } -> List(Assembly.Statement)
counted_check_items = |kind, { at, item_shift }| {
	failed = |what| HeapChecks.bad(HeapChecks.pointer_check({ kind, at, what }))
	[
		Emit.minus(Rdx, Rdi),
		Emit.shr(Rdx, item_shift),
		Emit.load(Rax, Emit.mem(R9, 16)),
		Emit.cmp(Rax, Rdx),
		Emit.jcc(A, failed("room")),
		Emit.load(Rax, Emit.mem(R9, 8)),
		Emit.load(Rcx, Emit.mem(R9, 16)),
		Emit.cmp(Rax, Rcx),
		Emit.jcc(A, failed("length")),
	]
}

## The label of a raw record's items check.
raw_check_label : HeapKinds.BlockKind -> Str
raw_check_label = |record| "runtime_heap_block_${HeapKinds.kind_word(record)}"

## A raw record's items, each below its length, checked by its layout's
## rule: a byte is 0 or 1 (`Bytes`), a word an int64 within ±(2^53 - 1)
## (`Words64`, kava's i64). The record's length is at `r9 + 8`
## and its items' address at `r9 + 24` (`r9` its header).
raw_items_check_items : {
	layout : ItemLayouts.ItemLayout,
	record : HeapKinds.BlockKind,
} -> List(Assembly.Statement)
raw_items_check_items = |{ layout, record }| {
	label = raw_check_label(record)
	item = "${label}_item"
	checked =
		match layout {
			Bytes => [
				Emit.byte_load(Rdx, Emit.mem(Rdi, 0)),
				Emit.cmp_imm(Rdx, 1),
				Emit.jcc(A, HeapChecks.bad("item_kind")),
			]
			# Within ±(2^53 - 1) (KavaTypes' `safe_integer_range`) exactly when
			# the word plus 2^53 - 1, unsigned, is at most 2^54 - 2.
			Words64 => [
				Emit.load(Rdx, Emit.mem(Rdi, 0)),
				Emit.imm(Rsi, KavaTypes.safe_integer_range.high),
				Emit.plus(Rdx, Rsi),
				Emit.imm(Rsi, KavaTypes.safe_integer_range.high * 2),
				Emit.cmp(Rdx, Rsi),
				Emit.jcc(A, HeapChecks.bad("item_kind")),
			]
			Words32 | Doubles | Boxed => crash "HeapBlockCheck: no items check for this layout"
		}
	[
		[
			Emit.mark(label),
			Emit.load(Rcx, Emit.mem(R9, 8)),
			Emit.load(Rdi, Emit.mem(R9, 24)),
			Emit.mark(item),
			Emit.test(Rcx, Rcx),
			Emit.jcc(E, "runtime_heap_block_checked"),
		],
		checked,
		[
			Emit.plus_imm(Rdi, ItemLayouts.stride(layout).to_i64_wrap()),
			Emit.minus_imm(Rcx, 1),
			Emit.jmp(item),
		],
	].join()
}
