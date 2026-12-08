# Item loans: `f(lent xs[i])`

The code here was written by AI coding agents (Claude), with human supervision.

This is the design for lending an array's item to a call, `f(lent worlds[k])`, and for the fixes to today's ownership rules that such a loan rests on. It is the third version of the design, after two adversarial reviews; the maintainer approved it on 2026-12-06. Like every doc here it orients and drifts: the code and the tiers are what is true, and kava/LANGUAGE.md is where each rule goes once it is built.

**Status (2026-12-07):**

| part | what | state |
|---|---|---|
| A1 | anything put into a held value is new | built on branch `item-read` (f7cc741, 460d3cd, 55e5a81), not merged |
| A2 | one call can't lend a loop's item and lend its array for change | built on branch `item-read`, not merged |
| A3 | `inout` on a `const` number is refused | designed; not built (C's D4c replaces it) |
| A4 | for-of keeps its array unchanged while its item is live | designed; its own lane, not built |
| B | the loan, `f(lent xs[i])` | designed; not built |
| C | no ownership words on numbers | designed; not built |

Branch `item-read` was cut from 279a64f, before the kava reader was split into modules (5601392 and after), so it needs a rebase before it merges, and one more cold review of A after the rebase.

## Why

Rocco's frame reads a pose out of an array by any index: a parent's pose, `worlds[(i - 1) / 2]`, and a point's node, `worlds[j % NODES]`. kava refuses that read today, because the item would be shared and it can change (LANGUAGE.md section 2.6), and a `for ... of` can't reach a parent. The loan lets a program write `f(lent worlds[k])`: the item goes to `f` with no copy, and kava proves that nothing changes it while `f` runs. Without it, rocco's port would have to flatten its poses into parallel arrays, a change kava forces that rocco.roc doesn't make (benchmark_races/rocco/README.md, "A KavaScript port").

## Terms

- **Held:** a variable whose ownership is written down: an `own const` or `own let` local, or an `own`, `inout` or `lent` parameter. A variable with none of these is **Plain**.
- **New** (fresh): a value nothing else names, such as a literal just written, a value just handed over (`own a`), or the result of a function declared `): own T`.
- **Loan:** a value passed to a `lent` parameter. The callee may only read it; today's kava already checks that.
- **Root:** the variable a loan reaches into. The root of `lent worlds[k].rot` is `worlds`.
- **Transfer:** a place where a value goes into something held (A1 lists them).
- **Kinds of refusal:** (1) needs an ownership or cost fact the program doesn't state; (2) the compiler is incomplete for now; (4) the code or the claim is wrong.

## A. Fixes to today's ownership rules

Before A, a held array could share its insides with a Plain one, for example `own const ys = xs`, or an item pushed in from a Plain array. Every backend stores records by reference, so no program printed a wrong answer. But the promise that a held value has no other name was broken, and a loan needs that promise: a loan's proof that nothing changes the item is only as good as the proof that nothing else names it.

### A1. Anything put into a held value is new (built on `item-read`)

**The holes it closes.** Each of these was accepted before A1:

| case | program |
|---|---|
| F1 | `own const ys: P[] = xs` |
| F2 | `own const ys: P[] = [...xs]` |
| F3 | `for (const e of xs) ys.push(e)` |
| F4 | one Plain record in two held arrays |
| F7 | `): own P[] { return xs; }`, with `xs` a Plain parameter |
| F8 | `const c = a; g(own a)`, where `a` is a Plain `let` |
| F9 | `a.push(...xs)`, a spread argument |
| F10 | mutual recursion returning a Plain record |

**Transfers**, where the rule is judged:

- **T1:** an `own const` or `own let` initializer.
- **T2:** an assignment to an `own let`, and `&&=`, `||=` and `??=` on one.
- **T3:** a store into a held value at any depth: `H[i] = v`, `H.f = v`, `H[i].f = v`, and every argument, spread ones included, of `push`, `unshift` and `fill` called on `H` or a part of it, and a Map's `set`'s value.
- **T4:** every `return v` of a function declared `): own T`.
- **T5:** an argument to an `own` parameter; and an argument to an `inout` or `lent` parameter whose type holds a changeable part beneath its top (an array of records or arrays, a record with such a field, a Map of such values, an instance of a class with such a field).

**New, an allow-list with one home** (kava/roc/KavaOwnershipFresh.roc on the branch). "New" is deep: every item and field of the value must be new too.

1. A value whose type is a scalar.
2. A held name of this function, handed over (`own a`, or a use the rules already count as one, such as `[a]` or `return a`) or loaned.
3. An array or record literal whose every item and field is new. A spread counts only when its items are scalars, or it is a record of scalars.
4. `new Map()` and `new Set()`; `new C(...)` when every field of `C` and its parents is a scalar, or when `C` and its parents have no method and a constructor that does nothing.
5. `take` from a held container; `slice`, `filter`, `concat`, `map` and `Array.from` whose result's items are scalars.
6. `c ? a : b`, `a || b` and `a ?? b` with both sides new; `a && b` by its right side, since its left side is the value only when it is falsy, and every falsy value is a scalar.
7. A call of a declared function or an arrow whose result is stated `): own T`; T4 checks that function's own returns, so each function is judged alone, and recursion needs no order and no fixed point.
8. An owned array's own `filter`, `slice`, `toSorted` or `toReversed`, given back to it (`ys = ys.filter(...)`).

Anything else is refused, naming the value and what would share it: a Plain name (even one holding a value just made), a part of a Plain value, a call without `own`, and a spread or copy whose items can change. Each message's suggested fix compiles; `kava/tests/fresh.kava` and `kava/tests/fresh-classes.kava` hold every fix, and 22 refusals in `kava/tests/refused/` (`fresh-*`, `item-loan-*`, `item-kept-typed`) hold the near misses. LANGUAGE.md section 2.10, "What a held value holds", says the rule as built.

**Corpus impact:** two signatures. `kava/tests/bank/bank.kava`'s `transfers` declares `): own Bank`, and `kava/tests/bank/ids.kava`'s `): own Account[]`; three refused tests hold their arrays `own`.

**What the reviews found, and what became of it.** A code review of f7cc741 and a cold recheck of 460d3cd attacked the rule with probes run in strip and checked modes.

| finding | fixed in |
|---|---|
| a store into an untyped held value wasn't judged, and no checked-mode poison caught it (`own const r = { x: shared }`) | 460d3cd, 55e5a81 |
| an `own` method's result wasn't recognized, and an arrow's `): own` was read but not honored | 460d3cd |
| four messages suggested a fix that doesn't compile (`own` on a loop's item; `take` on a typed array) | 460d3cd |
| js-x86 refuses fresh.kava's class fields, which would fail x86/kava.shale: the classes moved to fresh-classes.kava, listed in UNCOMPILED | 460d3cd |
| a program method named `set` or `add` made a Map's `set` or a Set's `add` count as new, though both answer their receiver: the builtin names are now every method of an Array, a Map, a Set, a string and an Object, so the rule fails closed | 55e5a81 |
| a class with no constructor but a method that stores into `this` could be owned and then share what the method was given | 55e5a81: such a class counts as keeping what it is given |
| `ys &&= g` made an owned `ys` share `g` | 55e5a81 |

