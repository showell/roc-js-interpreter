## This module is the wasm lowering's array headers read once
## (wasm/roc/Lower.roc): in a function whose body can change no array's
## header, each read of a parameter's array length or items address is a
## read of a local instead, set once at the function's entry (`read_once`).
##
## **The one fact, `is_steady` of every instruction:** each one of the body is on an
## allow-list that writes no memory, and its one call is the trap routine,
## which never returns. A store, a `memory.grow` or `memory.copy`, any other
## call (a push, a routine's store, a parameter passed on) or an instruction
## the list doesn't name keeps every reload. With none, no header changes
## while the body runs, whoever else holds the array.
##
## **Which parameters, an allow-list too:** one sweep over the whole
## function, nothing path-sensitive. A parameter qualifies only when every
## instruction that touches its local is a `local.get`, and every local it is
## copied into is a depth local set only to it. A set or tee of the
## parameter anywhere, a copy into another parameter, or any other set of a
## local it was copied into keeps all its reloads.
##
## **The reads:** the sweep follows wasm's stack alone (not the locals)
## to name each value a `local.set` takes and each address a header load
## reads: a qualified parameter's `local.get` or its copy's, its
## `i32.wrap_i64`, then the header's `i64.load` of the length or `i32.load`
## of the items' address, which becomes a `drop` of the address and a read
## of the local. After any instruction whose stack the sweep doesn't follow
## it forgets the stack, so a value it can't name is never taken for the
## parameter.

import Arrays
import Wasm

HeaderLocals :: [].{

	## The body with its header reads made reads of locals, and the locals
	## added for them, after `first` (each parameter read: an `i64` length,
	## then an `i32` items' address), set at entry. A body that isn't steady,
	## or reads no header, comes back as it was, with no local.
	read_once : {
		instructions : List(Wasm.Instruction),
		parameters : U64,
		first : U64,
		trap : U64,
	} -> { instructions : List(Wasm.Instruction), locals : List(Wasm.ValueType) }
	read_once = |{ instructions, parameters, first, trap }| {
		unchanged = { instructions, locals: [] }
		if !instructions.all(|instruction| is_steady(instruction, trap)) {
			return unchanged
		}
		# The locals the body sets or tees, none of them a parameter read once.
		var $set = Set.empty()
		for instruction in instructions {
			match instruction {
				LocalSet(local) | LocalTee(local) => {
					$set = $set.insert(local)
				}
				_ => {}
			}
		}
		set = $set
		var $candidates = []
		for slot in 0..<parameters {
			if !set.contains(slot) {
				$candidates = $candidates.append(slot)
			}
		}
		candidates = $candidates
		if candidates.is_empty() {
			return unchanged
		}
		# The rule is one sweep over the whole function, nothing path-sensitive:
		# a parameter is read once only when no instruction sets or tees it, and
		# none sets or tees a local it was copied into with anything but it. A
		# copy is a depth local (never a parameter), every set of it the
		# parameter itself, and the first instruction that touches it, in
		# order, a set: one read before it would read the local's 0.
		swept = header_reads(
			instructions,
			{ candidates: Set.from_list(candidates), copies: Dict.empty() },
		)
		spoiled = swept.copied.to_list().keep_if(
			|
				(local, _),
			| local < parameters or swept.mixed.contains(local) or swept.early.contains(local),
		).map(|(_, slot)| slot)
		kept = candidates.keep_if(|slot| !spoiled.contains(slot))
		if kept.is_empty() {
			return unchanged
		}
		copies = swept.copied.keep_if(
			|
				(local, slot),
			| kept.contains(slot) and local >= parameters and !swept.mixed.contains(local),
		)
		walked = header_reads(instructions, { candidates: Set.from_list(kept), copies })
		if walked.read.is_empty() {
			return unchanged
		}
		read = walked.read.to_list()
		places = read.map_with_index(
			|slot, place| {
				slot,
				length: first + 2 * place,
				items: first + 2 * place + 1,
			},
		)
		# Each header word is read at entry only if the body reads it, so the
		# entry reads nothing the body didn't.
		lengths = walked.out.keep_oks(
			|made|
				match made {
					Length(slot) => Ok(slot)
					_ => Err(NotLength)
				},
		)
		items_read = walked.out.keep_oks(
			|made|
				match made {
					Items(slot) => Ok(slot)
					_ => Err(NotItems)
				},
		)
		entry = places.join_map(
			|place| {
				length = if lengths.contains(place.slot) {
					[
						LocalGet(place.slot),
						I32WrapI64,
						I64Load(Arrays.length_place),
						LocalSet(place.length),
					]
				} else {
					[]
				}
				items = if items_read.contains(place.slot) {
					[
						LocalGet(place.slot),
						I32WrapI64,
						I32Load(Arrays.items_place),
						LocalSet(place.items),
					]
				} else {
					[]
				}
				length.concat(items)
			},
		)
		body = walked.out.join_map(
			|made| match made {
				Kept(instruction) => [instruction]
				Length(slot) => [Drop, LocalGet(local_of(places, slot).length)]
				Items(slot) => [Drop, LocalGet(local_of(places, slot).items)]
			},
		)
		{ instructions: entry.concat(body), locals: places.join_map(|_| [I64, I32]) }
	}

}

