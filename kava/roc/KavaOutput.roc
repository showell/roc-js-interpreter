## This module writes a KavaScript program as one of kava's modes writes
## it (Kava.roc's header): `Strip`, `Check` or `Count`, from the program
## read as js-x86 reads it (KavaProgram.read). Kava.roc, kava's own command,
## writes with `EnforcedOnly`, so an addition whose enforcement isn't built
## refuses the program; KavaDrafts.roc, the drafts harness, writes with
## `Drafts`, so the checked build of a draft runs under node and the code
## that writes it stays tested.
import js.Ast
import js.Lexer
import Edits
import KavaChecks
import KavaCost
import KavaOwnership
import KavaProgram
import KavaRules
import KavaState
import KavaTypingEdits

KavaOutput :: [].{
	Writing : [Strip, Check, Count, Test]

	## A program's text, the file it came from, the mode to write it in, and
	## whether additions not yet enforced refuse it.
	Request : {
		file : Str,
		text : Str,
		mode : KavaOutput.Writing,
		additions : [EnforcedOnly, Drafts],
	}

	## The program as `mode` writes it, or why it is refused.
	output_of : KavaOutput.Request -> Try(Str, Lexer.Fault)
	output_of = |request| {
		text = request.text
		src = text.to_utf8()
		# Counted mode is the cost runner's build, which measures a claim the
		# static check refuses: the measurement is the second opinion.
		claims = if request.mode == Count {
			Measured
		} else {
			Checked
		}
		# Strip mode writes no edge guard, so it finds no edge callee.
		edges = if request.mode == Strip {
			EdgesUnused
		} else {
			EdgesFound
		}
		read = KavaProgram.read_for(
			{
				file: request.file,
				text,
				claims,
				additions: request.additions,
			},
			edges,
		)?
		reader = read.reader
		takes = taken_edits(reader, read.found)?
		searches = KavaTypingEdits.search_edits(reader, read.searches)
		typed_strips = KavaTypingEdits.strip_edits(reader, read.typing)
		strip_all = List.join([reader.strip_edits, typed_strips, searches])
		# Strip, checked and counted modes erase every `expect`: each edit
		# inside one goes with it (its bytes within the expect's span; an
		# insertion at either edge belongs to the code beside it).
		is_inside = |edit| reader.expects.any(
			|expected| {
				span = expected.span
				is_within = edit.start >= span.start and edit.end <= span.end
				is_edge = edit.end == edit.start and [span.start, span.end].contains(edit.start)
				is_within and !is_edge
			},
		)
		erased = |edits| edits.drop_if(is_inside).concat(KavaState.expect_statements(reader))
		stripped_text = applied_or_fault(src, erased(strip_all.concat(takes)))?
		# Strip mode writes kava's `take` after the program, where it is
		# hoisted, only when the program calls it.
		stripped = if takes.is_empty() {
			stripped_text
		} else if stripped_text.ends_with("\n") {
			"${stripped_text}${KavaChecks.take_method}"
		} else {
			"${stripped_text}\n${KavaChecks.take_method}"
		}
		owned = owned_of(reader, read.found)
		# Each trap's edits go first, so at one byte its call opens before any
		# other edit there.
		live = KavaRules.live_reads(reader, owned.moved)
		written = reader.checked_edits.concat(live)
		ordinary = written.concat(takes)
		edge_guards = edge_calls(reader, read.edge_callees)
		trapped = KavaTypingEdits.checked_edits(reader, read.typing).concat(searches)
		# A typed arrow's expression body is wrapped around everything in it,
		# so its wrap opens first at its byte and ends last at its own. Two
		# wraps never open at one byte (an inner body starts after its `=>`),
		# and at one end the inner, recorded first, ends first.
		wraps = reader.body_wraps
		wraps_opened = wraps.map(|wrap| wrap.opened)
		wraps_ended = wraps.map(|wrap| wrap.ended)
		checked_kept = [wraps_opened, trapped, ordinary, edge_guards.edits, wraps_ended].join()
		checked_edits = erased(checked_kept)
		helpers = "${KavaChecks.helpers}${KavaTypingEdits.helpers}${edge_guards.wrappers}"
		match request.mode {
			Strip => Ok(stripped)
			Check => {
				# A program whose only additions are expects is its own text
				# with those erased: no helpers.
				if checked_kept.is_empty() {
					applied_or_fault(src, checked_edits)
				} else {
					checked = applied_or_fault(src, checked_edits)?
					ended = if checked.ends_with("\n") {
						checked
					} else {
						"${checked}\n"
					}
					Ok("${ended}${helpers}")
				}
			}
			Count => {
				# An owned append is O(1) amortized (it appends in place), so the
				# counter charges it nothing past its loop's trip.
				counted_reader = {
					..reader,
					sites: reader.sites.drop_if(|site| owned.appended.contains(site.index)),
				}
				# The counter's edits come first: a loop body's tick opens its block
				# before a trap's patch opens at the same byte (an item store at the
				# start of a body, `for (...) xs[i] = v`, R1).
				edits = erased(List.concat(KavaCost.edits(counted_reader), checked_kept))
				counted = applied_or_fault(src, edits)?
				ended = if counted.ends_with("\n") {
					counted
				} else {
					"${counted}\n"
				}
				Ok("${ended}${helpers}${KavaCost.helpers(counted_reader)}")
			}
			Test => {
				# The checked build with each expect kept, written as a check
				# that runs where it stands (`expect_edits`); the failures are
				# reported once the top level has run.
				tested = applied_or_fault(src, checked_kept.concat(expect_edits(reader)))?
				ended = if tested.ends_with("\n") {
					tested
				} else {
					"${tested}\n"
				}
				Ok("${ended}${KavaChecks.expects_reported}${helpers}${KavaChecks.expect_helpers}")
			}
		}
	}
}

