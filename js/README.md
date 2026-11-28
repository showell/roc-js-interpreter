# JavaScript, in Roc

A subset of JavaScript run by a bytecode VM written in Roc, a web
playground where a program draws on a canvas as it runs, and a corpus that
holds the language to node.

The code here was written by AI coding agents (Claude), with human
supervision.

**Status (2026-11-27):** 63 of 63 corpus programs print what node 22
prints, byte for byte, timers and uncaught throws included, and 79 of 79
programs outside the subset are refused with the message they must give,
on the VM's usual collection schedule and collecting at every allocation.
Nine canvas samples are held to their logs of effects, one of them driven
by scripted clicks alone and one by timers, restarted by a scripted click.
The VM collects its garbage, so js/heaps/'s programs, which make an object
a pass, hold about 1,024 cells and peak near 4 MB on the dev build. In the
release build it runs fib(22) in 99 ms, and its release build takes
91 s. The page builds into the dev channel, and roc.lynrummy.com/js/ runs
the same VM, memory view included.

## The subset

Every program in the subset is real JavaScript, so `node` is a free oracle:
what node prints for it is what the interpreter must print.

- **Values:** numbers (F64), strings, booleans, `null`, `undefined`, arrays,
  plain objects, functions, errors, Maps and Sets, and the instances of
  classes.
- **Classes,** as syntax sugar (below): a constructor, methods and static
  methods, `extends` with `super(...)` and `super.m()`, `new C(...)`,
  `this` in a class's constructor and methods and the arrows inside them,
  and `x instanceof C` for a class `C`.
- **Statements:** `let` and `const` with block scope (a `for` loop's `let`
  is a new variable each pass, as closures see it), `if`, `while`,
  `do ... while`, the C-form `for`, `for ... of` over arrays, strings, Maps,
  Sets and their iterators, `switch` (cases compared by `===`, falling
  through, `default` anywhere), `return`, `break` and `continue`, labelled
  too (`break outer`), `throw` of any value, `try` with `catch (e)`, a
  `catch` pattern or a `catch` with no binding, and `finally`, and function
  declarations, hoisted.
- **Destructuring,** in declarations, assignments, parameters, `catch` and
  `for ... of`: array patterns with holes and rest (`[a, , ...rest]`),
  object patterns with renames, defaults and rest (`{ x, y: why = 2,
  ...others }`), nested; and default and rest parameters (`function f(a,
  b = a + 1, ...more)`).
- **Expressions:** arithmetic and `**`; the bitwise operators `&`, `|`,
  `^`, `~`, `<<`, `>>` and `>>>` on numbers (each operand made a 32-bit
  integer by ECMAScript's ToInt32, or ToUint32 for `>>>`: NaN and the
  infinities 0, fractions toward 0, the rest modulo 2^32; a shift's count
  modulo 32), with JavaScript's precedence (the shifts between `+` and
  `<`, `&`, `^` and `|` between `===` and `&&`); `<`, `>`, `<=`, `>=` on
  numbers or on strings; `===` and `!==`; `&&`, `||`, `??`, `!`, `?:` and
  `typeof`;
  assignment, the compound assignments, the logical ones (`??=`, `||=`,
  `&&=`) and `++` and `--`; property and index access, and optional
  chains (`a?.b`, `a?.[k]`, `f?.()`); calls; `new` of the builtin
  constructors below; arrow functions and function expressions, closures
  included; array and object literals (with shorthand properties, methods
  and spread, `{ ...o }`); template strings; and spread (`...`) of anything
  iterable into an array literal or a call's arguments. `+` joins when
  either side is a string, an array or an object, as in JavaScript.
