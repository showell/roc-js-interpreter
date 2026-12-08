# kava: KavaScript's front end

The code here was written by AI coding agents (Claude), with human supervision.

The language itself, for a reader porting code into it, is described in [LANGUAGE.md](LANGUAGE.md). Each of its claims that isn't plainly built carries a status tag, `**[Status: ...]**` (Decided, In progress, Planned, Guidance, Unverified; its "How to read this document" says what each means): check any claim that isn't Built against the code and QUEUE.md before relying on it. `quality_assurance/check_kava_language_md_claims.shale`, in the default gates, holds its cited paths, tags and section references. The design of item loans, `f(lent xs[i])`, built in part and not merged, is [LOANS.md](LOANS.md).

KavaScript (a code name: K comes after J) is the JavaScript subset that `js/` interprets, with annotations added to JavaScript's syntax (types, ownership, cost claims, contracts, ghosts), so every program transpiles to JavaScript and node is its oracle for correctness. Which annotations a program needs depends on who reads it: the compiled targets are to refuse untyped code, while the playground's VM and node run it ([LANGUAGE.md](LANGUAGE.md), section 1; the language is now named Kava there). Its files are `.kava`; a `.js` file is taken as it is. This folder is its front end: it reads the annotations and writes JavaScript in three modes, checks `cost` claims by counting under node, and touches neither the VM nor js-x86's lowering. It is also a Roc package (`roc/main.roc`): js-x86 reads a `.kava` program through `KavaProgram.read` (`js-x86 kava "<program>"`), the same reader, rules and tree kava's own command uses, and compiles the subset's tree of its text with the annotations blanked out, so the facts arrive by line and column.

    shale kava/kava.shale file=kava/tests/dedupe.kava mode=strip
    shale kava/kava.shale file=kava/tests/dedupe.kava mode=checked out=build:kava/dedupe.js
    shale kava/kava.shale file=kava/tests/cost/cliff.kava mode=counted
    shale kava/kava.shale file=kava/tests/expect-runs.kava mode=test
    shale kava/kava.shale program=kava/tests/expect-program.program mode=test
    shale kava/cost.shale file=kava/tests/cost/cliff.kava   # its cost claims, checked
    shale kava/programs.shale          # a tier the default gates run

## The principles

- **Stripping is only for node.** Strip mode feeds node, as the oracle and for benchmarks, and is never on the compiler's path. The compiler is to read `.kava` itself and carry every annotation forward as a fact for its lowering: ownership, types, cost claims, ghosts and contracts. Facts the program states are never thrown away and inferred again.
- **An annotation is strict.** The compiler proves an annotation or refuses the program, naming why. Nothing is advisory, and no annotation falls back to a guard at run time. Checked mode still runs its checks under node, because that is the oracle's job.
- **Strictness is local and deep.** Each annotation makes the compiler stricter at once, along every path its value takes: no silent slow path, no generic fallback, no hidden copy. Code with no annotation compiles as it does today.
- **A desugaring is a first form.** Checked mode writes `requires` as a throw and `own` as a poisoned variable. Any of these may move down into the bytecode, the lowering or the runtime when the code shows that is better.
- **An annotation is refused until it is enforced.** Syntax without its enforcement is a half-written feature, so an annotation whose proof isn't built refuses the program in every mode (strip, checked, counted, and js-x86's `kava`), naming it: `kava: \`requires\` isn't enforced yet, so a program can't use it (line 12, column 5)` (`roc/KavaRules.roc`'s `enforced_only`, run in `KavaProgram.read` after the ownership rules and before the type rules). The annotations table says which are enforced. A refused annotation's reading and its checked mode's code stay, for the lane that builds its enforcement: `kava/tests/drafts/` holds the programs that use them, each refused, and the drafts harness (`roc/KavaDrafts.roc`, which nothing but `kava/programs.shale` runs) writes their checked builds for node, so that code is tested and can't rot.
- **Plain JavaScript is KavaScript without annotations.** There is no boundary between the two: the whole program compiles as one. An owned value goes to a parameter with no annotation only by an explicit hand-over (`own` at the call).

## The annotations

Each stands where today's JavaScript has a syntax error, or where TypeScript writes a type, so no JavaScript program changes meaning. `roc/KavaReader.roc`'s header has the grammar, and `roc/KavaTypes.roc`'s the types'.

| Annotation | Where it goes | Status |
|---|---|---|
| `requires e`, `ensures e` (with `result` and `old(x)`) | between a function's parameters (and its result's type) and its body, for a declaration, an expression, a method or an arrow | refused until enforced (`old(x)` is read only inside an `ensures`) |
| `cost constant`, `cost logarithmic(e)`, `cost linear(e)`, `cost linearithmic(e)`, `cost quadratic(e)` on a function, `e` the size the claim is over | there too | enforced: the static check (`roc/KavaCostCheck.roc`) and the runner (`kava/cost.shale`); a claim with no `size` generator is refused, since nothing would measure it; `cubic` is read and refused until enforced, and the old `cost O(n) where n = e` is refused, naming its new spelling |
| a cost claim after a loop's head | before its block | refused until enforced |
| `size name(n) { ... }` | where a statement goes, at the top level: the generator of `name`'s arguments at size `n`, returned as an array (`return [xs]`) | enforced, with its claim |
| `invariant e` | after a `while`'s or a `for`'s head, before its block; `invariant e;` among a class's members, holding after its constructor and each method that isn't static | refused until enforced |
| `ghost let x = e;`, `ghost <statement>`, `ghost { ... }`, a class's `ghost f = e;` | where a statement or a member goes | enforced (`roc/KavaRules.roc`) |
| `: T` (`number`, `i32`, `i64`, `string`, `boolean`, `bigint`, a class, `T[]`, `{ a: T, ... }`, `Map<K, V>`, `Set<T>`) | after a parameter, after the parameters (the result), after a `let`'s or a `const`'s name, after a ghost field's name | the scalar types (`number`, `i32`, `i64`, `string`, `boolean`, `bigint`), classes, `T[]` and records of them on a named parameter, a result, a named `let` or `const` and a class's declared field are enforced (`roc/KavaTyping.roc`, `roc/KavaClasses.roc`), with the conversions `toI32`, `toI64`, `toNumber` and `divTrunc` and checked mode's overflow traps; a pattern's type, a static field's and a ghost field's are refused until enforced ("The type rules" below) |
| `type Name = T;` | where a statement goes, at the top level: an alias, named anywhere a type is written | enforced (`roc/KavaTypingAliases.roc`): "Type aliases" below |
| `own`, `lent`, `inout` | before a parameter, and before a call's argument: `push(own a, 4)`, `total(lent xs)`, `grow(inout xs)`; `own` also after an assignment's or a declaration's `=`: `o.k = own v` | enforced (`roc/KavaOwnership.roc`) |
| `own let`, `own const` | a declaration of one name, an owned value: `own let s = ""` | enforced, and its appends compiled in place by js-x86 |
| `m.take(k)`, `xs.take(i)` | a method kava reserves on a Map and an Array: the item moved out | enforced; strip and checked modes write it as `m[$kava_take()](k)` (below); js-x86 refuses it until it compiles it |
| `expect e;` | where a statement goes, at the top level: an example, `e` a boolean | enforced: it only reads and ends with `;`; strip, checked and counted modes erase it, and `test` mode runs each where it is written, its failures printed once the top level has run (LANGUAGE.md, "Expects") |

