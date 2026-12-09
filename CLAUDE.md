# roc-js-interpreter

A subset of JavaScript and KavaScript, its typed sibling, with an
interpreter, two compilers (x86-64 and wasm), a playground and a book, all
in Roc ([README.md](README.md) lists the parts). The docs orient and drift;
the code and the tiers are what is true.

The general habits are roc-apps' (its `CLAUDE.md`, `docs/roc-style.md` and
`docs/roc-notes.md`): the Roc quality standard, the commit and gate rules,
Shale for every shell step. This file adds only what is particular here.

- **The gates** start in `quality_assurance/` (its README lists them), one
  zero-argument script a tier, run from the root. The gates a change
  needs follow from what it can break (quality_assurance/README.md,
  "Choosing the gates"); a batch of merges is pushed once
  `shale quality_assurance/run_default_gates.shale` prints
  `run_default_gates: N of N passed` on it.
  `quality_assurance/run_canvas_demo_gates.shale` is run before pushing
  a merge that touches kava/, wasm/ or js/: every canvas demo's
  check (canvas/*/, each named in its README), which only it runs.
  `run_js_vm_allocation_gates.shale` is the allocation tier,
  `run_compile_scaling_gates.shale` is the compile-scaling tier, run before
  any merge that touches kava/, `run_playground_programs_on_x86_gates.shale`
  holds the playground's programs on x86, and `js/build.shale` and
  `js-book/book.shale` are the page's and the book's own gates. The benchmark ladder's rung 1
  (benchmark_races/LADDER.md) holds the kernels' optimization remarks to their goldens.
- **Hold a count exactly only where it is a fact.** Each `roc test` holds
  all its expects passing, never their number. A count held at zero is
  exact (the static scripts' classes, the Roc recipes' zeros), and so are
  the corpus's outputs to node, the refusal texts, the controls'
  (`js/controls/expected*.txt`) and ROOTS. The Roc recipes' non-zero counts
  in `quality_assurance/lint_roc_files.shale`'s `HELD` are exact too, a debt from roc-apps'
  quality baseline: when one falls, HELD moves down in the same commit, so
  a fixed finding can't hide a new one at the same number.
- **The Roc is the pin** in `roc-version`, at `tools:roc-<pin>/roc`. It
  moves with roc-apps' pin, in step, since the book is built by roc-apps'
  book builder, which holds its Roc to roc-apps' `roc-version`.
- **Some tools are copies of roc-apps', on purpose:** the prelude's
  `pinned_roc`, `built_roc` and `check_roc_version`, `tools/roc_build.shale`
  with `tools/roc_build_cache.shale` and its test,
  `tools/alloc_ladder.shale`, `tools/alloc_trace.shale` and
  `tools/chromium.mjs`. Each header names its twin; a fix to one is a fix to
  look at in the other.
- **The book is built by roc-apps' book builder,** from the roc-apps
  checkout beside this one (`repos:roc-apps` on the box), and so is the
  book's app header (`../../../roc-apps/book_builder/...`).
- **The playground and the book build into the box's dev channel,**
  `build:roc-apps/next/js` and `next/js-book`, and roc-apps publishes them.
- **Establish each fact once, in dependency order, cheapest first.** Once
  the tree exists, the compiler's work is establishing facts about its
  nodes. Keep each fact on the node it describes, and have every later fact
  read it rather than work it out again.
  - Facts computed from a node's children go bottom-up; facts that depend on
    context (a binding, an expected type, what is owned here) flow forward.
    Across functions, callees go first.
  - Cheap facts gate dear ones: a program the shape allow-list refuses never
    pays for a claim's analysis.
  - The smells: a fixed point over the whole program where the cycle is
    local; a pass that guesses what a later pass proves; a fact handed on as
    a `Str` or `Bool` and rebuilt; one fact computed in two homes, where
    the two drift apart.
  - The test for any fact: name the one place it is computed, and why
    nothing it needs is computed after it.
- The repository is public: no hosts, addresses or accounts in it.
