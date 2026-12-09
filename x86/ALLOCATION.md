# How js-x86 allocates less

The code here was written by AI coding agents (Claude), with human supervision.

This is allocation's design as it stands on 2026-12-07: what the measurements say the cost is, the lanes built (A to C), and the lanes left (D to G), ranked by those measurements. The design was made on 2026-12-06 in four steps (a measurement, a design written without reading the compiler, an adversarial review, and a comparison with what js-x86 already does), all against master d60743f. Like every doc here it orients and drifts: the code and the tiers are what is true. x86/COLLECTOR.md is the collector's own design, which none of this changes.

**Units.** Every number names its race and size: rocco at 40 rounds, text at 20 rounds, big daddy at 300 rounds, js-x86's dev build at d60743f, Roc RC1 `--opt=speed`. Each is marked *counted* (js-x86's counted mode, heapstat, or cachegrind's counts), *timed* (CPU time, noisy), *inferred* (read from code, facts or counts by an argument beside it) or *assumed*. "A round" is a whole run's count divided by its rounds, setup included.

## What allocation costs

| a round | rocco | text |
|---|---|---|
| compiled instructions | 2.52 M | 79.2 M |
| Roc instructions | 0.074 M | 6.0 M |
| allocations, compiled / Roc | 9,490 / 0 | 291,341 / 5,496 |
| allocation and collector instructions | 0.51 M (20.2%) | 14.2 M (18.0%) |
| program code (`code_*`) | 2.00 M (79.3%) | 45.7 M (57.7%) |
| last-level write misses, compiled / Roc | 16,580 / 25 | 444,700 / 7 |

All counted. An allocation and its share of collection cost about 54 instructions on rocco and 49 on text (counted: the allocator's and collector's instructions over the allocations).

Two readings follow. **Allocation alone is a minority of rocco's instructions:** remove every allocation and rocco still runs about 27 times Roc's instructions, since the program code builds each record, reads its fields back through it, and passes pointers between calls. Only a change that removes the object, not one that only moves it off the heap, reaches that code. **On text, the cache is the larger allocation cost:** every object dies within its round, so the misses are the 8 MiB collection floor streaming fresh blocks through the cache, not live data.

**Rocco's two ceilings** (counted, plain JavaScript written by hand, both printing rocco's checksum): (a) every call in `frame` inlined and every temporary record held as locals; (b) every call kept, each record passed as separate numbers.

| rocco, 40 rounds | as raced | (a) inlined, locals | (b) calls kept, fields |
|---|---|---|---|
| instructions | 100.9 M | 48.8 M | 75.2 M |
| allocations | 379,613 | 14,533 | 14,534 |
| last-level write misses | 663,276 | 33,274 | 33,276 |
| against Roc's instructions | 34.2x | 16.6x | 25.5x |

So inlining and scalar replacement together (lanes C and D) are worth at most about half of rocco's instructions, and a flat calling convention alone about a quarter. Even (a) runs 16.6 times Roc's instructions, 47 M of them in program code; where those go is not analysed (QUEUE.md, "Rocco beyond allocation").

**Where rocco's allocations go** (counted, each allocation site joined with its escape fact, `x86/cost.shale counted=1 allocs=1`):

| escape fact | sites | a round | share |
|---|---|---|---|
| escapes returned | 12 | 4,953 | 52.2% |
| passed-down | 9 | 2,258 | 23.8% |
| local | 7 | 2,125 | 22.4% |
| escapes stored-into | 9 | 153 | 1.6% |

