# kava: KavaScript's front end

The code here was written by AI coding agents (Claude), with human supervision.

KavaScript (a code name: K comes after J) is the JavaScript subset that `js/` interprets, with additions that are all optional: every program the subset accepts is a KavaScript program, unchanged, and every KavaScript program transpiles to JavaScript, so node is its oracle and gives its benchmarks. Its files are `.kava`; a `.js` file is taken as it is. This folder is its front end: it reads the additions and writes JavaScript in three modes, checks `cost` claims by counting under node, and touches neither the VM nor js-x86's lowering. It is also a Roc package (`roc/main.roc`): js-x86 reads a `.kava` program through `KavaProgram.read` (`js-x86 kava "<program>"`), the same reader, rules and tree kava's own command uses, and compiles the subset's tree of its text with the additions blanked out, so the facts arrive by line and column.

    shale kava/kava.shale file=kava/tests/dedupe.kava mode=strip
    shale kava/kava.shale file=kava/tests/dedupe.kava mode=checked out=build:kava/dedupe.js
    shale kava/kava.shale file=kava/tests/cost/cliff.kava mode=counted
    shale kava/cost.shale file=kava/tests/cost/cliff.kava   # its cost claims, checked
    shale kava/programs.shale          # the tier check.shale runs

## The principles

- **Stripping is only for node.** Strip mode feeds node, as the oracle and for benchmarks, and is never on the compiler's path. The compiler is to read `.kava` itself and carry every annotation forward as a fact for its lowering: ownership, types, cost claims, ghosts and contracts. Facts the program states are never thrown away and inferred again.
- **An annotation is strict.** The compiler proves an annotation or refuses the program, naming why. Nothing is advisory, and no annotation falls back to a guard at run time. Checked mode still runs its checks under node, because that is the oracle's job.
- **Strictness is local and deep.** Each annotation makes the compiler stricter at once, along every path its value takes: no silent slow path, no generic fallback, no hidden copy. Code with no annotation compiles as it does today.
- **A desugaring is a first form.** Checked mode writes `requires` as a throw and `own` as a poisoned variable. Any of these may move down into the bytecode, the lowering or the runtime when the code shows that is better.
- **An addition is refused until it is enforced.** Syntax without its enforcement is a half-written feature, so an addition whose proof isn't built refuses the program in every mode (strip, checked, counted, and js-x86's `kava`), naming it: `kava: \`requires\` isn't enforced yet, so a program can't use it (line 12, column 5)` (`roc/KavaRules.roc`'s `enforced_only`, run last in `KavaProgram.read`). The additions table says which are enforced. A refused addition's reading and its checked mode's code stay, for the lane that builds its enforcement: `kava/tests/drafts/` holds the programs that use them, each refused, and the drafts harness (`roc/KavaDrafts.roc`, which nothing but `kava/programs.shale` runs) writes their checked builds for node, so that code is tested and can't rot.
- **Plain JavaScript is KavaScript without annotations.** There is no boundary between the two: the whole program compiles as one. An owned value goes to a parameter with no annotation only by an explicit hand-over (`own` at the call).

## The additions

Each stands where today's JavaScript has a syntax error, or where TypeScript writes a type, so no JavaScript program changes meaning. `roc/KavaReader.roc`'s header has the grammar, and `roc/KavaTypes.roc`'s the types'.

| Addition | Where it goes | Status |
|---|---|---|
| `requires e`, `ensures e` (with `result` and `old(x)`) | between a function's parameters (and its result's type) and its body, for a declaration, an expression, a method or an arrow | refused until enforced (`old(x)` is read only inside an `ensures`) |
| `cost O(...) [where n = e, ...]` on a function | there too | enforced: the static check (`roc/KavaCostCheck.roc`) and the runner (`kava/cost.shale`); a claim with no `size` generator is refused, since nothing would measure it |
| `cost O(...)` after a loop's head | before its block | refused until enforced |
| `size name(n) { ... }` | where a statement goes, at the top level: the generator of `name`'s arguments at size `n`, returned as an array (`return [xs]`) | enforced, with its claim |
| `invariant e` | after a `while`'s or a `for`'s head, before its block; `invariant e;` among a class's members, holding after its constructor and each method that isn't static | refused until enforced |
| `ghost let x = e;`, `ghost <statement>`, `ghost { ... }`, a class's `ghost f = e;` | where a statement or a member goes | enforced (`roc/KavaRules.roc`) |
| `: T` (`number`, `i32`, `i64`, `string`, `boolean`, `bigint`, a class, `T[]`, `{ a: T, ... }`) | after a parameter, after the parameters (the result), after a `let`'s or a `const`'s name, after a ghost field's name | refused until enforced ("The type rules" below is the design) |
| `own`, `lent`, `inout` | before a parameter, and before a call's argument: `push(own a, 4)`, `total(lent xs)`, `grow(inout xs)` | enforced (`roc/KavaOwnership.roc`) |
| `own let`, `own const` | a declaration of one name, an owned value: `own let s = ""` | enforced, and its appends compiled in place by js-x86 |