## Test mode's edits: each `expect e;` written in place as
## `$kava_expect("<file>, line <n>", "<e>", () => (e));`, a check run where
## it stands (KavaChecks.expect_helpers). The check is a closure, so the
## checked edits inside `e` (a trap's call) stay in it, and what it throws
## is caught as its failure.
## Its `))` is given last, so it closes after any edit at `e`'s end.
expect_edits : KavaState.State -> List(Edits.Edit)
expect_edits = |reader| {
	var $edits = []
	for expected in reader.expects {
		word = KavaState.token_at(reader, expected.keyword)
		# The expression's last token, before the expect's `;`.
		last = expected.past - 2
		text = KavaState.one_line(reader, { first: expected.keyword + 1, past: last + 1 })
		place = KavaChecks.string_literal("${reader.file}, line ${word.line.to_str()}")
		said = KavaChecks.string_literal(text)
		$edits = $edits.concat([
			{
				start: word.start,
				end: word.end,
				text: "$kava_expect(${place}, ${said}, () => (",
			},
			Edits.insertion(KavaState.token_at(reader, last).end, "))"),
		])
	}
	$edits
}

## Checked mode's guards at the edges (LANGUAGE.md, "Checked mode's
## guards"): each call by name of a declared function with a typed
## parameter, from the body of an untyped function, goes through its
## wrapper (`KavaChecks.edge_wrapper`), which guards the arguments; a call
## from typed code is proved by the type rules and has none. The calls are
## found in one walk of the tokens, the bodies round each kept as a stack.
## A call is guarded only where its name's binding is the declaration's
## (`callees`, KavaProgram.edge_callees_of), never by its spelling alone,
## and through that declaration's own wrapper: the first guarded function
## of a name has `$kava_edge_<name>`, a later one of the same name
## `$kava_edge_<name>$<its index in edge_guards>`.
edge_calls : KavaState.State, Dict(Ast.Where, U64) -> { edits : List(Edits.Edit), wrappers : Str }
edge_calls = |reader, callees| {
	if reader.edge_guards.is_empty() {
		return { edits: [], wrappers: "" }
	}
	var $wrapper_names = []
	var $named = Set.empty()
	for function in reader.edge_guards {
		wrapper_name = if $named.contains(function.name) {
			suffix = Str.concat("$", $wrapper_names.len().to_str())
			Str.concat(function.name, suffix)
		} else {
			function.name
		}
		$named = $named.insert(function.name)
		$wrapper_names = $wrapper_names.append(wrapper_name)
	}
	wrapper_names = $wrapper_names
	bodies = reader.bodies_typed.sort_with(
		|one, other| if one.first < other.first {
			Before
		} else if one.first > other.first {
			After
		} else {
			Same
		},
	)
	var $open = []
	var $next = 0
	var $edits = []
	var $called = Set.empty()
	var $at = 0
	count = reader.tokens.len()
	# The program itself, typed, holding every body.
	whole = {
		first: 0,
		past: count + 1,
		typed: True,
	}
	while $at < count {
		while ($open.last() ?? whole).past <= $at {
			$open = $open.drop_last(1)
		}
		var $entering = True
		while $entering {
			match bodies.get($next) {
				Ok(body) if body.first <= $at => {
					$open = $open.append(body)
					$next = $next + 1
				}
				_ => {
					$entering = False
				}
			}
		}
		token = KavaState.token_at(reader, $at)
		match token.kind {
			Name(word) if callees.contains({ line: token.line, column: token.column }) => {
				is_called = KavaState.token_at(reader, $at + 1).kind == Punct("(")
				before = if $at == 0 {
					Punct(";")
				} else {
					KavaState.token_at(reader, $at - 1).kind
				}
				is_member = before == Punct(".") or before == Punct("?.")
				is_plain = !is_member and before != Name("function")
				is_untyped = match $open.last() {
					Ok(body) => !body.typed
					Err(_) => False
				}
				index = callees.get({
					line: token.line,
					column: token.column,
				}) ?? crash "KavaOutput.edge_calls: a callee's place holds its guard"
				wrapper_name = match wrapper_names.get(index) {
					Ok(named) => named
					Err(_) => crash "KavaOutput.edge_calls: each guard has a wrapper's name"
				}
				if is_called and is_plain and is_untyped {
					$edits = $edits.append({
						start: token.start,
						end: token.end,
						text: "$kava_edge_${wrapper_name}(${word})",
					})
					$called = $called.insert(index)
				}
			}
			_ => {}
		}
		$at = $at + 1
	}
	var $wrappers = ""
	var $index = 0
	for function in reader.edge_guards {
		if $called.contains($index) {
			wrapper_name = match wrapper_names.get($index) {
				Ok(named) => named
				Err(_) => crash "KavaOutput.edge_calls: each guard has a wrapper's name"
			}
			$wrappers = Str.concat(
				$wrappers,
				KavaChecks.edge_wrapper(
					reader.file,
					{ name: wrapper_name, guards: function.guards },
				),
			)
		}
		$index = $index + 1
	}
	{ edits: $edits, wrappers: $wrappers }
}

