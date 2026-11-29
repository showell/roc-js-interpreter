# Compiling JavaScript in Roc

A small book about [roc-js-interpreter](https://github.com/showell/roc-js-interpreter): a compiler of a subset of JavaScript to x86-64 and a bytecode VM for the same subset, both written in Roc, and what building them taught about Roc's values, its two backends and its build times.

## Introduction

roc-js-interpreter has two programs that run one subset of JavaScript, and [Roc](https://www.roc-lang.org/) is the language of both. This book starts with the compiler, `js-x86` in `x86/`, because it asks less of Roc: it is one pure function, `executable_of`, from a program's text to the bytes of a static Linux x86-64 executable.

The interpreter, `js-vm` in `js/`, turns the program into bytecode and runs it on a virtual machine inside the Roc call, effects and all. It keeps the program's JavaScript heap in one Roc list, and guards that list against copies. Roc writes a list in place while the list has one owner, and copies the whole list whenever it has a second. Most of the interpreter's chapters are about keeping the heap's owner single.

The project has two garbage collectors, one for the interpreter's heap and one built into every compiled program. The two programs share a front end (the lexer, the parser, the resolver and the bytecode compiler), so they read a program's text the same way.

AI coding agents (Claude) wrote the code, with human supervision. This book is the record of that work and a reference for whoever guides it next. It is written for the Roc community first, and for any programmer curious about writing a language's tools in a language of values.

### Why build it

The main reason is to push Roc on performance. The compiler pushes from one side: Roc writes every byte of its executables, which race node and Roc's own LLVM build ({{chapter The compiler against node}}). The interpreter pushes from the other, since an interpreter is a hard workload for a language of values. Its heap must keep a single owner to be written in place. Its whole state is one record, handed from instruction to instruction, and it allocates all the time.

It stress-tests Roc's toolchain too. The project builds with RC1, a release candidate of Roc, which builds a program two ways. The dev build compiles in seconds and makes slow code. The release build hands the code to LLVM and takes 91 s for the interpreter, and the interpreter it makes runs fib(22) about nine times faster (`js/README.md`; {{chapter Roc's two builds}}). The project has sent list-copy bugs upstream, and compile-time evaluation can run a program during `roc check`. It also teaches what copies: {{chapter Roc's copy rule}} and the habits of {{chapter Handing the machine on}} apply to any Roc user's code.

A pure functional language hosting a mutable, effectful one is a consequence of the project, not its goal. It is not a production JavaScript engine, and it is not for running untrusted code.

### What it runs

The subset is real JavaScript: numbers, strings, arrays, objects, closures, `let` and `const`, `try` and `finally`, `switch`, destructuring, optional chains, spread, Maps and Sets, and the timers. Classes run too, as plain functions ({{chapter The front end}}). `this` outside a class's code, `new` on a program's own function and prototypes stay outside it, and `js/README.md` says why: each would make every call carry a receiver or every property read walk a prototype chain.

On the 63 programs of the corpus in `js/tests/`, the two programs stand here:

| program | folder | corpus programs it runs as node does | checked by | source |
|---|---|---|---|---|
| `js-x86`, the compiler | `x86/` | 56 of 64 | `x86/programs.shale` | `x86/README.md`, "The corpus" |
| `js-vm`, the interpreter | `js/` | 63 of 63 | `js/oracle.shale` | `js/README.md` |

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

Every script of the project, a `.shale` file, is written in [Shale](https://github.com/showell/shale), a small scripting language. `x86/programs.shale` compiles each program and checks its executable's output and exit code against node's. `js/oracle.shale` runs each program in `js/tests/` through node 22 and through `js-vm`, and the two transcripts, exit codes included, must match byte for byte. A program outside the subset gets an error that names what it used: each program in `js/tests/refused/` names, on its first line, the message `js-vm` must end with. The corpus has 63 programs and the refused folder 79 (`js/README.md`, its status line).

Program 54, `54-big-daddy.js`, is a day in a small city that uses every feature of the subset, and the playground's "all features" sample (`7d6a472f`, `cc904c2a`).

### The playground

The interpreter also runs in a browser playground at [roc.lynrummy.com/js/](https://roc.lynrummy.com/js/), where a program draws on a canvas as it runs and a memory view shows its heap over time. Here is one of the playground's samples, a turtle drawing a spiral:

{{file js/canvas/2-turtle-spiral.js}}

```shot turtle-spiral
The turtle spiral on the playground's canvas, once it has drawn (js-book/canvas_shots.mjs).
```

### Where the numbers come from

Each number in this book names its source where it is used: a commit message, by its short hash, or a file of the repository. The repository shares its oldest commits with [roc-apps](https://github.com/showell/roc-apps), so an old commit may name a file that only roc-apps has, and a commit of roc-apps' own is linked where it is cited. Code is quoted from the repository as it stands when the book is built.

### The order of the book

Three parts follow this chapter:

| part | starts at | what it covers |
|---|---|---|
| I: The compiler | {{chapter The front end}} | the front end both programs share, then the compiler: one pure function from a program's text to an executable's bytes, its executables against node, and what it leaves to an optimizer |
| II: The interpreter | {{chapter Roc's copy rule}} | the copy rule, then the interpreter built around it: its machine, its heap, its rules for values, its collector and its page |
| III: What Roc taught | {{chapter Roc's two builds}} | Roc's two builds, how both programs are tested, and their limits |

A reader who came for Roc's copies can read five chapters in order: {{chapter Roc's copy rule}}, {{chapter Memory strategy}}, {{chapter JavaScript's rules for values}}, {{chapter The garbage collector}} and {{chapter Handing the machine on}}.

## The front end

Both programs start from one front end: four stages, each a module in `js/roc/`, that turn a program's text into bytecode. A new piece of the language lands here first, and both programs see it at once.

### Four stages, two back ends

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
| `Parser.roc` | reads them into `Ast.roc`'s tree by recursive descent, and lays out each scope's names as it goes; it also writes each class as plain functions, through `ClassDesugaring.roc` |
| `Resolve.roc` | places every name before the run: each read, write and declaration learns how many scopes out its variable lives and where it sits there |
| `Compile.roc` | lays out each function's frame, and makes each function, and the program itself, a flat list of `Bytecode.roc`'s instructions |

Each technique is a standard one. Recursive descent is the classic hand-written parser. Resolving names to a scope depth and an index before the run is the lexical addressing of Scheme compilers (Abelson and Sussman, *Structure and Interpretation of Computer Programs*, second edition, 1996, section 5.5.6). After it, each back end reads a variable by its place, and only `Resolve` compares variables' names. Every jump in the bytecode is relative to the instruction after it, so a piece of compiled code means the same wherever it lands.

From there the bytecode goes one of two ways. In `js-x86`, `x86/roc/Lowering.roc` turns it into machine code ({{chapter The compiler to x86-64}}). In `js-vm`, `Vm.roc` runs it on a stack machine ({{chapter The interpreter}}).

### Classes are plain functions

The parser writes each class declaration as plain functions (`ClassDesugaring.roc`'s header). `class C extends P { ... }` becomes, in one declaration:

- C's table of methods, a plain object holding P's methods, then C's own, which replace P's of the same name;
- the constructor, a function of the instance and the constructor's parameters, whose `super(...)` calls P's;
- `C` itself, the function `new C(...)` calls: it makes the instance, marked with the names of C and of each class C extends and carrying C's table, constructs it and returns it.

A method is one function for the whole class, made once, and its first parameter is the receiver. An instance has only its own fields; any other property is read from its class's table. So the stages after the parser see functions and objects, and two instructions, `NewInstance` and `InstanceOf`, which make a marked instance and test its mark.

### The frame

`Compile.roc` lays out each function's frame as a run of slots: its parameters, the variables its blocks declare, the hidden places of its `for ... of` loops, then its boxes. A box holds a variable that a closure captures, so the frame and the closure share one place for it. An instruction names a slot by its place in the frame, and both back ends keep that layout. The compiler gives each slot an address of its own below `rbp` ({{chapter What the compiler leaves to an optimizer}}); the VM's frame is a run of its operand stack ({{chapter Memory strategy}}, which also follows one line of JavaScript through its instructions).

## The compiler to x86-64

`js-x86`, in `x86/`, turns a program into a static Linux x86-64 executable, and Roc writes every byte of that file. The instruction encoder (`X86.roc`), the assembler (`Assembly.roc`) and the ELF writer (`Elf.roc`) are Roc modules, and the executable talks to the kernel directly, by the `syscall` instruction. The product holds no assembler, linker, LLVM or libc, and the executable needs none of them to run (`x86/README.md`).

### What it has, and what it leaves out

The compiler covers most of the subset, by feature (`x86/README.md`):

| feature | what the compiler has | what it leaves out |
|---|---|---|
| the machine | an instruction encoder, an ELF writer, and the kernel's `write`, exit, `mmap` and clock calls | |
| numbers | doubles, an `Integer` kind for whole numbers proved in range, the bitwise operators | printing a fraction or an integer past 2^53; `Math.sin`, `cos`, `tan` and `atan` |
| control | calls, closures, `if`, loops, `switch`, `try`, `catch` and `finally` | |
| heap values | strings, arrays, objects, Maps and Sets, the timers and classes, in a heap of 64 KiB pages | strings beyond ASCII; the array methods `at`, `fill` and `flat` |
| memory | a mark-and-sweep collector with conservative roots | |
| speed | inlining, loop versioning, kept loop invariants, dropped bounds checks, four registers per function | doubles kept in `xmm` registers; a call that saves only the registers still live |
| the runtime | written in Roc, as lists of instructions | the runtime written in the subset itself |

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
| the front end, shared | `JsToX86.roc` imports `Parser` and `Compile` from `js/roc/` as a package, so the compiler starts from the same `Bytecode` the interpreter runs ({{chapter The front end}}) |
| `Lowering.roc` | turns each function's bytecode into `Assembly` statements, one instruction's machine code after another; `OperatorLowering`, `BuiltinLowering`, `CallLowering` and `IndexLowering` each take a family of instructions; the passes around the lowering (`Inlining`, `Versioning`, `LoopInvariants`, `Registers`, `FrameValues`, `Forwarding`, `Moves` and `Jumps`) are in {{chapter What the compiler leaves to an optimizer}} |
| `Assembly.roc` | lays the statements out as bytes; a jump or a call that names a label gets a placeholder, patched once every label's place is known: backpatching, as in a one-pass assembler |
| `Elf.roc` | wraps the code as an executable: an ELF header, one program header and one segment, read and execute, mapped at 0x400000 |
| `x86/executables.shale` | Roc's default platform writes text alone to stdout, so `js-x86` prints the executable as hex, and this script turns each pair of digits back into its byte |

### A value in 8 bytes

A slot of the frame that `Compile` lays out has to hold any JavaScript value. The compiler fits every value into the 8 bytes of a double by NaN-boxing, the representation LuaJIT and SpiderMonkey use. A double has about 2^53 bit patterns that all mean NaN, and x86-64's arithmetic makes only two of them. So a number is its own double, and every other value is one of the spare NaNs: its top 16 bits are a tag, and its low 48 bits are an address or a constant (`x86/roc/Boxing.roc`):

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

The compiler decides each value's kind where it can, and the executable tests a tag only where the run decides the kind. The lowering walks each function's instructions keeping the kind of each slot and each place on the bytecode's stack: a number, an `Integer`, a boolean, a string, an array and so on, or `Value`, a value whose kind only the run decides. Where `+` meets two known numbers, the code is one `addsd`. For a `Value`, the executable tests the tag in line for `+` and the comparisons, and the runtime does the rest (`runtime_add`, `runtime_compare` and their kin).

Two paths of control join at a jump's target, such as a loop's head. A place that holds a number on one path and a string on the other becomes a `Value` there. The widening is free: it changes what the compiler knows, and the value's bits stay as they are. A function's parameters and its result take their kinds from the whole program: the lowering runs pass after pass until every call's argument kinds and every return's kind settle (`Lowering`'s `items_with_numbers`).

### The runtime

Every executable carries the runtime, about 28 KB of machine code and its tables: the start, the allocator, buffered output, `console.log`'s writing of values as node writes them, the array methods, the Maps and Sets, and the timers. It is written in Roc too, as lists of `Assembly` statements, one instruction per line, through the short builders of `Emit.roc`.

At its start the runtime maps 3 GiB of memory: a heap of 2 GiB, then the collector's mark stack. The heap is cut into pages of 64 KiB. Each page has blocks of one size, its size class, and every block starts with a header word that names its kind and size (`x86/COLLECTOR.md`). To allocate, the runtime takes a block from its class's free list, a chain of dead blocks, or else the next block of the class's current page. Past a threshold it collects first. Here is that allocator, from `Heap.roc`:

{{function x86/roc/Heap.roc allocate_items}}

Two cheaper paths sit beside it (`276d088`; `x86/COLLECTOR.md`, "Cheaper allocation"). A block whose size the compiler knows, such as a new object or a small array, is allocated by code in line, where every other block takes a call. The 256 strings of one byte are made once, in the read-only segment, so taking one character of a string hands out one of those.

Four registers belong to the runtime for the whole run:

| register | holds |
|---|---|
| `r12` | the stack's limit |
| `r13` | the runtime's state |
| `r14` | the heap's end |
| `r15` | the heap's state |

The runtime dominates a small program's size:

| executable | size |
|---|---|
| `let x = 1;` | 28,441 bytes (`x86/README.md`) |
| `x86/fib.js` | 28,779 bytes, from js-x86's dev build at `a47987a` |

### The compiled programs' collector

Every executable carries a garbage collector in its runtime, a mark and sweep designed in `x86/COLLECTOR.md`. It works on raw memory, the pages and block headers above, and a reference to a block is its address:

| part | what it does |
|---|---|
| the roots | every word of the machine stack and the registers that looks like a heap address, found conservatively, as Boehm and Weiser's collector for C finds them (1988) |
| the mark | follows each root into the heap, and traces each block by the kind its header names, setting a bit of the header |
| the sweep | lazy: a collection frees each page whose blocks all died, and each other page is swept when its size class next needs a block, its dead blocks put on the class's free list (`x86/COLLECTOR.md`, "Lazy sweep, as built") |
| the trigger | the heap past twice the bytes the last collection kept, and at least 8 MiB |

A root may be a number that only looks like an address, so the collector leaves every block where it was allocated, and such a root costs at most some garbage kept alive. A torture tier, `gcalways`, runs every test with a collection at every allocation (`460b606`).

Its test of endurance is big daddy, the broadest race of {{chapter The compiler against node}}: a fork of program 54 that lives one day of its small city per round. At big daddy's full size, 15,000 rounds, the run makes 561,743,033 allocations and 6,429 collections, and the heap stays within 137 pages, 9.0 MB, with a peak resident size of 8.9 MB (`shale x86/collector.shale races=bigdaddy rounds=15000`, at `45cc256`). node's peak on 10,000 rounds is 105.9 MB (`x86/bigdaddy/README.md`).

### What it compiles

`x86/corpus.txt` lists the corpus programs whose executables print exactly what node prints: 51 of the 63 in `js/tests/` (`x86/README.md`, "The corpus"). `x86/programs.shale` compiles all 63 on every run and checks that list. It also checks the 97 programs of `x86/tests/` against node, and the 51 of `x86/tests/refused/` against their refusals (counted at `45cc256`). The other 12 corpus programs stop at these, by the first reason each meets:

| programs | the first reason |
|---|---|
| 3 | an error the program leaves uncaught, where node exits 1 |
| 4 | a number that `console.log` prints as a fraction or as an integer past 2^53, where the executables print whole numbers up to 2^53 |
| 5 | one each: `Math.sin`, an array of more than 100 items printed, a string beyond ASCII, a call of a number, and an array's `at` |

{{chapter Limitations}} says how the compiler refuses the rest.

## The compiler is one function

A JavaScript program prints, sets timers and waits on them. The interpreter performs those effects while it runs, inside the Roc call, so its effects and its whole state travel through every step of its loop. The compiler only writes them down as instructions, and they wait for the executable to run.

### `executable_of`

Roc marks effects in a function's type. A pure function's type has a thin arrow, `->`, and a function with effects has a fat arrow, `=>`, and a name that ends in `!`. A Roc program's effects are performed by its host, the code in another language that starts the Roc program and carries out each effect the Roc asks for, such as a write to stdout. `Try(ok, err)` is Roc's result type, a success or an error, and a `?` after a call hands an error straight back to the caller.

The compiler's whole work is `executable_of`, from the program's text to the executable's bytes, or the reason it refuses:

{{function x86/roc/JsToX86.roc executable_of}}

Its type, `Str -> Try(List(U8), Str)`, has the thin arrow: a pure function. Each stage it calls, through `lowering_of`, is pure too: `Parser.program_of`, `Compile.program`, `Lowering.program_lowering`, `Assembly.assemble` and `Elf.executable`. Across the 36,697 lines of `x86/roc/`, twelve definitions carry the `!` of an effect (counted at `45cc256`):

| definitions | where | what they print |
|---|---|---|
| `main!` and `write_program!` | each of the two drivers: `JsToX86.roc`, and `Hello.roc`, which writes an executable that prints a given text | the bytes |
| `write_inlined!` | `JsToX86.roc` | the count of inlined calls |
| `write_versioned!` | `JsToX86.roc` | the count of loops the compiler places twice, a fast copy and a general one ({{chapter What the compiler leaves to an optimizer}}) |
| `write_posts!` | `JsToX86.roc` | how the passes over the runtime ran |
| `write_remarks!` | `JsToX86.roc` | the optimization remarks: what each pass did at each place ({{chapter What the compiler leaves to an optimizer}}) |
| `write_stopped!` | `JsToX86.roc` | a compile stopped at one phase, for timing it |
| `write_labels!` | `JsToX86.roc` | each label's offset, for reading the code back |
| `write_counted!` and `write_count_map!` | `JsToX86.roc` | an executable that counts the instructions it runs, and its map ({{chapter What the compiler leaves to an optimizer}}) |

Who does the program's effects
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  subgraph cluster_vm {
    label="js-vm, as the program runs";
    vm [label="the VM's loop"];
    host [label="its host"];
    vm -> host [label="each effect"];
  }
  subgraph cluster_x86 {
    label="js-x86, before it runs";
    lower [label="executable_of"];
    cpu [label="the processor"];
    lower -> cpu [label="bytes, later"];
  }
}
```

### The processor performs the effects

The program's effects still happen, later, and the processor does them. `console.log` ends in the runtime's `runtime_write`, which fills the output buffer, and the buffer goes out by a `syscall` instruction for `write`. The timers become `runtime_run_timers`, a loop in the executable over a virtual clock. The compiler writes each effect down as instructions, and the processor and the kernel perform them when the executable runs.

Many compilers hand their last step to a C compiler or to LLVM. This one hands it to the metal: the bytes Roc writes are the bytes the processor runs.

### A pure function is plain to test

Each of the encoder's 122 `expect`s checks one instruction's bytes, with `rsp` and `r12` as a base and the displacements at the edges of 8 and 32 bits among them (`X86.roc`). 119 of them have been read back through `objdump` as the instruction each names (`x86/README.md`). An `expect` of a pure function needs a value in and a value out, and the host stays out of it.

Compiling moves some of the work into the runtime. The interpreter writes some routines as Roc functions, such as `console.log`'s layout of an array in columns. In the compiler the same routine is a list of x86-64 instructions, written one per line in Roc (`x86/roc/Inspect.roc`, 1,185 lines).

### A Roc aside: the code list written in place

Roc writes a list in place while it has one owner, and copies it whole when it has a second ({{chapter Roc's copy rule}} gives the rule and its shapes). The compiler meets that rule once, mildly. The lowering's state is the kinds of one function's slots, made afresh for each function on each pass. The passes are a plain loop over values, which ends when the kinds settle. The one large value that grows is the code itself. `Assembly.roc` builds the bytes by appending to one list, then patches each jump's placeholder with `set`:

{{function x86/roc/Assembly.roc patched_rel32}}

`$out` is the list's one owner, so each `set` writes in place, as the module's own comment says. In the interpreter the same rule governs the whole heap at nearly every instruction.

## The compiler against node

The compiler races node and Roc's LLVM build on five programs, each run long enough to time well. Its executables run fib in 0.44 of node's time and trail node on the other four, by 1.37 to 1.61 times (`x86/RACES.md`, the run at `227ba1d`). Against Roc's release build they lead on fib and on the bank race.

### The races

Each race is ordinary JavaScript, and a change to the compiler counts only if it would help other programs too:

| race | what it runs | its README |
|---|---|---|
| fib | F(740000) by the ordinary iterative algorithm, on arrays of base-10^7 limbs ({{chapter The fib race}}) | `x86/race/README.md` |
| bank | 110 million transfers between 500 accounts, each an instance of a class kept in an object keyed by name | `x86/bank/README.md` |
| fourteen | a tiny machine of 14 bits, written as one function, over all 16,384 inputs for 21,000 rounds | `x86/fourteen/README.md` |
| SAT | rocsat, a SAT solver written in Roc, carried line for line into the subset: its CDCL search (conflict-driven clause learning, the algorithm of modern SAT solvers) over a fixed workload of instances | `x86/satrace/README.md` at tag `parked/sat-race` |
| big daddy | a fork of program 54 that lives one day of its small city per round, every feature of the subset at once, for 15,000 rounds | `x86/bigdaddy/README.md` |

Each race's Roc contestant is its port to Roc, line for line, built by LLVM (`--opt=speed`). For the SAT race it is rocsat itself. Big daddy races node alone.

### The table

`x86/RACES.md` keeps every race's latest verdict. Each time is the median of three runs on a quiet box, the 2-core development machine, and each run is timed from outside, from the program's start to its exit. The run below is at master `227ba1d`, with the box's load average at 1.0 to 1.5, and the executables come from js-x86's dev build there. A ratio below 1 means js-x86 is faster.

| race | js-x86 | node | Roc | js-x86 / node | js-x86 / Roc |
|---|---|---|---|---|---|
| fib F(740000) | 33.07 s | 75.84 s | 51.59 s | 0.44 | 0.64 |
| bank, 110 million transfers | 21.32 s | 14.08 s | 25.58 s | 1.51 | 0.83 |
| fourteen, 21,000 rounds | 30.04 s | 21.11 s | 17.81 s | 1.42 | 1.69 |
| SAT, the race workload | 51.37 s | 31.91 s | 22.96 s, rocsat | 1.61 | 2.24 |
| big daddy, 15,000 rounds | 33.10 s | 24.11 s | - | 1.37 | - |

Runs on this box move by about a tenth. The timings stay outside `check.shale`, since a gate needs a number that the box's load leaves alone; {{chapter What the compiler leaves to an optimizer}} gives the counts that serve there.

### Where js-x86 leads

The compiler knows the kind of every value in fib's hot loop, so the executable runs straight arithmetic on the limbs: the compiler settles every tag test before the program runs. {{chapter The fib race}} reads that loop instruction by instruction: 47 instructions per limb, against Roc's 46 to 51.

Start-up is the other place where the executables lead. `node file.js` spends about 45 ms before it runs a line of the program, and a small executable runs whole in about a millisecond (`x86/BENCH.md`). Each race runs for 14 s or more, so start-up is a small part of it. V8 also optimizes a hot loop while the loop is still running (on-stack replacement), so node's warm-up is a small part of a race too.

### Where node leads

The other four races need the executable to check kinds at run time, and that is the bigger challenge. The bank and fourteen races are heavy in objects and calls, where node's hidden classes and inlining pay. The SAT race reads arrays whose items have kinds the compiler can prove only in part, so many of its item reads test the array's tag and the index first (`x86/satrace/STUDY.md` at tag `parked/sat-race`). Big daddy leans on the runtime: at 300 rounds, 78% of its instructions run in the runtime's routines, and the allocator and the splitting of strings are the largest of them (`shale x86/cost.shale counted=1 races=bigdaddy`, at `45cc256`).

Big daddy prints a distance in whole hundredths where program 54 prints a fraction, since the executables print whole numbers alone, and its executable prints node's output byte for byte.

The interpreter of Part II is the slowest contestant. On fib(30), 1.6 million calls, its release build takes about 220 times the executable's time (`x86/README.md`).

## The fib race

`x86/race/fib_race.js` computes F(740000) with the ordinary iterative algorithm. Its numbers are arrays of base-10^7 limbs, added one into the other in place. Its one hot loop is where the compiler's code for loops over arrays is tuned. Three contestants run it, one after another, each timed from outside as its whole process (`shale x86/race.shale`):

| contestant | what runs |
|---|---|
| js-x86 | this repository's compiler, writing every byte of the executable from Roc |
| node | the same source |
| Roc | `x86/race/fibonacci_race.roc`, the same algorithm line for line, with `U64` limbs, built with `--opt=speed`, which hands the code to LLVM |

Each one's whole output, more than 150,000 digits, is checked against a stored sha256 of the answer. The rules are fixed: the algorithm stays the ordinary one, node runs the same source, and any trick in the compiler has to be one that would help other programs too.

The ordinary algorithm is the slow one on purpose. Fast doubling takes F(2k) and F(2k + 1) from F(k) and F(k + 1). It reaches F(740000) in about 20 steps of a few big multiplications each, and with a good multiplication it finishes in a fraction of a second. The race makes 740,000 big additions instead, because its subject is the compiler. Its one hot loop of array reads, additions, a carry and array writes is the shape of code that every program here leans on, and it runs long enough to time well.

### The verdict

At master `227ba1d`, the medians of three runs on a quiet box (`x86/RACES.md`):

| contestant | time | js-x86's time over it |
|---|---|---|
| js-x86 | 33.07 s | |
| Roc, LLVM | 51.59 s | 0.64 |
| node | 75.84 s | 0.44 |

js-x86 takes less than half of node's time and about two thirds of Roc's.

### What the loop costs

The race lives in one loop, `addInto`'s, which adds one limb per trip. At F(100000), js-x86's counted executable runs 47 instructions per limb, all of them on the loop's hot path, and llvm-mca puts the loop at 8.2 cycles per trip on the box's CPU (`shale x86/cost.shale counted=1 loop=1 races=fib`, at `45cc256`). Roc's loop, read with `objdump`, is 46 or 51 instructions per limb, as its carry decides (`x86/race/README.md`).

General rules make js-x86's loop short, each with its own test (`x86/race/README.md`, which numbers them; `x86/README.md`):

- the counter `i` and the array's length are `Integer`s, so `i` steps with one `add` and indexes each array directly;
- the comparison that ends the loop is fused with its jump;
- the carry is chosen with a conditional move, `cmovae`, so the carry costs the same on every limb, whatever its value;
- the values the loop carries round, `i` and `carry`, live in registers;
- each array's length and items' address are loaded once, before the loop (`LoopInvariants.roc`).

The representation accounts for most of the rest. The limbs are JavaScript doubles, so each sum moves into the `xmm` registers with `movq`, 10^7 is made with `movabs` on every trip, and `carry * BASE` and the subtraction pass through three places in the frame. Roc pays for its own representation in turn: its `U64` arithmetic is checked, with three overflow branches per limb, and each list write tests the list's reference count first.

## What the compiler leaves to an optimizer

The compiler makes a set of standard optimizations, each a general rule with its own tests, and writes the rest of its code the plainest way. Eight small kernels measure what the plain parts cost against LLVM, and an instruction counter measures each change.

### What makes code cheaper

Each optimization the compiler makes is a standard technique (`x86/roc/Lowering.roc`'s header, `x86/README.md`):

| what the compiler does | where | the technique |
|---|---|---|
| a known kind lets the executable skip the tag's test, so two known numbers add with one `addsd`; a whole number proved in range is an `Integer`, so a loop's counter steps with `add` and indexes an array as it is | `Lowering.roc`; `x86/README.md`, "An integer kind" | kinds found by iterating to a fixed point, as in dataflow analysis (Kildall, 1973) |
| at a loop's head, an `Integer` that grows widens first to the bounds that the function's own `%` and `&` supply, and to ±2^53 only past them, so `(a + b) % M` stays an `Integer` | `Lowering.roc`'s `integer_thresholds`; `x86/README.md`, "A loop's head" | widening with thresholds, from abstract interpretation (Cousot and Cousot, 1977) |
| a function known by its code is called directly, and keeps the parameter kinds its calls give it | `Lowering.roc` | a direct call of a known function |
| a function known before the program runs takes zero bytes in a slot, and becomes a closure record only where it is used as a value | `Lowering.roc` | a closure made only where it escapes |
| a class's field is read at the place its constructor gives it, and a method from its class's table, each guarded by a test the executable runs in line | `FieldSlots.roc`, `MethodTables.roc` | Self's maps (Chambers, Ungar and Lee, 1989), which V8 calls hidden classes |
| for what is unknown, the executable tests the commonest case in line and calls the runtime's routine only when the test fails: `+` and the comparisons of two numbers, a number's tag test, an array's `length`, item read and item write, and a Map's or a Set's `get`, `set`, `has`, `delete` and `add` | `OperatorLowering.roc`, `IndexLowering.roc`, `BuiltinLowering.roc` | an inline cache (Deutsch and Schiffman, 1984, for Smalltalk-80) |
| a small leaf function called inside a loop is put in line in the bytecode, within a budget of instructions | `Inlining.roc` | inlining, a textbook optimization |
| a loop that reads, as numbers, values whose kind only the run decides is placed twice; at its head the executable tests that each such value is a whole number of 32 bits and that each array it reads has items of one kind, the fast copy after the test trusts those facts, and a failed test runs the general copy | `Versioning.roc`; `x86/SPECIALIZATION.md` | loop versioning |
| for an array in a slot that the loop leaves unassigned, its untagged address, its length and its items' address are loaded once, before the loop, and so is an object's field guard | `LoopInvariants.roc`; `x86/README.md`, "Loop invariants" | loop-invariant code motion |
| an item read or write whose index the loop's own condition proves in range, `i < a.length` with `i` at least 0, drops its range test | `IndexLowering.roc`'s `fall_through_checks` | bounds-check elimination |
| after the lowering, a looping function's four busiest frame places live in registers | `Registers.roc` | register allocation by usage counts (Freiburghouse, 1974), the plainest kind, short of graph coloring (Chaitin, 1982) |
| a load of a frame place that a register already holds becomes a move from that register, a load of a place copied from a slot reads the slot, and a dead store, one that every later path stores over or leaves unread, is dropped | `FrameValues.roc`; `x86/COST.md` | value numbering (Cocke and Schwartz, 1970) and dead-store elimination by backward liveness |
| three passes take out loads of what a register already holds, dead register moves, and jumps to jumps | `Forwarding.roc`, `Moves.roc`, `Jumps.roc` | peephole optimization (McKeeman, 1965) and jump threading |

The compiler also says what it did. For each item read or write, `js-x86 "<program>" remarks` prints one remark for each of the three tests the access may need, the array's tag, a whole-number index and the range, saying whether the compiler dropped it and, for each one kept, why (`Remarks.roc`). These are optimization remarks, as LLVM's `-Rpass` prints them, and `shale x86/remarks.shale` checks each kernel's remarks against a golden.

### The plain parts

Everything else is done the plainest way. Each function's frame is fixed: every slot, and every place on the bytecode's stack, has its own address below `rbp`. An instruction loads its operands from there into `rax` or `xmm0`, works, and stores the result back, or it uses the register that Registers gave the place. FrameValues then thins that traffic, as its row above says, in every program free of `try`. Each bytecode instruction becomes its own machine code, in order, and a call stays a call, apart from the inlined leaves. Registers renames at most four places per function, chosen by how often plain moves name them. Between operations a double lives in a general register or in the frame, and a call into the runtime saves and reloads all four spare registers.

### What the kernels measure

`x86/kernels/` holds eight small loops, each written in JavaScript and in Roc with the same shape, and `shale x86/kernels.shale` checks that js-x86's executable, node and the Roc twin print the same checksum. js-x86's column is the counter's exact count per trip of the loop's own code (`shale x86/cost.shale counted=1 loop=1`, at `45cc256`), and Roc's is the static count of its release build's loop, read with `objdump` (`x86/kernels/README.md`):

| kernel | the loop | js-x86, per trip | Roc, per trip |
|---|---|---|---|
| sum_array | `s = s + a[i]` over a thousand whole numbers | 14 | 5 |
| dot | `d = d + x[i] * y[i]` over two arrays of doubles | 25 | 8 |
| fibonacci_remainder | `t = (a + b) % M; a = b; b = t` | 19 | 44 for 8 trips, unrolled |
| call | `s = mix(s, i)`, a small function put in line | 16 | 7 for 8 trips, composed into one multiply |
| fields | two fields of one class instance, read and written | 94 | 24 |
| push | `a.push(i + r)` onto a new array | 30, and 37 with the runtime | 10 |
| map_get | `s = s + m.get(i % KEYS)` | 56, and 144 with the runtime | 102, and two calls to drop a reference |
| concat | `s = s + "ab"` | 22, and 531 with the runtime | 12, and a call |

The kernels rank the costs that remain (`x86/kernels/README.md`, "The codegen gaps, ranked"):

- **Doubles live in general registers and in the frame.** One `addsd` costs four instructions with its `movq`s, and dot's product goes through the frame. The branch that keeps doubles in the spare `xmm` registers is parked at the tag `parked/x86-xmm`: the counter predicts it slower, because every copy between `xmm` registers goes to one port, port 5.
- **A runtime call saves and reloads the four spare registers, live or dead**, and every push calls into the runtime, where Roc's loop stores in line and calls only to grow its list.
- **A field's value is a `Value`**, so the fields kernel tests each value's tag before its arithmetic, and the arithmetic is a double's.
- **`s = s + x` in a loop copies the whole string**, so concat's copies grow with the square of the string's length.

LLVM also unrolls loops, reduces strength and composes recurrences, as call's column shows. Each cost in the list costs more per trip than unrolling would save.

### Counting in place of timing

The races run on the development box, a shared two-core virtual machine in the cloud, where every timing moves with the load, and the cloud's hypervisor hides the processor's own counters from `perf` (`x86/COST.md`, "What the box has"). So the executable counts for itself. js-x86's `counted` mode (`x86/roc/Counter.roc`, `87d3a96`) writes a second executable with one `inc` of a counter at the start of every block of the code, the runtime's included, and `shale x86/cost.shale counted=1` multiplies each block's count by its instructions (`b4bb941`). The answer is the exact number of instructions the run executed, by place and by function. It reads the same on a busy box as on a quiet one: run twice, each race's counts match byte for byte (`x86/COST.md`, "The counter"). A count is blind to cache misses, so it compares two builds of one race, and the stopwatch gives the verdict.

The counts at `45cc256` (`shale x86/cost.shale counted=1 races=fib,bigdaddy,sat`) show where each race spends its instructions:

| race, at its small size | instructions run | where most of them run |
|---|---|---|
| fib, F(100000) | 7,027,520,381 | the program's own code, all but 0.01% |
| big daddy, 300 rounds | 3,248,008,886 | the runtime, 78%: the allocator's two routines 8.9%, the splitting of strings 5.9% |
| SAT, the small workload | 2,530,243,303 | `propagate`, the function of the watch loop, 47.0%; the runtime 8.9% |

Beside them, the races' timings of {{chapter The compiler against node}} put fib at 0.44 of node's time, SAT at 1.61 and big daddy at 1.37 (`x86/RACES.md`, `227ba1d`). A count names the place to work on, and a timing on a quiet box says what the work bought.

### The next levers

The kernels' costs above give the compiler's next levers: doubles in `xmm` registers, a call that saves only the registers still live, an append in line, a field's value with a kind of its own, and a string appended to in place. `x86/satrace/STUDY.md` at tag `parked/sat-race` ranks the SAT race's own costs the same way. The largest of them are the fields of one state object, each read through FieldSlots' guard, and the inner loop's guard, which the executable runs again at every trip of the outer loop. Past them lies a larger step: the runtime written in the subset itself, whose number printing would let the executables print fractions.

## Roc's copy rule

Roc has only values, yet it writes a list in place whenever it safely can, and quietly copies the list first otherwise. The compiler meets the rule once, mildly ({{chapter The compiler is one function}}). The interpreter meets it at nearly every instruction. It keeps a JavaScript program's whole heap in one Roc list, which many of its instructions write, and the run travels through its loop as one record that contains that list. A second owner of the list at the moment of a write turns that write into a copy of the heap. Every later chapter that weighs a cost comes back to the rule, and {{chapter Handing the machine on}} gives the three habits the interpreter took from it.

### When a write copies

Roc writes a list in place only while the list has a single owner, and a copy is silent. A write (`List.set`, `append`, `Dict.insert`) consumes its list: it takes the value and returns the written one. On RC1 every copy is a use after a consume, a read of the old value after the write took it. The copy allocates the whole list again on every such write, so its cost grows with the list.

This book calls that jump in cost, from O(1) per write to O(n), the copy cliff. A loop that writes in place pays O(1) per write. The same loop with a second owner pays O(n) per write, and its code reads the same either way.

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

Each shape below is a loop in roc-apps' `tools/copy_shapes/CopyShapes.roc`, checked against its count of allocations per write in the release and dev builds (`expected.txt` and `expected-dev.txt` beside it, measured on RC1). The listings are lines of those loops, with each loop's call of itself written on one line. Each copying shape sits beside its twin, which writes in place. In brief:

| the shape that copies | it copies in | its twin, written in place |
|---|---|---|
| `get-after-set` | every build | `set-restored` |
| `closure-called-after` | every build | `closure-called-before` |
| `nested-get-then-set` | every build | `nested-update` |
| `dict-length-after-insert` | every build | - |
| `dict-get-then-insert` | every build | `dict-take-then-insert` |
| `helper-length-after-set` | the dev build | `helper-length-before-set` |
| `helper-reads-record` | the dev build | `index-bound-before` |
| `str-list-restored` | the dev build | `str-list-or-crash` |

### Shapes that copy in every build

The first shape reads the old list after its write. The write takes the list only while it is the list's one reader:

```roc get-after-set: a copy per write
ys = xs.set(j, i) ?? xs
v = xs.get(j) ?? crash "get_after_set: in range"
```

Reading first is free:

```roc set-restored: in place
v = xs.get(j) ?? crash "set_restored: in range"
ys = xs.set(j, v + 1) ?? xs
```

In the second, a closure over the list is called after the write, and the closure keeps the old list:

```roc closure-called-after: a copy per write
at = |k| xs.get(k) ?? crash "closure_called_after: in range"
ys = xs.set(j, i) ?? xs
closure_called_after(i + 1, steps, size, ys, sum + at(j))
```

The same closure is free when the write's own arguments call it (`closure-called-before`): `ys = xs.set(j, at(j) + 1) ?? xs`.

In the third, an inner list is read out, written and set back while the outer list still refers to it:

```roc nested-get-then-set: a copy per write
inner = rows.get(0) ?? crash "nested_get_then_set: outer in range"
written = rows.set(0, inner.set(j, i) ?? crash "nested_get_then_set: inner in range") ?? crash "nested_get_then_set: outer in range"
```

`List.update` hands the element over unshared, and is free:

```roc nested-update: in place
written = rows.update(0, |inner| inner.set(j, i) ?? crash "nested_update: inner in range") ?? crash "nested_update: outer in range"
```

A dict copies the same way when the old dict is read after an insert, even for its length:

```roc dict-length-after-insert: a copy per write
d2 = d.insert(j, i)
dict_length_after_insert(i + 1, steps, size, d2, sum + d.len())
```

It copies too when a value is read from the dict, written and inserted back while the dict still refers to it:

```roc dict-get-then-insert: a copy per write
l = d.get(0) ?? crash "dict_get_then_insert: key 0 is there"
dict_get_then_insert(i + 1, steps, size, d.insert(0, l.set(j, i) ?? l), sum + j)
```

Taking the value out of the dict first is free:

```roc dict-take-then-insert: in place
l = d.get(0) ?? crash "dict_take_then_insert: key 0 is there"
d0 = d.remove(0)
dict_take_then_insert(i + 1, steps, size, d0.insert(0, l.set(j, i) ?? l), sum + j)
```

### Shapes that copy in the dev build only

In the dev build a helper stays a call that owns its arguments, where the release build specializes the helper first and writes in place. The project checks these shapes too, since a dev-only copy often becomes a release copy once the code around it changes; {{chapter Roc's two builds}} has the project's own case.

The first is a helper that reads its list after writing it:

```roc helper-length-after-set: a copy per write, dev only
bump_length_after = |xs, j, v| (xs.set(j, v) ?? xs, xs.len())
```

Reading the length first is free in both builds (`helper-length-before-set`):

```roc helper-length-before-set: in place
bump_length_first = |xs, j, v| {
	length = xs.len()
	(xs.set(j, v) ?? xs, length)
}
```

The second is a helper that reads the whole record inside the write of one of its fields:

```roc helper-reads-record: a copy per write, dev only
kept = |d, a| (a + d.base) % d.cells.len()
helper_reads_record(i + 1, steps, size, { ..d, cells: d.cells.set(kept(d, j), i) ?? crash "helper_reads_record: in range" })
```

The same index is free when it is bound on the line before (`index-bound-before`): `k = kept(d, j)`, then `d.cells.set(k, i)`.

The third is `?? xs` on a list whose entries hold a reference count, such as a list of strings:

```roc str-list-restored: a copy per write, dev only
ys = xs.set(j, "x") ?? xs
```

`?? crash "..."` in its place is free in every build (`str-list-or-crash`).

### Records and boxes

A record update copies the record around the field it writes, inline sub-records included. A `Box` is Roc's pointer to a value kept apart on the heap. A box carried untouched is free, but every write re-boxes it, one allocation per write. {{chapter Handing the machine on}} shows both at work on the record that carries the interpreter's run.

## The interpreter

The interpreter, js-vm, is the other way to run the subset. Where the compiler turns a program into an executable, the interpreter runs it directly: the front end's bytecode ({{chapter The front end}}) goes to `Vm.roc`, a stack machine written in Roc. Node is the oracle for both programs. The interpreter runs all 63 corpus programs as node does, and the compiler runs 51 of them; each also accepts a little that the other refuses, such as the compiler's `true + 1` ({{chapter Limitations}}). The interpreter runs in two places:

| where | what runs | checked by |
|---|---|---|
| the command line | `js/roc/JsVm.roc`, on a file | `js/oracle.shale`, which checks every corpus program's output against node's |
| the browser | the same VM compiled to wasm, the engine of [the playground](https://roc.lynrummy.com/js/), where a program draws on a canvas ({{chapter A canvas in the browser}}) | `js/page_check.mjs` ({{chapter How it is tested}}) |

The interpreter keeps a whole run in Roc values, so it needs its own memory, its own collector and its own care with copies, the subjects of {{chapter Memory strategy}}, {{chapter The garbage collector}} and {{chapter Handing the machine on}}. At its centre are the VM's loop and the one value the run works on, the machine.

Beside it, `Inspect.roc` formats `console.log`'s output as node's `util.inspect` does, function for function, and `NumberText.roc` writes a number as `String(n)` does.

### The loop only dispatches

The VM's loop fetches the next instruction and hands the machine to `dispatch!`, whose match calls one top-level handler per arm. Each handler is a small function of its own, so the language grows by adding handlers and every function stays small. Here is the heart of the loop. A collection comes first when one is due, and the VM's host, the record of effectful functions it runs on ({{chapter A canvas in the browser}}), hears of it through `host.collected!`:

{{lines js/roc/Vm.roc from "while Machine.is_running($machine)" to "$machine = dispatch!("}}

### The heap is one Roc value

JavaScript shares arrays, objects and closures by reference, and Roc has only values. So the interpreter keeps everything JavaScript shares in one list of cells, the heap, and a JavaScript reference is an index into it. {{chapter Memory strategy}} lays out the heap, the stack and what each operation costs.

### The machine

Everything a run keeps is one record, `Machine.Machine`, handed to each instruction's handler and handed back:

{{lines js/roc/Machine.roc from "Machine : {" to "turtle : Box(Canvas.Turtle),"}}

The boxes in it are the subject of {{chapter Handing the machine on}}: each boxed part is one that most instructions leave alone.

### Where its time goes

Three costs are known:

- Beside the compiler it is slow, as {{chapter The compiler against node}} measures.
- Each instruction is a fetch, a match in `dispatch!` and a handler's call, and the handler copies the machine record on the way in. {{chapter Handing the machine on}} gives that copy's cost and the one profile taken.
- Every instruction also passes the collector's check and the step count, and a property read or write searches the object's own properties, O(p) ({{chapter Memory strategy}}).

The development box closes `perf` to an unprivileged user (`perf_event_paranoid` is 4, `x86/buildrace/PROFILE.md`). The project's own two samplers, one by ptrace and one built into the executables (`x86/satrace/TRIAGE.md` at tag `parked/sat-race`), profile the compiler's executables.

### The interpreter has effects of its own

The VM runs the program inside the Roc call. When the program calls `console.log`, the VM hands the line to its host's `emit!` then and there. A timer waits on the event queue, and a click arrives from the page ({{chapter A canvas in the browser}}). So the VM's loop is effectful, and Roc marks every function on that path with `!` and `=>`: 25 lines of `Vm.roc` declare such a function, and 38 lines across `js/roc/` (lines of the form `name! :`, counted at `45cc256`).

The run's whole state travels with those calls as one value, the machine, and most of the interpreter's performance work is in handing it on cheaply. The heap's cells are handed to the code that writes them as their one owner and taken back after, so a write to the heap stays in place ({{chapter JavaScript's rules for values}}). Every shape that would put a second owner on the heap is a copy cliff. The machine record is kept small, so handing it to each instruction stays cheap ({{chapter Handing the machine on}}).

## Memory strategy

Everything a JavaScript program shares lives in one Roc list, and every operation is shaped so that Roc writes that list in place. A change that gives the list a second owner turns each write into a copy of the heap. The heap's types, the cost of each operation and one line of JavaScript traced through the machine show how the list keeps its one owner.

### A reference is an index

A JavaScript value is one of these, and a `Reference` is the index of a cell in the machine's `cells : List(Heap.Cell)`:

{{lines js/roc/Heap.roc from "Value : [" to "Reference(U64),"}}

A cell is one of these:

{{lines js/roc/Heap.roc from "Cell : [" to "Freed(Heap.Free),"}}

An `Instance` is the object a class makes ({{chapter The front end}}), with its class's marks, which `x instanceof C` reads, and its class's table of methods. Two variables that hold one array hold one index, so each sees the other's writes.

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

In the VM, a call's frame ({{chapter The front end}}) is a run of slots on the operand stack, from its base, so a local is one index into the stack. The values being worked on sit above the slots, and the callers wait in `frames`. A push writes the place at `top`, and appends only past the stack's end:

{{function js/roc/Machine.roc pushed}}

A variable that a closure may capture lives in a box, a `Variable` cell that the frame and its closures share. The parser marks each scope that contains a function literal (`Ast.Capture`), and only those scopes box their variables. A closure's `Fun` cell names an `Environment` cell, its code's number and the boxes it captures.

### What each operation costs

A control is one of the small programs of `js/controls/`, each a loop of one kind of write, checked against what one more pass allocates ({{chapter Roc's two builds}} says how). A write that copies its list adds an allocation to every pass, so a control's count shows a copy at once. A probe times a write at three sizes on the dev build (`js/README.md`, "What the probes say").

| operation | cost | the evidence |
|---|---|---|
| allocate, a cell free | O(1), one `set` | 08-garbage-in-a-call: 1 per pass in release (the object's property list), its cells reused |
| allocate, the free list empty | amortized O(1), an append | the code alone: every control's heap stays one size |
| read a property | O(p) in the object's p properties | 08-garbage-in-a-call reads one per pass; the O(p) is the code's search, `find_first` |
| write a property | O(p) | 04-property-write: 0 release, 1 dev; the probe's write takes 14, 12 and 12 µs beside 2,000, 4,000 and 8,000 objects |
| read an item | O(1), a `get` | the code alone |
| store an item | O(1) | 01-array-store: 0 release, 1 dev; probe flat to 8,000 items |
| push | amortized O(1) | 05-array-push: 1 release (the argument list); probe flat to 160,000 pushes |
| read or write a slot | O(1) | 00-loop: 0 in both builds |
| a boxed variable | O(1) | 02-closure-call's `++c`; probe flat beside 8,000 closures |
| call a closure | O(frame size) | 02-closure-call: 0 release, 1 dev |
| write a shared list | O(n), the list's length: the copy cliff | roc-apps' `get-after-set` copy shape: 1 whole-list allocation per write, every build |

`js/controls/expected-dev.txt` names the cause of each dev count, line by line.

### One line of JavaScript

The line `o.total = o.total + a[i];` runs in a loop whose frame holds `o` in slot 0, `a` in 1 and `i` in 2. These are the instructions `Compile.program` makes for it, printed for this chapter by a scratch program (`Parser.program_of`, `Compile.program`, then `Str.inspect` of each):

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

What the line's instructions touch
```dot
digraph {
  rankdir=LR;
  node [shape=box, style=rounded];
  load [label="LoadLocal (4)"];
  get [label="GetProperty, GetIndex"];
  add [label="Binary(Add)"];
  set [label="SetProperty"];
  pop [label="Pop"];
  stack [label="the stack", shape=box, style=solid];
  cells [label="the cells", shape=box, style=solid];
  load -> stack [label="push a slot"];
  get -> stack [label="replace the top"];
  add -> stack [label="replace the top"];
  pop -> stack [label="clear to Null"];
  get -> cells [label="read"];
  set -> cells [label="List.update"];
}
```

Each instruction is O(1), apart from the two property lookups, which are O(p). The reads copy one `Value` onto the stack and leave the cells alone. The store hands `Heap.with_property` the list straight from the record it updates, `{ ..machine, cells: Heap.with_property(machine.cells, ...) }`, and `List.update` hands its function cell 0 as its sole owner, so the property is written in place. The stack is written in place too, by `set` at `top`.

The cells stay in place while they have one owner. `js/README.md`, "Why the heap is one value", lists the shapes that keep them so, each with a comment where it is used:

- a writer gets the list straight from the record it updates, so only one of the two refers to it at a time;
- a result is taken apart where it is returned, so its machine lives on alone, where a result kept whole for its value would keep a second machine;
- a writer asks what a cell is (`ValueRules.kind_of`) and leaves the cell in the heap, since a cell matched out of the heap is a second reference to its items while the match's arm runs;
- a stack place given up is cleared to `Null`, so a value given up lets go of its strings and lists at once;
- a loop over the machine is a `var $st` loop, so the machine stays out of every closure, where a closure would refer to it a second time;
- the host travels as an argument of its own, since a record of both the host and the machine would be a second reference to the heap.

## JavaScript's rules for values

The compiler's runtime gives values their JavaScript meanings in machine code (`runtime_add` and its kin, {{chapter The compiler to x86-64}}). The interpreter gives them the same meanings in Roc, and hands the heap to the code that applies them, so that the heap's writes stay in place.

In JavaScript, one operator means different things for different values. `1 + 2` adds, and gives `3`. `"a" + 1` turns the number into text, and gives `"a1"`. `"5" * 2` asks for a string to become a number. A property read varies too: with `o` holding `{ x: 1 }`, `o.x` gives `1`, `o.y` gives `undefined`, and `[1, 2].length` reads a property every array has.

In the interpreter, plain Roc functions carry it, one for each piece of meaning: what `+` makes of two values, what a property read gives, what a store does, and the words of each error. The project calls each of these functions a rule. A rule takes values and gives back a value, or stops the run with a message, or throws. The rules live in `ValueRules.roc` and four modules built on it, so each piece of meaning, and each message, has one home.

### The common cases, and the rest

Most operations in a running program are the common cases: two numbers added, an object's own property read, an array's item read. A call to a rule for each would cost more than the work. So each instruction's handler, in `Instructions.roc`, first checks for its common case and does it inline. Everything else goes to a rule.

| JavaScript | instruction | done by |
|---|---|---|
| `1 + 2` | `Binary(Add)` | inline, in `Instructions.binary` |
| `"a" + 1` | `Binary(Add)` | a rule, `ValueRules.add` |
| `o.x` | `GetProperty("x")` | inline, in `Instructions.property_read` |
| `o.y` | `GetProperty("y")` | a rule, `ValueRules.property` |
| `[1, 2].length` | `GetProperty("length")` | inline, in `Instructions.property_read` |

For `+` and the other operators, the check is one match on two numbers:

{{lines js/roc/Instructions.roc from "binary = |machine, operator, at| {" to "_ => Instructions.combined("}}

### `"a" + 1`

The left value is a `Text`, so the match falls through to `Instructions.combined`, which calls `ValueRules.binary`, whose `Add` arm calls `ValueRules.add`. There a string on either side makes both sides text. `ValueRules.text_of` writes the number 1 as `"1"`, as `String(1)` does, and the two join into `Text("a1")`. The VM puts that value in place of the two operands.

In the interpreter, `true + 1` and `"5" * 2` reach the same rules, which mark the subset's edge: each stops the run with a message naming the coercion. The compiler gives `true + 1` node's answer, 2, and refuses `"5" * 2` by name before it writes a byte ({{chapter Limitations}}).

### A missing property

For `o.y`, `Instructions.property_read` looks through the object's own properties, finds `x` alone, and hands the read to `ValueRules.property`. For an object, that rule gives `Undefined` for a missing name, so `console.log(o.y)` prints `undefined`, as node does.

The eight names of `Object.prototype` in `ValueRules.is_prototype_name`, such as `toString`, stop the run with a message, since the subset leaves prototypes out.

### The cells are lent

`List.set(list, i, x)` writes the list's own memory while the list has one owner. With two, Roc first copies the whole list, the copy cliff of {{chapter Roc's copy rule}}.

The heap is one list of cells, a field of the VM's machine record ({{chapter Memory strategy}}). Some rules write it: `a.push(1)` reaches `ArrayRules.array_method`, which writes the array's cell, and a method that makes a new array allocates a cell.

If a rule received the cells while the machine still had them, two values would refer to the heap, and the rule's first write would copy all of it. Every `push` would cost the whole heap.

So the VM takes the cells out of its machine, which is left with an empty list, and hands them to the rule as their one owner. The rule writes in place, and the VM puts back the cells the rule returns. That is all lending means: a hand-off of the only reference, for one call. `Machine.lent` takes the cells out:

{{function js/roc/Machine.roc lent}}

`Machine.shell` makes what the rule receives, a `ValueRules.Machine` of three fields: the cells, the free list, and the run's status, which the rule may set to a fault or a thrown value:

{{function js/roc/Machine.roc shell}}

The rule returns a `ValueRules.Got`, its value and that record after it. `Machine.with_got` puts the cells and the free list back, and the value on the stack, or takes on the fault or the throw.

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

The allocation controls check it ({{chapter Roc's two builds}}). 05-array-push pushes through this path, and its release build makes exactly one allocation per pass, its list of arguments (`js/controls/expected.txt`). A copy of the heap at each push would add a second.

### The four modules on it

`ValueRules` has the operators, the property reads and writes, and the patterns. Four modules have the rest, one kind of value each, and each takes the lent cells and returns a `Got`:

| module | what it has |
|---|---|
| `StringRules` | the methods of strings (`text_method`), those that count by position on ASCII text alone |
| `ArrayRules` | `push`, `pop`, `splice` and the other array methods that take only values; `map`, `filter`, `sort` and the others that call the program back run the VM's loop, so the VM runs them |
| `CollectionRules` | the walks that a spread, a pattern and `for ... of` make, and the methods of Maps and Sets |
| `BuiltinRules` | the starting globals, what `new` makes, and the builtins that give a value alone |

`console.log`, the canvas, the timers, the program's own functions and the host stay with the VM.

## The garbage collector

The interpreter's collector visits every cell of the heap in one pass. A second owner of the cells would cost the most there, and the collector's design follows from that. The compiled programs carry a collector of their own, over raw memory ({{chapter The compiler to x86-64}}).

### What it does

`Collector.roc` is the VM's garbage collector, a precise mark and sweep, the technique of McCarthy's Lisp (1960). The VM names its roots, `marked` follows every reference from them through the cells, and `swept` turns each unmarked cell into a `Freed` cell on the free list. A live cell keeps its index, so every reference stays valid across a collection.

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

The sweep is where memory comes back:

{{lines js/roc/Collector.roc from "swept : " to "{ cells: $cells, free: $free, live: $live }"}}

Writing `Freed` over a garbage cell drops the cell that was there, and Roc's reference counting returns what the cell referred to (an object's properties, an array's items, a closure's boxes) to the allocator at that write. The heap's list keeps its length, and {{chapter Memory strategy}} shows an allocation taking a freed place. So each program in `js/heaps/`, which makes an object per pass, peaks at about 4 MB (`62110109`).

### Shaped around the copy cliff

Roc's copy cliff shapes the collector: a write to a list that something else still refers to copies the whole list first ({{chapter Roc's copy rule}} lists the shapes). Three rules keep every write in place:

- The marks are a list of their own. `marked` reads the cells and writes only its marks and its stack of cells waiting to be visited, each in place, so every list it writes is its own. A mark bit inside each cell would make the first mark copy the heap.
- The sweep owns the cells. `collected` takes the cells out of the machine with `lent` before it calls `swept`, so each `set` in the sweep is the list's only reference and writes in place:

{{function js/roc/Machine.roc collected}}

- The waiting stack reuses its places. A visited cell's place is written over by the next one pushed, so the stack grows only to the mark's deepest point.

The heap programs' peaks of about 4 MB measure these three rules most closely (`62110109`). The controls give a coarser measure. A collection comes about once in a thousand passes of 08-garbage-in-a-call (`js/controls/expected-dev.txt`), so a copy of the heap at each would add about a thousandth of an allocation per pass, well inside the 0.05 per pass, either way, that `tools/alloc_ladder.shale` allows a count.

### Its roots, and when it runs

The roots are the machine's data:

{{function js/roc/Machine.roc roots}}

A collection is due when the free list is empty and the heap has reached its threshold. After each one, the threshold is twice what the collection kept, and at least 1,024 cells, so a collection's cost, O(heap), comes to amortized O(1) per cell allocated:

{{function js/roc/Machine.roc is_collection_due}}

Between two instructions every value the program holds is in the machine. The one exception is a builtin that runs a callback, such as `filter` or `sort`: what it keeps across the callback waits on the stack, where the collections inside the callback see it. A live value that names a freed cell stops the run, since it means a root was missed.

### The collector on the page

Two samples show the collector at work. `js/tests/55-garbage.js` makes 1,800 short-lived pieces, an object, an array and a closure each, in 12 rounds, so the memory view's sawtooth shows its teeth. node checks it as it checks every corpus program, and the page lists it third (`a57db770`). Here is the memory view's top chart after one run on the page: the cells in use climb as the program allocates and drop at each collection, a dashed line, and the dots are what each collection kept.

```shot garbage-memory
The memory view's chart of the cells in use over one run of the garbage sample (js-book/canvas_shots.mjs).
```

`onCollect(fn)` is a playground extra, like `onClick` and outside JavaScript: its handler hears each collection after the sweep, as an event that runs between instructions, as a timer does. Node keeps its own collector hidden from a program, so the canvas log `9-garbage-heard` records that sample, in `js-canvas` and on the page (`aa391df8`). The handler sits in the boxed event queue, so a program that ignores `onCollect` pays one match inside each collection, and each of its instructions costs what it costs in any other program.

## Handing the machine on

The interpreter's performance work comes down to {{chapter Roc's copy rule}} and three habits that follow from it, each about the machine record of {{chapter The interpreter}}. They apply to any Roc program that threads one large record through a loop:

| habit | why | what it saves |
|---|---|---|
| know that a value is copied when it is handed on | each instruction copies the whole inline record once | - |
| box what is rarely written | a boxed part is one pointer in that copy | fib(22) takes 82 ms with the event queue boxed, 123 ms with it inline (`15686d94`) |
| stay under 256 bytes | LLVM copies a record of up to 256 bytes with vector moves, and calls `memcpy` past it | fib(22) takes 99 ms with the machine at 248 bytes, 110 ms at 312 (`3aba5cf7`) |

### A value is copied when it is handed on

Every VM instruction takes the machine and hands it back: `dispatch!` passes it to the instruction's handler, which returns an update of it, `{ ..machine, pc: ... }` or the like. A record update copies the record around the field it writes, so each instruction copies the whole inline record once, however little it changes. That cost is the record's size, paid at every instruction, and the next two habits keep the size down.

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

A part of the machine that most instructions leave alone still adds its bytes to that copy on every instruction while it sits inline. Behind a `Box` it is one pointer. The event queue is the plainest example: only timers and clicks touch it. Inline, the field and a timer's clear read so:

```roc Vm.roc: the queue inline
events : Events.Queue,

Timer(number) => { ..machine, events: Events.without_timer(machine.events, number) }
```

Boxed, as in `15686d94`, each of its few writers unboxes it, writes, and boxes the result:

```roc Vm.roc: the queue boxed
events : Box(Events.Queue),

Timer(number) => { ..machine, events: Box.box(Events.without_timer(Box.unbox(machine.events), number)) }
```

With the queue boxed, the release build runs fib(22) in 82 ms and the loops in 350 ms, against 123 ms and 441 ms with it inline, and every allocation count is the same either way (`15686d94`'s message). Since every write re-boxes, a box suits a part that is rarely written after it is made.

To find a field worth boxing, list each field of the record beside the handlers that write it. A field that only a few rare instructions write is a candidate: the event queue (the timer builtins and the event loop), the turtle (the turtle's builtins), the collector's schedule (a collection). A field that most instructions write, such as the program counter or the stack's top, stays inline, since boxing it would add an allocation to most instructions. Then weigh the record's size against the line below. `tools/machine_size.shale` pins the machine's size exactly, so a change that moves it fails the gate until the commit says why.

### Stay under 256 bytes

LLVM copies a record of up to 256 bytes with eight vector moves, and calls `memcpy` for a bigger one. The machine is 248 bytes, with the builtins, the collector's schedule and count, and the step and effect budgets boxed (`3aba5cf7`). With those parts inline it is 312 bytes, and every instruction pays a `memcpy` call. Boxing the collector's schedule alone leaves 288 bytes, still past the line, and the times stay where they are at 312.

On the release build, best of five CPU times, fib(22) takes 99 ms at 248 bytes and 110 ms at 312, and the nested loops 439 ms and 495 ms. At 312 bytes, `memcpy` is 16% of fib's profile (`3aba5cf7`).

`js/README.md` draws the lesson: a field added inline counts against the 256. Boxing one part pays off only once the whole machine is under the line. The line is a cliff: a machine past it pays the whole `memcpy`.

## A canvas in the browser

The playground at [roc.lynrummy.com/js/](https://roc.lynrummy.com/js/) runs the interpreter in a browser, where a program draws as it runs. It is also the one place where the VM's effects reach a screen, so it shows most plainly how a pure Roc program hands effects to a host.

### What a program sees

In the playground, a program is JavaScript from the subset plus a deliberately small API for one 400 by 400 canvas. It is a toy's API, sized for sketches, games of one screen and demonstrations:

| kind | the names |
|---|---|
| drawing | `background`, `fill`, `noFill`, `stroke`, `noStroke`, `line`, `rect`, `circle`, `ellipse`, `polygon` and `text`, named after p5.js's but a small set of their own, with colors as CSS strings |
| a turtle | `forward`, `back`, `turn`, `penUp`, `penDown` and `goto` |
| input | `mouseX()`, `mouseY()` and `keyIsDown(key)`, read when called, and `onClick(handler)` |
| time | `setTimeout`, `setInterval` and their clears, and a `function frame(t)`, which the page calls 30 times a second |
| the memory view's hook | `onCollect(handler)`, which hears each garbage collection |
| output | `console.log`, which writes under the canvas |

That is the whole of it: a program draws, listens and waits, and the page's DOM, the network and other files stay out of its reach. The playground's "click dots" sample uses most of it:

{{file js/canvas/7-click-dots.js}}

```shot click-dots
The click-dots sample after six clicks on its canvas (js-book/canvas_shots.mjs).
```

### The page

The page is `js/web/`. `js_page.js` makes everything the page shows, its styles included, so the HTML is only a door: an editor, the canvas and the console. `js_runner.js` loads `js.wasm`, the interpreter compiled from Roc, and starts a program. Then it calls the program one frame at a time, about 30 times a second. Each frame is a tick of the program's clock (`Vm.tick!`) that runs the clicks queued since the last tick, the timers due and `frame(t)`. `js_painter.js` paints each effect's line on a 2D canvas as it arrives, and the browser shows the canvas when the frame's call returns. The page's JavaScript only loads, ticks and paints; the program itself runs in the wasm. What reaches the canvas is the program's drawing alone, as here for the fractal tree sample:

```shot fractal-tree
The fractal tree sample's canvas, each branch two smaller ones (js-book/canvas_shots.mjs).
```

One frame on the page
```dot
digraph {
  rankdir=TB;
  node [shape=box, style=rounded];
  tick [label="js_runner.js\nevery 1/30 s"];
  vm [label="Vm.tick!\nclicks, timers, frame(t)"];
  emit [label="emit!\na line per effect"];
  paint [label="js_painter.js\n2D canvas"];
  tick -> vm -> emit -> paint;
}
```

The memory view, `js_memory.js`, is a popup with two small charts of the last run. The top one is the heap's cells in use, which climb as the program allocates and drop at each collection, a sawtooth; the bottom one is the wasm memory's size.

The page runs a program on the browser's main thread, so it limits the program to step budgets: 3,000,000 steps before the first frame and 300,000 per frame, where the VM counts calls and loop passes (`js/README.md`, "Pitfalls").

`js/build.shale` names every file but `index.html` after a hash of its contents, so a browser always loads the scripts that match its page. The build replaces the page only after `js/page_check.mjs` passes.

### How an effect travels

The interpreter reaches the world through a host, `Canvas.Host`, a record of four effectful functions:

{{lines js/roc/Canvas.roc from "Host : {" to "collected! : {"}}

An effect happens when the program calls for it: the VM hands each one to `emit!` in program order, `console.log` included, so a program that stops halfway has drawn what it drew before the stop. A read, `pointer!` or `key!`, is asked of the host when the program asks. `collected!` hears of each collection once it has swept. Every effect has one written form, `Canvas.line_of`, so a sample's golden log is the very text the page paints from.

Three hosts, one interpreter
```dot
digraph {
  node [shape=box, style=rounded];
  vm [label="Vm"];
  host [label="Canvas.Host"];
  page [label="the page"];
  rec [label="js-canvas"];
  cli [label="js-vm"];
  vm -> host [label="effects"];
  host -> page;
  host -> rec;
  host -> cli;
}
```

| host | module | what it does with an effect |
|---|---|---|
| the page's | `JsApp.roc`, on the platform in `js/wasm/` | calls into the page's JavaScript while the Roc call runs |
| the recording host, `js-canvas` | `JsCanvas.roc` | writes every effect and every read as a line, for the golden logs |
| `js-vm`'s | `JsVm.roc` | prints each log as it is made |

### The queue and its clock

`Events.roc` has the one queue that every callback goes through. A timer's callback, a click, the canvas's next `frame(t)` and a call of the `onCollect` handler after a collection are each an event, due at a time in milliseconds. The earliest runs first, and of two due at one time, the one queued first.

The clock is virtual. It reads 0 while the program's own code runs, and moves to each event's time as that event runs: on the page, a tick moves it on to the frame's time (`Vm.tick!`), and `js-vm` moves it from event to event until the queue is empty. So the order of the callbacks follows from the program alone: a program prints the same on every run, and the same as node. Take this program:

```js
setTimeout(function f() { console.log("f"); }, 10);
setTimeout(function g() { console.log("g"); }, 0);
console.log("x");
```

| step | the clock | what runs | it prints |
|---|---|---|---|
| the program | 0 | queues `f` due at 10 and `g` due at 1, then logs | `x` |
| the first event | 1 | `g` | `g` |
| the second event | 10 | `f` | `f` |

`g` is due at 1: `Events.timer_requested` raises a delay below 1 ms to 1 ms, as node does. Node 22 and the dev build of `js-vm` each print `x`, `g`, `f` for it. The clock's column is read from `Events.roc`: an event is due at the clock plus its delay, and `with_event_taken` moves the clock to the due time of the event it takes.

## Roc's two builds

Roc has two backends. The dev backend (`--opt=dev`) compiles in about a second and emits code that is mostly stack moves. The release build (`--opt=speed`) goes through LLVM and compiles slowly, and the VM it makes runs fib(22) about nine times faster: 99 ms of CPU against about 860 (`js/README.md`). Three findings about the pair tell a reader which build answers which question.

### A dev timing says little

Dev timings can disagree with release timings, even in direction. In one measured case, a change to `js-run`, a tree-walking interpreter of the subset, ran fib(22) in 642 ms on the dev build against master's 676, and in 169 ms on the release build against master's 121: faster than master on dev, and 40% slower in release (`3b4f9bd1`).

### Some copies happen only in dev

The dev build makes some copies the release build skips, at a helper's boundary ({{chapter Roc's copy rule}} lists three such shapes). The project's own code shows one. A rule that takes the VM's whole machine as an open record makes the dev build copy the cells on every write through it: in that shape, 05-array-push's dev count is 12.73 allocations per pass, against 3 with the small machine that the rules take (`d8d6b7fe`). The VM lends that small machine to the rules ({{chapter JavaScript's rules for values}}). Such a shape tends to copy in release too once the code around it changes, so the project checks the dev counts as exactly as the release counts.

### Count on dev, time on release

`js/controls/` has nine small programs, each a loop that does one kind of write. `js/controls.shale` runs each at 1,000 and 10,000 passes and checks what one more pass allocates, exactly, in both builds: `expected.txt` for release and `expected-dev.txt` for dev, where each line explains its allocation. Counts are deterministic, so a change that moves one shows in the dev build's counts within seconds, and most trials end there. Times are taken on the release build, once a change's counts stay put, from one shared build (`tools/roc_build.shale` keys each build by its inputs), as roc-apps' `CLAUDE.md` (section 9) and `js/README.md` say.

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

### The interpreter's release build

A build's time sets the pace of every change, and RC1's release build is the slowest step in the project's loop: `js-vm`'s takes 91 s (`js/README.md`'s status line).

The interpreter works RC1's release pipeline harder than most Roc projects do. Jack Scully profiled the compiler on this code at roc-apps' [`762c7d3a`](https://github.com/showell/roc-apps/commit/762c7d3a): most of a build's time goes to SpecConstr, a pass of RC1's release pipeline. His three pull requests speed up that pass. Each is measured alone, on his machine, against the 271 s release build of `js-run`, the tree-walking interpreter (the pull requests' descriptions):

| pull request | what it changes | `js-run`'s release build |
|---|---|---|
| [#13408](https://github.com/roc-lang/roc/pull/13408) | puts cheap checks ahead of the pass's inlining queries | 166 s |
| [#13409](https://github.com/roc-lang/roc/pull/13409) | restructures the walk those queries run | 63 s |
| [#13410](https://github.com/roc-lang/roc/pull/13410) | stops a recursive function from unrolling into its own body; `fib.js` runs 12% faster and `loops.js` 14% | 83 s |

He puts the three together at about 12 times faster for this repository's code specifically (Zulip, #off topic > LLVM). They are expected to merge after Roc 0.10, so every build time above is RC1's own.

### js-x86 building a program

The compiler turns the question around: how long from a program's source to an executable on the disk? `x86/buildrace.shale` times js-x86 against `roc build` of the same race written in Roc, at `--opt=dev` and at `--opt=speed`, the build whose executables the races run (`x86/buildrace/README.md`). These are warm builds on a quiet box, the medians of three (`x86/RACES.md`, the run at `6949841`; for the executables, `x86/RC2.md`, a trial of Roc's next release candidate beside the pinned RC1):

| from a race's source to an executable | build time | the executable it makes |
|---|---|---|
| js-x86 | 30 to 600 ms, big daddy the longest | 30 to 45 KB stripped for fib, bank and fourteen (`x86/RACES.md`); across the races, 0.44 to 1.61 times node's time ({{chapter The compiler against node}}) |
| `roc build --opt=dev`, warm | 0.02 to 0.03 s | about 2.3 MB, and 10 to 25 times slower than `--opt=speed`'s |
| `roc build --opt=speed`, warm | 1.05 to 3.50 s | 32 to 180 KB, the races' Roc contestants |

Only js-x86 builds big daddy. On the three races ported to Roc, js-x86 builds 15 to 50 times faster than `--opt=speed` (`x86/buildrace/PROFILE.md`, "The build race, before and after"). Roc's dev build is faster still, and its executables run 10 to 25 times slower than `--opt=speed`'s.

## How it is tested

A check is trusted once it has been seen to fail. Each check below compares the code with a fixed answer, and each count is exact.

### The compiler's checks

`x86/programs.shale`, a tier of the default `check.shale`, compiles each of the 97 programs in `x86/tests/` and checks what its executable prints, and its exit code, against node's. Each of the 51 programs in `x86/tests/refused/` names the refusal `js-x86` must print, or the line its executable must stop with. Then the script compiles the corpus and checks that its matches are exactly those of `x86/corpus.txt`, so a program that starts or stops matching fails the gate until the list moves. Every executable runs under the torture tiers too:

| tier | what it does |
|---|---|
| `heapwalk` | checks every block's header at the exit (`x86/COLLECTOR.md`) |
| `gcalways` | collects at every allocation, and walks the heap after each collection |
| `gcsample` | collects each time 64 KiB more are taken, for a program too big for `gcalways` |
| `guardsflip` | takes every side exit of a versioned loop at every eighth of its tests, so the general copies run too |

The script also pins two counts across `x86/tests/`: the calls the inliner puts in line, 52 sites and 759 instructions (its `INLINED`), and the loops placed twice, 39 loops and 989 instructions (its `VERSIONED`).

`x86/hello.shale` runs the backend's 137 expects, the encoder's 122 among them, each of those checking one instruction's bytes, and `x86/fib.shale` runs the compiler's 348 (each script's `EXPECTS` pins its count). `x86/cost.shale proof=1`, another tier, checks the instruction counter on a loop of 10, 20 and 30 trips, whose head must run one time more than its trips and whose body once per trip (`b4bb941`). `x86/remarks.shale` checks each kernel's optimization remarks against a golden ({{chapter What the compiler leaves to an optimizer}}).

### The interpreter against node

`js/oracle.shale`, also a tier of `check.shale`, checks `js-vm`'s transcript and exit code on every corpus program, all 63, against node's, and every refusal against its message. Every program runs, and the run fails if any one fails. It also runs with `collect=every`, which collects after every instruction that allocates, and programs 51 to 53 keep values in each kind of root while collections run.

`check.shale js=1`, the allocation tier, runs the nine allocation controls of {{chapter Roc's two builds}}, in both builds. A missing expected file fails the run (`80b5e681`).

### Golden logs for the canvas

`js/canvas.shale` checks each of the 9 canvas samples against its log of effects for scripted frames, keys and clicks, and a log moves only by an explicit freeze.

### The page check

`js/page_check.mjs` drives the page's own JavaScript under node. It checks the wasm against node on every corpus program and refusal, checks the samples against their golden logs, and checks the memory view. The build replaces the page only after it passes.

### Planted faults

A planted fault is a deliberate bug that shows a check catches it. Each is planted once, recorded in its commit and taken out. The compiler's checks catch these:

| the fault | commit |
|---|---|
| a wrong expected byte of `lea`'s encoding, and a wrong hello-world text | `c3ff721` |
| `<` lowered with the wrong condition | `0c5ea7e` |
| each rule of the inliner's budget | `22361e1` |
| three faults in the heap's headers and pages | `a328636` |
| a block after a conditional jump left uncounted, and the counters' addresses halved | `x86/COST.md`, the counter's proof |

The interpreter's checks catch these:

| the fault | the check that fails | commit |
|---|---|---|
| `console.log`'s line width at 72 instead of 80 | one program | `278631d8` |
| the event queue left out of the roots | program 52 | `b623437d` |
| `filter`'s item left off the stack | program 53 | `b623437d` |
| a wrong expected count | 00-loop, by name | `80b5e681` |
| a memory view with its collection marks taken out | page_check | `668c52ca` |
| the machine's expected size set to 247 | `tools/machine_size.shale`, naming 248 | its header |

## Limitations

The subset covers a part of JavaScript on purpose, and it will never cover every corner of the language. A program that steps outside it is refused with a message naming what it used. Inside it, the interpreter prints what node prints on every corpus program, and the compiler's executables do on 51 of the 63. The differences from node that the record knows of are listed below, beside the refusals.

The limits fall in four groups, in the book's order: the compiler, which runs less of the subset; the runtime, small on purpose; the language, with a few known differences from node; and a few that come from the tools.

### The compiler

The compiler runs less of the subset than the interpreter does, and says where. It refuses a program that uses what it leaves out, by name and before it writes a byte. What only a value can decide, the executable checks as it runs, and it stops with a line `x86: ... is not compiled yet` and exit 1 (`x86/README.md`):

- `console.log` writes a number only when it is an integer of at most 2^53, `NaN`, an infinity or -0. A fraction stops the executable, and four of the 12 corpus programs it misses stop there ({{chapter The compiler to x86-64}}).
- `Math.sin`, `cos`, `tan` and `atan` are refused, since node's last digits are those of V8's port of fdlibm; so are `Number`, `JSON`, `new Date()` and the array methods `at`, `fill` and `flat`.
- A string must be ASCII: a length here counts bytes, where JavaScript counts UTF-16 units.
- An uncaught error stops the executable with exit 1, where node also prints its report of the source line; `console.log` of an error, or of an array or object of more than 100 items, stops it too.
- `%` of fractions, and `**` with a fraction, a negative exponent or a power past 2^53, stop the executable.
- A recursion goes deeper than node's: node throws between 9,000 and 10,000 calls of a one-line recursion, the executable between 80,000 and 90,000, so a program between the two runs here and throws in node.
- The heap is 2 GiB; past it the program stops with a line saying the heap is full.

### Runtime

- At the command line, both programs give a program a small runtime: `console.log`, the timers, and the builtins `js/README.md` lists under "The subset" (`Math`, the methods of strings, arrays, Maps and Sets, `Object.keys` and its kin). Files, processes, `require`, the network and node's other modules are out of reach.
- The compiler accepts two things that `js-vm` refuses: `Date.now()`, and `+` of a boolean, `undefined` or `null`, which it makes a number as node does, so `true + 1` is 2 (`x86/README.md`).
- In the browser, where the interpreter alone runs, a program gets only the playground's small API: one 400 by 400 canvas, the mouse and keys, the timers, `frame(t)`, `onCollect` and `console.log` ({{chapter A canvas in the browser}}). Every statement of the program runs in the Roc VM, compiled to wasm, and the page's own JavaScript paints the lines the VM emits.
- Promises, `async` and `await` are refused, so timers are the one way to wait, on a virtual clock that runs each callback after the program, in node's order.
- An interval never cleared stops after 100,000 callbacks with a message, where node runs it for good (`js/README.md`, "The subset").
- On the page, a program is limited to step budgets, 3,000,000 before the first frame and 300,000 per frame ({{chapter A canvas in the browser}}).

### Language

The language covers numbers, strings, arrays, objects, closures, `let` and `const`, `try` and `finally`, `switch`, destructuring, optional chains, spread, Maps, Sets and classes ({{chapter Introduction}}). These are the interpreter's known differences from node:

- Printing or listing a class instance, or printing a class, is refused: node prints an instance by its class's name first (`js/README.md`, "Classes are syntax sugar").
- An instance's property named `"þsuper m"` reads the method `m` of the parent of its class, since `super.m` is written as that key; in node it is `undefined` (the same section). The key starts with þ, outside ASCII, so only a program that spells that letter can reach it.
- An exhausted Map iterator still sees entries added after it finished, where node's stays done. No corpus program tests this yet.
- A builtin's callback (`map`, `sort`, a Map's `forEach`) throws a RangeError once 400 calls wait under it, where a plain call goes 10,000 deep, near node's own limit (`f4320451`).
- A string method that counts positions is refused on non-ASCII text: JavaScript counts UTF-16 units, and these strings are UTF-8 (`js/README.md`, "The subset").

The parser refuses these forms, each with a message that names it: getters and setters, `#private` names, class fields, static blocks, computed method names, class expressions, `this` outside a class's code or in a static method, `super` misused, a constructor that returns a value, `extends` of anything but a class declared above, a class's name declared again or assigned, `new` on a program's own function, `var`, `in`, `eval`, regular expressions, async and modules. The interpreter's run refuses `==` and the other coercions, and the rest of `js/README.md`'s list, "The subset", where only the run can see them.

### The tools

- `js-vm` takes the program as one command-line argument, limited to 128 KiB (`js/README.md`, "Pitfalls").
- `onCollect` and the other canvas builtins are this project's own, so logs of effects judge them in place of node.

## Appendix A: The playground's samples

Each of these runs in [the playground](https://roc.lynrummy.com/js/), where it can be changed and run again. Each console sample is followed by what js-vm prints for it, made when the book is built.

{{listing samples}}

## Appendix B: The tested programs

### The corpus

The interpreter prints what node prints for each program, which `js/oracle.shale` checks, and the compiler's executables do for the 51 that `x86/corpus.txt` lists. Each name links to the program; the three that the playground features are in full in Appendix A.

The compiler has tests of its own beside these: the 97 programs of `x86/tests/`, each checked against node, and the 51 of `x86/tests/refused/`, each checked against its refusal or its stop (`x86/programs.shale`, {{chapter How it is tested}}).

{{listing corpus}}

### The refused programs

The interpreter refuses each program with the message under its name, which the program's first line gives.

{{listing refused}}

## Appendix C: The tools

The project leans on these outside tools for its builds, its checks, its measurements and this book. Each row names a tool, what the project uses it for, and the files that run it.

| tool | what it is used for | where |
|---|---|---|
| Roc, pinned at 0.1.0_RC1 | builds both programs, `js-vm` and `js-x86`, the playground's wasm and the book's app | `roc-version`; `.shale/prelude.shale`'s `pinned_roc` |
| node 22 | the oracle: what node prints for a program is what both programs must print; the opponent in the races; it also runs the page check and the Chromium tools | `js/oracle.shale`, `x86/programs.shale`, `x86/race.shale`, `js/page_check.mjs` |
| headless Chromium | drives the staged book pages and the playground for their checks and pictures, over its DevTools protocol | `tools/chromium.mjs`; roc-apps' `book_builder/tools/book_check.mjs`; `js/page_shots.mjs`; `js-book/canvas_shots.mjs` |
| clang | compiles the playground's wasm host, `js/wasm/platform/host.c` | `js/build.shale` |
| objdump (binutils) | disassembles js-x86's executables at the addresses the code runs at; it also checked the encoder's expected bytes | `x86/profile.shale`, `x86/cost.shale`, `x86/README.md` |
| llvm-mca 18 | models what a compiled block costs on the box's CPU, Cascade Lake: micro-ops, port pressure, throughput and one pass's latency | `x86/cost.shale`, `x86/COST.md` |
| Graphviz | draws the book's diagrams when the book is built | roc-apps' `book_builder/tools/draw_diagrams.shale`, run by `js-book/book.shale` |
| the book builder | turns `js-book/book.md` into the book's pages, with roc-markdown for the text and roc-syntax-color for the code, and runs the negatives lint | roc-apps' `book_builder/`; `js-book/app/main.roc` |
| roc-alloc-trace | counts a Roc program's allocations for the controls of {{chapter Roc's two builds}} | `tools/alloc_trace.shale`, `js/controls.shale` |
| Shale | runs every script here: the checks, the builds, the races and this book's build | `check.shale` and every other `.shale` file |

### llvm-mca and the cost tier

The races run on a shared two-core virtual machine, and their timings move with its load. `x86/cost.shale` measures what the bytes alone decide: it compiles each race, disassembles the executable with objdump, and hands llvm-mca the fast path of a range of bytecode instructions. Run twice, it prints the same tables byte for byte (`x86/COST.md`, "How to run it"). LLVM stays outside the compiler: llvm-mca reads only the disassembly of the bytes js-x86 writes (`07e599b`).

Its tables say what an instruction count alone misses: which instructions bound a loop. The SAT race's watch loop is the loop of its search that visits each clause watching a literal just made false. Its hot path is 67 instructions, its own code runs 88.33 instructions per trip, and llvm-mca puts the hot path at 11.7 cycles per pass, bound by port 0 (`shale x86/cost.shale counted=1 loop=1 races=sat`, at `45cc256`). Tag tests and their branches are cheap there, since they run in parallel, off the loop's bound. Frame stores weigh more, since Cascade Lake retires one store per cycle, and a loop with many of them is bound by the store port (`x86/COST.md`).

The counter of {{chapter What the compiler leaves to an optimizer}} is the tier's other half, and it is js-x86's own code. With `counted=1`, `x86/cost.shale` also hands llvm-mca every block that ran, and each block's count times its throughput, summed, is the run's predicted cycles, a model for comparing two builds of one race (`x86/COST.md`, "The counter"). A counted executable is a separate file from the race's, and runs 3 to 10 times as long.