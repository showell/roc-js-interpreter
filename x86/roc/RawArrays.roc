## This module holds what js-x86 knows of an array whose items are laid out
## raw (x86/ARRAY_LAYOUTS.md: any ItemLayouts layout but `Boxed`): each raw
## layout's facts (`raw_layouts`), the lowering's code for one of its items
## (`RawArrays.lowering_of`), and its runtime routines, each made by one
## generator from those facts (`RawArrays.items`), so a layout is one entry,
## not an arm at each site or a copy of each routine (x86/ARRAY_LAYOUTS.md,
## §3, group B). An item's width has one home, ItemLayouts' `shift`.
##
## `Bytes` is the one entry: a `boolean[]`, its record a HeapKinds
## `BooleanBytes` (its length, its capacity in items, its items' address,
## then room for its first items, one byte each, 0 or 1), its outgrown items
## a `RawItems` block, and its value's tag `Boxing.raw_array_tag`.
##
## Only code that knows the layout reads its items: the lowering's in-line
## reads, writes, `length` and `push` (IndexLowering, BuiltinLowering), and
## these routines. `console.log` (Inspect's `runtime_inspect`) and `join`
## read a boxed copy of the items (`boxed_label`), an `Array` of their
## values, and then write it as they write any array, so what they print is
## what they print of a boxed array of the same items, by construction.
## LaidOut.roc decides, before the lowering, which programs lay an array out
## raw, so no other code meets one.
import Assembly
import Boxing
import Emit
import Heap
import HeapKinds
import ItemLayouts
import kava.KavaTypes
import LoweringBasics
import Runtime
import RuntimeBuilders
import X86

