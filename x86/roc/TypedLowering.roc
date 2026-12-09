## This module compiles what KavaScript's types make an integer's operations
## mean: an `i32`'s or an `i64`'s arithmetic traps past its type's range, an
## integer's `%` and `divTrunc` trap on a zero divisor, and a conversion
## (`toI32`, `toI64`) traps on a value its type can't hold, and an item
## read of a typed array of scalars traps outside the array (`bounds_items`,
## the index tested before the read), each ending the program as checked
## mode's trap does, with its message word for word (kava's `KavaFacts`).
##
## **A TRAP IS THE OPERATION'S MEANING, NOT A GUARD.** kava's type rules
## (kava/roc/KavaTyping.roc) prove every operand of these operations is of
## its type; the trap is what `+` on two `i32`s means, as in Roc
## (kava/README.md, "Numbers"). So the lowering takes each operation as it
## lowers it today, and checks the answer after it (`trapped`): an answer
## known as an `Integer` is tested as the integer it is (an `i32` by
## `movsxd` and a compare: its low 32 bits sign-extended give it back
## exactly when it is one; an `i64` by its distance from -(2^53 - 1)), and
## any other is a double, made an integer by `cvttsd2si` first, which is
## exact for every whole double below 2^63 and gives -2^63, out of both
## ranges, for any past it. An `Integer` whose range already lies within the
## type's needs no test at all, and the answer's range is narrowed to the
## type's after one, so a loop's counter stays an `i32` where it is.
##
## **THE TRAP ENDS THE PROGRAM** by `runtime_kava_trap`, the message's
## address in `rsi`: what was buffered is written, then the message and a
## newline to stderr, and the exit is 1, as checked mode's `$kava_trap`
## does; nothing catches it. A conversion's message holds its value,
## made a string as `+` makes one (`runtime_kava_conversion_trap`).
##
## **THE CONVERSIONS ARE NAMES KAVA RESERVES**, declared nowhere: a program
## with traps takes `toI32`, `toI64`, `toNumber`, `divTrunc`, `divFloor` and
## `wrapI32` as builtins
## (`conversion_way`). `toNumber`, and `toI64` of an `i32`, are the value
## itself; `toI32` and `toI64` of a wider value test it whole and in range;
## `divTrunc(a, b)` of two `Integer`s is a 64-bit `idiv`
## (`integer_quotient_items`), and of a double `Math.trunc(a / b)` on
## doubles, as strip mode writes it, its answer the `Integer` its test
## truncated, each with its zero divisor's trap before and its overflow's
## after; `divFloor` is the same, floored; `wrapI32` is ToInt32, the low 32
## bits. An `Integer`'s `%` is an `idiv` too (`trapped_remainder`). By a
## constant divisor, `divTrunc` and `%` are a multiply by a magic number
## instead (MagicDivision.roc), and a `divTrunc` and a `%` of the same two
## slots share one `idiv` (`shared_remainder`).
##
## **AN INTEGER HOLDS NO -0** (kava/LANGUAGE.md, "No -0"). An i32's or an
## i64's answer kept as a double is stored back from its truncation where
## doubles could make -0: `*`, unary `-`, `%`, the divisions and `toI32`
## and `toI64` of a double (`unsigned_items`).
##
## Every trap kava found must land on an instruction of the program
## (`unplaced`): one that doesn't is refused by name, never compiled
## without its trap.
import js.Ast
import js.Bytecode
import Assembly
import Boxing
import Emit
import LoweringBasics
import MagicDivision
import QuotientRange
import IntegerPower
import Runtime
import RuntimeBuilders
import X86

