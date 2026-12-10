## This module holds what the builds write for the type rules
## (KavaTyping.roc): strip mode's plain JavaScript for kava's conversions,
## checked mode's trapping calls, and the helpers they call.
import js.Ast
import Edits
import KavaTypes
import KavaState
import KavaTypingOperands
import KavaTypingPatches
import KavaTypingProved

KavaTypingEdits :: [].{

	## Strip mode's edits: each conversion written as the plain JavaScript it
	## stands for.
	strip_edits : KavaState.State, KavaTypingProved.Proved -> List(Edits.Edit)
	strip_edits = |reader, found| {
		var $edits = []
		for trap in found.traps {
			name_index = KavaTypingOperands.index_at(reader, trap.at)
			named = KavaState.token_at(reader, name_index)
			match trap.kind {
				Converted(_) => {
					$edits = $edits.append({
						start: named.start,
						end: named.end,
						text: "",
					})
				}
				Kept => {
					$edits = $edits.append({
						start: named.start,
						end: named.end,
						text: "",
					})
				}
				Divided => {
					divided = { name_index, rounding: "trunc" }
					$edits = List.concat($edits, KavaTypingEdits.division_edits(reader, divided))
				}
				Floored => {
					floored = { name_index, rounding: "floor" }
					$edits = List.concat($edits, KavaTypingEdits.division_edits(reader, floored))
				}
				Wrapped => {
					# `wrapI32(x)` as `((x) | 0)`, JavaScript's own ToInt32.
					opened = KavaState.token_at(reader, name_index + 1)
					close_index = KavaState.past_closing(reader, name_index + 1) - 1
					closed = KavaState.token_at(reader, close_index)
					wrapped = [
						{
							start: named.start,
							end: opened.end,
							text: "((",
						},
						{
							start: closed.start,
							end: closed.end,
							text: ") | 0)",
						},
					]
					$edits = List.concat($edits, wrapped)
				}
				_ => {}
			}
		}
		$edits
	}

	## `divTrunc(a, b)` as `Math.trunc((a) / (b))`, and `divFloor(a, b)` as
	## `Math.floor((a) / (b))`, by `rounding`.
	division_edits : KavaState.State, { name_index : U64, rounding : Str } -> List(Edits.Edit)
	division_edits = |reader, { name_index, rounding }| {
		named = KavaState.token_at(reader, name_index)
		open_index = name_index + 1
		opened = KavaState.token_at(reader, open_index)
		close_index = KavaState.past_closing(reader, open_index) - 1
		closed = KavaState.token_at(reader, close_index)
		var $at = open_index + 1
		var $comma = open_index
		while $at < close_index and $comma == open_index {
			kind = KavaState.token_at(reader, $at).kind
			if kind == Punct(",") {
				$comma = $at
			} else if kind == Punct("(") or kind == Punct("[") or kind == Punct("{") {
				$at = KavaState.past_closing(reader, $at) - 1
			}
			$at = $at + 1
		}
		comma = KavaState.token_at(reader, $comma)
		[
			{
				start: named.start,
				end: opened.end,
				text: "Math.${rounding}((",
			},
			{
				start: comma.start,
				end: comma.end,
				text: ") / (",
			},
			{
				start: closed.start,
				end: closed.end,
				text: "))",
			},
		]
	}

	## Each `indexOfFrom(s, t, start)` as `(s).indexOf(t, start)`, in every
	## build: JavaScript's own search from a position, which reads a negative
	## start as 0 and one past the end as the end. Each call is given by its
	## callee's place in the tree (KavaRules.search_calls), so an object's
	## property of that name is never touched; a program may not declare the
	## name (KavaTypingShapes.reserved), nor use it but as a call
	## (KavaRules.searches_held).
	search_edits : KavaState.State, List(Ast.Where) -> List(Edits.Edit)
	search_edits = |reader, searches| {
		var $edits = []
		for at in searches {
			name_index = KavaTypingOperands.index_at(reader, at)
			$edits = List.concat($edits, KavaTypingEdits.search_call_edits(reader, name_index))
		}
		$edits
	}

	## One call's edits: its name and `(` as `(`, its first comma as
	## `).indexOf(`.
	search_call_edits : KavaState.State, U64 -> List(Edits.Edit)
	search_call_edits = |reader, name_index| {
		named = KavaState.token_at(reader, name_index)
		open_index = name_index + 1
		opened = KavaState.token_at(reader, open_index)
		close_index = KavaState.past_closing(reader, open_index) - 1
		var $at = open_index + 1
		var $comma = open_index
		while $at < close_index and $comma == open_index {
			kind = KavaState.token_at(reader, $at).kind
			if kind == Punct(",") {
				$comma = $at
			} else if kind == Punct("(") or kind == Punct("[") or kind == Punct("{") {
				$at = KavaState.past_closing(reader, $at) - 1
			}
			$at = $at + 1
		}
		comma = KavaState.token_at(reader, $comma)
		[
			{
				start: named.start,
				end: opened.end,
				text: "(",
			},
			{
				start: comma.start,
				end: comma.end,
				text: ").indexOf(",
			},
		]
	}

	## The checked and counted builds' edits: each trap written as a checked
	## call, each conversion as its checked function. At one byte the
	## closings come first, the innermost first, then the openings, the
	## outermost first; each swap after them.
	checked_edits : KavaState.State, KavaTypingProved.Proved -> List(Edits.Edit)
	checked_edits = |reader, found| {
		var $patches = []
		for trap in found.traps {
			$patches = List.concat($patches, KavaTypingPatches.patches_of(reader, trap))
		}
		patches = $patches
		# Each byte's openings and closings, in the order the traps gave them.
		var $at_offset = Dict.empty()
		for patch in patches {
			match patch {
				Open(at, _, _) => {
					$at_offset = $at_offset.insert(at, ($at_offset.get(at) ?? []).append(patch))
				}
				Close(at, _, _) => {
					$at_offset = $at_offset.insert(at, ($at_offset.get(at) ?? []).append(patch))
				}
				Swap(_) => {}
			}
		}
		at_offset = $at_offset
		var $edits = []
		for offset in at_offset.keys().sort_with(
			|one, other| if one < other {
				Before
			} else if one > other {
				After
			} else {
				Same
			},
		) {
			here = at_offset.get(offset) ?? []
			size_of = |patch| match patch {
				Open(_, size, _) => size
				Close(_, size, _) => size
				Swap(_) => 0
			}
			is_close_here = |patch| match patch {
				Close(_, _, _) => True
				_ => False
			}
			is_open_here = |patch| match patch {
				Open(_, _, _) => True
				_ => False
			}
			closes = here.keep_if(is_close_here).sort_with(
				|one, other| if size_of(one) < size_of(other) {
					Before
				} else if size_of(one) > size_of(other) {
					After
				} else {
					Same
				},
			)
			opens = here.keep_if(is_open_here).sort_with(
				|one, other| if size_of(one) > size_of(other) {
					Before
				} else if size_of(one) < size_of(other) {
					After
				} else {
					Same
				},
			)
			texts = closes.concat(opens).map(
				|patch| match patch {
					Open(_, _, text) => text
					Close(_, _, text) => text
					Swap(edit) => edit.text
				},
			)
			$edits = $edits.append(Edits.insertion(offset, Str.join_with(texts, "")))
		}
		for patch in patches {
			match patch {
				Swap(edit) => {
					$edits = $edits.append(edit)
				}
				_ => {}
			}
		}
		$edits
	}

	## `$kava_i64`'s test, a safe integer's (KavaTypes' `safe_integer_range`).
	i64_range_test : Str
	i64_range_test = {
		safe = KavaTypes.safe_integer_range
		"  if (v >= ${safe.low.to_str()} && v <= ${safe.high.to_str()}) return v + 0;"
	}

	## `$kava_i32`'s and `$kava_to_i32`'s test, an `i32`'s range (KavaTypes'
	## `int32_range`).
	i32_range_test : Str
	i32_range_test = {
		i32 = KavaTypes.int32_range
		"v >= ${i32.low.to_str()} && v <= ${i32.high.to_str()}"
	}

	## The functions a checked build's traps call, after the program. A trap
	## writes its message and ends the program, exit 1: nothing catches it
	## (general policy; a typed program has no `try`). Each helper that gives
	## an integer gives `v + 0`, which is `v` but 0 for -0: an i32 or an i64
	## holds no -0 (LANGUAGE.md, "No -0"), and these are the only operations
	## that make one from integers that aren't -0 (`*`, `%`, unary `-`, the
	## divisions and the conversions; the divisions end in `$kava_i32` or
	## `$kava_i64`).
	helpers : Str
	helpers = Str.join_with(
		[
			"function $kava_trap(said, place) {",
			"  process.stderr.write(\"kava: \" + said + \" (\" + place + \")\\n\");",
			"  process.exit(1);",
			"}",
			"function $kava_i32(v, what, place) {",
			"  if (${KavaTypingEdits.i32_range_test}) return v + 0;",
			"  $kava_trap(\"i32 overflow: \" + what, place);",
			"}",
			"function $kava_i64(v, what, place) {",
			KavaTypingEdits.i64_range_test,
			"  $kava_trap(\"i64 overflow: \" + what, place);",
			"}",
			"function $kava_rem_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 remainder by zero: \" + what, place);",
			"  return a % b + 0;",
			"}",
			"function $kava_rem_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 remainder by zero: \" + what, place);",
			"  return a % b + 0;",
			"}",
			"function $kava_div_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 division by zero: \" + what, place);",
			"  return $kava_i32(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_floor_div_i32(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i32 division by zero: \" + what, place);",
			"  return $kava_i32(Math.floor(a / b), what, place);",
			"}",
			"function $kava_floor_div_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 division by zero: \" + what, place);",
			"  return $kava_i64(Math.floor(a / b), what, place);",
			"}",
			"function $kava_pow(base, exponent, fits, named, what, place) {",
			"  if (exponent < 0) {",
			"    if (base === 1) return 1;",
			"    if (base === -1) return exponent % 2 === 0 ? 1 : -1;",
			"    $kava_trap(named + \" power with a negative exponent: \" + what, place);",
			"  }",
			"  let result = 1;",
			"  while (exponent > 0) {",
			"    if (exponent % 2 !== 0) result = fits(result * base, what, place);",
			"    exponent = Math.trunc(exponent / 2);",
			"    if (exponent > 0) base = fits(base * base, what, place);",
			"  }",
			"  return result + 0;",
			"}",
			"function $kava_pow_i32(a, b, what, place) {",
			"  return $kava_pow(a, b, $kava_i32, \"i32\", what, place);",
			"}",
			"function $kava_pow_i64(a, b, what, place) {",
			"  return $kava_pow(a, b, $kava_i64, \"i64\", what, place);",
			"}",
			"function $kava_wrap_i32(v) {",
			"  return v | 0;",
			"}",
			"function $kava_div_i64(a, b, what, place) {",
			"  if (b === 0) $kava_trap(\"i64 division by zero: \" + what, place);",
			"  return $kava_i64(Math.trunc(a / b), what, place);",
			"}",
			"function $kava_to_i32(v, place) {",
			"  if (Number.isInteger(v) && ${KavaTypingEdits.i32_range_test}) return v + 0;",
			"  $kava_trap(\"toI32 of \" + v + \" traps: no i32 holds it\", place);",
			"}",
			"function $kava_item(xs, i, what, place) {",
			"  const inside = Number.isInteger(i) && i >= 0 && i < xs.length;",
			"  if (inside) return xs[i];",
			"  $kava_trap(\"item read outside the array: \" + what, place);",
			"}",
			"function $kava_slot(xs, i, what, place) {",
			"  return { set item(v) {",
			"    if (Number.isInteger(i) && i >= 0 && i <= xs.length) { xs[i] = v; return; }",
			"    $kava_trap(\"item stored outside the array: \" + what, place);",
			"  } };",
			"}",
			"function $kava_held(v, what, place) {",
			"  if (v !== undefined) return v;",
			"  $kava_trap(what.slice(1, -1) + \" of a key the Map doesn't hold: \" + what, place);",
			"}",
			"function $kava_to_i64(v, place) {",
			"  if (Number.isSafeInteger(v)) return v + 0;",
			"  $kava_trap(\"toI64 of \" + v + \" traps: no i64 holds it\", place);",
			"}",
			"",
		],
		"\n",
	)
}