RawArrays :: [].{

	## What the lowering knows of a raw layout:
	## - `layout`, which places are built from (`indexed_place`,
	##   `literal_place`, by ItemLayouts' `shift`);
	## - the labels of its routines (`RawArrays.items`): `made_label` makes an
	##   array of `rdi` items, each zero, its boxed value in `rax`;
	##   `pushed_label` pushes the item `rsi` (made by `prepared`) onto the
	##   array whose record (untagged) is in `rdi`, its new length in `rax`;
	##   `stored_at_end_label` writes the item `rsi` at the place whose double
	##   is in `rdx` of the array whose boxed value is in `rdi`, where the place
	##   is the length, and stops at any other; `boxed_label` gives, in `rax`,
	##   a boxed `Array` of the items of the array whose boxed value is in
	##   `rdi`; `outside_stop_label` stops a read or write outside the items,
	##   which kava's checks trap first. Each may collect but the stop;
	## - `item_kind`, the kind of an item read (`valued`);
	## - `refusal_name`, the array's words in a refusal's text;
	## - `methods`, the methods the lowering takes on such an array;
	## - `prints`, whether `console.log` writes one (its boxed copy);
	## - `walks`, whether `for ... of` walks one laid out (an `i64[]`'s words
	##   don't yet: a walked one stays boxed, where the lowering's own
	##   analysis gives its items a range, x86/ARRAY_LAYOUTS.md, W1b);
	## - `prepared`: the statements that make the bits of a value of a kind,
	##   in a register, its item's (a boolean's low bit; an i64's integer,
	##   made from a double's bits unless the kind is an `Integer`, exact,
	##   since kava proved it an i64);
	## - `stored`: the statements that store the item in `rax`, made by
	##   `prepared`, at a place;
	## - `valued`: the statements that load the item at a place into `rax` as
	##   a value's bits; they change `rcx`.
	RawLowering : {
		layout : ItemLayouts.ItemLayout,
		made_label : Str,
		pushed_label : Str,
		stored_at_end_label : Str,
		boxed_label : Str,
		outside_stop_label : Str,
		item_kind : LoweringBasics.Kind,
		refusal_name : Str,
		methods : List(Str),
		prints : Bool,
		walks : Bool,
		prepared : {
			register : X86.Register,
			kind : LoweringBasics.Kind,
		} -> List(Assembly.Statement),
		stored : X86.Mem -> List(Assembly.Statement),
		valued : X86.Mem -> List(Assembly.Statement),
	}

	## **A RAW LAYOUT'S LOWERING, ITS ONE HOME**, made from its entry in
	## `raw_layouts`. A layout with no entry has no code yet, and the lowering
	## never meets one (LoweringBasics' `raw_layout`).
	lowering_of : ItemLayouts.ItemLayout -> RawArrays.RawLowering
	lowering_of = |layout| {
		raw =
			raw_layouts.find_first(|entry| entry.layout == layout)
				?? crash "RawArrays: no raw layout's code for this layout yet"
		{
			layout,
			made_label: routine_label(raw, Made),
			pushed_label: routine_label(raw, Pushed),
			stored_at_end_label: routine_label(raw, StoredAtEnd),
			boxed_label: routine_label(raw, Boxed),
			outside_stop_label: routine_label(raw, OutsideStop),
			item_kind: raw.item_kind,
			refusal_name: raw.refusal_name,
			methods: raw.methods,
			prints: raw.prints,
			walks: raw.walks,
			prepared: raw.prepared,
			stored: raw.stored,
			valued: raw.valued,
		}
	}

	## The lowering of a kind's array laid out raw, or `NotRaw` for any other
	## kind (LoweringBasics' `raw_layout`).
	of_kind : LoweringBasics.Kind -> Try(RawArrays.RawLowering, [NotRaw])
	of_kind = |kind| LoweringBasics.raw_layout(kind).map_ok(RawArrays.lowering_of)

	## Whether a kind is an array laid out raw whose items are `Integer`s, so
	## a store or a push takes an `Integer` value as it is.
	holds_integers : LoweringBasics.Kind -> Bool
	holds_integers = |kind|
		match RawArrays.of_kind(kind) {
			Ok(lowering) => LoweringBasics.is_integer(lowering.item_kind)
			Err(NotRaw) => False
		}

	## The item `rcx` of the items, laid out as `layout` says, whose address
	## is in `r8`.
	indexed_place : ItemLayouts.ItemLayout -> X86.Mem
	indexed_place = |layout| item_place(layout, R8)

	## The item at a known index of the items, laid out as `layout` says,
	## whose address is in `r8`.
	literal_place : ItemLayouts.ItemLayout, U64 -> X86.Mem
	literal_place = |layout, index|
		Emit.mem(R8, (index * ItemLayouts.stride(layout)).to_i64_wrap())

	## Every raw layout's routines, in one list for RuntimeCode.
	items : List(Assembly.Statement)
	items = raw_layouts.map(routines_of).join()
}

## One raw layout's facts, from which its lowering and its routines are
## made: its layout, its words in labels (an item's, `one`; the items',
## `many`), the least room its record holds, in bytes (its record's kind
## is HeapKinds' `raw_records`'),
## what the lowering knows (`RawLowering`'s fields of the same names), and
## how the boxed copy makes an item's value (`copied_setup_items` once, then
## `copied` for each item into a register, from a place, reading what the
## setup left in `rdi`).
RawLayout : {
	layout : ItemLayouts.ItemLayout,
	one : Str,
	many : Str,
	least_room : I64,
	item_kind : LoweringBasics.Kind,
	refusal_name : Str,
	methods : List(Str),
	prints : Bool,
	walks : Bool,
	prepared : { register : X86.Register, kind : LoweringBasics.Kind } -> List(Assembly.Statement),
	stored : X86.Mem -> List(Assembly.Statement),
	valued : X86.Mem -> List(Assembly.Statement),
	copied_setup_items : List(Assembly.Statement),
	copied : X86.Register, X86.Mem -> List(Assembly.Statement),
}

