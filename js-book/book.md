# Compiling JavaScript in Roc

A small book about [roc-js-interpreter](https://github.com/showell/roc-js-interpreter): a compiler of a subset of JavaScript to x86-64 and a bytecode VM for the same subset, both written in Roc, and what building them teaches about Roc's values and its two backends.

## Introduction

roc-js-interpreter has two programs that run one subset of JavaScript, and [Roc](https://www.roc-lang.org/) is the language of both. The compiler, `js-x86` in `x86/`, is one pure function, `executable_of`, from a program's text to the bytes of a static Linux x86-64 executable. The interpreter, `js-vm` in `js/`, turns the program into bytecode and runs it on a virtual machine inside the Roc call, effects and all. It keeps the program's JavaScript heap in one Roc list, and most of the interpreter's chapters are about keeping that list's owner single, since Roc copies a list whole whenever it has a second owner.

The two programs share a front end (the lexer, the parser, the resolver and the bytecode compiler), so they read a program's text the same way. Each has its own garbage collector.

The repository holds more than this book covers: a WebAssembly target (`wasm/README.md`) and KavaScript, the subset with optional additions (`kava/README.md`, `kava/LANGUAGE.md`).

AI coding agents (Claude) wrote the code, with human supervision. This book is written for the Roc community first, and for any programmer curious about writing a language's tools in a language of values. A pure functional language hosting a mutable, effectful one is a consequence of the project, not its goal. It is not a production JavaScript engine, and it is not for running untrusted code.

### What it runs

The subset is real JavaScript: numbers, strings, arrays, objects, closures, `let` and `const`, `try` and `finally`, `switch`, destructuring, optional chains, spread, Maps and Sets, the timers, and classes, which the parser writes as plain functions ({{chapter The front end}}). `this` outside a class's code, `new` on a program's own function and prototypes stay outside it, and `js/README.md` says why: each would make every call carry a receiver or every property read walk a prototype chain.

The corpus is the programs of `js/tests/`. The interpreter prints what node prints for every one of them (`js/oracle.shale`), and the compiler's executables do for those that `x86/corpus.txt` lists (`x86/programs.shale`).

### Node as the oracle

Every program in the subset is real JavaScript, so node is a free oracle, and it judges both programs.

Node judges both programs
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  prog [label="a corpus program"];
  nodejs [label="node 22"];
  vm [label="js-vm"];
  x86 [label="js-x86's\nexecutable"];
  same [label="the same output\nand exit code?"];
  prog -> nodejs;
  prog -> vm;
  prog -> x86;
  nodejs -> same;
  vm -> same;
  x86 -> same;
}
```

Every script of the project, a `.shale` file, is written in [Shale](https://github.com/showell/shale), a small scripting language. `js/oracle.shale` runs each program in `js/tests/` through node 22 and through `js-vm`, and the two transcripts, exit codes included, must match byte for byte. A program outside the subset gets an error that names what it used: each program in `js/tests/refused/` names, on its first line, the message `js-vm` must end with. The playground's `all_features_city_day.kava` is a day in a small city that uses every feature of the subset.

### The playground

The interpreter also runs in a browser playground at [roc.lynrummy.com/js/](https://roc.lynrummy.com/js/), where a program draws on a canvas as it runs and a memory view shows its heap over time. Here is one of the playground's samples, a turtle drawing a spiral:

{{file playground_kava_programs/turtle_spiral.kava}}

```shot turtle-spiral
The turtle spiral on the playground's canvas, once it has drawn (js-book/canvas_shots.mjs).
```

Code is quoted from the repository as it stands when the book is built. Part I is the compiler, Part II the interpreter, and Part III what Roc teaches: its two builds, the tests and the limits.

## The front end

Both programs start from one front end: four stages, each a module in `js/roc/`, that turn a program's text into bytecode.

One front end, two back ends
```dot
digraph {
  rankdir=TB;
  node [shape=box, style=rounded];
  lexer [label="Lexer"];
  parser [label="Parser"];
  resolve [label="Resolve"];
  compile [label="Compile"];
  vm [label="Vm, in js-vm"];
  lower [label="Lowering, in js-x86"];
  lexer -> parser [label="tokens"];
  parser -> resolve [label="Ast"];
  resolve -> compile [label="slots"];
  compile -> vm [label="Bytecode"];
  compile -> lower [label="Bytecode"];
}
```

| stage | what it does |
|---|---|
| `Lexer.roc` | makes tokens, each with its line and column |
| `Parser.roc` | reads them into `Ast.roc`'s tree by recursive descent, and writes each class as plain functions, through `ClassDesugaring.roc` |
| `Resolve.roc` | places every name before the run: each read, write and declaration learns how many scopes out its variable lives and where it sits there |
| `Compile.roc` | lays out each function's frame, and makes each function, and the program itself, a flat list of `Bytecode.roc`'s instructions |

Resolving names to a scope depth and an index before the run is the lexical addressing of Scheme compilers (Abelson and Sussman, *Structure and Interpretation of Computer Programs*, second edition, section 5.5.6). After it, each back end reads a variable by its place, and only `Resolve` compares names. Every jump in the bytecode is relative to the instruction after it, so a piece of compiled code means the same wherever it lands.

### Classes are plain functions

The parser writes `class C extends P { ... }` as one declaration of:

- C's table of methods, a plain object holding P's methods, then C's own, which replace P's of the same name;
- the constructor, a function of the instance and the constructor's parameters, whose `super(...)` calls P's;
- `C` itself, the function `new C(...)` calls: it makes the instance, marked with the names of C and of each class C extends and carrying C's table, constructs it and returns it.

A method is one function for the whole class, and its first parameter is the receiver. So the stages after the parser see functions and objects, and two instructions, `NewInstance` and `InstanceOf`, which make a marked instance and test its mark.

### The frame

`Compile.roc` lays out each function's frame as a run of slots: its parameters, the variables its blocks declare, the hidden places of its `for ... of` loops, then its boxes. A box holds a variable that a closure captures, so the frame and the closure share one place for it. An instruction names a slot by its place in the frame, and both back ends keep that layout: the compiler gives each slot an address below `rbp`, and the VM's frame is a run of its operand stack ({{chapter Memory strategy}}).

## The compiler to x86-64

`js-x86`, in `x86/`, turns a program into a static Linux x86-64 executable, and Roc writes every byte of that file. The instruction encoder (`X86.roc`), the assembler (`Assembly.roc`) and the ELF writer (`Elf.roc`) are Roc modules, and the executable talks to the kernel directly, by the `syscall` instruction. The product holds no assembler, linker, LLVM or libc, and the executable needs none of them to run (`x86/README.md`).

### The pipeline

From the text to the executable
```dot
digraph {
  rankdir=TB;
  node [shape=box, style=rounded];
  front [label="Parser, Compile\n(js/roc)"];
  lower [label="Lowering"];
  asm [label="Assembly"];
  elf [label="Elf"];
  file [label="executables.shale"];
  front -> lower [label="Bytecode"];
  lower -> asm [label="statements"];
  asm -> elf [label="code"];
  elf -> file [label="hex"];
}
```

| stage | what it does |
|---|---|
| the front end, shared | `JsToX86.roc` imports `Parser` and `Compile` from `js/roc/` as a package, so the compiler starts from the same `Bytecode` the interpreter runs |
| `Lowering.roc` | turns each function's bytecode into `Assembly` statements; `OperatorLowering`, `BuiltinLowering`, `CallLowering` and `IndexLowering` each take a family of instructions, and the passes around it are in {{chapter What the compiler optimizes}} |
| `Assembly.roc` | lays the statements out as bytes; a jump or a call that names a label gets a placeholder, patched once every label's place is known, as in a one-pass assembler |
| `Elf.roc` | wraps the code as an executable: an ELF header, one program header and one segment, read and execute, mapped at 0x400000 |
| `x86/executables.shale` | Roc's default platform writes text alone to stdout, so `js-x86` prints the executable as hex, and this script turns each pair of digits back into its byte |

### One pure function

Roc marks effects in a function's type: a pure function has a thin arrow, `->`, and a function with effects has a fat arrow, `=>`, and a name that ends in `!`. `Try(ok, err)` is Roc's result type, and a `?` after a call hands an error straight back to the caller. The compiler's whole work is `executable_of`, from the program's text to the executable's bytes, or the reason it refuses:

{{function x86/roc/JsToX86.roc executable_of}}

Its type, `Str -> Try(List(U8), Str)`, is pure, and so is each stage it calls. The program's effects still happen, later, and the processor does them: `console.log` ends in the runtime's `runtime_write`, which fills an output buffer that goes out by a `syscall` for `write`, and the timers become `runtime_run_timers`, a loop over a virtual clock. A pure function is also plain to test: each of the encoder's `expect`s checks one instruction's bytes, with a value in and a value out.

### A value in 8 bytes

The compiler fits every JavaScript value into the 8 bytes of a double by NaN-boxing, the representation LuaJIT and SpiderMonkey use. A double has about 2^53 bit patterns that all mean NaN, and x86-64's arithmetic makes only two of them. So a number is its own double, and every other value is one of the spare NaNs: its top 16 bits are a tag, and its low 48 bits are an address or a constant (`x86/roc/Boxing.roc`):

| top 16 bits | value | low 48 bits |
|---|---|---|
| below 0xFFF9 | a number | the double's own |
| 0xFFF9 | `undefined`, `null`, `false`, `true` | 0, 1, 2, 3 |
| 0xFFFA | a string | its address |
| 0xFFFB | an array | its address |
| 0xFFFC | a plain object | its address |
| 0xFFFD | a function | its closure record's address |
| 0xFFFE | a Map, a Set or an iterator | its record's address |

The two NaNs the processor makes lie below every tag, so a value is a number exactly when its bits are below the first tag shifted into place: one unsigned compare.

At compile time, the lowering walks each function's instructions keeping the kind of each slot and each place on the bytecode's stack: a number, an `Integer`, a string, an array and so on, or `Value`, whose kind only the run decides. Where `+` meets two known numbers, the code is one `addsd`. For a `Value`, the executable tests the tag at run time, in line for `+` and the comparisons, and the runtime does the rest (`runtime_add`, `runtime_compare` and their kin). Where two paths of control join, a place that holds a number on one and a string on the other becomes a `Value`; the widening changes what the compiler knows, and the value's bits stay as they are.

### The runtime

Every executable carries the runtime, tens of kilobytes of machine code: the start, the allocator, buffered output, `console.log`'s writing of values as node writes them, the array methods, the Maps and Sets, and the timers. It is written in Roc too, as lists of `Assembly` statements, through the short builders of `Emit.roc`. Four registers belong to it for the whole run: `r12` holds the stack's limit, `r13` the runtime's state, `r14` the heap's end and `r15` the heap's state.

At its start the runtime maps 3 GiB: a heap of 2 GiB, then the collector's mark stack. The heap is cut into pages of 64 KiB. Each page has blocks of one size class, and every block starts with a header word that names its kind and size (`x86/COLLECTOR.md`). To allocate, the runtime takes a block from its class's free list, or else the next block of the class's current page:

{{function x86/roc/Heap.roc allocate_items}}

The collector is a mark and sweep. Its roots are every word of the machine stack and the registers that looks like a heap address, found conservatively, as Boehm and Weiser's collector for C finds them. The mark traces each block by the kind its header names, and the sweep puts dead blocks on their class's free list and empty pages into runs of free pages. A collection comes when the bytes taken since the last one pass twice the bytes it kept, and at least 8 MiB. A root may be a number that only looks like an address, so the collector leaves every block where it was allocated, and such a root costs at most some garbage kept alive.

### A Roc aside: the code list written in place

Roc writes a list in place while it has one owner ({{chapter Roc's copy rule}}). The compiler meets that rule once, mildly: the one large value that grows is the code itself. `Assembly.roc` builds the bytes by appending to one list, then patches each jump's placeholder with `set`:

{{function x86/roc/Assembly.roc patched_rel32}}

`$out` is the list's one owner, so each `set` writes in place. In the interpreter the same rule governs the whole heap at nearly every instruction.

## What the compiler optimizes

The compiler makes a set of standard optimizations, each a general rule with its own tests, and writes the rest of its code the plainest way. Each is a textbook technique (`x86/roc/Lowering.roc`'s header, `x86/README.md`):

| what the compiler does | where | the technique |
|---|---|---|
| a known kind lets the executable skip the tag's test; a whole number proved in range is an `Integer`, so a loop's counter steps with `add` and indexes an array as it is | `Lowering.roc`; `x86/README.md`, "An integer kind" | kinds found by iterating to a fixed point, as in dataflow analysis (Kildall, 1973) |
| at a loop's head, a growing `Integer` widens first to the bounds that the function's own `%` and `&` supply, so `(a + b) % M` stays an `Integer` | `Lowering.roc`'s `integer_thresholds` | widening with thresholds (Cousot and Cousot, 1977) |
| a function known by its code is called directly, and becomes a closure record only where it is used as a value | `Lowering.roc` | a direct call; a closure made only where it escapes |
| a class's field is read at the place its constructor gives it, and a method from its class's table, each behind a guard the executable runs in line | `FieldSlots.roc`, `MethodTables.roc` | Self's maps (Chambers, Ungar and Lee, 1989), which V8 calls hidden classes |
| for what is unknown, the executable tests the commonest case in line and calls the runtime only when the test fails | `OperatorLowering.roc`, `IndexLowering.roc`, `BuiltinLowering.roc` | an inline cache (Deutsch and Schiffman, 1984) |
| a small leaf function called inside a loop is put in line in the bytecode, within a budget | `Inlining.roc` | inlining |
| a loop that reads values of unknown kind as numbers is placed twice, a fast copy behind a test at its head and a general copy | `Versioning.roc`; `x86/SPECIALIZATION.md` | loop versioning |
| an array's length and items' address, and an object's field guard, are loaded once, before the loop | `LoopInvariants.roc`; `x86/README.md`, "Loop invariants" | loop-invariant code motion |
| an item read or write whose index the loop's condition proves in range drops its range test | `IndexLowering.roc`'s `fall_through_checks` | bounds-check elimination |
| a looping function's four busiest frame places live in registers | `Registers.roc` | register allocation by usage counts (Freiburghouse, 1974) |
| a load of what a register already holds becomes a move, and a dead store is dropped | `FrameValues.roc` | value numbering and dead-store elimination |
| loads of what a register holds, dead moves and jumps to jumps are taken out | `Forwarding.roc`, `Moves.roc`, `Jumps.roc` | peephole optimization (McKeeman, 1965) and jump threading |

Everything else is plain. Each function's frame is fixed: every slot and every place on the bytecode's stack has its own address below `rbp`. Each bytecode instruction becomes its own machine code, in order, and a call stays a call, apart from the inlined leaves. Between operations a double lives in a general register or in the frame.

### Remarks

The compiler also says what it did. For each item read or write, `js-x86 "<program>" remarks` prints one remark for each of the three tests the access may need, the array's tag, a whole-number index and the range, saying whether the compiler dropped it and, for each one kept, why (`Remarks.roc`). Inlining makes a remark at each direct call. These are optimization remarks, as LLVM's `-Rpass` prints them, and `shale x86/remarks.shale` checks the kernels' remarks against goldens (`x86/README.md`, "Optimization remarks").

### Counting in place of timing

The races run on a shared two-core virtual machine, where every timing moves with the load and the hypervisor hides the processor's counters from `perf` (`x86/COST.md`, "What the box has"). So the executable counts for itself. js-x86's `counted` mode (`x86/roc/Counter.roc`) writes a second executable with one `inc` of a counter at the start of every block of code, the runtime's included, and `shale x86/cost.shale counted=1` multiplies each block's count by its instructions. The answer is the exact number of instructions the run executed, by place and by function, and it reads the same on a busy box as on a quiet one. `x86/cost.shale` also hands llvm-mca the executable's hot blocks, to predict their cycles (`x86/COST.md`). A count is blind to cache misses, so it compares two builds of one program, and the stopwatch gives the verdict.

## The races

The races are ordinary JavaScript programs, each run long enough to time well against node and against a line-for-line port to Roc built by LLVM. A change to the compiler counts only if it would help other programs too. Each race's README says what it runs: `benchmark_races/fib/README.md` for fib, which computes F(740000) on arrays of base-10^7 limbs, and `benchmark_races/bank/`, `benchmark_races/nibble/`, `benchmark_races/city/`, `benchmark_races/rocco/` and `benchmark_races/text/` for the others. `benchmark_races/build_race/README.md` times js-x86's own compiles against `roc build`.

`RACES.md` keeps the latest verdicts, each with its commit, the box's load and the method: the median of three runs on a quiet box, each timed from outside, start to exit. On fib, whose hot loop the compiler knows the kind of every value in, the executable runs in less than half of node's time and less than Roc's. On the races heavy in objects, calls and allocation, node leads, and Roc's build leads further. `benchmark_races/LADDER.md` says how a change climbs from counts to timings.

## Roc's copy rule

Roc has only values, yet it writes a list in place whenever it safely can, and quietly copies the list first otherwise. The interpreter keeps a JavaScript program's whole heap in one Roc list, which many of its instructions write, and the run travels through its loop as one record that contains that list. A second owner of the list at the moment of a write turns that write into a copy of the heap.

### When a write copies

A write (`List.set`, `append`, `Dict.insert`) consumes its list: it takes the value and returns the written one. Roc writes in place while the list has a single owner. A read of the old value after the write took it is a second owner, so Roc copies the whole list first, silently, on every such write. This book calls that jump in cost, from O(1) per write to O(n), the copy cliff. The loop's code reads the same either way.

One write, two outcomes
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  one [label="xs: one owner"];
  two [label="xs: two owners"];
  place [label="written in place\nO(1)"];
  copy [label="copied whole,\nthen written: O(n)"];
  one -> place [label="xs.set(j, i)"];
  two -> copy [label="xs.set(j, i)"];
}
```

The technique behind the rule is reference counting with in-place update of a value held once, as in Lean 4 (Ullrich and de Moura, "Counting Immutable Beans", 2019) and Koka's Perceus (Reinking, Xie, de Moura and Leijen, 2021).

Each shape below is a loop in roc-apps' `tools/copy_shapes/CopyShapes.roc`, checked against its count of allocations per write (`expected.txt` and `expected-dev.txt` beside it). Each copying shape sits beside its twin, which writes in place:

| the shape that copies | it copies in | its twin, written in place |
|---|---|---|
| `get-after-set` | every build | `set-restored` |
| `closure-called-after` | every build | `closure-called-before` |
| `nested-get-then-set` | every build | `nested-update` |
| `dict-get-then-insert` | every build | `dict-take-then-insert` |
| `helper-length-after-set` | the dev build | `helper-length-before-set` |
| `str-list-restored` | the dev build | `str-list-or-crash` |

### Three shapes and their twins

The first shape reads the old list after its write:

```roc get-after-set: a copy per write
ys = xs.set(j, i) ?? xs
v = xs.get(j) ?? crash "get_after_set: in range"
```

Reading first is free:

```roc set-restored: in place
v = xs.get(j) ?? crash "set_restored: in range"
ys = xs.set(j, v + 1) ?? xs
```

In the second, an inner list is read out, written and set back while the outer list still refers to it:

```roc nested-get-then-set: a copy per write
inner = rows.get(0) ?? crash "nested_get_then_set: outer in range"
written = rows.set(0, inner.set(j, i) ?? crash "nested_get_then_set: inner in range") ?? crash "nested_get_then_set: outer in range"
```

`List.update` hands the element over unshared, and is free:

```roc nested-update: in place
written = rows.update(0, |inner| inner.set(j, i) ?? crash "nested_update: inner in range") ?? crash "nested_update: outer in range"
```

A dict copies the same way when a value is read from it, written and inserted back while the dict still refers to it. Taking the value out first is free:

```roc dict-take-then-insert: in place
l = d.get(0) ?? crash "dict_take_then_insert: key 0 is there"
d0 = d.remove(0)
dict_take_then_insert(i + 1, steps, size, d0.insert(0, l.set(j, i) ?? l), sum + j)
```

In the dev build a helper stays a call that owns its arguments, where the release build specializes the helper first and writes in place. So a helper that reads its list after writing it copies in dev alone. The project checks the dev shapes too, since a dev-only copy often becomes a release copy once the code around it changes.

### Records and boxes

A record update copies the record around the field it writes, inline sub-records included. A `Box` is Roc's pointer to a value kept apart on the heap. A box carried untouched is free, and every write re-boxes it, one allocation per write. {{chapter Handing the machine on}} shows both at work on the record that carries the interpreter's run.

## The interpreter

The interpreter, js-vm, runs the front end's bytecode directly on `Vm.roc`, a stack machine written in Roc. It runs in two places:

| where | what runs | checked by |
|---|---|---|
| the command line | `js/roc/JsVm.roc`, on a file | `js/oracle.shale`, against node |
| the browser | the same VM compiled to wasm, the engine of [the playground](https://roc.lynrummy.com/js/) ({{chapter A canvas in the browser}}) | `js/page_check.mjs` |

Beside it, `Inspect.roc` formats `console.log`'s output as node's `util.inspect` does, and `NumberText.roc` writes a number as `String(n)` does.

### The loop only dispatches

The VM's loop fetches the next instruction and hands the machine to `dispatch!`, whose match calls one top-level handler per arm. Each handler is a small function of its own, so the language grows by adding handlers. A collection comes first when one is due, and the VM's host hears of it through `host.collected!`:

{{lines js/roc/Vm.roc from "while Machine.is_running($machine)" to "$machine = dispatch!("}}

### The machine

JavaScript shares arrays, objects and closures by reference, and Roc has only values. So the interpreter keeps everything JavaScript shares in one list of cells, the heap, and a JavaScript reference is an index into it. Everything a run keeps is one record, `Machine.Machine`, handed to each instruction's handler and handed back:

{{lines js/roc/Machine.roc from "Machine : {" to "turtle : Box(Canvas.Turtle),"}}

Each boxed part is one that most instructions leave alone ({{chapter Handing the machine on}}).

### Effects inside the loop

The VM runs the program inside the Roc call. When the program calls `console.log`, the VM hands the line to its host's `emit!` then and there; a timer waits on the event queue, and a click arrives from the page. So the VM's loop is effectful, and Roc marks every function on that path with `!` and `=>`. The run's whole state travels with those calls as one value, the machine, and most of the interpreter's performance work is in handing it on cheaply: the heap's cells go to the code that writes them as their one owner ({{chapter JavaScript's rules for values}}), and the record stays small ({{chapter Handing the machine on}}).

