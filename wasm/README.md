# wasm/: a WebAssembly target, its first brick

The code here was written by AI coding agents (Claude), with human supervision.

This README is for orientation. Its counts and its census of gaps drift as lanes land, so trust the code and `wasm/programs.shale` over any number here. wasm is becoming the target for typed KavaScript only (kava/LANGUAGE.md, "Targets"), so parts of it describe a path on its way out.

This folder holds the start of a WebAssembly target for the JavaScript
subset: a writer of the WebAssembly binary format in Roc, the structuring
of bytecode jumps, a first compiler of the subset's programs of numbers and strings,
js-to-wasm, the runtime's routines (strings, a number's text, `%`, and
printing through WASI), and the node host that runs the modules. A
js-to-wasm module imports WASI's `fd_write` and `proc_exit` alone, so it runs under
wasmtime as it does under node.

The code here was written by AI coding agents (Claude), with human
supervision.

## What is here

- **[roc/Wasm.roc](roc/Wasm.roc)** writes a module from plain Roc data, a
  `Wasm.Module`: the magic and version, then the type, import, function,
  table, memory, global, export, element, code and data sections in the
  order the format fixes, each left out when it is empty, with every count,
  index and integer immediate in LEB128, signed or unsigned. Its
  instructions are those numeric code needs: `i32`, `i64` and `f64`
  constants, arithmetic, bitwise operations and comparisons, the
  conversions and reinterprets between them (the trapping truncations and
  the saturating `trunc_sat` ones), loads and stores with alignment and
  offset, locals and globals, `block`, `loop`, `if`, `else`, `br`, `br_if`
  and `br_table` with block types, `select`, `unreachable`, `call` and
  `call_indirect`. The `end` that closes a function body, a global's
  initial value or a segment's offset is the writer's, so no expression can
  lack it; the `end` of a `block`, `loop` or `if` is the caller's `End`.
  The imports are functions, a data segment is active in memory 0, and an
  element segment in table 0.
- **[roc/Structure.roc](roc/Structure.roc)** turns a function's bytecode,
  whose jumps go by offsets, into WebAssembly's structured control: nested
  `block`, `loop` and `if`, and `br` and `br_if` by depth. It is Norman
  Ramsey's "Beyond Relooper" (ICFP 2022) dominator-tree method, with one
  change: a loop's exits are placed after its `loop`, not inside it. An
  irreducible graph is refused, naming the jump, and so is a `try`, whose
  handler no jump names. `Structure.structured_items` gives the skeleton
  only: each bytecode instruction that isn't a jump is a `Code` item by its
  place, and each conditional jump a `Taken` item, an `i32` that is nonzero
  when the jump is taken, before the `if` or `br_if` that reads it. **A
  `Skip*`-style jump** (`SkipIfFalsy`, `SkipIfTruthy`, `SkipIfDefined`,
  `SkipIfNotUndefined`) keeps its value on the stack on the taken arm and
  drops it on the other, which the skeleton doesn't mark, so a backend
  keeps that value in a local or drops it in the arm that falls through.
- **[roc/WasmStructure.roc](roc/WasmStructure.roc)** is the app
  `wasm-structure "<program>"`: it compiles a program with js/roc's front
  end and prints each code's skeleton, a line a code, as `Structure.text`
  spells it (`0-1 loop 2-4 t5 i32.eqz if 6-10 br 1 end end 12-17`). Its
  `roc test` runs Structure.roc's expects: straight code, `if` and `else`,
  `while`, `do ... while`, nested and labelled `break` and `continue`, a
  `&&`, an early `return` inside a loop, and the refusals.
