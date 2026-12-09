# Where a wasm backend splits from js-x86

The code here was written by AI coding agents (Claude), with human supervision.

This is a study, and it changes no code. It asks where in js-x86's pipeline a WebAssembly backend would branch off, what that backend would share with js-x86, and what the first refactor would be. The line numbers are master 7a881fc's.

## The pipeline as it stands

`JsToX86.lowering_of` (JsToX86.roc:315) parses the program and compiles it to `Bytecode` with js/roc's own front end, then calls `Lowering.program_lowering_with` (Lowering.roc:181). Everything after the bytecode happens inside Lowering:

| step | where | what it makes |
|---|---|---|
| `threaded_skips` | Lowering.roc:371 | bytecode, a `SkipIfFalsy` that lands on a `JumpIfFalse` made that jump |
| `Inlining.inlined_program` | Inlining.roc:86 | bytecode, small leaves put in line |
| `rules_items` | Lowering.roc:327 | tries each rule for arrays of numbers (`IntegerItems`, `NumberItems`, `AnyItems`) |
| `items_with_numbers` | Lowering.roc:414 | the whole-program fixpoint: passes over every function until results, parameters and escaping functions settle |
| `code_items`, `code_walk` | Lowering.roc:1130, 1263 | one function, walked again until its loop heads settle |
| `instruction_items` and the families | Lowering.roc:3840, OperatorLowering, IndexLowering, CallLowering, BuiltinLowering | each instruction's x86 statements *and* the kinds after it |
| `Registers.promote_statements` | Lowering.roc:1756 | four frame places renamed to registers, inside each walk |
| `Versioning.versioned_program`, then `items_with_numbers` again | Lowering.roc:248, 255 | bytecode with loops placed twice, lowered again from the settled kinds |
| `functions_trimmed` (FrameValues), `RuntimePosts.posts` | Lowering.roc:1793, 606 | the frame traffic trimmed; Jumps, Forwarding, Moves, Jumps over program and runtime |
| `Assembly.assemble`, `Elf.executable` | JsToX86.roc:136, 150 | bytes, then the file |

The point that decides the seam is in the middle row. **The kind analysis and the x86 emission are one walk.** Every arm of `instruction_items` returns a `LoweringBasics.Lowered` (LoweringBasics.roc:529): the statements and the state that falls to the next instruction, side by side. `PushNumber` (Lowering.roc:3861) is `constant_items` and `with_top(state, Number)` in one expression; `OperatorLowering.binary_items` (OperatorLowering.roc:63) builds `Addsd` and `with_top(without_top(state, 2), Number)` together. A refusal can come from either half. So there is no function today that answers "what is known at each instruction" without also writing x86.

The walk does keep the answer, though. `code_walk` inserts the state at every reached instruction into `$seen` (Lowering.roc:1409), and at the end keeps only the loop heads' states (`$heads`, Lowering.roc:1763) and throws the rest away. That map, kept, is most of what a second backend needs.

## Each module, classified

**Target-independent** means a fact about the JavaScript program (kinds, ranges, proofs, inlining, loop shapes). **x86-specific** means instruction choice, registers, frame layout, the ELF file, or machine code for the runtime. **Mixed** says what is tangled.

### The analyses

| module | lines | class | notes |
|---|---|---|---|
| Inlining | 788 | independent | bytecode to bytecode (`inlined_program`, :86); imports `LoweringBasics.Known` and Remarks only. A wasm backend takes it as it is. |
| Versioning | 863 | independent | bytecode to bytecode plus `LoweringBasics.Versions` (`versioned_program`, :82). Its guard tests a heap header's element kind (Int32), so it assumes Heap's layout, which a linear-memory wasm heap keeps. |
| KnownFunctions | 503 | nearly independent | `makers_of`, `statics_of`, `celled_slots`, `constant_numbers`, `held_function` read only bytecode. One function, `closure_statements` (:262), writes x86 read-only closure records; that one belongs in the backend. |
| FieldSlots | 477 | mixed | `field_slots` (:45) and `with_literal_slots` (:78) are pure facts. `slot_read_items` (:105), `slot_write_items` (:128), `entry_tests_items` (:164) and `guarded_items` (:271) emit the in-line guard. |
| MethodTables | 355 | mixed | `method_tables` (:41) and the table parts below it are pure; `table_read_items` (:71) emits. |
| LoopInvariants | 456 | mixed | `plans` (:80), `kept_at_entry` (:153), `kept_at` (:225), `is_planned` (:394) and `keeps_facts` (:440) are pure, and `LoopPlan`'s kept arrays and fields are slot numbers, not registers. `preheader_items` (:184), `refresh_items` (:210), `field_read_items` (:241), `field_write_items` (:265) and `field_guard_items` (:345) emit. `plans` also grows the frame by the kept slots, which is a frame fact a wasm backend reads as "more locals". |
| Remarks | 1,169 | independent | types and text only. The bounds-check remarks already say, per place, whether each check was dropped by kind or by proof, a fact table of its own. |
| Boxing | 90 | independent | the NaN-boxed layout; it carries over to wasm unchanged (below). |