## **EVERY RAW LAYOUT, ONE ENTRY EACH.** A `boolean[]`'s bytes: an item is
## a value's low bit (`false` is ..02 and `true` ..03), and a value is the
## byte added to `false`'s bits. An `i64[]`'s words (slice W1a).
raw_layouts : List(RawLayout)
raw_layouts = [
	{
		layout: Bytes,
		one: "byte",
		many: "bytes",
		least_room: 8,
		item_kind: Boolean,
		refusal_name: "a boolean[] laid out as bytes",
		methods: ["push", "join"],
		prints: True,
		walks: True,
		prepared: |{ register, kind: _ }| [Emit.bit_and_imm(register, 1)],
		stored: |place| [Emit.byte_store(place, Al)],
		valued: |place| [
			Emit.byte_load(Rax, place),
			Emit.imm(Rcx, Boxing.false_bits),
			Emit.plus(Rax, Rcx),
		],
		copied_setup_items: [Emit.imm(Rdi, Boxing.false_bits)],
		copied: |to, place| [Emit.byte_load(to, place), Emit.plus(to, Rdi)],
	},
	# An `i64[]`'s words: an item is an int64 within ±(2^53 - 1), a value
	# its `Integer` (the lowering converts where a value's bits are a
	# double's), and the boxed copy's value its double.
	{
		layout: Words64,
		one: "word",
		many: "words",
		least_room: 32,
		item_kind: Integer(KavaTypes.integer_range(Whole64)),
		refusal_name: "an i64[] laid out as words",
		methods: ["push"],
		prints: False,
		walks: False,
		prepared: |{ register, kind }|
			if LoweringBasics.is_integer(kind) {
				[]
			} else {
				[Emit.to_xmm(Xmm0, register), Instruction(Cvttsd2si({ to: register, from: Xmm0 }))]
			},
		stored: |place| [Emit.store(place, Rax)],
		valued: |place| [Emit.load(Rax, place)],
		copied_setup_items: [],
		copied: |to, place| [
			Emit.load(to, place),
			Instruction(Cvtsi2sd({ to: Xmm0, from: to })),
			Instruction(MovqFromXmm({ to, from: Xmm0 })),
		],
	},
]

## The item `rcx` of the items, laid out as `layout` says, whose address is
## in `base`.
item_place : ItemLayouts.ItemLayout, X86.Register -> X86.Mem
item_place = |layout, base| {
	scale =
		match ItemLayouts.shift(layout) {
			0 => Times1
			1 => Times2
			2 => Times4
			_ => Times8
		}
	Based({
		base,
		index: Scaled({ reg: Rcx, scale }),
		displacement: 0,
	})
}

## The statements that scale a count in `register` from items to their
## bytes (`ToBytes`) or back (`ToItems`), by ItemLayouts' `shift`: none for
## one byte an item.
scaling_items : RawLayout,
{
	way : [ToBytes, ToItems],
	register : X86.Register,
} -> List(Assembly.Statement)
scaling_items = |raw, { way, register }| {
	shift = ItemLayouts.shift(raw.layout)
	if shift == 0 {
		[]
	} else {
		match way {
			ToBytes => [Emit.shl(register, shift)]
			ToItems => [Emit.shr(register, shift)]
		}
	}
}

## The label of a raw layout's routine, by its words.
routine_label : RawLayout, [Made, Pushed, StoredAtEnd, Boxed, OutsideStop] -> Str
routine_label = |raw, routine|
	match routine {
		Made => "runtime_new_${raw.many}"
		Pushed => "runtime_push_${raw.one}"
		StoredAtEnd => "runtime_store_${raw.one}_at_end"
		Boxed => "runtime_boxed_${raw.many}"
		OutsideStop => "runtime_${raw.many}_outside"
	}

## A raw layout's routines, in the order RuntimeCode has always laid them.
routines_of : RawLayout -> List(Assembly.Statement)
routines_of = |raw|
	[
		made_statements(raw),
		pushed_statements(raw),
		stored_at_end_statements(raw),
		boxed_statements(raw),
		outside_statements(raw),
	].join()