- **[roc/Lower.roc](roc/Lower.roc)**, with its parts beside it (the
  roc/Lower*.roc modules, each header saying its one job), lowers a program's bytecode to a
  module, for programs of numbers and strings: a number an `f64` (locals,
  parameters, arguments, results), `+ - * / %`, the comparisons, `if`,
  loops with `break` and `continue`, `&&` and `||`, calls between function
  declarations, `return`, and `console.log` of numbers, strings and
  booleans. A boolean is an `i32`, 0 or 1: comparisons, `!`, `===` and
  `!==` make one, a variable or a top-level constant holds one, it passes
  to a function and returns from one, and console.log prints `true` or
  `false`. A string is an `i64` (below,
  "Values"): literals, `+` of two strings or of a string and a number,
  `+=` onto a variable holding strings, `===` and `!==`, `<`, `<=`, `>`
  and `>=` by UTF-16's code units, a `switch` on strings, `.length`,
  `slice` of one or two integers, a string's test, template literals of numbers, booleans and strings, a
  string passed to a function and returned, and console.log of strings
  mixed with numbers. The bytecode's stack is wasm's own inside a
  run of instructions, and locals, one a depth and a kind, across each
  control, so a `Skip*` jump's kept value is where both arms expect it. `%`
  is i64's exact `rem_s` for integers up to 2^53 and the host's `%`
  otherwise. A pass over each function first finds the kinds at each place,
  the variables certainly assigned and what each holds, so a read that may
  come before an assignment, a variable holding a number and a string,
  `null`, an array of mixed kinds, a closure
  over a variable that changes, a `try` and the rest are refused at compile
  time, naming the construct, its code and its instruction. **A top-level
  variable that functions read and nothing changes** (LowerTypes.roc's
  `TopConstant`: set once, before the program's first call or jump, and
  written nowhere else) is compiled: the program's own code keeps it in its
  local, and a function reads it as an `f64.const` when the program wrote a
  number literal, else from a wasm global the program's code sets beside
  its local. A function that writes one, or a variable set again after a
  call, is still refused. **`Math`** (roc/Math.roc): `floor`, `ceil`,
  `trunc`, `abs`, `sqrt`, `fround` and `min` and `max` of any count, each
  one or two wasm instructions exact to JavaScript at every edge; its other
  methods are refused by name. **Arrays** (roc/Arrays.roc), of numbers or
  of any one kind of value (strings, booleans, arrays, objects of one
  shape): literals, `a[i]` and `a[i] = x`, `.length`, `push`, an array of
  strings' `join` of a string (a number's `join`, and `join()`, not yet),
  `for ... of`,
  a test and `===`; an array passes to a function and returns from one, and
  is a field of an object. An empty literal's items are what its pushes and
  stores put in, wherever they are, gathered beside the signatures. Items of
  two kinds in one array, or objects of two shapes, are refused by name. Each code's
  signature, its parameters' and result's kinds, is gathered by passes over
  every code until none changes, and the last lowering holds every call and
  return to it: a parameter is a number, a string, a boolean, an array or an object, a
  result any of those or `undefined` (a function with no `return`). **An
  integer** is kava's types': a local or a parameter typed `i32` or `i64`
  is a raw `i64` (x86/roc/IntegerSlots.roc's `whole_locals_of`, by the slot js's compiler
  gave each declaration, and `typed_signatures`), each call passing the
  integer, and an operation whose answer kava proves an integer, or a
  comparison of one, is `i64`'s (`is_whole_answer`). A result is a double
  for now. **`Math.floor(a / b)`** is a double's `f64.div` and `f64.floor`,
  so `Infinity`, NaN and -0 are as JavaScript has them; kava's types make
  no integer `/` (an integer's is `divTrunc`). `%` of two `Integer`s is
  `i64.rem_s`, its zero divisor trapped first. **A division and a `%` of
  the same two integer locals take one `div_s`** (roc/LowerDivisions.roc):
  when one follows the other on every path, neither local written between,
  the first makes the truncated quotient into a local and the `%` is
  `a - q * b`; each zero trap fires where it did. A `divTrunc` or
  `divFloor` of two `Integer`s answers an `Integer`, so a `%` of the
  quotient takes it with no double between. Its range is tested in `i64`
  only where it can leave the trap's (x86/roc/QuotientRange.roc, the
  decision js-x86 reads too): an i32's `-2^31 / -1`; an i64's quotient is
  at most its dividend's size, so never.
  **A conditional of two integer arms after a comparison is an `i64`
  `select`** (roc/LowerSelects.roc; fib's carry, `s >= BASE ? 1 : 0`):
  each arm a whole literal or a plain `Integer` local, no other jump
  landing inside, arms 1 and 0 the comparison's answer widened. Its shape is
  x86/roc/IntegerSelect.roc's, js-x86's `setcc` and `cmov` select's too.
  **The bitwise operators** of two integers (kava's types give them `i32`s
  alone) are the `i32` instruction on the two wrapped, the answer widened
  back, `>>>`'s unsigned. Of
  numbers: each operand is made ToInt32's in line (LowerOperators.roc's
  `integer_instructions`: the number less its multiples of 2^32, each step
  exact in doubles, then `i64.trunc_sat_f64_s` and `i32.wrap_i64`, so NaN,
  the infinities and -0 are 0), the `i32` operator, and the result a
  number again, read unsigned for `>>>`. Of a string or a boolean they are
  refused by name (js-x86's front end refuses them first).
  **Plain objects** (roc/Objects.roc): literals with names as keys whose
  values are numbers, booleans, strings, arrays and objects;
  `o.k`, `o.k = v`, `o.k += v` and `o.k++` of a key the literal wrote; an
  object passed to a function and returned, `===` and a test. A key added
  after the literal, a computed key `o[k]`, a method, a spread and printing
  an object are refused by name. **Classes** (roc/Classes.roc): an instance
  is an object of a known shape, its class's key `þC` (js-x86's) and then
  the fields its constructor sets from its parameters and literals, all
  made with the instance; `this` is a method's first parameter, and a
  method call on an instance is a direct `call` of the method's code. The
  entries are js-x86's exactly: first the mark (the one byte 0xFE, a
  constant after the program's texts), holding the class's number among
  the program's classes where js-x86's holds its table, since no method is
  looked up as the program runs; then the class's key; then the fields. A
  class that extends another, a static method, `instanceof` and a
  constructor that does more than set fields are refused by name. **An
  object that never leaves its function is never allocated** (below,
  "Values").