## The three modes

**`strip`** takes every annotation out. The reader edits the program's own bytes (`roc/Edits.roc`), so a program with no annotations comes out byte for byte the same, and every line keeps its number. The stripped text is then read by the subset's own parser, so whatever isn't an annotation is held to the subset.

**`checked`** writes the checks in, each on the line it guards, and the functions they call after the program (`roc/KavaChecks.roc`). Each failure throws an Error whose message names the clause, the file and the line: `kava: requires amount > 0 failed (violations.kava, line 13)`.

- `requires`, a `lent` parameter and each `old(x)` (saved in a local) are checked at the function's entry; a declared function's typed parameters at each call from untyped code (`$kava_edge_f(f)(...)`), a method's, a constructor's and an arrow's at their entry.
- Each `return e` becomes `{ const result = e; <the result's type, each ensures, the class's invariants> return result; }`, and the end of a body the same with `undefined`.
- A loop's invariant is checked at the head of every pass.
- Ghosts are ordinary code (strip mode deletes them).
- `own a` hands `a`'s value over and leaves a poison in `a`, which throws at any use, and every later read of `a` is checked; so does a hand-over of an owned value by assignment (`const t = s`), and an `own const` is written as a `let` so the poison can land. `lent` passes a view whose every write throws. `inout` writes nothing: its rules are all static.

**`counted`** is the checked build with a counter of the program's work written in (`roc/KavaCost.roc`, whose header and cost table say what counts): every trip of an ordinary loop counts one, every call of a builtin the table names counts its cost at run time (the cost table below), a spread `...v` counts `v`'s length, and a string grown by name (`s += e` as a statement, `s = s + e`) counts `s`'s length. A function with a `cost` clause is framed, its entry to its every way out, so its count holds every call it makes, a helper's with no claim included; a helper with its own claim is measured on its own as well. Ghosts and clauses count nothing. A counted build prints what its checked build prints; only an error that quotes a counted expression reads differently.

**The cost table** (`KavaCost.builtins`) is part of the language: a claimed function may call only what it names, and the static check and the counter both read it. A length is an array's or a string's `length`, a Map's or a Set's `size`.

| methods | of | cost |
|---|---|---|
| `includes`, `indexOf`, `lastIndexOf` | Array, String | the receiver's length |
| `sort` | Array | n log n of the receiver's length, counted n·⌈log2 n⌉; the comparator's body run n log n times |
| `shift`, `join`, `fill`, `reverse` | Array | the receiver's length |
| `map`, `filter`, `forEach`, `reduce`, `some`, `every`, `find`, `findIndex` | Array | the receiver's length, the callback's body run once an item |
| `toUpperCase`, `toLowerCase`, `trim`, `split`, `startsWith`, `endsWith` | String | the receiver's length |
| `unshift`, `splice` | Array | the receiver's length and the argument count |
| `concat` | Array, String | the receiver's and every argument's length |
| `slice` | Array, String | the result's length |
| `get`, `set`, `has`, `delete`; `has`, `add`, `delete` | Map; Set | one (hashed) |
| `push` (amortized), `pop`, `at`; `at`, `charAt`, `charCodeAt` | Array; String | one |
| `floor`, `ceil`, `round`, `trunc`, `abs`, `sign`, `sqrt`, `pow`, `min`, `max`, `random` | Math | one |

Beside it, for the static check alone: kava's conversions `toI32`, `toI64`, `toNumber` and `divTrunc` are constant, `new Set()` and `new Map()` are constant, and `new Set(v)` and `new Map(v)` are linear in `v`'s length. A method is found by its name, whatever its receiver.

## Checking a cost claim
A claim names its class after `cost`: `cost constant`, `cost logarithmic(e)`, `cost linear(e)`, `cost linearithmic(e)` or `cost quadratic(e)`. The size `e` is one expression, read at the function's entry; several sizes are written as their sum, `cost linear(xs.length + ys.length)`, since the runner measures one n and the static check bounds every size by it, so a sum says which. Only the classes the static check enforces are allowed: `logarithmic` and `cubic` are read and refused (`` a `cost logarithmic(...)` claim isn't enforced yet ``), any other word is refused naming the four, and the first spelling, `cost O(n) where n = xs.length`, is refused with its port: `` `cost O(...)` is the old spelling of a claim: write `cost linear(xs.length)` ``. The word always follows `cost`, so it never clashes with a linear type.