TypedLowering :: [].{

	## `runtime_kava_trap`: the message at `rsi` and a newline written to
	## stderr, and the exit 1 (RuntimeBuilders' `kava_trap`, a declared stop).
	trap_routine : Str
	trap_routine = RuntimeBuilders.kava_trap

	## `runtime_kava_conversion_trap`: the trap of the text at `rsi`, the
	## value `rdi` made a string, and the text at `rdx`.
	conversion_routine : Str
	conversion_routine = "runtime_kava_conversion_trap"

	## Whether a division may be a 32-bit unsigned `div` (`div32_items`): the
	## dividend in [0, 2^32) and the divisor in [1, 2^32). Unsigned, the
	## quotient is the floor and the remainder has the dividend's sign, 0 or
	## more, as `Math.floor(a / b)`, `divTrunc` and `a % b` want. A `div r32`
	## takes about 4 ns on Skylake, against about 10 for `idiv r64`. It never
	## faults: no divisor is 0 and the quotient fits 32 bits. Plain
	## JavaScript's `%` and floor take it (OperatorLowering), and so do kava's
	## `%`, `divTrunc` and `divFloor`, past the zero test (`nonzero_divisor`).
	fits_div32 : { dividend : LoweringBasics.Kind, divisor : LoweringBasics.Kind } -> Bool
	fits_div32 = |{ dividend, divisor }| {
		most = 4294967295
		match (dividend, divisor) {
			(Integer(one), Integer(other)) =>
				one.low >= 0 and one.high <= most and other.low >= 1 and other.high <= most
			_ => False
		}
	}

	## The `Integer` at `left` divided by the one at `right`, both fitting
	## `fits_div32`: the quotient in `rax` and the remainder in `rdx`. Each
	## operand is loaded whole, so its high half is 0 and its low half the
	## value; `div ecx` reads `edx:eax` and `ecx`.
	div32_items : { left : X86.Mem, right : X86.Mem } -> List(Assembly.Statement)
	div32_items = |{ left, right }| [
		Emit.load(Rax, left),
		Emit.zero(Rdx),
		Emit.load(Rcx, right),
		Instruction(Div32(Rcx)),
	]

	## The names kava reserves for its conversions.
	conversion_names : List(Str)
	conversion_names = ["toI32", "toI64", "toNumber", "divTrunc", "divFloor", "wrapI32"]

	## The program's texts with each trap's messages among them.
	with_trap_texts : Dict(Str, U64), List(LoweringBasics.Trap) -> Dict(Str, U64)
	with_trap_texts = |found, traps| {
		var $found = found
		for trap in traps {
			for text in [trap.overflow, trap.zero, trap.negative, trap.before, trap.after] {
				if text != "" and !$found.contains(text) {
					$found = $found.insert(text, $found.len())
				}
			}
		}
		$found
	}

	## The traps' placement: a refusal for the first trap no instruction of
	## the program carries.
	trap_placement : Bytecode.Program, List(LoweringBasics.Trap) -> Try({}, [Refused(Str)])
	trap_placement = |program, traps| {
		var $places = []
		for code in program.codes {
			for instruction in code.ops {
				match place_of(instruction) {
					Ok(at) => {
						$places = $places.append(at)
					}
					Err(NoPlace) => {}
				}
			}
		}
		for trap in traps {
			if !$places.contains(trap.at) {
				line = trap.at.line.to_str()
				column = trap.at.column.to_str()
				place = "line ${line}, column ${column}"
				return Err(Refused("an integer's trap at ${place} isn't compiled yet"))
			}
		}
		Ok({})
	}

	## How a conversion's name and its call are lowered: whole here
	## (`Lowered`), or as the lowering lowers anything else (`Plain`).
	conversion_way : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
	} -> Try([Lowered(LoweringBasics.Lowered), Plain], [Refused(Str)])
	conversion_way = |site, { instruction, state }| {
		if site.context.traps.is_empty() {
			return Ok(Plain)
		}
		match instruction {
			MissingName({ name, at }) if TypedLowering.conversion_names.contains(name) => {
				named = LoweringBasics.with_top(state, Conversion({ name, at }))
				Ok(Lowered(LoweringBasics.falling([], named)))
			}
			Call({ count, written: _, at: _ }) =>
				match LoweringBasics.kind_below(state, count) {
					Conversion({ name, at }) =>
						match trap_at(site, at) {
							Ok(trap) => {
								done = conversion_items(site, { state, count, name, trap })?
								Ok(Lowered(done))
							}
							Err(NoTrap) => LoweringBasics.refusal(
								site,
								"`${name}` with no trap found",
							)
						}
					_ => Ok(Plain)
				}
			_ => Ok(Plain)
		}
	}

	## `lowered`, the instruction as the lowering lowered it, with its trap
	## around it when kava found one at its place.
	trap_lowering : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
		lowered : LoweringBasics.Lowered,
	} -> Try(LoweringBasics.Lowered, [Refused(Str)])
	trap_lowering = |site, { instruction, state, lowered }| {
		if site.context.traps.is_empty() {
			return Ok(lowered)
		}
		trap = match place_of(instruction) {
			Ok(at) =>
				match trap_at(site, at) {
					Ok(found) => found
					Err(NoTrap) => return Ok(lowered)
				}
			Err(NoPlace) => return Ok(lowered)
		}
		depth = state.stack_kinds.len()
		# The same decisions the item read's and store's plans carry (Lowering's
		# `trap` fields): worked out here again, as whether they throw.
		read_throws = TypedLowering.read_throw(site, { instruction, state }).is_ok()
		store_throws = TypedLowering.store_test(site, { instruction, state }).is_ok()
		after = match lowered.falls {
			Falls(after_state) => after_state
			Ends => return Ok(lowered)
		}
		match (instruction, trap.kind) {
			(Binary(Remainder, _), Remainder) => {
				divisor = LoweringBasics.stack_place(site.code, depth - 1)
				right = LoweringBasics.kind_below(state, 0)
				shares = TypedLowering.shared_remainder(
					site,
					{
						at: site.at,
						left: LoweringBasics.kind_below(state, 1),
						right,
					},
				)
				# A `%` sharing its `divTrunc`'s `idiv` has that call's zero test
				# before it, of the same divisor (`shared_remainder`).
				# `-4 % 2` is -0 in doubles; an integer's is 0. A double's answer
				# is its truncation, the integer it is (`answer_shape`).
				answer = LoweringBasics.stack_place(site.code, after.stack_kinds.len() - 1)
				kind = LoweringBasics.kind_below(after, 0)
				shape = answer_shape(site, { kind, signed: True })
				zeroed =
					if shares.is_ok() {
						[]
					} else {
						LoweringBasics.site_items(
							site,
							|_| typed_items(
								ZeroTested({
									place: divisor,
									kind: right,
									text: LoweringBasics.text_label(site, trap.zero),
									label: ok_label(site, "zero"),
								}),
							),
						)
					}
				answered = LoweringBasics.site_items(
					site,
					|_| typed_items(RemainderAnswered({ answer, shape })),
				)
				Ok({
					..lowered,
					statements: [zeroed, lowered.statements, answered].join(),
					falls: Falls(answered_state(after, { shape, kind, range: trap.range })),
				})
			}
			# An item read's trap, its message in `overflow`: the index tested
			# whole and below the array's length before the read, unless the
			# read's own tests throw it (`read_throw`), the one test of both.
			(GetIndex(_), Indexed) if read_throws => Ok(lowered)
			(GetIndex(_), Indexed) => {
				Ok({
					..lowered,
					statements: LoweringBasics.site_items(
						site,
						|_| typed_items(
							BoundsTested({
								receiver: LoweringBasics.stack_place(site.code, depth - 2),
								index: LoweringBasics.stack_place(site.code, depth - 1),
								index_kind: LoweringBasics.kind_below(state, 0),
								text: LoweringBasics.text_label(site, trap.overflow),
								label: ok_label(site, "item"),
								reach: Below,
							}),
						),
					).concat(lowered.statements),
				})
			}
			# An item store's trap (R1), its message in `overflow`: the value on
			# top, so the receiver and the index one deeper than a read's, and
			# the index tested whole and at most the length (the length
			# appends), unsigned, so a negative one traps too.
			# Unless the store's cold way runs this test (`store_test`),
			# the one test of both.
			(SetIndex(_), Stored) if store_throws => Ok(lowered)
			(SetIndex(_), Stored) => {
				Ok({
					..lowered,
					statements: LoweringBasics.site_items(
						site,
						|_| typed_items(
							BoundsTested({
								receiver: LoweringBasics.stack_place(site.code, depth - 3),
								index: LoweringBasics.stack_place(site.code, depth - 2),
								index_kind: LoweringBasics.kind_below(state, 1),
								text: LoweringBasics.text_label(site, trap.overflow),
								label: ok_label(site, "store"),
								reach: AtMost,
							}),
						),
					).concat(lowered.statements),
				})
			}
			# A Map's `get`, its message in `overflow`: a typed Map holds no
			# `undefined`, so the answer is one exactly when the key is missing.
			(CallMethod(_), Missing) => {
				answer = LoweringBasics.stack_place(site.code, after.stack_kinds.len() - 1)
				label = ok_label(site, "held")
				match LoweringBasics.kind_below(after, 0) {
					Value => {
						Ok({
							..lowered,
							statements: lowered.statements.concat(
								LoweringBasics.site_items(
									site,
									|_| typed_items(
										MissingTested({
											answer,
											label,
											text: LoweringBasics.text_label(site, trap.overflow),
										}),
									),
								),
							),
						})
					}
					kind => {
						phrase = LoweringBasics.kind_phrase(kind)
						LoweringBasics.refusal(site, "a Map's `get` trap on ${phrase}")
					}
				}
			}
			# A power's traps are its routine's (`powered_items`).
			(Binary(Power, _), Powered) => Ok(lowered)
			(Binary(_, _), Arithmetic)
			| (Unary(Negate, _), Arithmetic)
			| (CallMethod(_), Arithmetic) => {
				answer = LoweringBasics.stack_place(site.code, after.stack_kinds.len() - 1)
				kind = LoweringBasics.kind_below(after, 0)
				# An index sum of two `Integer`s is tested on its read's cold way
				# (`is_sum_moved`), and a chain's `Integer` answer on its length
				# compare's (`is_compared`).
				integer = LoweringBasics.is_integer(kind)
				chained = is_compared(site, state)
				moved = match instruction {
					Binary(Add, _) | Binary(Subtract, _) =>
						integer and (is_sum_moved(site, { state, trap }) or chained)
					Binary(Multiply, _) => integer and chained
					_ => False
				}
				# The truncation `range_items` left in `rax` is the answer
				# (`answer_shape`): a double's `*` and `-` may be -0 (`0 * -1`, `-x`
				# of 0), which an integer never is.
				signed = match instruction {
					Binary(Multiply, _) | Unary(Negate, _) => True
					_ => False
				}
				shape = answer_shape(site, { kind, signed })
				Ok({
					..lowered,
					statements: lowered.statements.concat(
						LoweringBasics.site_items(
							site,
							|_| typed_items(
								ArithmeticTested({
									test: if moved {
										Moved
									} else {
										Tested({
											place: answer,
											kind,
											scalar: trap.scalar,
											range: trap.range,
											text: LoweringBasics.text_label(site, trap.overflow),
											label: ok_label(site, "range"),
										})
									},
									answer,
									shape,
								}),
							),
						),
					),
					falls: Falls(answered_state(after, { shape, kind, range: trap.range })),
				})
			}
			(UpdateLocal({ slot, step: _ }), Arithmetic)
			| (AppendLocal({ slot, at: _ }), Arithmetic) => {
				kind = match after.slots.get(slot) {
					Ok(Ready(held)) => held
					_ => {
						unready = "an integer's trap on a slot that isn't ready"
						return LoweringBasics.refusal(site, unready)
					}
				}
				# `+=` of an integer slot and an `Integer` is done in int64
				# (`appended_integer_items`), and its slot's `Integer` needs no
				# test here; with a double it is done in doubles, the slot made
				# one first (Lowering's `integers_made`), and the truncation the
				# test left in `rax` goes back as its integer.
				restored =
					LoweringBasics.integer_slot_range(site.context, slot).is_ok()
						and !LoweringBasics.is_integer(kind)
				slot_narrowed =
					if restored {
						Ready(Integer(trap.range))
					} else {
						Ready(narrowed_kind(kind, trap.range))
					}
				slots = after.slots.set(
					slot,
					slot_narrowed,
				) ?? crash "TypedLowering.trap_lowering: a slot"
				narrowed = match instruction {
					AppendLocal(_) =>
						LoweringBasics.with_top(
							LoweringBasics.without_top({ ..after, slots }, 1),
							narrowed_kind(LoweringBasics.kind_below(after, 0), trap.range),
						)
					_ => { ..after, slots }
				}
				Ok({
					..lowered,
					statements: lowered.statements.concat(
						LoweringBasics.site_items(
							site,
							|_| typed_items(
								SlotTested({
									test: {
										place: LoweringBasics.slot_place(slot),
										kind,
										scalar: trap.scalar,
										range: trap.range,
										text: LoweringBasics.text_label(site, trap.overflow),
										label: ok_label(site, "range"),
									},
									restored,
								}),
							),
						),
					),
					falls: Falls(narrowed),
				})
			}
			(UpdateProperty({ step, .. }), Arithmetic)
			| (UpdateIndex(step), Arithmetic)
			| (UpdateBoxed({ step, .. }), Arithmetic) => {
				# The step has written its target; its answer, on top, is the
				# new value (prefix) or the old (postfix), whose new value is in
				# range exactly when the old lies in the range moved back a step.
				range = trap.range
				shift = match step.fixity {
					Prefix => 0
					Postfix =>
						if step.delta > 0.0 {
							1
						} else {
							-1
						}
				}
				# A box no closure captures is its frame slot: an integer slot's
				# `Integer`, whose new value the test proved in the range.
				slots = match instruction {
					UpdateBoxed({ slot, .. }) =>
						match after.slots.get(slot) {
							Ok(Ready(Integer(held))) =>
								after.slots.set(slot, Ready(narrowed_kind(Integer(held), range)))
									?? crash "TypedLowering.trap_lowering: a box's slot"
							_ => after.slots
						}
					_ => after.slots
				}
				Ok({
					..lowered,
					statements: lowered.statements.concat(
						LoweringBasics.site_items(
							site,
							|_| typed_items(
								StepTested({
									place: LoweringBasics.stack_place(
										site.code,
										after.stack_kinds.len() - 1,
									),
									kind: LoweringBasics.kind_below(after, 0),
									low: range.low - shift,
									high: range.high - shift,
									text: LoweringBasics.text_label(site, trap.overflow),
									label: ok_label(site, "range"),
								}),
							),
						),
					),
					falls: Falls({ ..after, slots }),
				})
			}
			_ => {
				named = if trap.scalar == Whole32 {
					"i32"
				} else {
					"i64"
				}
				stepped = "a step of a property, an item or a captured variable"
				LoweringBasics.refusal(
					site,
					"an ${named}'s trap on this instruction isn't compiled yet: ${stepped}",
				)
			}
		}
	}

	## The throw of kava's trap at an item read whose own tests are the
	## trap's (x86/INTEGERS.md, slice 5): the receiver known an array
	## (`is_in_line`, so no tag test) and the index an `Integer` or a
	## double, so the in-line read (IndexLowering's `item_address_items`)
	## leaves for its slow way exactly when the index is no whole number
	## below the length the read loads, which is when the trap fires. The
	## read takes the throw for its slow way (Lowering's `GetIndex`), and
	## `trap_lowering` adds no test of its own: one test, not two. Its length
	## is the record's, or the one a loop keeps (LoopInvariants), which every
	## change to the length refreshes, as the read's load already needs. Any
	## other read, or one with no trap, keeps `bounds_items`: `NoTrap`.
	read_throw : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
	} -> Try(TypedLowering.ReadThrow, [NoTrap])
	read_throw = |site, { instruction, state }| {
		at = match instruction {
			GetIndex(read_at) => read_at
			_ => return Err(NoTrap)
		}
		if site.context.traps.is_empty() or state.stack_kinds.len() < 2 {
			return Err(NoTrap)
		}
		if !is_in_line(LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0)) {
			return Err(NoTrap)
		}
		match trap_at(site, at) {
			Ok(trap) if trap.kind == Indexed =>
				Ok({
					moved: moved_tests(site, state),
					text: LoweringBasics.text_label(site, trap.overflow),
				})
			_ => Err(NoTrap)
		}
	}

	## kava's throw at an item read whose own tests are the trap's
	## (`read_throw`): the range tests the read's cold way takes over
	## (`moved`, in the order checked mode traps in), then the throw of the
	## message whose text is at `text`.
	ReadThrow : { moved : List(TypedLowering.MovedTest), text : Str }

	## A range test moved to an item read's cold way (`moved_tests`): the
	## whole number at `place` tested against `scalar`'s `range`, a jump to
	## `label` when it is in, else the throw of the message whose text is at
	## `text`.
	MovedTest : {
		place : X86.Mem,
		scalar : [Whole32, Whole64],
		range : { low : I64, high : I64 },
		label : Str,
		text : Str,
	}

	## The statements of an item read's throw (`read_throw`), its cold way:
	## each moved test, then the trap routine's throw.
	read_throw_items : TypedLowering.ReadThrow -> List(Assembly.Statement)
	read_throw_items = |{ moved, text }|
		moved.map(moved_test_items).join().concat([
			Emit.address_of(Rsi, text),
			Emit.jmp(TypedLowering.trap_routine),
		])

	## kava's trap at an item store, for the cold way of a store whose in-line
	## write (IndexLowering's `item_write_items`) has a fast way: the receiver
	## known an array, as `read_throw` takes a read's, and the index an
	## `Integer` or a double. The fast way writes only an index that is a
	## whole number below the length, which kava's test (`bounds_items`, at
	## most the length) always passes; every other index leaves for the cold
	## way, which runs kava's test unchanged, its throw included, before the
	## store's own slow way (the routine's append at the length). So
	## `trap_lowering` adds no test in front: one test on the fast way, not
	## two. The places are the store's own, before it writes anything: the
	## value walked, the receiver and the index where the fast way read them.
	## Any other store, or one with no trap, keeps `bounds_items` in front:
	## `NoTrap`.
	store_test : LoweringBasics.Site,
	{
		instruction : Bytecode.Op,
		state : LoweringBasics.State,
	} -> Try(TypedLowering.BoundsTest, [NoTrap])
	store_test = |site, { instruction, state }| {
		at = match instruction {
			SetIndex(stored_at) => stored_at
			_ => return Err(NoTrap)
		}
		if site.context.traps.is_empty() or state.stack_kinds.len() < 3 {
			return Err(NoTrap)
		}
		index_kind = LoweringBasics.kind_below(state, 1)
		if !is_in_line(LoweringBasics.kind_below(state, 2), index_kind) {
			return Err(NoTrap)
		}
		depth = state.stack_kinds.len()
		match trap_at(site, at) {
			Ok(trap) if trap.kind == Stored =>
				Ok({
					receiver: LoweringBasics.stack_place(site.code, depth - 3),
					index: LoweringBasics.stack_place(site.code, depth - 2),
					index_kind,
					text: LoweringBasics.text_label(site, trap.overflow),
					label: ok_label(site, "store"),
					reach: AtMost,
				})
			_ => Err(NoTrap)
		}
	}

	## The statements that throw the message whose text is at `text` unless
	## the index at `index`, of `index_kind`, is a whole number below (or at
	## most, as `reach` says) the length of the array at `receiver` (kava's
	## types prove it an array; its record's first 8 bytes are its length). A
	## negative index is a huge unsigned, past every length.
	bounds_items : TypedLowering.BoundsTest -> List(Assembly.Statement)
	bounds_items = |
		{
			receiver,
			index,
			index_kind,
			text,
			label,
			reach,
		},
	| {
		inside = match reach {
			Below => B
			AtMost => Be
		}
		fail = "${label}_fail"
		loaded =
			if LoweringBasics.is_integer(index_kind) {
				[Emit.load(Rcx, index)]
			} else {
				[
					Instruction(MovsdLoad({ to: Xmm0, from: index })),
					Instruction(Cvttsd2si({ to: Rcx, from: Xmm0 })),
					Instruction(Cvtsi2sd({ to: Xmm1, from: Rcx })),
					Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
					Emit.jcc(P, fail),
					Emit.jcc(Ne, fail),
				]
			}
		[
			loaded,
			[Emit.load(Rdi, receiver)],
			RuntimeBuilders.unboxed_items(Rdi),
			[
				Emit.load(Rdx, Emit.mem(Rdi, 0)),
				Emit.cmp(Rcx, Rdx),
				Emit.jcc(inside, label),
				Emit.mark(fail),
			],
			throw_items({ text, label }),
		].join()
	}

	## An index tested whole and inside the array at `receiver` before an
	## item's read (`Below` its length) or store (`AtMost` it), throwing the
	## message whose text is at `text` (`bounds_items`).
	BoundsTest : {
		receiver : X86.Mem,
		index : X86.Mem,
		index_kind : LoweringBasics.Kind,
		text : Str,
		label : Str,
		reach : [Below, AtMost],
	}

	## The index sums and products whose range tests move into an item
	## read's cold way (x86/INTEGERS.md, §5; js-to-wasm's `index_sum_trap`
	## is the same rule), and the products a loop may make before its head
	## (LoopInvariants' `products`), found once for a code from its
	## instructions, kava's traps and where its jumps land (`landed`). Each is
	## an allow-list of one shape; every other keeps its tests where they are.
	## - **`sums`**, by the operator's place: `+` or `-` (kava's i64 trap
	##   there), and next the item read (kava's bounds trap there), no jump
	##   landing on the read. Its operands are `Integer`s within ±2^53, so the
	##   int64 sum is exact; a sum the read finds below its length is below
	##   2^32, so the range test could not have fired. Where the read leaves
	##   for its cold way, the sum's range is tested there first, with its own
	##   message (`moved_tests`): the order checked mode traps in.
	## - **`hoistable`**, by the `*`'s place: two `LoadLocal`s, then `*` (kava's
	##   i64 trap there), no jump landing past the first load.
	## - **`products`**, by the `*`'s place: a hoistable product, then a
	##   `LoadLocal` and a `+` among `sums`, no jump landing on either. Where
	##   the loop made the product and the added value's range says a product
	##   past 2^53 makes an index outside every length (`trapped_integer_items`),
	##   its range test moves to the read's cold way too, before the sum's.
	## - **`compared`**, each operator's place to its compare's: a chain
	##   (`compared_chain`) whose head and every `+`, kava's i64 trap at each,
	##   no jump landing past the head up to the `JumpIfFalse`, and no slot it
	##   sets one it adds or takes the length of. Where `chain_moved` holds,
	##   each range test moves to the compare's cold way (`chain_compare`).
	index_sums_of : Bytecode.Code,
	{ traps : List(LoweringBasics.Trap), landed : List(Bool) } -> {
		sums : Set(U64),
		products : Set(U64),
		hoistable : Set(U64),
		compared : Dict(U64, U64),
	}
	index_sums_of = |code, { traps, landed }| {
		instructions = code.ops
		is_i64_arithmetic = |trap|
			trap.kind == Arithmetic and trap.scalar == Whole64 and trap.overflow != ""
		trap_kind = |place| match traps.find_first(|trap| trap.at == place) {
			Ok(trap) if is_i64_arithmetic(trap) => Ok(Arithmetic)
			Ok(trap) if trap.kind == Indexed => Ok(Indexed)
			_ => Err(NoTrap)
		}
		lands = |at| landed.get(at) ?? True
		var $sums = Set.empty()
		var $hoistable = Set.empty()
		var $products = Set.empty()
		for (instruction, at) in instructions.map_with_index(|instruction, at| (instruction, at)) {
			match (instruction, instructions.get(at + 1)) {
				(Binary(Add, sum), Ok(GetIndex(read)))
				| (Binary(Subtract, sum), Ok(GetIndex(read))) => {
					traps_both = trap_kind(sum) == Ok(Arithmetic) and trap_kind(read) == Ok(Indexed)
					if traps_both and !lands(at + 1) {
						$sums = $sums.insert(at)
					}
				}
				_ => {}
			}
		}
		for (instruction, at) in instructions.map_with_index(|instruction, at| (instruction, at)) {
			if at >= 2 {
				match (
					instructions.get(at - 2),
					instructions.get(at - 1),
					instruction,
				) {
					(
						Ok(LoadLocal(_)),
						Ok(LoadLocal(_)),
						Binary(Multiply, product),
					) =>
						if trap_kind(product) == Ok(Arithmetic) and !lands(at - 1) and !lands(at) {
							$hoistable = $hoistable.insert(at)
							match (instructions.get(at + 1), instructions.get(at + 2)) {
								(Ok(LoadLocal(_)), Ok(Binary(Add, _))) => {
									straight = !lands(at + 1) and !lands(at + 2)
									if $sums.contains(at + 2) and straight {
										$products = $products.insert(at)
									}
								}
								_ => {}
							}
						}
					_ => {}
				}
			}
		}
		var $compared = Dict.empty()
		for at in 0..<instructions.len() {
			match compared_chain(instructions, at) {
				Ok(chain) => {
					operators = chain.links.map(|link| link.add).prepend(chain.head)
					trapped = operators.all(
						|place|
							match instructions.get(place) {
								Ok(Binary(_, placed)) => trap_kind(placed) == Ok(Arithmetic)
								_ => False
							},
					)
					var $straight = True
					for place in (chain.head + 1)..<(at + 2) {
						$straight = $straight and !lands(place)
					}
					straight = $straight
					read = chain.links.map(|link| link.slot).append(chain.receiver)
					apart = !chain.written.any(|slot| read.contains(slot))
					if trapped and straight and apart {
						for place in operators {
							$compared = $compared.insert(place, at)
						}
					}
				}
				Err(NoChain) => {}
			}
		}
		sums = $sums
		products = $products
		hoistable = $hoistable
		compared = $compared
		{ sums, products, hoistable, compared }
	}

	## A chain of sums a length compare ends (`index_sums_of`'s `compared`), by
	## the compare's place: a head, `*`, `+` or `-`; then one or more links,
	## each `LoadLocal(a), +`, with at most one `SetLocal(b), LoadLocal(b)`
	## (a `const` declared and read back) after each; then
	## `LoadLocal(r), .length, <, JumpIfFalse`. The places of the head and the
	## links' `+`s, the added slots and the set ones, and `r`.
	compared_chain : List(Bytecode.Op), U64 -> Try(TypedLowering.CompareChain, [NoChain])
	compared_chain = |instructions, less_at| {
		instruction_at = |place| instructions.get(place)
		receiver = match (instruction_at(less_at), instruction_at(less_at + 1)) {
			(Ok(Binary(Less, _)), Ok(JumpIfFalse(_))) if less_at >= 5 =>
				match (instruction_at(less_at - 2), instruction_at(less_at - 1)) {
					(Ok(LoadLocal(slot)), Ok(GetProperty("length", _))) => slot
					_ => return Err(NoChain)
				}
			_ => return Err(NoChain)
		}
		# Back from the value the compare tests, the last instruction first.
		var $at = less_at - 3
		var $links = []
		var $written = []
		var $more = True
		while $more {
			if $at >= 3 {
				match (instruction_at($at - 1), instruction_at($at)) {
					(Ok(SetLocal(set)), Ok(LoadLocal(read))) if set == read => {
						$written = $written.append(set)
						$at = $at - 2
					}
					_ => {}
				}
			}
			linked =
				if $at >= 3 {
					match (instruction_at($at - 1), instruction_at($at)) {
						(Ok(LoadLocal(slot)), Ok(Binary(Add, _))) => Ok(slot)
						_ => Err(NoLink)
					}
				} else {
					Err(NoLink)
				}
			match linked {
				Ok(slot) => {
					$links = $links.prepend({ add: $at, slot })
					$at = $at - 2
				}
				Err(NoLink) => {
					$more = False
				}
			}
		}
		headed = match instruction_at($at) {
			Ok(Binary(Multiply, _)) | Ok(Binary(Add, _)) | Ok(Binary(Subtract, _)) => True
			_ => False
		}
		if !headed or $links.is_empty() {
			return Err(NoChain)
		}
		Ok({
			head: $at,
			links: $links,
			written: $written,
			receiver,
		})
	}

	## A chain `compared_chain` found: its head's place, each link's `+` and
	## the slot it adds, in order, the slots it sets, and the slot whose
	## `.length` the compare reads.
	CompareChain : {
		head : U64,
		links : List({ add : U64, slot : U64 }),
		written : List(U64),
		receiver : U64,
	}

	## The chain the compare at `less_at` ends and its `A`, where its range tests move
	## to its cold way (x86/INTEGERS.md, slice 5's third step), from facts the
	## same at every instruction of the chain, none of whose slots it writes:
	## every added slot an `Integer`, their largest sizes summed (`A`) with
	## 2^32 at most 2^53 - 1; the length's array known (`Array(Boxed)`, read
	## in line, at most 2^32); every set slot an integer slot, so its store
	## converts nothing; no `try`; and no place of the chain in a versioned
	## loop's fast copy, a guard, an exit or a side exit's landing. Then a sum
	## the compare finds in [0, length) is exact, and so is every partial sum,
	## each within ±(2^32 + A): no test could have fired. `NotMoved` where
	## they stay.
	chain_moved : LoweringBasics.Site,
	{ state : LoweringBasics.State, less_at : U64 } -> Try(
		{ chain : TypedLowering.CompareChain, sizes : I128 },
		[NotMoved],
	)
	chain_moved = |site, { state, less_at }| {
		chain = match compared_chain(site.code.ops, less_at) {
			Ok(found) => found
			Err(NoChain) => return Err(NotMoved)
		}
		context = site.context
		known =
			match state.slots.get(chain.receiver) {
				Ok(Ready(kind)) => is_known_array(kind)
				_ => False
			}
		if context.trying or !known {
			return Err(NotMoved)
		}
		var $sizes = 0
		for link in chain.links {
			match state.slots.get(link.slot) {
				Ok(Ready(Integer(range))) => {
					$sizes = $sizes + largest_size(wide_bounds(range))
				}
				_ => return Err(NotMoved)
			}
		}
		set = chain.written.all(|slot| LoweringBasics.integer_slot_range(context, slot).is_ok())
		versions = context.versions
		landings = versions.fast.to_list().map(|(_, fast)| fast.generic)
		versioned = |place|
			versions.fast.contains(place)
				or versions.guards.contains(place)
				or versions.exits.contains(place)
				or landings.contains(place)
		var $plain = True
		for place in chain.head..<(less_at + 2) {
			$plain = $plain and !versioned(place)
		}
		plain = $plain
		sizes = $sizes
		if set and plain and sizes + 4294967296 <= most_in_range {
			Ok({ chain, sizes })
		} else {
			Err(NotMoved)
		}
	}

	## Whether the range test of the operation at the site moves to its
	## chain's compare (`chain_moved`): an i64 `+`, `-` or `*` of two
	## `Integer`s among `compared`.
	is_compared : LoweringBasics.Site, LoweringBasics.State -> Bool
	is_compared = |site, state|
		match site.context.compared.get(site.at) {
			Ok(less_at) => chain_moved(site, { state, less_at }).is_ok()
			Err(_) => False
		}

	## The cold way of a compare whose chain's range tests moved to it
	## (`index_sums_of`'s `compared`, then `chain_moved`), as
	## `chain_compare` decides it and `chain_compare_items` emits it: `left`
	## the sum, `target` where the compare is false, `bound` the most a sum
	## may be, unsigned, and still be past the length, and each partial
	## sum's test in checked mode's order.
	ChainCompare : {
		left : X86.Mem,
		target : Str,
		bound : I64,
		tests : List(TypedLowering.ChainTest),
	}

	## One partial sum's test in a chain's compare: the slots added after it,
	## taken off the sum; its trap's type and range; `label`, where the test's
	## way on lands; and `text`, its message's label.
	ChainTest : {
		taken : List(X86.Mem),
		scalar : [Whole32, Whole64],
		range : { low : I64, high : I64 },
		label : Str,
		text : Str,
	}

	## The `ChainCompare` of a compare whose chain's range tests moved to it,
	## `left` the sum, `right` the length, both `Integer`s, the length's
	## within [0, 2^32]: each partial sum rebuilt from the sum by taking off
	## the slots added after it (exact mod 2^64, as none is written in the
	## chain), then tested in checked mode's order, the head's first, each
	## throwing its own message. A test that ran in line passes again. First,
	## a sum of at most 2^53 - 1 - A (unsigned), so at least 0, is past the
	## length and in range with every partial sum (the same proof as the
	## length's): it jumps at once to `target`, where the compare is false.
	## `NotCompared` for any other compare, and for a chain `index_sums_of`
	## refused.
	chain_compare : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		left : X86.Mem,
		target : Str,
	} -> Try(TypedLowering.ChainCompare, [NotCompared])
	chain_compare = |site, { state, left, target }| {
		if state.stack_kinds.len() < 2 {
			return Err(NotCompared)
		}
		# The length's `Integer`, in [0, 2^32], beside the sum's.
		kinds = (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0))
		kinds_held = match kinds {
			(Integer(_), Integer({ low, high })) => low >= 0 and high <= 4294967296
			_ => False
		}
		{ chain, sizes } = match chain_moved(site, { state, less_at: site.at }) {
			Ok(moved) if kinds_held => moved
			_ => return Err(NotCompared)
		}
		operators = chain.links.map(|link| link.add).prepend(chain.head)
		# `index_sums_of` decides which chains move (`compared`); a chain it
		# refused keeps its tests in line.
		compared = site.context.compared
		if !operators.all(|place| compared.get(place) == Ok(site.at)) {
			return Err(NotCompared)
		}
		tests = operators.map_with_index(
			|place, index| {
				trap = match site.code.ops.get(place) {
					Ok(Binary(_, placed)) =>
						match trap_at(site, placed) {
							Ok(found) => found
							Err(NoTrap) => crash "TypedLowering.chain_compare: a chain's trap"
						}
					_ => crash "TypedLowering.chain_compare: a chain's operator"
				}
				later = chain.links.drop_first(index)
				{
					taken: later.map(|link| LoweringBasics.slot_place(link.slot)),
					scalar: trap.scalar,
					range: trap.range,
					label: ok_label(site, "chain_${index.to_str()}"),
					text: LoweringBasics.text_label(site, trap.overflow),
				}
			},
		)
		Ok({
			left,
			target,
			bound: (most_in_range - sizes).to_i64_wrap(),
			tests,
		})
	}

	## The statements of a chain's compare's cold way (`ChainCompare`), their
	## one home: the sum's bound test, then each of `chain_compare`'s tests,
	## in its list's order, with its throw.
	chain_compare_items : TypedLowering.ChainCompare -> List(Assembly.Statement)
	chain_compare_items = |{ left, target, bound, tests }|
		[
			Emit.load(Rax, left),
			Emit.imm(Rcx, bound),
			Emit.cmp(Rax, Rcx),
			Emit.jcc(Be, target),
		].concat(
			tests.join_map(
				|{ taken, scalar, range, label, text }|
					[
						[Emit.load(Rax, left)],
						taken.join_map(|added| [Emit.load(Rcx, added), Emit.minus(Rax, Rcx)]),
						range_tested_items({ scalar, range, label }),
						throw_items({ text, label }),
					].join(),
			),
		)

	## What `+`, `-`, `*` or `%` of two `Integer`s gives where kava traps its
	## answer and `LoweringBasics.integer_arithmetic` gives no `Integer`: an
	## answer that may pass ±2^53, a product or a remainder that may be -0
	## (an integer type never holds -0, kava/LANGUAGE.md, "No -0"), or a
	## remainder whose divisor may be 0, which the trap's zero test rules out.
	## It holds the answer's `Integer`, its range cut to the type's, which the
	## trap's test proves; whether a product may pass int64 (`overflows`, a
	## `jo`); whether the answer may lie outside the type's range (`tested`);
	## and the trap.
	TrappedInteger : {
		kind : LoweringBasics.Kind,
		overflows : Bool,
		tested : Bool,
		trap : LoweringBasics.Trap,
	}

	## The `TrappedInteger` of `operator` on `left` and `right`, kava's
	## trap at `at` an arithmetic one (a remainder's, for `%`,
	## `trapped_remainder`): none for any other operator or kinds, or in a
	## program with a `try`, which makes no `Integer`.
	trapped_integer : LoweringBasics.Site,
	{
		operator : Ast.BinaryOperator,
		at : Ast.Where,
		left : LoweringBasics.Kind,
		right : LoweringBasics.Kind,
	} -> Try(TypedLowering.TrappedInteger, [NotInteger])
	trapped_integer = |site, { operator, at, left, right }| {
		if site.context.trying {
			return Err(NotInteger)
		}
		(one, other) = match (left, right) {
			(Integer(first), Integer(second)) => (wide_bounds(first), wide_bounds(second))
			_ => return Err(NotInteger)
		}
		wanted = match operator {
			Remainder => Remainder
			_ => Arithmetic
		}
		trap = match trap_at(site, at) {
			Ok(found) if found.kind == wanted => found
			_ => return Err(NotInteger)
		}
		if wanted == Remainder {
			return trapped_remainder({ dividend: one, divisor: other, trap })
		}
		corners = match operator {
			Add => [one.low + other.low, one.high + other.high]
			Subtract => [one.low - other.high, one.high - other.low]
			Multiply => [
				one.low * other.low,
				one.low * other.high,
				one.high * other.low,
				one.high * other.high,
			]
			_ => return Err(NotInteger)
		}
		start = corners.first() ?? crash "TypedLowering.trapped_integer: an operator's corners"
		low = corners.fold(start, I128.min)
		high = corners.fold(start, I128.max)
		range = trap.range
		# Held to 64 bits, which changes nothing within the type's range.
		held = { low: nearest_64_bit_value(low), high: nearest_64_bit_value(high) }
		Ok({
			kind: LoweringBasics.integer_within_type(held, range),
			overflows: low < 0 - most_in_64_bits - 1 or high > most_in_64_bits,
			tested: low < range.low.to_i128() or high > range.high.to_i128(),
			trap,
		})
	}

	## Whether kava found an arithmetic trap at `at`, so the operation's answer
	## is its integer type's, 0 where doubles would give -0, as checked mode's
	## is (`answer_shape`; kava/LANGUAGE.md, "No -0").
	is_arithmetic_trap : LoweringBasics.Site, Ast.Where -> Bool
	is_arithmetic_trap = |site, at|
		match trap_at(site, at) {
			Ok(trap) => trap.kind == Arithmetic
			Err(NoTrap) => False
		}

	## `**` of the two integers on top, kava's `Powered` trap at `at`
	## (IntegerPower.roc), its answer in the first's place, or `NotPowered`
	## where kava found no power's trap there: each operand made its int64 (an `Integer` as it is, a
	## double by `cvttsd2si`, exact, since kava proved it whole), then the
	## type's power routine (`power_routine_items`), whose answer is an
	## `Integer` within the type's range.
	powered_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		at : Ast.Where,
	} -> Try(LoweringBasics.Lowered, [NotPowered])
	powered_items = |site, { state, at }| {
		trap = match trap_at(site, at) {
			Ok(found) if found.kind == Powered => found
			_ => return Err(NotPowered)
		}
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		loaded = |register, place, kind|
			if LoweringBasics.is_integer(kind) {
				[Emit.load(register, place)]
			} else {
				[
					Instruction(MovsdLoad({ to: Xmm0, from: place })),
					Instruction(Cvttsd2si({ to: register, from: Xmm0 })),
				]
			}
		items = |_| [
			loaded(Rdi, left, LoweringBasics.kind_below(state, 1)),
			loaded(Rsi, right, LoweringBasics.kind_below(state, 0)),
			[
				Emit.address_of(Rdx, LoweringBasics.text_label(site, trap.overflow)),
				Emit.address_of(R8, LoweringBasics.text_label(site, trap.negative)),
				Emit.call(power_routine(trap.scalar)),
				Emit.store(left, Rax),
			],
		].join()
		kind = Integer({ low: trap.range.low, high: trap.range.high })
		Ok(
			LoweringBasics.falling(
				LoweringBasics.site_items(site, items),
				LoweringBasics.with_top(LoweringBasics.without_top(state, 2), kind),
			),
		)
	}

	## `+`, `-`, `*` or `%` of the two `Integer`s on top in int64, with the trap kava
	## found at the operator (`trapped_integer`), its answer in the first's
	## place: `add`, `sub`, `imul` or `idiv` (a remainder's zero test is
	## `trap_lowering`'s, before it), then `jo` to the trap where a product may
	## pass int64 (x86/INTEGERS.md, §3: without it, 2^32 * 2^32 would wrap to
	## 0), then the range test. A sum or a difference of two whole numbers of
	## at most 2^53 in size can't pass int64, and past the type's range the
	## range test traps exactly where the double test would: rounding is
	## monotone and 2^53 is a double.
	trapped_integer_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		operator : Ast.BinaryOperator,
		answer : TypedLowering.TrappedInteger,
	} -> LoweringBasics.Lowered
	trapped_integer_items = |site, { state, operator, answer }| {
		depth = state.stack_kinds.len()
		left = LoweringBasics.stack_place(site.code, depth - 2)
		right = LoweringBasics.stack_place(site.code, depth - 1)
		label = ok_label(site, "range")
		fail = "${label}_fail"
		# A product its loop made before its head (LoopInvariants), loaded.
		kept = kept_product(site, { state, operator, answer })
		dividend_kind = LoweringBasics.kind_below(state, 1)
		divisor_kind = LoweringBasics.kind_below(state, 0)
		# A dividend that may be negative adds 1 to its magic quotient.
		dividend_signed = match dividend_kind {
			Integer({ low, high: _ }) => low < 0
			_ => True
		}
		narrow = TypedLowering.fits_div32(
			{ dividend: dividend_kind, divisor: nonzero_divisor(divisor_kind) },
		)
		# The overflow text is numbered only where a test is: a `%`'s trap has
		# none (`LoweringBasics.text_label`), so the plan's thunk asks for it.
		test = |_| {
			overflow = |_| LoweringBasics.text_label(site, answer.trap.overflow)
			if is_moved(site, { state, operator, answer, kept }) {
				Untested
			} else if is_compared(site, state) {
				# The range test moved to the chain's compare (`chain_moved`); a
				# product that may pass int64 keeps its `jo`, the same message.
				if answer.overflows {
					OverflowTested(overflow({}))
				} else {
					Untested
				}
			} else if answer.overflows {
				OverflowAndRangeTested(overflow({}))
			} else if answer.tested {
				RangeTested(overflow({}))
			} else {
				Untested
			}
		}
		kept_place = match kept {
			Ok(product) => Ok(LoweringBasics.slot_place(product.slot))
			Err(NotKept) => Err(NotKept)
		}
		LoweringBasics.falling(
			LoweringBasics.site_items(
				site,
				|_| typed_items(
					IntegerOperated({
						kept: kept_place,
						left,
						right,
						operator,
						constant_divisor: constant_by(divisor_kind),
						dividend_signed,
						narrow,
						test: test({}),
						trap: answer.trap,
						label,
						fail,
					}),
				),
			),
			LoweringBasics.with_top(LoweringBasics.without_top(state, 2), answer.kind),
		)
	}

	## `s += x` (`AppendLocal`) of an integer slot holding an `Integer` and an
	## `Integer` on top, in int64 (Lowering's `appended_integer` gives
	## `answer`): `add`, the range test where the sum may pass the type's,
	## then the sum written to the slot and left on top, as `+=`'s value. A
	## sum of two whole numbers of at most 2^53 in size can't pass int64
	## (`trapped_integer_items`). `trap_lowering` adds nothing after it: the
	## slot's `Integer` lies within the type.
	appended_integer_items : LoweringBasics.Site,
	{
		state : LoweringBasics.State,
		slot : U64,
		answer : TypedLowering.TrappedInteger,
	} -> LoweringBasics.Lowered
	appended_integer_items = |site, { state, slot, answer }| {
		top = LoweringBasics.stack_place(site.code, state.stack_kinds.len() - 1)
		place = LoweringBasics.slot_place(slot)
		label = ok_label(site, "range")
		slots = state.slots.set(slot, Ready(answer.kind))
			?? crash "TypedLowering.appended_integer_items: a slot"
		LoweringBasics.falling(
			LoweringBasics.site_items(
				site,
				|_| typed_items(
					IntegerAppended({
						place,
						top,
						test: if answer.tested {
							RangeTested(LoweringBasics.text_label(site, answer.trap.overflow))
						} else {
							Untested
						},
						trap: answer.trap,
						label,
					}),
				),
			),
			LoweringBasics.with_top(LoweringBasics.without_top({ ..state, slots }, 1), answer.kind),
		)
	}

	## A trap's messages are numbered among the program's texts, each once.
	expect {
		trap = {
			at: { line: 3, column: 7 },
			scalar: Whole32,
			range: { low: -2147483648, high: 2147483647 },
			kind: Divided,
			overflow: "kava: i32 overflow: divTrunc(a, b) (f.kava, line 3)",
			zero: "kava: i32 division by zero: divTrunc(a, b) (f.kava, line 3)",
			negative: "",
			before: "",
			after: "",
		}
		texts = TypedLowering.with_trap_texts(Dict.empty().insert("x", 0), [trap, trap])
		texts.len() == 3 and texts.get(trap.zero) == Ok(2)
	}

	## A trap no instruction carries is refused, naming its place.
	expect {
		trap = {
			at: { line: 3, column: 7 },
			scalar: Whole64,
			range: { low: -9007199254740991, high: 9007199254740991 },
			kind: Arithmetic,
			overflow: "kava: i64 overflow: a + b (f.kava, line 3)",
			zero: "",
			negative: "",
			before: "",
			after: "",
		}
		program = { codes: [], main: 0, frame: Undeclared }
		why = "an integer's trap at line 3, column 7 isn't compiled yet"
		TypedLowering.trap_placement(program, [trap]) == Err(Refused(why))
	}

	## The two routines the traps end the program by (the header's "THE TRAP
	## ENDS THE PROGRAM").
	## A program with no trap names neither, and the post-passes drop them.
	## The trap is a stop (RuntimeBuilders' `stop_routines`): it allocates
	## nothing, so no collection runs in it and it reads no frame. It walks
	## the heap when asked and writes what was buffered, as every stop does,
	## then the message straight to stderr, then ends in `runtime_stop` with
	## the newline (whose walk is done and whose buffer is empty by then):
	## ending in a `jmp`, it is a unit of its own, which the post-passes drop
	## from a program with no trap (RuntimePosts). The conversion's trap makes
	## its message a string first, so it is no stop.
	routine_items : List(Assembly.Statement)
	routine_items = [
		Runtime.stop_start_items(TypedLowering.trap_routine),
		Runtime.message_written_items,
		[Emit.address_of(Rsi, Runtime.text_label(Newline)), Emit.jmp(RuntimeBuilders.stop)],
		[
			Emit.mark(TypedLowering.conversion_routine),
			Emit.save(Rdx),
			Emit.save(Rsi),
			Emit.call("runtime_text_of"),
			Emit.restore(Rdi),
			Emit.mov(Rsi, Rax),
			Emit.call("runtime_concat"),
			Emit.restore(Rsi),
			Emit.mov(Rdi, Rax),
			Emit.call("runtime_concat"),
			Emit.mov(Rsi, Rax),
			Emit.jmp(TypedLowering.trap_routine),
		],
		power_routine_items(Whole32, { low: -2147483648, high: 2147483647 }),
		power_routine_items(Whole64, { low: -9007199254740991, high: 9007199254740991 }),
	].join()

	## **A `divTrunc` AND A `%` OF THE SAME TWO SLOTS SHARE ONE `idiv`.**
	## `const q = divTrunc(a, b); const r = a % b;` divides the same way twice.
	## The `%` at `at` shares the call's `idiv` when, from seven places before
	## it, the code is `divTrunc`'s name, `LoadLocal(a)`, `LoadLocal(b)`, the
	## call of two arguments, `SetLocal(q)` of a third slot (a declaration's,
	## which takes the quotient off the stack), `LoadLocal(a)`,
	## `LoadLocal(b)` and the `%`, and no jump lands on any place from the set
	## to the `%` (`remainder_pairs_of`, once a code), so each slot holds at the `%`
	## what it held at the call. The call's `idiv` then keeps its remainder in
	## the divisor's place, which nothing between writes (the set reads the
	## quotient's place below it, and the two loads write the two places below
	## it), and the `%` takes it from there (Lowering's `Binary`).
	##
	## The traps keep checked mode's order and messages: the call's zero test
	## runs first and traps with `divTrunc`'s message, so the `%`'s own, of the
	## same divisor, can never fire and is left out (`trap_lowering`); a
	## remainder never leaves the type. `left` and `right` are the operands'
	## kinds, the call's arguments' or the `%`'s, the same: the share needs
	## both `Integer`s (`trapped_integer`, which also asks for the `%`'s trap),
	## as the call's `idiv` (`integer_quotient_items`) does.
	shared_remainder : LoweringBasics.Site,
	{
		at : U64,
		left : LoweringBasics.Kind,
		right : LoweringBasics.Kind,
	} -> Try(TypedLowering.TrappedInteger, [NotShared])
	shared_remainder = |site, { at, left, right }|
		match site.context.remainder_pairs.get(at) {
			Ok(operator_at) =>
				match TypedLowering.trapped_integer(
					site,
					{
						operator: Remainder,
						at: operator_at,
						left,
						right,
					},
				) {
					Ok(answer) => Ok(answer)
					Err(NotInteger) => Err(NotShared)
				}
			Err(_) => Err(NotShared)
		}

	## The `%`s of a code whose instructions share a `divTrunc`'s `idiv`
	## (`shared_remainder`), each by its place, with the place its trap
	## names: found in one pass over the code, `landed` saying where a jump
	## lands (LoopInvariants' `landings`), so each lookup is a `get`.
	remainder_pairs_of : Bytecode.Code, List(Bool) -> Dict(U64, Ast.Where)
	remainder_pairs_of = |code, landed| {
		instructions = code.ops
		lands = |place| landed.get(place) ?? True
		var $pairs = Dict.empty()
		for at in 7..<instructions.len() {
			back_by = |back| instructions.get(at - back) ?? Pop
			matched = match (
				back_by(7),
				back_by(6),
				back_by(5),
				back_by(4),
				back_by(3),
				back_by(2),
				back_by(1),
				back_by(0),
			) {
				(
					MissingName({ name, at: _ }),
					LoadLocal(dividend),
					LoadLocal(divisor),
					Call(
						{
							count: 2,
							written: _,
							at: _,
						},
					),
					SetLocal(quotient),
					LoadLocal(again),
					LoadLocal(by),
					Binary(Remainder, written),
				) if
				name == "divTrunc"
					and again == dividend
					and by == divisor
					and quotient != dividend
					and quotient != divisor => Ok(written)
				_ => Err(NoPair)
			}
			match matched {
				Ok(written) if [3, 2, 1, 0].all(|back| !lands(at - back)) => {
					$pairs = $pairs.insert(at, written)
				}
				_ => {}
			}
		}
		$pairs
	}

}