## `made_label`: the count in `rdi`. Its room is the items' bytes rounded up
## to 8, and at least `least_room`.
made_statements : RawLayout -> List(Assembly.Statement)
made_statements = |raw| {
	label = routine_label(raw, Made)
	sized = "${label}_sized"
	# The layout's record kind (HeapKinds' `raw_records`, its one home).
	record =
		match HeapKinds.raw_records.find_first(|entry| entry.layout == raw.layout) {
			Ok(entry) => entry.record
			Err(_) => crash "RawArrays: no raw record for this layout"
		}
	[
		[
			Emit.mark(label),
			# A count whose bytes are 2^28 or more asks for more than the
			# heap's 2 GiB.
			Emit.mov(Rcx, Rdi),
			Emit.shr(Rcx, 28 - ItemLayouts.shift(raw.layout)),
			Emit.jcc(Ne, Heap.too_big),
			Emit.save(Rdi),
			Emit.mov(Rcx, Rdi),
		],
		scaling_items(raw, { way: ToBytes, register: Rcx }),
		[
			Emit.plus_imm(Rcx, 7),
			Emit.bit_and_imm(Rcx, -8),
			Emit.cmp_imm(Rcx, raw.least_room),
			Emit.jcc(Ae, sized),
			Emit.imm(Rcx, raw.least_room),
			Emit.mark(sized),
			Emit.save(Rcx),
			Emit.lea(Rdi, Emit.mem(Rcx, 24)),
			Emit.call(Heap.allocate(record)),
			Emit.restore(Rcx),
			Emit.restore(Rdx),
		],
		scaling_items(raw, { way: ToItems, register: Rcx }),
		[
			Emit.store(Emit.mem(Rax, 0), Rdx),
			Emit.store(Emit.mem(Rax, 8), Rcx),
			Emit.lea(Rdx, Emit.mem(Rax, 24)),
			Emit.store(Emit.mem(Rax, 16), Rdx),
		],
		RuntimeBuilders.boxed_items(Boxing.raw_array_tag),
		[Emit.ret],
	].join()
}

## `pushed_label`: the record in `rdi`, the item in `rsi`. Grown, the items
## are copied to a `RawItems` block twice the capacity, which the allocator
## hands out zeroed; the record is held on the stack across the allocation,
## so a collection finds it.
pushed_statements : RawLayout -> List(Assembly.Statement)
pushed_statements = |raw| {
	label = routine_label(raw, Pushed)
	room = "${label}_room"
	[
		[
			Emit.mark(label),
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
			Emit.load(R8, Emit.mem(Rdi, 8)),
			Emit.cmp(Rcx, R8),
			Emit.jcc(B, room),
			Emit.save(Rdi),
			Emit.save(Rsi),
			Emit.mov(Rdi, R8),
			Emit.plus(Rdi, Rdi),
		],
		scaling_items(raw, { way: ToBytes, register: Rdi }),
		[
			Emit.call(Heap.allocate(RawItems)),
			Emit.restore(Rsi),
			Emit.restore(Rdi),
			Emit.load(R8, Emit.mem(Rdi, 8)),
			Emit.plus(R8, R8),
			Emit.store(Emit.mem(Rdi, 8), R8),
			Emit.save(Rsi),
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
		],
		scaling_items(raw, { way: ToBytes, register: Rcx }),
		[
			Emit.load(Rsi, Emit.mem(Rdi, 16)),
			Emit.mov(R9, Rdi),
			Emit.mov(Rdi, Rax),
			Instruction(RepMovsb),
			Emit.store(Emit.mem(R9, 16), Rax),
			Emit.mov(Rdi, R9),
			Emit.restore(Rsi),
			Emit.mark(room),
			Emit.load(Rcx, Emit.mem(Rdi, 0)),
			Emit.load(R8, Emit.mem(Rdi, 16)),
			Emit.mov(Rax, Rsi),
		],
		(raw.stored)(item_place(raw.layout, R8)),
		[
			Emit.plus_imm(Rcx, 1),
			Emit.store(Emit.mem(Rdi, 0), Rcx),
			Emit.mov(Rax, Rcx),
			Emit.ret,
		],
	].join()
}