### The lowering

A dated snapshot, as of master 7a881fc: the modules below have changed since (js-x86's lowering now decides, then emits, 2026-12), so their line numbers and names are history.

| module | lines | class | what is tangled |
|---|---|---|---|
| LoweringBasics | 1,346 | mixed | `Kind`, `Slot`, `State`, `Context`, `Versions`, `Kept` (:31 to :186), `met_kind` (:224), and the whole integer-range algebra (`integer_arithmetic` :310, `integer_floor_quotient` :333, `bitwise_kind` :380, `integer_stepped` :409, :1011 to :1226) are pure. `Site` (:434) holds only bytecode facts too. `HoistedArray` (:473) holds `X86.Mem`; `slot_place` (:572) and `stack_place` (:580) fix the frame below `rbp`; `Lowered` (:529) holds `Assembly.Statement`s; `integer_converted_items` (:275), `copy_items`, `constant_items`, `store_items`, `load_items`, `truth_items`, `update_items` and the rest (:620 to :1000) emit. |
| Lowering | 5,295 | mixed, the knot | `items_with_numbers` (:414) is the interprocedural fixpoint and is target-independent in what it decides, but each pass calls `code_items`, which emits. `code_walk` (:1286) carries the state, the index proofs (`$checked`, :1317), the fused jumps (`$fused`, :1306), the stack origins and the active loop plans beside `$body`, the x86 being built. `instruction_items` (:3840 to :5013) is about 1,170 lines in which every arm returns statements and next state together. Pure helpers are scattered: `integer_thresholds` (:3407), `meeting_state` (:3763), `integer_clashes` (:3326), `integers_widened` (:3363), `call_kinds` (:2637), `literal_array_kind` (:3600). Emitters are too: `entry_items` (:2681), `guard_items` (:1897), `side_exit_items` (:2056), `fast_before` and `fast_after` (:2177, :2261). The refusal `FrameTooLarge` (:1748) is x86's own; the rest of the refusals are about the program. |
| IndexLowering | 1,229 | mixed | `Checked`, `nothing_proved`, `proofs_at_target`, `at_loop_head`, `checks_for`, `checked_after`, `fall_through_checks`, `walked_checks`, `tested_by` (:91 to :480, :739 to :1134) are the proofs and are pure. `length_items` (:487), `item_read_items` (:545), `item_write_items` (:678), `item_address_items` (:807) and the test builders (:976 to :1006) emit. |
| OperatorLowering | 2,035 | mostly x86 | the arms pick SSE2 and ALU forms. Pure pieces worth sharing: `narrowed_below` (:1524, the range a `cmp` narrows on the way that stays), `known_divisor` (:1580), `fits_ranges` (:1745), `remainder_magic` (:1887) and `magic_remainder` (:1929). The magic numbers only pay where the target has no cheap divide by a constant; V8's wasm compiler does that itself, so wasm needs only the range facts. |
| CallLowering | 646 | x86 | the calling convention (arguments pushed, `rcx` the count, `rbx` the record) and the closure records' layout as machine code. The decisions it acts on (direct or through a value, which codes escape) come from KnownFunctions and the fixpoint. |
| BuiltinLowering | 1,180 | x86, with shared policy | which builtins compile, and the guarded fast paths (`collection_fast_items`), are decisions a wasm backend would copy; the bodies call x86 runtime routines by register. |

### The back end

| module | lines | class |
|---|---|---|
| X86, InstructionTable | 1,314, 1,254 | x86: encoding and its table |
| Assembly, Emit | 194, 157 | x86: statements, labels, rel32 patching, builders |
| Elf, Hello | 144, 66 | x86: the file |
| Registers, Moves, Forwarding, FrameValues, Jumps | 728, 937, 538, 1,144, 287 | x86 post-passes over `Assembly.Statement`. A wasm backend needs none of them: V8's wasm compiler allocates registers for typed locals itself. |
| Counter, Profiler | 499, 154 | x86 instrumentation; the idea (a counter a block) carries over, the code doesn't |
| RuntimePosts | 1,546 | x86: the post-passes' cache over the runtime |
| JsToX86 | 331 | the driver; its parse and compile half is shared and short |

### The runtime

Runtime, RuntimeBuilders, RuntimeCode, RuntimeTexts, Heap, ObjectTable, Collections, StringMethods, ArrayMethods, Inspect, LanguageRoutines and Timers are about 11,300 lines, all of them `Emit` statements naming x86 registers. Three things in them are target-independent: Heap's layout types (`BlockKind` :104, `ElementKind` :191, `ItemStored` :214), `ObjectTable.key_hash` (the compile-time FNV-1a), and the texts of RuntimeTexts (the messages, which must read as node's whatever the target).

