## This module holds the runtime's routines for an array whose items are
## laid out raw (x86/ARRAY_LAYOUTS.md: any ItemLayouts layout but `Boxed`),
## and the code the lowering makes, reads, stores and grows such an item
## with: one entry a layout (`RawArrays.layout_code`), so a layout is added
## as an entry, not as an arm at each site (x86/ARRAY_LAYOUTS.md, §3,
## group B). `Bytes` is the one entry: a `boolean[]`, its record a HeapKinds
## `BooleanBytes` (its length, its capacity in items, its items' address,
## then room for its first items, one byte each, 0 or 1), its outgrown items
## a `RawItems` block, and its value's tag `Boxing.raw_array_tag`.
##
## Only code that knows the layout reads its items: the lowering's in-line
## reads, writes, `length` and `push` (IndexLowering, BuiltinLowering), and
## these routines. `console.log` (Inspect's `runtime_inspect`) and `join`
## read a boxed copy of the items (`boxed`), an `Array` of the booleans, and
## then write it as they write any array, so what they print is what they
## print of a boxed array of the same items, by construction. LaidOut.roc
## decides, before the lowering, which programs lay `boolean[]` out as
## bytes, so no other code meets one.
import Assembly
import Boxing
import Emit
import Heap
import ItemLayouts
import LoweringBasics
import Runtime
import RuntimeBuilders
import X86

RawArrays :: [].{

	## A layout's routines, each by its label, and the code that makes,
	## reads and stores one of its items:
	## - `made`: makes an array of `rdi` items, each zero (`false`), its boxed
	##   value in `rax`; it changes `rcx`, `rdx` and `rdi`, and may collect;
	## - `pushed`: pushes the item `rsi` (made by `prepared`) onto the array
	##   whose record (untagged) is in `rdi`, growing its items to twice its
	##   capacity when they are full, its new length in `rax`; it keeps `rdi`,
	##   changes `rcx`, `rsi`, `r8` and `r9`, and may collect;
	## - `stored_at_end`: writes the item `rsi` at the place whose double is
	##   in `rdx` of the array whose boxed value is in `rdi`, where the place
	##   is the length (an append); any other place stops by name, since
	##   kava's checks trap a write past the length first; it may collect;
	## - `boxed`: gives, in `rax`, a boxed `Array` of the items of the array
	##   whose boxed value is in `rdi`, what `console.log` and `join` write;
	##   it changes `rcx`, `rdx`, `rsi`, `rdi`, `r8` and `r9`, and may collect;
	## - `outside_stop`: the stop of a read or a write outside the items,
	##   which kava's checks trap first;
	## - `item_kind`: the kind of an item read (`valued`);
	## - `phrase`: the array's words in a refusal's text;
	## - `prepared`: the statements that make a value's bits, in a register,
	##   its item's (a boolean's low bit);
	## - `stored`: the statements that store the item in `rax`, made by
	##   `prepared`, at a place;
	## - `valued`: the statements that load the item at a place into `rax` as
	##   a value's bits; they change `rcx`;
	## - `indexed_place`: the item `rcx` of the items whose address is in
	##   `r8`; `literal_place`: the item at a known index of them.
	LayoutCode : {
		made : Str,
		pushed : Str,
		stored_at_end : Str,
		boxed : Str,
		outside_stop : Str,
		item_kind : LoweringBasics.Kind,
		phrase : Str,
		prepared : X86.Register -> List(Assembly.Statement),
		stored : X86.Mem -> List(Assembly.Statement),
		valued : X86.Mem -> List(Assembly.Statement),
		indexed_place : X86.Mem,
		literal_place : U64 -> X86.Mem,
	}

	## **A RAW LAYOUT'S CODE, ITS ONE HOME.** `Bytes` is the only raw layout
	## laid out today (ItemLayouts' `laid_out_items`); any other has no code
	## yet, and the lowering never meets one (LoweringBasics' `raw_layout`).
	layout_code : ItemLayouts.ItemLayout -> RawArrays.LayoutCode
	layout_code = |layout|
		match layout {
			Bytes => {
				made: bytes_made,
				pushed: bytes_pushed,
				stored_at_end: bytes_stored_at_end,
				boxed: bytes_boxed,
				outside_stop: bytes_outside_stop,
				item_kind: Boolean,
				phrase: "a boolean[] laid out as bytes",
				prepared: |register| [Emit.bit_and_imm(register, 1)],
				stored: |place| [Emit.byte_store(place, Al)],
				valued: |place| [
					Emit.byte_load(Rax, place),
					Emit.imm(Rcx, Boxing.false_bits),
					Emit.plus(Rax, Rcx),
				],
				indexed_place: Emit.mem_index({
					base: R8,
					index: Rcx,
					displacement: 0,
				}),
				literal_place: |index| Emit.mem(R8, index.to_i64_wrap()),
			}
			Words32 | Words64 | Doubles | Boxed =>
				crash "RawArrays.layout_code: no code for this layout yet"
		}

	## Every routine, in one list for RuntimeCode.
	items : List(Assembly.Statement)
	items = [
		new_bytes_items,
		push_byte_items,
		store_statements_at_end,
		boxed_bytes_items,
		outside_items,
	].join()
}

