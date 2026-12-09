# The text race

The code here was written by AI coding agents (Claude), with human supervision.

A second race on code we didn't write: Rocco's text layout, three ways. Rocco is Braeden Foster's game engine, [rocco-engine](https://github.com/Pixelsprout/rocco-engine), written in Roc with an Odin host. `packages/ui/Ui.roc` measures a line of text with the host's baked font, cuts it to a width with `...`, and wraps it into lines by the rule of the Clay layout library, pinned by many expects; `packages/ui/TextCorpus.roc` is the engine's own test corpus, generated from the host. The race takes those routines as they are, in doubles, and runs them in JavaScript (compiled by js-x86, and under node) and in Roc. It is code Safari Walk may use too.

## Every asymmetry between the contestants

Named before any number is read:

- **Tag unions as objects.** A Roc tag union is a small value with no allocation (`LineStart`, `After(char)`, `Word({ ... })`, `Break({ start })`, `NoRoom`, `Prefix(len)`, `Space`, `Trimmed`). In textrace.js each tag is an object with a `kind` field, made where Roc makes the tag (`{ kind: "After", char }`, `{ kind: "LineStart" }`), and a `match` is a test of `kind` (`pen.prev.kind === "LineStart"`), a string compared by its bytes. Every `penByte` makes two objects in JS, the pen and its `prev`. That is the JS way to write Roc's code, and so part of the race.
- **Records.** A Roc record is unboxed; a JS `{ ... }` is a heap object, which js-x86 builds key by key (below) and V8 may take out by escape analysis.
- **String building (`line_text`, `fit`), where js-x86 is weakest.** Roc's text is a `List(U8)` of UTF-8 bytes; `bytes.sublist(...)` is a view of the same bytes with no copy, and `Str.from_utf8` of it checks the bytes and then shares them. In JS the text is a string read by `charCodeAt`, and `sublist` is `slice`, which in js-x86 copies the bytes into a new string (V8 may make a sliced string pointing into the old one). `pen_width(bytes.sublist(...))` in `split_pieces` is therefore a copy of each word in js-x86 and none in Roc. `fit`'s `"${prefix}..."` is a template in JS and an interpolation in Roc, a new string in all three.
- **Only ASCII.** js-x86 refuses a string that isn't ASCII (its lengths count bytes, JavaScript's count UTF-16 units). So the corpus's one text that isn't ASCII, `"naïve café über"`, is left out of all three contestants (textrace.roc keeps the corpus's other 18, in order). It is still in the Roc copy of TextCorpus.roc (TextraceCorpus.roc) and its expects, and in the F32 comparison below. The code for continuation bytes (`byte & 0xC0 === 0x80`) is kept, and never runs.
- **The font's tables** (`Font.advances`, 95 numbers, and `Font.kerns`, 95 rows of `{ second, advance }`) are module values in Roc. In JS they are made once in `main` (`fontTables()`) and passed to every routine as its first argument, `font`, since js-x86 keeps a top-level variable a function reads in a cell of unknown kind (the nibble and rocco races do the same). Font's four numbers (`first`, `last`, `bake_size`, `line_height`) stay top-level `const`s, which js-x86 knows.
- **Sizes as constants or arguments:** the compiled program sees ROUNDS and WIDTHS as `const`s in the source; Roc gets them as its arguments (`textrace-roc ROUNDS WIDTHS`), so Roc can't run the race at compile time. The corpus and the font are known to both when they compile.
- **Process start:** each contestant is one process, timed from outside, start to exit, niced, pinned to core 1, one at a time. Start-up is in every time, a few milliseconds each. Not measured on its own here.
- **node** is no contestant: it left the benchmarks on 2026-12-06 (RACES.md), and node rows and ratios below that date are history. It runs textrace.js once, untimed, as the oracle the outputs are held to.
- **Float type:** doubles in all three (JS numbers, Roc F64). Rocco is F32; see "F32 and F64" below.
- **The compilers and their flags:** js-x86's dev build, with its defaults (it has none); Roc RC1 (`roc-version`, the same release Rocco pins), `roc build --opt=speed` (LLVM) through the prelude's `built_roc`. A fused multiply-add would change a width; the checksums are held equal, so none happens.
- **Index checks:** JS array reads are checked by the language; Roc's `List.get` is checked, and a miss crashes (`advance`, `kerning`).

## The workload

A round wraps each of the corpus's 18 ASCII texts at WIDTHS widths (40), from 8 pixels to 944 in steps of 24, the round's number mod 4 added so that no round is another's. For each text and width it measures every line (`Ui.measure`), cuts every line to the width (`Ui.fit`) and cuts the whole text to the width too. Three checksums come out: the lines' count, the sum of every line's width times 1,000 truncated toward zero, and a hash of every cut text's bytes (`(h * 31 + byte) % 1,000,003`). Every operation on a width is `+ - * /`, `Math.max` or a comparison, in the same order in all three, so all three print the same four lines. At 20 rounds:

    20 rounds of 18 texts at 40 widths
    lines 21095
    widths 2096280035
    bytes 816448

| size | rounds | used by |
|---|---|---|
| full | 3,000 (`const ROUNDS` in textrace.js), about a minute compiled at 19 ms a round | rung 3, `shale benchmark_races/run_text_race.shale runs=3` |
| medium | 300 (`size=medium`, 10% of full size), from rung 2's calibration of 2026-11-29 (`benchmark_races/run_benchmark_ladder.shale race=textrace rung=2 calibrate=1`) | rung 2 (RUNG2 in benchmark_races/run_benchmark_ladder.shale) |
| small | 20 (`size=small`) | rung 1 (x86/cost.shale's `races` and benchmark_races/run_benchmark_ladder.shale's RACES) |

## Rocco's routines, and where each came from

All from rocco-engine at `b1194ae` (Steve's fork's checkout), `packages/ui/`:

| routine | Rocco's line | in textrace.js | in the Roc |
|---|---|---|---|
| `Ui.measure` | Ui.roc:119 | `measure` | TextraceLayout.roc, `measure` |
| `Ui.fit` | Ui.roc:133 | `fit` | `fit` |
| `Ui.wrap` | Ui.roc:174 | `wrap` | `wrapped_lines` |
| `Pen`, `pen_start` | Ui.roc:223, 225 | `penStart` | `Pen`, `pen_start` |
| `pen_byte` | Ui.roc:230 | `penByte` | `pen_byte` |
| `Piece` | Ui.roc:245 | objects of kind `Word` and `Break` | `TextPiece` |
| `split_pieces` | Ui.roc:249 | `splitPieces` | `split_pieces` |
| `line_text` | Ui.roc:291 | `lineText` | `line_text` |
| `pen_width` | Ui.roc:303 | `penWidth` | `pen_width` |
| `advance` | Ui.roc:306 | `advance` | `advance` |
| `kern` | Ui.roc:312 | `kern` | `kerning` |
| `Font` | Font.roc (generated from engine/font_baked.odin) | `FONT_*` and `fontTables` | TextraceFont.roc |
| `TextCorpus.cases` | TextCorpus.roc:9 | `corpus` (texts and sizes) | TextraceCorpus.roc |

The JS functions are Rocco's expressions in Rocco's order. A `for byte in bytes` is a loop over `charCodeAt`; `bytes.fold(pen_start, pen_byte)` is a loop; `F32.max` is `Math.max`; `row.find_first(...) ?? 0.0` is a loop that returns the first match, else 0.

**The Roc copies are restyled** (Steve's call for the rocco race, 2026-11-28, followed here), so that quality_assurance/lint_roc_files.shale passes over them at zero with no folder held apart. TextraceLayout.roc is Ui.roc's text part (its panels, colours and trees are left out) with all 19 of its text expects; TextraceFont.roc and TextraceCorpus.roc are Rocco's whole Font.roc and TextCorpus.roc. All three are in benchmark_roc_programs/ beside textrace.roc. The changes:

- every `F32` made `F64`, and the modules named for the race: `Ui` is `TextraceLayout`, `Font` is `TextraceFont` and `TextCorpus` is `TextraceCorpus` (every Roc race program shares benchmark_roc_programs/);
- names spelled out or made plain: `wrap` is `wrapped_lines` (a list), `kern` is `kerning` and `Font.kerns` is `TextraceFont.kerning_pairs`, `len` (Rocco's own fields and locals) is `length`, `prev` is `previous`, `Piece` is `TextPiece` (the x86 backend has a `Piece` of its own), the expect's `a` and `av_kern` are `a_advance` and `a_to_v_kerning`, and the corpus expects' `c` is `case`;
- `line_text`'s last two arguments a record (`{ start, length, trim }`), as the stacking rule wants for three bare arguments; `split_pieces`'s result type named (`TextPieces`);
- groups stacked, and parentheses taken off one-line `if`s, by the recipes' own `write=1`; the two long expects split into a named first half (`kerned`, `kept`), the feed line's text built from two halves (`feed_head`);
- `##` docs on `TextraceLayout`, `TextraceFont` and `TextraceCorpus`, and one expect that isn't Rocco's, on `advance` (the lint asks a function with one caller to have one);
- **TextraceCorpus.roc's measure expect holds widths to a thousandth of a pixel**, not to equality: its numbers are the host's F32, and ours are F64. Its heights are held exactly, in an expect of their own. Rocco's other two corpus expects, Clay's lines and `fit`'s widths, hold as they are, in F64.

`roc test` passes all 20 of TextraceLayout.roc's expects, and 24 from TextraceCorpus.roc (its own 4 and TextraceLayout.roc's 20). No expression of the race changed its operations or their order. **The checksums are the proof:** textrace.js is Rocco's text, and the restyled Roc prints the same four lines, before and after the restyle.

## F32 and F64

Rocco's widths are F32, ours F64, and a rounding can move a line break. Measured on 2026-11-29: Rocco's own Ui.roc, Font.roc and TextCorpus.roc in F32 (unchanged, built with RC1 `--opt=speed`) against our F64 copies, over all 19 corpus texts (the non-ASCII one too) at the race's 40 widths and its 4 offsets each, 3,040 cases: every line, every cut line and every cut text came out the same. **No break differs.** (The run was a scratch program under the build mount, not kept.)

## The three contestants

- **compiled:** textrace.js, compiled by js-x86 (this tree's, its dev build) into an x86-64 executable of 169,828 bytes.
- **roc:** benchmark_roc_programs/textrace.roc, which imports the restyled copies, built by Roc's release build. Its loops are `var` and `while`, as the JS's are.

## What the counts say (2026-11-29, not a verdict)

`x86/cost.shale counted=1` at 20, 40 and 80 rounds: 2,323.9 million, 4,647.9 million and 9,295.6 million instructions, so the compiled program is linear (2.000 and 4.000 times), about 116 million instructions a round, 57% of them in the runtime. The top functions at 80 rounds, the same shares at 20:

| function | share |
|---|---|
| code_2 (the program) | 14.8% |
| code_5 (the program) | 13.5% |
| runtime_set_property | 5.9% |
| code_4 (the program) | 4.4% |
| runtime_set_property_unshadowed | 4.3% |
| runtime_set_property_room | 4.0% |
| runtime_next_item | 3.9% |
| code_3 (the program) | 3.5% |
| runtime_new_object_alloc_header | 3.3% |
| runtime_object_entry_next | 2.7% |
| runtime_set_property_new | 2.6% |
| runtime_is_index_key, and its `_digit` | 2.1% each |
| runtime_text_equal | 1.9% |

**Building object literals key by key shows here too**: the four `set_property` routines, `object_entry_next`, `text_equal` and `is_index_key` are 27.7% of everything (41% in the rocco race), and allocating the objects' headers another 3.3%. Every pen, every tag and every piece is such a literal. `runtime_next_item` is the `for ... of` loops (over the pieces, the lines and the kerning rows). Which function each `code_N` is was not mapped.

**js-x86 takes 7 to 9 s of CPU to compile textrace.js** (three compiles: 8,555, 8,107 and 7,251 ms), against 0.4 s for nibble. **The font's kerning literal is about 3 s of it**: a scratch copy with `kerns` cut from 95 rows to 5 (2026-11-29, 00:22, one slot, load 1.5, two compiles each) compiled in 3.9 and 4.0 s against 7.0 and 7.2 s for the whole file, and its executable was 79,434 bytes against 169,828, about 950 bytes of code a row of `{ second, advance }` literals. Cutting the 95 advances as well saved nothing more (3.9 and 4.2 s). The other 4 s is the program's own, not yet split. The budget is 12,000 ms (benchmark_races/LADDER.md).

The first timed run (`size=small`, one run each, load 1.27): compiled 0.67 s, node 0.42 s, Roc 0.03 s, all three matched. Not a verdict.

## Running it

From the repository's root:

    shale benchmark_races/run_text_race.shale size=small          # 20 rounds, the checksums checked
    shale benchmark_races/run_text_race.shale runs=3              # full size, rung 3's run, the medians
    shale benchmark_races/run_benchmark_ladder.shale race=textrace rung=1  # counted against master's js-x86

benchmark_races/run_text_race.shale builds js-x86 and textrace.roc, writes the executable, runs node once, untimed, as the oracle, then the compiled executable and Roc in turn through `pinned_run`, and holds both outputs to node's: the sizes' line and the three checksums. It takes the box's heavy lock, one slot for a single run and the whole box for `runs=` above 1.

## The KavaScript port (2026-12-06): waiting on kava

The races' compiled contestants are moving to typed KavaScript (benchmark_races/LADDER.md, "Each race's rungs"). textrace.js stays the contestant for now, because a faithful typed port needs three things kava doesn't have yet:

- **Tag unions.** A pen's `prev` (`{ kind: "LineStart" }` or `{ kind: "After", char }`), a piece (`Word` or `Break`) and `fit`'s `kept` are Roc tag unions written as objects of different shapes. A kava record has exactly its fields, and tagged unions are decided but not built (kava/LANGUAGE.md, section 3). Typing them today would give every variant every field, a layout change.
- **An index read of an array of arrays.** `font.kerns[first - FONT_FIRST]` reads a row of kern pairs, and kava refuses it as it refuses rocco's `Pose[]` read (section 2.6), waiting on the same decided rule.
- **Typed patterns.** `fit` and `wrap` take `{ size, width }` and `lineText` takes `{ start, len }` as patterns, and kava refuses a type on a pattern until it is enforced (section 2.16). Taking each record by name and reading its fields would be a code change, not a layout one.