## The place an instruction that may trap carries, the one kava's trap names.
place_of : Bytecode.Op -> Try(Ast.Where, [NoPlace])
place_of = |instruction|
	match instruction {
		Binary(_, at) => Ok(at)
		Unary(_, at) => Ok(at)
		UpdateLocal({ slot: _, step }) => Ok(step.at)
		UpdateBoxed({ step, .. }) => Ok(step.at)
		UpdateProperty({ key: _, step }) => Ok(step.at)
		UpdateIndex(step) => Ok(step.at)
		AppendLocal({ slot: _, at }) => Ok(at)
		MissingName({ name: _, at }) => Ok(at)
		GetIndex(at) => Ok(at)
		# An item store, its trap (R1) placed at the assignment.
		SetIndex(at) => Ok(at)
		# A method call's answer: an i32's `Math.abs`, whose trap kava places
		# at the call's `(`, and a typed Map's `get`.
		CallMethod({ site, .. }) => Ok(site.at)
		_ => Err(NoPlace)
	}

## The product at the site's `*` its loop made before its head
## (LoopInvariants' `products`): an i64 product of two `Integer`s that can't
## pass int64 (no `jo` to keep), whose loop kept it. Any other is made here.
kept_product : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	operator : Ast.BinaryOperator,
	answer : TypedLowering.TrappedInteger,
} -> Try(LoweringBasics.KeptProduct, [NotKept])
kept_product = |site, { state, operator, answer }| {
	integers = match (LoweringBasics.kind_below(state, 1), LoweringBasics.kind_below(state, 0)) {
		(Integer(_), Integer(_)) => True
		_ => False
	}
	if operator != Multiply or answer.overflows or answer.trap.scalar != Whole64 or !integers {
		return Err(NotKept)
	}
	match site.kept.products.find_first(|product| product.at == site.at) {
		Ok(product) => Ok(product)
		Err(_) => Err(NotKept)
	}
}