**Left outside A1, recorded in LANGUAGE.md section 3 on the branch:** records and arrays of scalars given to `lent` or `inout` parameters by a Plain name (open question 1), and a loop's item live across a call that lends its array for change (A4).

### A2. A call can't lend a loop's item and lend its array for change (built on `item-read`)

`for (const r of grid) f(lent r, inout grid)` was accepted. The per-call check refused `f(lent xs, inout xs)` by name, but didn't follow a loop's item to its array. Now the check counts each argument by its root: a loop's or callback's item has its array as its root, and the rule applies again for an item of an item; a field path has its name as its root. An argument that is `inout` or `own` excludes every other argument with the same root. The message names the fix that compiles (pass `inout grid` and the index, and reach the item inside by a loop that counts to it); `refused/item-loan-container.kava` and `refused/item-loan-item-changed.kava` hold it.

### A3. `inout` on a `const` number (designed, not built)

A number changes only by being reassigned, and a `const` can't be, so `inout` on a scalar does nothing. The message drops `inout` at the call and on the callee's parameter both, since dropping it only at the call runs into the callee's own refusal and the fix goes in a circle. An untyped `const` keeps today's rule, since its value may be an array. When C is built, C's D3 and D4 replace this message.

### A4. for-of keeps its array unchanged (designed, its own lane)