### In all

Of 36,992 lines, about 3,400 are target-independent (Inlining, Versioning, KnownFunctions, Remarks and Boxing), about 1,300 more are mostly so (FieldSlots, MethodTables and LoopInvariants), about 20,600 are x86 code (the back end, 9,300, and the runtime, 11,300), and about 11,700 are the lowering, where the facts and the x86 are woven together.

## The seam

### Where a wasm backend branches

A wasm backend branches off **after the settled lowering, at the bytecode with a table of facts per place**. It does not branch at the plain bytecode, because then it would have to redo the fixpoint, the integer ranges, the loop-head widening, the index proofs and versioning, which is the work that makes js-x86 fast. It cannot branch at `Assembly.Statement`, which is x86 already.

### The smallest data type
**Built** (lane facts-out, 2026-11-28): x86/roc/Facts.roc, on `Lowering.ProgramLowered` as `analysis`. Its header is the type's home; this is its shape:

```roc
Analysis : {
    # The program actually lowered: after the threaded skips, the counted
    # walks (CountedWalks), Inlining and, when it was kept, Versioning.
    program : Bytecode.Program,
    rule : LoweringBasics.ArrayRule,
    # Each function's result and parameters (an `Integer` parameter among
    # them), and the functions a value may hold.
    settled : Facts.Settled,
    makers : Dict(U64, LoweringBasics.Maker),
    statics : List(U64),
    codes : List(CodeFacts),
}

CodeFacts : {
    # The state each reached instruction is lowered with (`valued.state`:
    # its Integers made doubles where it takes none, its functions known by
    # code made values), by place; a place absent is unreached.
    states : Dict(U64, LoweringBasics.State),
    # The state it arrived with, where the lowering changed it first: with
    # `states`, the conversions.
    arrived : Dict(U64, LoweringBasics.State),
    # The kinds at each loop's head (what Versioning reads).
    heads : Dict(U64, LoweringBasics.State),
    skipped : List(U64),
    fused : List(U64),
    cells : List(U64),
    # The slots that never hold an Integer.
    demoted : List(U64),
    versions : LoweringBasics.Versions,
    # The loop plans whose facts the walk loaded (LoopInvariants), and the
    # objects whose shapes the function keeps (ShapeGuards).
    plans : List(LoopInvariants.LoopPlan),
    shapes : List(LoweringBasics.KeptShape),
}
```

Against the first sketch: `arrived`, `heads`, `demoted` and `shapes` are new (the conversions, the heads Versioning reads, the slots no Integer reaches, and ShapeGuards, which landed after the sketch); `versions` now carries the live copies at a versioned loop's exits (`Exit.dead`); `plans` are the plans the walk loaded, not all those planned. The thresholds and widenings stay inside the walk: only the settled kinds are facts. With a state before each instruction and the one at its successor, a backend knows each conversion the x86 lowering made, each fast path it may take, and each place where only the runtime will do. The bounds-check facts are left out: a backend gets them from the remarks (`Remarks.BoundsApplied` by place).

**The dump.** `js-x86 "<program>" facts` prints `Facts.text_of`, a fact a line, sorted, with no address; x86/remarks.shale holds it to x86/kernels/<kernel>.facts for the kernels of its FACTS, beside the remarks, so a change that loses a fact shows as a diff before any assembly. Each code's `slot` lines summarize each slot's kinds over every reached place (`kinds=int` alone is an Integer everywhere), for a backend that gives a local one type.

### The first refactor (done)