## Memory strategy

Everything a JavaScript program shares lives in one Roc list, and every operation is shaped so that Roc writes that list in place.

### A reference is an index

A JavaScript value is one of these, and a `Reference` is the index of a cell in the machine's `cells : List(Heap.Cell)`:

{{lines js/roc/Heap.roc from "Value : [" to "Reference(U64),"}}

A cell is one of these:

{{lines js/roc/Heap.roc from "Cell : [" to "Freed(Heap.Free),"}}

An `Instance` is the object a class makes, with its class's marks, which `x instanceof C` reads, and its class's table of methods. Two variables that hold one array hold one index, so each sees the other's writes.

### The free list

A freed cell stays in its place as `Freed(next)`, a link to the next free cell, and the machine's `free` names the first, `FreeAt(id)` or `NoneFree`. An allocation reads the link out of the first free cell and writes the new cell into its place with one `set`; only an empty free list appends:

{{lines js/roc/Heap.roc from "allocated : List(Heap.Cell), Heap.Free" to "{ cells: cells.set(id, cell)"}}

Two references into the heap, and its free list
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  s0 [label="slot 0: Reference(0)"];
  s1 [label="slot 1: Reference(1)"];
  free [label="free: FreeAt(2)"];
  subgraph cluster_cells {
    label="cells : List(Heap.Cell)";
    c0 [label="0: Object"];
    c1 [label="1: Array"];
    c2 [label="2: Freed(FreeAt(3))"];
    c3 [label="3: Freed(NoneFree)"];
  }
  s0 -> c0;
  s1 -> c1;
  free -> c2;
}
```

### Slots and boxes

A call's frame is a run of slots on the operand stack, from its base, so a local is one index into the stack. The values being worked on sit above the slots, and the callers wait in `frames`. A push writes the place at `top`, and appends only past the stack's end:

{{function js/roc/Machine.roc pushed}}

A variable that a closure may capture lives in a box, a `Variable` cell that the frame and its closures share. The parser marks each scope that contains a function literal (`Ast.Capture`), and only those scopes box their variables.

### What each operation costs

| operation | cost |
|---|---|
| allocate, a cell free | O(1), one `set` |
| allocate, the free list empty | amortized O(1), an append |
| read or write a property | O(p) in the object's p properties, a search of its own properties |
| read or store an item, read or write a slot or a boxed variable | O(1) |
| push | amortized O(1) |
| call a closure | O(frame size) |
| write a shared list | O(n) in the list's length: the copy cliff |

`js/controls/` holds a small program for each kind of write, checked against what one more pass allocates, so a copy shows at once as an extra allocation per pass ({{chapter Roc's two builds}}); `js/probes.shale` times each write at three sizes (`js/README.md`, "What the probes say").

### One line of JavaScript

The line `o.total = o.total + a[i];` runs in a loop whose frame holds `o` in slot 0, `a` in 1 and `i` in 2. `Compile.program` makes these instructions for it:

| instruction | the stack after | what it does |
|---|---|---|
| `LoadLocal(0)` | o | copies slot 0's reference to the top |
| `LoadLocal(0)` | o o | |
| `GetProperty("total")` | o t | reads cell 0's property in place of its reference |
| `LoadLocal(1)` | o t a | |
| `LoadLocal(2)` | o t a i | |
| `GetIndex` | o t x | reads cell 1's item |
| `Binary(Add)` | o s | two numbers: the VM's own fast path |
| `SetProperty("total")` | s | `Heap.with_property`, a `List.update` of cell 0 |
| `Pop` | | clears the place to `Null` |

The reads copy one `Value` onto the stack and leave the cells alone. The store hands `Heap.with_property` the list straight from the record it updates, `{ ..machine, cells: Heap.with_property(machine.cells, ...) }`, and `List.update` hands its function cell 0 as its sole owner, so the property is written in place.

`js/README.md`, "Why the heap is one value", lists the shapes that keep the cells in place:

- a writer gets the list straight from the record it updates, so only one of the two refers to it at a time;
- a result is taken apart where it is returned, so its machine lives on alone;
- a writer asks what a cell is (`ValueRules.kind_of`) and leaves the cell in the heap, since a cell matched out of the heap is a second reference to its items while the match's arm runs;
- a stack place given up is cleared to `Null`, so it lets go of its strings and lists at once;
- a loop over the machine is a `var $st` loop, so the machine stays out of every closure;
- the host travels as an argument of its own, since a record of both the host and the machine would be a second reference to the heap.

## JavaScript's rules for values

In JavaScript, one operator means different things for different values. `1 + 2` adds; `"a" + 1` turns the number into text, and gives `"a1"`. A property read varies too: with `o` holding `{ x: 1 }`, `o.x` gives `1`, `o.y` gives `undefined`, and `[1, 2].length` reads a property every array has.

In the interpreter, plain Roc functions carry that meaning, one for each piece: what `+` makes of two values, what a property read gives, what a store does, and the words of each error. The project calls each of these functions a rule. A rule takes values and gives back a value, or stops the run with a message, or throws. The rules live in `ValueRules.roc` and four modules built on it, so each piece of meaning, and each message, has one home.

### The common cases, and the rest

Most operations in a running program are the common cases: two numbers added, an object's own property read, an array's item read. So each instruction's handler, in `Instructions.roc`, first checks for its common case and does it inline. Everything else goes to a rule:

| JavaScript | instruction | done by |
|---|---|---|
| `1 + 2` | `Binary(Add)` | inline, in `Instructions.binary` |
| `"a" + 1` | `Binary(Add)` | a rule, `ValueRules.add` |
| `o.x` | `GetProperty("x")` | inline, in `Instructions.property_read` |
| `o.y` | `GetProperty("y")` | a rule, `ValueRules.property` |

For `+` and the other operators, the check is one match on two numbers:

{{lines js/roc/Instructions.roc from "binary = |machine, operator, at| {" to "_ => Instructions.combined("}}

For `"a" + 1`, the match falls through to `Instructions.combined`, which reaches `ValueRules.add`. There a string on either side makes both sides text, `ValueRules.text_of` writes 1 as `"1"`, and the two join into `Text("a1")`. `true + 1` and `"5" * 2` reach the same rules, which mark the subset's edge: each stops the run with a message naming the coercion.

### The cells are lent

Some rules write the heap: `a.push(1)` reaches `ArrayRules.array_method`, which writes the array's cell. If a rule received the cells while the machine still had them, the rule's first write would copy the whole heap. So the VM takes the cells out of its machine, which is left with an empty list, and hands them to the rule as their one owner. The rule writes in place, and the VM puts back the cells the rule returns. `Machine.lent` takes the cells out:

{{function js/roc/Machine.roc lent}}

`Machine.shell` makes what the rule receives, a `ValueRules.Machine` of three fields: the cells, the free list, and the run's status, which the rule may set to a fault or a thrown value:

{{function js/roc/Machine.roc shell}}

The rule returns a `ValueRules.Got`, its value and that record after it, and `Machine.with_got` puts the cells and the free list back.

Who owns the cells around a rule
```dot
digraph {
  node [shape=box, style=rounded];
  before [label="before: the machine\nowns the cells"];
  during [label="during: the machine has []\nthe rule owns the cells"];
  after [label="after: the machine owns\nthe rule's cells"];
  before -> during [label="Machine.lent"];
  during -> after [label="Machine.with_got"];
}
```

The allocation controls check it: a copy of the heap at each push would add an allocation to every pass of the push control.

| module | what it has |
|---|---|
| `ValueRules` | the operators, the property reads and writes, and the patterns |
| `StringRules` | the methods of strings (`text_method`) |
| `ArrayRules` | the array methods that take only values; those that call the program back, such as `map` and `sort`, run the VM's loop, so the VM runs them |
| `CollectionRules` | the walks of a spread, a pattern and `for ... of`, and the methods of Maps and Sets |
| `BuiltinRules` | the starting globals, what `new` makes, and the builtins that give a value alone |

## The garbage collector

The interpreter's collector visits every cell of the heap in one pass, where a second owner of the cells would cost the most, and its design follows from that.

### What it does

`Collector.roc` is a precise mark and sweep, the technique of McCarthy's Lisp (1960). The VM names its roots, `marked` follows every reference from them through the cells, and `swept` turns each unmarked cell into a `Freed` cell on the free list. A live cell keeps its index, so every reference stays valid across a collection.

One collection
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  roots [label="Machine.roots"];
  marked [label="marked\nits own list of marks"];
  swept [label="swept\nthe lent cells"];
  free [label="the free list"];
  roots -> marked [label="follow"];
  marked -> swept [label="unmarked"];
  swept -> free [label="Freed"];
}
```