## A checked build guards a typed parameter only at a call from untyped
## code: here the two calls in `untyped`, and none from `typed`, from the
## typed program's top level, or at `half`'s entry.
expect {
	text = Str.join_with(
		[
			"function half(n: i32): i32 { return divTrunc(n, 2); }",
			"function typed(n: i32): i32 { return half(n) + half(1); }",
			"function untyped() { return [half(2), half(4)]; }",
			"console.log(typed(6), half(8), untyped());",
			"",
		],
		"\n",
	)
	written = KavaOutput.output_of({
		file: "edges.kava",
		text,
		mode: Check,
		additions: EnforcedOnly,
	})
	match written {
		Ok(checked) => {
			calls = Str.split_on(checked, "$kava_edge_half(half)(").len() - 1
			wrappers = Str.split_on(checked, "function $kava_edge_half(f)").len() - 1
			messages = Str.split_on(checked, "type n: i32").len() - 1
			calls == 2 and wrappers == 1 and messages == 1
		}
		Err(_) => False
	}
}

## A guard goes by binding: an untyped body's own `half`, a local or a
## parameter, takes no guard; the declared `half` after an inner block's
## own `half` keeps its guard. (A guard never fires on a program the type
## rules accept, so its presence is held here, on the text.)
expect {
	checked_text = |text| match KavaOutput.output_of({
		file: "edges.kava",
		text,
		mode: Check,
		additions: EnforcedOnly,
	}) {
		Ok(checked) => checked
		Err(_) => ""
	}
	count_of = |checked, part| Str.split_on(checked, part).len() - 1
	typed_half = "function half(n: i32): i32 { return divTrunc(n, 2); }"
	with_half = |body, call| checked_text(Str.join_with([typed_half, body, call, ""], "\n"))
	local = with_half(
		"function u() { const half = (s) => s + \"!\"; return half(\"x\"); }",
		"console.log(half(8), u());",
	)
	parameter = with_half(
		"function u(half) { return half(\"x\"); }",
		"console.log(half(8), u((s) => s));",
	)
	inner = with_half(
		"function u() { { const half = (s) => s; half(\"x\"); } return half(8); }",
		"console.log(u());",
	)
	is_read = local != "" and parameter != ""
	none = count_of(local, "$kava_edge_") == 0 and count_of(parameter, "$kava_edge_") == 0
	kept = count_of(inner, "$kava_edge_half(half)(8)") == 1
	unkept = count_of(inner, "$kava_edge_half(half)(\"x\")") == 0
	is_read and none and kept and unkept
}