**Where text's go** (counted): 29.7% stored-into (mostly the pen's `After` tag stored into the pen), 29.4% returned (the pen chain, `penByte`'s pen), 3.0% local, and 35.3% made by no site in the source at all: the argument arrays of `charCodeAt` called on a receiver of kind `value` (99,994 a round), and the arrays `runtime_pack` makes for destructured parameters (3,011 a round).

## The options, ranked

| option | removes | rocco | text | lane |
|---|---|---|---|---|
| runtime scaffolding: string methods' argument arrays | the 34% of text's allocations no source line makes | none | about 5.3% of its instructions (inferred) | B, merged |
| scalar replacement inside a function, today's facts | `local` sites | 22.4% of allocations | about 0 (below) | C, merged |
| non-leaf inlining, callees first | makes `returned` sites `local` | up to about 9,000 of 9,490 a round | the pen chain, once F is built | D |
| a cache-sized collection floor | last-level write misses | 3.4x fewer at 2 MiB | not counted | E |
| merged sibling sites replaced as one | a loop-carried literal (the pen) | small | about 83% of allocations (inferred) | F |
| frame slots for `passed-down` sites | the allocation, keeping the layout | 2,250 a round | small | G |
| a flat calling convention, destination passing | what inlining can't reach | ceiling (b), 26% | not measured | later |
| tagged unions and a kava `value` marker | identity facts by declaration | | | language work |

## Lane A: measurement (2026-12-06, no compiler change)

Lane A produced the counts above: the allocation sites joined with their escape facts, rocco's two ceilings, text's unattributed allocations named by their callers, and the floor's first counts (lane E). It found that the facts' `local` on text's hot sites was an artifact: a versioned loop's fast copy is a plain `Jump` in the bytecode, so Escapes never reached it and its sites printed `local`. Fixed in lane C (b89e7cb: a fast copy takes its generic twin's escape facts).

## Lane B: the scaffolding (merged, 2026-12-06)

A string method called on a `Value` built an array of its arguments for `runtime_string_method`, which needs one only when the receiver isn't a string. Now such a call takes its arguments in registers (3e33797), an `undefined` or `null` receiver throws before its arguments are evaluated (e811b41), and the dispatch's new routines are held by tag_dispatch and kava's counted corpus (621225d). Lane B also designed the `Patterned` arguments form for destructured parameters and deferred it to lane D (below).

## Lane C: scalar replacement in a function (merged, 2026-12-06)

An object literal whose every use is a field read or write of a key it wrote, a plain variable or a stack move, and which isn't merged with another value, is replaced by frame slots, one a field, as wasm already did. One home decides which literals (ScalarSites, 4701a0d); `is_replaceable` moved there from wasm so both backends read it. The lowering replaces them (182bd61); a versioned loop's fast copy takes its generic twin's facts (b89e7cb, e67e589); tests and plants hold it (74ab10b, dd842c9); study.shale reports rocco by kind and place (6d89525). Any other use refuses the site, and a refused site lowers exactly as before, so replacement never refuses a program. Its reach: rocco's two hot `local` sites, 2,125 allocations a round (22.4%, counted before the lane); text's about 0.

## Lane D: non-leaf inlining, callees first (designed)

**Why it is next.** Rocco's `returned` sites (vec3Add 3,312 a round, vec3Cross 2,313, vec3Scale 2,313, quatMul 125, quatBetween 63; counted) are returned because the inliner takes only leaves (no call, no loop), or a constructor of one straight run. Inline a small callee whose own calls were already inlined (vec3Add into quatRotate into frame), and those literals become sites of the caller, where lane C replaces them. Estimate: up to about 9,000 of rocco's 9,490 allocations a round, about 0.49 M of its 2.52 M instructions from allocation and collection alone (about 19%), plus the calls' pushes, frames and saves and the field traffic (assumed; ceiling (a) bounds it). Not leaves today, so never inlined: rocco's quatRotate, poseCompose, quatBetween, vec3Normalize and frame; text's penByte, penStart, penWidth and fit.

**Risks and the races that expose them:** code size and compile time (the compile-scaling tier, and an I-cache-sensitive race such as big daddy); the frame-depth rule (an inlined body takes no frame, so node's `RangeError` depth must stay unchanged: plant it); and Escapes' summaries, which are a fixed point over the whole program each round, not callees first by recursive group (correct, but its cost grows with the program; look at it before D leans on it harder). Tests: the inlining remarks' goldens (x86/kernels), the corpus, `gcalways`, a recursion-depth plant.

### First: destructured parameters without `runtime_pack` (the `Patterned` form)

Lane B's design, read from the code at d60743f; nothing of it is built. Line numbers are at that commit.

**Today.** A function whose parameters have a pattern, a default or a rest takes one hidden slot after its names, and its code says `arguments: Packed(packed)` (js/roc/Compile.roc's `function_made`). Parameter i is read as `LoadLocal(packed), ItemOf(i)`, then its default and its pattern. The VM makes an array of the arguments; x86 calls `runtime_pack` (or `runtime_pack_received` for a method) from both entries; wasm refuses the code. x86 gives the packed slot the kind `Array(Boxed)`, so every parameter is a `Value`. On text that is 3,011 arrays a round. And Packed hides the callee from the inliner (Inlining's `Missed(ArgumentsPacked)`) and from Escapes (no parameters counted; passed-down followed only to `Each(count)`).

**Why not simply `Each(k)`.** x86 refuses a direct call whose count of arguments differs from an `Each` code's parameters (CallLowering's "a call with 1 argument to 2 parameters"), and tests hold that refusal (x86/tests/refused/arity.kava, inline-arity-fewer.kava, inline-arity-more.kava, kava's integer-count tests). A Packed callee takes any count. So turning destructured functions into `Each(k)` would refuse every program calling one with fewer arguments, and wasm would stop refusing codes it wasn't built for.

**The design: a third form.** `Arguments : [Each(U64), Packed(U64), Patterned(U64)]`. `Patterned(k)` puts each argument in its own slot 0..k-1, as `Each` does, but a call may pass any count: a missing argument is `undefined` and an extra one is dropped, node's rule for a function with no rest and no `arguments`.

- **Front end** (`function_made`): for patterns with no rest, take k hidden slots before `entered_scope`, so they are slots 0..k-1 and the names start at k; parameter i is read as `LoadLocal(i)`. A rest keeps Packed, since its `ItemsFrom` needs the extras. For a method, slot 0 is the receiver, as in `pack_received`.
- **VM:** `Patterned(k)` filled as `Each(k)`. **JsDump** prints it. **wasm** refuses it exactly as Packed (LowerContext, LowerCalls), so wasm stays as it is.
- **x86:** `parameter_count` is k; `start_state` makes the k slots `Ready(Value)`; both entries copy them as Each's do. A direct call with fewer than k arguments pushes `undefined` for each missing one; with more, it pushes only the first k, the extras already evaluated, so their effects keep node's order. No `rcx`. A closure call pads as Packed's does. The other places that test `== Each(n)` (CallLowering's method callee, Escapes' passed-down, Inlining's `leaf_body`) fall to their non-Each branch, as a Packed callee's does today; each must be checked.

**The audit list:** every place that calls a code's direct entry or decides by `code.arguments` (`Each(` and `Packed(` in x86/roc, js/roc, wasm/roc): CallLowering's `takes_count`, `counted` and method callee; Lowering's `start_state`, `parameter_count` and the entries' pack; Escapes' parameter count and passed-down; Inlining's `leaf_body`; constructors, `super` calls and class methods (find how each enters a Packed code today, and hold one test of each with destructured parameters); the VM's `Instructions`, JsDump, and wasm's LowerContext and LowerCalls.

**The kinds.** The safe first step forces the k slots to `Value`, so everything after the entry lowers exactly as before and only where the value comes from changes. Giving the slots their call sites' kinds is a second step: every pattern op must then be checked for each kind it may meet (a Number into `CheckDestructurable` must still throw node's TypeError, not be refused).

**What the inliner and Escapes then need.** The inliner takes `Patterned(k)` as `Each(k)` when the call's count is k (or pads `undefined`), and the destructuring ops (`CheckDestructurable`, `DestructureItems`, `ItemOf`, `PropertiesLeft`, `SkipIfNotUndefined`) join its leaf effects, or such callees stay non-leaves. Escapes counts k parameters and follows passed-down into a Patterned callee. x86/programs.shale's INLINED and VERSIONED counts may move: move them in the same commit, with the reason.

**Tests,** each beside its near miss, each held to node by x86/one.shale (plain, gcalways, guardsflip), with the js-vm and wasm tiers run since the bytecode is shared: leaf names; defaults, one reading an earlier parameter, evaluated only for `undefined`; nested object and array patterns; holes; a missing argument with a default and without one (node's "Cannot destructure"); extra arguments with side effects; a rest (stays Packed); a direct call with fewer and with more arguments, beside refused/arity.kava unchanged; a call through a function value; a class method; a constructor; a closure capturing a destructured name.

## Lane E: a cache-sized collection floor (needs a quiet box)

The floor is one constant (HeapCollector.roc, "The threshold's floor", 8 MiB; the threshold is `max(2 x live, floor)`). Lane A counted variants at 2 and 1 MiB (the executables patched in that constant; the 2 MiB patch checked byte for byte against a build):

| collections (counted) | 8 MiB | 2 MiB | 1 MiB |
|---|---|---|---|
| rocco 40 rounds | 5 | 25 | 58 |
| text 20 rounds | 72 | 297 | 613 |
| big daddy 300 rounds | 130 | 596 | 1,474 |

| rocco, 40 rounds (cachegrind, counted) | 8 MiB | 2 MiB | 1 MiB |
|---|---|---|---|
| instructions | 100.9 M | 111.9 M (+10.9%) | 130.1 M (+28.9%) |
| last-level write misses | 663,272 | 196,099 | 23,945 |

CPU (timed, 3 runs each, pinned, niced, floors alternated, on a box running another gate; ms min / median / max): rocco 20 / 16 / 19 medians at 8 / 2 / 1 MiB; text 284 / 243 / 291; big daddy 655 / 616 / 715. Big daddy at 1 MiB is slower outside the spread, so 1 MiB is ruled out. 2 MiB is the only candidate, and its timings are within noise. **What it needs:** CPU medians on a quiet box at 8 and 2 MiB, text's and big daddy's cache counts, big daddy at 300 and 10,000 rounds; and it runs after lanes C and D, which shrink the allocation rate the floor acts on. COLLECTOR.md's lane 3 measured big daddy flat from 2 to 64 MiB, so expect single digits.

## Lane F: merged sibling sites (designed in outline)

Escapes knows the list of sites a place may hold, but only a Bool, `merged`, leaves the module, so "merged only with sibling literals" can't be told from "merged with anything" (CLAUDE.md's smell: a fact handed on as a Bool and rebuilt). Lane F exposes a merged site's origins, then replaces a group of sites of one shape as one set of slots, and then a group of literal shapes agreeing on a `kind` key, with a discriminant slot. After D inlines `penByte` into `penWidth`'s and `fit`'s loops, this is text's pen chain (153,240 a round, about 83% of text's allocations; inferred) and `fit`'s merged tags. Risk medium: a new fact on the walk. Tests: plants of a loop-carried literal, a merge with a parameter (must stay allocated), and a union read by `===` on `.kind`. The race that exposes its cost: the compile-scaling tier.

## Lane G: frame slots for `passed-down` sites (designed in outline)

For a site lane C refuses that never outlives its frame (rocco's `u` and `t` in `quatRotate`, 2,250 a round, if D doesn't already make them local), keep the heap layout but put the record in a frame slot of the frame that makes it. Escapes already proves that nothing stores the value and nothing returns it past the frame; what is new is the slot's lifetime: one slot a site, refused when the literal is made again while its last value is reachable (wasm's `scalar_made` rule). The collector scans the stack, so a slot's pointers are roots, and a stack address is never marked or freed; the heap walk's pointer check is the plant that holds "no heap record points into the stack". Estimate: about 120,000 instructions a round on rocco (about 5%), if D leaves them. The races that expose its cost: fib's and big daddy's recursion (frames grow 112 bytes a slot).

## Later

- **A flat calling convention or destination passing,** for what inlining can't reach: ceiling (b) bounds it at about 26% of rocco. Its facts (an unbox guarded at the call, a box made at most once and as a last use, a callee that writes no property) don't exist today.
- **Tagged unions and a kava `value` marker** (`type Vec3 = value {...}`, under which a field write and `===` are refused), so identity and writes are stated rather than inferred. Language work; the maintainer's call.
- **A smaller object layout:** a 3-key literal sits in the 128-byte class; only a different layout (a header, a shape word and the values) would halve it. Not measured.
- **Zeroing:** a literal's entries (64 bytes) are zeroed and then mostly overwritten by its stores (read from Heap.roc's and ObjectLiterals' headers, not checked in the emitted code). A small win for every object that stays on the heap. Not measured.