It kept the map `code_walk` builds and handed it out, and changed no byte of any executable. One `Dict.insert` per reached instruction per walk is its cost; the lane's report measured it on SAT's dev compile.

A wasm backend then calls `Lowering.program_lowering`, ignores the statements and walks `analysis`. It runs the x86 emission as a side effect, about doubling its compile time, and it refuses what x86 refuses. Both are acceptable while wasm is young: the subset is the same, and the corpus is held to node either way. The package x86/roc/main.roc that would expose these modules to wasm/roc is not made yet.

### The refusals

**Built** (lane wasm-kinds3, 2026-11-28). The analysis and the emission are one walk, so a refusal of x86's own (its runtime's or its encoding's) used to leave no facts for a program the analysis types well, and wasm lowered such a program without them. Each refusal the lowering makes is now one of two:

- **the analysis's**: the walk has no rule for the construct's kinds, so the state after it, and the facts, can't be computed;
- **x86's own**: the facts are fine, and only x86's emission or runtime can't do it.

`LoweringBasics.Limits` says which a lowering makes. js-x86 lowers under `X86Limits`, every refusal as before, by the same code, so its bytes and refusal texts are what they were. `Lowering.program_analysis` lowers under `AnalysisLimits`, which makes the analysis's refusals alone: where x86 would refuse, it emits nothing and goes on with the kinds the instruction gives (its statements are never assembled; only the `Analysis` is handed out). wasm reads its facts from `program_analysis` for every program it lowers, and a program the analysis refuses is refused by wasm with the analysis's text: `js-to-wasm: refused: <the text js-x86 prints>`.

| refusal | where | class |
|---|---|---|
| a string that is not ASCII is not compiled yet | Lowering `literals_of` | **x86's**: its string routines count bytes, JavaScript counts UTF-16 units |
| its frame is over a megabyte (`FrameTooLarge`) | Lowering `code_items` | **x86's**: the frame below `rbp` |
| `Math.sin`, `cos`, `tan`, `atan`: node's last digits are V8's port of fdlibm's | BuiltinLowering `static_call_items` | **x86's**: its runtime has no fdlibm port; the result is a number |
| the method `random` of a `Math` is not compiled yet (called), the property `random` of `Math` (read) | Lowering's `MethodLookup`, BuiltinLowering `static_property_items` (`analysis_member`) | **x86's**: its runtime has no generator; the result is a number |
| a side exit beside another way out | Lowering `fast_after` | **x86's**, but internal: it only makes `versions_tried` keep the unversioned lowering, never refuses a program (below) |
| the function is made at two places | KnownFunctions `makers_of` | analysis |
| a loop's kinds don't settle, it returns a value and a function, two ways reach an instruction with different stacks, a variable holds values of two kinds | Lowering's `CodeFault` | analysis |
| an array of numbers may escape, or of whole numbers take another number; a counted `for ... of` over a value not known to be an array | Lowering (the rules for arrays, CountedWalks) | analysis |
| every refusal at an instruction by the kinds it meets (`+`, `===`, the bitwise operators and `~` of kinds, a call of a kind, an arity, an argument that is a function, console.log of a kind, a template's substitution, `instanceof`, `for ... of`, a spread, `++` and `--`, `new`, a method call, a method or builtin or static not compiled, `Date` but `Date.now()`, a timer's arguments, `join`'s separator, a read before the declaration, a function's name assigned) | Lowering `instruction_items`, OperatorLowering, CallLowering, BuiltinLowering, LoweringBasics | analysis: the walk has no rule for those kinds |

What stays tangled: the fallbacks. A refusal of either class sends the lowering to its next try (the program before its walks were counted, before Inlining, a later rule for arrays, the unversioned program), and the side exit's refusal and `FrameTooLarge` are x86's. Under `AnalysisLimits` the frame no longer decides, but the side exit still does, so the analysis of a versioned loop whose fast copy x86 can't lay out is the unversioned program's: facts that hold, of the variant x86's emission picked. Many of the analysis's refusals are analysis-shaped only because the walk has no transfer rule yet (`Array.fill` is a method the VM runs); each one given a rule moves out of the table, and the second refactor gives them all a home apart from the emission.

### The second refactor, later

The full split separates each family's transfer function (the next state) from its emission, so that a wasm compile never builds x86. It touches `instruction_items` (about 1,170 lines), `code_walk` (about 500), OperatorLowering, IndexLowering, CallLowering, BuiltinLowering and half of LoweringBasics: about 8 files, 8,000 lines read and 3,000 to 4,000 changed, over perhaps six lanes, every one of them colliding with the compiler-speed lanes. It is worth doing only once a wasm backend exists and its compile time matters. Until then the first refactor gives the same facts for 110 lines.