- **Errors:** the interpreter's own errors are JavaScript's, caught by
  `catch` with node's `name` and `message` (`TypeError: Cannot read
  properties of null (reading 'x')`, `o.f is not a function`,
  `ReferenceError: x is not defined`, `RangeError: Maximum call stack size
  exceeded`). `new Error(message)`, and `TypeError`, `RangeError`,
  `ReferenceError` and `SyntaxError` the same way, make one. A throw nothing
  catches ends the run as node ends it, a timer's and a click's included:
  js-vm prints `Uncaught <the first line node prints of what was thrown>
  (line <n>)` and exits 1 (js/oracle.shale writes node's own report, its
  stack and all, as that line).
- **Builtins:** `console.log`, formatted as node formats the subset's
  values (line breaks past 80 columns, grouped columns for long arrays,
  depth 2, the quoting rules, `Map(2) { 'a' => 1 }` and `Set(1) { 1 }`);
  `Math`'s `floor`, `ceil`, `round`, `trunc`, `abs`, `sign`, `sqrt`, `pow`,
  `min`, `max`, `sin`, `cos`, `tan`, `atan`, `fround`, `PI` and `E`; arrays'
  `length`, `push`, `pop`, `shift`, `unshift`, `splice`, `join`, `indexOf`,
  `lastIndexOf`, `includes`, `at`, `slice`, `concat`, `reverse`, `sort`,
  `fill`, `flat`, `flatMap`, `forEach`, `map`, `filter`, `some`, `every`,
  `find`, `findIndex`, `findLast`, `findLastIndex`, `reduce`,
  `reduceRight`, `keys`, `values` and `entries`; strings' `length`,
  indexing, `charAt`, `charCodeAt`, `at`, `indexOf`, `lastIndexOf`,
  `includes`, `startsWith`, `endsWith`, `slice`, `substring`,
  `toUpperCase`, `toLowerCase`, `trim`, `trimStart`, `trimEnd`, `split`
  (with a limit), `replace` and `replaceAll` (a string by a string),
  `repeat`, `padStart`, `padEnd` and `concat`; `new Map(entries)` and `new
  Set(values)`, with `get`, `set`, `add`, `has`, `delete`, `clear`,
  `size`, `forEach`, `keys`, `values` and `entries`, keys compared as
  SameValueZero and kept in the order first set; `Object.keys`, `values`
  and `entries`; `String(x)` and `String.fromCharCode`; `Array.isArray`,
  `Array.from` (an iterable, or an object with a `length`, with a mapper)
  and `Array.of`; `Number.isInteger`; and the timers, `setTimeout(f, ms)`,
  `setInterval(f, ms)`, `clearTimeout(timer)` and `clearInterval(timer)`,
  on a virtual clock (below).
- **Timers run after the program, in the order node runs them.** Each is
  due `ms` after the moment it was set (a delay below 1, or left out, is
  1 ms, as node makes it), and they run earliest first, two at one time in
  the order they were set. The clock is virtual: it reads 0 while the
  program runs and moves to each callback's time as it runs, so a
  program's output is the same on every run, and the same as node's
  (`js/tests/36-timeouts.js` to `38-nested-timeouts.js`). node's own
  clock is real, so on a busy box its order moves; the oracles run node
  with `js/node_clock.cjs`, its timers on the same virtual clock. js-vm runs
  callbacks until none is left; an interval never cleared, which node runs
  for good, stops at 100,000 callbacks with a message saying so.
- **Out of it:** `this` outside a class's code, `new` on a function of the
  program, prototypes, getters and setters, `#private` names, class fields
  and static blocks, class expressions, printing or listing a class's
  instance (below), `==` and the other coercions (`"3" * 2`, `true + 1`, `"7" | 0`, `~true`),
  `var`, `eval`, regular expressions, `in`, `instanceof` of anything but a
  class's name, computed property names, async and modules; printing an
  error (node prints its stack) or an iterator, an iterator's `next`, a
  Map's or a Set's method read outside a call; `startsWith` and `endsWith`
  from a position, a replacement with `$` patterns or a function,
  `localeCompare`, and the number methods (`toFixed`); a timer's arguments
  after its delay, and printing or reading a timer (node's is an object it
  prints; ours is a handle `clearTimeout` takes, and nothing else); two
  parameters of one name, and a function declared as the lone body of an
  `if`, a `while` or a `for`. A name declared twice in one scope, a `let` or
  `const` as such a lone body, a `break` or a `continue` with nothing to
  leave, and a destructuring with no value are refused as node refuses
  them, with its SyntaxError.