## The allow-list: the instructions that write no memory and call nothing
## but the trap routine. Every other one (the stores, `memory.grow`,
## `memory.copy`, an indirect call, any other call) is refused.
is_steady : Wasm.Instruction, U64 -> Bool
is_steady = |instruction, trap| match instruction {
	Call(index) => index == trap
	Unreachable | Nop | Block(_) | Loop(_) | If(_) | Else | End => True
	Br(_) | BrIf(_) | BrTable(_) | Return | Drop | Select => True
	LocalGet(_) | LocalSet(_) | LocalTee(_) | GlobalGet(_) => True
	I32Load(_) | I64Load(_) | F64Load(_) | I32Load8U(_) | MemorySize => True
	I32Const(_) | I64Const(_) | F64Const(_) => True
	I32Eqz | I32Eq | I32Ne | I32LtS | I32LtU | I32GtS => True
	I32GtU | I32LeS | I32LeU | I32GeS | I32GeU => True
	I64Eqz | I64Eq | I64Ne | I64LtS | I64LtU | I64GtS => True
	I64GtU | I64LeS | I64LeU | I64GeS | I64GeU => True
	F64Eq | F64Ne | F64Lt | F64Gt | F64Le | F64Ge => True
	I32Clz | I32Ctz | I32Popcnt | I32Add | I32Sub => True
	I32Mul | I32DivS | I32DivU | I32RemS | I32RemU => True
	I32And | I32Or | I32Xor | I32Shl | I32ShrS | I32ShrU | I32Rotl | I32Rotr => True
	I64Clz | I64Ctz | I64Popcnt | I64Add | I64Sub => True
	I64Mul | I64DivS | I64DivU | I64RemS | I64RemU => True
	I64And | I64Or | I64Xor | I64Shl | I64ShrS | I64ShrU | I64Rotl | I64Rotr => True
	F64Abs | F64Neg | F64Ceil | F64Floor | F64Trunc | F64Nearest | F64Sqrt => True
	F64Add | F64Sub | F64Mul | F64Div | F64Min | F64Max | F64Copysign => True
	I32WrapI64 | I32TruncF64S | I32TruncF64U | I64ExtendI32S | I64ExtendI32U => True
	I64TruncF64S | I64TruncF64U | F64ConvertI32S => True
	F64ConvertI32U | F64ConvertI64S | F64ConvertI64U => True
	I64ReinterpretF64 | F64ReinterpretI64 | F32DemoteF64 | F64PromoteF32 => True
	I32TruncSatF64S | I32TruncSatF64U | I64TruncSatF64S | I64TruncSatF64U => True
	_ => False
}

## A value the walk follows: a parameter's (`I64` of it), its address
## wrapped to `i32`, or one it can't name.
Followed : [Whole(U64), Address(U64), Unnamed]

## An instruction of the body as the walk leaves it: kept, or a header
## load of a parameter's array, its length or its items' address.
Made : [
	Kept(Wasm.Instruction),
	Length(U64),
	Items(U64),
]

## The walk over a body: each instruction made, the parameters whose
## headers it reads, the locals it saw set to a parameter's copy
## (`copied`), those set to anything else as well (`mixed`), and those
## whose first instruction, in order, reads them (`early`). `copies` are the
## locals known to hold a parameter wherever they are read.
header_reads : List(Wasm.Instruction),
{ candidates : Set(U64), copies : Dict(U64, U64) } -> {
	out : List(Made),
	read : Set(U64),
	copied : Dict(U64, U64),
	mixed : Set(U64),
	early : Set(U64),
}
header_reads = |instructions, { candidates, copies }| {
	var $stack = []
	var $out = []
	var $read = Set.empty()
	var $copied = Dict.empty()
	var $mixed = Set.empty()
	var $touched = Set.empty()
	var $early = Set.empty()
	for instruction in instructions {
		match instruction {
			LocalGet(local) => {
				if !$touched.contains(local) {
					$early = $early.insert(local)
				}
				$touched = $touched.insert(local)
				value = if candidates.contains(local) {
					Whole(local)
				} else {
					match copies.get(local) {
						Ok(slot) => Whole(slot)
						Err(_) => Unnamed
					}
				}
				$stack = $stack.append(value)
				$out = $out.append(Kept(instruction))
			}
			LocalSet(local) | LocalTee(local) => {
				$touched = $touched.insert(local)
				value = $stack.last() ?? Unnamed
				match (value, $copied.get(local)) {
					(Whole(slot), Ok(before)) if slot == before => {}
					(Whole(slot), Err(_)) => {
						$copied = $copied.insert(local, slot)
					}
					_ => {
						$mixed = $mixed.insert(local)
					}
				}
				$stack = match instruction {
					LocalTee(_) => $stack
					_ => $stack.drop_last(1)
				}
				$out = $out.append(Kept(instruction))
			}
			I32WrapI64 => {
				value = $stack.last() ?? Unnamed
				wrapped = match value {
					Whole(slot) => Address(slot)
					_ => Unnamed
				}
				$stack = $stack.drop_last(1).append(wrapped)
				$out = $out.append(Kept(instruction))
			}
			I64Load(argument) | I32Load(argument) => {
				value = $stack.last() ?? Unnamed
				made = match (instruction, value) {
					(I64Load(_), Address(slot)) if argument == Arrays.length_place => Length(slot)
					(I32Load(_), Address(slot)) if argument == Arrays.items_place => Items(slot)
					_ => Kept(instruction)
				}
				match made {
					Length(slot) | Items(slot) => {
						$read = $read.insert(slot)
					}
					Kept(_) => {}
				}
				$stack = $stack.drop_last(1).append(Unnamed)
				$out = $out.append(made)
			}
			# A stack this walk doesn't follow: what was on it is forgotten.
			_ => {
				$stack = []
				$out = $out.append(Kept(instruction))
			}
		}
	}
	{
		out: $out,
		read: $read,
		copied: $copied,
		mixed: $mixed,
		early: $early,
	}
}