## The three modes

**`strip`** takes every addition out. The reader edits the program's own bytes (`roc/Edits.roc`), so a program with no additions comes out byte for byte the same, and every line keeps its number. The stripped text is then read by the subset's own parser, so whatever isn't an addition is held to the subset.

**`checked`** writes the checks in, each on the line it guards, and the functions they call after the program (`roc/KavaChecks.roc`). Each failure throws an Error whose message names the clause, the file and the line: `kava: requires amount > 0 failed (violations.kava, line 13)`.

- `requires`, a typed parameter, a `lent` parameter and each `old(x)` (saved in a local) are checked at the function's entry.
- Each `return e` becomes `{ const result = e; <the result's type, each ensures, the class's invariants> return result; }`, and the end of a body the same with `undefined`.
- A loop's invariant is checked at the head of every pass.
- Ghosts are ordinary code (strip mode deletes them).
- `own a` hands `a`'s value over and leaves a poison in `a`, which throws at any use, and every later read of `a` is checked; so does a hand-over of an owned value by assignment (`const t = s`), and an `own const` is written as a `let` so the poison can land. `lent` passes a view whose every write throws. `inout` writes nothing: its rules are all static.

**`counted`** is the checked build with a counter of the program's work written in (`roc/KavaCost.roc`, whose header and cost table say what counts): every trip of an ordinary loop counts one, every call of a builtin the table names counts its cost at run time (`includes`, `indexOf`, `lastIndexOf`, `shift`, `join`, `map`, `filter`, `forEach` and `reduce` the receiver's length; `unshift` and `splice` that and their arguments; `concat` the receiver's and every argument's length; `slice` its result's; a Map's or a Set's `get`, `set`, `has`, `add` and `delete` one), a spread `...v` counts `v`'s length, and a string grown by name (`s += e` as a statement, `s = s + e`) counts `s`'s length. A function with a `cost` clause is framed, its entry to its every way out, so its count holds every call it makes, a helper's with no claim included; a helper with its own claim is measured on its own as well. Ghosts and clauses count nothing. A counted build prints what its checked build prints; only an error that quotes a counted expression reads differently.

## Checking a cost claim

`kava/cost.shale` writes the program in counted mode and runs it under node, which, after the program's top level, calls each costed function on its `size` generator's arguments at n, 2n, 4n and 8n (`base=`, a power of two, 1024 unset) and prints its counts. The generator stands beside its function, takes the size, and returns the arguments; the claim's `where n = ...` is evaluated at the function's entry, and must give back the size asked for:

    function dedupe(xs: string[]): string[] cost O(n) where n = xs.length { ... }

    size dedupe(n) {
      const xs = [];
      for (let i = 0; i < n; i++) xs.push("w" + Math.floor(i / 2));
      return [xs];
    }

A claim is an upper bound: each doubling's ratio of counts must stay at or under its class's ratio (O(1) 1, O(log n) (k+1)/k, O(n) 2, O(n log n) 2(k+1)/k, O(n^2) 4, from m = 2^k) times 1 + 1/(2K), K the log of the last doubling's size; the runner's header says why that tolerance lets no class pass for the next one up. A claim that fails names the site whose count grows fastest:

    FAIL dedupe (cliff.kava, line 4): the counts grow faster than O(n) where n = xs.length
      n = 1024, 2048, 4096, 8192
      counts 263168, 1050624, 4198400, 16785408: ratio 3.99, 4.00, 4.00 a doubling; O(n) allows at most 2.08
      the cliff: line 7, `includes` inside the loop at line 6, counts 262144, 1048576, 4194304, 16777216: ratio 4.00, 4.00, 4.00 a doubling

