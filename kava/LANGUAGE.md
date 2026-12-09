# Kava: the language

The code here was written by AI coding agents (Claude), with human supervision.

The language was called KavaScript; its name is now Kava, the Kava language. The code, the folders and most of these docs keep the old name until a sweep renames them.

This is the reference for Kava as a language. Its main readers are agents porting code into it, so it says what a program may write, what the compiler proves, and what each refusal asks for. How the front end works (its modes, its passes, its tests) is in [README.md](README.md). Where a rule here is built, it names a test that shows it. Test paths are under `kava/tests/`, and `refused/x.kava` means `kava/tests/refused/x.kava`, whose first line is the exact refusal.

## How to read this document

Every claim here has a status. A claim that isn't plainly built carries a tag in one form, `**[Status: ...]**`, so a search for `Status:` lists every one of them:

| Status | Meaning | Its tag |
|---|---|---|
| Built | enforced today, and the claim names the test that shows it | none in section 2, where a claim is built unless it is tagged; elsewhere `**[Status: Built]**` |
| Decided | the maintainer decided it and it isn't built, so the compiler may differ today; the claim says how | `**[Status: Decided]**` (when it was decided is in `git log`) |
| In progress | decided and being built | `**[Status: In progress: branch <name>]**`, `**[Status: In progress: tag <name>]**`, or `**[Status: In progress: QUEUE.md, "<words of its item>"]**` |
| Planned | not decided: an open question or a possibility (QUEUE.md's last table holds the decisions that wait on the maintainer) | `**[Status: Planned]**` |
| Guidance | advice that no rule enforces, and none is meant to | `**[Status: Guidance]**` |
| Unverified | this doc can't say whether it is built, decided or in progress | `**[Status: Unverified]**` |

A tag covers what follows it, to the next tag or the end of its paragraph, list item or table cell; a tag on a line of its own under a section 3 heading covers that item to its next tag.

**Before relying on a claim, an agent checks it.** Anything not Built is checked against the code and QUEUE.md first: a decision may be unbuilt, built in part, or changed since it was written. A Built claim that cites no test is suspect: find its test, or treat it as Unverified. `shale quality_assurance/check_kava_language_md_claims.shale`, run by the default gates, holds every test path cited here to a file git tracks, every tag to its form, and every reference to a section to a heading that exists.

## 1. What Kava is

Kava is a strict, typed language whose syntax is JavaScript's: the JavaScript subset that `js/` interprets, plus types, ownership, cost claims and contracts. Its files are `.kava`.

**What it is for.** A Kava program solves the problems mainstream languages solve. It does only a small, deliberate part of async and of I/O, much as Roc's programs do: printing a line, and in the playground, timers, clicks and frames. Each program has these readers:

| Reader | What it does with a program | What it requires of the program |
|---|---|---|
| js-x86 and js-to-wasm | compile it to fast x86-64 and wasm | every fact the code generator would otherwise have to guess, starting with the types of parameters, results and items (**[Status: Decided]**, section 3, "Targets") |
| the playground's VM | interprets it, with a garbage collector | no types: every program in the playground runs, typed or not (**[Status: Decided]**, section 3, "Targets"; today the playground runs a program marked `// Kava:` through kava first and shows kava's refusal) |
| strip mode | writes plain JavaScript that node runs, in nearly every case; node is the oracle that finds bugs, never a speed check | no types; a program that writes an annotation must pass every built rule for it |
| checked mode | the same, with the run-time traps written in | the same as strip mode |

In every reader, an annotation whose proof isn't built is refused (below), and so are the constructs section 2.18 refuses by name.

Speed matters more than memory, and the memory a program takes should still be reasonable. Every benchmark program should race a Roc twin, a fair fight on x86 and on wasm, and do well there.

**Strict on purpose.** Kava's compiler exists to make bad code hard to get past, whoever wrote it, agent or person. A program that leaves out what a compiler would otherwise have to guess is refused, and the refusal says what to add.