{{lines js/roc/Collector.roc from "swept : " to "{ cells: $cells, free: $free, live: $live }"}}

Writing `Freed` over a garbage cell drops the cell that was there, and Roc's reference counting returns what the cell referred to (an object's properties, an array's items, a closure's boxes) to the allocator at that write.

### Shaped around the copy cliff

Three rules keep every write in place:

- The marks are a list of their own. `marked` reads the cells and writes only its marks and its stack of cells waiting to be visited, so every list it writes is its own. A mark bit inside each cell would make the first mark copy the heap.
- The sweep owns the cells. `collected` takes the cells out of the machine with `lent` before it calls `swept`, so each `set` in the sweep writes in place:

{{function js/roc/Machine.roc collected}}

- The waiting stack reuses its places, so it grows only to the mark's deepest point.

### Its roots, and when it runs

The roots are the machine's data:

{{function js/roc/Machine.roc roots}}

A collection is due when the free list is empty and the heap has reached its threshold. After each one, the threshold is twice what the collection kept, and at least 1,024 cells (`Collector.least_threshold`), so a collection's cost, O(heap), comes to amortized O(1) per cell allocated:

{{function js/roc/Machine.roc is_collection_due}}

Between two instructions every value the program holds is in the machine. The one exception is a builtin that runs a callback, such as `filter` or `sort`: what it keeps across the callback waits on the stack, where the collections inside the callback see it.