A claim the runner can't measure fails, saying why (no generator, no name, another class, a loop's claim). That check is empirical. **The static one** (`roc/KavaCostCheck.roc`) comes first, in strip and checked modes, before anything runs, and reads the same table; its first slice is a deliberately simple rule. In a function whose claim is O(n) or O(1), a call of a builtin whose cost is its receiver's length (`includes`, `indexOf`, `shift`, `splice`, `concat`, `join`, `map` and the like) is refused inside any loop of that function, unless the receiver is a string or an array written out in place:

    kava: cost: the loop at line 6 runs n times and `out.includes` at line 7 costs O(out.length) each time, so the loop can be O(n^2), not the declared O(n) (line 7, column 14)

Claims of O(log n), O(n log n) and O(n^2) aren't checked statically yet, nor what a called function costs; the runner judges those. Counted mode skips the static check, so the runner still measures a claim it refuses, as a second opinion, and prints the refusal first as `FAIL statically (<file>): ...`.

**The static rules** refuse a program before it is written. `roc/KavaRules.roc` refuses ordinary code that names a ghost or declares a ghost's name, a ghost that writes ordinary state, and a hand-over of a plain `const`. **The ownership rules** (`roc/KavaOwnership.roc`, whose header has them whole) are Swift's and Hylo's mutable value semantics, with no lifetimes, and run on the subset's parse of the program with its additions blanked out, every byte where it was, so the reader's facts land on the tree by line and column. A use of an owned value is a lend (a property or item read, a method that can't give the value back, an operator whose answer is new, a test, console.log, `lent`, and its own append, `s = s + e` or `s += e`), a hand-over (`let t = s`, `return s`, `[s]`, `o.k = s`, `own s`, a closure's capture), after which the variable is **spent**, or a refusal: `` `s` is owned, and this use would share it ``. A spent variable's use is refused on every path, the paths joined at an `if`'s merge, a loop's head, a `switch` and a `catch`: `` `xs` may be spent here: it was handed over at line 5 on a way that reaches here ``. An `inout` parameter is lent for change: changed in place, never given a new value (node wouldn't carry it back), handed over, shared or captured; an `inout a` argument is used nowhere else in its call. A call of a function the program declares is held to its parameters' holds. In counted mode an owned append is charged nothing past its loop's trip, since it appends in place, O(1) amortized: kava/tests/cost/owned.kava's owned builder holds O(n), and the same code on a plain string fails as the cliff.

## The type rules

**This section is a design, not yet code.** Today a type is checked only at run time, by checked mode under node. The rules below are what a static type pass is to prove before anything is written, so that a `: T` the compiler can't prove refuses the program. Each rule marked **(Q*n*)** is a choice Steve is asked to make; the list is at the end.

### Where the pass runs

The pass is `roc/KavaTyping.roc`, a sibling of `roc/KavaOwnership.roc`, on the same tree: the subset's parse of the program with its additions blanked out, each byte where it was. The reader adds the types to the facts it already hands the ownership rules: each typed parameter, result, `let` and `const`, by its line and column. `KavaProgram.read` runs the pass after the ownership rules, so every mode (strip, checked, counted, and js-x86's `kava`) refuses the same programs with the same words. Its refusals read as the other rules' do:

    kava: type: `total` is number, and `sumTo`'s result is i32 (line 20, column 3)

### What has a type

Each expression has a **known** type or is **unknown**. The types are the grammar's (`number`, `i32`, `i64`, `string`, `boolean`, `bigint`, a class, `T[]`, `{ a: T, ... }`), plus two the pass uses internally: `nothing`, the item type of an empty `[]`, which fits any `T[]`, and `undefined`, which fits no type.

The known types come from these rules alone:

- **Literals:** an integer literal from -2^31 to 2^31 - 1 is `i32`; any other integer literal up to 2^53 - 1 in size is `i64`; any other number literal is `number`. A string or a template literal is `string`, `true` and `false` are `boolean`, and `5n` is `bigint`.
- **Typed names:** a typed parameter, `let` or `const` has its type wherever it is read, closures included.
- **Untyped locals (Q2):** a `let` or `const` with no type, in a function the pass can see whole, has the join of every value assigned to it anywhere in the program (its initializer, each `=`, `+=`, `++`, in closures too). The join is the wider of two types where one fits the other (`i32` then `i64` then `number`) and unknown otherwise (`number` and `string`). So `let total = 0; ... total += i;` is `number`, and `let n = 0; n = "x";` is unknown. A local initialized with `[]` has the join of every item stored through it (`push`, `xs[i] = v`), and is unknown if it is ever handed anywhere but a typed place or a `return`.
- **Untyped parameters** are unknown, always.
- **Calls:** a call of a declared function with a result type has that type; any other call is unknown (Q3). `new C(...)` is the class `C`.
- **Operators:** `+` is `string` if either side is a `string`, `number` if both are numbers of any kind, `bigint` if both are `bigint`, and unknown otherwise. `-`, `*`, `/`, `%` and `**` are `number` on numbers and `bigint` on two `bigint`s. **`|`, `&`, `^`, `~`, `<<` and `>>` are `i32` whatever they are given**, since JavaScript makes their answer a 32-bit integer; `>>>` is `i64`. Comparisons, `===`, `!==`, `!`, `in` and `instanceof` are `boolean`; `typeof` is `string`.
- **Reads:** a field of a record type has its field's type; a declared field of a class (Q8) has its declared type; any other property is unknown. `.length` of a string or an array is `i64`. An item read `xs[i]` of `T[]` is unknown (it may be `undefined`) (Q6); a `for (const x of xs)` gives `x` the type `T`.
- **Builtins** with a known result, a table beside the cost table: `String(...)`, `x.toString()`, `s.slice(...)`, `s.charAt(...)`, `s.toUpperCase()`, `xs.join(...)` are `string`; `Number(...)`, `parseInt(...)`, `Math.floor(...)` and the rest of `Math`, `s.charCodeAt(...)` are `number`; `s.indexOf(...)`, `xs.indexOf(...)` are `i64`; `xs.includes(...)`, `s.startsWith(...)`, `Array.isArray(...)` are `boolean`; `xs.slice(...)` of `T[]` is `T[]`. `JSON.parse(...)`, a Map's `get`, `xs.pop()` and anything not in the table are unknown.

### What is proved, and where

A value **fits** a type when its known type is that type, or `i32` where `i64` or `number` is wanted, or `i64` where `number` is wanted. An unknown value fits no type: **an untyped value never reaches a typed place**, and nothing is checked at run time in its place.

- **A typed parameter:** each argument at every call of the function by its name. A function with a typed parameter is called only by its name (or a method by a receiver whose class is known): taking it as a value (`xs.map(f)`, `const g = f`) is refused, since its calls couldn't be proved (Q10).
- **A typed `let` or `const`:** its initializer, and every later assignment to it, anywhere. `x += e` and `x++` are assignments of `x + e` and `x + 1`, so on an `i32` they give `number` and are refused (Q4).
- **A typed result:** every `return e`, and the end of the body if it can be reached (`undefined`, which fits no type).
- **A record type** `{ a: T, b: U }`: a value of exactly those fields, each fitting its type. An object literal is checked field by field; a value of another record type fits only if its type is the same record, field for field (Q7). A read of a field it lacks, or a write of one, is refused.
- **An array type** `T[]`: an array literal, each item fitting `T`; and every store into a value of that type, `xs.push(v)`, `xs[i] = v`, `xs.unshift(v)`, each `v` fitting `T`. A value of another array type fits only if its item type is the same (Q7): an `i32[]` is not a `number[]`, since a write through the `number[]` could store `0.5` into it.
- **A class type** `C`: a value of class `C` or of a class that extends it, from `new`, a typed name or a typed result. Inside a method, `this` is its class.

### The boundary with untyped code (Q1)

The principles say an annotation is strict and untyped code compiles as it does today. Both hold only if a value the proof covers can't be changed by code the proof doesn't see. So:

- **An untyped value reaching a typed place is refused**, naming why it's unknown:

      kava: type: `n` has no known type (it is a parameter with no type), and `post`'s parameter `amount` is i32 (line 35, column 15)
      kava: type: `load(path)` has no known type (`load` has no result type), and `rows` is number[] (line 8, column 21)
      kava: type: `count` has no known type (it is assigned number at line 3 and string at line 5), and `limit` is i32 (line 9, column 7)

- **A typed value of a type that can change (an array, a record, a class) never reaches an untyped place:** an untyped parameter, a property of an unknown value, an untyped function's argument. Numbers, strings, booleans and bigints are never changed in place, so they go anywhere.

      kava: type: `xs` is number[], and `show`'s parameter `v` has no type, so untyped code could change it (line 12, column 8)

- **By name, conservatively (Q9):** a property write on an unknown value (`o.count = v`) is refused when any class declares a typed field of that name, and a method call on an unknown value (`o.post(v)`) when any class has a method of that name with a typed parameter, since either could reach an instance the proof covers:

      kava: type: `o.post(...)`: `o` has no known type, and `Ledger.post` has a typed parameter (line 14, column 3)

`console.log` and the other builtins of the cost table only read their arguments, so a typed value may be given to them.

### i32 and i64 (Q4, Q5)

`i32` is a whole number from -2^31 to 2^31 - 1, and **`i64` is a safe integer**, from -(2^53 - 1) to 2^53 - 1 (Q5: today's checked mode admits up to 2^63, which a number can't hold exactly, and the check would become `Number.isSafeInteger`). The simplest strict rule is the one above: a literal in range, a typed name or result, `.length` and `indexOf` (`i64`), and the bitwise operators (`i32`). Arithmetic on two `i32`s is `number`: `a + b` may be past 2^31, `a / b` may be a fraction, `a % 0` is `NaN`. The way to an `i32` is JavaScript's own, `(a + b) | 0`, which wraps as Roc's and C's 32-bit additions do.

Range proofs are the later step this rule leaves room for: `i++` in a loop whose head is `i < xs.length` and whose body doesn't write `i` is an `i64`, and `xs[i]` there is a `T` (js-x86's lowering already proves both, for its bounds checks). They come in their own lane, each as a rule that adds a known type, never as a guard.

