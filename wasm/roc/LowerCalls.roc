## This module is the wasm lowering's calls (wasm/roc/Lower.roc): a call
## of a function declaration or of a method on an instance, each a direct
## wasm `call`; kava's conversions and `Number`; `Math`'s methods
## (Math.roc); and `console.log` (Printing.roc).

import js.Ast
import Arguments
import Arrays
import Fields
import Math
import Printing
import StringLayout
import Strings
import LowerTypes
import LowerStack
import LowerTraps
import LowerOperators
import LowerHeap

## The lowering's types, each in its one home, LowerTypes.roc.
Context : LowerTypes.Context

Low : LowerTypes.Low

LowerCalls :: [].{

	## A call of one of kava's conversions on numbers, each a double here as
	## strip mode writes it: `toNumber` the value itself; `toI32` and `toI64`
	## the value, tested whole and in the type's range where kava found a trap
	## (`toI64` of an `i32` has none); `divTrunc(a, b)` `Math.trunc(a / b)`
	## and `divFloor(a, b)` `Math.floor(a / b)`, each zero divisor tested
	## before and the quotient's range after, by the trap's type; and
	## `wrapI32(x)` JavaScript's ToInt32 (`x | 0`), which never traps. The
	## answer of `toI32`, `toI64` and the divisions is an integer, which holds
	## no -0 (kava/LANGUAGE.md, "No -0"): `+ 0` makes -0 0 and leaves every
	## other value as it is. Each
	## failing test is checked mode's throw (the trap routine, a conversion's
	## message with its value). A division of two `Integer`s is `i64`'s, its
	## quotient an `Integer` (`integer_division_instructions`). The
	## conversion's name under the arguments has no value, so it leaves the
	## stack with them.
	conversion_called : Context,
	{
		low : Low,
		name : Str,
		count : U64,
		at : Ast.Where,
		quotient : LowerTypes.Quotient,
	} -> Try(Low, Str)
	conversion_called = |context, { low, name, count, at, quotient }| {
		divides = name == "divTrunc" or name == "divFloor"
		wanted = if divides {
			2
		} else {
			1
		}
		if count != wanted {
			return Err("`${name}` of ${count.to_str()} arguments")
		}
		frame = low.frame
		routines = low.routines
		size = low.stack_entries.len()
		whole_pair = size >= 3
			and LowerTypes.item_at(low.stack_entries, size - 2).kind == Integer
			and LowerTypes.item_at(low.stack_entries, size - 1).kind == Integer
		if divides and whole_pair {
			divided = |each| each.kind == Converted or each.kind == Divided
			trap = match LowerTraps.traps_at(context, at).find_first(divided) {
				Ok(found) => found
				Err(_) => return Err("`${name}` with no trap found")
			}
			ready = LowerStack.spill(low)
			code = LowerOperators.integer_division_instructions(
				context,
				{
					low: ready,
					dividend_instructions: LowerStack.read_instructions(ready, size - 2),
					divisor_instructions: LowerStack.read_instructions(ready, size - 1),
					floored: name == "divFloor",
					trap,
					quotient,
					# The quotient's own depth, where the conversion's name, which
					# has no value, stood.
					kept: LowerStack.depth_local(ready, { depth: size - 3, kind: Integer }),
				},
			)
			# The conversion's name under the arguments leaves with them.
			rest = { ..ready, stack_entries: ready.stack_entries.take_first(size - 3) }
			return Ok(LowerStack.push(rest, { kind: Integer, instructions: code }))
		}
		# A whole dividend over a literal divisor of at least 1 (`is_safe_divisor`
		# kept it whole) is divided in `i64` by the divisor's way
		# (`constant_quotient_instructions`), the quotient an `Integer`, through
		# the scratch `i64`.
		literal = match LowerStack.literal_on_top(low) {
			Ok(divisor) if divides and size >= 3 and divisor >= 1 =>
				LowerTypes.item_at(low.stack_entries, size - 2).kind == Integer
			_ => False
		}
		if literal {
			divisor = LowerStack.literal_on_top(low) ?? 1
			under = {
				..low,
				stack_entries: low.stack_entries.drop_last(1),
				out: low.out.drop_last(1),
			}
			made = LowerOperators.constant_quotient_instructions({
				dividend_instructions: [LocalGet(low.texts)],
				size: divisor.to_u64_wrap(),
				floored: name == "divFloor",
			})
			match made {
				Ok(divided) => {
					taken_dividend = LowerStack.operands(under, 1)
					# The conversion's name under the dividend leaves with it.
					rest = {
						..taken_dividend.low,
						stack_entries: taken_dividend.low.stack_entries.drop_last(1),
					}
					code = [LocalSet(low.texts)].concat(divided)
					return Ok(LowerStack.push(rest, { kind: Integer, instructions: code }))
				}
				Err(NoWay) => {}
			}
		}
		taken = LowerStack.operands(low, count)
		# `instruction_lowered` leaves a whole dividend as it is over a literal
		# that can't trap it (`is_safe_divisor`): the quotient is whole, and no
		# larger than the dividend, so it neither divides by 0 nor leaves the
		# type's range.
		if divides and taken.kinds == [Integer, Number] {
			rounded = if name == "divFloor" {
				F64Floor
			} else {
				F64Trunc
			}
			code = [
				LocalSet(frame + 1),
				F64ConvertI64S,
				LocalGet(frame + 1),
				F64Div,
				rounded,
				F64Const(0.0),
				F64Add,
			]
			rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
			return Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
		}
		if !taken.kinds.all(|kind| kind == Number) {
			return Err("`${name}` of a value that is not a number")
		}
		value = frame
		divisor = frame + 1
		found = LowerTraps.traps_at(
			context,
			at,
		).find_first(|each| each.kind == Converted or each.kind == Divided)
		guard = |test, call| List.join([test, [If(Empty)], call, [End]])
		outside = |range| {
			(lowest, highest) = LowerTraps.whole_range(range)
			[
				LocalGet(value),
				LocalGet(value),
				F64Trunc,
				F64Ne,
				LocalGet(value),
				F64Const(lowest),
				F64Lt,
				I32Or,
				LocalGet(value),
				F64Const(highest),
				F64Gt,
				I32Or,
			]
		}
		code = match (name, found) {
			("toI32", Ok(trap)) | ("toI64", Ok(trap)) => {
				before = (
					LowerTypes.text_address(
						context,
						trap.before,
					) + StringLayout.text_offset
				).to_i32_wrap()
				after = (
					LowerTypes.text_address(
						context,
						trap.after,
					) + StringLayout.text_offset
				).to_i32_wrap()
				call = [
					I32Const(before),
					I32Const(trap.before.count_utf8_bytes().to_i32_wrap()),
					LocalGet(value),
					I32Const(1),
					I32Const(after),
					I32Const(trap.after.count_utf8_bytes().to_i32_wrap()),
					Call(LowerTypes.printing_routine(routines, Printing.trap_routine)),
				]
				List.join([
					[LocalSet(value)],
					guard(outside(trap.range), call),
					[LocalGet(value), F64Const(0.0), F64Add],
				])
			}
			("wrapI32", _) =>
				List.join([
					[LocalSet(value)],
					LowerOperators.integer_instructions(value),
					[F64ConvertI32S],
				])
			(_, Ok(trap)) if divides => {
				rounding = if name == "divFloor" {
					F64Floor
				} else {
					F64Trunc
				}
				List.join([
					[LocalSet(divisor), LocalSet(value)],
					guard(
						[LocalGet(divisor), F64Const(0.0), F64Eq],
						LowerTraps.trap_call_instructions(
							context,
							{ low: taken.low, message: trap.zero },
						),
					),
					[
						LocalGet(value),
						LocalGet(divisor),
						F64Div,
						rounding,
						F64Const(0.0),
						F64Add,
						LocalSet(value),
					],
					guard(
						outside(trap.range),
						LowerTraps.trap_call_instructions(
							context,
							{ low: taken.low, message: trap.overflow },
						),
					),
					[LocalGet(value)],
				])
			}
			(_, Err(_)) if divides => return Err("`${name}` with no trap found")
			_ => []
		}
		rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
		Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
	}

	## `Number(x)` of one string, Arguments.roc's `number`, or of one number,
	## which is that number. The builtin under its argument has no value, so it
	## leaves the stack with it.
	number_called : { low : Low, count : U64 } -> Try(Low, Str)
	number_called = |{ low, count }| {
		if count != 1 {
			return Err("`Number` of ${count.to_str()} arguments")
		}
		number_call = Call(LowerTypes.arguments_routine(low.routines, Arguments.number_routine))
		taken = LowerStack.operands(low, 1)
		code = match taken.kinds {
			[Text] => [number_call]
			[Number] => []
			[other] => return Err("`Number` of ${LowerTypes.kind_said(other)}")
			_ => crash "LowerCalls.number_called: one argument"
		}
		rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
		Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
	}

	## A call of a function declaration with `count` numbers, a wasm `call`.
	call_declaration : Context, { low : Low, count : U64 } -> Try(Low, Str)
	call_declaration = |context, { low, count }| {
		size = low.stack_entries.len()
		callee_entry = match low.stack_entries.get(size - 1 - count) {
			Ok(found) => found
			Err(_) => crash "Lower: a callee under the arguments"
		}
		callee = callee_entry.kind
		callee_code = match callee {
			Function(found) => found
			other => return Err("a call of ${LowerTypes.kind_said(other)}")
		}
		match LowerTypes.item_at(context.program.codes, callee_code).arguments {
			Each(parameters) if parameters == count => {}
			Each(parameters) => {
				wanted = "a function of ${parameters.to_str()} parameters"
				counts = "${count.to_str()} arguments of ${wanted}"
				return Err("a call with ${counts}")
			}
			Packed(_) =>
				return Err("a call of a function with default, rest or patterned parameters")
		}
		taken = LowerStack.operands(low, count)
		for kind in taken.kinds {
			match kind {
				Number | Integer | Text | Boolean | Array(_) | Object(_) => {}
				other => return Err("an argument that is ${LowerTypes.kind_said(other)}")
			}
		}
		signature = context.signatures.get(callee_code) ?? crash "Lower: a signature a code"
		if !context.gathering and taken.kinds != signature.parameters {
			why = "a call whose arguments' kinds are not its parameters'"
			return Err("${why} (a parameter given two kinds)")
		}
		rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(1) }
		called = Call(LowerTypes.code_function(context.imported, callee_code))
		Ok(LowerStack.push(rest, { kind: signature.result, instructions: [called] }))
	}

	## Whether a `CallMethod` of `count` arguments calls an instance's method
	## (`MethodOf`, under its arguments).
	is_method_call : Low, U64 -> Bool
	is_method_call = |low, count| {
		size = low.stack_entries.len()
		if size < count + 2 {
			return False
		}
		match LowerTypes.item_at(low.stack_entries, size - 1 - count).kind {
			MethodOf(_) => True
			_ => False
		}
	}

	## A call of an instance's method, whose class is known (wasm/roc/Classes.roc):
	## a wasm `call` of its code, the receiver first, as a `Method` takes it.
	method_called : Context, { low : Low, count : U64 } -> Try(Low, Str)
	method_called = |context, { low, count }| {
		size = low.stack_entries.len()
		method = match LowerTypes.item_at(low.stack_entries, size - 1 - count).kind {
			MethodOf(found) => found
			_ => crash "LowerCalls.method_called: a method under its arguments"
		}
		match LowerTypes.item_at(context.program.codes, method).arguments {
			Each(parameters) if parameters == count + 1 => {}
			_ => return Err("a method call whose arguments aren't its method's parameters")
		}
		taken = LowerStack.operands(low, count + 2)
		kinds = [LowerTypes.item_at(taken.kinds, 0)].concat(taken.kinds.drop_first(2))
		for kind in kinds {
			match kind {
				Number | Integer | Text | Boolean | Array(_) | Object(_) => {}
				other => return Err("an argument that is ${LowerTypes.kind_said(other)}")
			}
		}
		signature = context.signatures.get(method) ?? crash "Lower: a signature a code"
		if !context.gathering and kinds != signature.parameters {
			why = "a method call whose arguments' kinds are not its parameters'"
			return Err("${why} (a parameter given two kinds)")
		}
		called = Call(LowerTypes.code_function(context.imported, method))
		Ok(LowerStack.push(taken.low, { kind: signature.result, instructions: [called] }))
	}

	## Whether the method a call of `count` arguments calls is one of Math's.
	is_math_call : Low, U64 -> Bool
	is_math_call = |low, count| {
		size = low.stack_entries.len()
		if size < count + 1 {
			return False
		}
		match low.stack_entries.get(size - 1 - count) {
			Ok({ kind: MathMethod(_), .. }) => True
			_ => False
		}
	}

	## A call of one of Math's methods on `count` numbers, `Math` and the
	## method under them (wasm/roc/Math.roc).
	math_lowered : Low, { name : Str, count : U64 } -> Try(Low, Str)
	math_lowered = |low, { name, count }| {
		frame = low.frame
		taken = LowerStack.operands(low, count)
		for kind in taken.kinds {
			if kind != Number {
				return Err("`Math.${name}` of ${LowerTypes.kind_said(kind)}")
			}
		}
		code = Math.instructions(name, { count, scratch: frame })?
		rest = { ..taken.low, stack_entries: taken.low.stack_entries.drop_last(2) }
		Ok(LowerStack.push(rest, { kind: Number, instructions: code }))
	}

	## Whether the kind under a call's `count` arguments is `kind`, a builtin
	## method a lookup found (`ArrayJoin`, `TextSlice`).
	is_called_kind : Low, { count : U64, kind : LowerTypes.Kind } -> Bool
	is_called_kind = |low, { count, kind }| {
		size = low.stack_entries.len()
		if size < count + 2 {
			return False
		}
		LowerTypes.item_at(low.stack_entries, size - 1 - count).kind == kind
	}

	## `a.join(separator)` of an array of strings and a string, Arrays.roc's
	## `join`. With no separator (`","`), or of an array of anything but
	## strings, it isn't compiled yet.
	join_lowered : Context, { low : Low, count : U64 } -> Try(Low, Str)
	join_lowered = |context, { low, count }| {
		if count != 1 {
			only = "only `join` of one separator, a string, is"
			return Err("`join` of ${count.to_str()} arguments isn't compiled yet: ${only}")
		}
		size = low.stack_entries.len()
		items = match LowerTypes.item_at(low.stack_entries, size - 3).kind {
			Array(found) => found
			_ => crash "LowerCalls.join_lowered: an array under its `join`"
		}
		field = LowerHeap.emitted_field(context, Fields.apply_hints(items, context.hints))
		if field != Text {
			said = LowerTypes.kind_said(LowerTypes.kind_of_field(field))
			given = "an array whose items are each ${said}"
			return Err("`join` of ${given} isn't compiled yet: only an array of strings joins")
		}
		taken = LowerStack.operands(low, 3)
		separator = LowerTypes.item_at(taken.kinds, 2)
		if separator != Text {
			said = LowerTypes.kind_said(separator)
			only = "`join` of a string is"
			return Err("`join` of a separator that is ${said} isn't compiled yet: ${only}")
		}
		joined = Call(taken.low.routines + Strings.routines_count + Arrays.join_routine)
		Ok(LowerStack.push(taken.low, { kind: Text, instructions: [joined] }))
	}

	## `s.slice()`, `s.slice(start)` and `s.slice(start, end)` of a string and
	## numbers, Strings.roc's `slice`, each index a double (an `Integer` made
	## one, exactly, as `number_at` makes it), a missing start 0 and a missing
	## end +Infinity, which `slice` holds at the end as JavaScript's
	## `undefined` end is.
	slice_lowered : Low, { count : U64 } -> Try(Low, Str)
	slice_lowered = |low, { count }| {
		if count > 2 {
			only = "only `slice` of at most two numbers is"
			return Err("`slice` of ${count.to_str()} arguments isn't compiled yet: ${only}")
		}
		size = low.stack_entries.len()
		var $ready = low
		for depth in (size - count)..<size {
			$ready = LowerStack.number_at($ready, depth)
		}
		taken = LowerStack.operands($ready, count + 2)
		for kind in taken.kinds.drop_first(2) {
			if kind != Number {
				said = LowerTypes.kind_said(kind)
				only = "`slice` of numbers is"
				return Err("`slice` of an index that is ${said} isn't compiled yet: ${only}")
			}
		}
		# A missing start is 0, and a missing end +Infinity.
		missing = match count {
			0 => [F64Const(0.0), F64Const(1.0 / 0.0)]
			1 => [F64Const(1.0 / 0.0)]
			_ => []
		}
		sliced = Call(taken.low.routines + Strings.slice_routine)
		Ok(LowerStack.push(taken.low, { kind: Text, instructions: missing.append(sliced) }))
	}

	## Whether a string's method `name` is one of Strings.roc's reads.
	is_text_read : Str -> Bool
	is_text_read = |name| ["charCodeAt", "indexOf", "includes"].contains(name)

	## `s.charCodeAt(i)`, `s.indexOf(t, from)` and `s.includes(t, from)` of a
	## string, Strings.roc's reads: each index a double, as `slice`'s, a
	## missing one 0. `charCodeAt` answers a number (NaN past the end, as
	## kava's types have it), `indexOf` an `Integer` (kava's `i64`), and
	## `includes` whether `indexOf` found it.
	read_lowered : Context,
	{
		low : Low,
		name : Str,
		count : U64,
	} -> Try(Low, Str)
	read_lowered = |context, { low, name, count }| {
		texts = if name == "charCodeAt" {
			0
		} else {
			1
		}
		if count < texts or count > texts + 1 {
			given = "${count.to_str()} arguments"
			return Err("`${name}` of ${given} isn't compiled yet")
		}
		size = low.stack_entries.len()
		var $ready = low
		for depth in (size - count + texts)..<size {
			$ready = LowerStack.number_at($ready, depth)
		}
		taken = LowerStack.operands($ready, count + 2)
		for kind in taken.kinds.drop_first(2).take_first(texts) {
			if kind != Text {
				said = LowerTypes.kind_said(kind)
				return Err("`${name}` of ${said} isn't compiled yet: only `${name}` of a string is")
			}
		}
		for kind in taken.kinds.drop_first(2 + texts) {
			if kind != Number {
				said = LowerTypes.kind_said(kind)
				return Err("`${name}` of an index that is ${said} isn't compiled yet")
			}
		}
		missing = if count == texts {
			[F64Const(0.0)]
		} else {
			[]
		}
		(called, kind, after) = match name {
			"charCodeAt" => (Strings.char_code_at_routine, Number, [])
			"indexOf" => (Strings.index_of_routine, Integer, [])
			_ => (Strings.index_of_routine, Boolean, [I64Const(0), I64GeS])
		}
		code = missing.append(Call(context.reads + called)).concat(after)
		Ok(LowerStack.push(taken.low, { kind, instructions: code }))
	}

	## `console.log` of `count` numbers, strings and booleans: each but the
	## last written with a space after it, the last with a newline, by the
	## runtime.
	log_values : {
		low : Low,
		name : Str,
		count : U64,
	} -> Try(Low, Str)
	log_values = |{ low, name, count }| {
		if name != "log" {
			return Err("the method `${name}`")
		}
		if count == 0 {
			return Err("`console.log()` with no arguments")
		}
		ready = LowerStack.spill(low)
		size = ready.stack_entries.len()
		base = size - count
		under = ready.stack_entries.drop_first(base - 2).take_first(2).map(|entry| entry.kind)
		if under != [Console, Log] {
			return Err("the method `log` of a value but console")
		}
		var $out = ready.out
		rest = { ..ready, out: [] }
		for i in 0..<count {
			entry = LowerTypes.item_at(rest.stack_entries, base + i)
			last = i + 1 == count
			host = match entry.kind {
				Number => if last {
					LowerTypes.printing_routine(rest.routines, Printing.print_number_routine)
				} else {
					LowerTypes.printing_routine(rest.routines, Printing.write_number_routine)
				}
				Text => if last {
					rest.routines + Strings.print_routine
				} else {
					rest.routines + Strings.write_routine
				}
				Boolean => if last {
					LowerTypes.printing_routine(rest.routines, Printing.print_boolean_routine)
				} else {
					LowerTypes.printing_routine(rest.routines, Printing.write_boolean_routine)
				}
				other => return Err("`console.log` of ${LowerTypes.kind_said(other)}")
			}
			$out = $out.concat(LowerStack.read_instructions(rest, base + i)).append(Call(host))
		}
		logged = {
			..rest,
			stack_entries: rest.stack_entries.take_first(base - 2),
			out: $out,
		}
		Ok(LowerStack.push(logged, { kind: Undefined, instructions: [] }))
	}
}