## Whether the range test of the operation at the site moves to the item
## read its answer indexes (`index_sums_of`), whose cold way tests it
## (`moved_tests`):
## - a sum among `sums`, the array known (`is_known_array`, any layout, so
##   the read's cold way is the trap's throw, `read_throw`);
## - a kept product among `products`, the array known, and the value added
##   to it an `Integer` no less than 2^32 + 1 - 2^53: a product past 2^53
##   makes the sum at least 2^32 + 1, or (the other way, the value below
##   2^53) below 0, outside every length (at most 2^32), so the read leaves
##   for its cold way whenever the product's test would fire; and the
##   product and that value in range of int64 together, so the sum is exact.
is_moved : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	operator : Ast.BinaryOperator,
	answer : TypedLowering.TrappedInteger,
	kept : Try(LoweringBasics.KeptProduct, [NotKept]),
} -> Bool
is_moved = |site, { state, operator, answer, kept }| {
	known_array =
		state.stack_kinds.len() >= 3
			and is_known_array(LoweringBasics.kind_below(state, 2))
	whole = answer.trap.scalar == Whole64 and !answer.overflows
	if !known_array or !whole {
		return False
	}
	match (operator, kept) {
		(Add, _) | (Subtract, _) => is_sum_moved(site, { state, trap: answer.trap })
		(Multiply, Ok(_)) if site.context.product_sums.contains(site.at) => {
			added = match site.code.ops.get(site.at + 1) {
				Ok(LoadLocal(slot)) =>
					match state.slots.get(slot) {
						Ok(Ready(Integer(range))) => wide_bounds(range)
						_ => return False
					}
				_ => return False
			}
			(one, other) = match (
				LoweringBasics.kind_below(state, 1),
				LoweringBasics.kind_below(state, 0),
			) {
				(Integer(first), Integer(second)) => (wide_bounds(first), wide_bounds(second))
				_ => return False
			}
			corners = [
				one.low * other.low,
				one.low * other.high,
				one.high * other.low,
				one.high * other.high,
			]
			low = corners.fold(one.low * other.low, I128.min)
			high = corners.fold(one.low * other.low, I128.max)
			safe = 9007199254740992
			added.low >= 4294967297 - safe
				and added.high < safe
				and low + added.low >= 0 - most_in_64_bits - 1
				and high + added.high <= most_in_64_bits
		}
		_ => False
	}
}