**What TypeScript does differently.** It has no `i32` or `i64`: every number is `number`. Its `any` (an untyped parameter, `JSON.parse`) fits every type silently; here it fits none. Its arrays and records are covariant (a `Dog[]` is accepted where an `Animal[]` is wanted, and a `Cat` pushed through the `Animal[]` breaks it), which is unsound under writes; here they are invariant, but a fresh literal. It checks that a literal has no extra fields only when the literal is fresh; here a record type has exactly its fields always. It infers an untyped `let` from its initializer alone and errors at a later assignment of another type; here an untyped `let` stays legal JavaScript and is unknown. And `xs[i]` is `T` to it (unless `noUncheckedIndexedAccess`); here it is unknown until proved in range.

### own, lent, inout and classes

The holds and the types are separate facts on one parameter, and each pass proves its own: `own xs: number[]` is an argument that fits `number[]` and is handed over. A hand-over doesn't change a type. An `inout xs: number[]` is changed in place by the callee, which is why array types are invariant: the callee's pushes are checked against `number[]`, and the caller's variable must be exactly that. A `lent xs: number[]` is read only, so a `lent` parameter could take an `i32[]` safely; the rule keeps invariance for it too, for one rule.

A class's fields are typed by declaration (Q8): `balance: number = 0;` among its members, as a ghost field is typed today (`ghost total: number = 0;`), blanked out for the subset's parser and written as `this.balance = 0` at the constructor's start. A field with no declaration is unknown. A declared field's every write (`this.balance += amount`, `ledger.balance = v` on a known `Ledger`) is checked as a typed `let`'s.