### The collector on the page

The playground's `garbage_collection.kava` makes rounds of short-lived objects, arrays and closures, so the memory view's chart shows a sawtooth: the cells in use climb as the program allocates and drop at each collection, a dashed line, and the dots are what each collection kept.

```shot garbage-memory
The memory view's chart of the cells in use over one run of the garbage sample (js-book/canvas_shots.mjs).
```

`onCollect(fn)` is a playground extra, like `onClick`: its handler hears each collection after the sweep, as an event that runs between instructions, as a timer does.

## Handing the machine on

The interpreter's performance work comes down to {{chapter Roc's copy rule}} and three habits that follow from it, each about the machine record. They apply to any Roc program that threads one large record through a loop.

### A value is copied when it is handed on

Every VM instruction takes the machine and hands it back: `dispatch!` passes it to the instruction's handler, which returns an update of it, `{ ..machine, pc: ... }` or the like. A record update copies the record around the field it writes, so each instruction copies the whole inline record once, however little it changes. That cost is the record's size, paid at every instruction.

One instruction's copy of the machine
```dot
digraph {
  rankdir=TB;
  node [shape=box, style=rounded];
  dispatch [label="dispatch!"];
  handler [label="the handler"];
  update [label="{ ..machine, pc: ... }\nthe inline record copied"];
  vec [label="eight vector moves"];
  memcpy [label="a memcpy call"];
  dispatch -> handler [label="the machine"];
  handler -> update;
  update -> vec [label="up to 256 bytes"];
  update -> memcpy [label="past 256 bytes"];
}
```

