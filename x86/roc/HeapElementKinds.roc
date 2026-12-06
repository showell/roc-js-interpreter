## This module holds an array's element kind, which its record's header
## holds, and the code that keeps it true as items are stored.
##
## **AN ARRAY'S HEADER SAYS WHAT ITS ITEMS ARE** (`HeapElementKinds.ElementKind`): its
## record's block is an `Int32Array` (every item a double holding a whole
## number from -2^31 to 2^31 - 1, never -0), a `NumbersArray` (every item a
## double) or an `Array` (any values). The items stay NaN-boxed values
## whichever it is, so every routine reads them as it would any array's. A
## kind only falls, from Int32 to Numbers to Values, and every store keeps
## it true (`HeapElementKinds.kind_kept_items`, `HeapElementKinds.keep_item_kind`): a store of a
## number that isn't such a whole number lowers Int32 to Numbers, and a
## store of anything but a number lowers either to Values. The kind's code
## fits the header's byte 6, so a lowering is one byte stored. The heap
## walk holds every Int32 and Numbers array's items to its kind.
import Assembly
import Boxing
import Emit
import HeapKinds
import RuntimeBuilders
import X86

HeapElementKinds :: [].{

	## What every item of an array holds, as its record's header says (the
	## module's header): its codes fall as the kind does, Int32 the highest.
	ElementKind := [Int32, Numbers, Values]

	## The code of an element kind's block kind, which its header holds.
	element_code : HeapElementKinds.ElementKind -> I64
	element_code = |element|
		match element {
			Int32 => HeapKinds.kind_code(Int32Array)
			Numbers => HeapKinds.kind_code(NumbersArray)
			Values => HeapKinds.kind_code(Array)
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
		stored : HeapElementKinds.ItemStored,
		label : Str,
	} -> List(Assembly.Statement)
	kind_kept_items = |{ bits, stored, label }| {
		place = HeapElementKinds.element_kind_place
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
			NotNumber => [
				Emit.imm(Rdx, HeapElementKinds.element_code(Values)),
				Emit.byte_store(place, Dl),
			]
			Number =>
				[
					Emit.byte_load(Rdx, place),
					Emit.cmp_imm(Rdx, HeapElementKinds.element_code(Int32)),
					Emit.jcc(Ne, kept),
				]
					.concat(int32_tested)
					.concat([
						Emit.imm(Rdx, HeapElementKinds.element_code(Numbers)),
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
						Emit.cmp_imm(Rdx, HeapElementKinds.element_code(Values)),
						Emit.jcc(E, kept),
						Emit.mov(Rcx, bits),
						Emit.shr(Rcx, Boxing.tag_shift),
						Emit.cmp_imm(Rcx, Boxing.first_tag),
						Emit.jcc(Ae, to_values),
						Emit.cmp_imm(Rdx, HeapElementKinds.element_code(Numbers)),
						Emit.jcc(E, kept),
						Emit.imm(Rdx, HeapElementKinds.element_code(Numbers)),
						Emit.jmp(lowered),
						Emit.mark(to_values),
						Emit.imm(Rdx, HeapElementKinds.element_code(Values)),
						Emit.mark(lowered),
						Emit.byte_store(place, Dl),
						Emit.mark(kept),
					])
		}
	}

	## The routine that keeps the element kind of the array whose record's
	## address is in `rdi` true of the value in `rsi`, as
	## `HeapElementKinds.kind_kept_items` does. It keeps every register.
	keep_item_kind : Str
	keep_item_kind = "runtime_keep_item_kind"

	## The routine that gives the array whose boxed bits are in `rax`, its
	## items just made, the element kind they hold: Int32 when each is a whole
	## number of 32 bits, else Numbers when each is a number, else Values. It
	## keeps `rax`, and changes `rcx`, `rdx`, `rsi`, `rdi`, `r8`, `r9`, `xmm0`
	## and `xmm1`.
	find_element_kind : Str
	find_element_kind = "runtime_find_element_kind"

	## `runtime_keep_item_kind`: `HeapElementKinds.kind_kept_items` of the record in `rdi`
	## and the value in `rsi`, with the registers it changes saved around it.
	keep_item_kind_items : List(Assembly.Statement)
	keep_item_kind_items =
		[
			Emit.mark(HeapElementKinds.keep_item_kind),
			Emit.save(Rcx),
			Emit.save(Rdx),
			Instruction(MovqFromXmm({ to: Rcx, from: Xmm0 })),
			Emit.save(Rcx),
			Instruction(MovqFromXmm({ to: Rcx, from: Xmm1 })),
			Emit.save(Rcx),
		]
			.concat(
				HeapElementKinds.kind_kept_items({
					bits: Rsi,
					stored: Value,
					label: HeapElementKinds.keep_item_kind,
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
			[Emit.mark(HeapElementKinds.find_element_kind), Emit.mov(Rdi, Rax)],
			RuntimeBuilders.unboxed_items(Rdi),
			[
				Emit.imm(Rcx, HeapElementKinds.element_code(Int32)),
				Emit.byte_store(HeapElementKinds.element_kind_place, Cl),
				Emit.load(R8, Emit.mem(Rdi, 16)),
				Emit.load(R9, Emit.mem(Rdi, 0)),
				Emit.mark("runtime_find_element_kind_item"),
				Emit.test(R9, R9),
				Emit.jcc(E, "runtime_find_element_kind_found"),
				Emit.load(Rsi, Emit.mem(R8, 0)),
			],
			HeapElementKinds.kind_kept_items({
				bits: Rsi,
				stored: Value,
				label: HeapElementKinds.find_element_kind,
			}),
			[
				Emit.plus_imm(R8, 8),
				Emit.minus_imm(R9, 1),
				Emit.jmp("runtime_find_element_kind_item"),
				Emit.mark("runtime_find_element_kind_found"),
				Emit.ret,
			],
		].join()

	## Every element kind, highest first.
	element_kinds : List(HeapElementKinds.ElementKind)
	element_kinds = [Int32, Numbers, Values]
}

## A kind only falls, so its codes fall with it, and each fits the header's
## byte that `HeapElementKinds.element_kind_place` names.
expect {
	codes = HeapElementKinds.element_kinds.map(HeapElementKinds.element_code)
	codes == [15, 14, 2] and codes.all(|code| code < 256)
}
