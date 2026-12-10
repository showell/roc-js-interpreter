## This module writes the JavaScript a checked build adds to a function: the
## checks at its entry (each typed parameter's type, each `requires`, each
## `old(x)` saved, each `lent` parameter made a view no write gets through)
## and those at each way out (the result's type, each `ensures`, and its
## class's invariants), and the functions every checked build carries
## (`helpers`), which those checks call.
##
## **EVERY CHECK IS WRITTEN ON ONE LINE,** beside the code it guards, so a
## checked build keeps the program's lines, and each failure's message names
## the clause, the file and the line it was written on.
import KavaTypes

KavaChecks :: [].{

	## A clause as written (its text on one line) and as the check runs it
	## (`code`: an `ensures`' `old(x)` read from the local saved at entry).
	Clause : {
		text : Str,
		code : Str,
		line : U64,
	}

	## A parameter: its name, or a pattern, which no check names; its type;
	## whether it is handed over (`own`), lent (`lent`) or lent for change
	## (`inout`); and whether it is a rest, `...xs`, the array of every
	## argument from its place on.
	Parameter : {
		name : [Named(Str), Patterned],
		shape : [Typed(KavaTypes.Shape, Str), Untyped],
		hold : [Shared, Owned, Lent, InOut],
		rest : Bool,
		line : U64,
		# The token of its name (of its pattern's first, for a pattern).
		index : U64,
	}

	## A checked build's hand-over of `name` at `line`, written in place of
	## the name: its value, with a poison left in the variable, which throws
	## at any use (`helpers`' `$kava_poison`) naming the hand-over.
	handed_over : {
		file : Str,
		name : Str,
		line : U64,
	} -> Str
	handed_over = |handing| {
		place = "${handing.file}, line ${handing.line.to_str()}"
		spent = "${handing.name} is spent: it was handed over"
		said = KavaChecks.string_literal("kava: ${spent} (${place})")
		"((v) => (${handing.name} = $kava_poison(${said}), v))($kava_live(${handing.name}))"
	}

	## The local an `old(x)` reads, and the code that saves it at entry.
	Old : { local : Str, code : Str }

	Contract : {
		parameters : List(KavaChecks.Parameter),
		result : [
			Typed(KavaTypes.Shape, Str, U64),
			Void,
			Untyped,
		],
		required : List(KavaChecks.Clause),
		ensured : List(KavaChecks.Clause),
		invariants : List(KavaChecks.Clause),
		olds : List(KavaChecks.Old),
	}

	## What failed, in which file, at which line.
	Failure : {
		file : Str,
		what : Str,
		line : U64,
	}

	## A text as a JavaScript string literal, in double quotes.
	string_literal : Str -> Str
	string_literal = |text| {
		var $out = ['"']
		for byte in text.to_utf8() {
			$out = match byte {
				'"' => List.concat($out, ['\\', '"'])
				'\\' => List.concat($out, ['\\', '\\'])
				'\n' => List.concat($out, ['\\', 'n'])
				_ => $out.append(byte)
			}
		}
		why = "KavaChecks.string_literal: escapes keep whole characters"
		Str.from_utf8($out.append('"')) ?? crash why
	}

	## The statement that fails with the failure's message unless `test`
	## holds: what failed, then the file and the line.
	guard : Str, KavaChecks.Failure -> Str
	guard = |test, failure| {
		place = "${failure.file}, line ${failure.line.to_str()}"
		said = KavaChecks.string_literal("kava: ${failure.what} failed (${place})")
		"if (!(${test})) $kava_fail(${said});"
	}

	## The checks at a function's entry, on one line, or "" for none.
	entry_checks : Str, KavaChecks.Contract -> Str
	entry_checks = |file, contract| {
		var $parts = []
		for parameter in contract.parameters {
			match (parameter.name, parameter.shape) {
				(Named(name), Typed(shape, text)) => {
					$parts = $parts.append(
						KavaChecks.guard(
							KavaTypes.check_of(shape, name),
							{
								file: file,
								what: "type ${name}: ${text}",
								line: parameter.line,
							},
						),
					)
				}
				_ => {}
			}
		}
		for clause in contract.required {
			$parts = $parts.append(
				KavaChecks.guard(
					clause.code,
					{
						file: file,
						what: "requires ${clause.text}",
						line: clause.line,
					},
				),
			)
		}
		for old in contract.olds {
			$parts = $parts.append("const ${old.local} = (${old.code});")
		}
		for parameter in contract.parameters {
			match (parameter.name, parameter.hold) {
				(Named(name), Lent) => {
					written = "lent ${name} failed: it was written"
					place = "${file}, line ${parameter.line.to_str()}"
					said = KavaChecks.string_literal("kava: ${written} (${place})")
					$parts = $parts.append("${name} = $kava_lend(${name}, ${said});")
				}
				_ => {}
			}
		}
		Str.join_with($parts, " ")
	}

	## A guard of a typed parameter, by its place in the parameter list:
	## its test of the call's argument there, and what its failure says.
	EdgeGuard : {
		position : U64,
		test : Str,
		what : Str,
		line : U64,
	}

	## The guards a call from untyped code writes for a declared function's
	## typed parameters (LANGUAGE.md, "Checked mode's guards"): none on a
	## call from typed code, which the type rules prove whole. Each tests
	## its argument in `$kava_a`, the call's arguments; a rest parameter's
	## test is of the arguments from its place on, the array it holds.
	edge_guards : KavaChecks.Contract -> List(KavaChecks.EdgeGuard)
	edge_guards = |contract| {
		var $guards = []
		var $position = 0
		for parameter in contract.parameters {
			match (parameter.name, parameter.shape) {
				(Named(name), Typed(shape, text)) => {
					subject =
						if parameter.rest {
							"$kava_a.slice(${$position.to_str()})"
						} else {
							"$kava_a[${$position.to_str()}]"
						}
					$guards = $guards.append({
						position: $position,
						test: KavaTypes.check_of(shape, subject),
						what: "type ${name}: ${text}",
						line: parameter.line,
					})
				}
				_ => {}
			}
			$position = $position + 1
		}
		$guards
	}

	## The function a call of `name` from untyped code goes through in a
	## checked build, `$kava_edge_<name>(<name>)(...)`: each typed
	## parameter's argument guarded, then the call made.
	edge_wrapper : Str, { name : Str, guards : List(KavaChecks.EdgeGuard) } -> Str
	edge_wrapper = |file, { name, guards }| {
		tests = guards.map(
			|edge| KavaChecks.guard(edge.test, { file, what: edge.what, line: edge.line }),
		)
		checks = Str.join_with(tests, " ")
		opened = "function $kava_edge_${name}(f) {"
		called = "  return (...$kava_a) => { ${checks} return f(...$kava_a); };"
		"${opened}\n${called}\n}\n"
	}

	## Each typed parameter is guarded by its place in the list, the
	## untyped one beside it skipped.
	expect {
		parameter = {
			name: Named("n"),
			shape: Typed(Whole32, "i32"),
			hold: Shared,
			rest: False,
			line: 3,
			index: 0,
		}
		contract = {
			parameters: [{ ..parameter, shape: Untyped }, parameter],
			result: Void,
			required: [],
			ensured: [],
			invariants: [],
			olds: [],
		}
		guards = KavaChecks.edge_guards(contract)
		guards.map(|edge| (edge.position, edge.test)) == [(1, "$kava_is_i32($kava_a[1])")]
	}

	## The checks at each of a function's ways out, `result` its value, on
	## one line, or "" for none.
	exit_checks : Str, KavaChecks.Contract -> Str
	exit_checks = |file, contract| {
		var $parts = match contract.result {
			Typed(shape, text, line) => [
				KavaChecks.guard(
					KavaTypes.check_of(shape, "result"),
					{
						file: file,
						what: "type result: ${text}",
						line: line,
					},
				),
			]
			Void => []
			Untyped => []
		}
		for clause in contract.ensured {
			$parts = $parts.append(
				KavaChecks.guard(
					clause.code,
					{
						file: file,
						what: "ensures ${clause.text}",
						line: clause.line,
					},
				),
			)
		}
		for clause in contract.invariants {
			$parts = $parts.append(
				KavaChecks.guard(
					clause.code,
					{
						file: file,
						what: "invariant ${clause.text}",
						line: clause.line,
					},
				),
			)
		}
		Str.join_with($parts, " ")
	}

	## `$kava_is_i32`'s test, an `i32`'s range (KavaTypes' `int32_range`).
	i32_range_test : Str
	i32_range_test = {
		i32 = KavaTypes.int32_range
		"  return Number.isInteger(v) && v >= ${i32.low.to_str()} && v <= ${i32.high.to_str()}"
	}

	## The functions a checked build calls, declared after the program, where
	## they are hoisted, so no line of the program moves. A poisoned variable
	## holds a proxy whose every use throws; a lent value is a view whose
	## every write throws, reads lent in turn, and a Map's or a Set's reads
	## passed through, a counted build's call by its site's key (KavaCost) as
	## the call by its method's name. An i32 or an i64 is never -0
	## (LANGUAGE.md, "No -0"), so `$kava_is_i32` and `$kava_is_i64` refuse
	## it: an untyped caller's -0 fails a typed parameter's guard.
	helpers : Str
	helpers = Str.join_with(
		[
			"function $kava_fail(message) {",
			"  throw new Error(message);",
			"}",
			"function $kava_is_i32(v) {",
			KavaChecks.i32_range_test,
			"    && !Object.is(v, -0);",
			"}",
			"function $kava_is_i64(v) {",
			"  return Number.isSafeInteger(v) && !Object.is(v, -0);",
			"}",
			"function $kava_is_record(v, keys) {",
			"  return typeof v === \"object\" && v !== null && !Array.isArray(v)",
			"    && Object.keys(v).length === keys.length",
			"    && keys.every((k) => Object.prototype.hasOwnProperty.call(v, k));",
			"}",
			"function $kava_poison(message) {",
			"  const fail = () => $kava_fail(message);",
			"  return new Proxy({}, {",
			"    get: fail, set: fail, has: fail, deleteProperty: fail, ownKeys: fail,",
			"    getOwnPropertyDescriptor: fail, defineProperty: fail, getPrototypeOf: fail,",
			"  });",
			"}",
			"function $kava_live(v) {",
			"  if (v !== null && v !== undefined) { v[\"$kava live\"]; }",
			"  return v;",
			"}",
			"function $kava_lend(v, message) {",
			"  if (v === null || (typeof v !== \"object\" && typeof v !== \"function\")) {",
			"    return v;",
			"  }",
			"  const fail = () => $kava_fail(message);",
			"  const collection = v instanceof Map || v instanceof Set;",
			"  const writes = [\"set\", \"add\", \"delete\", \"clear\", $kava_take()];",
			"  // A counted build calls a method by its site's key, a Symbol.",
			"  const names = globalThis.$kava_key_names;",
			"  const name_of = (key) => (names && names.has(key) ? names.get(key) : key);",
			"  return new Proxy(v, {",
			"    get(target, key) {",
			"      const x = Reflect.get(target, key, target);",
			"      if (collection && typeof x === \"function\") {",
			"        if (writes.includes(name_of(key))) { return fail; }",
			"        return (...args) => $kava_lend(x.apply(target, args), message);",
			"      }",
			"      return typeof x === \"function\" ? x : $kava_lend(x, message);",
			"    },",
			"    set: fail, defineProperty: fail, deleteProperty: fail, setPrototypeOf: fail,",
			"  });",
			"}",
			KavaChecks.take_method,
		],
		"\n",
	)

	## kava's `take`, which strip and checked modes write `m.take(k)` as,
	## `m[$kava_take()](k)`: a method under a Symbol of kava's own, put on
	## Map's and Array's prototypes at the first call. A Map's gets its key's
	## value and deletes the key; an Array's is `splice(i, 1)[0]`, the item
	## taken out and the rest moved down. On any other value it throws.
	take_method : Str
	take_method = Str.join_with(
		[
			"function $kava_take() {",
			"  if ($kava_take.key === undefined) {",
			"    const key = Symbol(\"kava take\");",
			"    const put = (proto, value) => Object.defineProperty(proto, key, { value });",
			"    put(Map.prototype, function (k) {",
			"      const v = this.get(k);",
			"      this.delete(k);",
			"      return v;",
			"    });",
			"    put(Array.prototype, function (i) { return this.splice(i, 1)[0]; });",
			"    put(Object.prototype, function () {",
			"      throw new Error(\"kava: `take` moves an item out of a Map or an Array\");",
			"    });",
			"    $kava_take.key = key;",
			"  }",
			"  return $kava_take.key;",
			"}",
			"",
		],
		"\n",
	)

	## Test mode's call after the program's top level: every expect that
	## failed reported, in the order they ran.
	expects_reported : Str
	expects_reported = "$kava_expects_reported();\n"

	## Test mode's functions: `$kava_expect` runs an expect's check where the
	## expect is written and keeps `expect failed (<file>, line <n>): <e>`
	## when it isn't `true` (and what it threw), and `$kava_expects_reported`
	## prints each kept failure, then exits 1 if there was one. A trap in a
	## check ends the run, as anywhere. The failures are kept on the
	## function, which is hoisted: a `const` after the program isn't set when
	## the first expect runs.
	expect_helpers : Str
	expect_helpers = Str.join_with(
		[
			"function $kava_expect(place, text, check) {",
			"  let held = false;",
			"  let threw = \"\";",
			"  try {",
			"    held = check() === true;",
			"  } catch (e) {",
			"    const said = e instanceof Error ? e.message : String(e);",
			"    threw = \" (it threw: \" + said + \")\";",
			"  }",
			"  if (!held) {",
			"    const failure = \"expect failed (\" + place + \"): \" + text + threw;",
			"    ($kava_expect.failures ??= []).push(failure);",
			"  }",
			"}",
			"function $kava_expects_reported() {",
			"  const failures = $kava_expect.failures ?? [];",
			"  for (const failure of failures) console.log(failure);",
			"  if (failures.length > 0) process.exit(1);",
			"}",
			"",
		],
		"\n",
	)

	## A string literal escapes its quotes and backslashes.
	expect KavaChecks.string_literal("a \"b\" \\ c") == "\"a \\\"b\\\" \\\\ c\""

	## A guard throws its failure's message unless its test holds.
	expect {
		failure = {
			file: "f.kava",
			what: "requires x > 0",
			line: 3,
		}
		said = "kava: requires x > 0 failed (f.kava, line 3)"
		KavaChecks.guard("x > 0", failure) == "if (!(x > 0)) $kava_fail(\"${said}\");"
	}
}