`for (const p of xs) { xs[0] = v; ... }` is accepted today, and so is `for (const p of xs) { bump(inout xs); console.log(p.x) }`, where `bump` changes `p` under the loop. The design: the same freeze B uses (nothing changes the root while the item is live), applied to a loop's item. Until it is built, B refuses a loop's item as a loan root (R10).

## B. The loan: `f(lent xs[i])` (designed, needs A1 and A2)

**The rule in one sentence:** an argument may be written `lent R` followed by any chain of `[e]` and `.f`, with at least one `[e]`, when its parameter is `lent` and `R` is an `own` local or an `own`, `inout` or `lent` parameter of the calling function; any change to `R` anywhere in that call is refused.

### Where it may stand

- **Only as an argument** to a declared function whose parameter is `lent`.
- **The path.** kava already accepts a loan of a field path, `lent local.rot`, whose root is the name. B adds index reads to that path: `lent worlds[k]`, `lent worlds[k].rot`, `lent s.xs[k]`. A path with no index keeps today's rule (open question 2).
- **Refused:** `?.`, parentheses, `lent m.get(k)`, and `const w = lent xs[k]` (a value read twice becomes a helper with `lent` parameters).

### What the checker verifies

For a call C with an argument `lent R...[e]...`:

1. **R is held by the calling function.** A Plain root is refused (R2); so is a top-level array read inside a function, and, until A4, a loop's or callback's item (R10).
2. **The value lent isn't a scalar** (number, i32, i64, boolean, bigint): those take C's D2, and a string item takes D2s.
3. **The parameter is `lent`.** Already built: the callee may only read it.
4. **The freeze: nothing in C changes R.** That covers C's callee expression, its other arguments and the loan's index expressions. Every other use of R in C must be a read: a scalar read, another `lent R...`, or an argument passed bare to a `lent` parameter. R4 refuses everything else: `inout R`, `own R`, a store through R, a changing method on R or a part of it, a reassignment of R, and a capture of R.

**Live** means from the argument's evaluation until C returns. A1 makes a held R free of other names, A2 adds loop items, and the callee's half is today's `lent` rules, so every other path to R is closed.

**One home.** Check 4 is A2's per-call check, counted by root. "Does this read need a loan?" is one predicate in KavaOwnershipHolds, and typing's `is_read_by_index` reads it rather than keeping its own copy (LANGUAGE.md section 3, "Index reads of arrays and records", decided this). An accepted loan has the item's type and keeps the read's bounds trap.

### How it composes

| program | verdict |
|---|---|
| `worlds[i] = f(lent worlds[k])` | accepted: the store lands after the call returns |
| `f(lent xs[i], lent xs[j])` | accepted |
| `f(lent xs[i], g(lent xs[j]))` | accepted |
| `f(lent g[r][c])` | accepted |
| `f(lent xs[0], xs.length)` | accepted |
| `f(lent xs[i], inout xs)` | R4 |
| `f(lent xs[i], xs.push(v))` | R4 |
| `f(lent xs[g(inout xs)])` | R4 |
| `f(lent xs[0], () => xs.length)` | R4 |
| `return lent xs[i]`, `ys[j] = lent xs[i]` | R5b |
| a loop's item as root | R10 |