bytes_made : Str
bytes_made = "runtime_new_bytes"

bytes_pushed : Str
bytes_pushed = "runtime_push_byte"

bytes_stored_at_end : Str
bytes_stored_at_end = "runtime_store_byte_at_end"

bytes_boxed : Str
bytes_boxed = "runtime_boxed_bytes"

bytes_outside_stop : Str
bytes_outside_stop = "runtime_bytes_outside"

## `runtime_new_bytes`: the count in `rdi`.
new_bytes_items : List(Assembly.Statement)
new_bytes_items =
	[
		Emit.mark(bytes_made),
		# A count of 2^28 or more asks for more than the heap's 2 GiB.
		Emit.mov(Rcx, Rdi),
		Emit.shr(Rcx, 28),
		Emit.jcc(Ne, Heap.too_big),
		Emit.save(Rdi),
		Emit.mov(Rcx, Rdi),
		Emit.plus_imm(Rcx, 7),
		Emit.bit_and_imm(Rcx, -8),
		Emit.cmp_imm(Rcx, 8),
		Emit.jcc(Ae, "runtime_new_bytes_sized"),
		Emit.imm(Rcx, 8),
		Emit.mark("runtime_new_bytes_sized"),
		Emit.save(Rcx),
		Emit.lea(Rdi, Emit.mem(Rcx, 24)),
		Emit.call(Heap.allocate(BooleanBytes)),
		Emit.restore(Rcx),
		Emit.restore(Rdx),
		Emit.store(Emit.mem(Rax, 0), Rdx),
		Emit.store(Emit.mem(Rax, 8), Rcx),
		Emit.lea(Rdx, Emit.mem(Rax, 24)),
		Emit.store(Emit.mem(Rax, 16), Rdx),
	]
		.concat(RuntimeBuilders.boxed_items(Boxing.raw_array_tag))
		.append(Emit.ret)