## Whether the range test of the `+` or `-` at the site, of two `Integer`s
## (`state` before it), moves to the item read its answer indexes: a sum
## among `sums`, of an i64, the array known (`is_known_array`, any layout,
## so the read's cold way is the trap's throw, `read_throw`).
is_sum_moved : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	trap : LoweringBasics.Trap,
} -> Bool
is_sum_moved = |site, { state, trap }|
	state.stack_kinds.len() >= 3
		and is_known_array(LoweringBasics.kind_below(state, 2))
		and LoweringBasics.is_integer(LoweringBasics.kind_below(state, 1))
		and LoweringBasics.is_integer(LoweringBasics.kind_below(state, 0))
		and trap.scalar == Whole64
		and site.context.index_sums.contains(site.at)

## The range tests an item read's cold way takes over (`index_sums_of`), in
## the order checked mode traps in: the kept product's (`is_moved`), then
## the sum's, each throwing its own message. A test whose operation tested
## itself where it ran passes here, so each is made wherever its shape is;
## none for any other read.
moved_tests : LoweringBasics.Site, LoweringBasics.State -> List(TypedLowering.MovedTest)
moved_tests = |site, state| {
	at = site.at
	depth = state.stack_kinds.len()
	summed = at >= 1 and site.context.index_sums.contains(at - 1)
	if !summed or depth < 2 or !LoweringBasics.is_integer(LoweringBasics.kind_below(state, 0)) {
		return []
	}
	tested = |{ place, trap, what }| [
		{
			place,
			scalar: trap.scalar,
			range: trap.range,
			label: ok_label(site, what),
			text: LoweringBasics.text_label(site, trap.overflow),
		},
	]
	trap_of = |back_by|
		match site.code.ops.get(at - back_by) {
			Ok(Binary(_, place)) => trap_at(site, place)
			_ => Err(NoTrap)
		}
	product =
		if at >= 3 and site.context.product_sums.contains(at - 3) {
			match (site.kept.products.find_first(|kept| kept.at == at - 3), trap_of(3)) {
				(Ok(kept), Ok(trap)) =>
					tested({
						place: LoweringBasics.slot_place(kept.slot),
						trap,
						what: "product",
					})
				_ => []
			}
		} else {
			[]
		}
	sum = match trap_of(1) {
		Ok(trap) =>
			tested({
				place: LoweringBasics.stack_place(site.code, depth - 1),
				trap,
				what: "sum",
			})
		Err(_) => []
	}
	product.concat(sum)
}

## The statements of a range test moved to a read's cold way
## (`moved_tests`).
moved_test_items : TypedLowering.MovedTest -> List(Assembly.Statement)
moved_test_items = |{ place, scalar, range, label, text }|
	[
		[Emit.load(Rax, place)],
		range_tested_items({ scalar, range, label }),
		throw_items({ text, label }),
	].join()

## The trap kava found at `at`, if any.
trap_at : LoweringBasics.Site, Ast.Where -> Try(LoweringBasics.Trap, [NoTrap])
trap_at = |site, at|
	match site.context.traps.find_first(|trap| trap.at == at) {
		Ok(trap) => Ok(trap)
		Err(_) => Err(NoTrap)
	}

## The `TrappedInteger` of `%` of two `Integer`s, kava's remainder trap at
## the operator: its zero test, which `trap_lowering` puts before the
## operation, rules out the divisor's 0, and a 64-bit `idiv` can't fault
## on what is left, since no dividend is -2^63 (x86/INTEGERS.md, §3). The
## remainder has the dividend's sign, or is 0, and is smaller in size than
## the divisor's largest size and no larger than the dividend's, so it never
## leaves the type and needs no range test. A divisor that can only be 0
## always traps, and is left to the doubles.
trapped_remainder : {
	dividend : { low : I128, high : I128 },
	divisor : { low : I128, high : I128 },
	trap : LoweringBasics.Trap,
} -> Try(TypedLowering.TrappedInteger, [NotInteger])
trapped_remainder = |{ dividend, divisor, trap }| {
	most = largest_size(divisor)
	if most == 0 {
		return Err(NotInteger)
	}
	low =
		if dividend.low >= 0 {
			0
		} else {
			I128.max(dividend.low, 1 - most)
		}
	high =
		if dividend.high <= 0 {
			0
		} else {
			I128.min(dividend.high, most - 1)
		}
	range = { low: nearest_64_bit_value(low), high: nearest_64_bit_value(high) }
	Ok({
		kind: LoweringBasics.integer_within_type(range, trap.range),
		overflows: False,
		tested: False,
		trap,
	})
}

## A divisor's kind past kava's zero test, which traps on 0 before the
## divide: an `Integer` whose range starts at 0 starts at 1.
nonzero_divisor : LoweringBasics.Kind -> LoweringBasics.Kind
nonzero_divisor = |kind|
	match kind {
		Integer({ low: 0, high }) if high >= 1 => Integer({ low: 1, high })
		_ => kind
	}

## An `Integer` divisor that is a constant, not 0 (MagicDivision's
## `constant_size`): its size and whether it is negative.
constant_by : LoweringBasics.Kind -> Try({ size : U64, negative : Bool }, [NotConstant])
constant_by = |divisor|
	match (MagicDivision.constant_size(divisor), divisor) {
		(Ok(size), Integer({ low, high: _ })) => Ok({ size, negative: low < 0 })
		_ => Err(NotConstant)
	}

## The largest size, distance from 0, of any whole number in a range.
largest_size : { low : I128, high : I128 } -> I128
largest_size = |{ low, high }| I128.max(0 - low, high)

## An `Integer`'s bounds, in 128 bits, so a product of two can't overflow.
wide_bounds : { low : I64, high : I64 } -> { low : I128, high : I128 }
wide_bounds = |{ low, high }| { low: low.to_i128(), high: high.to_i128() }