### What becomes of checked mode's run-time checks

They stay, as the oracle's second check. A checked build still writes each typed parameter's, result's and `let`'s guard, and runs it under node; but every program that reaches checked mode has passed the static pass, so a guard that fires is a bug in the pass. `kava/programs.shale` holds that: no accepted program's checked run prints `kava: type ... failed`. The compiler relies on none of them. `kava/tests/violations.kava`'s type cases, which exist to make those guards fire, become refused programs in `kava/tests/refused/`, each named by its refusal.

Some programs of `kava/tests/` are refused by these rules as written and change with the lane that brings them: `contracts.kava`'s `withdraw` (`account.balance - amount` is `number`, its result's field `i64`) and `sumTo` (`total` is `number`, its result `i32`), its `Counter` (`this.count` an undeclared field read into a `number` result), and `ghosts.kava`'s `ledger.post(i)` (an untyped loop counter, `number`, into `amount: i32`). Each gets the annotation or the `| 0` that proves it, and the change is the rule's example.

### What reaches js-x86

The proved types can reach js-x86 as facts beside the ownership rules' `Found`: a list of `{ place, shape }` for each typed parameter, by its function's start as the parser places it (the ownership facts' key). At a function's entry js-x86 then starts an `i32` parameter's slot as an `Integer` kind of that range, a `number[]` one as an array of numbers, and so on, where today it starts each as a `Value` and learns the kind by a guard; the lowering's `entered` slots (whole at entry) are the place it lands. It is cheap only because the pass proves every call: a typed function is called only by its name, so no call reaches it with a value the facts don't describe. The estimate is one lane of three or four commits after the checker (`Found` carries the shapes, the entry kinds are seeded, the remarks and facts goldens of a typed kernel show the guards gone), and none of it in the checker's lanes, so the checker is judged on its own.

### The cost, and what comes first

About two lanes, ten to fourteen commits:

1. **The facts and the core** (one lane): the reader's typed places into the facts; `KavaTyping.roc` with literals, operators, typed names, untyped locals' joins, the builtins table, and the checks at typed `let`s, assignments, results and direct calls; a refused test for each refusal above; the programs of `kava/tests/` annotated to pass; `violations.kava`'s type cases moved to refused tests; the held count of no fired guards.
2. **Records, arrays and classes** (the second lane): fresh literals and invariance, stores into `T[]`, the escape rule, declared class fields (a reader change), methods by a known receiver, the by-name rules, functions as values.

Then the js-x86 facts lane, and then range proofs. I'd build the core first because every later rule is a new way for an expression to be known, and the core is where "unknown fits nothing" is first held.

### The questions

Each is a yes or no, with the lean.

- **Q1.** Typed and untyped code exchange only numbers, strings, booleans and bigints: an untyped value never fits a typed place, and a typed array, record or instance never reaches an untyped one. *Lean: yes.*
- **Q2.** An untyped local's type is the join of every value assigned to it (not TypeScript's initializer alone). *Lean: yes.*
- **Q3.** A call of a function with no result type is unknown: no inference across functions. *Lean: yes.*
- **Q4.** Arithmetic is `number`; only the bitwise operators make an `i32`, so `i++` on an `i32` is refused until range proofs come. *Lean: yes.*
- **Q5.** `i64` means a safe integer (up to 2^53 - 1), and checked mode's `$kava_is_i64` becomes `Number.isSafeInteger`. *Lean: yes.*
- **Q6.** `xs[i]` is unknown until range proofs, and `for...of` is how a typed item is read. *Lean: yes.*
- **Q7.** Array and record types are invariant, but for a fresh literal. *Lean: yes.*
- **Q8.** A class's fields are typed by a declaration among its members (`balance: number = 0;`), a new addition, and an undeclared field is unknown. *Lean: yes.*
- **Q9.** The by-name rules for an unknown receiver (a typed field's name written, a typed method's name called) refuse rather than guard. *Lean: yes.*
- **Q10.** A function with a typed parameter can't be taken as a value until there are function types. *Lean: yes.*
- **Q11.** The pass refuses in every mode, `violations.kava`'s type cases become refused tests, and the guards stay as a held second check. *Lean: yes.*
- **Q12.** js-x86 gets the proved types in a lane of its own after the checker, not in the checker's lanes. *Lean: yes.*

## The tests

`kava/programs.shale` holds strip and checked to the identity on every program of `js/tests/` and `x86/tests/`, and counted mode to printing under node what each of them prints; each `.kava` program of `kava/tests/` in strip and checked modes to its `.strip.out` and `.checked.out` under node, and in counted mode to its `.checked.out`; each of `kava/tests/refused/` to the refusal its first line names, in all three modes; each of `kava/tests/drafts/`, a program using an addition refused until enforced (the contracts' and the violations' programs), to its refusal the same way, and through the drafts harness, in strip and checked modes, to its `.strip.out` and `.checked.out` under node; and each program of `kava/tests/cost/` to the cost runner's report in its `.cost.out`: the sketch's good `dedupe` holds, its cliff fails with the message above, and `composed.kava` shows costs composing through calls.