### Box what is rarely written

A part of the machine that most instructions leave alone still adds its bytes to that copy while it sits inline. Behind a `Box` it is one pointer. The event queue is the plainest example, since only timers and clicks touch it. Each of its few writers unboxes it, writes, and boxes the result:

```roc Vm.roc: the queue boxed
events : Box(Events.Queue),

Timer(number) => { ..machine, events: Box.box(Events.without_timer(Box.unbox(machine.events), number)) }
```

Since every write re-boxes, a box suits a part that is rarely written after it is made. To find a field worth boxing, list each field of the record beside the handlers that write it: a field that only a few rare instructions write, such as the event queue, the turtle or the collector's schedule, is a candidate. A field that most instructions write, such as the program counter, stays inline.

### Stay under 256 bytes

LLVM copies a record of up to 256 bytes with eight vector moves, and calls `memcpy` for a bigger one. The machine is 248 bytes, with the event queue, the turtle, the builtins, the collector's schedule and count, and the step and effect budgets boxed (`js/README.md`). `tools/check_js_vm_machine_size.shale` holds that size exactly, so a change that moves it fails the gate until its commit says why. A field added inline counts against the 256, and boxing one part pays off only once the whole machine is under the line. The line is a cliff: a machine past it pays the whole `memcpy` at every instruction.