### Cost

A loan reads in place: one bounds test and one load, with no copy. The cost check reads `lent R[e]` as the element read `R[e]`, which its growth rules already allow, so no cost rule changes. Rocco's frame claims `cost linear(locals.length + worlds.length + points.length)`: each loop walks a named length, and the helpers have no loops.

### The backends

- **Strip mode** deletes the word `lent`. node runs `f(worlds[k])`, which means the same thing.
- **Checked mode** adds the bounds trap.
- **js-x86** compiles the read as today: a bounds test and a load of the pointer, with no copy and no allocation.
- **wasm,** once it reads `.kava`, can pass the item's address; A1 and the freeze make that sound.

### Refusals

| # | program | kind | the message's fix |
|---|---|---|---|
| R1 | a bare item read passed to a `lent` parameter | 1 | lend it to the call, `lent worlds[k]` |
| R1 | a bare item read anywhere else | 1 | pass it straight to a function's `lent` parameter, or loop with `for (const item of ...)` |
| R2 | the root is a Plain local | 1 | declare it `own const worlds` with a new value |
| R2 | the root is a Plain parameter | 1 | take it as `lent worlds` (`inout worlds` if the function changes it) |
| R2 | the root is a top-level array | 1 | pass it to this function as a `lent` or `inout` parameter |
| R3 | the parameter is Plain | 1 | declare it `lent w: Pose` |
| R3o | the parameter is `own`, the root owned or `inout` | 4 | take the item out, `worlds.take(k)` |
| R3o | the same, the root `lent` | 4 | take `worlds` as `inout` in this function, then `take` |
| R3i | the parameter is `inout`, the root owned or `inout` | 2 | pass `inout worlds` and the index |
| R3i | the same, the root `lent` | 2 | take `worlds` as `inout` here, then pass it and the index |
| R4 | a change of the root in the call | 4 | make the change in a statement of its own, before or after the call |
| R5a | `const w = lent xs[k]` | 2 | pass `lent xs[k]` straight to a function's `lent` parameter |
| R5b | a loan in a return, store, literal or operand | 4 | pass the loan to a function and build a new value there |
| R7 | a method or value callee | 2 | call a declared function whose parameter is `lent` |
| R8 | `lent xs?.[k]` | 4 | write `lent xs[k]`: a typed array is never `undefined` |
| R9 | `lent m.get(k)` | 2 | lend the Map, `lent m`, and pass the key |
| R10 | the root is a loop's or callback's item | 2 | loop by index, `f(lent rows[i][k])` |

Every fix chain ends in a program that compiles: R2's fix meets T1 or T5, whose fixes compile; R3's meets today's `lent-changed` refusal and then R3i; R4 is reached only by owned and parameter roots, since R10 bars loop items.

### Tests

Each accepted case beside its near miss: `lent worlds[k]` beside R1's bare read; `lent worlds[k].rot` (an index, then a field) accepted; `lent p.pos` with `p` a held Pose (today's rule) accepted; each row of "How it composes"; each refusal above. Rocco's frame is the first accepted program, and its output must match node's.

## C. No ownership words on numbers (designed)

`lent`, `inout` and `own` on number, i32, i64, boolean and bigint are refused (kind 4) wherever kava knows the type, each message saying to drop the word. Inferred types count: `own let x = 2.5` is refused, while `own let n = 0` stays, because a bare literal has no type yet. Strings keep `lent` and `own`, since an owned string is read only through `lent s`.

