## This module holds the detail a heap check's stop writes: the subject
## the check keeps (a block, a page or a free list's block) and the routine
## that writes it after the check's text.
import Assembly
import Emit
import HeapKinds
import HeapState
import RuntimeBuilders

HeapDetail :: [].{

	## The routine that writes, after a heap check's text, the block or the
	## page it found wrong (`detail_items`).
	detail : Str
	detail = "runtime_heap_detail"

	## The routines the detail calls, which a stop's callees must name.
	detail_calls : List(Str)
	detail_calls = [HeapDetail.detail, detail_text, detail_hex]

	## The three stops that keep a check's subject, a block at `r9`, a page at
	## `r8` or a free list's block at `r9`, then go to the heap's stop, `rsi`
	## kept.
	subject_stops_items : List(Assembly.Statement)
	subject_stops_items = [
		Emit.mark(RuntimeBuilders.heap_block_stop),
		Emit.store(HeapState.subject_place, R9),
		Emit.imm(Rax, subject_code(Block)),
		Emit.store(HeapState.subject_kind_place, Rax),
		Emit.jmp(RuntimeBuilders.heap_stop),
		Emit.mark(RuntimeBuilders.heap_page_stop),
		Emit.store(HeapState.subject_place, R8),
		Emit.imm(Rax, subject_code(Page)),
		Emit.store(HeapState.subject_kind_place, Rax),
		Emit.jmp(RuntimeBuilders.heap_stop),
		Emit.mark(RuntimeBuilders.heap_address_stop),
		Emit.store(HeapState.subject_place, R9),
		Emit.imm(Rax, subject_code(Address)),
		Emit.store(HeapState.subject_kind_place, Rax),
		Emit.jmp(RuntimeBuilders.heap_stop),
	]

	## The label of a kind's word, as a stop's detail writes it.
	kind_text : HeapKinds.BlockKind -> Str
	kind_text = |kind| "runtime_text_heap_kind_${HeapKinds.kind_word(kind)}"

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
			HeapKinds.kinds
				.map(
					|kind| {
						past = "runtime_heap_detail_past_${HeapKinds.kind_word(kind)}"
						[
							Emit.cmp_imm(Rax, HeapKinds.kind_code(kind)),
							Emit.jcc(Ne, past),
							Emit.address_of(Rsi, HeapDetail.kind_text(kind)),
							Emit.jmp("runtime_heap_detail_named"),
							Emit.mark(past),
						]
					},
				)
				.join()
		[
			[
				Emit.mark(HeapDetail.detail),
				Emit.load(Rax, HeapState.subject_kind_place),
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
			[Emit.load(R8, HeapState.subject_place), Emit.call(detail_hex)],
			written("runtime_text_heap_closed"),
			[Emit.ret, Emit.mark("runtime_heap_detail_page")],
			written("runtime_text_heap_page"),
			[Emit.load(R8, HeapState.subject_place), Emit.call(detail_hex)],
			written("runtime_text_heap_closed"),
			[Emit.ret, Emit.mark("runtime_heap_detail_block")],
			written("runtime_text_heap_block"),
			[Emit.load(R8, HeapState.subject_place), Emit.call(detail_hex)],
			written("runtime_text_heap_of_kind"),
			[
				Emit.load(Rax, HeapState.subject_place),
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
				Emit.load(R8, HeapState.subject_place),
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
}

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

## The detail's routines: the text whose address is in `rsi` written to
## stderr, and the 16 hex digits of `r8`.
detail_text : Str
detail_text = "runtime_heap_detail_text"

detail_hex : Str
detail_hex = "runtime_heap_detail_hex"