## A 128-bit whole number held to the signed 64-bit range.
nearest_64_bit_value : I128 -> I64
nearest_64_bit_value = |number|
	I128.min(I128.max(number, 0 - most_in_64_bits - 1), most_in_64_bits).to_i64_wrap()

## The most an i64 holds, 2^53 - 1.
most_in_range : I128
most_in_range = 9007199254740991

## The most a signed 64-bit integer holds, 2^63 - 1.
most_in_64_bits : I128
most_in_64_bits = 9223372036854775807

## A label of this instruction's own, past a test that holds.
ok_label : LoweringBasics.Site, Str -> Str
ok_label = |site, what| "${LoweringBasics.place_label(site.context, site.at)}_kava_${what}"

## A kind narrowed to the type's range (the trap's, kava's facts carry
## it), which a trap's test has proved: an `Integer`'s range cut to it, any
## other kind as it is.
narrowed_kind : LoweringBasics.Kind, { low : I64, high : I64 } -> LoweringBasics.Kind
narrowed_kind = |kind, range|
	match kind {
		Integer({ low, high }) =>
			Integer({ low: I64.max(low, range.low), high: I64.min(high, range.high) })
		_ => kind
	}

## The statements that throw the message whose text is at `text` when the
## value at `place`, of `kind`, lies outside `scalar`'s `range`: none for an
## `Integer` already within it. A double's truncation is left in `rax`
## (`unsigned_items`).
range_items : RangeTest -> List(Assembly.Statement)
range_items = |
	{
		place,
		kind,
		scalar,
		range,
		text,
		label,
	},
| {
	loaded = match kind {
		Integer({ low, high }) =>
			if low >= range.low and high <= range.high {
				return []
			} else {
				[Emit.load(Rax, place)]
			}
		_ => [
			Instruction(MovsdLoad({ to: Xmm0, from: place })),
			Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
		]
	}
	[
		loaded,
		range_tested_items({ scalar, range, label }),
		throw_items({ text, label }),
	].join()
}

## The test of the whole number in `rax` against `scalar`'s `range`, a jump
## to `label` when it is in: an `i32` by `movsxd` and a compare (its low 32
## bits sign-extended give it back exactly when it is one), an `i64` by its
## distance from -(2^53 - 1), unsigned. `rax` is left as it was.
range_tested_items : {
	scalar : [Whole32, Whole64],
	range : { low : I64, high : I64 },
	label : Str,
} -> List(Assembly.Statement)
range_tested_items = |{ scalar, range, label }|
	match scalar {
		Whole32 => [
			Instruction(Movsxd({ to: Rcx, from: Rax })),
			Emit.cmp(Rcx, Rax),
			Emit.jcc(E, label),
		]
		Whole64 => [
			Emit.imm(Rcx, range.high),
			Emit.mov(Rdx, Rax),
			Emit.plus(Rdx, Rcx),
			Emit.imm(Rcx, range.high + range.high),
			Emit.cmp(Rdx, Rcx),
			Emit.jcc(Be, label),
		]
	}

## The statements that stop with the message whose text is at `text` when
## the value at `place`, of `kind`, a whole number, lies outside `low` to
## `high`: none for an `Integer` already within them.
bounded_items : {
	place : X86.Mem,
	kind : LoweringBasics.Kind,
	low : I64,
	high : I64,
	text : Str,
	label : Str,
} -> List(Assembly.Statement)
bounded_items = |bounded| {
	loaded = match bounded.kind {
		Integer(known) =>
			if known.low >= bounded.low and known.high <= bounded.high {
				return []
			} else {
				[Emit.load(Rax, bounded.place)]
			}
		_ => [
			Instruction(MovsdLoad({ to: Xmm0, from: bounded.place })),
			Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
		]
	}
	# Its distance from `low` is at most the span exactly when it is in.
	tested = [
		Emit.imm(Rcx, 0 - bounded.low),
		Emit.mov(Rdx, Rax),
		Emit.plus(Rdx, Rcx),
		Emit.imm(Rcx, bounded.high - bounded.low),
		Emit.cmp(Rdx, Rcx),
		Emit.jcc(Be, bounded.label),
	]
	stopped = throw_items({ text: bounded.text, label: bounded.label })
	[loaded, tested, stopped].join()
}

## The statements that throw the message whose text is at `text` when the
## value at `place`, of `kind`, is zero (or -0): none for an `Integer` whose
## range holds no 0.
zero_items : ZeroTest -> List(Assembly.Statement)
zero_items = |{ place, kind, text, label }| {
	tested = match kind {
		Integer({ low, high }) =>
			if low > 0 or high < 0 {
				return []
			} else {
				[
					Emit.load(Rax, place),
					Emit.test(Rax, Rax),
					Emit.jcc(Ne, label),
				]
			}
		# The sign shifted out, so -0 tests as 0 does.
		_ => [
			Emit.load(Rax, place),
			Emit.shl(Rax, 1),
			Emit.test(Rax, Rax),
			Emit.jcc(Ne, label),
		]
	}
	tested.concat(throw_items({ text, label }))
}

## How a trapped operation's answer is left once its test has passed
## (x86/INTEGERS.md, §2, "A trapped operation's answer").
AnswerShape : [
	## An `Integer` as it is, narrowed to the type's range.
	Narrowed,

	## A double's truncation, which the test left in `rax`, stored as the
	## integer it is, an `Integer` of the range.
	Stored,

	## In a program with a `try`, which makes no `Integer`, a double that
	## could be -0 made its truncation, as an integer type holds no -0.
	Unsigned,

	## In a program with a `try`, a double that can't be -0, as it is.
	AsIs,
]

## The shape of a trapped answer of `kind`; `signed` when doubles could
## make it -0.
answer_shape : LoweringBasics.Site, { kind : LoweringBasics.Kind, signed : Bool } -> AnswerShape
answer_shape = |site, { kind, signed }|
	if LoweringBasics.is_integer(kind) {
		Narrowed
	} else if !site.context.trying {
		Stored
	} else if signed {
		Unsigned
	} else {
		AsIs
	}

## The state once the answer of `kind` on top of `after` is left in
## `shape`, of the type's `range`.
answered_state : LoweringBasics.State,
{
	shape : AnswerShape,
	kind : LoweringBasics.Kind,
	range : { low : I64, high : I64 },
} -> LoweringBasics.State
answered_state = |after, { shape, kind, range }|
	match shape {
		Narrowed => LoweringBasics.with_top(
			LoweringBasics.without_top(after, 1),
			narrowed_kind(kind, range),
		)
		Stored => LoweringBasics.with_top(LoweringBasics.without_top(after, 1), Integer(range))
		Unsigned | AsIs => after
	}

## The statements that leave the answer at `answer` in `shape`.
answer_items : AnswerShape, X86.Mem -> List(Assembly.Statement)
answer_items = |shape, answer|
	match shape {
		Narrowed | AsIs => []
		Stored => [Emit.store(answer, Rax)]
		Unsigned => unsigned_items(answer)
	}

## A zero test's value at `place`, of `kind`, and its throw of the message
## whose text is at `text` (`zero_items`).
ZeroTest : {
	place : X86.Mem,
	kind : LoweringBasics.Kind,
	text : Str,
	label : Str,
}

## A throw of the message whose text is at `text`, then `label` where the
## test's way on lands (`throw_items`).
Thrown : { text : Str, label : Str }

## A range test's value at `place`, of `kind`, and its throw of the message
## whose text is at `text` (`range_items`).
RangeTest : {
	place : X86.Mem,
	kind : LoweringBasics.Kind,
	scalar : [Whole32, Whole64],
	range : { low : I64, high : I64 },
	text : Str,
	label : Str,
}

## The whole number in `rax` stored at `place` as a double: a double's
## truncation made the answer, which is the double itself but 0 for -0, as
## an i32 or an i64 holds no -0 (kava/LANGUAGE.md, "No -0").
unsigned_items : X86.Mem -> List(Assembly.Statement)
unsigned_items = |place| [
	Instruction(Cvtsi2sd({ to: Xmm0, from: Rax })),
	Instruction(MovsdStore({ to: place, from: Xmm0 })),
]

## The throw of the message whose text is at `text`, by the trap routine,
## then `label`, where the test's way on lands.
throw_items : Thrown -> List(Assembly.Statement)
throw_items = |{ text, label }| [
	Emit.address_of(Rsi, text),
	Emit.jmp(TypedLowering.trap_routine),
	Emit.mark(label),
]

## The double at `place`, of `kind`, in `xmm`: an `Integer` converted.
double_items : {
	place : X86.Mem,
	kind : LoweringBasics.Kind,
	xmm : X86.Xmm,
} -> List(Assembly.Statement)
double_items = |{ place, kind, xmm }|
	if LoweringBasics.is_integer(kind) {
		[Emit.load(Rax, place), Instruction(Cvtsi2sd({ to: xmm, from: Rax }))]
	} else {
		[Instruction(MovsdLoad({ to: xmm, from: place }))]
	}

## Whether a kind is a number's, as kava's types prove the operands are: a
## double, an `Integer`, or a value whose bits are a double's.
is_number_kind : LoweringBasics.Kind -> Bool
is_number_kind = |kind| LoweringBasics.holds_double_bits(kind) or LoweringBasics.is_integer(kind)

## `divTrunc` or `divFloor` (`floored`) of two `Integer`s, the dividend at
## `dividend`, of `range`, and the divisor at `divisor`, in the callee's
## place (x86/INTEGERS.md, §3): the divisor's `zero` test, then `cqo; idiv`,
## always 64-bit, so -2^31 by -1 can't fault, and no dividend is -2^63. A
## floor is the truncation less 1 where the remainder isn't 0 and its sign
## differs from the divisor's. A quotient's size is at most the dividend's,
## the floor's too, as the divisor's is at least 1; only where that passes
## the type's range (an i32's -2^31 by -1) is it tested (QuotientRange, the
## decision's one home, js-to-wasm's too). An integer's
## quotient is never -0. With `shared`, the remainder is kept in the
## divisor's place for the `%` after (`shared_remainder`).
integer_quotient_items : LoweringBasics.Site,
{
	gone : LoweringBasics.State,
	dividend : X86.Mem,
	divisor : X86.Mem,
	callee : X86.Mem,
	range : { low : I64, high : I64 },
	floored : Bool,
	trap : LoweringBasics.Trap,
	shared : Bool,
	divisor_kind : LoweringBasics.Kind,
} -> LoweringBasics.Lowered
integer_quotient_items = |
	site,
	{
		gone,
		dividend,
		divisor,
		callee,
		range,
		floored,
		trap,
		shared,
		divisor_kind,
	},
| {
	bound = QuotientRange.size_bound(range)
	# A constant divisor's truncated quotient by the magic multiply
	# (MagicDivision), negated for a negative divisor; the dividend itself
	# for a divisor of size 1. A floor or a shared remainder takes the `idiv`.
	way = match constant_by(divisor_kind) {
		Ok({ size, negative }) if !floored and !shared =>
			Multiplied({ size, negative, signed: range.low < 0 })
		_ =>
			if TypedLowering.fits_div32({
				dividend: Integer(range),
				divisor: nonzero_divisor(divisor_kind),
			}) {
				Divided32
			} else {
				Divided64
			}
	}
	rounding =
		if floored {
			Floored(ok_label(site, "floored"))
		} else {
			Truncated
		}
	# A dividend and a divisor at least 0 make a quotient at least 0.
	least = match divisor_kind {
		Integer({ low, high: _ }) if range.low >= 0 and low >= 0 => 0
		_ => 0 - bound
	}
	LoweringBasics.falling(
		LoweringBasics.site_items(
			site,
			|_| typed_items(
				IntegerDivided({
					zero: zero_thrown(site, trap),
					dividend,
					divisor,
					divisor_kind,
					callee,
					way,
					shared,
					rounding,
					tested: if QuotientRange.is_tested({ dividend: range, trap: trap.range }) {
						Tested(LoweringBasics.text_label(site, trap.overflow))
					} else {
						Untested
					},
					trap,
					label: ok_label(site, "range"),
				}),
			),
		),
		LoweringBasics.with_top(
			gone,
			LoweringBasics.integer_within_type({ low: least, high: bound }, trap.range),
		),
	)
}

## The statements of `integer_quotient_items`'s quotient: the divisor's
## zero test, the division its `way` says, the remainder kept, the floor,
## and the range test where the quotient may pass the type's, throwing the
## overflow message whose text is at `tested`'s label.
integer_divided_items : {
	zero : Thrown,
	dividend : X86.Mem,
	divisor : X86.Mem,
	divisor_kind : LoweringBasics.Kind,
	callee : X86.Mem,
	way : QuotientWay,
	shared : Bool,
	rounding : Rounding,
	tested : [Tested(Str), Untested],
	trap : LoweringBasics.Trap,
	label : Str,
} -> List(Assembly.Statement)
integer_divided_items = |
	{
		zero,
		dividend,
		divisor,
		divisor_kind,
		callee,
		way,
		shared,
		rounding,
		tested,
		trap,
		label,
	},