1. **Nothing is guessed.** Where a compiler would have to guess a fact (what type a value is, who owns it, how big it is), it refuses and names the annotation that would state it. It infers only what it can prove. The compiled targets are to refuse code that leaves out a type, while the VM and strip mode run it (**[Status: Decided]**; wasm does today, x86 doesn't yet: section 3, "Targets").
2. **A claim pulls in what's below it.** A claim (a cost claim, an ownership hold, a contract, an invariant) is optional where it is written, and once written, everything beneath it must back it: a typed value is strict along every path it takes, and a function with a cost claim needs a claim on every function it calls (**[Status: Decided]**, section 3, "Claims pull in their callees").
3. **A claim is checked, never trusted.** What the compiler can't prove, it refuses, even when the claim is true. "Can't prove" refuses just as "false" does, and nothing falls back to a check at run time.
4. **A claim is exact.** One looser than the code is refused too, since a loose claim hides what the code really does.
5. **What isn't built is refused, by name.** A gap in the compiler is never a hole for code to slip through.
6. **Every refusal teaches.** It says what failed, why that matters when the reason is short, and the fix, last. The compiler carries the facts a message needs forward through its phases, so a refusal can say exactly what it knows rather than something vague. Every refusal will say its kind: a fact the program left out, a part of the compiler not built yet, or code or a claim that is wrong (**[Status: Decided]**, section 3, "Refusals say their kind").
7. **Not every corner of JavaScript.** Kava doesn't try to take every well-formed JavaScript program. **[Status: Decided]** A construct it doesn't take is to be refused clearly, naming the plain form to write instead, as section 2.18's refusals are; and typed code has no exceptions, since real programs rarely need them (section 2.4).

Porting starts from plain JavaScript. Write the code as ordinary JavaScript first; the VM and strip mode run it as it is. Then add annotations until the compiled targets take it: a type, an ownership hold, a cost claim. One annotation tends to call for the next. The compiler asks for each one by refusing the program, and every refusal names its fix:

    kava: type: `n` has no known type (it is a parameter with no type), and `post`'s parameter `amount` is i32: type the parameter `n` as `i32`

So the working loop is to compile, read the refusal, apply the fix it names, and compile again.

A refusal that asks for an explicit type or conversion also says why, when the reason is short: "an i64 can exceed 2^53, where a number may round it: write `toNumber(n)`", or "a number may hold a fraction or NaN, so name the rounding: `toI32(Math.floor(x))`". This is a general policy for every refusal, not a rule of one feature: being strict costs a porter a step, and the reason tells them the step buys something. The fix stays at the end of the message.

**Kava's syntax only adds to JavaScript's.** Where Kava says more than JavaScript can (a type, an ownership word, a cost claim, a contract, a ghost), it writes an annotation added to JavaScript's own syntax, never a different syntax for something JavaScript already says. The point is that every Kava program transpiles to JavaScript with ease. Strip mode is that transpile today: it runs after kava has parsed the program and passed its rules, the reader having recorded each annotation's exact span as it parsed, and it takes those spans out of the program's own text, so every other byte and every line number is kept (`kava/README.md`, "The three modes"). Node runs the result, the oracle that finds bugs (section 2.1, "No -0", says where Kava's meaning differs from node's on purpose). Checked mode writes the run-time checks in and is also run under node.

    shale kava/kava.shale file=prog.kava mode=strip
    shale kava/kava.shale file=prog.kava mode=checked out=build:kava/prog.js
    shale kava/cost.shale file=prog.kava

An annotation whose proof isn't built is refused in every mode, naming it (`refused/unenforced-loop-invariant.kava`).

## 2. Built

### 2.1 The scalar types

| Type | Values |
|---|---|
| `i32` | whole numbers from -2^31 to 2^31 - 1 |
| `i64` | safe integers, from -(2^53 - 1) to 2^53 - 1 |
| `number` | any JavaScript number |
| `string`, `boolean`, `bigint` | as in JavaScript |

`i32`, `i64` and `number` are three distinct types. The rule between them is strict by default, but not ceremonial: a conversion that is exact happens implicitly, and one that could change a value is written by name.

- An `i32` widens to an `i64` and to a `number` wherever one is expected: a typed `let`, an argument, a `return`, an operator's other side. Every `i32` is both exactly. So `i < xs.length` with `i` an `i32` compares two `i64`s, and `i + 0.5` is a `number` (`kava/tests/widening.kava`). The campfire port (`canvas/campfire/campfire.kava`) motivated this: it typed 17 loop counters `number` to avoid a `toNumber` at every use (`canvas/campfire/FRICTION.md`). The wasm ports in `kava/tests/wasm/` wrote the same conversions by hand.
- An `i64` reaches a `number` place only through `toNumber(x)`, since past 2^53 a double rounds it (`refused/type-i64-number.kava`). A `number` reaches an integer place only through `toI32` or `toI64`, since it may hold a fraction or NaN (`refused/type-mismatch.kava`). An `i64` reaches an `i32` place only through `toI32`, which traps outside the range.
- Arrays don't widen: an `i32[]` is no `number[]` (section 2.6).

Integer literals take their type from their context, as in Roc: the typed place they go to (`let n: i64 = 5`, an argument, a `return`), or the other side of an operator (`i + 1` with `i` an `i32` makes the `1` an `i32`). A literal out of its type's range is refused (`refused/type-literal-range.kava`). A literal with a fraction or an exponent is `number`. A local that starts as an integer literal (`let i = 0; i++`) has no type and fits no typed place, because nothing gave its literal a type; write `let i: i32 = 0` (`refused/type-literal-local.kava`, section 2.5).

`Infinity` and `NaN` are `number`. An integer place takes them only through a conversion (`refused/type-infinity-number.kava`).

#### No -0

An `i32` or an `i64` is a whole number, and holds no -0, as Roc's integers hold none. An operation whose JavaScript answer is -0 gives 0 when kava types it an integer: `0 * -1`, `-4 % 2`, `-x` with `x` 0, `divTrunc(-1, 2)`, `divFloor(0, -3)`, `toI64(n)` with `n` a `number` -0, and the compound assignments `*=` and `%=` (`kava/tests/integer-zero.kava`). So `Math.min(0, x)` and `1 / toNumber(x)` never meet a -0 either. A `-0` written where an integer type is expected is refused, with the fix to write `0`, whatever the place: a declaration, an item, an argument, a `return`, a `?:` arm, `Math.min`'s literal (`refused/type-negative-zero-*.kava`):

    kava: type: an i64 has no -0: write `0` (line 3, column 14)

Refusing beats rewriting: a program that wrote `-0` there meant something JavaScript keeps. A `-0` in a `number` or an untyped place is JavaScript's, and stays. An untyped -0 can't reach a typed parameter: the type rules refuse an untyped argument there. A checked build's guard refuses one too, as a second line of defense.

The program that drove it is the squares race (`benchmark_races/squares/`): js-x86 keeping its typed integers in machine registers, which hold no -0, roughly doubles the gain there, against a corner no program here uses (`x86/INTEGERS.md`, section 1). Checked mode, js-to-wasm and js-x86 all give 0; strip mode is plain JavaScript, so under node it prints -0 where they print 0. That is the same kind of difference strip mode has at a trap: strip mode means what kava means only where no trap fires and no -0 arises. Node is the oracle that finds bugs, not the language's definition, so a test whose answer is such a 0 is held to its checked build (x86/kava.shale's `CHECKED`, and a wasm port's `<name>.checked.out`).

String, template, boolean and bigint literals have their obvious types. `.length` of a string or an array is `i64`. A loop over a string, `for (const c of s)`, gives each character as a `string`; over a value of no known type, which may be any iterable, its items have none (`kava/tests/string-walk.kava`, `refused/string-walk-untyped.kava`).

### 2.2 Operators

| Operator | On integers | On `number` |
|---|---|---|
| `+`, `-`, `*`, unary `-` | same type in and out; traps on overflow | `number` |
| `/` | on two `i32`s, `number` division, as in JavaScript (`kava/tests/widening.kava`); on `i64`s refused: use `divTrunc(a, b)` or convert (`refused/type-integer-divide.kava`) | `number` |
| `%` | keeps its type; traps when the right side is 0 | `number` |
| `**` | on two `i32`s, `number`; on `i64`s refused for now (`refused/type-integer-power.kava`) | `number` |
| `\|`, `&`, `^`, `~`, `<<`, `>>` | `i32` only; never trap | refused (`refused/type-bitwise-number.kava`) |
| `>>>` | on an `i32`, gives an `i64` | refused |
| `<`, `===`, and the other comparisons | two values of one type, giving `boolean` | the same |

Two number types on one operator meet at the wider when the narrower widens exactly: `i32` with `i64` gives `i64`, and `i32` with `number` gives `number` (section 2.1). An `i64` with a `number` is refused, wherever the operator stands, since a number may round the `i64` (`refused/type-mixed.kava`, `refused/type-comparison-mixed.kava`). A `+` with a `string` on either side is concatenation and takes any type on the other side. The bitwise operators are refused on `i64`, too, because JavaScript would cut the bits to 32. `>>>` has no refused test; its rule is in `roc/KavaTyping.roc`.

### 2.3 Conversions and division

| Name | Gives | Traps when |
|---|---|---|
| `toI32(x)` | `i32` | `x` is not a whole number in `i32`'s range |
| `toI64(x)` | `i64` | `x` is not a whole number in `i64`'s range (never for an `i32`) |
| `toNumber(x)` | `number` | never |
| `divTrunc(a, b)` | the integers' type, rounded toward zero | `b` is 0, or the answer overflows (`-2^31` divided by `-1`) |
| `divFloor(a, b)` | the integers' type, rounded toward negative infinity | as `divTrunc` |
| `wrapI32(x)` | `i32`, `x` wrapped as JavaScript's ToInt32 wraps it (a fraction cut, NaN and the infinities 0) | never |

Each takes an `i32`, an `i64` or a `number`. An unknown value given to one is refused (`refused/type-conversion-unknown.kava`). These names, and `wrapI64`, are kava's: a program may not declare them (`refused/type-reserved-name.kava`). Strip mode writes `divTrunc(a, b)` as `Math.trunc((a) / (b))`, `divFloor(a, b)` as `Math.floor((a) / (b))`, `wrapI32(x)` as `((x) | 0)` and each conversion as its value. Wrapping is never implicit: the arithmetic operators trap, and `wrapI32` says where a hash wants the wrap (`kava/tests/wraps.kava`; the campfire port's hash and the raster port's FNV wrote ToInt32 and a floored division by hand, `canvas/campfire/FRICTION.md`). `wrapI64` is refused, by decision: an i64 here holds at most ±(2^53 - 1), so 64-bit wrapping isn't defined for it; use `wrapI32`, or check the value's range explicitly (`refused/type-wrap-i64.kava`). js-x86 compiles both (`x86/roc/TypedLowering.roc`), `divFloor`'s traps with checked mode's messages; its `wrapI32` of a finite number past 2^63 stops as not compiled yet. `kava/tests/typed.kava` and the `kava/tests/trap-*.kava` programs use all four.

### 2.4 Overflow traps

An `i32` result past its range and an `i64` result past ±(2^53 - 1) stop the program, as Roc's arithmetic does. The trap is the operator's defined meaning, so the types are still proved statically. Each `kava/tests/trap-*.kava` shows one kind, after its near miss, and its `.checked.out` gives the message:

    kava: i32 overflow: `+` (trap-add.kava, line 4, column 12)
    kava: i32 remainder by zero: `%` (trap-remainder.kava, line 4, column 12)

A message names the operator and its line and column, never the operation's text, whose size would grow with the expression (`kava/tests/compile/long_expression.kava`; general policy).

`i++` on an `i32` is an `i32` and traps past 2^31 - 1. Strip mode writes the plain operators with no trap, since it only feeds node; for the same reason it keeps JavaScript's -0 (section 2.1, "No -0").

A trap can't be caught: in checked mode it writes its message to stderr and ends the program with exit 1 (`process.exit`), and js-x86's compiled trap does the same (`x86/roc/TypedLowering.roc`), so each trap test traps once, at its end. Typed code has no exceptions at all: `try` and `throw` are refused in a typed function's body and at the top level of a program that writes a type (`refused/typed-try.kava`, `refused/typed-throw.kava`); an untyped function may still catch what a checked build's guards throw. This is general policy; the campfire port (`canvas/campfire/campfire.kava`) uses no exceptions. Errors a program handles are values it returns, until tagged unions give them a Result (section 3, "Errors and traps"; **[Status: Decided]**).

### 2.5 Where a type goes, and what is proved

A type `: T` is written after a parameter, after the parameter list (the result), and after a `let`'s or a `const`'s name. Each expression has a known type or is unknown, and an unknown value fits no typed place.

| Place | What is proved |
|---|---|
| a typed parameter | each argument at every call by name (`refused/type-untyped-parameter.kava`) |
| a typed result | every `return`, and the end of the body if it can be reached (`refused/type-reaches-end.kava`, `refused/type-undefined-result.kava`). A function declared after the last statement is hoisted, not run there, so the statement before it decides (`kava/tests/hoisted-after-return.kava`, `refused/type-reaches-end-hoisted.kava`). A labelled block a `break` to its label leaves doesn't end there (`kava/tests/labelled-return.kava`, `refused/type-reaches-end-labelled.kava`) |
| `: void` | the function returns nothing: a `return` with a value is refused (`refused/type-void-return.kava`); a function with a typed parameter must write a result type, `: void` when it returns nothing (`refused/type-void-unsaid.kava`), a constructor aside. Motivated by the campfire port's ten functions that return nothing (`canvas/campfire/campfire.kava`) |
| a typed `let` or `const` | its initializer and every later assignment, `+=` and `++` included; it must have a value (`refused/type-no-value.kava`) |

An untyped local's type is its initializer's, fixed where it is declared, for its whole life, so the rules type a program in one walk, whatever order its locals are written in. Every later write is held to that type as a typed local's is: `let count = 1.5; count = "a"` is refused at the write, naming the declaration that gave `count` its type, and the fix is a local of the value's own (`refused/type-local-disagrees.kava`), and an `i32` written to a `number` local widens. `let s = ""; s += i` keeps `s` a string (`kava/tests/string-append.kava`). A local with no type of its own takes any value, and fits no typed place:

- one that starts as an integer literal (`let total = 0`), since a literal takes its type from where it goes and a local isn't a place. A typed number written to it is refused, since the proof (an overflow trap, a typed use) would be lost without a word: "`total` starts as an integer literal, which gives it no type, and `total += i` gives it an i32: type `total` where it is declared: `let total: i32 = ...`" (`refused/type-literal-given-typed.kava`; `kava/tests/typed.kava` writes `let total: i32 = 0`);
- one declared with no value (`let x;`);
- one whose initializer has no known type (`JSON.parse(...)`, `null`, an untyped parameter).

A typed array, record, instance, Map or Set written to a local with no such type is refused, since the local would hide it from the rules (`refused/holes-f20_untyped_local_undefined_then.kava`), and an array written with no type (`let names = ["a", "b"]`) takes no typed array (`refused/inferred-join-alias.kava`). A function body is walked after the code it can see (at the end of the function, or the program, it is written in), so its reads and writes of a local declared below it meet the local's type (`refused/type-local-later-write.kava`). An untyped parameter is always unknown.

A call of a declared function with a result type has that type. Any other call is unknown (`refused/type-no-result.kava`). A small table of builtins has known results: `String(...)` is `string`, `s.indexOf(...)` is `i64`, and so on (README.md, "What has a type"). A `Math` call of numbers is a `number`. `Math.min`, `Math.max`, `Math.abs`, `Math.floor`, `Math.ceil`, `Math.round` and `Math.trunc` of integers keep their type: the operands meet as an operator's do, so `Math.min(i, n)` of two `i32`s is an `i32`, and of an `i32` and an `i64` is an `i64` (`kava/tests/math.kava`). An `i32`'s `Math.abs` traps at -2^31, as `-x` does, in checked mode too; an `i64`'s never does, since its range is symmetric (`kava/tests/absolute.kava`). The campfire port clamped and rounded its integers through `Math` (`canvas/campfire/FRICTION.md`). A `Math` call that takes an `i64` to a `number` is unknown, for the reason section 2.1 gives (`refused/type-math-i64.kava`). `JSON.parse(...)`, an untyped Map's `get` and `xs.pop()` are unknown; a typed Map's `get` has its value type (section 2.14). A builtin object named as a value, such as `Math`, is unknown (`refused/type-builtin.kava`).

A `let`'s, a `const`'s or a class's read before its declaration, in the straight-line code of the statements that declare it, is refused, since JavaScript throws there: "`limit` is declared at line 7; JavaScript throws if it's read before then: move the declaration up" (`refused/forward-read.kava`). A function's body is its own straight line, since it runs when it is called, and functions and type aliases stay hoisted (`kava/tests/hoisting.kava`). This is general policy. It is built for programs kava types (any typed annotation). In every program, a top-level call (or a function's name read at the top level) that comes before a top-level `const` its function reads, directly or through the functions it calls, is refused for the same reason: "`report` reads `base`, which is declared at line 10; JavaScript throws if it's read before then: move the declaration above this call" (`refused/forward-call.kava`). The calls are followed by name, and a name a function binds itself (a parameter, a local) isn't counted as a read of the top-level one.

A function with a typed parameter is called only by its name. Taking it as a value (`xs.map(f)`, `const g = f`) is refused, since its calls couldn't be proved (`refused/type-function-value.kava`).

A typed rest parameter, `...xs: T[]`, is the array of every argument from its place on: each argument is held to the item type `T`, and the body reads the array (`kava/tests/rest-parameters.kava`). Passing the array itself, `g(a)`, is refused, since `xs` would be `[a]` (`refused/rest-parameter-array.kava`), and so is a rest typed as no array (`refused/rest-parameter-scalar.kava`). A signature spells its rest (`f(...xs: i32[])`), so an override can't trade a rest for an array parameter (`refused/rest-parameter-override.kava`).

### 2.6 Arrays and records

`T[]` is an array of `T`, and `{ a: T, b: U }` is a record of exactly those fields. Both are invariant: an `i32[]` doesn't fit a `number[]` place (`refused/array-invariant.kava`). A fresh literal is checked item by item and field by field (`refused/array-item-mismatch.kava`, `refused/record-extra-field.kava`, `refused/record-missing-field.kava`). `kava/tests/collections.kava` shows the accepted forms. A conditional `c ? a : b` gives each side the type of its place, so a fresh `[]` or record on either side fits it as it would standing alone (`kava/tests/conditional.kava`); queens.kava's `focus >= 0 ? e.before.slice(0, focus) : []` motivated it (`canvas/queens/queens.kava`).

An array written out with no typed place, whose items agree on one scalar type (`["a", "b"]`, `[n, 0]` with `n` an `i64`; an integer literal among them must fit it), is inferred: its `.length` is an `i64`, a builtin's answer as a string literal's is, so a counter started from it is typed where it is declared (`let j: i64 = xs.length`). An inferred array may reach untyped code, so it fits no typed array place and never joins a typed array (`c ? ys : tmp`, a local given both: `refused/inferred-join-*.kava`, beside `kava/tests/inferred-join.kava`, where a scalar still joins), and an item read of it, or a loop over it, has no known type (`kava/tests/inferred-array.kava`, `refused/inferred-array-place.kava`). Integer literals alone agree on no type, as a local's do (section 2.1): type such an array where it is written, `const v: i64[] = [1, 2, 3]` (`refused/inferred-array-literals.kava`).

| Use | Rule | Test |
|---|---|---|
| `push`, `unshift`, `fill`, `xs[i] = v` | `v` must fit the item type; `fill` needs its `v`, written out, since with none (or a spread of none) it fills each item with `undefined` | `refused/array-push-mismatch.kava`, `refused/array-item-store.kava`, `refused/fill-no-value.kava`, `refused/fill-spread.kava` |
| `splice` inserting | refused for now | `refused/array-splice.kava` |
| `a.concat(b, ...)` | a fresh `T[]` when the items are scalars and every argument is a `T[]` of that `T`; any other is a new array with no type (a scalar argument is appended as an item) | `kava/tests/concat.kava`, `refused/concat-scalar-argument.kava`, `refused/concat-other-type.kava` |
| a method the rules don't know | refused, naming the known ones | `refused/array-unknown-method.kava` |
| writing `length` | refused: make a new array with `slice` | `refused/array-length-write.kava` |
| `xs[i] += v` | refused: the old item may be `undefined` | `refused/array-item-compound.kava` |
| `xs[i] = v` (R1, R2) | at an integer index (a string key, `xs["length"]`, is refused); a store inside the array overwrites, one at exactly the length appends, and one anywhere else traps as it lands, after `v` is walked, ``kava: item stored outside the array: `[]` (trap-store.kava, line 5, column 5)``, in checked mode, js-x86 and js-to-wasm alike. So a typed array never has a hole, and every read inside its length is an item. Stricter than JavaScript, which makes a hole | `kava/tests/trap-store.kava`, `kava/tests/trap-store-receiver.kava`, `wasm/tests/traps/store-outside.kava`, `refused/holes-p13_length_by_key.kava` |
| `for (const x of xs)` | `x` has the item type | `refused/for-of-item.kava` |
| `for (const x of [a, b])`, an array written in the loop's head | `x` has the type the items agree on, as an inferred array's (above); integer literals alone agree on none | `kava/tests/loop-head-array.kava`, `refused/loop-head-array-mixed.kava`, `refused/type-loop-literal.kava` |
| `xs[i]` of scalars (`i32[]`, `i64[]`, `number[]`, `string[]`, `boolean[]`), or of records whose fields are all scalars | the item type, at an integer index; a read outside the array traps | `kava/tests/reads.kava`, `kava/tests/trap-index.kava`, `refused/index-not-integer.kava`, `refused/type-item-write-back.kava` |
| `xs[i]` of arrays, Maps, instances, or records holding one | refused: the item would be shared, and it can change | `refused/array-item-read.kava` |
| a record's field | read and written by its type; a missing field is refused | `refused/record-field-read.kava`, `refused/record-field-write.kava`, `refused/record-field-step.kava` |
| a record update, `{ ...a, f: v }` (motivated by the bank port's ids idiom, which wrote every field again to change one) | `a` is exactly the record type the place wants, spread first and once; each new field fits its type; a record with a field that can change is refused, since the two records would share it | `kava/tests/updates.kava`, `refused/record-spread.kava`, `refused/record-update-other.kava`, `refused/record-update-order.kava`, `refused/record-update-shares.kava` |
| a pattern taking a typed array apart | refused | `refused/pattern-takes-apart.kava` |
| a pattern writing a place of a typed value, `[xs[3]] = [1]`, `[xs.length] = [4]`, `[r.a] = ["s"]` | refused, naming the plain write kava accepts (`xs.slice(0, n)` for a length); a pattern can't hold what it writes to a type, and these left holes and wrong types (adversary passes 1 and 2) | `refused/holes-p16_destructure_target.kava`, `-a05_pattern_length`, `-a10_class_field_pattern`, `-p44_pattern_field`, `kava/tests/pattern-places.kava` |
| a pattern taking a scalar array apart, `const [first, ...rest] = xs` | a top-level rest is a fresh copy of the items left over, of the array's type, in a `const`, a `let` or a loop's head; a single item stays unknown, since past the array's end it is `undefined` | `kava/tests/rest-copied.kava`, `refused/rest-item-unknown.kava` |
| an item named with a default in a loop's head over an array of scalar rows, `for (const [a = 0] of grid)` | the row's item type when the default is a literal of it: past a row's end the item is `undefined` and the default applies. With no default, another type's, one that is no literal, a nested pattern, or in a declaration, the item stays unknown (a read `xs[i]` past the end traps; a pattern's item has no such trap yet) | `kava/tests/loop-head-default.kava`, `refused/loop-head-default-none.kava`, `-other`, `-expression`, `-nested`, `-records`, `-declared` |

An item read of a scalar array is a copy, so ownership has nothing to say about it. Its index must be an integer (an `i32`, an `i64` or an integer literal), and checked mode traps a read outside the array as it traps an overflow, ``kava: item read outside the array: `[]` (trap-index.kava, line 4, column 12)``, and js-x86 compiles the same test before the read (`x86/roc/TypedLowering.roc`). Motivated by the campfire port, which had 47 reads like `pts[3 * i + k]` (`canvas/campfire/FRICTION.md`), and the raster kernel, whose `at_i64` and `at_i32` helpers stood in for them (`kava/lib/raster.kava`). A record whose fields are all scalars is read by index the same way, with the same trap: it holds nothing that can change, the line a record update draws, so the read shares nothing a later change could reach through it (`kava/tests/reads.kava`). Motivated by queens.kava, whose turns and families are tables of such records read by number, `TURNS[k]` and `fam[solved - 1]` (`canvas/queens/queens.kava`); an item of a record holding an array stays refused, with the reason, the item would be shared (`refused/array-item-read.kava`).

Arrays, records and class instances can change in place, so a typed one never reaches code the proof doesn't see. It may not go to an untyped parameter, an untyped function's result, a property or method of an unknown value, an untyped array or object literal, an untyped local whose values disagree, or a callback over its items (`refused/array-escape-call.kava`, `refused/array-escape-return.kava`, `refused/array-escape-property.kava`, `refused/array-escape-method.kava`, `refused/array-escape-literal.kava`, `refused/array-local-hides.kava`, `refused/array-callback.kava`). Numbers, strings, booleans and bigints never change in place, so they go anywhere, and `console.log` takes any typed value.

Nor may one reach an untyped name by a path a call doesn't show (adversary passes 1 to 3; `kava/tests/flows.kava` holds the near misses, `refused/holes-*.kava` the probes):

| Flow | Rule | Test |
|---|---|---|
| a parameter's default, `function u(a = XS)` | a typed parameter's is held to its type; an untyped one's may not be a typed array, record, instance or Map | `refused/holes-b07_default_param_typed.kava`, `-b12_default_record_param`, `-c08_arrow_default_param`, `-d06_typed_fn_default_untyped_param` |
| `c ? XS : v`, `XS \|\| v`, `XS && v`, `XS ?? v` | refused when the sides agree on no type, `v` untyped or of another type: what the operator gives would have no type, and a store through it would go unheld. Both sides of the one type join, and keep it; each side is given the type of the place the value goes to, so `const ys: boolean[] = xs \|\| []` is one | `refused/join-untyped-side.kava`, `-untyped-choice`, `-untyped-local`, `-other-typed`, `kava/tests/joins.kava` |
| a pattern's default, `const [a = XS] = []` | the same: a pattern's names have no type | `refused/holes-d02_decl_pattern_default.kava`, `-d03`, `-d04` |
| a pattern assignment of a typed value, `[a] = grid` | taken apart as a declaration's is | `refused/pattern-takes-apart.kava` |
| `throw XS` | refused: an untyped `catch` would receive it | `refused/holes-b10_throw_escape.kava` |
| a callback of a typed array's method | written at the call (an arrow or a `function`, parentheses aside); a parameter at the array's own place (the third of `forEach` and the like, the fourth of `reduce`), or a rest parameter, is refused, since it would be the array itself; `reduce`'s initial value may not be a typed array or record, since it becomes the untyped accumulator. Stricter than JavaScript | `refused/holes-e01_callback_third_arg.kava`, `-e03`, `-g01_named_callback`, `-g03_rest_callback`, `-f22_reduce_acc`, `-h10_function_expr_callback` |
| an optional chain, `u?.(XS)`, `xs?.forEach(...)`, `r?.xs` | its plain form's rules and type, every trap in it kept: a typed value is never `undefined` or `null` | `refused/holes-f01_optional_call.kava`, `-f02`, `-f25`, `-h04_chain_to_untyped_param`, `kava/tests/flows.kava` |

### 2.7 Classes

A class is typed when a type names it, when it declares a field, or when a method or its constructor is typed. Every class it extends, and every class that extends it, is typed too. `kava/tests/classes.kava` shows the accepted forms.

```js
class Account {
  owner: string = "";
  balance: i64 = 0;
  constructor(owner: string, balance: i64) { ... }
  deposit(amount: i64): i64 { ... }
}
```

| Rule | Test |
|---|---|
| a declared field has a value, a literal of its type; other values are set in the constructor | `refused/class-field-no-value.kava`, `refused/class-field-not-literal.kava` |
| a field is written by its declared type | `refused/class-field-type.kava` |
| a field the class doesn't declare is refused | `refused/class-field-undeclared.kava` |
| `new C(...)` is held to the constructor's parameters and gives a `C` | `refused/class-constructor-arguments.kava` |
| a subclass's instance fits a parent's place; a parent's doesn't fit a child's | `refused/class-other-class.kava` |
| so a subclass's member keeps its parent's types: an override has exactly its parent's parameter and result types, a rest parameter kept a rest (a typed method's override is typed too), a redeclared field its parent's type, and a field never shadows a method or the other way round (KavaTypingClasses' `overrides_checked`) | `refused/class-override-result.kava`, `refused/class-override-parameter.kava`, `refused/class-override-untyped.kava`, `refused/class-field-redeclared.kava`; the near misses in `class-override.kava` |
| a method is called on a known receiver, held to its parameters | `refused/class-method-arguments.kava`, `refused/class-no-method.kava` |
| no method of a typed class is taken as a value, read (`a.h`) or taken apart (`const { h } = a`), typed or not: its `this` is typed, and a value called as `o.g()` or `h.call(o)` runs with another `this`; a call on the instance, or an arrow that makes one (`() => a.h()`), is the way | `refused/class-method-value.kava`, `refused/class-untyped-method-value.kava`, `refused/class-method-taken-apart.kava`; the near misses in `class-method-calls.kava` |
| a type that names no class or alias is refused | `refused/class-not-a-class.kava` |
| an instance never reaches untyped code | `refused/class-escape.kava` |

On a value of no known type, writing a property or calling a method whose name a typed class declares is refused, since it could reach a typed instance (`refused/class-by-name-write.kava`, `refused/class-by-name-call.kava`). A static field's type and a ghost field's type are refused until built (`refused/unenforced-type.kava`).

### 2.8 Type aliases

`type Point = { x: number, y: number };` names a type. An alias is exactly its definition, so `Point` and `{ x: number, y: number }` are one type. Aliases are hoisted: a type may name an alias declared later in the file. `kava/tests/aliases.kava` uses one as a parameter, a result, a `let`, a `const`, a record's field, an array's items and inside another alias. The reader resolves every type it reads (`roc/KavaTypingAliases.roc`), so **[Status: Unverified]** a class's declared field may name one too, though no test shows that yet.

Each refusal names its fix: a second alias of one name, an alias named as a builtin type or as a class, one naming an unknown type, one naming itself directly or through others, one missing its `;`, and one that isn't at the top level (`refused/alias-*.kava`).

### 2.9 Ownership

Ownership follows Swift's and Hylo's mutable value semantics, with no lifetimes. It is separate from the types: `own xs: number[]` is both an argument that fits `number[]` and one that is handed over.

| Written | Meaning | Test |
|---|---|---|
| `own let s = ""`, `own const xs = []` | an owned value, one name a declaration | `kava/tests/owned.kava`, `refused/own-let-two.kava` |
| `function f(own xs)`, called `f(own a)` | the caller hands `a` over, and `a` is spent | `refused/owned-param-taken.kava`, `refused/own-used-after.kava` |
| `function f(lent xs)`, called `f(lent a)` | a read-only loan; the callee can't hand it over or change it (a changing method, an assignment to an item or a field, an `inout` argument), nor pass it to an `own` parameter | `refused/lent-handed-over.kava`, `refused/lent-changed.kava`, `refused/lent-for-own.kava` |
| `function f(inout xs)`, called `f(inout a)` | a loan for change in place | `refused/inout-not-written.kava`, `refused/inout-not-a-parameter.kava` |
| `): own number[]` | an owned result | `refused/own-used-after.kava` |
| `o.k = own v` | `v` is handed into `o` and spent | `refused/own-assigned-spent.kava` |

An owned value may be lent (read a property, call a method that can't keep it, append to it with `s += e`, pass it to `console.log`) or handed over (`let t = s`, `return s`, `[s]`, `own s`, a closure's capture). Any other use is refused because it would share the value (`refused/owned-shared.kava`, `refused/owned-gives-back.kava`). `own` hands over a variable, so `own` of an expression or of a plain `const` is refused (`refused/own-expression.kava`, `refused/own-const.kava`), and an owned `const` can't be reassigned (`refused/owned-const-assigned.kava`). `own`, `lent` or `inout` before an array or an object literal is refused, since a literal has no owner to hand over or lend from: name it first, or pass it bare (`refused/own-literal.kava`, `refused/own-literal-assigned.kava`, `refused/lent-literal.kava`, `refused/inout-literal.kava`). Each goes before a variable's bare name, so one before `(` is refused too, since JavaScript would read `lent (a)` as a call of a function `lent` (`refused/lent-parenthesized.kava`, `refused/own-parenthesized.kava`).

A spent variable's use is refused on every path that reaches it, through `if`, loops, `switch` and `catch` (`refused/spent-after-move.kava`, `refused/spent-after-if.kava`, `refused/own-in-loop.kava`, `refused/spent-in-catch.kava`). A use the static rules can't see is poisoned in the checked build and throws (`kava/tests/ownership.kava`).

An `inout` parameter is changed in place and never reassigned, handed over or captured (`refused/inout-assigned.kava`, `refused/inout-handed-over.kava`, `refused/inout-captured.kava`). Loans are exclusive: an `inout a` argument is used nowhere else in its call (`refused/inout-twice.kava`).

A closure that takes an owned value owns it and may run again, so it can't hand the value over (`refused/owned-closure-hands-over.kava`). Capturing an owned value spends it outside (`refused/owned-captured.kava`).

### 2.10 Deep ownership and `take`

A held value owns what it holds. `kava/tests/containers.kava` shows each accepted form.

| What | Written | Rule | Test |
|---|---|---|---|
| hand a value in | `m.set(k, own a)`, `xs.push(own v)`, `o.k = own v` | the variable is spent | `kava/tests/containers.kava` |
| read an item in place | `xs[i].length`, `m.get(k).push(1)` | a loan of the container | `kava/tests/containers.kava` |
| keep an item | `const a = xs[i]`, `return m.get(k)`, a kept `find` | refused: use it in place or take it out | `refused/item-kept.kava`, `refused/item-map-kept.kava`, `refused/item-found-kept.kava`, `refused/item-field-kept.kava`, `refused/item-lent-kept.kava` |
| spread the items | `[...rows]` | refused: it would share them | `refused/item-spread.kava` |
| take an item out | `m.take(k)`, `xs.take(i)` | moved out to the caller; refused on a `lent` container | `refused/take-lent.kava` |
| a loop's item | `for (const row of rows)` | lent: used in place, never kept or captured | `refused/item-loop-kept.kava`, `refused/item-captured.kava` |
| a callback's item | `rows.map((row) => ...)` | the same; the callback is written in place | `refused/item-callback-kept.kava`, `refused/item-callback-named.kava` |
| items that are values | `own const counts: number[]` | shared freely: `const n = counts[i]` holds | `kava/tests/containers.kava` |

`take` is kava's method on a Map and an Array, plain JavaScript in meaning: a Map's `take(k)` is `get` then `delete`, and an Array's `take(i)` is `xs.splice(i, 1)[0]`. A program may not declare a method named `take` (`refused/take-method-named.kava`), and it is called with its arguments at once (`refused/take-optional.kava`).

### 2.11 Cost claims

A function may claim a cost class after its parameters (and its result type):

| Claim | Meaning |
|---|---|
| `cost constant` | no size (`refused/cost-constant-sized.kava`) |
| `cost logarithmic(e)` | log n in `e`, a binary search's class (`kava/tests/cost/halving.kava`, `kava/tests/cost/halving_cliff.kava`) |
| `cost linear(e)` | linear in `e`, one expression read at entry (`refused/cost-linear-unsized.kava`) |
| `cost linearithmic(e)` | n log n in `e`, a sort's class (`kava/tests/cost/sorted.kava`, `refused/cost-sort-linear.kava`) |
| `cost quadratic(e)` | quadratic in `e` |

A claim measures typed parameters alone. Each name of a claim's size is a parameter of its function: a body's local, a top-level value or a name nothing declares is refused, naming it and the fix, pass it as a typed parameter and claim it there (`refused/cost-claim-local-root.kava`, `-undeclared-root`, `refused/cost-top-level-claim.kava`). That parameter carries a type (`xs: i64[]`, `s: string`, `n: i64`), else the claim is refused, naming it (`refused/cost-claim-untyped.kava`): what an untyped value is (an array, a string, an object with a `length` field) would be a guess, and the claim's size with it. Its type fits its use: a `.length` is an array's or a string's, a name by itself is a number's, and a difference's smaller side, `k` of `xs.length - k`, is a number (`refused/cost-claim-number-length.kava`, `-array-plain`, `-string-plain`, `-record-length`, `-boolean`, `-difference-array`; `kava/tests/cost/difference_number.kava`). A field of a destructured parameter is no parameter: take it as one of its own. A parameter the claim doesn't measure may stay untyped (`kava/tests/cost/claim_typed.kava`). These are judged as the program is read, before any other rule, so no loop is judged against a size that is a guess, in an order whose first fix leads on: an annotation whose enforcement isn't built is refused by its place, so an earlier drafted one comes first; a claim on a method, a constructor, an arrow or a function expression (`const f = function ...`, whose fix is to declare it) isn't enforced yet and is refused by name (`refused/cost-claim-method.kava`, `-constructor`, `-arrow`); a claim with no `size` generator is refused next (`refused/cost-claim-unmeasured-first.kava`). A defaulted or a rest parameter is judged as any other, in every mode, counted mode's build among them, which runs no static cost check (`refused/cost-claim-untyped-default.kava`); the shape rule below refuses its default after. So every program with a claim on a size measures typed parameters, and is typed code.

Several sizes are written as one sum, `cost linear(xs.length + ys.length)` (`refused/cost-two-sizes.kava`). A claim's size is a sum of names and `.length`s and nothing else: `-`, `Math.min`, `* 0` and every other form are refused at the claim, since each can shrink a size below what the body walks (`refused/cost-claim-difference.kava`, `refused/cost-claim-min.kava`, `refused/cost-claim-times-zero.kava`). One difference is a size, `a - b` with `a` a name or a length and `b` a parameter, when the function's own `requires` proves `0 <= b` (or `b >= 0`) and `b <= a` (or `a >= b`), each as a conjunct of its own: raster's `span_fill` claims `linear(to - from)` so (`kava/tests/cost/traced_open.kava`). Such a term names only a walk of the difference itself, a counting loop from `b` up to `a` (its floor `b`, its ceiling `a`) or `xs.slice(b, a)`, each of `a` and `b` the claimed function's own parameter by its binding, never a local or a loop's item that shares its name (`refused/cost-claim-difference-shadowed.kava`, `-slice-shadowed`, `-item-shadowed`). Such a walk needs no root named, but its array is still held to the growth and escape rules (`refused/cost-claim-difference-grows.kava`, `-escapes`). A walk of `a` alone, of `b` alone or of anything else must be named by another term of the claim (`refused/cost-claim-difference-walks-larger.kava`;  without the clauses, or with the bound reversed, `refused/cost-claim-difference-unrequired.kava`, `refused/cost-claim-difference-reversed.kava`). A claim's size is read at entry, so a word of it the body writes, a parameter given another value (`n = n * n`, `xs = ys`), is refused at the claim (`refused/cost-claim-word-written.kava`, `refused/cost-claim-array-written.kava`), as a `requires` bound's is. A loop over, or a walk of, an array the function doesn't declare (a parameter's, a top-level one's) or a loop bounded by such a name (`i < n`) must have its array or bound named in the claim's size: `cost quadratic(xs.length)` round a loop over `ys` inside one over `xs` is refused, naming `cost quadratic(xs.length + ys.length)` (`refused/cost-unnamed-size.kava`, `refused/cost-unnamed-bound.kava`). What a loop or a call walks is traced to the variables it comes from, never to a name's spelling: kava reads the program's tree once Resolve has placed every name (`kava/roc/KavaBindings.roc`), so a nested function's, a block's, a pattern's or a second declarator's `ys` is another variable than the parameter `ys` (`refused/cost-shadow-nested.kava`, `refused/cost-shadow-pattern.kava`, `refused/cost-shadow-declarator.kava`; `kava/tests/cost/bound.kava` holds the near misses). kava reads a walked expression (a `for (... of e)`'s `e`, a counting loop's bound, a walking builtin's receiver, and each argument of a builtin that walks its arguments too, `concat`, or of `new Set(e)` and `new Map(e)`) and each argument a claimed callee's size names, through any parentheses, as one of: a name, its `.length`, a copy no longer than it (`.slice(...)`, `.map(...)`, `.filter(...)`), or a sum or difference of those and integer literals (`xs.length - 1`). Anything else is refused, never passed: ``the loop at line 20 walks the length of `o.a`, so kava can't trace it to a size the claim `xs.length` names`` (`refused/cost-field-walk.kava`, `refused/cost-paren-walk.kava`, `refused/cost-paren-arg.kava`, `refused/cost-concat-argument.kava`). A local walked is traced through each value it is given (`KavaBindings.size_sources`), and a size divided by a literal of at least 1, `e / 2`, or kava's own `divTrunc(e, 2)` or `divFloor(e, 2)`, is a part of `e`'s size; a divisor that is no literal is no part, nor is a program's own function of that name, found by its binding (`kava/tests/cost/divided.kava`, `refused/cost-divided-unknown.kava`; `roc/KavaBindings.roc`'s expect holds the binding, since the reserved-name rule refuses a program that declares one). `Infinity`, `NaN` and `undefined` are no size (`refused/cost-infinity-bound.kava`). A `for` loop is judged from its init, test and update together, in one of the counting forms: counting up, `i++`, `++i`, `i += k` or a doubling's `w *= 2` (`w = w * 2`, from a number of at least 1), under `i < e`, `i <= e`, `e > i` or `e >= i`; or counting down, `i--`, `--i` or `i -= k`, from `let i = s`, under `i > e`, `i >= e`, `e < i` or `e <= i`. Its ceiling (up's `e`, down's `s`) is the walked size (`refused/cost-countdown.kava`). Its floor (up's start, down's `e`) must be at least 0, since a floor below 0 runs the loop more times than its bound. kava proves it before the type rules, from the program's bindings alone, and takes exactly these: a number at least 0; a length (`xs.length`), and `.length` is a length only on an array or a string: a parameter or local typed as one (`xs: i64[]`, `s: string`), an item of an array typed as one of them, or a local every write of which gives an array literal, a string, `Array.from(...)` or an array's or a string's method that returns one, never an untyped parameter, a record or an object (`refused/cost-length-record.kava`, `-record-local`, `-down-untyped`; the contracts' prover holds a `requires` to the same rule, `refused/contract-length-record.kava`); a parameter the body never writes that the function's own `requires` bounds below (`0 <= from`); a sum `a + b` of two of these; a remainder `a % b` whose left side is one of these, whatever `b` is, since JavaScript's `%` keeps the sign of its left side (`7 % -3` is 1) and `a % 0` is NaN, which runs no trips, or an integer's trap; a local given one of these once and never written again (`const left = i % width`); and the counter of a `for` counting up from one of these (`i++`, `i += k` with `k` at least 1, or a doubling), which nothing else writes, so it is never below its start. An up-loop's start is read from its counter's declaration and a down-loop's floor from its test, each by the same rule (`kava/tests/cost/lengths.kava`: a down-loop to `k + 1`). Anything else is refused: a negative number, a difference, a product or a division (whose sign may be the right side's), a parameter no `requires` bounds, a local written twice or in a nested function, a down-loop's counter, or a remainder of any of these (`refused/cost-floor-unbounded.kava`, `refused/cost-floor-negative.kava`, `-difference`, `-negative-remainder`, `-unrequired`, `-reassigned`, `-captured`, `-down-counter`, `-counter-written`; a local that reads itself in its initializer, in `roc/KavaProgram.roc`'s expect; `kava/tests/cost/floors.kava` holds the near misses, the squares challenge's walk from `left + 1` among them; queens' `first_safe`). A step `k` is a number of at least 1, or a parameter the body never writes that the function's own `requires` proves at least 1 (`k >= 1`, `1 <= k`, `k > 0` or `0 < k`; `refused/cost-step-unbounded.kava`). Any other `for` in a claimed function is refused, naming the forms (`i !== e`, `for (;;)`, two counters: `refused/cost-not-equal-bound.kava`). The counter is written by its declaration and its update alone: a body, or a function in it, that writes it is refused (`refused/cost-counter-reset.kava`, `refused/cost-counter-stepped-back.kava`, `refused/cost-countdown-stepped-up.kava`). A loop's walk is held to one allow-list. Its family is the arrays it walks or whose length its bound holds, with each alias of one (`zs = xs`) and each element of a holder (`holder[0]`, `m.get(0)`), and its holders: every value that holds one at any depth (an array or object literal, a Map or Set made of one, a destructuring of one, a function that captures one, a rest parameter's arguments). A number, a length, an element of an array of the family, a copy (`xs.slice()`, `new Set(xs.slice())`) holds none. Inside the loop's body, and inside every declared function it reaches by a call, to the end of the calls (`refused/cost-grows-three-calls-down.kava`), a member may only be read: its `.length`, an element `x[i]` (of a holder, an array of the family again, held to the same rule), a method of the cost table that never changes its receiver, an argument of such a method or of a copying builtin, `for (... of x)`, `...x` in a value, its own declaration, or an argument of a declared function that keeps it by the same rule (one with a rest parameter keeps nothing). Any other use is refused as possible growth: a growing or unpriced method, `?.`, a write of its length or through it (but at the counter of `for (let i = 0; i < x.length; i++)`, which stays below its length), a use anywhere in a destructuring target (`[xs.length] = v`, `[...xs] = v`; the type rules refuse the first in typed code too, and `roc/KavaProgram.roc`'s expect holds the cost check's refusal of it), a store, a return, a bare value (`refused/cost-grows-walked.kava`, `refused/cost-grows-for-of.kava`, `refused/cost-grows-in-callee.kava`, `refused/cost-grows-through-field.kava`, `refused/cost-grows-identity-helper.kava`, `refused/cost-grows-optional.kava`, `refused/cost-grows-optional-helper.kava`, `refused/cost-grows-length-times.kava`, `refused/cost-grows-length-prefix.kava`, `refused/cost-grows-method-named-push.kava`, `refused/cost-grows-captured.kava`, `refused/cost-grows-default-parameter.kava`, `refused/cost-grows-rest-target.kava`, `refused/cost-grows-holder-method.kava`, `refused/cost-grows-rest-parameter.kava`). A number the bound is held in may not be written in the body (`refused/cost-bound-refreshed.kava`). A loop that walks a parameter holds each other parameter it uses as an array, with that parameter's whole family, to the same rule, since a call may pass the same array for both (`refused/cost-grows-aliased-parameters.kava`, `refused/cost-guarded-alias.kava`, `refused/cost-guarded-prefix-length.kava`, `refused/cost-guarded-nested-capture.kava`). The walk's family may not escape anywhere in the claimed function or anything it reaches, before, in or after the loop: stored by a storing method (`push`, `unshift`, `splice`, `set`, `add`, `fill`), assigned to anything but a plain local declaration or a local of the family, written into an array or object literal that isn't such a declaration's value, or passed to a call that lets it escape (read by the same rule) or that kava can't see into; once escaped, anything may grow it (`refused/cost-escapes-push.kava`, `refused/cost-escapes-map-set.kava`, `refused/cost-escapes-index-store.kava`, `refused/cost-escapes-nested-stash.kava`, `refused/cost-escapes-closure.kava`, `refused/cost-escapes-top-level.kava`). The near misses are `kava/tests/cost/kept.kava`, `kava/tests/cost/allowed.kava`, `kava/tests/cost/reached.kava` and `kava/tests/cost/resolved.kava`. A write at an index (`xs[i] = v`) is a read here, its growth (`xs[xs.length] = v`) not judged yet. A `while` in a claimed function is judged only in a binary search's halving form (below); any other is refused as a form kava can't judge (`refused/cost-while.kava`), unless it already runs past the claim, which is refused as a cliff first (`kava/tests/cost/halving_cliff.kava`). A `while` that counts as a `for` does is not read yet: write it as the `for`. A local takes the size of the arrays its values are, each declaration's and each later plain assignment's (`=`, and `&&=`, `||=` and `??=`, which assign a value too), read the same way through any chain, `a = zs = ys` included: `let zs = xs; zs = ys;` walks `ys`, which the claim must name (`refused/cost-alias-param.kava`, `refused/cost-reassigned-local.kava`, `refused/cost-chained-assign.kava`, `refused/cost-logical-assign.kava`). A write kava can't trace (a compound assignment, `++`, `--`, a destructuring) refuses a lineage that reaches an outside array through the local it writes, or through any name its value reads, so `let m = 0; m += ys.length` and `[m] = [ys.length]` walk nothing kava can bound (`refused/cost-traced-compound.kava`, `refused/cost-counter-plus-length.kava`, `refused/cost-destructure-assign.kava`); a local whose values are all fresh stays fresh. A counter stepped (`++`, `--`, `+=` or `-=` by a number) in exactly one loop counts to that loop's size: the length a `for ... of` walks, or a counting `for`'s bound, so `let n = 0; for (const p of polys) n++;` sizes `n` as `polys.length` and walks of `n` must have `polys` named (`kava/tests/cost/traced.kava`, `kava/tests/cost/traced_open.kava`; the campfire's painter_sort). A loop's own counter, stepped in its update, counts to its own bound alone. A counter stepped inside nested loops (whose sizes multiply), inside a `while`, by more than a number, or from inside a nested function or callback (as often as it is called) is refused wherever it is walked (`refused/cost-counter-nested.kava`, `refused/cost-counter-callback.kava`); stepped outside any loop it stays as before. A plain write whose value names its own local anywhere (`n = 1 + n`, `n = c ? n + k : 0`, `n = -(-n - k)`, `n = Math.max(n, k)`), directly or through other locals (`m = n + k; n = m`), can't be traced the same way, refused when it reaches an outside array and fresh otherwise (`refused/cost-self-sum.kava`, `refused/cost-self-sum-left.kava`, `refused/cost-self-sum-callee.kava`, `refused/cost-self-sum-two-locals.kava`, `refused/cost-self-ternary.kava`, `refused/cost-self-negate.kava`, `refused/cost-self-max.kava`). A name grown by `+=` or `n = n + e` that holds a number (each value it is given a number, a length, or a sum of those) is no grown string, so an i64 counter `n = n + 1` costs nothing (`kava/tests/cost/kept.kava`). A nested function's parameter is a size of its own, whatever its calls pass. A call of a claimed function walks its claim's size with the call's arguments for its parameters: `total(ys)`, where `total` claims `linear(vs.length)`, walks `ys.length` (`refused/cost-callee-size.kava`). A claim's size names its roots, the names in it that aren't a field: `xs` of `xs.length`, never `length` (`refused/cost-required-field-word.kava`). A root is a parameter of the function (above). A size counts as named when it is a parameter of the claimed function whose name is a root of its claim, or a parameter the body never writes that one conjunct of the function's own `requires` (a clause with no `||`) bounds by a root or its length, `k <= n`, `k < n`, `n >= k` or `n > k`: KavaContracts proves the `requires` at every call, and the claim's size and the clause are both read at entry (`kava/tests/cost/required.kava`). The clause is the function's own, found by its place, never a nested function's of the same name (`refused/cost-required-nested-name.kava`). A bound missing, reversed, on another word, on a parameter the body writes, or on a nested function's parameter is refused (`refused/cost-required-missing.kava`, `refused/cost-required-reversed.kava`, `refused/cost-required-other-word.kava`, `refused/cost-required-written.kava`, `refused/cost-required-shadowed.kava`). A length is never bounded this way, since the body may grow its array. A local's value is traced, for the sizes it is walked by, through KavaBindings.size_sources: a name, a length, a copy no longer than its source (`.slice(...)`, `.map(...)`, `.filter(...)`, `[...ys]`, `Array.from(ys)`), an array written out (each item's own size, a spread's length, so an element read of it, `box[0]`, carries what its items reach and is refused when they reach an outside array: `refused/cost-traced-literal-product.kava`, `refused/cost-traced-literal-unnamed.kava`), a concatenation (`xs.concat(ys)`, `[].concat(ys)`), a sum or difference, each branch of a choice (`c ? ys : xs` is as long as either, so both must be named: `refused/cost-traced-choice.kava`), a part by a number (`e / 2`, `e * 2`, `Math.floor(e)`), `Math.min` and `Math.max` (at most their sum), and numbers (`kava/tests/cost/traced_open.kava`). A value of any other shape that reads a variable reaching an array outside the function is refused where it is walked: an element (`ys[0]` used as a size), a helper's result (`id(ys)`), a product (`xs.length * xs.length`) or a power (`2 ** xs.length`) (`refused/cost-traced-element.kava`, `refused/cost-traced-helper-return.kava`, `refused/cost-traced-square-bound.kava`, `refused/cost-traced-doubling-power.kava`). A product's degree isn't multiplied yet, so a product of sizes is refused under any class. A value that reads none (`[]`, a literal, `new Array(8)`) is fresh, built in the body, and its size is taken as at most n, which the runner measures. A `for ... of`'s item is sized by its array's items, never by the array: a row of `grid` may be any length and a number of `xs` any value, whatever `grid.length` and `xs.length` are, so a walk of an item (`for (const c of row)`, `j < row.length`, `i < x`, a claimed callee given `row`, a local given `row.length`) is refused where it is walked when its array reaches outside the function, as an element is, and no claim form names an item's size yet (`refused/cost-nested-row-walk.kava`, `-row-bound`, `-row-callee`, `-row-length-local`, `refused/cost-nested-item-bound.kava`, `-destructured-item`). A rest in a loop's head (`for (const [...rest] of grid)`) copies each item, so it is refused the same way (`refused/cost-nested-rest-head.kava`). An item stored into a local is still an item: an element or an item of a local (`h[0]`, `m.get(0)`, `for (const r of h)`) is as large as each value stored into it by a method that may store (any but the cost table's methods that keep their receiver, so `push`, `set`, `add` and every method kava doesn't price) or by an index write (`h[0] = row`), so a row laundered through a fresh holder is refused where it is walked (`refused/cost-nested-holder-push.kava`, `-holder-map`, `-holder-grid`); the holder's own length is fresh as before. Every walk in an unclaimed function a claimed one calls, at any depth, is held to the caller's claim: kava reads each unclaimed function once, for the sizes of its parameters its loops, walks and calls run over, and a call of it walks each through the argument it passes, so `h(ys)` under `cost linear(xs.length)`, where `h` walks its parameter, is refused, naming `ys.length`, and `h(xs)` is not (`refused/cost-unclaimed-helper-unnamed.kava`, `-deep`, through a second helper; `kava/tests/cost/unclaimed.kava`). A walk there of anything no parameter gives (a top-level array), or that kava can't trace, refuses the call, and so does an unclaimed function that walks its parameters handed on as a value. The item rule holds there too: there a parameter's items are an outside array's, so `walk(grid)` whose body walks each row of its parameter is refused at the call (`refused/cost-nested-callee-item.kava`). A nested function's parameter (a callback's item, `grid.forEach((row) => ...)`) is no parameter of the claimed function, so the refusal of a walk of it suggests no claim term (`refused/cost-nested-callback-row.kava`). An item read but not walked (`row[0]`) walks nothing, an item of an array written out in the loop's head (`for (const k of [ys.length])`) is as long as its items, rows stored into a holder and only indexed, a fresh array stored and walked, and an unclaimed helper that walks its parameter but no item keep their verdicts (`kava/tests/cost/nested.kava`), and an item of a fresh array is fresh. A fresh value is taken as at most n, and that holds by an allow-list, not by assumption. A fresh array whose length is priced (walked, sorted, joined, spread) is measured, and its length may grow only by `b.push(e)` with one argument (a spread push only outside any loop) or `b[b.length] = e`, each run at most once a trip of one loop the local lives across; a fresh literal written as a loop body's first statement (`buf = []`) resets it each pass, so only the loops inside that one count (`reset` in `kava/tests/cost/fresh.kava`). An index write by the counter of `for (let i = 0; i < b.length; i++)`, the counter written nowhere else, stays below the length and is free when every value put into `b` is a number or a boolean by its shape, and a loop walking `b` may make it (`overwritten`); an overwrite of other items may grow one (a string doubled) and is refused (`refused/cost-fresh-overwrite-strings.kava`); any other index write is refused, saying how to make it provable (`refused/cost-fresh-index-overwrite.kava`, `refused/cost-fresh-index-sparse.kava`). Methods that reorder or shorten it (`sort`, `reverse`, `fill`, `pop`, `shift`) are free; any other method that may grow it is refused (`refused/cost-fresh-splice.kava`, `refused/cost-fresh-push-spread.kava`). A measured array is held by no other value: an alias that grows it (`const a = b; a.push(y)`, `refused/cost-fresh-alias-push.kava`, counted through a counter: `-alias-counter`), an array or object written out that holds it (`refused/cost-fresh-held.kava`), another value's method or an index or member write that stores it, a function the program declares that is passed it (`refused/cost-fresh-passed.kava`), and a callback or nested function that names it anywhere but as a receiver (`refused/cost-fresh-captured.kava`; `looked_up` reads `b.length` in one) are each refused; an alias that only reads it is kept (`spread`). A local grown so is given only fresh values, never another's. An array measured by its items (`const row = rows[0]`, `m.get(0)`) has no store into any item (`refused/cost-fresh-map-item-push.kava`). A local written from its own value is written so at most once, or stepped by a number in one loop (`n = n + 1`, as `n++` is). The older refusals keep their words: a push in nested loops (`refused/cost-fresh-nested.kava`, sorted: `refused/cost-fresh-nested-sort.kava`), a counter stepped in nested loops (`refused/cost-fresh-self-counter.kava`), a value written from itself each trip (`ys = ys.concat(zs)`, `refused/cost-fresh-self-concat.kava`), and a push in a callback, whose calls kava can't count (`refused/cost-fresh-callback-push.kava`). A row made fresh on each pass of an outer loop is grown by its inner loop alone, so it holds (`kava/tests/cost/fresh.kava`, beside each near miss). A function's returned array is no fresh value: its size is untraced, so walking it is refused, and `new Array(k)` and `Array.from` are unpriced. `cubic` is refused until built (`refused/cost-cubic.kava`). Any other word is refused, naming the five classes (`refused/cost-unknown-class.kava`). The old spelling `cost O(n) where n = e` is refused, naming the new one (`refused/cost-old-spelling.kava`).

Every claim needs a `size` generator beside its function, which builds the arguments at size n (`refused/unenforced-cost-no-size.kava`):

```js
function dedupe(xs: string[]): string[] cost linear(xs.length) { ... }

size dedupe(n) {
  const xs = [];
  for (let i = 0; i < n; i++) xs.push("w" + Math.floor(i / 2));
  return [xs];
}
```

A claim is checked twice. The static check gives each cost a degree, a power of n and a count of log n factors, so n log n sits between linear and quadratic, and a loop round a sort is n^2 log n, past every class. It gives each loop n trips unless it is bounded by a literal, its counter typed or not, `for (let j: i64 = 0; j < 8; j++)` with `j` written nowhere in its body (`kava/tests/cost/typed_counted.kava`; a typed counter bounded by a size still runs n times, `kava/tests/cost/typed_cliff.kava`), or log n trips when its counter doubles from a whole number up to a bound, `for (let w = 1; w < n; w = w * 2)` with `w` written nowhere in its body (`kava/tests/cost/doubling.kava`; the campfire's painter_sort, a bottom-up merge sort, motivated it), or log n trips when it halves the gap between two integers as a binary search does: `while (lo < hi)` round exactly `const mid = M;` and `if (c) A; else B;`, `lo` and `hi` declared `let` with `i32` or `i64` (found by their bindings, wherever the declaration is), A and B each one update, one of `lo` and one of `hi`, and neither written anywhere else, by their bindings: before or after the loop, or in a function it calls (`refused/cost-halving-written-elsewhere.kava`). Its gap is read as a counting loop's is: `lo`'s first value is the floor, at least 0 as a `for`'s must be, and `hi`'s first value the ceiling, traced to a size the claim names, so `hi = ys.length` with `ys` unnamed, or a power of a length, is refused (`refused/cost-halving-unnamed-range.kava`, `refused/cost-halving-power-range.kava`; `kava/tests/cost/traced_open.kava`'s `searched` is the near miss). A binary search's gap is two integers, so the growth rules don't apply to it. An integer conversion keeps its value or traps, so a walked size read through `toI32(...)` or `toI64(...)` is the size inside it (`let hi: i32 = toI32(xs.length)`). The midpoint and its updates go together, so every trip at least halves the gap: the lower midpoint `divTrunc(lo + hi, 2)` takes `lo = mid + 1` and `hi = mid - 1`, and as `Math.floor((lo + hi) / 2)` also `hi = mid`; the upper midpoint `divTrunc(lo + hi + 1, 2)` or `Math.floor((lo + hi + 1) / 2)` takes `lo = mid`, `lo = mid + 1` and `hi = mid - 1` (queens' start_at). Any other shape runs n times, so a `cost logarithmic` claim on it is refused, naming the fix (`refused/cost-halving-stands-still.kava`, a lower midpoint with `lo = mid`, which can stand still). It prices each call from the cost table, a method only on a receiver it traces to an array, a string, a Set or a Map (a literal, a parameter, a builtin, a typed local, a local given one, or an element or a keeping method's result of one); a method on anything else (an object, a field, a function's result, `?.`) is unpriced (`refused/cost-unknown-receiver.kava`), and so is a call of a value an element or a call gives (`fs[0]()`, `m.get("g")()`): a call kava can't resolve to a function is refused (`refused/cost-value-call-element.kava`, `refused/cost-value-call-lookup.kava`). Calls resolve by binding, never by the name's spelling: a call reaches a declared function only when its callee's binding is the one that function's `function name(...)` declaration makes, never written again. A callee bound to a parameter, a local, a destructured name or a loop's name is a value kava can't resolve, even when a declared function shares its name, so its call is refused too (`refused/cost-call-binding-pattern.kava`, `-capture`, and `-priced`, where the shared name would have priced a linear call as constant; `kava/tests/cost/by_binding.kava` calls the declared functions themselves). A name declared as a function more than once anywhere in the program, nested and top-level or twice, binds no function a call can reach: its calls are value calls too (`refused/cost-call-binding-twice.kava`; `kava/tests/cost/by_binding_unique.kava` gives each its own name). A declared function handed on as a value, a callback (`xs.forEach(helper)`), costs as a call of it and is a call in the graph recursion is found by, so a callback that calls back into its caller is refused as recursion (`refused/cost-callback-recursion.kava`, `-named`; `kava/tests/cost/callback_named.kava` maps by a declared function); a claimed function handed on so is refused, since kava can't read what its claim's size is given. The check also refuses a point that costs more than the claim, naming the loop, the point and the fix (`refused/cost-cliff.kava`, `refused/cost-nested-loops.kava`, `refused/cost-constant-loop.kava`, `refused/cost-grown-string.kava`, `refused/cost-callback.kava`, `refused/cost-claimed-callee.kava`). A claim is exact, not an upper bound: one looser than the cheapest class that holds the function's dearest point is refused at its `cost`, naming that class, so `cost quadratic(xs.length)` on a body proved linear says to claim `cost linear(xs.length)` (`refused/cost-loose-claim.kava`; `kava/tests/cost/dedupe.kava` is the same function claimed exactly). There is no class past quadratic to raise a claim to (`refused/cost-cubic.kava`). Then `kava/cost.shale` counts the work under node at n, 2n, 4n and 8n and fails a claim whose counts grow faster than its class: linearithmic's ratio a doubling is 2(k+1)/k at n = 2^k, and logarithmic's (k+1)/k, a constant step a doubling.

Cost is where Kava is strictest. In a claimed function, and in every function its calls reach, a call the cost table doesn't price is refused: a method it doesn't name, a class's own method, and a function the program doesn't declare, such as `parseInt` or `String` (`refused/cost-unpriced-method.kava`, `refused/cost-unpriced-helper.kava`). A call inside a loop of a helper with no claim that isn't constant is refused (`refused/cost-unclaimed-callee.kava`), and so is a call that reaches a recursive function (`refused/cost-recursive.kava`, `refused/cost-recursive-helper.kava`). An owned string's append is constant, amortized; a plain string's is linear (`kava/tests/cost/owned.kava`).

Some sizes are held wherever they are written, not only in a loop. A write of an array's `length` (`xs.length = k`, a compound write, `++`, `--`) anywhere in a claimed function or in any function its calls reach is refused, whatever its receiver, before, in or after a loop, since nothing bounds the size it sets; a record parameter's `length` field, written in the claimed function's own scope, is named as one, with the fix of a field of another name (a nested function's own name hides it: `refused/cost-length-write-nested-name.kava`) (`refused/cost-length-write-before.kava`, `-alias`, `-helper`, `-squared`; `kava/tests/cost/length_read.kava` reads it). A spread walks its operand, so the operand must trace to a size the claim names, as a walking builtin's receiver must (`refused/cost-spread-unnamed-push.kava`, `-copy`), and a rest in a destructuring (`const [a, ...rest] = ys`, or one before `of`) copies its source, priced as a spread of it (`refused/cost-rest-unnamed.kava`, `refused/cost-rest-constant.kava`; `kava/tests/cost/spread_named.kava` spreads and rests the walked array). `join` repeats its separator between every item, so one that isn't a string literal is unpriced (`refused/cost-join-separator.kava`). A function or constructor the table doesn't price is refused first, naming itself, before a loop around it is judged (`refused/cost-new-array-in-loop.kava`).

The shapes the cost check reads are an allow-list, refused before any claim is judged (`KavaCostCheck.shapes_held`). In a claimed function, in every function its calls reach, and in every function written inside either (a nested function, a callback), a parameter is a plain name, with its type, and nothing else: a pattern, a default value or a rest parameter is refused, since its copy or its walk runs where the check doesn't look. Port one by taking the parameter by name and destructuring it in the body, or by passing the value at every call (`refused/cost-param-pattern.kava`, `-callback`, `-nested`, `refused/cost-param-default.kava`, `-claimed`, `-walk`). A rest stands only at the top of `const [a, ...r] = name` or `for (const [a, ...r] of name)`, where it is priced as a spread of that name; a rest nested in a pattern, in an object pattern, or in an assignment is refused (`refused/cost-rest-nested.kava`, `-object-pattern`, `-nested-helper`, `-assigned`). Adversarial pass 13 found each shape a lie hid in; `kava/tests/cost/shapes.kava` holds its near misses and the ports.

A default value in a destructuring pattern, anywhere in those functions (a `const`, a `let`, a loop's head, a `catch`, nested), is a literal (a number, a string, a boolean, `null`, `undefined`) or nothing. A default runs each time its pattern is given `undefined`, which in a loop's head is every trip, where the check didn't price it. Port one by reading the item and testing it in the body, `const v = a === undefined ? d : a`, where the check prices `d` on every trip. Adversarial pass 14 found it (`refused/cost-pattern-default-head.kava`, `-object`, `-claimed`, `-body`; `kava/tests/cost/shapes.kava`'s `literal_default` and `tested_default` are the near misses). A fault names what runs again as it runs: a binary search's loop log n times, a sort's comparator n log n times (`refused/cost-halving-walk-message.kava`, `refused/cost-comparator-walk-message.kava`), and a fix names the size a spread or a rest copies (`refused/cost-rest-constant.kava`).
**[Status: Unverified]** Code that claims a cost says what each value is: every parameter of a function the cost check reads carries its type, and a value turns into text only when its type is a scalar. Kava traces how big a value is; it no longer guesses what a value is.

The second half, conversions, holds now. Of the first half, a claim's measured parameters are typed (section 2.11); every other parameter of a function the cost check reads is not yet held to a type. The conversions JavaScript makes by itself are an allow-list in typed code, with one home, `roc/KavaCoercions.roc`, and each refusal names the fix. A coercion's fault is reported only when no other type rule refuses, so an older rule's more precise fix comes first.

| Site | Takes |
|---|---|
| `+` with a string side, a template's slot | a number, an i32, an i64, a boolean or a string |
| `+` with no string side, `-`, `*`, `/`, `%`, `**` | two numbers, or two bigints |
| `<`, `<=`, `>`, `>=` | two numbers, or two strings |
| a unary `+` or `-`; `Math`'s arguments | a number |
| `String(x)`, `Number(x)` | a scalar or a bigint |
| a string method's arguments | a scalar |
| a computed key, `o[k]` | a string or an integer |
| `join`'s items | scalars (`join` each row of a grid in a loop) |
| `sort`'s items, with no comparator | strings (JavaScript sorts numbers by their text: pass `(a, b) => a - b`) |

`refused/type-coerce-*.kava` holds a refusal for each site, and `kava/tests/coercions.kava` their near misses.

The cost table is `KavaCost.builtins` in `roc/KavaCost.roc`, 47 methods. A method is found by its name, whatever its receiver.

| Methods | Of | Cost |
|---|---|---|
| `includes`, `indexOf`, `lastIndexOf` | Array, String | the receiver's length |
| `sort` | Array | n log n of the receiver's length, n·⌈log2 n⌉ counted, the comparator run n log n times |
| `shift`, `join`, `fill`, `reverse` | Array | the receiver's length |
| `map`, `filter`, `forEach`, `reduce`, `some`, `every`, `find`, `findIndex` | Array | the receiver's length, the callback run once an item |
| `toUpperCase`, `toLowerCase`, `trim`, `split`, `startsWith`, `endsWith` | String | the receiver's length |
| `unshift`, `splice` | Array | the receiver's length and the argument count |
| `concat` | Array, String | the receiver's and every argument's length |
| `slice` | Array, String | the result's length |
| `get`, `set`, `has`, `delete`; `has`, `add`, `delete` | Map; Set | one (hashed) |
| `push` (amortized), `pop`, `at`; `at`, `charAt`, `charCodeAt` | Array; String | one |
| `floor`, `ceil`, `round`, `trunc`, `abs`, `sign`, `sqrt`, `pow`, `min`, `max`, `random` | Math | one |

For the static check alone, the four conversions and `new Set()` and `new Map()` are constant, and `new Set(v)` and `new Map(v)` are linear in `v`'s length.

### 2.12 Ghosts

`ghost let x = e;`, `ghost <statement>`, `ghost { ... }` and a class's `ghost f = e;` are code for checking that strip mode deletes. Ordinary code may not read, write or redeclare a ghost, and a ghost may not write ordinary state (`refused/ghost-read.kava`, `refused/ghost-field-read.kava`, `refused/ghost-name-declared.kava`, `refused/ghost-writes-ordinary.kava`; accepted forms in `kava/tests/ghosts.kava`).

### 2.13 Checked mode's guards

Checked mode guards a typed parameter only where untyped code calls typed code: a call by name of a declared function with a typed parameter, from the body of an untyped function (one with no result type), goes through a wrapper that checks each typed argument, `$kava_edge_f(f)(...)`, and fails with `kava: type n: i32 failed (file, line n)`. A call from typed code, or from a typed program's top level, has no guard: the type rules prove every such argument, so a guard there would only cost. The function's entry has none either. `roc/KavaOutput.roc`'s expect counts the guards of a small program; `kava/tests/drafts/violations.kava` shows each one fire. Motivated by the campfire port, where a typed array parameter walked at every call of a small helper in a loop took the run from 2 seconds to 112, and by the bank port, whose check stayed out of kava's tier for it (`kava/bank.shale`).

Methods, constructors and arrow functions keep their guards at their entry for now, since a call of one isn't found by its name. A result's and a typed `let`'s guards stay where they are: their values come from typed code.

### 2.14 Maps and Sets

`Map<K, V>` and `Set<T>` are typed, their keys and items only `string`, `i32` or `i64`: a `number` key may be NaN or -0, and an object is keyed by its identity, which no type says, so either is refused with the fix, key by a string or an integer id (`refused/map-key-number.kava`). Motivated by the bank port's dictionary of accounts by name (`kava/tests/bank/map.kava`). `kava/tests/maps.kava` shows the accepted forms.

| Use | Rule | Test |
|---|---|---|
| `new Map()`, `new Set()` | typed only where a typed place gives it its type, as an empty `[]` is | `refused/map-no-type.kava` |
| `new Set(xs)` | a `Set<T>` at a place typed `Set<T>` when `xs` is a `T[]` (its items copied in; an array written out there is held to `T`); any other is unknown | `kava/tests/set-of-array.kava`, `refused/set-of-array-other-type.kava` |
| `m.set(k, v)`, `s.add(x)` | each key, value and item held to its type; the answer is the Map or the Set | `refused/map-value-mismatch.kava`, `refused/set-item-mismatch.kava` |
| `m.get(k)` | the value type; a key the Map doesn't hold traps | `kava/tests/trap-missing.kava` |
| `m.has(k)`, `m.delete(k)`, `s.has(x)`, `s.delete(x)` | `boolean` | `kava/tests/maps.kava` |
| `.size` | `i64` | `kava/tests/maps.kava` |
| `for (const k of m.keys())`, `m.values()`, `for (const x of s)` | each name has the key's, the value's or the item's type; `keys()` and `values()` are walked in place, never kept | `kava/tests/maps.kava` |
| any other method | refused, naming those the rules know | `refused/map-unknown-method.kava` |

**`get` of a missing key traps**, as an item read outside its array does: the trap is `get`'s meaning, `kava: get of a key the Map doesn't hold: `get` (trap-missing.kava, line 4, column 12)`, and js-x86 compiles the same test. A typed Map holds no `undefined`, so `get` has the value type exactly, never a maybe; a program that can't know the key is there asks `has` first (`counts.has(w) ? counts.get(w) + 1 : 1`). The choice keeps a Map's read as strict as an array's, with no optional type in the language yet; **[Status: Planned]** a Result-giving lookup can come with tagged unions.

A typed Map's `take(k)` moves a value out, as an untyped Map's does (section 2.10): its key is held to the Map's key type, its answer is the value type, and a key the Map doesn't hold traps as `get`'s does (`kava/tests/trap-take-missing.kava`, which js-x86 compiles too). `for (const [key, value] of m)` and `of m.entries()` over a typed Map type each name by the Map's (`kava/tests/map-entries.kava`).

A Map's values are lent as an array's items are (section 2.10): `m.get(k).balance += 5` changes the value in place. Strip mode writes the plain methods; checked mode wraps each `get` in `$kava_held(...)`. The cost table prices `get`, `set`, `has` and `delete` (and a Set's `has`, `add` and `delete`) at one, hashed.

### 2.15 Contracts: `requires` and `ensures`

A declared function's `requires e` and `ensures e`, between its result's type and its body, are proved statically (`roc/KavaContracts.roc`), and a program whose contracts aren't all proved is refused, naming the clause, why and the fix. Neither mode writes a check of a contract: strip mode deletes it as it deletes every annotation, and checked mode adds no guard, since the proof is the enforcement. Motivated by the rasterizer's span fill, whose `0 <= from <= to <= width` lets compiled code drop a bounds check per pixel.

**What is proved.** Each `requires` at every call of the function, the call's arguments standing for its parameters, from what the caller knows there; each `ensures` at every `return`, `result` standing for the value returned and `old(p)` for the parameter `p` as the function was entered (a parameter of an integer type). A function with an `ensures` ends each way out with a `return`. A caller takes a callee's `ensures` as a fact about the call's value.

**The fragment.** A clause is integer comparisons (`<`, `<=`, `>`, `>=`, `===`, `!==`) of integer expressions, joined by `&&` and `||`. What is known at a place is each integer variable's interval and bounds on the differences of pairs of variables (`x - y <= c`), taken from:

- integer literals, a top-level `const` whose value is one integer (from literals and the constants above it, `const K: i64 = 16;`, unless the function declares its own `K`, and a clause may name one), an `i32` or `i64` parameter's range, a `let`'s or a `const`'s declared `i32` or `i64` range (whatever is written to it: `let x0: i64 = xs[0]; if (x0 < 0) x0 = 0;` knows `0 <= x0`), the function's own `requires`, a call's result type and its callee's `ensures`, `toI32(e)` and `toI64(e)` (within the type's range), and an array's or a string's `.length` (at least 0; every length's fact is forgotten at any call but `Math`'s and the conversions, since an alias, a record's field or a capture may reach the array, and an array's when it is assigned: `refused/contract-length-alias.kava`, `refused/contract-length-holder.kava`);
- assignments, through `+`, `-`, `*`, `%` by a positive constant, `divTrunc(a, b)` with `b` at least 1, `x & c` with a constant `c >= 0` (within `0..c` whatever `x` is, since `&` takes ToInt32's bits), `-x`, `c ? a : b`, `Math.min` and `Math.max`; `x - y` is bounded by what is known of the pair (`requires a <= b` knows `0 <= b - a`), `x = y + c` relates `x` and `y`, `x = Math.min(a, b)` relates `x` to each argument, and `x += c`, `x++` move every fact about `x`;
- the conditions of each `if`, `while`, `for`, `&&`, `||` and `?:` on the path, and a loop's failed test after it (unless it can `break`).

A loop forgets at its head what its body writes, except that a variable the body only counts up keeps its lower bound (one it only counts down, its upper bound): `for (let i = 0; i < n; i++)` knows `0 <= i` and `i < n` inside. A variable the body only moves toward zero, by `x = divTrunc(x, c)` or `x = x % c` with `c` a literal at least 1, keeps its interval widened to take 0, so a value at least 0 stays so: `while (v > 0) { digit(v % 16); v = divTrunc(v, 16); }` knows `v % 16` is in 0..15 when `0 <= v` before the loop (`kava/tests/contracts.kava`'s `digit_sum`; `refused/contract-toward-zero-negative.kava` is the same with no `0 <= v`). Where two paths meet, a pair's bound is kept at the larger of the two paths' bounds, a path's intervals counting toward it. A pair's bound is read directly, from the two intervals, or through one variable between, and at most 64 pair bounds are held at once (a new one past that is dropped, losing a fact, never claiming one), so the prover's cost is linear in the program. `x = Math.min(a, b)` also knows `x <= a` and `x <= b` (and `Math.max` the other way), so `to = Math.min(width, ...)` proves `to <= width`.

**Refused, each with its fix:** a clause the facts don't prove, naming what is known (`refused/contract-requires-unproved.kava`, `refused/contract-ensures-unproved.kava`); a value outside the fragment, a number that isn't an integer (`refused/contract-number.kava`), a call whose result nothing bounds (`refused/contract-call-result.kava`), a mask that may be negative (`refused/contract-mask-negative.kava`) or a divisor not known to be at least 1 (`refused/contract-divisor-unknown.kava`); a difference whose pair nothing relates (`refused/contract-difference-unrelated.kava`); a typed variable that only its type bounds (`refused/contract-typed-unnarrowed.kava`); a constant a function's own declaration shadows (`refused/contract-constant-shadowed.kava`); a loop-carried value with no bound (`refused/contract-loop-carried.kava`); a function with an `ensures` that can reach its end (`refused/contract-no-return.kava`); a contract on anything but a declared `function` (`refused/contract-on-arrow.kava`); and a function with a `requires` taken as a value, whose calls nothing could prove (`refused/contract-as-value.kava`). A variable another function writes is unknown. Accepted forms are in `kava/tests/contracts.kava` and `kava/tests/contracts-gaps.kava`; `canvas/queens/queens.kava`'s `is_safe` carries one, and `kava/lib/raster.kava` several (`span_fill`'s clip, `floor_div`'s positive divisor, `edge_column`'s positive height, the byte `add_clamped` and `fnv_step` take).

`result` is reserved for these clauses, so a variable may not be named it (`refused/result-named.kava`).

### 2.16 Read but refused until enforced

These are parsed so that their checked code can be tested in `kava/tests/drafts/`, and every program that uses them is refused.

| Annotation | Test |
|---|---|
| `invariant e` on a loop or a class | `refused/unenforced-loop-invariant.kava`, `refused/unenforced-class-invariant.kava` |
| a cost claim on a loop | `refused/unenforced-loop-cost.kava` |
| a type on a ghost, a static field or a pattern | `refused/type-in-ghost.kava`, `refused/unenforced-type.kava` |

### 2.17 Expects

`expect e;` states an example beside the code, as Roc's top-level `expect` does: `expect count_squares(cells_of(map), width_of(map)) === 1;`. It stands at the program's top level alone; one inside a function, a loop or a block is refused, and so is `expect { ... }`, Roc's block form, until a program needs it (`refused/expect-in-function.kava`, `refused/expect-in-block.kava`, `refused/expect-block.kava`). `expect` is kava's word: a program may not use it as a name (`refused/expect-named.kava`). An expression that starts with `(`, `[` or `-` must follow a `;`.

Every expect ends with its own `;`, at the end of the file too (`refused/expect-without-semicolon.kava`, `refused/expect-ends-file-without-semicolon.kava`). An expect may take several lines, but a line of it that starts outside every bracket with `(`, `[`, `+`, `-` or a template is refused: JavaScript joins such a line to the one before, so it is the next statement a missing `;` swallowed (`refused/expect-joins-line.kava`, `refused/expect-joins-minus.kava`; `kava/tests/expects.kava` holds the near misses).

**An expect only reads.** It may not assign (`=`, `+=` and the rest), step a value (`++`, `--`), hand a value over or lend it for change (`own`, `inout`), or call a method that changes what it is called on (`push`, `set`, kava's `take` and the rest of `roc/KavaOwnershipHolds.roc`'s `changing_methods`), so the program runs the same with its expects as without them. The check reads the expect's tokens alone: a write anywhere inside it is refused, an arrow function's body included (`refused/expect-assigns.kava`, `expect-adds-to.kava`, `expect-increments.kava`, `expect-hands-over.kava`, `expect-lends-for-change.kava`, `expect-pushes.kava`, `expect-takes.kava`, each beside `kava/tests/expect-reads.kava`, which reads the same values).

The rules read `e` as ordinary code of the top level, where it stands: ownership, contracts and the cost check judge it as they judge any top-level statement (it may call claimed functions; it is not itself claimed). In a typed program `e` must be a boolean (`refused/expect-not-boolean.kava`); in an untyped one it is held to nothing more than the top level is.

Strip, checked and counted modes erase every expect, its line kept, so a program prints exactly what it prints without them. The output is not always the same bytes as the program's without them: a helper an expect's `take` or conversion called for is still written, and counted mode's table keeps the sites inside an expect, none of which runs. The compilers' tree has none either: no backend meets an expect.

**Test mode** (`mode=test`) writes the checked build with each expect kept as a check where it is written, `$kava_expect("<file>, line <n>", "<e>", () => (e))`, so the checked edits inside `e` stay with it. Each expect runs where it stands, reading the program as it is at that line, as the passes judged it. One that is not `true`, or that throws, is kept as `expect failed (<file>, line <n>): <e>` (with `(it threw: <message>)` after a throw), and the run goes on; once the top level has run, every failure is printed in the order the expects ran, and the program exits 1 if any failed (`kava/tests/expect-runs.kava` and its `.test.out`). A trap in an expect still ends the run, as a trap anywhere does. `kava/kava.shale`'s `program=` takes a `.program` manifest in place of `file=`, and names each failure by its own file and its line there (`kava/tests/expect-program.program`).

**Where this differs from Roc.** `roc test` runs a program's top-level expects and never its `main`, then reports each failure and exits 1 (checked with the pinned Roc). JavaScript's top level is its `main`: its declarations and its effects are one sequence, so an expect can't see the program's functions and values without running it. Test mode therefore runs the top level, each expect in its place, and prints whatever the program prints.

### 2.18 Constructs refused by name

A construct of the subset that is costly for the compilers and has a cheap rewrite is refused by kava in every program, its fix named, plain JavaScript in a `.js` file included. The interpreter and js-x86 still run it in a `.js` file given to them directly, which doesn't pass through kava; `kava/programs.shale` holds each corpus program kava refuses to its refusal (`CORPUS_REFUSED`).

| Construct | Why, and the fix | Test |
|---|---|---|
| a labelled `continue`, `continue outer` | it jumps back across loops, so every loop's optimizations (a value's register, a hoisted computation) would have to allow for one more way back in. `break` out of the inner loop instead; if the outer loop's body goes on after it, set a flag before the `break` and test it there with a plain `continue`. A labelled `break` is a plain forward exit, and stays | `kava/tests/refused/continue-labelled-for.kava`, `kava/tests/refused/continue-labelled-for-of.kava`; `kava/tests/jumps.kava` holds the near misses and the fix |

## 3. Decided, not yet built

Each item is decided and not yet built, or built in part, each part tagged. Where today's compiler differs from a decision, the item says how, since a port written now should already follow the decision.

### Errors and traps

**[Status: Built]** In checked mode, js-x86 and js-to-wasm (section 2.4; `wasm/tests/traps/`).

**[Status: Decided]** Errors that a program handles go through Result-style tagged unions. Builtins that can fail, such as `JSON.parse`, get versions that return a Result once unions land.

### Tagged unions

**[Status: Decided]**

```js
type Txn = { tag: "deposit", amount: i64 } | { tag: "close" };
```

A `switch` on `.tag` must name every case. A program drives them, as every feature here is driven: the text race's Roc twin, whose pen, pieces and fits are Roc tag unions (`benchmark_races/text/README.md`). They come after item loans' part B (`kava/LOANS.md`).

### Functions

**[Status: Decided]**

A function type is a function header with its name and body removed:

```js
function(own Account, i32): Account cost constant
```

Closures capture by value. A closure may read a captured variable, and reassigning one is refused. Today an untyped closure may reassign what it captures, as JavaScript allows.

**[Status: Built]** Until function types land, typed code that meets a function value is refused, and the refusal says so and gives the fix: a closure a function returns, used by its method or its call (`refused/closure-returned.kava`, `refused/closure-held.kava`), a function passed as an argument and called by its parameter (`refused/closure-passed.kava`), and a typed function that returns a closure (`refused/closure-typed-maker.kava`). The fix keeps the closure's state in a record and passes it to named functions (`kava/tests/closure-state.kava`, the near miss), as the city port did (benchmark_races/city/README.md, "Porting by refusal").

### Field loans

**[Status: Planned]** A record update (section 2.6) makes a new record; done in place when `a` is owned is a compiler's choice still to make, and a record with a field that can change waits on it.

**[Status: Decided]** `inout` takes a field path, `helper(inout bank.accounts)`, when the holder is itself owned or `inout`, so a helper borrows only the part it changes. A path never goes through a lent value or an array item. Today only a plain name may be `inout`. Motivated by the bank port, which had to lend the whole record.

### Modules

**[Status: Decided]**

Plain ES `import` and `export` between `.kava` files is the only module system, with no includes and no globals shared across files. Each file is checked with the types, ownership and cost summaries its imports export; x86 and wasm compile the whole program. Motivated by the raster kernel's check, which pastes `canvas/campfire/campfire.kava` and `raster.kava` into one program today.

### Integer operations

**[Status: Built]** `wrapI32` and `divFloor` are built, and `wrapI64` is refused by decision (section 2.3).

### Index reads of arrays and records

**[Status: Built]** An index read of an array of scalars, or of records whose fields are all scalars, is built (section 2.6). **[Status: Decided]** One into an array of arrays, or of records with a field that can change, stays refused, since the item would be shared, except in the proved loop-counter pattern: `for (let i = 0; i < xs.length; i++)` over that same array, with `i` not reassigned in the body. Today every such read is refused (`refused/array-item-read.kava`), and queens.kava's events and solutions, and the wasm ports, go through a walk helper instead.

**[Status: In progress: QUEUE.md, "Needs item loans"]** The loan of one item, `f(lent xs[i])`, which rocco's port needs, is designed in `kava/LOANS.md`, with its decided questions: field loans from a plain root come under its root rule, and a bare read of a record whose fields are all scalars, which is a loan (below), will be written as one, `lent`, or as an explicit copy, in a later lane.

**[Status: Decided]** An item read out of an array of records, even one whose fields are all scalars, is lent, not copied, since in JavaScript `const r = held[i]` names the same object as `held[i]`. Today typing (`KavaTypingShapes.is_read_by_index`) treats such a read as a copy, while ownership (`KavaOwnershipHolds.are_items_values`) treats the item as lent. The rule moves to one home, which both read, and typing follows ownership.


### Style guidance

**[Status: Guidance]** This is guidance, and no rule enforces it. A function should be pure from the outside: it changes nothing it didn't create. Owned values are passed in and handed back, as `push(own xs, x): own number[]` does in `refused/own-used-after.kava`. A `break` that only guards the loop's own bound is a loop with the wrong bound: put the real limit in the loop's header (`for (let right = left + 1; right < width; right++)`, not a loop over `side` that breaks when `left + side` reaches `width`).

### Targets

**[Status: Decided]** The compiled targets, x86 and wasm, compile only typed Kava: a program that leaves out a type either of them would need is refused, and the refusal can name the target and the type to write. The playground's VM runs every Kava program, typed or not; strip and checked modes run it under node. Today js-to-wasm already compiles only typed Kava and takes its value kinds from the proved types (`wasm/README.md`); x86 still compiles ordinary JavaScript too (section 4), which the decision retires. **[Status: Decided]** wasm's memory will come from ownership, with frees the compiler places, and it will have no tracing collector.

### Claims pull in their callees

**[Status: Decided]** A function with a cost claim needs a cost claim on every function it calls, or the call is to a builtin the cost table prices; the refusal names the callee to claim. A claim is optional where a porter writes it, and once written it pulls in the functions beneath it, as a type pulls in every path its value takes (section 1, rule 2). Today kava instead reads an unclaimed helper's walks and holds them to the caller's claim (section 2.11), which this replaces. **[Status: Planned]** Ownership holds and contracts are to follow it in the same spirit; their rules aren't designed yet.

### Exactly N parameters

**[Status: Decided]** Every function takes exactly the parameters it declares, and every call passes exactly that many: no optional parameters (a default value), no rest parameters, and no API whose meaning changes with how many arguments it is given, since each makes the calling code hard to read. A builtin has one arity, listed once for each target that has it, and a callback written at a call takes exactly the parameters its builtin gives it (a sort's comparator takes two; built). Today kava accepts typed defaults and rest parameters (section 2.5, `kava/tests/rest-parameters.kava`), which this replaces: a rest becomes an array parameter the caller writes out, `add(checksum, texts: string[])`. The rest part may be revisited: it is optional arguments, one by one, that make calls hard to read.

**[Status: Decided, 2026-12-09]** Defaults go first, typed and untyped alike: a parameter's default is refused, and the caller passes the value, which is usually the more readable code anyway. A default in a destructuring pattern stays, but only as a literal (a number, a string, a boolean, `null` or `undefined`) or nothing, in every pattern, not only under a cost claim: `const [name, job = "retired"] = fields` reads well, and a literal neither calls nor writes anything. Why now: a call or a write inside a default ran unchecked by the contract walk, so a `requires` that js-x86 trusts as a parameter's range could be false (`function h(a = q(-7))` made `q`'s `x % 4` print 1 where node printed -3).

### Refusals say their kind

**[Status: Decided]** Every refusal starts with its kind, so a programmer knows whether to change the program or wait for the compiler: a fact the program left out (an annotation to write), a part of the compiler not built yet (refused by name, rule 5), or code or a claim that is wrong. Built as one sweep over kava's refusals, a test holding each kind (kava/LOANS.md, open question 5). Today a refusal names its area (`kava: type: ...`, `kava: cost: ...`) and not its kind.

## 4. Where each target stands

This table is for orientation and is expected to drift: each lane that moves a target is meant to update it, but trust the code and the tiers (`kava/programs.shale`, `x86/kava.shale`, `wasm/programs.shale`) over it.

| Target | Reads | Today |
|---|---|---|
| node (strip and checked modes) | `.kava` | the oracle: every built rule is enforced before a program is written out; checked mode adds the overflow traps and the ownership poisons |
| js-x86 | the subset's `.js`, and `.kava` through `js-x86 kava` | the same refusals as kava's own modes; compiles the overflow traps, an item read's bounds trap and a typed Map's `get` trap with checked mode's messages (a typed Map's values reach it as values, with no kind of their own); an implicit widening needs nothing, since every number type is a double's bits to it; compiles `take` (a Map's `get` then `delete`, an Array's `splice(i, 1)[0]`, kava's Error on anything else) and an i32's `Math.abs` trap; refuses a class's declared field until it compiles one; takes proved kinds for typed parameters, operation results, for-of items and cells declared once, so fewer kind guards (typed locals by slot not yet) |
| kava itself | a program's text as one argument | reading the program from a file is parked: the native platform (native/README.md), which kava runs on, has no way to read one, so a program is held under Linux's 128 KB limit on one argument |
| wasm | typed `.kava`, through kava's front end (`wasm/README.md`) | compiles only typed Kava; `wasm/programs.shale` compiles each program from its typed port in `kava/tests/wasm/`, held to node and to wasmtime |
| the playground's VM | the playground's programs (`playground_kava_programs/`); one marked `// Kava:` goes through kava first | runs untyped code; shows kava's refusal for a marked program (`js/README.md`); running every Kava program, typed or not, is decided (**[Status: Decided]**, section 3, "Targets") |