- **Why `this` stays out of plain functions, and `new` of them:** `this` is
  bound by how a function is called (a method call, a plain call, which in
  node's sloppy mode binds the global object the subset has no value for, a
  callback a builtin makes, a timer's), so every call path would carry a
  receiver; `new` with `prototype` methods needs every property read to walk
  a prototype link. A class needs neither, below.

### Classes are syntax sugar

The parser writes each class declaration as plain functions before
`Resolve` runs (`ClassDesugaring.roc`), so `Resolve`, `Compile` and the
VM never meet a class, a `new` of one, `this` or `super`. A class's methods
are one function each for the whole class, made once, in a table of the
class's own (a plain object); each takes the receiver as its first
parameter. This class and its subclass

```js
class Point {
  constructor(x) { this.x = x; }
  get() { return this.x; }
  static origin() { return new Point(0); }
}
class Pixel extends Point {
  constructor(x, color) { super(x); this.color = color; }
  get() { return super.get() * 2; }
}
```

are written as one `let` each, of names no program can write (`this` is a
reserved word, and the others hold a space or a `.`):

```js
let #methods Point = { get: function get(this) { return this.x; } },
    #construct Point = function (this, x) { this.x = x; },
    Point = function Point(x) {
      const this = <a new instance, marked ["Point"], of the table #methods Point>;
      #construct Point(this, x);
      return this;
    },
    Point.origin = function origin() { return Point(0); };
let #extends Pixel = Point,
    #methods Pixel = {
      ...#methods Point,
      get: function get(this) { return this["þsuper get"]() * 2; },
      "þsuper get": #methods Point.get,
    },
    #construct Pixel = function (this, x, color) { #construct Point(this, x); this.color = color; },
    Pixel = function Pixel(x, color) { /* as Point, marked ["Pixel", "Point"], of #methods Pixel */ },
    Pixel.origin = Point.origin;
```

`new C(...)` is the call `C(...)`, `C.s` written after the class is the
variable `C.s`, and an arrow inside a method sees `this` by ordinary
capture. An instance has its class's table from the start, so a parent's
constructor calls a subclass's override, as in node.

**The VM's part in it is three rules.** A class's instance is a heap cell of
its own (`Heap.Cell`'s `Instance`): an object marked with the names of its
class and of each class it extends, which `x instanceof C` reads, so it holds
up the chain, and holding its class's table.

- **A property an instance doesn't hold is read from its table**, so `o.m`
  is the class's method, the same function for every instance (`a.m ===
  b.m`, as in node), unless the instance was given a property `m` of its own,
  which then wins.
- **A method call passes its receiver first**: `o.m(...)`, or `o[k](...)`
  (`CallIndexed`), of a method (a function whose form is `Method`,
  `Bytecode.Code`'s `form`) puts `o` in the method's first parameter,
  `this`. A computed key's call with a spread is refused.
- **Any other call of a method passes `undefined` there**: a method read off
  an instance and called alone, or passed as a callback, has `this`
  undefined and throws node's TypeError when it reads a property of it.

node prints an instance as `Pixel { x: 1, color: 'red' }`, its class's name
first, so console.log of an instance (or one inside an array or an object),
`Object.keys`, `values` and `entries`, `{ ...x }` and an object pattern's
rest end the run, `js: unsupported: printing or listing a class instance`.
console.log of a class is refused too (node prints `[class Point]`).
`JSON.stringify` and `for ... in` are outside the subset already.

**What the parser refuses, and why:** a class's name declared again or
assigned (so `C`, `C.s` and `#methods C` always name the one class, and two
classes of one name); `extends` of anything but a class declared above it;
a derived class's constructor that doesn't call `super(...)` once, as a
statement of its own, before any `this`; a constructor that returns a value;
`super.m` in a constructor, or of a method no parent has; `this` and `super`
in a static method or in a `function` inside a method; and getters,
setters, `#private` names, class fields, static blocks, computed method
names and class expressions. A class's property other than a static method
(`C.name`) is a function's property, which the VM refuses as it refuses any.

**Where it differs from node, knowingly:** a program that reads an
instance's property `"þsuper m"` gets its class's parent's method `m` where
node gets `undefined`; no ASCII text is that key.

**A program outside the subset gets an error that names what it used,
never a wrong answer.** The parser refuses the forms it can see (`js:
unsupported: getters, setters and async methods (line 3, column 3)`), and the interpreter stops at the
ones only a run shows (`js: unsupported: an operator on a string and a
number (a coercion) (line 2)`). A position-counting string method on
non-ASCII text is one of these: JavaScript counts UTF-16 units, and the
interpreter's strings are UTF-8.

## The canvas playground

The page's programs have a few builtins of our own beside JavaScript's: the
canvas library (`Ast.Library`'s `Canvas`). They take p5.js's names, but they
are a small set of our own with no promise of p5.js's behaviour, and the
page lists them:

- **Shapes:** `background(color)`, `fill(color)`, `noFill()`,
  `stroke(color, width)`, `noStroke()`, `line(x1, y1, x2, y2)`,
  `rect(x, y, w, h)`, `circle(x, y, r)`, `ellipse(x, y, rx, ry)`,
  `polygon([[x, y], ...])` and `text(words, x, y, size)`, on a 400 by 400
  canvas with its origin at the top left. Colors are CSS color strings.
- **A turtle:** `forward(n)`, `back(n)`, `turn(degrees)` (clockwise),
  `penUp()`, `penDown()` and `goto(x, y)`. It starts in the middle, facing
  up; each move with the pen down is one `line`.
- **Input:** `mouseX()`, `mouseY()` and `keyIsDown(key)`, read when called,
  and `onClick((x, y) => { ... })`, a handler called with each click on the
  canvas, in canvas units, in the next frame. A second `onClick` replaces
  the first.
- **The collector, heard:** `onCollect(({ cells, live, before }) => {
  ... })`, a playground extra like `onClick`, not JavaScript: a handler
  called after each collection with the heap's cells, those it found live
  and those in use just before it. The VM queues the call on the event
  queue once the collection has swept, due at once, so it runs between
  instructions as a timer does (after the program, or after the callback
  the collection ran in), never inside the collection. A program without
  one pays nothing for it. node has no collector to hear, so a program
  using it is held as a canvas sample is, to its log
  (`js/canvas/9-garbage-heard.js`), and js-vm, on the core library,
  refuses it as it refuses every canvas builtin. A second `onCollect`
  replaces the first.
- **A frame loop:** a program that declares `function frame(t)` has it
  called 30 times a second, `t` being the frame's number over 30.

**The second sample, "all features,"** is the corpus program
`js/tests/54-big-daddy.js`, which js/build.shale writes into the page's list,
so node holds it: a day in a little city that uses every feature of the
subset, in stages (a census parsed from text, a clerk's lookups that fail, a
merge sort, Dijkstra's shortest walks, a prime sieve, a word count and an
evening on the timers), each printing a checksum. Its `SIZE` scales the work;
at its default, 5, node takes about 55 ms of CPU, 40 of them node's own start.

**The third, "garbage collection,"** is the corpus program
`js/tests/55-garbage.js`, written into the list the same way: rounds of short-lived
objects, arrays and closures, with a live set that rises and falls, so the
collector runs about 25 times in a fifth of a second on the page. It ends by
pointing at the memory link, whose chart shows each collection as a tooth;
`page_check.mjs` holds its run to at least 5 collections, each marked.

**One queue, one clock.** A timer's callback, a click and the next
`frame(t)` are each an event on the interpreter's queue (`Events.Queue`),
due at a time on its virtual clock. The page ticks the clock a frame at a
time (`Vm.tick!`), to the frame's own time, and each tick runs what is
due by then: the clicks queued since the last tick, then the timers and the
frame in the order of their times. So `frame(t)` is a convenience on the
same queue, and on the page a timer runs in the frame of its time, 30 to a
second. A program runs on for as long as something waits (an event queued,
or a click handler), and the page stops calling it when nothing does.

**Drawing is an effect, made when the program calls for it.** The
interpreter hands each effect to its host (`Canvas.Host`, a record of four
effectful functions: `emit!`, `pointer!`, `key!` and `collected!`) at the moment the
program makes it, in program order, `console.log` included. So a draw, a
log and another draw reach the host in that order, and a program that
stops halfway has drawn what it drew before the stop. A read is asked of
the host when the program asks for it.

**The page's memory view.** A "memory" link beside the run controls opens a
popup with the last run's heap over time, its cells in use climbing between
collections and dropping at each, and the memory strategy in a few
sentences (`js/web/js_memory.js`). The VM tells its host of each collection
once it has swept (`collected!`: the heap's cells, those in use just before
and the live ones), which the page's host hands on as a line `memory
collected <cells> <before> <live>`, and each call into the program ends with
`memory cells <cells> <in use>` (`JsApp.roc`). The free list is linked
through the freed cells, so in use is counted by walking it
(`Heap.in_use_count`), at a sample alone, never an instruction.
js_runner.js keeps those as a timeline, each point with the wasm memory's
size, thinned past 1,200 points; the other hosts ignore `collected!`.

Each effect has one written form, a line (`Canvas.line_of`), and there are
three hosts:

- **The page's** (js/wasm, `JsApp.roc`): the platform's hosted functions
  (`js/wasm/platform/Host.roc`) call into the page's JavaScript while the
  Roc call runs, and `js_page.js` paints each line as it arrives; the
  browser shows the canvas when the call returns.
- **The recording host,** `js-canvas` (`JsCanvas.roc`): every effect and
  every read a line, with a line `frame <n> <t>` before each tick. The
  pointer rests at the middle; an argument says which keys are down in
  each frame, and another where the canvas is clicked before which frame,
  each click a line `click <x> <y>`.
- **js-vm's,** on the core library: a log is printed as it is made, and
  nothing else can happen.

**A canvas builtin isn't node's, so the samples have an oracle of their
own:** `js/canvas.shale` holds each sample in `js/canvas/` to its golden log
(`<name>.log`) for the frames, keys and clicks `js/canvas/goldens.txt`
names, and `page_check.mjs` holds the wasm to the same logs. A log moves only by
`freeze=<name>`, with every moved line explained in the commit.

**The rails.** The program before its first frame may run 3,000,000
steps and make 20,000 effects, and each frame 300,000 and 20,000
(`Canvas.run_limits`, `Canvas.frame_limits`); past either, the run stops with
a message that names the budget. A frame's budget covers all its tick runs:
its clicks, its timers and its `frame(t)`. The program's own scope outlives its last
statement (`Vm.start!`), as a page keeps a script's, so each frame sees
the variables it declared.

## Laying it out

The interpreter is `js/roc/`: `Lexer.roc` makes tokens with their lines and
columns, `Parser.roc` reads them into `Ast.roc`'s tree by recursive descent,
laying out each scope's names, and `Resolve.roc` places every name read or
written in those layouts before the run. `Compile.roc` makes each function
a list of `Bytecode.roc`'s instructions, `Vm.roc` runs them (its loop
and calls; `Instructions.roc` what each instruction does, `Machine.roc` the
machine and its stack), and
`Collector.roc` frees the cells its roots don't reach. `ValueRules.roc`
holds the rules JavaScript's values follow, and four modules built on it
hold one kind of value's each: `StringRules.roc` the methods of strings,
`ArrayRules.roc` those of arrays, `CollectionRules.roc` the walks and the
methods of Maps and Sets, and `BuiltinRules.roc` the globals and the
builtins. `Events.roc` holds the queue of callbacks and its virtual clock,
`Heap.roc` what JavaScript shares by reference, `Inspect.roc` console.log's formatting (node's `util.inspect`,
function for function), and `NumberText.roc` writes a number as `String(n)`
does. `Canvas.roc` is the canvas library: its effects, their written form,
the turtle and the host's type. `JsVm.roc` is `js-vm`, the command;
`JsCanvas.roc` is `js-canvas`, the recording host. `JsApp.roc` is the page's
wasm module, on the platform and host in `js/wasm/`; `js/web/` is the page.

## The bytecode VM

The VM puts every value a program holds into its machine, so a collector
can find them all, and each instruction's handler is a small function of
its own, so no one function grows with the language.

- **The pipeline:** the lexer, the parser and `Resolve`, then `Compile`,
  which lays out each function's frame and makes its code, then `Vm`, a
  stack machine whose loop only fetches and dispatches.
- **Frames are slots on the operand stack,** a call's parameters, its
  blocks' and loops' variables, and the boxes it captures, each named by its
  place from the frame's base; callers wait in `frames`. A variable of a
  scope with a function literal inside (`Ast.Capture`) lives in a box, a
  heap cell (`Heap.Cell`'s `Variable`) its frame and its closures share; a
  closure's `Fun` cell names an `Environment` cell, its code and the boxes
  it captures. A `for` loop whose body makes closures gives each pass a
  fresh box. So the roots a collector needs are the live stack, the frames
  and the cells, all data.
- **The collector marks from the machine and sweeps onto a free list**
  (`Collector.roc`, `Machine.roots`). Its roots are the stack up to its top
  (each frame's slots, its boxes and the function it runs, a caller's
  half-made values, a `finally`'s held throw), the builtins, a throw on its
  way to a handler and the event queue's callbacks. It runs before an
  instruction, once no cell is free and the heap holds twice what the last
  collection kept (never under 1,024 cells), so a cell costs amortized
  O(1). Between instructions no value lives in Roc's own locals, but for a
  builtin that runs a callback: what it keeps across the callback (the
  item `filter` keeps, the items `sort` orders) waits on the stack. A freed
  cell stays in its place as a link of the free list, so a reference never
  moves; the value rules allocate from the same list (`Heap.allocated`).
  `js-vm --collect-at-every-allocation` collects after every instruction
  that allocates, and `js/tests/51` to `53` hold values through each kind
  of root while collections run, so a missed root shows as a wrong answer
  or as the collector's own stop (a live value naming a freed cell).
- **Control flow is jumps,** relative to the instruction after them; a loop
  makes its own `break`s and `continue`s jumps once it knows its end.
- **A read before a declaration is decided when compiling** wherever it can
  be: in the declaring function, a read written before the declaration
  always runs before it (a block's scope starts afresh each time), so it
  compiles to its ReferenceError, and only a read through a box checks at
  run time.
- **The value rules live in modules of their own.** A property read, an
  operator on mixed values, a string method, a builtin that calls nothing
  back, and the messages they make live once, in `ValueRules` and the four
  modules built on it (`StringRules`, `ArrayRules`, `CollectionRules`,
  `BuiltinRules`); the VM's fast paths settle the common cases (numbers, an object's own property,
  an array's item) and hand the rest to the rule. A rule takes a machine of
  the cells and a status (`ValueRules.Machine`), and the VM lends it its
  cells and puts back what it gives (`Machine.lent`, `Machine.shell`), so the cells
  have one owner while the rule writes them. A rule generic over the VM's
  whole machine (an open record) would need no lending, but the dev build
  copies the cells a rule writes through one, so the controls would see a
  copy a write.
- **A builtin that calls back runs the loop again** (`forEach`, `map`,
  `sort` and their kin, `Array.from` with a mapper): it pushes the function
  and its arguments, runs until that frame returns, and takes the answer off
  the stack, the receiver and the array being built waiting on the stack.
- **A `try` pushes a handler, which is data:** its frame, where its
  `catch` or `finally` starts and how high the stack stood. A throw lands at
  the innermost one, the frames and the stack above it given up. A
  `break`, a `continue` or a `return` that leaves a `try` runs its
  `finally` on the way, compiled where it stands.
- **The callbacks go through one queue** (`Events.roc`): the VM queues a
  timer, a click and the canvas's `frame(t)` by its rules and, once the
  program finishes, its own frame kept at the bottom of the stack
  (`Vm.start!`), runs each in turn on the same virtual clock: all of them,
  as js-vm does, or those due by a frame's time (`Vm.tick!`), as the page
  does.
- **Steps** count calls and loop passes, not statements; js-vm's budget is
  200,000,000.

**What the dev controls show (2026-11-24, `js/controls.shale opt=dev`,
held to `js/controls/expected-dev.txt`):** every control flat: 0, 1, 1, 0,
1, 2, 2, 4.08 and 3.04 allocations a pass for 00 to 08. 08-garbage-in-a-call
makes an object a pass inside a call; its 0.04 is the collector's own
lists, made once a collection. The one a call makes is a list of 112 bytes,
the same at every size, which roc-alloc-trace's `where` puts down to
`Machine.pushed`; rewriting the write three ways didn't move it. On the dev
backend fib(22) takes about 860 ms of CPU (best of three, with the
collector's check before every instruction).

**What the release build shows (2026-11-24, `js/bench`'s programs, the
fastest of five, a quiet box):** fib(22) takes 99 ms, and the loops
439 ms. The release controls (`js/controls.shale`, held to
`expected.txt`) allocate nothing a pass but a call's argument list, a Map
key's identity and a new object's property list. js-vm's release build
takes 91 s. `memcpy` doesn't show in fib's profile (`perf record`).

**The machine stays at most 256 bytes inline (`Machine.Machine`); it is 248.**
Every instruction hands the machine back, and a handler copies it on the
way in. LLVM copies a record of up to 256 bytes with eight vector moves and
calls `memcpy` for a bigger one, so a machine past 256 bytes pays a call on
every instruction. So what an instruction doesn't write sits in a box: the
event queue (inline, it made fib(22) take 123 ms), the turtle, the
builtins, the collector's schedule and count, and the step and effect
budgets. At 312 bytes, with the last three inline, `memcpy` took a sixth of
fib's time, which ran in 110 ms and the loops in 495 ms (alternated with
this build's runs). A field added inline counts against the 256: boxing one
part alone, while the machine stays past the line, changes nothing.

## Why the heap is one value

JavaScript shares arrays, objects and closures by reference: two variables
that hold one array see each other's writes. Roc has only values. So the
interpreter keeps everything JavaScript shares in one Roc value, the heap, a
list of cells (an object, an array, a closure, a builtin, an error, a Map, a
Set, an iterator, a captured variable's box, a closure's environment) named
by index, and a JavaScript reference is that index. The machine
(`Machine.Machine`: the heap, the operand stack, the frames, the handlers, the
step count) is handed to each instruction's handler, which answers it back.

**Roc writes a list in place only while nothing else refers to it, so one
stray reference to the heap makes every write copy the whole heap.** The
shapes that keep it unique, each with a comment where it is used:

- **A cell is written by `List.update`** (`Heap.with_property` and its
  siblings), which hands its function the cell with nothing else referring
  to it, so the props or items are written in place. The dev build boxes
  the function's capture, one small allocation a write (not a copy), which
  the dev controls name; the release build makes none.
- **A writer is handed the list straight from the record it updates,**
  `{ ..machine, cells: Heap.with_property(machine.cells, ...) }`.
- **Every result is taken apart where it is answered,** `{ machine: ruled,
  value } = got`. A result kept whole for its value keeps its machine too,
  and each write made while it lives copies.
- **A writer asks what a cell is (`ValueRules.kind_of`), and never matches the
  cell out of the heap:** the matched cell is a second reference to its
  items for as long as the arm runs.
- **The write inside a taken-out cell is a function of its own**
  (`Heap.items_with`). Written inline in the match arm, beside a binding, a
  store into an array of N items copies the N items.
- **A place the stack gives up is cleared.** The stack never shrinks: a
  pop lowers `top` and writes `Null` where the value was, so no value left
  above `top` is a second reference to a string or a list.
- **`s += e` on a string grows the string where the slot holds it**
  (`Instructions.local_appended`), so a string built one piece at a time is not
  copied per piece.
- **A Map's or a Set's table sits in a list of one in its cell,** so every
  cell stays an object's size while `List.update` still writes the table
  in place (`Heap.with_entry`).
- **A Map's or a Set's walk keeps its place by an entry's ordinal, not its
  index** (`Heap.Table`). A deleted entry stays, `Gone`, until the gone
  outnumber the standing, when the delete drops them all
  (`Heap.compacted`): a table holds at most twice its size, and a walk
  under way, an iterator kept aside included, still meets the rest in
  order (`js/tests/57-map-set-churn.js`).
- **A helper that may write hands the machine back whatever it finds**
  (`CollectionRules.iterated`): a caller that kept its own machine for the
  case of a value that isn't iterable held a second reference while the
  helper wrote, and the write copied the heap.
- **No closure captures the machine;** a loop over it is a `var $st` loop.
- **The host is an argument of its own, never a field of the machine.**
  Following BASIC's workhorse pattern, the handlers take several arguments
  (`host`, then the program, then the machine, then the rest) where one
  record would do: a record holding the machine is a second reference to
  the heap for as long as it lives. The host refers to nothing of the
  machine, so carrying it costs nothing.

**A variable is read by its place, never by its name.** `Resolve` gives
every name a slot (how many scopes out, and where there), and `Compile`
turns each into a slot of the frame or a box the frame holds. Reading a
local is an index into the stack from the frame's base.

**The VM collects** (`js/heaps.shale`): on its dev build (`js/heaps.shale
opt=dev`, 2026-11-24) each js/heaps/ program that makes garbage,
`heaps/2-object-a-pass-in-a-call.js` included, holds 1,024 cells, and each
peaks at about 4 MB, `heaps/5-map-churn.js` too, whose 50,000 keys pass
through a Map and a Set of ten (19.8 MB with the gone entries kept). A caller's half-made values (the left side of a `+`, the
arguments made so far, the object a method is called on) wait on the
operand stack, where the collector sees them, so it collects anywhere
between two instructions ("The bytecode VM", above).

**What the controls count.** `js/controls.shale` runs each control in
`js/controls/` (an empty loop, then the probes' six writes, one each, a
Map's write and garbage made in a call) at 1,000 and 10,000 passes on
`tools/alloc_ladder.shale`, which counts `roc_alloc`'s calls exactly, and
holds what one pass allocates to `js/controls/expected.txt` (release) and
`expected-dev.txt` (dev). A copy is an allocation a pass, so a write that
stops being made in place turns a control red by name.

**What the probes say (2026-11-24, the dev backend, nothing else heavy
running).** Each write's cost, at three sizes, in CPU time, so rough:

| probe | µs a write | at N = | shape |
|---|---|---|---|
| a property write beside N objects | 14, 12, 12 | 2,000, 4,000, 8,000 | flat |
| N pushes onto one array | 16, 16, 14 | 20,000, 80,000, 160,000 | flat |
| a store into an array of N items | 18, 16, 16 | 2,000, 4,000, 8,000 | flat |
| a string built by N appends | 11, 11, 12 | 20,000, 80,000, 160,000 | flat |
| a closure's variable, N closures beside it | 18, 25, 17 | 2,000, 4,000, 8,000 | flat |
| a push and a pop on an array of N items | 22, 28, 19 | 2,000, 4,000, 8,000 | flat |

## Running it and the tests

    shale js/oracle.shale      # js-vm, then every program through node and js-vm
    shale js/oracle.shale collect=every   # js-vm collecting at every allocation
    shale js/probes.shale      # js-vm, then the copying probes at three sizes
    shale js/controls.shale    # js-vm --opt=speed, then count each control's allocations
    shale js/controls.shale opt=dev   # the same on the dev build, held to expected-dev.txt
    shale check.shale js=1     # the controls in both builds, held to their expected counts
    shale js/bench.shale       # both builds, then time js/bench/'s programs
    shale js/heaps.shale       # js-vm --opt=speed, then each program's cells, live cells, collections and peak memory
    shale js/canvas.shale      # js-canvas, then hold every canvas sample to its log
    shale js/dump.shale        # js-dump, then hold js/dump/loop.js's bytecode to js/dump/loop.txt
    shale js/build.shale       # build the page into the dev channel, :9210/js/

Each script but the last takes its commands from tools/roc_build.shale
(`js/js_builds.shale`'s `js_build`), which builds one only when its cache
holds no build of the same inputs: a second run of unchanged code compiles
nothing, and its line says `reused`. js/build.shale builds the page's wasm
itself.

and, with the page built, to see it draw in headless Chromium:

    node js/page_shots.mjs http://localhost:9210/js/ <dir> "turtle spiral" 1
    node js/page_shots.mjs http://localhost:9210/js/ <dir> "Click to place" 0 click:100:120,300:90
    node js/page_shots.mjs http://localhost:9210/js/ <dir> "Click to place" 0 click:100:120 width:390

Each run shoots the sample first as picked, before Run (`before.png`),
where the page shows only a line saying the program hasn't run: no canvas
and no console until Run, and again after a pick or an edit. Stop leaves
what was drawn in view.

`js/oracle.shale` is a tier of `check.shale`. It builds `js-vm` on the dev
backend and runs each program in `js/tests/` through node and through
`js-vm`; the two transcripts, exit codes included, must match. Each
program in `js/tests/refused/` names in its first line (`// refused:
<text>`) what `js-vm`'s last line must say. Nothing is skipped: the run
fails unless every program passes.

`js/canvas.shale` is a tier of `check.shale` too.

`js/dump.shale` is one as well. `js-dump "<program>"` (`JsDump.roc`) prints
the bytecode `Compile.program` makes for a program, an instruction a line,
each function's code headed by its frame size, how its arguments arrive and
what its entry does; it runs nothing. The script holds one program's dump
exactly, the loop whose body the book's Memory strategy chapter walks
through, and `freeze=1` writes it anew.

`js/build.shale` compiles the host, `js/wasm/platform/host.c`, with clang
to a wasm object, then builds `JsApp.roc`, which Roc links with that object
into `js.wasm` (the platform's `exports:` name the page's exports), writes `js_samples.js` from
`js/canvas/`, `js/console/` and the featured corpus programs, and replaces the page only after `js/page_check.mjs` passes.
Every file but `index.html` is named by its bytes (`js_page.<hash>.js`,
`js.<hash>.wasm`, the first 16 hex digits of its sha256), each file's
references to the others rewritten first, so a deploy can't leave a browser
running a stale script beside a new page; the check finds the files from
`index.html` as a browser does, and fails on a name that leads nowhere or a
file nothing names. The check drives the page's own `js_runner.js` and `js_page.js` under node:
it holds the wasm to node on every corpus program and refusal (ticking each
program's clock as the page does, so its timers run, and node's timers
waited for), to the golden logs on every canvas sample, and runs every sample on the page, each
shown from its top. Unlike BASIC's host, this one needs no checkout
of the Roc compiler's source: the Roc hands it its buffers, takes back each
line it emitted (`drop_bytes`) and keeps the run in one box, so the host
never lays out a Roc list itself.

`js/probes.shale` is a first look at what a write copies: each probe in
`js/probes/` is timed at three sizes, and a write's cost that stays flat
across them is a write in place.

## Pitfalls

- **`js-vm` takes the program as an argument,** so a program is held to
  the kernel's limit on one argument (128 KiB).
- **The page runs a program on the browser's main thread,** held to the
  rails above so a loop that never ends stops with a message rather than
  freezing the tab. js-canvas on the dev backend takes about 2.0 s of CPU
  to run a frame out of its 300,000 steps, and 8.8 s for a program out of
  its 3,000,000 (`js/canvas/rails/`, 2026-11-24), so a frame near its
  budget slows the loop well below 30 a second before it stops it.
- **A turtle's trigonometry is exact only on the square headings,** so a
  turtle that walks a square ends where it began; at any other heading its
  positions carry a float's rounding, and the logs show it.
- **Calls nest 10,000 deep, but a builtin's callback only 400 deep.**
  The VM throws node's RangeError at 10,000 nested calls
  (`ValueRules.max_depth`), near node's own limit, since a call is a frame
  of the VM's stack, data. A builtin that calls back (`map`, `sort`, a
  Map's `forEach`) runs the loop again, a Roc call deeper, so a callback
  called from 400 calls deep or more throws the same RangeError
  (`Vm.max_callback_depth`), where node would go on: the dev build's own
  stack overflows near 700 callbacks nested through `sort`
  (`js/tests/56-call-depth.js`).
- **Built on the dev backend,** js-vm runs `fib(22)` in about 0.86 s of
  CPU, and in about 0.10 s in the release build (2026-11-24). Its release
  build takes about 90 s on a 2-core box, so a round takes its
  release numbers once, never per step. The dev backend shows the code's
  shape, which is what the probes look at; a release build is for
  measuring speed.