## `stored_at_end_label`: the boxed array in `rdi`, the item in `rsi`, the
## place's double in `rdx`. The place must be the length, a whole number,
## or the program stops.
stored_at_end_statements : RawLayout -> List(Assembly.Statement)
stored_at_end_statements = |raw| {
	outside = routine_label(raw, OutsideStop)
	[
		[Emit.mark(routine_label(raw, StoredAtEnd))],
		RuntimeBuilders.unboxed_items(Rdi),
		[
			Emit.to_xmm(Xmm0, Rdx),
			Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
			Instruction(Cvtsi2sd({ to: Xmm1, from: Rcx })),
			Instruction(MovqFromXmm({ to: R8, from: Xmm1 })),
			Emit.cmp(R8, Rdx),
			Emit.jcc(Ne, outside),
			Emit.load(R8, Emit.mem(Rdi, 0)),
			Emit.cmp(Rcx, R8),
			Emit.jcc(Ne, outside),
			Emit.jmp(routine_label(raw, Pushed)),
		],
	].join()
}

## `boxed_label`: the boxed array in `rdi`. It is held on the stack across
## the new array's allocation, so a collection finds it.
boxed_statements : RawLayout -> List(Assembly.Statement)
boxed_statements = |raw| {
	label = routine_label(raw, Boxed)
	item = "${label}_item"
	done = "${label}_done"
	[
		[
			Emit.mark(label),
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
		],
		raw.copied_setup_items,
		[
			Emit.mark(item),
			Emit.test(Rcx, Rcx),
			Emit.jcc(E, done),
			Emit.minus_imm(Rcx, 1),
		],
		(raw.copied)(Rdx, item_place(raw.layout, R9)),
		[
			Emit.store(RuntimeBuilders.listed_item(Rcx), Rdx),
			Emit.jmp(item),
			Emit.mark(done),
			Emit.ret,
		],
	].join()
}

## The stop of a read or a write outside a raw array's items.
outside_statements : RawLayout -> List(Assembly.Statement)
outside_statements = |raw|
	[Emit.mark(routine_label(raw, OutsideStop))]
		.concat(RuntimeBuilders.stopping_items("runtime_text_${raw.many}_outside"))

## Each routine of every raw layout starts at its own label, and a byte's
## places scale by 1: the item `rcx` at `[r8 + rcx]`, the item 3 at
## `[r8 + 3]`.
expect {
	starts_at = |routine, label|
		match routine.first() {
			Ok(Mark(name)) => name == label
			_ => False
		}
	all_start =
		raw_layouts.all(
			|raw|
				starts_at(made_statements(raw), routine_label(raw, Made))
					and starts_at(pushed_statements(raw), routine_label(raw, Pushed))
					and starts_at(stored_at_end_statements(raw), routine_label(raw, StoredAtEnd))
					and starts_at(boxed_statements(raw), routine_label(raw, Boxed))
					and starts_at(outside_statements(raw), routine_label(raw, OutsideStop)),
		)
	literal = RawArrays.literal_place(Bytes, 3)
	indexed = RawArrays.indexed_place(Bytes)
	byte_places =
		match (literal, indexed) {
			(
				Based(
					{
						base: R8,
						index: NoIndex,
						displacement: 3,
					},
				),
				Based(
					{
						base: R8,
						index: Scaled({ reg: Rcx, scale: Times1 }),
						displacement: 0,
					},
				),
			) => True
			_ => False
		}
	all_start and byte_places
}