- **[roc/Strings.roc](roc/Strings.roc)** is the runtime's first brick, as
  wasm/SPLIT.md's "The runtime" chose: each routine plain Roc data, a
  `List(Wasm.Instruction)`. It lays out the constants (in
  [roc/StringLayout.roc](roc/StringLayout.roc)'s layout) and holds eight
  routines, which a program with a string gets after its codes:
  `allocate`, `concat` (two `memory.copy`s) and `concat3` (a template's
  substitution and the piece after it, with no middle string), `equal`,
  `length`, `number_joined` (below, "Values"), `print` and `write`, which
  hand a string's bytes to
  Printing.roc's `write_all`, `compare`, the orderings' -1, 0 or 1, and
  `slice`, a string's `slice` (below, "Values").
- **[roc/StringLayout.roc](roc/StringLayout.roc)** is a string's layout
  in memory (the count of bytes, the count of UTF-16 units, the UTF-8
  bytes) and the counting of UTF-16 units from UTF-8, plain Roc that
  imports nothing of WebAssembly's, so x86 can import it when it adopts
  the layout (below, "Values").
- **[roc/Printing.roc](roc/Printing.roc)** is the runtime's printing: the
  two imports, `wasi_snapshot_preview1.fd_write` and `proc_exit` (a
  trap's exit), the runtime's area in memory (its header lays it out),
  `write_all`, `kava_trap` (a trap of kava's checked mode: its message to
  file 2 as checked mode throws it, a conversion's with its value, then
  `proc_exit(1)`, as an uncaught Error ends node), console.log's
  `print_number` and `write_number`, and the list of every routine a
  module gets after its codes, at fixed places (console.log's booleans
  among them, `true` and `false` from "falsetrue" in the area). A module carries only the
  routines its codes can call: the rest are stubs (`unreachable`), so
  NumberText and its 9,872-byte table come only with a printed number or a
  string's `+` of one.
- **[roc/NumberText.roc](roc/NumberText.roc)** writes a double's text as
  JavaScript's Number::toString does, on every double: Giulietti's
  Schubfach for the shortest digits that round-trip (the closest, the even
  one on a tie), with [roc/NumberTable.roc](roc/NumberTable.roc), its 617
  powers of ten, written by [number_table.mjs](number_table.mjs); then the
  language's layout. Its header says why Schubfach and what changed from
  the JDK's.
- **[roc/Remainder.roc](roc/Remainder.roc)** is JavaScript's `%` of two
  doubles, musl's `fmod` ported, for the pairs LowerOperators.roc's inline `rem_s`
  doesn't take.
- **[roc/Arrays.roc](roc/Arrays.roc)** is the runtime's arrays, js-x86's
  layout: the heap's 8-byte header (the kind code, true from the block's
  birth: 14 NumbersArray for an array of numbers, 2 Array for one of
  values, 16 BooleanBytes for one of booleans, and for items grown out of
  the record 3 Items, or 17 RawItems for bytes; and the bytes asked),
  then the record (length, capacity, items' address) with room for at least
  32 bytes of items, each 8 bytes (a number's double or a value NaN-boxed as
  Boxing boxes it) or one byte (a boolean), the capacity counting items of
  that stride; the array itself is boxed with the tag 0xFFFB. Its routines are
  `new`, `item`, `store` and `push` (a full array copied to
  twice its room), and the values' `value_item`, `value_store` and
  `value_push`, and `join`, an array of strings' `join` of a string
  (one block of every item's bytes and the separators'). An index outside the array traps: node's `undefined` and
  holes have no place in an array whose items have one kind, so a run that
  would see one stops rather than print a wrong value.
- **[roc/Objects.roc](roc/Objects.roc)** is the runtime's plain objects,
  js-x86's layout exactly: the heap's header (kind 4, Object), the record
  of five words (the count of keys, the capacity, the entries' address, the
  table's address and the count it covers), then room for 4 entries of 16
  bytes, a key's address and a NaN-boxed value; a boxed object has the tag
  0xFFFC. Its routines are `new` and `grow` (the entries copied to an
  Entries block of twice the capacity, as js-x86's `runtime_set_property`
  grows them). Below, "Values", says why no key is looked up as it runs.
- **[roc/JsToWasm.roc](roc/JsToWasm.roc)** is the app `js-to-wasm
  [file=<name>] "<program>"`: the program's module as hex, as js-x86 prints
  its executable (the native platform writes only stdout), or a line
  `js-to-wasm: ...` and exit 1. **It compiles only strictly typed
  KavaScript** (Steve, 2026-11-29): the program is read by kava's front end
  (`KavaProgram.read`), a program kava refuses is refused in kava's words
  (`js-to-wasm: kava: ...`), and a function whose parameters kava's types
  leave unknown, or a `let`, `const` or `for...of` name with no proved type,
  is refused naming it and the fix (type it). A pattern's names are each
  checked at their own places (kava proves a typed Map's `[key, value]`),
  and one with no type is refused with the typed read that replaces it; an
  empty array literal with no type (`const a = []`) takes its items from
  its pushes and stores, as a typed one does (below, "Values"). kava's conversions
  (`toNumber`, `toI32`, `toI64`, `divTrunc`) are lowered on doubles, the
  narrowing ones trapping (`unreachable`) off their range, and kava's traps
  reach js-x86's analysis (`Lowering.program_analysis_with`). Its `roc
  test` runs the expects of Lower.roc and its Lower*.roc parts with
  Structure.roc's and Wasm.roc's.
- **[roc/Counter.roc](roc/Counter.roc)** is js-to-wasm's counted mode,
  `js-to-wasm "<program>" counted`, wasm's rung 1: an exported `i64` global,
  `counted`, which each block adds its static instruction count to at its
  start, so the total is exactly the instructions the module ran, whatever
  the box's load. Its header says where a block starts.
- **[host.mjs](host.mjs)** is the host, in node: it instantiates a module
  with node's WASI (`node:wasi`) and starts it, a WASI command, by its
  `_start`. A module that fails to load or traps ends node with an
  error. A counted module's total goes to stderr, `counted: N`,
  when it returns.
- **[bench.mjs](bench.mjs)** is the one-process bench for rungs 2 and 3: a
  module timed warm in node, its output held to its program's JavaScript,
  run once, untimed, as the oracle (node's JavaScript is no contestant since
  2026-12-06, RACES.md). The module's imports are
  [host_imports.mjs](host_imports.mjs)'s `wasi_kept`: `fd_write` keeps
  file 1's bytes, so the timing holds no write to a file, and writes a
  trap's message on file 2 to stderr; `proc_exit`, a trap's exit, throws.
  The warm-up runs are left out, the first run reported apart, and the
  medians of wall and CPU time given; `node --no-liftoff` or `--liftoff-only` pins V8's wasm
  tier, and the report says which tier was asked for.
  [bench.shale](bench.shale) runs it, niced and under the box's heavy lock,
  on the test programs long enough to time. The races against Roc are
  RACES.md's, not this bench's. Timings are the orchestrator's to run.

## Values

**A value's kind is known before the module is made**, from LowerWalk.roc's
pass over each function, so each kind has its own wasm type and no value
carries a test of its tag: a number is an `f64`, a boolean an `i32`, and a
string an `i64`. A variable's local has one type in all its function, so
a variable holds one kind: numbers, strings, booleans, arrays of one kind
of item or objects of one shape.

**An array's kind is its items' field** (Fields.roc), a tag union: a
number, a boolean, a string, an array by its items' field, or an object by
its shape, so an array of objects of one shape reads back each item as that
shape, and an object's shape names what its arrays hold. An empty literal
(`const a = []`) has no items to say, so while the signatures are gathered
its items are `Pending` at its site (its code and place), and each push or
store onto it, in any function, gives the site its hint, the field of what
was put in; the last lowering makes the literal with its hint's field
(numbers when no push names it) and holds every push and store to it
exactly.

**A `boolean[]` is one byte an item** (Arrays.roc's `item_shift`), its
own routines taking the byte's `i32`; every other array's items are 8
bytes. **A loop that pushes once a pass reserves its room first**
(LowerLoops.roc's `presized_loops`): a bounded loop whose body holds to an
allow-list and one push onto an array local gets the routine `reserve`
before it, for (bound - counter) items, 1 to 2^20. Keeping an array's length and
items' address in locals across a loop that can't move them was tried and
reverted: it measured no gain on the squares race, likely because V8 removes
the reloads itself. Known misses:

- A body whose item is a string's `+` (`words.push("w" + i)`) isn't
  presized, and in one program's top-level code later loops weren't
  either, though each alone was; both keep the doubling growth.
- The reserve can't change a trap's message, but it moves memory use
  earlier: a loop a trap would end early has already asked for its room,
  at most 8 MiB.

**An object literal js-x86's escape facts prove `Local` is scalar
replaced** (x86/roc/Escapes.roc's outcomes, read through Facts.roc and
never derived here): no value it makes leaves the function that made it,
so its fields are wasm locals, one a field of the field's type, and the
literal allocates nothing. The facts already give the escape proof; the
lowering adds which uses it can take with no heap object behind them: a
literal's fields, `o.k`, `o.k = v`, `+=`, `++` and `--` of a key the
literal wrote, a plain variable naming the object, and the stack's moves.
`===` (two names of one object are one only on the heap), a test, a call
and printing are not among them: a code with one of them on such an object
is lowered with its objects allocated, as is a code where a literal is made
again while its last object is still reachable (a site's objects share its
locals). On the Rocco math race at 40 rounds it took the counted
instructions from 56,199,176 to 47,954,144 and the memory grown from 1,023
pages to 511 (Lower.roc's header has the rule).

**A string's `i64` is js-x86's NaN-boxed value** (x86/roc/Boxing.roc): the
tag 0xFFFA in the top 16 bits and the string's address in the low 48, 32
bits of it in wasm32, so `i32.wrap_i64` unboxes it. At the address are two
8-byte words, the count of bytes and the count of UTF-16 units (the
string's `.length`), and then the bytes, in UTF-8: js-x86's layout and one
word more, parting from it since wasm compiles typed KavaScript alone
(Steve, 2026-11-29). [roc/StringLayout.roc](roc/StringLayout.roc) is the
layout's one home and the UTF-16 counting's, plain Roc with nothing of
WebAssembly's, and x86 is to adopt the layout by importing it. Holding the
tag now means a later lane that keeps a
value of a kind not known before it runs (a `Value`, as js-x86 has) boxes a
number as its double's bits and tests a tag with one `i64.lt_u`
(wasm/SPLIT.md, "NaN-boxing"), and the two targets can share Boxing's
facts. **The fast path doesn't change:** a number is never boxed, and a
program of numbers compiles to the instructions it did before strings,
its locals in the same places (wasm/counted.shale's hand count). Every
module has the same two imports, WASI's `fd_write` and `proc_exit`, so code
k is function 2 + k, a memory
and the runtime's area, and the runtime's routines at fixed places, each
a stub where the codes never call it.

**The orderings are UTF-16's, from UTF-8's bytes.** Bytes compared one
by one order texts by code point, which is UTF-16's code-unit order but at
one pair: a character past U+FFFF (two surrogates from 0xD800) is after one
from U+E000 to U+FFFF by code point, and before it in JavaScript. So
`compare` goes back from the first byte that differs to its character's
start, and puts a 4-byte character first against a lead byte 0xEE or 0xEF.

**`.length` is one load, of the units word.** js-x86 refuses a text that
isn't ASCII, since its length is the bytes'; here every string carries its
UTF-16 units, so any text compiles and `.length` is constant time. Each
maker keeps the word true: a constant's is counted when the module is made
(StringLayout.roc's `code_units`: each byte that starts a character, and
one more for each that starts four, a surrogate pair), `+`, `+=` and a
template literal add the two strings' counts, and a number's text, ASCII,
counts its bytes. `slice` counts its piece as the difference of its two
places, which it clamps in units as JavaScript does: a string of only ASCII
(its two counts the same) has a byte a unit, and any other is walked from
its start a character at a time to each place's byte. A place between a
surrogate pair's two units, which UTF-8 can't hold apart, isn't compiled
yet: the routine stops the run as a kava trap does, its message (Strings.roc's
`cut_text`, held past the scratch string in the area) to stderr and exit 1
(wasm/tests/traps/slice-inside-pair.kava; the string-slice-beside-pair port
is its near miss).

**An object's kind is its shape**: the keys its literal writes, in order,
and what each holds (Objects.roc spells it as a text, so kinds compare by
`==`). So every key a program reads or writes has its entry known before
the module is made: `o.k` is two loads, the entries' address and the
value, at the place js-x86's FieldSlots guesses for a literal's key and
tests in line. Here the kind makes the test needless. A key the literal
didn't write would change the shape, and is refused; so is a variable that
holds objects of two shapes. With no lookup as the program runs, no string
needs js-x86's hash word, and no object its table: the table's two words
stay 0, as a js-x86 object's do until its first lookup. Dictionaries
(bank's accounts, keyed by a string made as it runs) are what would need
both, a lane of their own.

**Memory is a bump allocator with no collector yet.** The constants are
in the data segment from address 8 (0 is never a string), each 8-aligned;
the runtime's area (wasm/roc/Printing.roc) follows them, and the heap
starts after it, its next free address global 0. `allocate`
moves that address past the block and, when it passes the memory's end,
grows the memory (`memory.grow`) by the pages it lacks or by the memory's
own size, whichever is more, so the memory doubles and a program grows it
a few dozen times at most, trapping when the engine gives no more.
`allocate` looks first at a free list: Strings.roc's `free(block, size)`
puts a block on the list of its size class (the greatest k with 2^k at
most its size), and `allocate(n)` takes the first block of the class of
the least 2^k at least n, bumping only when that list is empty. The lists'
heads are a table past the runtime's area. **The frees that exist** are
the growths': an array's `push` and `reserve` free the items' old block,
and an object's `grow` its old entries' block, each when it is a block of
its own (not the room inside the record's block, which a first growth
leaves). The record's word is the one place that holds that address, and
every reader loads it from the record and uses it at once (Arrays.roc and
Objects.roc have the audit). **Ownership frees a literal at its code's
returns** (LowerOwned.roc's rule O1, `owned_sites`): an object or an array
literal whose values the escape facts prove die with the call that made
them (Kinds.roc's `is_owned`: `Local`, or `PassedDown` to callees whose
summaries keep nothing, which its header audits), made in no loop of a
code that isn't the program's own, and not scalar replaced, keeps its value
in a local, and each `return` frees its items' or entries' block (when it
has its own) and its record's, each by the size its header says was asked
(Arrays.roc's `owned_freed_instructions`). The facts are found on the
program wasm lowers, its calls already in line, so a site's loops are the
lowered code's. **Ownership frees a literal in a loop when it runs again**
(rule O2): a site of those facts inside loops, none of them a loop
PassReset.roc proves, frees the value it made before just ahead of making
the next, when RemadeDead.roc's `remade_dead` proves that value dead there
(no slot live at the site, and no stack place, may hold a value the site
made, by PassReset.roc's walk of the whole code, which refuses a code
writing into an object or an array it didn't make); its last value is
freed at each return. **Strings are freed by the same two rules.** A
string's `+`, `+=` and template part are sites once the lowering's kinds
say which `+` makes a string: Kinds.roc's `owned_strings` reads Escapes'
sites again with those places' states (its first reading, which every
object's and array's fact comes from, has none) and keeps the string sites
`Local` or `PassedDown`. A read of a value that may be the site's or
another (`s += "x"` reads `s`, the first string or the site's last) is no
escape: Escapes holds it apart, as `merged`, which only scalar replacement
reads, so a string a loop carries in its variable is freed, and so is a
literal met at a join and only read. Each keeps its string in an `i64` local, which
only ever holds a block the site's concat made, never a constant, freed by
its class (Strings.roc's `owned_freed_instructions`). In a loop, rule O2's
strings' form frees the earlier string just after the site makes its next
(RemadeDead.roc's `remade_after`), since `s += e` reads `s` at the site:
what the site consumes (the slot it both reads and writes, by
SlotEffects.roc, and the stack places it takes) is left out of the check
that no other live slot or stack place may hold the site's value.
**Not freed yet:** a literal in a loop PassReset.roc proves (its reset owns
it) or that O2 doesn't prove, one in the program's own code, a class's
instance, a closure; a printed string (Escapes rules console.log's
argument `PassedToUnknown`); and a carried string that is also held
elsewhere (`t = s`, which RemadeDead.roc refuses) or returned. Each stays
where it is, sized to its class, so it takes up to twice its bytes
(wasm/pages.shale's `aliased` and `returned`; `appended`, `s += "x"` 5,000
times, took 512 pages before the merge was a fact of its own, and takes 1).
**A number's text takes no block** (Strings.roc's `number_joined`): `a + n`,
`n + a`, `s += n` and a template's `${n}` each call one routine, which
writes the text into the scratch string, 48 bytes past the free lists'
table in the runtime's area, and hands it to `concat3`, which copies it
into the new string. The scratch's address is formed in that routine alone
(a Strings.roc expect holds that no other routine holds it), so at most one
number's text is alive at a time, no value the program holds is ever the
scratch's, and a page calling an export never reads it: no export returns a
string, and the scratch lies below the heap mark the page sets back to.
**A string's block is sized to its class**: `concat` and `concat3` ask for
the least power of two that holds the two words and the text, so a string
freed by its count's class is filed under the very class `allocate` takes
from.
wasm/pages.shale holds the gain: 2,000 calls that each make and drop an
array of 1,000 numbers took 256 pages before the rule and take 1 with it,
and so do 2,000 passes of one function's loop that PassReset.roc refuses,
each making and dropping such an array, under rule O2.
**A module with exports frees nothing**: its page sets `heap` back
between calls without the lists, and may hold a view of an array's items
(JsToWasm.roc's `free_calls` expect holds it). A proved loop's head sets the
lists' floor to its mark, and each jump back drops every listed block at or
above it (Strings.roc's `lists_reset_routine`), so a pass's freed blocks go
with its heap. An array's items block is the least power of two that holds
its room and header, all of it room, so a freed block serves the next
growth of its own size; objects' entries keep their doubling counts, so
theirs serve one class down. **Measured once each** (2026-12-03, pages
after the run): 2,000 kept arrays grown by push to 1,000 numbers, 512
pages (32 MiB) before the frees, still 512 with step 3's free lists (a
freed block one class short of its own size's growth), and 256 (16 MiB)
with power-of-two blocks, which wasm/pages.shale holds; 1,200 such arrays
512 -> 256; wasm/tests/array-free.kava 8 pages throughout. The squares race
(400 maps) barely moved, as its loop already hands each map's heap back:
wasm 7.57 s, peak 50.4 MiB before; 7.00 s and 7.18 s, peak 50.5 MiB
after (single runs; Roc 5.26 to 5.75 s on the same runs). It grew
by the pages lacked alone at first, a page most often, and V8's
`memory.grow` costs a time that rises with the memory's size: the Rocco
math race spent nearly all its time there (wasm/roc/Strings.roc's
`allocate` has the numbers). There is no collector: `s += "x"` in a loop
makes a new string each time, as js-x86's first heap did before its
collector.

**A loop whose passes' blocks die with them hands them back**
(wasm/roc/PassReset.roc). At the head of each pass the lowering saves
global 0 into a local, and before each jump back (the pass's end and every
`continue`) sets it back, so the next pass makes its blocks over the last
pass's; a `break` or a `return` leaves it where it is. The proof is an
allow-list, and any loop it doesn't prove keeps its blocks as before:
every string, array or object variable live at the head holds the same
value at each jump back, none is written into a top-level constant, every
write into an object or an array goes into one the pass made (a number
stored in place into an older object excepted, which allocates nothing),
and every function the pass calls is clean, writing only into objects its
own call made. PassReset.roc's header holds the runtime's audit: no routine
keeps a heap address past its call. Which slots each instruction reads and
writes has one home, SlotEffects.roc, an allow-list the walk, its
liveness and the lowering's own proofs all read: an instruction it doesn't
name is refused. In the squares race (400 maps of 200
by 200) each map's cells die with their pass, and the module's peak
memory fell from about 66 MiB to 50.4 MiB, node's own floor being about
46. A loop that can't allocate is left as it was.

## The browser's calling convention

A module a page calls is still a WASI command, with one addition: the
functions the page calls are exported by name. It was settled for the
campfire's raster (canvas/campfire/raster_wasm.kava, wasm_convention.js and
wasm.html), and a scene core adopts it as is.

- **The compile names the exports:** `js-to-wasm exports=input,buffer,render
  "<program>"`. Each name is a top-level function declaration, exported
  under its own name and lowered even though the program never calls it
  (Lower.roc's `exported_codes`); a name with no such function is refused.
  With any export, global 0, the heap's next free address, is exported too,
  as the mutable global `heap`.
- **The program's own code calls each export once** (raster_wasm.kava's
  `warm`, a render of no polygons at 0 by 0). js-x86's analysis, which wasm
  reads, finds a function's kinds from its calls, and without one refuses a
  typed array parameter's `.length` as a number's. This is the gap to close
  next: the analysis should take an export's parameters from kava's types.
- **An item read kava found the trap of** (`Indexed`) is tested once, by
  `item_guarded` with checked mode's message, and then loaded in line; one
  with no such trap still calls the `item` routine, which tests it again.
  A store of a number into an array is in line when its index is inside,
  and calls `store` (a push at the length, else the trap) otherwise.
- **A span loop is tested once, before it** (LowerHoisting.roc's `loop_hoisting`):
  a `for (x = x0; x < t; x++)` reading or storing `a[b + x]` or `a[x]`,
  with `x`, `t` and `b` integer locals and `a` an array local that the
  loop doesn't write (`x` but by its update), is lowered twice. When
  `0 <= x0`, `0 <= b` and `t <= a.length - b` at the entry, a copy runs
  whose reads and stores there have no test of their own; otherwise the
  loop as it was runs, so a span outside its array traps as checked mode
  does, at the same item. No array shrinks, so the entry's length holds
  for every pass. The raster's `span_fill` is the loop it was made for.
- **Kinds at the boundary**, as the module's own signatures have them: an
  `i32` or `i64` parameter is an `i64` (a BigInt in JS), a `number` an
  `f64`, and an array a NaN-boxed `i64` whose low 32 bits are its record's
  address. The record's first word (8 bytes) is the length, and the word at
  16 is the items' address; each item is a double, `Float64Array`-readable
  in place (Arrays.roc has the layout). A `boolean[]` crosses as bytes,
  one an item, 0 or 1, `Uint8Array`-readable in place.
- **The page brings data in through an array the module makes.** It calls
  an export that answers a `number[]` of n zeros (`input(n)`), writes the
  doubles into its items, and passes the boxed value back to the export
  that does the work (`render(stream, px, w, h)`). The raster's stream is each
  polygon as 6 + k numbers: k (the count of coordinates), r, g, b, a, add,
  then the k coordinates. An array's header keeps its element kind for
  js-x86's layout, and nothing in the module reads or keeps it
  (Arrays.roc), so the page writes fractions into it freely.
- **Or no data goes in at all:** the all-KavaScript campfire
  (canvas/campfire/kava_scene.kava, `exports=buffer,draw`) takes only
  `draw(t, px, w, h)`: the scene's core makes frame(t)'s polygons and the
  raster fills them inside the module, so the page passes a number and the
  buffer, and only the pixels cross.
- **Results come back as arrays** to read in place: the raster's is the
  buffer the page made once a size with `buffer(w, h)` and lends to each
  `render`, one i32 a pixel, R in its low byte, one double each, which the page writes
  into a Uint32Array over its ImageData (little-endian, so the bytes land
  as R, G, B, A) and blits with putImageData.
- **Each frame starts the heap again.** There is no collector, so the page
  reads `heap` just after making its buffer and sets it back there before
  each frame's first call; everything a frame made is then reused, and the
  buffer, below the mark, is kept. A view of
  memory is made after each call, since one that grows the memory detaches
  the old buffer.
- **The page calls `_start` once, before it reads `heap`.** It runs the
  program's top-level code, which sets the top-level constants calls make
  (campfire.kava's meshes, in the heap below the page's mark, so no frame's
  reset reaches them) and the warm-up calls. What it writes goes to the
  console alone (raster_wasm.kava prints its hand-worked cases there, for
  wasmtime and wasm/host.mjs to check); a trap in it fails the load.
- **The page supplies the two imports as JS functions:** `fd_write` decodes
  the iovecs and hands the text to the page, which puts it in the console
  and a visible error line, and `proc_exit` throws, unwinding the module.
  After a trap, wasm_convention.js's `render` and `draw` answer false and the driver stops
  drawing.
## A program past one argument

js-to-wasm and kava take their program as command-line arguments, since
the native platform (native/README.md), which they run on, reads no file and no stdin. Linux holds one
argument to 131,072 bytes (MAX_ARG_STRLEN), and the campfire's program is
about 125 KB, so a program may come in several arguments, which each
joins in order with nothing between: js-to-wasm's after `file=` and
`exports=`, where a last argument that is `counted` or `stop=<phase>` is
the mode, never part of the program, and kava's after its mode and file.
A caller cuts its program with the prelude's `program_argv`, at its lines'
ends, each piece at most 120,000 bytes, as the canvas checks do.

## Where wasm decides

Every integer is kava's types', and js-x86's facts (Kinds.roc reads them)
give only which codes never run and the escape facts by which an object
literal is scalar replaced. A few kinds are wasm's own still, each gathered
by LowerSignatures.roc's passes until none changes:

- **Each code's signature**, its parameters' and result's kinds (a number,
  a string, a boolean, an array or an object of a shape): kava's types
  where they prove one (KavaTypingProved.Proved's `signatures`, by the
  definition its `MakeClosure` carries; LowerSignatures.roc's `typed_signatures`,
  every number type a number, a record its fields in its type's order),
  else from its calls and returns (a class's instance, until its fields
  are typed). Only an `Integer` parameter is the facts'.
- **An object's shape** (Objects.roc), from its literal's keys and values.
- **An empty array literal's items** (Arrays.roc's hints), from its pushes
  and stores, and from the typed place it reaches, a return or a call's
  argument (LowerSignatures.roc's `typed_hints`): a literal's type is its consumer's.
- **A class's fields** (Classes.roc), from the kinds the signatures give
  its constructor's parameters. The facts can't settle them: a class's
  constructor and methods are escaped codes (their closures are values in
  the class's table), and js-x86's facts settle no escaped code's
  parameters (`parameters=-` in its facts).

## Range facts: an interval analysis, shelved

An `Integer`'s `+`, `-` and `*` keep a range trap past 2^53 - 1. An
interval analysis that drops it where it can't fire was built and
shelved (wasm-ranges lane, 2026-12-03), since it removed no trap from the
squares race. The next attempt can start from its design:

- **The lattice:** each value is `Bottom` (no write has reached it yet),
  `Within(lowest, highest)` (I128, so products don't wrap), or `Unknown`.
  A write to an `Integer` local is clipped to ±(2^53 - 1), as every such
  write is trapped or proved.
- **The sources, an allow-list:** a whole literal; `.length` of a local
  holding an array or a string (0 to 2^32, wasm's memory); an `Integer`
  local (a parameter starts at the whole range); `+`, `-`, `*`; and `%` by
  a divisor whose range leaves out 0. Anything else is `Unknown`, and the
  stack's ranges are forgotten at every jump's landing.
- **Loops:** a local's range is the hull of all its writes over the whole
  code, found by rounds of one pass each. After three rounds a side still
  growing is widened to the range's edge, and after twelve nothing is
  proved. Inside a loop `bounded_step` proves, the counter is held below
  its bound's highest from the test to the step.
- **Why it removes nothing in squares:** the side loop's test is
  `side < width`, and `width` is a parameter with no bound but 2^53, so
  `left + side` is proved only by the `right >= width` break, a relation
  between three locals (left + side <= width), which intervals don't hold.
  `row * width` and `row * width + right` need `divTrunc`'s facts and a
  product's bound, which intervals don't give either.
- **What no analysis may drop:** `(row + side) * width + left` can pass
  2^53 on a legal input (cells.length 2^32, width 2^27, a square of side
  near 2^27), so those traps stay whatever we build.

**What does move a trap:** a `+` or `-` of two `Integer`s whose answer is
read at once as an item keeps its range trap only in the item read's test
for an index past the length (LowerTraps.roc's `index_sum_trap`). That test now
checks the sum's range first, with the sum's message, then fires the read's
trap. An index below the length is below 2^32, so the sum was in range.
Only the last operation moves: an earlier one past 2^53 could be brought
back below the length by the next, so it keeps its trap. In squares this is
`row * width + right`'s `+`. The deterministic count (cachegrind under
node, 2 maps) went from 617.0M instructions and 64.6M branches to 592.4M and
61.0M.

**A product its operands bound has neither test** (LowerSelects.roc's
`small_products`): a plain `Integer` local, no parameter, that only whole
literals and integer selects of two literals write holds their range, and a
`*` of such a local, a whole literal or a function's top-level constant
written as one, by another, whose product's range lies within the trap's
type, is a plain `i64.mul` with no size test and no range trap. Fib's
`carry * BASE` is one, 0 or 1 times 10^7. One write of anything else (a
parameter, a sum) leaves the local out, and arms whose range times the other
operand can pass 2^53 keep the trap (wasm/tests/traps/select-product.kava).

**A product the loop never changes is made before it** (LowerLoops.roc's
`invariant_products`). The allow-list is a `*` in the
innermost loop around it. Each operand is either an `Integer` local the loop
never writes or a whole literal, and no jump lands inside the expression.
The loop must be entered only by falling in from a set or a `Pop`. The
product is made by `checked_product_instructions` into a local of its own.
That code never traps, because a product past 2^53 saturates. So a loop
that runs no pass, or a pass that never reaches the `*`, behaves as before,
even when the product would overflow (wasm/tests/loop-invariant.kava,
`never`). The range trap stays at the `*`, on the local read there, so it
fires at the same place with the same message
(wasm/tests/traps/hoisted-product.kava). In squares it is `row * width`,
made once before the side loop.

## How it is checked

`roc test wasm/roc/JsToWasm.roc` runs every expect js-to-wasm reaches,
Wasm.roc's among them, and quality_assurance/run_default_gates.shale holds their number exactly.
Wasm.roc's hold LEB128 at the edges of each byte count and at the 64-bit
limits, each instruction's bytes, and small modules byte for byte, section
by section.

`shale wasm/programs.shale` builds js-to-wasm, compiles each program in
[tests/](tests/) from its typed port, kava/tests/wasm/<name>.kava, to a
module (the ports its PORTS_REFUSED lists are held to the refusals they
wait on), runs it under node through host.mjs and holds what it printed to
node running the original program, exactly, and
runs it again under wasmtime (the `wasmtime:` mount) with nothing of ours,
held the same: a
recursive and an iterative fib, F(n) mod m in doubles up to m = 2^52 - 1, nested and labelled loops with `break`
and `continue`, calls between functions, printing's edges (-0, NaN,
the infinities, 1e21, 0.1 + 0.2, `%`'s signs), the edges an integer kind
must keep (±2^31, 2^53's, -0 from a product and a remainder, division by
0, counters past i32's range and past 2^53), integer parameters (a
literal argument, a negative one, one beside a fraction, one written with
a fraction inside its function, a recursion), `Math.floor(a / b)` of
integers at negative dividends, near 2^53, and divisors that may be 0 or
negative (Infinity, NaN and -0), the bitwise operators at ToInt32's edges
(fractions, 2^31, 2^32, 2^53, 2^63, -0, NaN, the infinities, shift counts
past 31 and negative) and in a hash's loop, and strings: literals,
`+` and `+=` in loops with numbers either way round, comparisons and a
`switch`, orderings across ASCII, accented, CJK and astral text (the
surrogates' trap among them), strings through calls and recursion,
template literals of every kind with -0, NaN and nesting, `.length` of text that isn't ASCII, 2-, 3- and 4-byte characters through
every string operation with `.length` of each result, the empty string, printing
strings and numbers mixed, a string grown past many pages of memory,
and small objects made until the memory passes 40 MB, a line printed
before and after (wasm/host.mjs says why node needs that held);
booleans: flags in loops, `!`, `&&`, `||`, `===` between them, booleans
passed, returned and kept in a top-level constant, and printed alone and
mixed with numbers and strings; top-level constants read in
functions (numbers, a string, an array pushed to through its const, a
const shadowed by a parameter), and Math's methods at their edges (±0.5,
-0, the infinities, NaN, numbers about 2^52 and 2^53, min and max with NaN
and ±0, fround's ties); objects: literals of each kind of field, a key
written twice, writes, `+=` and `++` of fields, objects through functions
and `===`, an object of 19 keys whose entries grow past 4, 8 and 16,
nested objects, and SAT's `push_watch` on a state object of arrays;
scalar replaced objects (an inlined constructor's in a loop, fields of
each kind, fields written after the literal across a loop, two literals
reading each other's fields), and objects kept allocated because their
identity is asked or because they escape on one branch;
arrays of objects of one shape, of strings and of booleans (a sieve),
arrays of arrays (a grid) and of objects holding arrays of objects,
walked two deep, and arrays of numbers that are and aren't whole. Each
program in [tests/refused/](tests/refused/) names in its first line,
`// refused: <text>`, the refusal it must come to (a variable holding a
number and a string, or a number and a boolean, a closure over a variable that changes, a constant a
function reads before it is set, `Math.random`, and for objects a key
added, a key missing, a computed key, a method, printing, a spread, two
shapes in one variable, a field given two kinds, a class that extends
another; for arrays,
items of two kinds in a literal, a push or a store, and objects of two
shapes); as plain JavaScript, most of them now come to the refusal of a
name with no type, until they are ported typed. The races,
benchmark_races/nibble/nibble.js and benchmark_races/rocco/rocco.js, are plain JavaScript,
which js-to-wasm refuses, so they are held nowhere until they have typed
ports.

`shale wasm/counted.shale` holds the counted mode to a loop whose count
is worked out by hand in its header: a loop of n trips runs 17 + 15 n
instructions, at n = 0, 1, 10 and 1,000, the same on a second run, and the
uncounted module prints the program's lines alone. The module prints by
itself, so its printing's instructions count too; they are measured from
`console.log(n);` and held beside the loop's hand count.

`quality_assurance/run_default_gates.shale` runs wasm/programs.shale, wasm/counted.shale and
wasm/pages.shale, builds JsToWasm.roc and runs its `roc test` (whose
expects include all of WasmStructure.roc's), and runs `roc check` of
WasmStructure.roc. quality_assurance/lint_roc_files.shale's SETTINGS gives the Roc lints
the specification's short words (wasm/accepted_terms.txt: `eqz`, `tee`,
`rotl`), which they would otherwise read as abbreviations.

The tools no tier runs, each run by hand from the repository's root (each
header says how):

- `shale wasm/identity.shale save=FILE`, then `against=FILE`: byte
  identity, every output of js-to-wasm (the ports, the traps, the refused
  and the canvas modules) hashed and held to a save, the check a refactor
  is held to.
- `shale wasm/phases.shale`: the campfire's compile split by phase
  (js-to-wasm's `stop=`), each phase's own CPU time;
  `shale wasm/phase_split.shale manifest=... file=...` is the same split
  for any program, and only the phases asked for.
- `shale wasm/frame_profile.shale`: the all-KavaScript corner kick's
  page module compiled and its frame timed under node
  (frame_profile.mjs), `prof=1` adding node's profile by function
  (profile_summary.mjs).
- `shale wasm/frame_allocs.shale`: the corner kick's frame's allocations
  by call site, from kava's strip under node (frame_allocs.mjs).
- `shale tools/profile.shale --args-stdin` (`exe=js-to-wasm`, `args=`,
  `program=`, `label=`): where a compile's instructions go, from
  callgrind, by Roc function name (`Lower.lower_expr`), self cost exact;
  the same tool profiles js-x86. Its header has the launches and what to
  trust.
- `shale tools/compile_cost.shale program=<file> compiler=wasm`: one
  program's compile by phase (cachegrind, `stop=` run by run) and by Roc
  function with call counts (callgrind), in one command; js-x86's too.

## The gaps: a census (2026-11-29)

A one-time audit ran every JavaScript program the repository held through
js-to-wasm: x86/tests/ (108) and x86/tests/refused/ (56), js/tests/ (64),
and the races and benches (bank, city, textrace, fib_race, carries
and x86/bench's four), 238 in all. 23 compiled; of those 20 printed node's
lines, two stopped at the trap of a read past an array's end (above,
Arrays.roc) and one overflowed the stack, as node does, with another
message. Each of the other 215 is counted below under its **first**
refusal, which js-to-wasm stops at, so a program usually needs more than its
row: few rows alone would let a program through.

| Gap (the first refusal) | Programs | js-x86 has it |
| --- | ---: | --- |
| Values of more than one kind: a variable, result, parameter, array or `switch` of a number and a string, `null`, `undefined`, `typeof` | 34 | yes (its `Value`) |
| Closures and functions as values (captures, arrows, callbacks, timers) | 30 | yes |
| `new` of a builtin: `Map` and `Set` (16), `Error` and its kinds (10) | 26 | yes |
| A parameter's kind left unsettled, mostly by a refused caller (`an object`, an index of a number) | 24 | (follows the others) |
| `console.log` of an array (16) or an object (2) | 18 | yes |
| Classes past fields and methods: `extends`, declared after the first call, a constructor doing more | 14 | yes |
| String methods (`repeat`, `trim`, `split`, `replace`, ...) and `s[i]`; `slice` compiled since (2026-12-07) | 14 | yes, 11 of them its own refusal tests |
| Array methods (`map`, `filter`, `join`, `slice`, `pop`, `reduce`, `at`, ...); an array of strings' `join` compiled since (2026-12-07) | 12 | yes |
| String-keyed dictionaries: `o[k]`, a key added, `Object.keys` (bank's) | 6 | yes |
| Bitwise operators (closed the same day: below) | 6 | yes, but 2 its own refusals |
| `**` | 5 | yes, but 3 its own refusals |
| Default, rest and patterned parameters | 4 | yes |
| `try` and `throw` | 2 (and the `Error` rows) | yes |
| The rest: `Date`, `Number`, `Math.sin`, arity, ... | 20 | mostly js-x86's own refusals |

### City's road to wasm (2026-12-08)

benchmark_kava_programs/city.kava, the city race's typed contestant, is the
last race js-to-wasm refuses. Its first refusal now is `const done = new
Set()` (line 317), an untyped Set. Reading its source against the table
above, these features are still missing, in about 30 pieces. The groups
are listed in the order to build them, each with a rough size:

| Group | What city needs | Rough size |
| --- | --- | --- |
| (a) Map and Set | A runtime hash table keyed by strings and `i64`s, walked in insertion order; `new`, `set`, `get`, `has`, `delete`, `add`, `size`; `for...of` with `[key, value]`, `entries()`, `keys()`, `values()`; Map fields in records (`Walks`); an untyped `new Set()` getting its item type from its `add`s, as an empty array does from its pushes | the largest: a lane of its own, after a design pass |
| (b) Closures | Functions nested in `day` that read its locals, which never change (`connect` and `shortestWalks` read `streets` and `closed`); the arrow comparators passed to `sort` | a lane |
| (d) String methods | Walking a string's characters, `charCodeAt`, `split`, `trim`, `includes`, `repeat`, `toUpperCase`, `toLowerCase`, `replaceAll`, `padEnd`, `indexOf`; `String()` of a number or a boolean | many small routines, a lane |
| (c) Array methods | `slice`, spread (`[...a, ...b]`), `sort` with a comparator (after (b)), `lastIndexOf`, `unshift`; `console.log` of an array | half a lane |
| (e) Rest parameters | `function add(inout checksum: Checksum, ...values: string[])` called with several arguments | small |
| (f) The rest | `\|\|=` and `&&=` on fields, `**`, `Math.round` | small |

Each group is built as a general feature with wasm tests held to node and
their typed ports, never as special cases for city's own code.

**Built (lane S2, 2026-12-09): a string's reads.** `charCodeAt`, `indexOf`,
`includes` and `for...of` over a string are Strings.roc's reads, three
routines a module gets last, after Arguments.roc's, only when a code calls
one. Each answer is in UTF-16 units read from UTF-8: `charCodeAt` gives a
4-byte character's two surrogates, and a walk goes by code point, as
node's does. A walk of a string is never counted (x86/roc/CountedWalks.roc
reads an item by its unit); the program refused with its walks counted is
lowered again with none (Kinds.roc's `walked_facts`), as js-x86 does.
A lone surrogate never reaches a string: the front end refuses its escape
(wasm/tests/refused/string-lone-surrogate.kava). **A known cost:** each step
of a string's walk allocates its character as a new string of 1 to 4
bytes, where Roc's walk of the bytes allocates nothing; city's checksums
walk every name this way. One-character ASCII strings kept as constants
would remove most of it, measured first.

## The reference

The binary format is the WebAssembly core specification's, chapter 5,
"Binary Format" (<https://webassembly.github.io/spec/core/binary/>): its
section ids and order, the value types' bytes, the opcodes, and LEB128 as
it defines it. A byte here that differs from the specification is a bug in
the writer.
