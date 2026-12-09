# roc-js-interpreter

The code here was written by AI coding agents (Claude), with human supervision. Point an agent at this repo to extend it: `CLAUDE.md` gives it the rules.

A subset of JavaScript run by a bytecode VM written in Roc, a web playground where a program draws on a canvas as it runs, and a corpus that holds the language to node. Every program in the subset is real JavaScript, so node is a free oracle: what node prints for a program is what the interpreter must print.

Its parts, each with its own README or manuscript:

- [js/](js/README.md): the interpreter, its playground and its tests. Its README says what the subset holds, how the VM and its collector work, and how each part is tested.
- [js-book/](js-book/book.md): the book *Compiling JavaScript in Roc*, built with roc-apps' book builder. It tells how the compiler and the interpreter work and what they taught us about Roc.
- [x86/](x86/README.md): js-x86, a compiler from the subset (and from KavaScript) to static Linux x86-64 executables, every byte written by Roc, with its own mark-sweep collector; how much of the corpus it compiles is held in `x86/corpus.txt`.
- [kava/](kava/README.md): KavaScript, the subset with optional types, ownership and cost claims, and its front end; the language itself is [kava/LANGUAGE.md](kava/LANGUAGE.md).
- [wasm/](wasm/README.md): a WebAssembly target, for typed KavaScript.
- [native/](native/README.md): the platform kava, js-x86 and js-to-wasm are built on, Roc's default platform redone with a C host whose memory comes from glibc's malloc rather than brk alone, held to the default byte for byte.
- [canvas/](canvas/campfire/README.md): scenes in plain JavaScript drawn on a canvas (the robot campfire), headed for typed KavaScript on wasm.
- [playground_kava_programs/](playground_kava_programs/): every program the playground offers, in the page's order as `js/playground.shale` lists it.
- [benchmark_kava_programs/](benchmark_kava_programs/): the races' Kava contestants, each racing a Roc program of the same work.
- [benchmark_roc_programs/](benchmark_roc_programs/): the races' Roc contestants, each named for its race, with the modules they share and the platform the wasm ones run on.
- [quality_assurance/](quality_assurance/README.md): every gate's entry point, one script a tier, with the static checks and the Roc lints.
- [RACES.md](RACES.md): where the races stand against Roc, on x86 and on wasm, and how each verdict is taken.
- [QUEUE.md](QUEUE.md): the compiler's pending work in one place, by outcome, each item's state and where its detail lives.
- [QUADRATIC.md](QUADRATIC.md): the ledger of the compiler's own slowdowns that grew faster than they should.
- [GBA.md](GBA.md): a future backend to the Game Boy Advance, and what it must respect before it's built.

The first two moved here from [roc-apps](https://github.com/showell/roc-apps) with their history, so a commit message older than the move may name a file of roc-apps that this repository doesn't have.

## Before you build

- **The checkouts beside this one.** The book and the tools reach four repositories by relative path, so clone each next to this checkout, in the same folder:
  - [roc-apps](https://github.com/showell/roc-apps), whose `book_builder/` builds the book (the book's app names its platform and builder package as `../../../roc-apps/book_builder/...`);
  - [roc-syntax-color](https://github.com/showell/roc-syntax-color), which colors the book's code;
  - [roc-markdown](https://github.com/showell/roc-markdown), which the book builder imports;
  - [roc-alloc-trace](https://github.com/showell/roc-alloc-trace), which counts the allocations the controls hold (`js/controls.shale`).
- **The Roc pin.** `roc-version` names the Roc nightly, installed at `~/tools/roc-<pin>/roc`. It moves in step with roc-apps' pin, since the book builder holds its Roc to roc-apps' `roc-version` exactly. A sandbox that can't reach Roc's releases takes the compiler from roc-apps' toolchain release, as roc-apps' `CLAUDE.md`, §2, says.
- **clang**, the system's, compiles the playground's wasm host, `js/wasm/platform/host.c`, for `--target=wasm32-unknown-unknown`; Roc links the wasm itself (`js/build.shale`).
- **node 22** runs the oracle and the page's check, and Chromium, found through `PLAYWRIGHT_BROWSERS_PATH`, runs the book's check and the page's shots.
- **[Shale](https://github.com/showell/shale)** runs every script here. On our box Shale is the only shell, and the scripts reach the dev channel and the sibling checkouts through its mounts (`build:`, `repos:`).

## Checking it

    shale quality_assurance/run_default_gates.shale              # the full gate: lints, roc fmt, the roots built or checked, their expects and every tier's programs
    shale quality_assurance/run_canvas_demo_gates.shale          # the canvas demos' checks, after every merge
    shale quality_assurance/run_js_vm_allocation_gates.shale     # the controls' allocations, in the release and the dev build
    shale quality_assurance/run_compile_scaling_gates.shale      # kava's and js-to-wasm's compile-scaling tier
    shale quality_assurance/run_playground_programs_on_x86_gates.shale   # every playground program on x86, held to node
    shale js/build.shale       # the playground, built and checked, into the dev channel's /js/
    shale js-book/book.shale   # the book, built and checked, into the dev channel's /js-book/

`js/README.md`, "Running it and the tests", lists the rest.

## Where it runs

The playground is [roc.lynrummy.com/js/](https://roc.lynrummy.com/js/) and the book is [roc.lynrummy.com/js-book/](https://roc.lynrummy.com/js-book/). Both are published by roc-apps, whose `site/` folder holds the live site. The page's link home, `../shared/home.js`, is the site's own file, which the site supplies in its dev channel and on the live site alike.

## License

UPL 1.0; see [LICENSE](LICENSE).