**The static check** (`roc/KavaCostCheck.roc`, whose header has the model whole) comes first, in strip and checked modes, before anything runs. It gives each claimed function a degree in n, a power of n and a count of log n factors (n^0 constant, n linear, n log n linearithmic, n^2 quadratic; a loop round a sort is n^2 log n) and every size it can't see is taken as at most n, the claim's size:

- a loop runs n times, unless its head is counted, `for (let i = 0; i < 3; i++)` with a literal bound and `i` written nowhere in its body, or `for (const x of [a, b])` over a string or an array written out in place;
- a builtin of the cost table that walks or copies its receiver (`includes`, `indexOf`, `slice`, `concat`, `map`, ...) costs n, unless the receiver is a string or an array written out in place, and a callback builtin's arguments (`map`, `filter`, `some`, `find`, ...) are a loop's body, run once an item;
- a spread `...v` costs n, and so does a string grown by name, unless the function declares it owned (`own let s`, O(1) amortized) or a number (`let s = 0`);
- a call of a declared function costs its summary: its claim when it has one, else its own cost, inferred the same way from its body, to a fixed point over the calls.

A point costs its own degree plus the loops round it, and one that costs more than the claim is refused, naming the loops, the point and the fix:

    kava: cost: the loop at line 6 runs n times and `out.includes` at line 7 costs linear(out.length) each time, so the loop can be quadratic, not the declared linear(xs.length): claim `cost quadratic(xs.length)`, or take `out.includes` out of the loop (line 7, column 14)

A call, inside a loop, of a function with no claim that isn't constant is refused, so a cost is stated where it is written; a call that reaches a function calling itself is refused, since a recursive function's cost isn't enforced yet:

    kava: cost: the loop at line 8 runs n times and calls `seenBefore` at line 9, which has no cost claim and isn't constant (`xs.indexOf` at line 3 costs linear(xs.length)): give `seenBefore` a cost claim (line 9, column 10)
    kava: cost: `countDown` at line 4, which calls itself, has no cost the check can bound: a recursive function's cost isn't enforced yet, so write `countDown` with a loop (line 4, column 14)

**Cost is where kava is strictest:** a claim is specified all the way down, or not made. In a claimed function, and in every function its calls reach, a call the cost table doesn't price is refused: a method it doesn't name (a class's own method too, since a method isn't summarized yet), and a name the program doesn't declare but kava's conversions (a builtin such as `parseInt` or `String`, a function value's `f(x)`, a `new C(...)` but `new Set` and `new Map`):

    kava: cost: `xs.flatMap` at line 3 has no cost in kava's table: give `pairs` no cost claim, or call a method the table names (see kava/README.md's cost table) (line 3, column 13)
    kava: cost: `label` at line 7 calls `String` at line 3, which has no cost in kava's table: give `labels` no cost claim, or call a function the program declares or one the table names in `label` (see kava/README.md's cost table) (line 7, column 24)

A claim past quadratic has no class to raise it to, and the fix names the point to move. A loop's own claim stays refused: the function's claim already covers its loops, and a loop has no generator to measure it by.

**The runner, the second opinion.** `kava/cost.shale` writes the program in counted mode and runs it under node, which, after the program's top level, calls each costed function on its `size` generator's arguments at n, 2n, 4n and 8n (`base=`, a power of two, 1024 unset) and prints its counts. It measures only a program the static check passes, since a refused claim may never end under node (a loop that stands still), and it holds node to a hang guard of 60 s of CPU (the kernel's CPU limit, which a busy box can't trip, since what it measures is counts), failing past it with the claim it was measuring: `FAIL claim spins (plant.kava, line 11): the measured run was killed by a signal after 4.97 s of CPU (its hang guard is 5 s of CPU)`, from a plant run with the guard set to 5 s. The generator stands beside its function, takes the size, and returns the arguments; the claim's size is evaluated at the function's entry, and must give back the size asked for (`constant` has none). It measures what the static check assumes, that every size it can't see is at most n:

    function dedupe(xs: string[]): string[] cost linear(xs.length) { ... }

    size dedupe(n) {
      const xs = [];
      for (let i = 0; i < n; i++) xs.push("w" + Math.floor(i / 2));
      return [xs];
    }

A claim is an upper bound: each doubling's ratio of counts must stay at or under its class's ratio (constant 1, linear 2, linearithmic 2(k+1)/k at n = 2^k, quadratic 4) times 1 + 1/(2K), K the log of the last doubling's size; the runner's header says why that tolerance lets no class pass for the next one up. A claim that fails names the site whose count grows fastest:

    FAIL dedupe (cliff.kava, line 4): the counts grow faster than linear(xs.length)
      n = 1024, 2048, 4096, 8192
      counts 263168, 1050624, 4198400, 16785408: ratio 3.99, 4.00, 4.00 a doubling; linear allows at most 2.08
      the cliff: line 7, `includes` inside the loop at line 6, counts 262144, 1048576, 4194304, 16777216: ratio 4.00, 4.00, 4.00 a doubling

A claim the runner can't measure fails, saying why (no generator, no name, a size its generator doesn't make). Counted mode skips the static check, so the runner still measures a claim it refuses, and prints the refusal first as `FAIL statically (<file>): ...`.

