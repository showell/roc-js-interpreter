# quality_assurance/: every gate's entry point

Every gate of this repository starts here: one script per tier, each run
with no arguments from the repository's root, each printing a line a check,
PASS or FAIL with its numbers, and ending with `<script>: N of N passed`.
Which gates a change needs depends on what it can break (below); a batch of
merges is pushed once the default gates have passed on it.

## The gates

| script | when | about how long |
|---|---|---|
| `shale quality_assurance/run_default_gates.shale` | once for a batch of merges, before it is pushed; not for each change | 24 minutes on a quiet box, past 45 under load; it takes the heavy lock |
| `shale quality_assurance/run_canvas_demo_gates.shale` | before pushing a merge that touches kava/, wasm/ or js/ | two minutes of CPU, seven of wall on a busy box |
| `shale quality_assurance/run_js_vm_allocation_gates.shale` | a change to js-vm's allocations | two minutes; seconds when both builds are cached |
| `shale quality_assurance/run_compile_scaling_gates.shale` | before any merge that touches kava/ | past 11 minutes under load |
| `shale quality_assurance/run_playground_programs_on_x86_gates.shale` | a change to js-x86 or to the playground's programs | half a minute |

Each script's header lists what it runs. `gate_lines.shale` is their shared
library: a check's line, a script's run and the summary.

## Choosing the gates

Wall time is the scarce thing, so gates are chosen, not run by habit.

- **By risk.** Before gating a change, decide what it could break and run
  the checks that cover that. A rename or a move gets the build and the
  existing tests; a change of behavior gets targeted tests and the tier that
  owns it. Say which gates were skipped and why.
- **No redundant runs.** A lane runs the targeted checks that give it
  confidence and leaves the tiers to whoever merges; the two never run the
  same tier. A gate whose inputs haven't changed since it passed isn't run
  again. Long tiers run one at a time.
- **Localize a failure first.** Each static check and each suite runs alone
  (below); run the one a change most likely broke before rerunning a tier.
  Keep a tier's whole output, so a failure is named the first time.

## The static checks and the lints

The default gates run these, and each runs alone too, from the root. Each
holds a class at zero, its plants caught each run; its header says the
class.

- `check_roc_reads_no_record_after_a_call_took_it.shale`: no record read
  after a call that returns its update took it (QUADRATIC.md's class B).
- `check_kava_faults_have_places.shale`: no kava fault placed at line 0.
- `check_kava_reads_no_facts_from_messages.shale`: no kava fact read back
  out of a message's words.
- `check_kava_length_reads_go_through_kava_lengths.shale`: no kava
  `.length` trusted outside KavaLengths.roc.
- `check_x86_tag_tests_send_unnamed_tags_to_a_stop.shale`: every tag test
  x86/roc writes sends a tag it doesn't name to a stop or an allowed place.
- `check_shale_file_tables_call_named_files.shale`: every script's table
  that names files is checked at load.
- `check_kava_language_md_claims.shale`: kava/LANGUAGE.md's cited tests,
  status tags and section references.
- `check_native_host_matches_roc_glue.shale` and
  `check_native_platform_parity.shale`: native/'s seam held to `roc glue`,
  and its platform to Roc's default platform.
- `check_scaling_scripts_count_with_valgrind.shale`: the compile-scaling
  tier's scripts count instructions, never time CPU.
- `lint_roc_files.shale`: Shale's Roc recipes over every tracked .roc file,
  each count held exactly; its SETTINGS give js/, kava/, wasm/ and x86/
  their accepted terms.

Two static checks stay in tools/, beside the libraries they load:
`tools/check_every_expect_is_reached.shale` and
`tools/check_js_vm_machine_size.shale`.

## Beyond this folder

The playground's build (`js/build.shale`) and the book's
(`js-book/book.shale`) are gates of their own, outside this folder: each
writes into the box's dev channel.

## Where the rest lives

- **The program suites** stay beside the code and the libraries they use,
  and the entry points run them by path: js/ (`oracle`, `canvas`, `dump`,
  `controls`), wasm/ (`programs`, `counted`, `pages`), x86/ (`hello`, `fib`,
  `programs`, `kernels`, `kava`, `cost`), kava/ (`programs`) and each canvas
  demo's checks (canvas/*/, named in its README).
- **The test programs and goldens** stay beside the code they test:
  js/tests/, js/controls/, js/dump/, wasm/tests/, x86/tests/, x86/kernels/,
  kava/tests/, playground_canvas_goldens/ and the canvas demos' folders.
- **The Roc coding standard** is roc-apps': its `CLAUDE.md`,
  `docs/roc-style.md` and `docs/roc-notes.md`.
- **The benchmarks** are not gates. The races against Roc are in
  benchmark_races/ (its README), and RACES.md says where each race stands
  against Roc; the default gates run only its test_timing_rules.shale. QUADRATIC.md is the
  ledger of the compiler's own slowdowns that the static checks hold.