## A canvas in the browser

The playground at [roc.lynrummy.com/js/](https://roc.lynrummy.com/js/) runs the interpreter in a browser, where a program draws as it runs. It shows most plainly how a pure Roc program hands effects to a host.

### What a program sees

In the playground, a program is JavaScript from the subset plus a deliberately small API for one 400 by 400 canvas (`js/README.md`, "The canvas playground"):

| kind | the names |
|---|---|
| drawing | `background`, `fill`, `noFill`, `stroke`, `noStroke`, `line`, `rect`, `circle`, `ellipse`, `polygon` and `text`, named after p5.js's, with colors as CSS strings |
| a turtle | `forward`, `back`, `turn`, `penUp`, `penDown` and `goto` |
| input | `mouseX()`, `mouseY()` and `keyIsDown(key)`, read when called, and `onClick(handler)` |
| time | `setTimeout`, `setInterval` and their clears, and a `function frame(t)`, which the page calls 30 times a second |
| the memory view's hook | `onCollect(handler)` |
| output | `console.log`, which writes under the canvas |

The playground's "Click to place dots" sample uses most of it:

{{file playground_kava_programs/click_to_place_dots.kava}}

```shot click-dots
The click-dots sample after six clicks on its canvas (js-book/canvas_shots.mjs).
```

### The page

The page is `js/web/`. `js_page.js` makes everything the page shows, so the HTML is only a door. `js_runner.js` loads the interpreter compiled from Roc to wasm, starts a program, and then calls it one frame at a time. Each frame is a tick of the program's clock (`Vm.tick!`) that runs the clicks queued since the last tick, the timers due and `frame(t)`. `js_painter.js` paints each effect's line on a 2D canvas as it arrives, and the browser shows the canvas when the frame's call returns. The program itself runs in the wasm:

```shot fractal-tree
The fractal tree sample's canvas, each branch two smaller ones (js-book/canvas_shots.mjs).
```

The page runs a program on the browser's main thread, so it holds the program to step budgets: 3,000,000 steps before the first frame and 300,000 per frame (`Canvas.run_limits`, `Canvas.frame_limits`).

### How an effect travels

The interpreter reaches the world through a host, `Canvas.Host`, a record of four effectful functions:

{{lines js/roc/Canvas.roc from "Host : {" to "collected! : {"}}

The VM hands each effect to `emit!` in program order, `console.log` included, so a program that stops halfway has drawn what it drew before the stop. A read, `pointer!` or `key!`, is asked of the host when the program asks. Every effect has one written form, `Canvas.line_of`, so a sample's golden log is the very text the page paints from.

| host | module | what it does with an effect |
|---|---|---|
| the page's | `JsApp.roc`, on the platform in `js/wasm/` | calls into the page's JavaScript while the Roc call runs |
| the recording host, `js-canvas` | `JsCanvas.roc` | writes every effect and every read as a line, for the golden logs |
| `js-vm`'s | `JsVm.roc` | prints each log as it is made |

### The queue and its clock

`Events.roc` has the one queue that every callback goes through. A timer's callback, a click, the next `frame(t)` and a call of the `onCollect` handler are each an event, due at a time in milliseconds. The earliest runs first, and of two due at one time, the one queued first. The clock is virtual: it reads 0 while the program's own code runs, and moves to each event's time as that event runs. So the order of the callbacks follows from the program alone, and a program prints the same on every run, and the same as node:

```js
setTimeout(function f() { console.log("f"); }, 10);
setTimeout(function g() { console.log("g"); }, 0);
console.log("x");
```

The program logs `x` at time 0. `g` runs next, at 1, since `Events.timer_requested` raises a delay below 1 ms to 1 ms, as node does, and `f` runs at 10.

## Roc's two builds

Roc has two backends. The dev backend (`--opt=dev`) compiles in seconds and emits code that is mostly stack moves. The release build (`--opt=speed`) goes through LLVM and takes about 90 s for the interpreter, and the VM it makes runs fib(22) in about 0.10 s of CPU, against about 0.86 s on the dev build (`js/README.md`, "Pitfalls"). The pair answer different questions.

### Some copies happen only in dev

The dev build makes some copies the release build skips, at a helper's boundary ({{chapter Roc's copy rule}}). A rule that took the VM's whole machine as an open record would make the dev build copy the cells on every write through it, so the VM lends the rules a small machine instead ({{chapter JavaScript's rules for values}}). Such a shape tends to copy in release too once the code around it changes, so the project checks the dev counts as exactly as the release counts.