### What a wasm backend needs that x86 doesn't

- **Structured control flow.** The bytecode jumps by offsets (`Jump`, `JumpIfFalse`, `Loop`); wasm has only `block`, `loop`, `if` and branches to an enclosing label. The bytecode comes from a structured tree, so its graph is reducible, and a stackifier in the manner of "Beyond Relooper" (dominator tree, a `block` per forward target, a `loop` per head) handles it in a few hundred lines. It reads only bytecode, so it can live in wasm/ alone.
- **Typed locals instead of a frame.** The kinds pick each local's type: `Number` an `f64`, `Integer` an `i64` (or `i32` when its range fits), `Boolean` an `i32`, `Value` and the heap kinds an `i64` of boxed bits. Registers, Moves, Forwarding and FrameValues have nothing to do; V8 allocates the registers. That is about 3,600 lines of x86 work a wasm backend gets for free.
- **Exceptions.** x86 restores `rsp` and `rbp` from a handler record. Wasm needs either the exception-handling proposal (`try`/`catch`/`throw`, which node 22 runs; the box's node version should be checked first) or a pending-exception flag tested after each call that may throw. The first is faster and shorter.
- **Stack overflow.** Wasm traps on stack exhaustion, and V8 hands the host a RangeError that the module can't catch. An uncaught overflow can be printed by the host as node prints it; a `try` that catches one needs a depth counter in a global.

## The runtime

A wasm target rewrites every runtime routine: all 11,300 lines are x86 statements. It keeps their designs (Heap's pages and headers, the object's entries and table, the Map's entries and index, the strings' layout), since those are about memory, and linear memory is memory.

| route | cost | what it gives |
|---|---|---|
| hand-written wasm text | a text assembler: wabt in the product, against "Roc writes every byte", or a WAT parser in Roc (1,000 to 2,000 lines) before the first routine | nothing the next route doesn't |
| **Roc data**, routines as `List(Wasm.Instruction)` through a `WasmEmit` of short builders, as Runtime is written now | routine by routine, each held by expects and by the corpus | the same shape as today's runtime, no new tool, and easier than x86, since locals replace the register juggling |
| node's host for the cold parts | small: host.mjs reads a boxed value out of memory, rebuilds it as a JS value, and calls `util.inspect` | console.log exactly as node writes it, by construction, without porting Inspect (1,185 lines) and the columns |
| the runtime in the JS subset (milestone 4) | needs a compiler that compiles it well, on both targets | one runtime for both targets; the right end state, not a first step |

The cheapest route that keeps the product honest is **Roc data for the hot routines** (the allocator, strings, property lookup, Map and Set, the collector), **ported in the order the races need them**, and **node's host for printing** while wasm is young. Printing through the host is a choice for Steve: it is fast to build and exact, but it puts node's `util.inspect` behind the output, so the corpus stops testing our own printing on that target.

### WasmGC for the collector

WasmGC (structs, arrays and references the engine collects; node 22's V8 ships it) would remove Heap's collector from the wasm target and give precise roots for free. The cost is the value representation. A GC reference is not an `i64`, so NaN-boxing goes: a `Value` becomes an `anyref`, a small integer an `i31ref`, and a double whose kind isn't known becomes a boxed `f64` struct, allocated at each arithmetic on a `Value`. Boxing, Heap's layout, ObjectTable's and Collections' layouts and Versioning's Int32 header test all stop applying, and a type test is `ref.test` or `br_on_cast` instead of one unsigned compare.

**Linear memory keeps the most of js-x86 and comes first.** The collector ports directly, with one change: wasm can't scan its own value stack, so the roots are a shadow stack in linear memory. js-x86 already keeps every value in a frame in memory, so the first wasm backend can keep the `Value`-kinded slots in a shadow frame and the numbers in locals; the collector then scans the shadow frames conservatively, as it scans the machine stack today. WasmGC is a study for later, once there is a linear-memory backend to race it against.

## NaN-boxing

The value representation carries over to wasm's `i64` directly:

- `i64.reinterpret_f64` and `f64.reinterpret_i64` are exact, so a number is its double's bits, as on x86, and the tag test is one `i64.lt_u` against `0xFFF9 << 48`.
- Wasm's NaN rule keeps the tags safe. An arithmetic operation whose NaN inputs are all canonical gives a canonical NaN, either sign: 0x7FF8... or 0xFFF8..., both below 0xFFF9, the same property Boxing's header relies on for x86. A non-canonical NaN never reaches arithmetic, because a `Value` is tested for a number before any.
- Pointers are 32 bits in wasm32, inside the 48-bit payload. The 2 GiB heap fits in wasm32's 4 GiB; `memory.grow` stands in for `mmap` with `MAP_NORESERVE`.
- One difference matters. `cvttsd2si` gives -2^63 for NaN and out-of-range doubles, and `OperatorLowering.word_items` uses that value to send those cases to `runtime_word_of` (x86/README.md, "The bitwise operators"). `i64.trunc_f64_s` traps there instead, and `i64.trunc_sat_f64_s` saturates, giving 0 for NaN. The wasm lowering of ToInt32 needs its own test before the conversion.
- A value crossing to the host should cross as an `i64` (a BigInt in JS) or through memory, never as an `f64`, so that no engine canonicalizes a boxed value's NaN bits on the way.

## The benchmarks

The ladder (benchmark_races/LADDER.md) applies with one change at each rung:

- **Rung 1, self.** llvm-mca can't read V8's code, but the counter can be rebuilt in wasm: a pass that adds `global.get`, `i64.const 1`, `i64.add`, `global.set` at each block's start (Counter's rule for where blocks start carries over) gives an exact count of wasm blocks or instructions run, deterministic on any load. A wasm lane's rung 1 compares that count with master's.
- **Rung 2, warm.** Node runs both in one process. The host loads the `.wasm`, runs the race's JS (by `vm.runInThisContext` or an `import`), and times each with `process.cpuUsage()`, alternated, medians of five. Wasm warms up too: V8 compiles it first with Liftoff and tiers hot functions up to TurboFan, so the rung measures at the race's middle size after a warm run, or with tier-up forced, and says which.
- **Rung 3, verdict.** The same contestants plus the native executable, so RACES.md gains a column: node's JIT, our wasm under node, our x86, and Roc. One engine runs both node's JS and our wasm, so the gap between those two columns is our code generation and runtime against V8's. The gap between our wasm and our x86 is what the sandbox and V8's wasm compiler cost.

## The next lanes

Each lane is about 45 minutes. The first three touch only wasm/ (and one new file in x86/roc), so they collide with nothing.

| # | lane | files | collides with compiler-speed lanes? |
|---|---|---|---|
| 1 | **wasm-ops**: Wasm.roc's instructions for numeric code: `f64` and `i64` and `i32` arithmetic, comparisons, `trunc_sat`, `convert`, `reinterpret`, `block`, `loop`, `if`, `br`, `br_if`, `br_table`, locals by type, globals; an expect for each opcode's bytes | wasm/roc/Wasm.roc | no |
| 2 | **wasm-structure**: the stackifier, bytecode jumps to nested `block`/`loop`/`br`, for `if`, `while`, `for`, labeled `break` and `continue`, `&&`, `||` and `switch`; expects over the bytecode of small programs | a new wasm/roc/Structure.roc, the js package | no |
| 3 | **wasm-fib**: a first WasmLowering for programs of numbers and direct calls, every slot an `f64`, KnownFunctions for the calls, console.log of a number through a host import; x86/fib.js prints node's lines under node; adds x86/roc/main.roc as a package | wasm/, a new x86/roc/main.roc | no (a new file only) |
| 4 | **wasm-bench**: the one-process host for rungs 2 and 3 (the wasm and the JS timed alternately in one node), and a wasm counter for rung 1; fib's first numbers | wasm/host.mjs, a new wasm/bench.shale | no |
| 5 | **facts-out**: the first refactor above, `Analysis` out of `Lowering.program_lowering`, the same bytes on every race | x86/roc/Lowering.roc, a new x86/roc/Facts.roc | **yes**: Lowering.roc. Merge it between compiler-speed batches. |
| 6 | **wasm-kinds**: WasmLowering reads `Analysis`: `Integer` locals as `i64`, `Boolean` as `i32`, conversions where two states differ, fused compares, refusing every `Value` operation; the fib and Nibble machine races' numeric kernels run | wasm/ | no |

After those, the heap (a bump allocator in linear memory, strings and arrays, Boxing's tags), then exceptions, then the collector over a shadow stack, each a lane or two in wasm/ alone.