| {
	divided = match way {
		Multiplied({ size, negative, signed }) => {
			made =
				if size == 1 {
					[Emit.mov(Rdx, Rcx)]
				} else {
					MagicDivision.magic_quotient_items({ divisor: size, signed })
				}
			negated =
				if negative {
					[Instruction(Neg(Rdx))]
				} else {
					[]
				}
			[
				[Emit.load(Rcx, dividend)],
				made,
				negated,
				[Emit.mov(Rax, Rdx)],
			].join()
		}
		Divided32 => TypedLowering.div32_items({ left: dividend, right: divisor })
		Divided64 => [
			Emit.load(Rax, dividend),
			Instruction(Cqo),
			Emit.load(Rcx, divisor),
			Instruction(Idiv(Rcx)),
		]
	}
	# The remainder kept in the divisor's place for the `%` that shares this
	# `idiv` (`shared_remainder`).
	kept =
		if shared {
			[Emit.store(divisor, Rdx)]
		} else {
			[]
		}
	rounded = match rounding {
		Floored(done) => [
			Emit.test(Rdx, Rdx),
			Emit.jcc(E, done),
			Instruction(
				Alu({
					operation: Xor,
					to: Rdx,
					from: Rcx,
				}),
			),
			Emit.jcc(Ns, done),
			Emit.minus_imm(Rax, 1),
			Emit.mark(done),
		]
		Truncated => []
	}
	range_tested = match tested {
		Tested(text) =>
			range_tested_items({ scalar: trap.scalar, range: trap.range, label })
				.concat(throw_items({ text, label }))
		Untested => []
	}
	[
		zero_items({
			place: divisor,
			kind: divisor_kind,
			text: zero.text,
			label: zero.label,
		}),
		divided,
		kept,
		rounded,
		range_tested,
		[Emit.store(callee, Rax)],
	].join()
}

## The throw of a divisor of zero, its trap's `zero` message, past the
## instruction's `zero` label.
zero_thrown : LoweringBasics.Site, LoweringBasics.Trap -> Thrown
zero_thrown = |site, trap| {
	text: LoweringBasics.text_label(site, trap.zero),
	label: ok_label(site, "zero"),
}

## A conversion's call, `count` arguments over its name's place.
conversion_items : LoweringBasics.Site,
{
	state : LoweringBasics.State,
	count : U64,
	name : Str,
	trap : LoweringBasics.Trap,
} -> Try(LoweringBasics.Lowered, [Refused(Str)])
conversion_items = |site, { state, count, name, trap }| {
	depth = state.stack_kinds.len()
	callee = LoweringBasics.stack_place(site.code, depth - count - 1)
	argument = |down| LoweringBasics.stack_place(site.code, depth - 1 - down)
	for down in 0..<count {
		kind = LoweringBasics.kind_below(state, down)
		if !is_number_kind(kind) {
			phrase = LoweringBasics.kind_phrase(kind)
			return LoweringBasics.refusal(site, "`${name}` of ${phrase}")
		}
	}
	gone = LoweringBasics.without_top(state, count + 1)
	match (name, count, trap.kind) {
		("divTrunc", 2, Divided) | ("divFloor", 2, Divided) => {
			left = LoweringBasics.kind_below(state, 1)
			right = LoweringBasics.kind_below(state, 0)
			# A zero divisor traps first, then the quotient truncated, then
			# its range. A floor is the truncation less one when the quotient
			# lies below it; the range's test holds for it too, since an
			# integer quotient past the range's edge is a whole one (a divisor
			# of 1 or -1). The answer is the truncation as a double, so a
			# quotient of 0 is 0 whatever the signs (`Math.trunc(-1 / 2)` is
			# -0 in doubles; an integer holds no -0).
			match (left, right) {
				(Integer(dividend), Integer(_)) if !site.context.trying =>
					return Ok(
						integer_quotient_items(
							site,
							{
								gone,
								dividend: argument(1),
								divisor: argument(0),
								callee,
								range: dividend,
								floored: name == "divFloor",
								trap,
								shared: name == "divTrunc"
									and TypedLowering.shared_remainder(
										site,
										{ at: site.at + 4, left, right },
									).is_ok(),
								divisor_kind: right,
							},
						),
					)
				_ => {}
			}
			# A double operand's quotient is the integer the test truncated
			# (x86/INTEGERS.md, §3, "Mixed answers"), but in a program with a
			# `try`, which makes no `Integer`.
			shape = answer_shape(site, { kind: Number, signed: True })
			answered = match shape {
				Stored => Integer(trap.range)
				_ => Number
			}
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| typed_items(
							DoublesDivided({
								zero: zero_thrown(site, trap),
								dividend: argument(1),
								divisor: argument(0),
								left,
								right,
								callee,
								test: {
									place: callee,
									kind: Number,
									scalar: trap.scalar,
									range: trap.range,
									text: LoweringBasics.text_label(site, trap.overflow),
									label: ok_label(site, "range"),
								},
								rounding: if name == "divFloor" {
									Floored(ok_label(site, "floored"))
								} else {
									Truncated
								},
								shape,
							}),
						),
					),
					LoweringBasics.with_top(gone, answered),
				),
			)
		}
		("wrapI32", 1, Kept) => {
			# ToInt32: the value's low 32 bits, sign-extended. A double is
			# truncated first; past 2^63 the truncation is the one value
			# 2^63's bits name, whose low half is 0, which is right for NaN and
			# the infinities and is stopped for any finite value.
			kind = LoweringBasics.kind_below(state, 0)
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| typed_items(
							Wrapped({
								argument: argument(0),
								kind,
								callee,
								label: ok_label(site, "wrapped"),
							}),
						),
					),
					LoweringBasics.with_top(gone, Integer(trap.range)),
				),
			)
		}
		(_, 1, Kept) => {
			kind = LoweringBasics.kind_below(state, 0)
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| typed_items(Copied({ argument: argument(0), callee })),
					),
					LoweringBasics.with_top(gone, kind),
				),
			)
		}
		(_, 1, Converted) => {
			kind = LoweringBasics.kind_below(state, 0)
			label = ok_label(site, "converted")
			# A double's answer is its truncation, which the test left in
			# `rax`: `toI64(-0)` is 0, as an integer holds no -0.
			Ok(
				LoweringBasics.falling(
					LoweringBasics.site_items(
						site,
						|_| typed_items(
							Converted({
								argument: argument(0),
								kind,
								trap,
								before: LoweringBasics.text_label(site, trap.before),
								after: LoweringBasics.text_label(site, trap.after),
								label,
								callee,
							}),
						),
					),
					LoweringBasics.with_top(gone, narrowed_kind(kind, trap.range)),
				),
			)
		}
		_ => {
			given = LoweringBasics.count_text(count, "argument")
			LoweringBasics.refusal(site, "`${name}` with ${given}")
		}
	}
}

## What this module's lowerings decided to emit for an integer type's
## operation: a test its trap needs, the operation done in int64, or a
## conversion's call.
TypedPlan : [
	## A divisor tested for zero before a `%` (`zero_items`).
	ZeroTested(ZeroTest),

	## A `%`'s answer at `answer`, after the `%`, left in `shape`: a
	## double's truncated first, unless it is `Narrowed`, an `Integer`.
	RemainderAnswered({ answer : X86.Mem, shape : AnswerShape }),

	## An index tested whole and inside the array before an item's read
	## (`Below` its length) or store (`AtMost` it) (`bounds_items`).
	BoundsTested(TypedLowering.BoundsTest),

	## A Map's `get` answer at `answer` tested for `undefined` after the call,
	## a missing key throwing the message whose text is at `text`.
	MissingTested(
		{
			answer : X86.Mem,
			label : Str,
			text : Str,
		},
	),

	## An arithmetic answer at `answer` tested in the trap's range, unless the
	## test `Moved` to a read's cold way or a chain's compare, then left in
	## `shape`.
	ArithmeticTested(
		{
			test : [Tested(RangeTest), Moved],
			answer : X86.Mem,
			shape : AnswerShape,
		},
	),

	## A slot's new number tested in the trap's range, and its truncation
	## stored back to the slot as an integer when `restored`.
	SlotTested({ test : RangeTest, restored : Bool }),

	## A step's answer at `place` tested within `low` to `high`, throwing
	## the message whose text is at `text` (`bounded_items`).
	StepTested(
		{
			place : X86.Mem,
			kind : LoweringBasics.Kind,
			low : I64,
			high : I64,
			text : Str,
			label : Str,
		},
	),

	## An `Integer`'s `+`, `-`, `*` or `%` of the operands at `left` and
	## `right` (or the product its loop `kept`, at its place) in int64, a
	## `%` by a `constant_divisor` a magic multiply and a `narrow` one a
	## 32-bit `div`, the answer tested as `test` says and stored at `left`.
	IntegerOperated(
		{
			kept : Try(X86.Mem, [NotKept]),
			left : X86.Mem,
			right : X86.Mem,
			operator : Ast.BinaryOperator,
			constant_divisor : Try({ size : U64, negative : Bool }, [NotConstant]),
			dividend_signed : Bool,
			narrow : Bool,
			test : IntegerTest,
			trap : LoweringBasics.Trap,
			label : Str,
			fail : Str,
		},
	),

	## `s += x` of an integer slot at `place` and an `Integer` at `top`, in
	## int64, the sum tested as `test` says, then written to both.
	IntegerAppended(
		{
			place : X86.Mem,
			top : X86.Mem,
			test : IntegerTest,
			trap : LoweringBasics.Trap,
			label : Str,
		},
	),

	## `divTrunc` or `divFloor` of two `Integer`s, after the zero test of
	## the divisor at `divisor`: a magic multiply by a constant divisor, a
	## 32-bit `div` where both fit, or else a 64-bit `idiv` (`way`); the
	## remainder kept in the divisor's place when `shared`, the quotient
	## rounded as `rounding` says, tested in range when `tested` (the overflow
	## message's text at its label), and stored at `callee`.
	IntegerDivided(
		{
			zero : Thrown,
			dividend : X86.Mem,
			divisor : X86.Mem,
			divisor_kind : LoweringBasics.Kind,
			callee : X86.Mem,
			way : QuotientWay,
			shared : Bool,
			rounding : Rounding,
			tested : [Tested(Str), Untested],
			trap : LoweringBasics.Trap,
			label : Str,
		},
	),

	## `divTrunc` or `divFloor` of doubles, after the zero test of the
	## divisor at `divisor`, of `right`: the quotient at `callee` tested in
	## range (`test`), rounded as `rounding` says, and left in `shape`.
	DoublesDivided(
		{
			zero : Thrown,
			dividend : X86.Mem,
			divisor : X86.Mem,
			left : LoweringBasics.Kind,
			right : LoweringBasics.Kind,
			callee : X86.Mem,
			test : RangeTest,
			rounding : Rounding,
			shape : AnswerShape,
		},
	),

	## `wrapI32` of the value at `argument`: its low 32 bits, sign-extended,
	## at `callee`; a double's past 2^63 stops at `label`'s test.
	Wrapped(
		{
			argument : X86.Mem,
			kind : LoweringBasics.Kind,
			callee : X86.Mem,
			label : Str,
		},
	),

	## A conversion that is its value (`toNumber`, `toI64` of an `i32`): the
	## value at `argument` copied to `callee`. `wrapI64` never comes here:
	## kava refuses it (KavaTypingExpressions), and `wrapI32` is `Wrapped`.
	Copied({ argument : X86.Mem, callee : X86.Mem }),

	## `toI32` or `toI64` of the value at `argument`, tested whole and in the
	## trap's range, its message holding the value between the texts at
	## `before` and `after`, the answer at `callee`.
	Converted(
		{
			argument : X86.Mem,
			kind : LoweringBasics.Kind,
			trap : LoweringBasics.Trap,
			before : Str,
			after : Str,
			label : Str,
			callee : X86.Mem,
		},
	),
]

## Where an `Integer` operation's answer is tested for its type's range,
## each test throwing the overflow message whose text is at its label.
IntegerTest : [
	## Not here: none is needed, or it moved to a read's cold way or to a
	## chain's compare.
	Untested,

	## The range test moved to a chain's compare, but a product that may
	## pass int64 keeps its `jo` here.
	OverflowTested(Str),

	## A `jo` for a product that may pass int64, then the range test.
	OverflowAndRangeTested(Str),

	## The range test alone.
	RangeTested(Str),
]

## How a quotient of two `Integer`s is divided (`integer_quotient_items`).
QuotientWay : [
	## By a constant divisor of `size`, negated when `negative`, a magic
	## multiply (MagicDivision), `signed` when the dividend may be negative.
	Multiplied(
		{
			size : U64,
			negative : Bool,
			signed : Bool,
		},
	),

	## Both within 32 bits, the dividend at least 0: a 32-bit `div`.
	Divided32,

	## A 64-bit `idiv`, the dividend sign-extended first.
	Divided64,
]

## Whether a quotient is floored, its done label given, or left truncated.
Rounding : [Floored(Str), Truncated]