### Count on dev, time on release

`js/controls/` has small programs, each a loop that does one kind of write. `js/controls.shale` runs each at two sizes and checks what one more pass allocates, exactly, in both builds: `expected.txt` for release and `expected-dev.txt` for dev, where each line explains its allocation. Counts are deterministic, so a change that moves one shows in the dev build's counts within seconds, and most trials end there. Times are taken on the release build once a change's counts stay put, from one shared build (`tools/roc_build.shale` keys each build by its inputs).

One round of a change
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  change [label="a change"];
  dev [label="the dev build's\ncounts, in seconds"];
  release [label="one shared\nrelease build"];
  time [label="the timing"];
  change -> dev;
  dev -> change [label="a count moved"];
  dev -> release [label="counts unchanged"];
  release -> time;
}
```

## How it is tested

A check is trusted once it has been seen to fail: each check here was planted with a deliberate fault once, in its commit, and the fault taken out. Each check compares the code with a fixed answer, and each count is exact.

### The compiler's checks

`x86/programs.shale`, one of the default gates (`quality_assurance/run_default_gates.shale`), compiles each program in `x86/tests/` and checks what its executable prints, and its exit code, against node's. Each program in `x86/tests/refused/` names the refusal `js-x86` must print, or the line its executable must stop with. Then the script compiles the corpus and checks that its matches are exactly those of `x86/corpus.txt`, so a program that starts or stops matching fails the gate until the list moves. It also holds the totals of inlined calls and versioned loops across `x86/tests/` (its `INLINED` and `VERSIONED`). Every executable runs under the torture tiers too:

| tier | what it does |
|---|---|
| `heapwalk` | checks every block's header at the exit (`x86/COLLECTOR.md`) |
| `gcalways` | collects at every allocation, and walks the heap after each collection |
| `gcsample` | collects each time 64 KiB more are taken, for a program too big for `gcalways` |
| `guardsflip` | takes a versioned loop's side exits often, so the general copies run too |

`x86/fib.shale` runs the compiler's expects, the backend's among them, and holds all of them passing. `x86/remarks.shale` checks the optimization remarks against goldens, at the benchmark ladder's rung 1.

### The interpreter's checks

`js/oracle.shale` checks `js-vm`'s transcript and exit code on every corpus program against node's, and every refusal against its message, also collecting at every allocation. `js/controls.shale` runs the allocation controls of {{chapter Roc's two builds}} in both builds. `js/canvas.shale` checks each canvas sample against its golden log of effects for scripted frames, keys and clicks, and a log moves only by an explicit freeze. `js/page_check.mjs` drives the page's own JavaScript under node: it checks the wasm against node on every corpus program and refusal, checks the samples against their golden logs, and checks the memory view. The build replaces the page only after it passes.

## Limitations

The subset covers a part of JavaScript on purpose, and it will never cover every corner of the language. A program that steps outside it is refused with a message naming what it used.

### The compiler

The compiler runs less of the subset than the interpreter does, and says where. It refuses a program that uses what it leaves out, by name and before it writes a byte. What only a value can decide, the executable checks as it runs, and it stops with a line `x86: ... is not compiled yet` and exit 1 (`x86/README.md`). `shale x86/programs.shale corpus=report` gives each unmatched corpus program's reason:

- `Math.sin`, `cos`, `tan` and `atan` are refused, since node's last digits are those of V8's port of fdlibm; so are `Number`, `JSON`, `new Date()` and the array methods `at`, `fill` and `flat`.
- A string must be ASCII: a length here counts bytes, where JavaScript counts UTF-16 units.
- An uncaught error stops the executable with exit 1, where node also prints its report of the source line; `console.log` of an error, or of an array or object of more than 100 items, stops it too.
- A recursion goes deeper than node's: node throws between 9,000 and 10,000 calls of a one-line recursion, the executable between 80,000 and 90,000.
- The heap is 2 GiB; past it the program stops with a line saying the heap is full.
- The compiler accepts two things that `js-vm` refuses: `Date.now()`, and `+` of a boolean, `undefined` or `null`, which it makes a number as node does, so `true + 1` is 2.

### The runtime and the language

- At the command line, both programs give a program a small runtime: `console.log`, the timers, and the builtins `js/README.md` lists under "The subset". Files, processes, `require`, the network and node's other modules are out of reach.
- Promises, `async` and `await` are refused, so timers are the one way to wait.
- An interval never cleared stops after 100,000 callbacks with a message, where node runs it for good (`js/README.md`, "The subset").
- Printing a class instance or a class is refused, since node prints an instance by its class's name first (`js/README.md`, "Classes are syntax sugar").
- The VM throws node's RangeError at 10,000 nested calls, and a builtin's callback (`map`, `sort`, a Map's `forEach`) throws it from 400 calls deep (`js/README.md`, "Pitfalls").
- A string method that counts positions is refused on non-ASCII text: JavaScript counts UTF-16 units, and these strings are UTF-8.
- `js-vm` takes the program as one command-line argument, limited to 128 KiB.

The parser refuses getters and setters, `#private` names, class fields, static blocks, class expressions, `this` outside a class's code, `new` on a program's own function, `var`, `in`, `eval`, regular expressions, async and modules, each with a message that names it. The interpreter's run refuses `==` and the other coercions, and the rest of `js/README.md`'s list, where only the run can see them.