**The static rules** refuse a program before it is written. `roc/KavaRules.roc` refuses ordinary code that names a ghost or declares a ghost's name, a ghost that writes ordinary state, and a hand-over of a plain `const`. **The ownership rules** (`roc/KavaOwnership.roc`, whose header has them whole) are Swift's and Hylo's mutable value semantics, with no lifetimes, and run on the subset's parse of the program with its annotations blanked out, every byte where it was, so the reader's facts land on the tree by line and column. A use of an owned value is a lend (a property or item read, a method that can't give the value back, an operator whose answer is new, a test, console.log, `lent`, and its own append, `s = s + e` or `s += e`), a hand-over (`let t = s`, `return s`, `[s]`, `o.k = s`, `own s`, a closure's capture), after which the variable is **spent**, or a refusal: `` `s` is owned, and this use would share it ``. A spent variable's use is refused on every path, the paths joined at an `if`'s merge, a loop's head, a `switch` and a `catch`: `` `xs` may be spent here: it was handed over at line 5 on a way that reaches here ``. An `inout` parameter is lent for change: changed in place, never given a new value (node wouldn't carry it back), handed over, shared or captured; an `inout a` argument is used nowhere else in its call. A call of a function the program declares is held to its parameters' holds.

**Ownership is deep.** A held value (owned, lent or lent for change) owns what it holds, so what is in it is handed in, lent while it is there, and taken out:

| What | Written | The rule |
|---|---|---|
| Hand a value into a container | `m.set(k, own arr)`, `xs.push(own v)`, `o.k = own v`, `xs[i] = own v`; an owned name with no `own` (`[s]`, `{ k: s }`, `o.k = s`) | the variable handed in is spent; a checked build poisons it |
| Read an item in place | `xs[i].length`, `m.get(k).push(1)`, `o.items[0] + 1`, `console.log(m.get(k))`, `f(lent xs[i])` | a lend of the container, as a use of the container is |
| Keep an item | `const a = xs[i]`, `return m.get(k)`, `out.push(o.items)`, `[...xs]`, `xs.find(...)` kept | refused: `` `xs[...]` is lent by `xs`, and this use would keep it: use it in place, or take it out (`xs.take(i)`) `` |
| Take an item out | `const a = m.take(k)`, `xs.take(i)` | the item is moved out, a value of the caller's own; `take` changes the container, so a `lent` one refuses it: `` `m` is lent, and `take` would change it: lend it for change instead (`inout m`) `` |
| A loop's item | `for (const row of rows)`, `for (const [k, v] of m)` | each name is an item lent by the container: read or changed in place, never kept, nor captured by a closure |
| A callback's item | `rows.forEach((row) => ...)`, `map`, `filter`, `find`, `some`, `every`, `reduce`, `sort` | the same, for the parameters that are items; the callback is written in place, or the call is refused |
| Items that are values | `own const counts: number[]`, `own const p: { x: number, y: number }`, `own let s = "ab"` | an item that is a number, a string, a boolean or a bigint is never changed in place, so it is shared freely: `const n = counts[i]` holds |

**`take` is kava's method** on a Map and an Array, and its meaning is plain JavaScript: a Map's `take(k)` gets the key's value and deletes the key (`const v = m.get(k); m.delete(k); return v;`), and an Array's `take(i)` is `xs.splice(i, 1)[0]`, the item taken out and the items after it moved down. Strip and checked modes write `m.take(k)` as `m[$kava_take()](k)`: `$kava_take` is a function written after the program (hoisted, so no line moves) that puts those two methods on Map's and Array's prototypes under a Symbol of its own at its first call and gives the Symbol; on any other value the method throws `kava: \`take\` moves an item out of a Map or an Array`. A lent view's `take` throws as its other writes do. So a program may not declare a method named `take`. Counted mode doesn't charge an Array's `take` its length yet, and js-x86 refuses a program with a `take` (`kava: \`take\` isn't compiled yet`).

**What is reached is judged by the code alone,** with one fact from the types: a held container's declared type (`: number[]`, a record of scalar fields, or a string or number literal that starts an `own let`) says its items are values. An untyped container's items may be anything, so they are lent. An item is reached by `xs[i]`, `o.k` (but `length` and `size`), and the methods that give an item or a value holding items back (`get`, `find`, `findLast`, `filter`, `values`, `entries`, `flat`, `toSorted`, `toReversed`, `toSpliced`, `with`); a reach of a reach (`m.get(k)[0]`) is lent by the same container. A class instance's fields are the next slice, with the class types. In counted mode an owned append is charged nothing past its loop's trip, since it appends in place, O(1) amortized: kava/tests/cost/owned.kava's owned builder holds `cost linear(n)`, and the same code on a plain string is refused statically and fails measured, as the cliff does.

## The type rules

**Built** (`roc/KavaTyping.roc`, whose header indexes its parts): the scalar types, the number rules, untyped locals, the builtins with known results, the checks at typed `let`s and `const`s, assignments, results and direct calls, the conversions, and checked mode's traps. Arrays and records: a fresh literal fits its type, held item by item and field by field, and every other value is invariant; stores into a `T[]` (`push`, `unshift`, `fill`, `xs[i] = v`) are held to its item type, and `splice` inserting, a combining write of an item and a write of its `length` are refused; `for...of` gives the item type; a record's fields are read and written by their types, an integer field's arithmetic trapping as a typed name's does; and the escape rule holds: a typed array or record never reaches an untyped parameter, an untyped function's argument or result, a method or a property of an unknown value, an untyped array or object written out, an untyped local whose values disagree, a pattern's untyped names (when its parts can change), or a callback over its items (when they can change). An item read `xs[i]` of an array of arrays or records is refused, since its value would be unknown and changeable. Classes: a class is typed when a type names it, it declares a field (`balance: i64 = 0;`, whose value is a literal of its type, cut from the tree the rules judge and run by node as JavaScript's own class field), or a method or its constructor is typed, and so is every class it extends or that extends it. A typed class's `this` has its type in its methods and constructor, `new C(...)` is held to its constructor's parameters and gives a `C` (a subclass's instance fits a parent's place, invariant inside arrays), its fields are read and written by their declared types (an undeclared one is refused), and its methods are called on a known receiver, held to their parameters, never taken as values when typed. On a value of no known type, a write or a call of a name that a typed class declares as a member is refused (the by-name rules). js-x86 refuses a class's declared field until it compiles one. js-x86 compiles each trap (x86/roc/TypedLowering.roc): it throws the Error checked mode throws, its message word for word, so a `catch` sees what it sees under node.

### Type aliases

`type Point = { x: number, y: number };` names a type, and the name may stand anywhere a type is written: a parameter, a result, a `let` or a `const`, a record's field, an array's items (`Point[]`), another alias's definition and a class's declared field. **An alias is exactly its definition,** structural, with no new nominal type: `Point` and `{ x: number, y: number }` are one type, and a refusal spells the definition. **Aliases are hoisted:** the tokens are scanned for every alias before any statement is read, so a type may name an alias declared before or after it in the file. Strip and checked modes delete the declaration whole, its lines kept, so a program with no alias is untouched (`type Name =` on one line is never JavaScript). Each refusal names its fix: an alias declared twice (`` a second alias `Point`: an alias is declared once: rename this one, or delete it ``), one that names a type that is neither an alias nor a class of the program, one that names itself, directly or through other aliases, one named as a builtin type (`number`, `i32`, ...) or as a class, one with no `;` after its type, and one that isn't at the top level. `kava/tests/aliases.kava` uses aliases in every place; `kava/tests/refused/alias-*.kava` holds each refusal.

### Where the pass runs

The pass is `roc/KavaTyping.roc`, a sibling of `roc/KavaOwnership.roc`, on the same tree: the subset's parse of the program with its annotations blanked out, each byte where it was. The reader adds the types to the facts it already hands the ownership rules: each typed parameter, result, `let` and `const`, by its line and column. `KavaProgram.read` runs the pass after the ownership rules, so every mode (strip, checked, counted, and js-x86's `kava`) refuses the same programs with the same words. Its refusals read as the other rules' do:

    kava: type: `total` is number, and `sumTo`'s result is i32 (line 20, column 3)

### What has a type

Each expression has a **known** type or is **unknown**. The types are the grammar's (`number`, `i32`, `i64`, `string`, `boolean`, `bigint`, a class, `T[]`, `{ a: T, ... }`, `Map<K, V>` and `Set<T>` of string or integer keys), plus two the pass uses internally: `nothing`, the item type of an empty `[]`, which fits any `T[]`, and `undefined`, which fits no type.

**`i32`, `i64` and `number` are three types, and only an exact conversion is implicit.** An `i32` widens to an `i64` and to a `number` wherever one is expected, since every `i32` is both. An `i64` crosses to a `number`, and a `number` to an integer, only by a named conversion (below), since each could change the value. LANGUAGE.md, section 2.1, has the rule and the campfire port that motivated it.

The known types come from these rules alone:

- **Integer literals take their type from their context,** as Roc's do: the typed place they go to (`let n: i64 = 5`, an argument, a `return`), or the other side of an operator or a comparison (`i + 1` with `i` an `i32` makes the `1` an `i32`). A literal out of range for that type is refused: `let n: i32 = 3000000000` is refused, not wrapped. A literal that nothing typed gives a context to is a plain JavaScript number, and it fits no typed place by itself. Literals with a fraction or an exponent are `number`.
- **Other literals:** a string or a template literal is `string`, `true` and `false` are `boolean`, `5n` is `bigint`, and the globals `Infinity` and `NaN` are `number`, as a literal with a fraction is.
- **Typed names:** a typed parameter, `let` or `const` has its type wherever it is read, closures included.
- **Untyped locals:** a `let` or `const` with no type, in a function the pass can see whole, has the type that every value assigned to it agrees on, anywhere in the program (its initializer, each `=`, `+=`, `++`, in closures too). An integer literal agrees with any integer type, as it would in that place: `let total = 0; ... total += i;` with `i` an `i32` makes `total` an `i32`. Any two other types disagree, `i32` and `number` among them, and a local whose values disagree is unknown. A local initialized with `[]` has the item type its stores agree on (`push`, `xs[i] = v`), and is unknown if it is ever handed anywhere but a typed place or a `return`.
- **Untyped parameters** are unknown, always.
- **Calls:** a call of a declared function with a result type has that type; any other call is unknown. `new C(...)` is the class `C`.
- **Operators** are below, under "Numbers".
- **Reads:** a field of a record type has its field's type; a declared field of a class has its declared type; any other property is unknown. `.length` of a string or an array is `i64`. An item read `xs[i]` of a typed array of scalars at an integer index has the item type, and traps outside the array (checked mode's `$kava_item`, js-x86's test before the read; LANGUAGE.md, section 2.6); of an array of arrays or records it is refused, and at an index of no integer type it is unknown. A `for (const x of xs)` gives `x` the type `T`.
- **Builtins** with a known result, a table beside the cost table: `String(...)`, `x.toString()`, `s.slice(...)`, `s.charAt(...)`, `s.toUpperCase()` and `xs.join(...)` are `string`; `Number(...)`, `parseInt(...)`, `Math` on numbers, and `s.charCodeAt(...)`, are `number`, but `Math.min`, `Math.max`, `Math.abs` and the roundings of integers keep their type (LANGUAGE.md, section 2.5); `s.indexOf(...)` and `xs.indexOf(...)` are `i64`; `xs.includes(...)`, `s.startsWith(...)` and `Array.isArray(...)` are `boolean`; `xs.slice(...)` of `T[]` is `T[]`. `JSON.parse(...)`, an untyped Map's `get`, `xs.pop()` and anything not in the table are unknown.

### Numbers

`i32` is a whole number from -2^31 to 2^31 - 1. `i64` is a safe integer, from -(2^53 - 1) to 2^53 - 1: a number can't hold every integer past that exactly, so checked mode's `$kava_is_i64` becomes `Number.isSafeInteger`. `number` is any JavaScript number.

**Arithmetic stays within one type, after an exact widening.** `+`, `-`, `*` and unary `-` take two values of one type and give that type: `i32 + i32` is `i32`, `number * number` is `number`. An `i32` beside an `i64` or a `number` widens to it first. An `i64` beside a `number` is refused, wherever it stands, typed place or not:

    kava: type: `a + b` adds i64 and number, and an i64 can exceed 2^53, where a number may round it: convert one (`toNumber(a)`) (line 6, column 13)

`+` with a `string` on either side is a string's concatenation, not arithmetic, and takes any type on the other side.

- **`/`** is `number` on two `number`s, and on two `i32`s, as in JavaScript. On two `i64`s it is refused, since its answer is a fraction: write `Math.floor(a / b)` on numbers, or **`divTrunc(a, b)`**, an integer's division rounded toward zero, as Roc's `//` is (`Num.div_trunc`). It traps when `b` is 0.
- **`%`** keeps its type, as Roc's `%` (`Num.rem`) does: `i32 % i32` is `i32`, and an integer `%` traps when its right side is 0 (JavaScript would give `NaN`). On numbers it is `number`.
- **`**`** is `number` on two `number`s and on two `i32`s, and refused on `i64`s for now: an integer power needs both the overflow trap and a negative exponent's, which can come with range proofs.
- **The bitwise operators** `|`, `&`, `^`, `~`, `<<` and `>>` take `i32`s and give an `i32`. They are refused on a `number` or an `i64`, whose bits JavaScript would cut to 32 silently. They never trap: their answer is always in range, and `<<` wraps as Roc's `Num.shift_left_by` does.
- **`>>>`** on an `i32` gives an `i64` (from 0 to 2^32 - 1), the one operator whose answer is of another type, since no `i32` holds it.
- **Comparisons** (`<`, `<=`, `===`, ...) take two values of one type and give `boolean`; two different known number types are refused, as arithmetic is.

**Overflow traps,** as in Roc. An `i32` result past its range, and an `i64` result past ±(2^53 - 1), stop the program: the checked build throws a named error (`kava: i32 overflow: a + b (sum.kava, line 4)`), and js-x86's code traps (a `jo` after the add, and a test of the 53-bit range for an `i64`). The test for `i64` is exact: two safe integers whose true sum or product is past 2^53 - 1 give a double past it too, since rounding keeps order and 2^53 - 1 is a double. **This isn't a guard standing in for a proof.** The principles refuse a run-time check in place of a proof that a value has its type; here the proof is made (every `i32` is an `i32`), and the trap is what `+` on two `i32`s means, as it is in Roc: the operation is defined to stop when its true answer has no `i32`. Range proofs, when they come, only take a trap out where the answer is proved in range. Strip mode, which only feeds node, writes the plain operators, so a program that would trap prints node's own answer there; the checked build is the oracle's record of the trap.

So **`i++` on an `i32` is an `i32`**, which traps past 2^31 - 1.

**Conversions are named calls:** `toI32(x)`, `toI64(x)` and `toNumber(x)` each take a value of any of the three types and give the type they name. `toNumber` of an integer, and `toI64` of an `i32`, always hold; `toI32` of an `i64` or a `number`, and `toI64` of a `number`, trap when the value is not a whole number in the target's range, as Roc's `Num.to_i32` would refuse a value it can't hold. `divTrunc` and the three conversions are kava's names: a program may not declare them, and strip mode writes each as the plain JavaScript it stands for (`Math.trunc(a / b)`, and the value itself).

### What is proved, and where

A value **fits** a type when its known type is that type (or is `nothing` where an array is wanted, or is an integer literal in the type's range). An unknown value fits no type: **an untyped value never reaches a typed place**, and nothing is checked at run time in its place.

- **A typed parameter:** each argument at every call of the function by its name. A function with a typed parameter is called only by its name (or a method by a receiver whose class is known): taking it as a value (`xs.map(f)`, `const g = f`) is refused, since its calls couldn't be proved.
- **A typed `let` or `const`:** its initializer, and every later assignment to it, anywhere. `x += e` and `x++` are assignments of `x + e` and `x + 1`, held to the rules above.
- **A typed result:** every `return e`, and the end of the body if it can be reached (`undefined`, which fits no type).
- **A record type** `{ a: T, b: U }`: a value of exactly those fields, each fitting its type. An object literal is checked field by field; a value of another record type fits only if its type is the same record, field for field. A read of a field it lacks, or a write of one, is refused.
- **An array type** `T[]`: an array literal, each item fitting `T`; and every store into a value of that type, `xs.push(v)`, `xs[i] = v`, `xs.unshift(v)`, each `v` fitting `T`. A value of another array type fits only if its item type is the same.
- **A class type** `C`: a value of class `C` or of a class that extends it, from `new`, a typed name or a typed result. Inside a method, `this` is its class.

### The boundary with untyped code

As built, a literal's or a builtin's type (`"a"`, `1.5`, `s.length`) fits a place of its type, but arithmetic on such values alone, with no declared type among them, is JavaScript's own and held to nothing, so untyped code compiles as it does today: `s.length / 2` is refused only where `s` is declared. A local whose values are integer literals alone (`let i = 0; i++`) fits no typed place, since nothing gives its literals a type; write `let i: i32 = 0`. The tree doesn't tell `1.0` from `1`, so a whole literal written with a fraction is an integer literal.

The principles say an annotation is strict and untyped code compiles as it does today. Both hold only if a value the proof covers can't be changed by code the proof doesn't see. So:

- **An untyped value reaching a typed place is refused**, naming why it's unknown:

      kava: type: `n` has no known type (it is a parameter with no type), and `post`'s parameter `amount` is i32 (line 35, column 15)
      kava: type: `load(path)` has no known type (`load` has no result type), and `rows` is number[] (line 8, column 21)
      kava: type: `count` has no known type (it is assigned i32 at line 3 and string at line 5), and `limit` is i32 (line 9, column 7)

- **A typed value of a type that can change (an array, a record, a class) never reaches an untyped place:** an untyped parameter, a property of an unknown value, an untyped function's argument. Numbers, strings, booleans and bigints are never changed in place, so they go anywhere.

      kava: type: `xs` is number[], and `show`'s parameter `v` has no type, so untyped code could change it (line 12, column 8)

- **By name, conservatively:** a property write on an unknown value (`o.count = v`) is refused when any class declares a typed field of that name, and a method call on an unknown value (`o.post(v)`) when any class has a method of that name with a typed parameter, since either could reach an instance the proof covers:

      kava: type: `o.post(...)`: `o` has no known type, and `Ledger.post` has a typed parameter (line 14, column 3)

`console.log` and the other builtins of the cost table only read their arguments, so a typed value may be given to them.

### What TypeScript does differently

TypeScript has one number type, `number`, so it has no `i32` or `i64`, no overflow and no integer division; here the three are apart, an integer's arithmetic stays in its type and traps past its range, and a literal takes its type from where it goes, as in Roc. Its `any` (an untyped parameter, `JSON.parse`) fits every type silently; here an unknown value fits none. Its arrays and records are covariant (a `Dog[]` is accepted where an `Animal[]` is wanted, and a `Cat` pushed through the `Animal[]` breaks it), which is unsound under writes; here they are invariant, but for a fresh literal. It checks that a literal has no extra fields only when the literal is fresh; here a record type has exactly its fields always. It infers an untyped `let` from its initializer alone and errors at a later assignment of another type; here an untyped `let` stays legal JavaScript, takes the type its values agree on, and is unknown when they disagree. And `xs[i]` is `T` to it, `undefined` past the end (unless `noUncheckedIndexedAccess`); here it is `T` too, and a read outside the array traps.

### own, lent, inout and classes

The holds and the types are separate facts on one parameter, and each pass proves its own: `own xs: number[]` is an argument that fits `number[]` and is handed over. A hand-over doesn't change a type. An `inout xs: number[]` is changed in place by the callee, which is why array types are invariant: the callee's pushes are checked against `number[]`, and the caller's variable must be exactly that. A `lent xs: number[]` is read only, and keeps invariance too, for one rule.

A class's fields are typed by declaration: `balance: number = 0;` among its members, as a ghost field is typed (`ghost total: number = 0;`), blanked out for the subset's parser and written as `this.balance = 0` at the constructor's start. A field with no declaration is unknown. A declared field's every write (`this.balance += amount`, `ledger.balance = v` on a known `Ledger`) is checked as a typed `let`'s.

### What becomes of checked mode's run-time checks

They stay, as the oracle's second check. A checked build writes each typed result's and `let`'s guard, and each typed parameter's at the calls from untyped code alone (LANGUAGE.md, section 2.13), and runs them under node; but every program that reaches checked mode has passed the static pass, so a guard that fires is a bug in the pass, and `kava/programs.shale` holds that no accepted program's checked run prints `kava: type ... failed`. The compiler relies on none of them. The overflow traps are not among these guards: they are the operators' meaning, in every build but strip.

### What reaches js-x86

**The traps:** `KavaProgram.Read`'s `traps` (roc/KavaFacts.roc) carries each trap the pass found, by its place, with the messages checked mode throws there, beside `Found`, and js-x86 checks each operation's answer after it as the header of x86/roc/TypedLowering.roc says: an `i32` by `movsxd` and a compare, an `i64` by its distance from -(2^53 - 1), a zero divisor before `%` and `divTrunc`, a conversion's value whole and in range, each failing test a jump to a throw of `new Error(message)`. An `Integer` already within its type's range is tested not at all, and one tested is narrowed to its type's range. `js-x86 kava file=<name>` names the file the messages give.

**The entry kinds:** js-x86 reads the proved types ("What the type rules hand on", below) and starts a typed parameter's slot in its kind (an `i32` as an `Integer` of that range, a `number[]` as an array of numbers) where an untyped one starts as a `Value` and learns its kind by a guard. It is sound because the pass proves every call: a typed function is called only by its name, so no call reaches it with a value the facts don't describe.

### What the type rules hand on

`KavaProgram.Read`'s `typing` (`KavaTypingProved.Proved`) carries what the judging walk proved, for the compilers (wasm, which compiles only typed KavaScript, and js-x86's kinds and guards), so neither derives a type again. Each table holds a proved type (`KavaTypes.Shape`, which kava's package exposes) or nothing: **a place that is absent has no proved type**, and is unknown. A program with no type and no conversion isn't walked, and its tables are empty.

| Field | Key | Holds |
|---|---|---|
| `bindings : Dict(Ast.Where, KavaTypes.Shape)` | a `let`'s, a `const`'s or a `for...of` item's name, as the tree places it; a typed parameter's name token | the declared type, or the one an untyped local's values agree on (`let total = 0; total += i` with `i` an `i32` is an `i32`); a literal's or a builtin's type counts (`let s = "a"` is a string). An untyped parameter, a pattern's names and a local whose values disagree are absent. |
| `expressions : Dict(KavaTypingProved.Site, KavaTypes.Shape)` | `{ node, at }`, the place the js bytecode carries: `Binary` at an operator's `Binary(op, at)` (a compound assignment's too, at its target's start); `Unary` at `Unary(op, at)`; `Step`, a `++` or `--`, at its update's `step.at` (its target's start, postfix); `Call` at a call's `(`, as `Call`, `CallMethod` and the conversions carry it; `Member` at a property read's `.`, `GetProperty(key, at)`; `Index` at an item read's `[`, `GetIndex(at)`; `ArrayLit` at an array literal's `[`, the tree's `ArrayLit(items, at)`, kept only where the literal goes to a typed place that keeps it (a declaration, an argument, a `return`, a `?:` arm, an item, a field; not a Set's source or a spread's source, which only read its items); `Rest` at a typed destructuring rest's name (`const [a, ...rest] = cells`), the copy it makes | the operation's type: a comparison's `boolean`, a `.length`'s `i64`, an item read's item type (a `boolean[]`'s `boolean`), a typed literal's array type (so a backend makes it in that type's layout; one of agreed items with no typed place is absent, as it may reach untyped code), a call of a function with a result type its result, an operator's type with its literals given theirs by context. The node is in the key because two nodes can start at one place. |
| `signatures : Dict(Ast.Where, KavaTypingProved.Signature)` | every function the walk meets (a declaration, an expression, an arrow, a method, a constructor), by its definition's `at` | `{ name, parameters, result }`, each parameter by the name it binds, in order, each type a `Proof`: `Proved(shape)` or `Unknown`, so an untyped function has a signature whose types are all `Unknown`. A typed class's `this` is `Proved` its class. |

A scalar or object literal has no place of its own: `PushNumber`, `MakeArray` and `NewObject` carry none, and an object literal none in the tree; an array literal has its `[` in the tree, which `ArrayLit` sites use. A literal's type is the place it goes to: the binding it starts, the parameter or result it is held to, or the operator whose other side gives it its type (`i + 1` with `i` an `i32` is a `Binary` of `i32`). The tables are kept by the judging walk alone (`KavaTypingSweep.with_expression`, `with_declared`), an insert per node, so they cost the pass nothing past linear (`kava/compile_scaling.shale`). `KavaProgram.roc`'s expects hold the contract on a small program.

## The tests

`kava/programs.shale` holds strip and checked to the identity on every program of `js/tests/` and `x86/tests/`, and counted mode to printing under node what each of them prints; each `.kava` program of `kava/tests/` in strip and checked modes to its `.strip.out` and `.checked.out` under node, and in counted mode to its `.checked.out`; each of `kava/tests/refused/` to the refusal its first line names, in all three modes; each of `kava/tests/drafts/`, a program using an annotation refused until enforced (the contracts' and the violations' programs), to its refusal the same way, and through the drafts harness, in strip and checked modes, to its `.strip.out` and `.checked.out` under node; and each program of `kava/tests/cost/` to the cost runner's report in its `.cost.out`: the sketch's good `dedupe` holds, its cliff fails with the message above, `composed.kava` shows costs composing through calls, and `calls.kava` holds claims the static check proves through calls and counted loops. Each static cost rule and each refused spelling has a program in `kava/tests/refused/` (`cost-*.kava`, `unenforced-cost-*.kava`).

**wasm's programs, typed.** WebAssembly compiles only typed KavaScript (LANGUAGE.md, "Targets"), so each program `wasm/programs.shale` holds in `wasm/tests/` has a typed port of the same name in `kava/tests/wasm/`, made by following kava's refusals. `kava/wasm_ports.shale` (which `kava/programs.shale` runs) holds each, in checked and strip modes, to what node prints running the original, with every parameter typed and no guard fired, and fails an original with no port. A port's header says where the types made it differ from the original: an item read of an array of arrays or records goes through a walk helper until range proofs come, ToInt32 is written out by hand (`wrap` in bitwise.kava) since no conversion wraps, and a floor of integers is a number's, since kava has `divTrunc` alone.
**A stopgap library.** kava/lib/math.kava is KavaScript's own sin, cos, tan, atan2, exp and pow, so a scene computes the same digits under node and in wasm; until kava has modules, a scene's check puts its text in front of the scene's (canvas/campfire/kava_check.shale), and strip mode writes it as a script for the JavaScript side (canvas/campfire/math_js.shale). kava/lib/font.kava, a polygon font for text drawn in a scene, is placed the same way (canvas/font/kava_check.shale, canvas/font/font_js.shale). The scenes' shared code is libraries beside them, one a concern: vec.kava, ease.kava, hash.kava, rig.kava, mesh.kava, view.kava, sky.kava, raster.kava, and digest.kava for the checks alone. Each scene program's files, in order, are its manifest (canvas/campfire/*.program, canvas/corner/*.program), which every script that puts the program together reads through the prelude's `program_pieces`; a page's "Read the KavaScript" view lists the same files. kava/lib/scene.kava, the shared library before the split, is a pointer to these.

## The compiler's own cost

`kava/compile_scaling.shale` holds kava itself, at compile time, to how its cost grows: a pass that walks the tree up and down carelessly (a lookup that scans a growing list, a subtree walked again inside a loop) is quadratic in some way a program grows, and this is where that shows. Its kernels, `kava/tests/compile/`, are small typed programs of one kind each (a ledger's rules, a vector routine, nested loops, a long sum, a chain of untyped locals, a pipeline of calls, a record of many fields, owned strings handed over on branches, claimed functions with their generators, one class of many typed methods, many small classes), each with a size knob, `//@ repeat` blocks the script writes n times. Each is written at n, 2n, 4n and 8n, must be accepted, and is counted by valgrind (`--tool=cachegrind`, every instruction `kava checked` runs, exact, so a count doesn't move with the box's load), less the binary's count on an empty program. Each doubling's ratio must stay at or under the kernel's `//@ bound` (2.15 for linear). Each kernel's header says which walk it stresses and why that walk would go quadratic. A kernel past its bound today carries a `//@ known R: why` line: it prints as KNOWN every run, a ratio past R fails, and a ratio back within the bound fails too, until the line comes out, so a known failure only tightens. It is the gate's own tier, `shale quality_assurance/run_compile_scaling_gates.shale`, run before any merge that touches kava/.

    shale kava/compile_scaling.shale              # every kernel
    shale kava/compile_scaling.shale only=locals  # one

What the tier and its lint have found so far, and what became of each, is in `QUADRATIC.md` at the repository's root.