## The statements that carry out a typed plan.
typed_items : TypedPlan -> List(Assembly.Statement)
typed_items = |plan|
	match plan {
		ZeroTested(zero) => zero_items(zero)
		RemainderAnswered({ answer, shape }) => {
			truncated = match shape {
				Narrowed => []
				_ => [
					Instruction(MovsdLoad({ to: Xmm0, from: answer })),
					Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
				]
			}
			List.concat(truncated, answer_items(shape, answer))
		}
		BoundsTested(bounds) => TypedLowering.bounds_items(bounds)
		MissingTested({ answer, label, text }) =>
			[
				Emit.load(Rax, answer),
				Emit.imm(Rcx, Boxing.undefined_bits),
				Emit.cmp(Rax, Rcx),
				Emit.jcc(Ne, label),
			].concat(throw_items({ text, label }))
		ArithmeticTested({ test, answer, shape }) => {
			checked = match test {
				Tested(range_test) => range_items(range_test)
				Moved => []
			}
			List.concat(checked, answer_items(shape, answer))
		}
		SlotTested({ test, restored }) => {
			checked = range_items(test)
			if restored {
				checked.append(Emit.store(test.place, Rax))
			} else {
				checked
			}
		}
		StepTested(bounded) => bounded_items(bounded)
		IntegerOperated(
			{
				kept,
				left,
				right,
				operator,
				constant_divisor,
				dividend_signed,
				narrow,
				test,
				trap,
				label,
				fail,
			},
		) => {
			loaded = match kept {
				Ok(product) => [Emit.load(Rax, product)]
				Err(NotKept) => [Emit.load(Rax, left), Emit.load(Rcx, right)]
			}
			operated = match (kept, operator) {
				(Ok(_), _) => []
				(_, Add) => [Emit.plus(Rax, Rcx)]
				(_, Subtract) => [Emit.minus(Rax, Rcx)]
				(_, Remainder) =>
					match constant_divisor {
						# A constant divisor's remainder by the magic multiply
						# (MagicDivision), the dividend's sign kept; 0 by a divisor of size 1.
						Ok({ size: 1, negative: _ }) => [Emit.zero(Rax)]
						Ok({ size, negative: _ }) =>
							[Emit.mov(Rcx, Rax)]
								.concat(
									MagicDivision.magic_remainder_items({
										divisor: size,
										signed: dividend_signed,
									}),
								)
								.append(Emit.mov(Rax, Rcx))
						# Both within 32 bits, the dividend at least 0: a 32-bit `div`.
						Err(NotConstant) if narrow => [
							Emit.zero(Rdx),
							Instruction(Div32(Rcx)),
							Emit.mov(Rax, Rdx),
						]
						# The remainder in `rdx`, the dividend sign-extended into it first.
						Err(NotConstant) => [
							Instruction(Cqo),
							Instruction(Idiv(Rcx)),
							Emit.mov(Rax, Rdx),
						]
					}
				_ => [Instruction(Imul({ to: Rax, from: Rcx }))]
			}
			tested = match test {
				Untested => []
				OverflowTested(text) =>
					[Emit.jcc(No, label)].concat(throw_items({ text, label }))
				OverflowAndRangeTested(text) =>
					[
						[Emit.jcc(O, fail)],
						range_tested_items({ scalar: trap.scalar, range: trap.range, label }),
						[Emit.mark(fail)],
						throw_items({ text, label }),
					].join()
				RangeTested(text) =>
					range_tested_items({ scalar: trap.scalar, range: trap.range, label })
						.concat(throw_items({ text, label }))
			}
			[
				loaded,
				operated,
				tested,
				[Emit.store(left, Rax)],
			].join()
		}
		IntegerAppended({ place, top, test, trap, label }) => {
			tested = match test {
				Untested => []
				OverflowTested(text) | OverflowAndRangeTested(text) | RangeTested(text) =>
					range_tested_items({ scalar: trap.scalar, range: trap.range, label })
						.concat(throw_items({ text, label }))
			}
			[
				[
					Emit.load(Rax, place),
					Emit.load(Rcx, top),
					Emit.plus(Rax, Rcx),
				],
				tested,
				[Emit.store(place, Rax), Emit.store(top, Rax)],
			].join()
		}
		IntegerDivided(divided) => integer_divided_items(divided)
		DoublesDivided(
			{
				zero,
				dividend,
				divisor,
				left,
				right,
				callee,
				test,
				rounding,
				shape,
			},
		) => {
			zeroed = zero_items({
				place: divisor,
				kind: right,
				text: zero.text,
				label: zero.label,
			})
			divided = [
				double_items({
					place: dividend,
					kind: left,
					xmm: Xmm0,
				}),
				double_items({
					place: divisor,
					kind: right,
					xmm: Xmm1,
				}),
				[
					Emit.double_quotient(Xmm0, Xmm1),
					Instruction(MovsdStore({ to: callee, from: Xmm0 })),
				],
			].join()
			rounded = match rounding {
				Floored(done) => [
					Instruction(MovsdLoad({ to: Xmm0, from: callee })),
					Instruction(Cvtsi2sd({ to: Xmm1, from: Rax })),
					Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
					Emit.jcc(Ae, done),
					Emit.minus_imm(Rax, 1),
					Emit.mark(done),
				]
				Truncated => []
			}
			[
				zeroed,
				divided,
				range_items(test),
				rounded,
				answer_items(shape, callee),
			].join()
		}
		Wrapped({ argument, kind, callee, label }) => {
			whole =
				if LoweringBasics.is_integer(kind) {
					[Emit.load(Rax, argument)]
				} else {
					[
						[
							Instruction(MovsdLoad({ to: Xmm0, from: argument })),
							Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
							Emit.imm(Rcx, 1),
							Emit.shl(Rcx, 63),
							Emit.cmp(Rax, Rcx),
							Emit.jcc(Ne, label),
							Emit.double_copy(Xmm1, Xmm0),
							Emit.double_difference(Xmm1, Xmm1),
							Instruction(Ucomisd({ left: Xmm1, right: Xmm1 })),
							Emit.jcc(P, label),
						],
						RuntimeBuilders.stopping_items("runtime_text_wrap_past"),
						[Emit.mark(label)],
					].join()
				}
			whole.concat([Instruction(Movsxd({ to: Rax, from: Rax })), Emit.store(callee, Rax)])
		}
		Copied({ argument, callee }) => [Emit.load(Rax, argument), Emit.store(callee, Rax)]
		Converted(
			{
				argument,
				kind,
				trap,
				before,
				after,
				label,
				callee,
			},
		) => {
			range = trap.range
			# The value made a string by the routine is a double's bits.
			thrown = List.concat(
				double_items({ place: argument, kind, xmm: Xmm0 }),
				[
					Instruction(MovqFromXmm({ to: Rdi, from: Xmm0 })),
					Emit.address_of(Rsi, before),
					Emit.address_of(Rdx, after),
					Emit.jmp(TypedLowering.conversion_routine),
					Emit.mark(label),
				],
			)
			in_range = [
				Emit.imm(Rcx, 0 - range.low),
				Emit.mov(Rdx, Rax),
				Emit.plus(Rdx, Rcx),
				Emit.imm(Rcx, range.high - range.low),
				Emit.cmp(Rdx, Rcx),
				Emit.jcc(Be, label),
			]
			# Whole: the double back from its truncation is itself; in range:
			# the truncation's distance from the least is at most the span.
			tested = match kind {
				Integer({ low, high }) if low >= range.low and high <= range.high => []
				Integer(_) => [[Emit.load(Rax, argument)], in_range, thrown].join()
				_ => {
					fail = "${label}_fail"
					whole = [
						Instruction(MovsdLoad({ to: Xmm0, from: argument })),
						Instruction(Cvttsd2si({ to: Rax, from: Xmm0 })),
						Instruction(Cvtsi2sd({ to: Xmm1, from: Rax })),
						Instruction(Ucomisd({ left: Xmm0, right: Xmm1 })),
						Emit.jcc(P, fail),
						Emit.jcc(Ne, fail),
					]
					[whole, in_range, [Emit.mark(fail)], thrown].join()
				}
			}
			answered =
				if LoweringBasics.is_integer(kind) {
					[Emit.load(Rax, argument), Emit.store(callee, Rax)]
				} else {
					unsigned_items(callee)
				}
			tested.concat(answered)
		}
	}

## Whether a receiver is an array whose kind says so (no tag test), in any
## layout (x86/ARRAY_LAYOUTS.md, §3, group A).
is_known_array : LoweringBasics.Kind -> Bool
is_known_array = |kind|
	match kind {
		Array(_) => True
		_ => False
	}

## Whether an item read or store of a receiver and an index of these kinds
## is lowered in line with no tag test (IndexLowering's `access_of` and
## `fates_of`): a known array (`is_known_array`), or an array of numbers,
## taken as `Array(Boxed)`, at an `Integer` or a double index.
is_in_line : LoweringBasics.Kind, LoweringBasics.Kind -> Bool
is_in_line = |receiver, index| {
	known = is_known_array(receiver) or LoweringBasics.holds_numbers(receiver)
	indexed = LoweringBasics.is_integer(index) or index == Number
	known and indexed
}

## The power routine of an integer type.
power_routine : [Whole32, Whole64] -> Str
power_routine = |scalar|
	match scalar {
		Whole32 => "runtime_kava_power_i32"
		Whole64 => "runtime_kava_power_i64"
	}

## An integer type's power routine, IntegerPower.roc's steps in its order:
## the base in `rdi`, the exponent in `rsi`, the overflow message's text at
## `rdx` and the negative exponent's at `r8`; the answer in `rax`. A
## negative exponent takes `negative_way` of the bases 1 and -1, and traps
## for any other. The loop holds the base in `r10`, the exponent in `r11`
## and the result in `rax`; each product is `imul`, `jo` and the type's
## range test (`range_tested_items`), `r8` holding the result while the
## base is squared in `rax`. The overflow's text waits in `rsi`, which the
## loop never writes, so an overflow jumps straight to the trap: a stop's
## own label after the routine's `ret` would be a stop no declaration
## names (RuntimeBuilders' `stops_checked`).
power_routine_items : [Whole32, Whole64], { low : I64, high : I64 } -> List(Assembly.Statement)
power_routine_items = |scalar, range| {
	name = power_routine(scalar)
	label = |what| "${name}_${what}"
	trap = |text| [Emit.mov(Rsi, text), Emit.jmp(TypedLowering.trap_routine)]
	tested = |at| [
		[Emit.jcc(O, TypedLowering.trap_routine)],
		range_tested_items({ scalar, range, label: at }),
		[Emit.jmp(TypedLowering.trap_routine), Emit.mark(at)],
	].join()
	steps = IntegerPower.loop_steps.map_with_index(
		|step, index| {
			here = label("step_${index.to_str()}")
			code = match step {
				Done => [Emit.test(R11, R11), Emit.jcc(E, label("done"))]
				MultiplyIfOdd => {
					past = label("odd_${index.to_str()}")
					[
						[
							Emit.mov(Rcx, R11),
							Emit.bit_and_imm(Rcx, 1),
							Emit.jcc(E, past),
							Instruction(Imul({ to: Rax, from: R10 })),
						],
						tested(past),
					].join()
				}
				Halve => [Emit.shr(R11, 1)]
				Square => {
					past = label("square_${index.to_str()}")
					[
						[
							Emit.mov(R8, Rax),
							Emit.mov(Rax, R10),
							Instruction(Imul({ to: Rax, from: Rax })),
						],
						tested(past),
						[Emit.mov(R10, Rax), Emit.mov(Rax, R8)],
					].join()
				}
				Again => [Emit.jmp(label("step_0"))]
			}
			[Emit.mark(here)].concat(code)
		},
	)
	bases = IntegerPower.negative_bases
	base_tests = bases.map_with_index(
		|listed, index| [
			Emit.imm(Rcx, listed.base),
			Emit.cmp(Rdi, Rcx),
			Emit.jcc(E, label("base_${index.to_str()}")),
		],
	)
	base_ways = bases.map_with_index(
		|listed, index| {
			even = label("even_base_${index.to_str()}")
			way = match listed.way {
				One => [Emit.imm(Rax, 1), Emit.ret]
				ByParity => [
					Emit.imm(Rax, 1),
					Emit.mov(Rcx, Rsi),
					Emit.bit_and_imm(Rcx, 1),
					Emit.jcc(E, even),
					Emit.imm(Rax, -1),
					Emit.mark(even),
					Emit.ret,
				]
				Traps => trap(R8)
			}
			[Emit.mark(label("base_${index.to_str()}"))].concat(way)
		},
	)
	[
		[
			Emit.mark(name),
			Emit.test(Rsi, Rsi),
			Emit.jcc(S, label("negative")),
			Emit.mov(R10, Rdi),
			Emit.mov(R11, Rsi),
			Emit.mov(Rsi, Rdx),
			Emit.imm(Rax, 1),
		],
		steps.join(),
		[
			Emit.mark(label("done")),
			Emit.ret,
			Emit.mark(label("negative")),
		],
		base_tests.join(),
		trap(R8),
		base_ways.join(),
	].join()
}