## A call in code a checked build keeps but strip mode deletes, a `size`
## generator's body or a ghost statement, is guarded by binding too: the
## declared `half` keeps its guard (they once lost it, bound on a tree that
## blanks that code), a local `half` takes none.
expect {
	checked_text = |text| match KavaOutput.output_of({
		file: "edges.kava",
		text,
		mode: Check,
		additions: EnforcedOnly,
	}) {
		Ok(checked) => checked
		Err(_) => ""
	}
	count_of = |checked, part| Str.split_on(checked, part).len() - 1
	typed_half = "function half(n: i32): i32 { return divTrunc(n, 2); }"
	scan = Str.join_with(
		[
			"function scan(k: i64): i64 cost linear(k) {",
			"  let c: i64 = 0;",
			"  for (let j: i64 = 0; j < k; j++) c++;",
			"  return c;",
			"}",
		],
		"\n",
	)
	with_half = |lines| checked_text(Str.join_with(List.concat([typed_half], lines), "\n"))
	sized = with_half([scan, "size   scan(n) { return [half(n)]; }", "console.log(scan(3));", ""])
	sized_local = with_half([
		scan,
		"size scan(n) { const half = (m) => m;",
		"return [half(n)]; }",
		"console.log(scan(3));",
		"",
	])
	ghost = with_half(["function u() { ghost { half(8); } return 1; }", "console.log(u());", ""])
	ghost_local = with_half([
		"function u() { const half = (s) => s;",
		"ghost { half(\"x\"); } return 1; }",
		"console.log(u());",
		"",
	])
	kept_sized = count_of(sized, "$kava_edge_half(half)(n)") == 1
	kept = kept_sized and count_of(ghost, "$kava_edge_half(half)(8)") == 1
	is_read = sized_local != "" and ghost_local != ""
	none = count_of(sized_local, "$kava_edge_") == 0 and count_of(ghost_local, "$kava_edge_") == 0
	kept and is_read and none
}

## Each guarded declaration has its own wrapper: a later top-level `half`
## after an inner one keeps its own guard (it was once dropped, the first
## guard of a name the only one), and of two `half`s in one scope, the
## later, which JavaScript binds, guards the call.
expect {
	checked_text = |text| match KavaOutput.output_of({
		file: "edges.kava",
		text,
		mode: Check,
		additions: EnforcedOnly,
	}) {
		Ok(checked) => checked
		Err(_) => ""
	}
	count_of = |checked, part| Str.split_on(checked, part).len() - 1
	later = checked_text(
		Str.join_with(
			[
				"function untyped() { function half(n: i32): i32 { return n; } return half(1); }",
				"function half(n: i32): i32 { return divTrunc(n, 2); }",
				"function other() { return half(8); }",
				"console.log(other(), untyped());",
				"",
			],
			"\n",
		),
	)
	twice = checked_text(
		Str.join_with(
			[
				"function half(n: i32): i32 { return n; }",
				"function half(n: i32): i32 { return divTrunc(n, 2); }",
				"function other() { return half(8); }",
				"console.log(other());",
				"",
			],
			"\n",
		),
	)
	inner_called = count_of(later, "$kava_edge_half(half)(1)") == 1
	inner_written = count_of(later, "function $kava_edge_half(f)") == 1
	later_called = count_of(later, "$kava_edge_half$1(half)(8)") == 1
	later_written = count_of(later, "function $kava_edge_half$1(f)") == 1
	twice_called = count_of(twice, "$kava_edge_half$1(half)(8)") == 1
	twice_written = count_of(twice, "function $kava_edge_") == 1
	each_later = later_called and later_written and twice_called and twice_written
	inner_called and inner_written and each_later
}