## `runtime_push_byte`: the record in `rdi`, the byte in `rsi`. Grown, the
## items are copied to a `RawItems` block twice the capacity, which the
## allocator hands out zeroed; the record is held on the stack across the
## allocation, so a collection finds it.
push_byte_items : List(Assembly.Statement)
push_byte_items = [
	Emit.mark(bytes_pushed),
	Emit.load(Rcx, Emit.mem(Rdi, 0)),
	Emit.load(R8, Emit.mem(Rdi, 8)),
	Emit.cmp(Rcx, R8),
	Emit.jcc(B, "runtime_push_byte_room"),
	Emit.save(Rdi),
	Emit.save(Rsi),
	Emit.mov(Rdi, R8),
	Emit.plus(Rdi, Rdi),
	Emit.call(Heap.allocate(RawItems)),
	Emit.restore(Rsi),
	Emit.restore(Rdi),
	Emit.load(R8, Emit.mem(Rdi, 8)),
	Emit.plus(R8, R8),
	Emit.store(Emit.mem(Rdi, 8), R8),
	Emit.save(Rsi),
	Emit.load(Rcx, Emit.mem(Rdi, 0)),
	Emit.load(Rsi, Emit.mem(Rdi, 16)),
	Emit.mov(R9, Rdi),
	Emit.mov(Rdi, Rax),
	Instruction(RepMovsb),
	Emit.store(Emit.mem(R9, 16), Rax),
	Emit.mov(Rdi, R9),
	Emit.restore(Rsi),
	Emit.mark("runtime_push_byte_room"),
	Emit.load(Rcx, Emit.mem(Rdi, 0)),
	Emit.load(R8, Emit.mem(Rdi, 16)),
	Emit.mov(Rax, Rsi),
	Emit.byte_store(
		Emit.mem_index({
			base: R8,
			index: Rcx,
			displacement: 0,
		}),
		Al,
	),
	Emit.plus_imm(Rcx, 1),
	Emit.store(Emit.mem(Rdi, 0), Rcx),
	Emit.mov(Rax, Rcx),
	Emit.ret,
]

## `runtime_store_byte_at_end`: the boxed array in `rdi`, the byte in
## `rsi`, the place's double in `rdx`. The place must be the length, a
## whole number, or the program stops.
store_statements_at_end : List(Assembly.Statement)
store_statements_at_end =
	[[Emit.mark(bytes_stored_at_end)], RuntimeBuilders.unboxed_items(Rdi)]
		.join()
		.concat([
			Emit.to_xmm(Xmm0, Rdx),
			Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
			Instruction(Cvtsi2sd({ to: Xmm1, from: Rcx })),
			Instruction(MovqFromXmm({ to: R8, from: Xmm1 })),
			Emit.cmp(R8, Rdx),
			Emit.jcc(Ne, bytes_outside_stop),
			Emit.load(R8, Emit.mem(Rdi, 0)),
			Emit.cmp(Rcx, R8),
			Emit.jcc(Ne, bytes_outside_stop),
			Emit.jmp(bytes_pushed),
		])

## `runtime_boxed_bytes`: the boxed `boolean[]` in `rdi`. It is held on the
## stack across the new array's allocation, so a collection finds it.
boxed_bytes_items : List(Assembly.Statement)
boxed_bytes_items =
	[
		[
			Emit.mark(bytes_boxed),
			Emit.save(Rdi),
			Emit.mov(Rax, Rdi),
		],
		RuntimeBuilders.unboxed_items(Rax),
		[
			Emit.load(Rdi, Emit.mem(Rax, 0)),
			Emit.call(Runtime.new_array),
			Emit.restore(Rsi),
		],
		RuntimeBuilders.unboxed_items(Rsi),
		[Emit.mov(Rdx, Rax)],
		RuntimeBuilders.unboxed_items(Rdx),
		[
			Emit.load(R8, Emit.mem(Rdx, 16)),
			Emit.load(R9, Emit.mem(Rsi, 16)),
			Emit.load(Rcx, Emit.mem(Rsi, 0)),
			Emit.imm(Rdi, Boxing.false_bits),
			Emit.mark("runtime_boxed_bytes_item"),
			Emit.test(Rcx, Rcx),
			Emit.jcc(E, "runtime_boxed_bytes_done"),
			Emit.minus_imm(Rcx, 1),
			Emit.byte_load(
				Rdx,
				Emit.mem_index({
					base: R9,
					index: Rcx,
					displacement: 0,
				}),
			),
			Emit.plus(Rdx, Rdi),
			Emit.store(RuntimeBuilders.listed_item(Rcx), Rdx),
			Emit.jmp("runtime_boxed_bytes_item"),
			Emit.mark("runtime_boxed_bytes_done"),
			Emit.ret,
		],
	].join()

## The stop of a read or a write outside a `boolean[]`'s items.
outside_items : List(Assembly.Statement)
outside_items =
	[Emit.mark(bytes_outside_stop)]
		.concat(RuntimeBuilders.stopping_items("runtime_text_bytes_outside"))
