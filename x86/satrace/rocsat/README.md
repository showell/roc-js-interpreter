# rocsat, vendored

rocsat is Copyright Matthieu Pizenberg and its contributors, licensed under the Apache License, Version 2.0.

This folder holds part of [rocsat](https://github.com/mpizenberg/rocsat), Matthieu Pizenberg's CDCL SAT solver in Roc. Its licence, the Apache License 2.0, is [LICENSE](LICENSE), as rocsat ships it. Nothing else here is ours but this README.

## What is here

The 13 modules of rocsat's `src/` that its public facade, `Rocsat`, reaches: Analyze, Branch, Brute, Core, Dimacs, Drat, Model, Propagate, Reduce, Rocsat, Scanner, Simplify and Solver. They are rocsat's commit `a3c23487fa82ea6220bd532100ba8d3791bc3913` (2026-08-24), byte for byte and unmodified. Each file's git blob hash is the one that commit holds. Left out are rocsat's `main.roc` (its command line), `Incremental.roc` (the `incremental` command's reader, which nothing here imports), and its tests, benchmarks, scripts and docs.

## Why it is vendored

It is the Roc contestant of the SAT race (x86/satrace/README.md). `../twin/SatTwin.roc` drives these modules over the race's instances. With the solver kept here, the contestant is fixed: an outside checkout's branch, edits or state can't move it, and the race's numbers can be read back to one commit.

## The Roc it builds with

rocsat's commit pins `nightly-2026-08-18-e9be50a` in its `roc-version`, and x86/satrace.shale builds with that pin: `build:roc-pin-dl/roc_nightly-linux_x86_64-2026-08-18-e9be50a/roc`, unpacked from `build:roc-pin-dl/roc.tar.gz` when the folder is missing. That Roc leaves inline `expect`s out of `--opt=speed` builds (rocsat's own `upstream/08-docs-expect-opt-speed`), so the solver's invariant checks cost the race nothing. This repository's own Roc pin, in `roc-version` at the root, is a different one and doesn't build these modules.

## Refreshing it

1. In a rocsat checkout at the commit wanted, copy each of the 13 modules from `src/` and `LICENSE` here, replacing these files and changing nothing.
2. Check each against the commit: `git hash-object <file>` here must equal `git rev-parse <commit>:src/<file>` there.
3. If a module now imports one that isn't here, add it, and say so in this README.
4. Set the commit, its date and its `roc-version` pin above, and the pin in x86/satrace.shale's ROC_PIN.
5. Run `shale x86/satrace.shale workload=small`. The twin's lines must still be node's. A change to rocsat's search changes its counts, and then sat.js must change with it.

tools/lints.shale counts no finding in this folder: it is rocsat's code, not ours to restyle.