| # | program | the message's fix |
|---|---|---|
| D1 | `lent n: number` | drop it, `n: number` |
| D2 | `f(lent x)` or `f(lent ns[k])` of these types | drop it, `f(x)` |
| D2s | `f(lent names[k])`, a string item | drop it: the item is copied and isn't owned |
| D3 | `inout n: number` | drop `inout` and return the new value, `f(n: number): number` |
| D4 | `f(inout x)`, `x` a `let` | drop `inout` at both ends, return the new value, `x = f(x)` |
| D4c | `f(inout x)`, `x` a `const` | drop `inout` at both ends (A3's message) |
| D5 | `own` on these types | drop it |

**Corpus impact:** none; the corpus's only typed scalar hold is `own text: string`, which stays.

## What rocco's port needs

A draft port holds rocco's helpers, its scene and its owned arrays, and calls every frame helper through loop items; that much compiles in checked mode under A1. The frame itself differs only in its index loans, which need B.

- **9 functions get an `own` result**, each stored into a held array or returned as a field of another `own` result: `vec3Add`, `vec3Scale`, `vec3Normalize`, `quatMul`, `quatBetween`, `quatNormalize`, `poseCompose`, `turned` and `copied`. Every return in them is a literal or another `own` call, so T4 accepts them. `quatRotate` and `vec3Cross` are only passed as arguments, so they need none.
- **`lent` parameters:** the draft gives every record parameter `lent`, 25 parameters across 15 functions, and its callers write `lent local.rot`, since a part of a `lent` value passed to a Plain parameter is refused as kept. That count is an upper bound, not minimized.
- **3 places copy where rocco.js shares:** `worlds[0] = locals[0]` becomes `copied(lent locals[0])`; `{ pos: local.pos }` becomes `{ pos: { ...local.pos } }`; and the scene's `{ pos: pos }` writes the literal in place or hands over an `own const pos`.
- **`main`** declares `own const locals: Pose[] = []` and the other arrays, and `scene(inout locals, inout spins, inout axes, inout points)` fills them.

The frame, as B would accept it:

```js
function frame(inout locals: Pose[], lent spins: Quat[], lent axes: Vec3[],
               lent points: Vec3[], inout worlds: Pose[]): number
    cost linear(locals.length + worlds.length + points.length) {
  let sum: number = 0;
  for (let i: i64 = 0; i < locals.length; i++) locals[i] = turned(lent locals[i], lent spins[i]);
  worlds[0] = copied(lent locals[0]);
  for (let i: i64 = 1; i < worlds.length; i++)
    worlds[i] = poseCompose(lent worlds[divTrunc(i - 1, 2)], lent locals[i]);
  for (let i: i64 = 0; i < worlds.length; i++) sum = sum + bend(lent worlds[i], lent axes[i]);
  for (let j: i64 = 0; j < points.length; j++)
    sum = sum + placed(lent worlds[j % worlds.length], lent points[j]);
  return sum;
}
```

Under A1, each store in the frame is a T3 transfer, and each value stored is a call stated `): own Pose`.

## Open questions

All were decided on 2026-12-07, each as the design leaned; 5 as a sweep lane.

1. **Records and arrays of scalars stay out of A1's T5.** A `lent` or `inout` argument of a Vec3, a Quat or an i32[] may still be a Plain value that shares with another name. Closing it would refuse `canvas/corner/kava_scene.kava`'s `inout NEXT` and every Plain Vec3 passed to a `lent` helper. *Decided:* left out for now.
2. **Field loans with a Plain root,** such as `lent p.pos` with `p` Plain, are not frozen. Should B's root rule cover them? The corpus's only field loans, `lent bank.accounts`, already have a held root, so the cost is zero. *Decided:* yes, in B's build.
3. **Bare reads of records whose fields are all scalars** stay accepted (queens has 4). *Decided:* they need `lent` or a copy, in a later lane.
4. **A4 as its own lane.** *Decided:* yes; it unlocks a loop's item as a root.
5. **Should every refusal print its kind?** *Decided:* yes, one sweep lane over kava's refusals, each message starting with its kind, a test holding each kind.
6. **A class field of record type can't be declared,** and its message's suggested fix doesn't compile. Outside this design; fix it as a plain bug (QUEUE.md, "Correctness").