## Strip mode erases each `expect`, its line kept: this program, whose
## expects call for no helper of their own (no `take`, no conversion),
## comes out byte for byte as the same program with those lines empty, and
## its checked build writes none of the expects' checks.
expect {
	with_expects = Str.join_with(
		[
			"function half(n: i32): i32 { return divTrunc(n, 2); }",
			"expect half(8) + 1 === 5;",
			"console.log(half(6));",
			"  expect half(2) === 1; // a remark",
			"",
		],
		"\n",
	)
	without = Str.join_with(
		[
			"function half(n: i32): i32 { return divTrunc(n, 2); }",
			"",
			"console.log(half(6));",
			"  // a remark",
			"",
		],
		"\n",
	)
	written = |text, mode| KavaOutput.output_of({
		file: "e.kava",
		text,
		mode,
		additions: EnforcedOnly,
	})
	stripped = written(with_expects, Strip)
	checked = written(with_expects, Check)
	same_strip = stripped.is_ok() and stripped == written(without, Strip)
	same_check = checked.is_ok() and checked == written(without, Check)
	# A program whose only additions are expects: its checked build is its
	# text with their lines empty, no helpers after it.
	untyped = written("let n = 2;\nexpect n === 2;\nconsole.log(n);\n", Check)
	same_untyped = untyped == Ok("let n = 2;\n\nconsole.log(n);\n")
	same_strip and same_check and same_untyped
}

## Each call of `indexOfFrom` is two edits, its name and `(`, and its first
## comma; a property of that name none.
expect {
	declared = "const o = { indexOfFrom: 1 };\n"
	text = "${declared}console.log(indexOfFrom(\"ab\", \"b\", 1), o.indexOfFrom);"
	given = KavaProgram.read({
		file: "s.kava",
		text,
		claims: Checked,
		additions: EnforcedOnly,
	})
	program = given ?? crash "KavaOutput: the expect's program reads"
	KavaTypingEdits.search_edits(program.reader, program.searches).len() == 2
}

## What the ownership rules found (KavaProgram.read's `found`), as the
## reader's tokens: each hand-over's, and each owned append's name's.
owned_of : KavaState.State, KavaOwnership.Found -> { moved : List(U64), appended : List(U64) }
owned_of = |reader, found| {
	index_of = |place| {
		is_here = |token| token.line == place.line and token.column == place.column
		placed = "Kava.owned_of: the rules place names at tokens"
		reader.tokens.find_first_index(is_here) ?? crash placed
	}
	{ moved: found.moves.map(index_of), appended: found.appends.map(|made| index_of(made.name)) }
}

## Each `take` the ownership rules placed, by its `.` or `?.`, written as
## kava's method: `m.take(k)` as `m[$kava_take()](k)`, `m?.take(k)` as
## `m?.[$kava_take()](k)` (KavaChecks.take_method).
taken_edits : KavaState.State, KavaOwnership.Found -> Try(List(Edits.Edit), Lexer.Fault)
taken_edits = |reader, found| {
	var $edits = []
	for place in found.takes {
		is_here = |token| token.line == place.line and token.column == place.column
		placed = "KavaOutput.taken_edits: the rules place a `take` at its dot"
		index = reader.tokens.find_first_index(is_here) ?? crash placed
		dot = KavaState.token_at(reader, index)
		opened = KavaState.token_at(reader, index + 2)
		if opened.kind != Punct("(") {
			return Err({
				why: "a `take` with no `(` after it, a fault of kava's own",
				line: dot.line,
				column: dot.column,
			})
		}
		start = if dot.kind == Punct("?.") {
			KavaState.token_at(reader, index + 1).start
		} else {
			dot.start
		}
		$edits = $edits.append({
			start: start,
			end: opened.end,
			text: "[$kava_take()](",
		})
	}
	Ok($edits)
}

applied_or_fault : List(U8), List(Edits.Edit) -> Try(Str, Lexer.Fault)
applied_or_fault = |src, edits| match Edits.text_with(src, edits) {
	Ok(text) => Ok(text)
	# kava makes each edit at its own token, so no two overlap.
	Err(Overlapping(at)) => {
		who = "KavaOutput.applied_or_fault"
		crash "${who}: two of KavaScript's edits overlap at byte ${at.to_str()}"
	}
}