## A read parameter's two locals.
local_of : List(
	{
		slot : U64,
		length : U64,
		items : U64,
	},
),
U64 -> {
	slot : U64,
	length : U64,
	items : U64,
}
local_of = |places, slot|
	places.find_first(|place| place.slot == slot)
		?? crash "HeaderLocals.local_of: a read parameter has its locals"

## The header loads of a list of instructions.
header_loads : List(Wasm.Instruction) -> U64
header_loads = |instructions|
	instructions.keep_if(
		|instruction|
			match instruction {
				I64Load(_) | I32Load(_) => True
				_ => False
			},
	).len()

## A steady body's length read becomes its local's, at entry.
expect {
	body = [
		LocalGet(0),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		End,
	]
	made = HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 1,
		trap: 9,
	})
	made.locals.len() == 2
		and header_loads(made.instructions.drop_first(4)) == 0
		and made.instructions.len() == 4 + body.len() + 1
}

## Through a depth local, the items' address is read once too.
expect {
	body = [
		LocalGet(0),
		LocalSet(5),
		LocalGet(5),
		I32WrapI64,
		I32Load(Arrays.items_place),
		Drop,
		End,
	]
	made = HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 6,
		trap: 9,
	})
	made.locals.len() == 2
		and header_loads(made.instructions.drop_first(4)) == 0
}

## A body that stores, calls a routine that isn't the trap, or sets the
## parameter keeps its reloads.
expect {
	read = [
		LocalGet(0),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
	]
	stores = read.concat([
		I32Const(0),
		I32Const(1),
		I32Store8({ align: 0, offset: 0 }),
		End,
	])
	calls = read.concat([
		LocalGet(0),
		Call(3),
		Drop,
		End,
	])
	sets = read.concat([I64Const(8), LocalSet(0), End])
	traps = read.concat([Call(9), End])
	kept = |body| HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 1,
		trap: 9,
	}).locals.is_empty()
	kept(stores) and kept(calls) and kept(sets) and !kept(traps)
}

## A depth local read before it is first set from the parameter would read
## its 0, so the parameter keeps its reloads; set first, it is read once.
expect {
	tail = [
		LocalGet(0),
		LocalSet(5),
		LocalGet(5),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		End,
	]
	early = [LocalGet(5), Drop].concat(tail)
	locals_of = |body| HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 6,
		trap: 9,
	}).locals
	locals_of(early).is_empty() and locals_of(tail).len() == 2
}

## The entry reads only the header word the body reads: a length alone.
expect {
	body = [
		LocalGet(0),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		End,
	]
	made = HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 1,
		trap: 9,
	})
	header_loads(made.instructions) == 1
}

## A parameter teed from another spoils both: the one set, and the one
## copied into a parameter.
expect {
	body = [
		LocalGet(0),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		LocalGet(1),
		LocalTee(0),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		End,
	]
	HeaderLocals.read_once({
		instructions: body,
		parameters: 2,
		first: 2,
		trap: 9,
	}).locals.is_empty()
}

## A depth local set to anything but the parameter too is never taken for
## it after a branch.
expect {
	body = [
		LocalGet(0),
		LocalSet(5),
		Block(Empty),
		I64Const(3),
		LocalSet(5),
		LocalGet(5),
		I32WrapI64,
		I64Load(Arrays.length_place),
		Drop,
		End,
		End,
	]
	HeaderLocals.read_once({
		instructions: body,
		parameters: 1,
		first: 6,
		trap: 9,
	}).locals.is_empty()
}