## Appendix A: The playground's samples

Each of these runs in [the playground](https://roc.lynrummy.com/js/), where it can be changed and run again. Each console sample is followed by what js-vm prints for it, made when the book is built.

{{listing samples}}

## Appendix B: The tested programs

### The corpus

The interpreter prints what node prints for each program, which `js/oracle.shale` checks, and the compiler's executables do for those that `x86/corpus.txt` lists. Each name links to the program. The compiler also has the programs of `x86/tests/` and `x86/tests/refused/` ({{chapter How it is tested}}).

{{listing corpus}}

### The refused programs

The interpreter refuses each program with the message under its name, which the program's first line gives.

{{listing refused}}

## Appendix C: The tools

| tool | what it is used for | where |
|---|---|---|
| Roc, pinned at 0.1.0_RC1 | builds `js-vm`, `js-x86`, the playground's wasm and the book's app | `roc-version` |
| node 22 | the oracle, the opponent in the races, and the runner of the page check | `js/oracle.shale`, `x86/programs.shale`, `js/page_check.mjs` |
| headless Chromium | drives the staged book pages and the playground for their checks and pictures | `tools/chromium.mjs`; `js-book/canvas_shots.mjs` |
| clang | compiles the playground's wasm host, `js/wasm/platform/host.c` | `js/build.shale` |
| objdump and llvm-mca | disassemble js-x86's executables and model what a compiled block costs | `x86/cost.shale`, `x86/COST.md` |
| Graphviz | draws the book's diagrams when the book is built | `js-book/book.shale` |
| the book builder | turns `js-book/book.md` into the book's pages | roc-apps' `book_builder/`; `js-book/app/main.roc` |
| roc-alloc-trace | counts a Roc program's allocations for the controls | `tools/alloc_trace.shale`, `js/controls.shale` |
| Shale | runs every script here | `quality_assurance/run_default_gates.shale` and every other `.shale` file |
