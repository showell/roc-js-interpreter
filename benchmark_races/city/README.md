# The city race

The race was named big daddy until 2026-12-07; RACES.md's past sections keep that name. The playground program it was forked from, `js/tests/54-big-daddy.js`, keeps its name and its JavaScript.

The code here was written by AI coding agents (Claude), with human supervision.

`city.js` is a breadth race. The fib and Nibble machine races are narrowly arithmetic, and the bank race is one loop of method calls; this one asks for everything at once: strings built and taken apart, objects and destructuring, closures, Map and Set, merge sort and `sort`, a Dijkstra walk over a street map, a sieve, word counts and the timers. The point is to find where the compiled program is weak, not to flatter it.

**It is a fork of `js/tests/54-big-daddy.js`**, "a day in a little simulated city". It started as 54 in a loop, and it is its own program from here on: it may drift from 54 where the comparison with node suggests, and it never feeds back into `js/tests/`. The rule of the races still holds: ordinary JavaScript, changed to probe where we are weak, never shaped toward our compiler.

- **The day** is 54's six stages in one function, `day(seed, talk)`, run `ROUNDS` times with the seed `2026 + round`, so no two days build the same city. The stages are 54's: the census (written as text and parsed back), the clerk's lookups (each id asked of the registry before it is read, and an age refused by a message; 54's TypeError and RangeError, caught, were dropped on 2026-12-07, below), the sort, the streets, the sieve and the newsletter's words, and the evening's light count, a plain loop in each day.
- **Printing stays out of the timed work.** The first day talks: it prints 54's transcript, `console.log` of nested objects and a Map included. The other days print nothing.
- **The checksums.** Each stage's checksum goes into a ledger of its own across the days. At the end the program prints the seven ledgers and the ledgers combined.
- **The timers run once**, after the last day, over the last city: a timeout cleared, an interval ticking 19:00 to 22:00, and the midnight report. Their delays are 0, since 54's 250 ms and 1.5 s would be sleep, not work, and the report is scheduled from the last tick, so its order never depends on the clock.
- **The crow's distance is printed in whole hundredths** (`Math.round(straight * 100)`, 1131), where 54 prints `/ 100` (11.31). js-x86's executables can't print a fraction yet (milestone 4, number printing), and Steve chose this way around it over dropping the clause. No checksum ever saw the number.

From the repository's root:

    shale benchmark_races/run_city_race.shale                  # 15,000 rounds, the full size
    shale benchmark_races/run_city_race.shale size=small       # 30 rounds, for tuning
    shale benchmark_races/run_city_race.shale rounds=300       # any count of at least 1
    shale benchmark_races/run_city_race.shale size=small runs=5   # five runs of each in turn, and the medians

`benchmark_kava_programs/city.kava`, compiled by js-x86's kava mode (below, "The contestants"), races `city.roc`, its Roc port (below, "The Roc contestant"); node is no contestant (it left the benchmarks on 2026-12-06, RACES.md; node rows and ratios below that date are history). node runs the program once, untimed, as the oracle: its last two lines are held to the ledgers stored in the script for 15,000, 10,000, 300 and 30 rounds, and the compiled program's and Roc's whole outputs are held to node's; a mismatch stops the script. Should js-x86 refuse it, the script prints `compiled: not compiled yet:` and the refusal, and times nothing.

**The sizes arrive as arguments (2026-12-06).** Every program is given `ROUNDS SIZE` on its command line: the JS reads them from `process.argv` (`Number(process.argv[2]) | 0`, as the squares race does), and the Roc port from its arguments. Before this date the race script wrote a copy of the JS with its `const ROUNDS` line changed, so js-x86 compiled a program with both sizes written in, which it could fold; every row above and in RACES.md before this date was timed that way. benchmark_races/run_benchmark_ladder.shale's rungs 2 and 3, its calibration and its counts give the compiled executables, node and Roc the same arguments, in the order its RACES entry's `args` lists (`ROUNDS`, `SIZE`), and rung 1's timed compile compiles the program as written. The file keeps `const SIZE` and `const ROUNDS` as the full size, which a run with no arguments takes, so the tools that set `const ROUNDS` in a copy still work and bake the size in: x86/cost.shale (rung 1, master's executable against this tree's, both baked alike, no Roc), x86/profile.shale, x86/collector.shale and x86/programs.shale. They measure our compiler against itself; they don't race Roc.

**The full size is 15,000 rounds** (2026-11-27), the file's own `ROUNDS`. It was 300 until the collector landed (Steve, 2026-11-26: race at 300 now, design the collector next), with 10,000 the goal. Every race should run at least 20 s (Steve), and 10,000 doesn't reach it on this box: node ran it in 17.7 s of wall time and 16.6 s of CPU at a load of 3 to 8 (one run, niced), and earlier in 19.95 s wall at a load of 2.0 and 21.6 s of CPU at 1.9 to 3.0. node's CPU at 15,000 rounds was 28.3 s at a load of 3 to 4, so about 25 s on a quiet box, with room under it. The work a round does is the same at every count (each day is its own city), so the size only lengthens the race.

## Sizes (2026-11-26)

`SIZE` is 10 (200 residents, a 9x9 street map, a sieve to 3,000, a 40-issue newsletter), and `ROUNDS` scales the work. At SIZE 10 node runs a day in about 1.8 ms once warm.

| rounds | node | js-vm (release, context) |
|---|---|---|
| 30 (`size=small`) | 0.34 to 0.38 s (load 1.5); 0.53 s once at load 2 | 3.54 s |
| 60 | 0.42 s | 6.24 s |
| 4,000 | 7.27 s (load 2.1) | |
| 10,000 (as written) | 19.95 s (load 2.0) | |

The box was shared all along (another lane compiling, load 1.5 to 2.1), so these are single runs, not medians. js-vm is the bytecode VM's release build, 9040235960356694, after 34af33f; node and js-vm print the same output at 3, 30 and 60 rounds. js-vm is not a contestant: its number is here for context, about 10 to 15 times node at the small size.

**Found on the way:** js-vm's `lastIndexOf` gave a fraction far into an array (2999.0000000000005 at the sieve's 3,000), which held this race up until master's 34af33f fixed it.

## What stops the compiled program (2026-11-26, master 9287a30)

Found by compiling a copy of the race with js-x86 and, at each refusal or stop, changing the copy by hand to reach the next. The copies were scratch and are not committed. In the order met, which is also the order I'd fix them:

1. **`UpdateProperty`, `o.k++`.** *Done 2026-11-26*: `runtime_update_property_hashed` reads the property, holds it to a number, steps it and writes it back, by the runtime's hashed read and write (the in-line field places of FieldSlots are not used for it yet). The race and 54 then meet blocker 2. One site: line 151, `entry.people++`. The first refusal, as it is 54's. **Small:** the compiler's `GetProperty`/`SetField` pair with the `++` between, as compound assignment to a property (`stats.perks += ...`, `entry.totalAge += age`) is already compiled; it touches Lowering's property instructions and FieldSlots.
2. **A function with more loops than the widenings allow.** *Done 2026-11-26*: each loop's head has its own `most_widenings` (16), counted by its instruction, so the cap of a function grows with its count of loop heads (x86/README.md, where a loop's head widens; x86/tests/loops-many-heads.kava and refused/loop-widenings.kava hold it). Before that, `the function \`day\`: a loop's kinds never settle, at instruction N`: Lowering's `code_items` widened one loop's head a walk and gave up after 16 walks for the whole function, and `day` has about 20 loops (54's top level the same). The instruction it named was only the last head widened, and none of the loops was at fault. To reach past it a scratch copy split `day` into a function a stage.
3. **A string's `padEnd`.** *Done 2026-11-26*, with 4: `padEnd` is one of the methods StringMethods' table holds. One site: line 349, `"headline:".padEnd(12)`. A refusal: `the method \`padEnd\` of a string is not compiled yet`. **Small:** a runtime routine beside the string methods already written; it touches MethodTables and the string runtime. (The copy used the literal `"headline:   "`.)
4. **A string's methods on a value whose kind isn't known.** *Done 2026-11-26*: `runtime_string_method` (x86/README.md, "A string's methods") calls a string method's routine when the value is a string, and the value's own property otherwise; `trim`, `trimStart`, `trimEnd`, `toUpperCase`, `toLowerCase`, `substring`, `repeat`, `padStart`, `padEnd`, `startsWith`, `endsWith`, `replace`, `replaceAll` and a known string's `concat` are written, and 18 and 59 of the corpus match node with them. Before that, the program compiled, and its executable stops at once with `x86: this property read is not compiled yet`, at `line.trim()` (line 104), whose `line` is an item of `split`'s array, so a `Value`. `runtime_get_property` (Runtime.roc's `property_items`) reads only a string's or an array's `length`, an object's property and a Map's or Set's `size`; it has no way to a string method when the receiver's kind is found as the program runs. **Medium:** a dynamic dispatch of the string methods, which also needs each method itself: x86/README.md's corpus list names `trim` and `toUpperCase` as not written. The sites that will meet it: `trim` (104, 105), `split` (103, 105, 335), `charCodeAt` (31, 52), `toUpperCase` (331), `toLowerCase` (336), `replaceAll` (337), `slice` and `indexOf` of a string (349). It touches MethodTables and Runtime's property and method routines.

I stopped there, so whatever lay past 4 was not known then. The guesses made then (array destructuring with a default, the object rest pattern, the catch pattern, labelled `break`, `do ... while`, `**`) all compile, as the next section found.

## What it meets now (2026-11-26, after blockers 1 to 4)

**The race compiles as written**, `day` one function, and its executable prints what node prints, byte for byte. `shale benchmark_races/run_city_race.shale size=small runs=5` on the box at a load of 0.5 to 0.7, the medians of five: compiled 0.19 s, node 0.35 s, compiled/node 0.55 (the executable 80,396 bytes). Earlier, with `day` split into a function a stage (a scratch copy, not committed), at a load of 2.2 to 2.7, five runs at 30 rounds and three at 300, the compiled program then node:

| rounds | compiled | node |
|---|---|---|
| 30 (`size=small`) | 150 to 164 ms (148 to 160 ms CPU) | 183 to 196 ms |
| 300 | 1,543 to 1,872 ms (1,482 to 1,644 ms CPU) | 697 to 833 ms |

So the compiled day costs about 5 ms to node's warm 2.4 ms: about twice node, once node's start (about 0.13 s) is paid. At 30 rounds the start hides it. Which stage dominates is not measured yet.

**Memory was the race's wall until the collector** (x86/COLLECTOR.md, lane 2). A day allocates about 2 to 3.5 MB, and with no collector 300 rounds filled most of the heap and past about 600 the executable stopped, out of memory. With it, the race runs at its full size (below, "At full size").

**54 compiles too** and stops where node prints its first fraction, the crow's 7.07 (milestone 4, number printing), so it stays out of the corpus (x86/README.md's table).

**Milestone 4 (fractions):** the crow's distance was the race's one fraction printed, and it prints whole hundredths (above). Nothing else in the race prints or checksums a fraction: every ledger is an integer below 1,000,003.

## At full size (2026-11-27, master f724c41)

The compiled program's whole output is node's, byte for byte, at 15,000 rounds (`shale benchmark_races/run_city_race.shale`) and at 10,000 (`shale x86/collector.shale races=city rounds=10000 runs=1 node=1`); nothing stopped it, so this lane fixed nothing and added no program to x86/tests. The collector's counts, from the executable's `heapstat` (counts, not timings):

| rounds | allocations | collections | pages at most | peak RSS | live at the exit |
|---|---|---|---|---|---|
| 10,000 | 490,201,329 | 4,999 | 135 (8.8 MB) | 8.8 MB (node: 105.9 MB) | 1,031 blocks, 103,232 bytes in blocks |
| 15,000 | 735,302,387 | 7,499 | 135 (8.8 MB) | | 1,033 blocks, 103,296 bytes in blocks |

About 49,000 allocations a day and one collection every two days, at every size: the heap's peak doesn't grow with the run, and it is about a twelfth of node's. The time spent collecting isn't a timing here; its share of the work is in the ranking below (the sweep about 11% of the instructions run and 16% of the samples, the mark under 1%).

## Where we're weak against node: the next work (2026-11-27)

Two readings, at master f724c41. **The counts** are exact: `shale x86/cost.shale counted=1 races=city`, at 300 rounds, 6,917,983,458 instructions run, 90% of them in the runtime and 10% in the program's own code (x86/COST.md, "The counter"). **The samples** are a guide: `shale x86/profile.shale race=city size=1000`, one run, 4,143 samples. The program's own code is not where we're weak: its hottest function, `code_24`, is 3.9% of the instructions, and the kinds (tags, untags, converts, the runtime's kind routines) are 4.5% of the samples. Three costs dominate, in order:

1. **A Map's or a Set's key is found by a linear search, its strings compared a byte at a time.** `runtime_collection_find_*` is 31.5% of the instructions run (`_next` alone 26.3%) and 17% of the samples; `runtime_text_equal*` another 15.3% and 14%, most of it called from that search. The streets' Dijkstra keeps about 80 corners in Maps and Sets keyed by strings (`${x},${y}`, made fresh each time, so no two keys share an address) and asks `distance.get` and `done.has` inside its scan of `distance`: each lookup walks the entries in order, and each entry of the same length is compared byte by byte. node hashes. **The change:** a hashed index beside a Map's or a Set's entries, as an object has past 8 keys (`ObjectTable.roc`, FNV-1a by `runtime_text_hash`), the entries kept in their order for the walks; a number key hashed by its bits (with -0 made 0, as now). And `runtime_text_equal` comparing 8 bytes a step once the lengths match. Every program with a Map past a few entries gains, the SAT race's gate Map among them (x86/satrace/TRIAGE.md at tag parked/sat-race).
2. **The collector's sweep.** *Done 2026-11-28* (x86/COLLECTOR.md, "Lazy sweep, as built": city at 300 rounds runs 9.4% fewer instructions, with 5.8% fewer cycles predicted; the sweep falls from 721 million instructions to 62 million). `runtime_gc_*` is 11.3% of the instructions (`runtime_gc_sweep_zero` 6.6%, the per-block walk 1.6%, the links 2.5%) and about 16% of the samples; the mark (the stack's scan and the trace) is under 1%, since the live heap is small. Each collection visits every block of every page, and zeroes every dead block word by word, since the allocator's answer must be 0: at one collection every two days, it writes the whole dead heap, about 8 MB, once per collection. **The change:** a lazy sweep, a page swept when its class next needs a block, and a block zeroed when it is allocated (its cache lines are about to be written anyway), not when it dies; a wholly free page zeroed in one `rep stosq`, or given back to the kernel. x86/COLLECTOR.md's lane 3 named the lazy sweep as later work; this is the measurement that makes it next.
3. **Allocation: its fast path and its count.** *Done 2026-11-28* (x86/COLLECTOR.md, "Cheaper allocation": city at 300 rounds runs 5.2% fewer instructions, 26% fewer in the allocator). 49,000 allocations a day. The allocator (`runtime_allocate_*`, `runtime_block_start`) is 7.9% of the instructions and about 9.5% of the samples, about 37 instructions an allocation, where a bump is a handful: the kind's entry, the class taken by `bsr`, the bytes counted against the threshold, the free list tried, then the bump, the header written. Around it, the strings made a character or a digit at a time (`runtime_concat` 4.5% of the samples, `runtime_number_digit` 3.4%, the splits 4%) are allocations too: every character of `for (const ch of String(value))` is a new string block. **The change:** for a site whose size is known when it compiles (a character, a record, an array's first room), the class and the header chosen then, and the bump done in line, the shared path only on a page's end; and the one-byte strings made once, in the read-only segment, so a string's walk, `charAt`, an index into a string and a one-byte split piece allocate nothing.

None of the three is built in this lane. Each is a runtime change, general to every program; the race isn't changed toward any of them.

**Item 1 is built** (branch x86-hashmap, on master fb5a2d0; x86/roc/Collections.roc's header has the design). The counter at 300 rounds (`shale x86/cost.shale counted=1 races=city,sat`), before and after:

| race | instructions run | in `runtime_collection_find*` | in `runtime_text_equal*` | predicted cycles |
|---|---|---|---|---|
| city 300, before | 6,917,983,458 | 2,183,454,265 (31.6%) | 1,061,646,250 (15.3%) | 2,008,241,218 |
| city 300, after | 4,085,933,251 (-40.9%) | 158,120,639 (3.9%) | 79,750,094 (2.0%) | 1,186,109,055 (-40.9%) |
| SAT small, before | 4,071,184,918 | 1,348,498,506 (33.1%) | 525,207 | 1,172,325,468 |
| SAT small, after | 2,723,707,216 (-33.1%) | 1,394,953 (0.05%) | 525,087 | 823,841,432 (-29.7%) |

The hashing itself costs city 123 million instructions (3.0%: `runtime_text_hash`'s byte loop, mostly) and keeping the indexes up to date 47 million (1.2%). **The threshold** below which a Map or Set is still searched in order was measured, not guessed: at 4 entries used city runs 4,083,338,752 instructions, at 8 4,085,933,251 and at 16 4,112,743,836 (SAT small 2,723,705,551, 2,723,707,216 and 2,723,713,264). 4 and 8 are within 0.07%, so it is 8, the objects' threshold, which makes no index for the smaller Maps. The sweep (item 2) is now the largest cost: `runtime_gc_sweep_zero` is 11.3% of what is left.

## Candidates for Steve (not made)

- **A per-stage timing under node** wasn't done, for want of time on a busy box; it would show which stage dominates. A guess from reading the code: the census (200 lines of text built, split and parsed, every checksum's `String(value)` walked a character at a time) and the two sorts dominate, and the sieve (3,000 booleans) and the clerk (four lookups) are too small to measure. If so, the clerk could do its lookups over every resident, and the sieve could grow on its own.
- **`day` stays one function of about 20 loops.** That is ordinary code, and it compiles now as written; splitting it would shape the program toward the compiler.

## The Roc contestant (2026-12-06)

`city.roc` is a port of `city.js` to Roc, built by the pinned Roc's release build (`--opt=speed`) and raced by benchmark_races/run_city_race.shale, with `ROUNDS SIZE` as its arguments. Each stage is the JS's own: the same seeded source and checksums, the same Maps and Sets as Roc's `Dict` and `Set` (both keep the order of insertion, and the race never removes an entry, so every walk over one, the Dijkstra scan among them, visits in the JS's order), the same merge sort and sieve, the same loops in the same order, and the same output byte for byte, the first day's `console.log` of nested values laid out by node's own rule (one line when the parts fit 80 columns, else a part a line). Its whole output is held to node's at 1, 2, 30 and 300 rounds.

The differences the languages force:

1. **Changes in place.** A district's `{people, totalAge}` is a `has`, a `get` and a `set` on both sides (the JS sets the entry back after changing it; the port asks `contains`, `get` and `insert`), so the count is the same. A corner's streets differ: the JS pushes onto the array its Map holds, where the port `insert`s the appended list back, one more hash insert a street, and the append copies the list, since the Dict still shares it (at most four streets a corner). Roc's `Dict.update` could change the entry in one call, but the port keeps `contains`, `get` and `insert` so its lookups match Kava's `has`, `get` and `push`; the extra insert is that choice, not forced. The same asymptotic work.
2. **The clerk's registry.** Each lookup asks `has` before `get` in JS and `contains` before `get` in Roc, so both hash an id twice; Roc's `get` gives a `Try`, which the port reads with a crash on the branch `contains` rules out.
3. **Identity.** `ordered.every((r, k) => r === expected[k])` compares objects by identity; the port compares the residents' ids, which are unique.
4. **The object rest.** `const { district, age, ...rest } = person` builds an object in JS; Roc has no record rest, and the port reads `person.job`.
5. **The library sort.** `[...residents].sort` and the words' `sort` are each language's own: js-x86's runtime sort for our contestant, Roc's `sort_with` for Roc's. Every comparison is total, so the orders are the same.
6. **The timers.** Roc has no event loop: the finale's callbacks are straight code, in the order node runs them, and the report's `done`, `typeof combined.value === "function"`, is `true` written out.
7. **Characters and bytes.** The checksum and `parseNumber` walk a string's characters in JS and its UTF-8 bytes in Roc. Every string the race builds or checksums is ASCII (its names, districts, jobs, sentences and numbers), so a byte is a character and the sums agree; a non-ASCII string would differ, as UTF-16 units and UTF-8 bytes do. The string compare (`a < b` on districts and words) walks both strings' bytes without allocating, as the JS's does.
8. **The merge sort's halves.** The JS's `items.slice(0, middle)` and `items.slice(middle)` copy each half at every level of the recursion, as `left.slice(i)` and `right.slice(j)` in the spread do. The port's `take_first` and `drop_first` are `List.sublist`, which in the pinned Roc (0.1.0_RC1, source 15177e9, `listSublist` in src/builtins/list.zig) returns a seamless slice into the same allocation, O(1), with no copy; the merge's `append`s and the `List.join` of the merged list and the tails copy as the JS's pushes and spread do. So of the three passes over the items a level makes in the JS (the halves' slices, the pushes, the spread), Roc makes two. That is the language's runtime representation of a list, not the algorithm, so the port keeps the JS's algorithm and this is disclosed; it favors Roc.
9. **Every lookup that can miss (2026-12-08).** Kava's `get` of a missing key traps and it has no get-or-default, so `city.kava` asks `has` before each `get` that can miss: the census's `sectors` and `byDistrict`, the words' `counts` (each a `has`, a `get` when it holds the key, and a `set`), Dijkstra's `streets.has(nearest)` before its `get`, the walk back's `previous`, and the far corner's distance in the first day's report. The port read each with one `get` and its `Try`; it now asks `contains` before `get` (read through `value_at`) at every one of them, as it does in the clerk's, so both sides hash the key the same number of times.
10. **The fair-fight audit (2026-12-08).** A cold audit found differences no language forced, and each was mirrored:
    - `city.kava`'s `connect` and `shortestWalks` were closures inside `day` reading `streets` and `closed`; they are top-level functions taking them as arguments, as the port's `linked_streets` and `shortest_walks` are, with `corner`, `sectorOf`, `perksOf` and `ageRefusal` beside them.
    - The newsletter's marks are a top-level constant in both; Kava built the array for every word.
    - Kava builds each cell's corner name once, as Roc does.
    - The census's running facts are locals in both, and the oldest starts from the first resident in both (Kava kept a record, Roc a `Try`).
    - Roc walks its Dicts with `for` loops, as Kava's `for ... of` walk its Maps: Dijkstra's scan, the census checksums and the words (it used `to_list()` and `keys()`; `keys()` built a list, and `to_list()` hands back the Dict's own entries, so it built none). Its registry is filled by inserting in a loop, not by `Dict.from_list` of a mapped list.
    - Roc's sieve starts from `[]`, not `List.with_capacity`; its sort's checksum steps by 25 rather than testing `% 25` at every resident; and its sort check compares every resident, not stopping at a mismatch.

    Still different, forced: `ageRefusal`'s `age < 0` test is Kava's alone, since Roc's age is a `U64`. `city.js`, the oracle, keeps its own form (closures in `day`); its output is the same.
11. **Split and trim.** Roc's `split_on` makes one list whose pieces are seamless slices of the string (a piece short enough to be a small string is copied into the list, with no block), and `trim` gives a slice (src/builtins/str.zig, `strSplitOnHelp` and `strTrim`, read in the local Roc checkout d6312ed, not the pin's source). js-x86's `split` allocates a block for each piece of more than one byte and copies its bytes (x86/roc/LanguageRoutines.roc, `runtime_split_piece`). The census splits 200 lines and 1,000 fields a day, and the newsletter about 700 words, so this favors Roc. It is each runtime's representation of a string, not the algorithm, so it is disclosed.

## The clerk without exceptions (2026-12-07)

The clerk's stage (Stage 2) used to look a resident up as `(registry.get(id) ?? null).name`, catch the TypeError a missing id threw, count the lookups in a `finally`, and catch a RangeError from the age check. Kava keeps no exceptions in typed code (kava/LANGUAGE.md, section 2.4), and they are rare in real programs, so the stage now does the same job with none (the maintainer, 2026-12-07): it asks `registry.has(id)` before `get` and counts the misses, the age check gives its refusal as a string ("" when the age is fine), and the lookups are counted in the loop. The printed line lost node's TypeError text (`clerk: 4 lookups, 2 missing, no one is 187, checksum 180403` on the first day), so every ledger from the clerk's on changed, and benchmark_races/run_city_race.shale's LEDGERS were frozen again with node. `city.roc` changed with it, line for line.

## The contestants (2026-12-07)

The compiled contestant is `city.kava` (in `benchmark_kava_programs/` since 2026-12-07, beside `city.js` before), `city.js` typed by refusal (below), the first race whose whole program is typed Kava. benchmark_races/run_city_race.shale, benchmark_races/run_benchmark_ladder.shale and x86/cost.shale compile it by js-x86's kava mode; node runs `city.js`, its plain JavaScript twin, as the oracle (the `.kava`'s strip mode is the same program with its types taken out, and prints the same bytes). x86/collector.shale and x86/programs.shale still compile `city.js`, as they do every race's JavaScript.

| | program | machine code from |
|---|---|---|
| ours | `city.kava` (typed Kava) | js-x86's kava mode (x86/roc/JsToX86.roc, its dev build) |
| Roc | `city.roc` | the pinned Roc's release build, LLVM `--opt=speed` |
| the oracle, no contestant | `city.js` | node |

The three are one algorithm, data layout and order of work. On the way to the typed port, `city.js` and `city.roc` changed with `city.kava` wherever its code did, so the forced differences above shrank: the clerk asks `has` before `get` everywhere (no exceptions), the sort check compares ids in all three (3), every program reads `person.job` (4), and the evening is a loop over the hours after the last day in all three, timers running only in the playground (6). What still differs is listed there (1, 2, 5, 7, 8, 10, 11), and the numbers: `city.kava`'s integers are `i32` and `i64` (a double's bits to js-x86), `city.roc`'s `U64` and `I64`. The first day's nested `console.log` is formatted by hand in all three (`laidOut`, `laid_out`) until typed Kava writes with `print_line`.

## The wasm contestants (2026-12-07)

As benchmark_races/run_squares_race.shale races them, `contestants=` names those that race, a comma list of `compiled`, `roc`, `roc-wasm` and `kava-wasm` (`compiled` and `roc` unless given, the pair benchmark_races/run_benchmark_ladder.shale reads). `roc-wasm` is `city_wasm.roc`, built by Roc's release build for wasm32 (`--opt=speed --target=wasm32`) on the Roc wasm races' platform, `benchmark_roc_programs/wasm_platform/`; `kava-wasm` is `city.kava` compiled by js-to-wasm. Both are WASI commands run by `node --no-liftoff wasm/host.mjs <module> ROUNDS SIZE` (benchmark_races/wasm_contestants.shale builds both, its `wasm_argv` giving the flag), and each one's output is held to node's as the others' are. The flag makes V8 optimize every function before it runs, as in the other wasm races: there LLVM inlined Roc's hot loop into a function called once, and V8 tiers a wasm function up only at its next call, so under default tiering Roc's hot loop stayed in V8's baseline compiler while Kava's was optimized. js-to-wasm still refuses city.kava, so `kava-wasm` prints `kava-wasm: not compiled yet: <the refusal>` and is timed in no run; the others race. `CityRace.roc` holds the day, everything but `main!` and its argument reading, for both Roc apps: `city.roc`'s `main!` echoes each line, `city_wasm.roc` runs the same loop and answers the lines as bytes.

    shale benchmark_races/run_city_race.shale size=small contestants=compiled,roc,roc-wasm,kava-wasm runs=3

## Porting by refusal (2026-12-07)

**The summary.** `city.kava` was made by compiling `city.js` with kava and applying, one at a time, what each refusal asked: 79 refusals in all, from typing the sizes to the finale's timers. 14 of them named the wrong cause or a fix that couldn't be applied; each was fixed in kava, with a refused test and its near miss, and logged below as "unclear, fixed": the closure behind an unknown value (8), an `inout` item (8b), a string method on an unknown value and `split`'s answer (20), a pattern's names (23), a Map entry taken apart (25), a `switch` that returns (29), an untyped object behind a property (30), an untyped local's method (40), an integer comparator (45), rows in a loop's head (52, 60), an untyped array's field (65), a comparison's unproved side (74), `replaceAll`'s arguments (77) and a builtin's answer on an untyped local (78). Four needed the maintainer: the closures became records and named functions, the census's printed object is formatted by hand (34), a comparator written at the call sorts typed records (46), and the timers became a loop, timers running only in the playground (79). The kava commits: e7588513, 58a412a9, 77e0dfc6, 525aa8ae, b3fc126a, 587bcf05, 03fd8a8f and 7f548713. The rest asked for a type, a conversion or a loop, and each was one line.

The log, as it was kept, stops and all:


The litmus test for the compiler: copy `city.js` to `city.kava`, compile it with kava's checked mode, and add one annotation at a time as each refusal asks, keeping the algorithm, the loop order and the data layout. The copy compiles untyped, as plain JavaScript is Kava. The first annotation is the porter's (the sizes typed); each after it was asked for:

| # | the refusal, shortened | what it led to |
|---|---|---|
| 1 | (none: the seed) | `const SIZE: i32`, `ROUNDS: i32`, `rounds: i32`, `size: i32` |
| 2 | `Number(process.argv[2]) \| 0` has no known type (JavaScript's own bitwise arithmetic), and `rounds` is i32 | `toI32(Number(process.argv[2]))`, both sizes |
| 3 | `corner(x, y)` has no known type (`corner` has no result type), and `firstClosed` is string | the arrow became `function corner(x, y): string` |
| 4 | `x` is a template's slot, which converts it to text, but it has no proved type | `corner(x: i32, y: i32)` |
| 5 | `x` starts as an integer literal, which gives it no type, and `corner`'s parameter `x` is i32 | the street map's three loop nests count `let x: i32`, `let y: i32` |
| 6 | `WIDTH - 1` is number, and `corner`'s parameter is i32: name the rounding, `toI32(Math.floor(WIDTH - 1))` | named once, at the source: `const WIDTH: i32 = 4 + toI32(Math.floor(size / 2))` |
| 7 | `round` and `rounds` are compared, but a comparison takes two numbers or two strings | `let round: i32 = 0` |
| 8 | `k` is a computed key, which converts it to a string, but it has no proved type (`ledgers[k].add(sum)` over `sums.entries()`) | **stopped**: typing `sums` as `i32[]` meets `checksum.value()` has no known type, whose source is `makeChecksum`'s closure |

Every refusal named its fix, and each fix was one line. The port stops at the closures over state: `makeChecksum` and `makeRandom` return function values, and kava has no function type (kava/LANGUAGE.md, section 3, "Functions"); a typed `makeRandom(seed: i32)` is refused, "`makeRandom` has typed parameters and no result type". A class `Checksum` with a declared `sum: i32 = 7` passes kava, but js-x86 refuses it ("a class's declared field isn't compiled yet"). A record and a function taking it `inout` (`type Checksum = { sum: i32 }`, `add(inout checksum, ...values: string[])`) passes both. Past the closures the same walls wait, unprobed: `mergeSort`'s `compare` is a function value, `stats.oldest` and Dijkstra's `nearest` start `null`, the walk's `at` is `undefined`, and a resident is held by both the array and the registry Map. The maintainer decides the rewrites; `city.kava` is kept as it stands, refused at 8, and is no contestant.

**Refusal 8 was unclear, and is fixed (2026-12-07).** Neither "`k` has no proved type" nor "`checksum.value()` has no known type" named the closure behind them. kava now carries the fact forward and says it: "`checksum.value()` has no known type (it comes from `checksum`, a function value: `makeChecksum` returns a closure, and Kava has no function type yet), ...: keep the closure's state in a record and pass it to named functions" (kava/tests/refused/closure-*.kava). The maintainer chose that rewrite, so `city.js` now keeps its seeded source and checksum as records, `{ state }` and `{ sum }`, with `draw(random, n)` and `add(checksum, ...texts)`, as `city.roc`'s `RandomSource` and `Checksum` always were, and `mergeSort` calls `byDistrictThenAge` by name in both. node prints the same, byte for byte, so the ledgers stand. `city.kava` still holds the closures; its port starts again from this JS.

**The port, restarted from the record-and-function JS (2026-12-07).** Annotations 1 to 7 were applied again, with `type Random`, `type Checksum`, `inout` parameters, and the ledgers copied, added to and stored back. Each refusal since, one line, and what it led to; "unclear, fixed" marks a refusal that didn't name its real reason, fixed in kava with a refused test:

8b. (unclear, fixed) `add` lends its parameter `checksum` for change: write `inout the argument` -> now names the item and the copy-and-store-back fix; ledgers copied, added, stored back
9. `(checksum.sum * 31 + ch.charCodeAt(0)) % 1000003` is number, and `checksum.sum` is i32: name the rounding -> named at the source: `toI32(ch.charCodeAt(0))`
10. `random` has no known type (an object written with no type), and `draw`'s parameter is { state: i32 } -> `const random: Random = { state: seed }`
11. `seed` has no known type (a parameter with no type), and the field `state` is i32 -> `day(seed: i32, talk)`
12. `day` has typed parameters and no result type -> `type Resident = {...}`, `type Day = { sums: i32[], residents: Resident[] }`, `day(...): Day`
13. `FIRST.length` is i64, and `draw`'s parameter `n` is i32: write `toI32(FIRST.length)` -> instead `draw(..., n: i64): i64`, since every bound but two is a length
14. `checksum` has no known type (an object written with no type), and `add`'s parameter is { sum: i32 } -> `const checksum: Checksum = { sum: 7 }`
15. `district` has no known type (an item of a value with no known type): type the array the loop walks (it is a Map) -> `const byDistrict: Map<string, DistrictCount>`
16. `district` has no known type (bound by a pattern, `const { district, age, ...rest } = person`), and the Map's key is string -> its source typed: `const residents: Resident[] = []`
17. `residents.length` is i64, and the field `id` is i32: write `toI32(residents.length)` -> instead the field typed `id: i64`, as city.roc's I64
18. `name` has no known type (bound by a pattern, the census line taken apart with a default) -> `const fields: string[] = line.split(";").map(...)`, read by index, `job` by `fields.length > 4` (JS too)
19. `line.split(";").map(a function)` has no known type (`map` isn't a builtin with a known answer) -> the fields pushed in a loop (JS too)
20. (unclear, fixed) `field.trim()`: "`trim` isn't a builtin with a known answer" -> kava now says "a string's method called on `field`, which has no known type"; the cause was `split`, which had no known answer: kava now types `split` as a fresh string[] (and `replaceAll` as a string)
21. `parseNumber(fields[2])` has no result type, and the field `age` is i32 -> `function parseNumber(text: string): i32`
22. `n * 10 + (digit.charCodeAt(0) - 48)` is number, and `n` is i32 -> named at the source: `toI32(digit.charCodeAt(0))`
23. (unclear, fixed) `district` has no known type (a part of a typed value, taken apart): "annotate where `district` comes from" could not be done (a pattern takes no type) -> the fix now says to read it as a field; `const { district, age, ...rest } = person` became field reads, `rest.job` `person.job` (JS too; city.roc already read it so)
24. `byDistrict.get(district)` is { people: i32, totalAge: i32 }, and it meets `{ ... }` at `?:` with no type in common -> `const entry: DistrictCount = ...`
25. (unclear, fixed) `district` "is an item of a value with no known type", over a typed Map: the real cause was the entry taken apart past `[key, value]` (`[district, { people, totalAge }]`) -> kava now says so, and the port names `count` and reads its fields (JS too); the untyped-item fix now says "the array or the Map"
26. `sector` has no known type (an item of a value with no known type) -> `const sectors: Map<string, i32>`
27. `sector` is a call of `sectorOf`, which has no result type, and the Map's key is string -> `function sectorOf(job: string): string`
28. `job` is a part of a typed value, taken apart (`for (const { job } of residents)`): read it as a field -> `sectorOf(resident.job)` (JS too)
29. (unclear, fixed) `sectorOf` can reach its end: a `switch` with a `default`, every case returning, does not; kava now knows it (KavaTypingSyntax.statement_ends), with switch-returns.kava and its near miss

The next refusal, where this stopped: "`residents[stats.oldestAt].job` has no known type (it is a property, whose type isn't known)": `stats` is an object written with no type, so its `oldestAt` index is unknown. JS changed with the kava wherever the code changed (field reads, the census fields by index, the Map entries named whole); node's output and ledgers are unchanged.

30. (unclear, fixed) `residents[stats.oldestAt].job` "is a property, whose type isn't known" -> kava now blames `stats`, an object written with no type, and asks for its record type -> `type Stats = { oldestAt: i32, anyDoctor: boolean, allAdults: boolean, perks: i32 }`
31. `person.id` is i64, and `stats.oldestAt` is i32: write `toI32(person.id)` -> instead `oldestAt: i64`, an id's type
32. `perksOf` has no result type, and `stats.perks` is i32 -> `function perksOf(sector: string): i32`, its `let perks: i32`
33. `residents[stats.oldestAt]` is a Resident, and the object it goes in (`{ ...oldest, sector }`, console.log's) has no type -> the oldest's fields written one by one, as city.roc's Fields are (JS too)

**Stopped at a decision (2026-12-07):** "type: `sectors` is Map<string, i32>, and the object it goes in has no type, so untyped code could change it: write it with a type: `const written: <its type> = ...`" (the census's `console.log({ oldest, sectors, flags })`). The object can't be typed as written: `flags` mixes booleans and a number, and kava has no tuple type. The choices are the maintainer's.

34. (decided) the census's object is formatted by hand, `laidOut(parts, open, close, depth)` as city.roc's `laid_out`, in JS and Kava alike, until typed Kava's `print_line`; its parts typed string[]
35. `residents.map(a function)` hands the items of a Resident[] to untyped code -> the registry filled in a loop, `registry.set(r.id, r)`, typed Map<i64, Resident>
36. `id` is an item of an array written in the loop's head, which has no type -> `const ids: i64[] = [3, -1, residents.length, 7]` before the loop (JS too)
37. `refused` is a call of `ageRefusal`, which has no result type -> `function ageRefusal(age: i32): string`
38. `residents` is a Resident[], and `mergeSort`'s parameters have no type -> `function mergeSort(items: Resident[]): Resident[]`
39. `items.length / 2` divides i64s: write `divTrunc(items.length, 2)` -> `const middle = divTrunc(items.length, 2)` (the JS's Math.floor of a positive half)
40. (unclear, fixed) `left[i++]` is a Resident, and "`push` is a method of a value with no known type ... type that value": kava now names the untyped local, `merged`, and where to type it (holes-a22's line follows) -> `const merged: Resident[] = []`
41. `residents` is a Resident[], and the array it goes in has no type (`[...residents]`) -> `const expected: Resident[] = [...residents].sort(...)`
42. the same, at `[...residents]` itself (41 typed the sort's answer, not the copy) -> the copy typed, then sorted in place: `const expected: Resident[] = [...residents]; expected.sort(...)` (JS too)
43. `a` is a Resident, and `byDistrictThenAge`'s parameters have no type -> `byDistrictThenAge(a: Resident, b: Resident): i64`
44. `left[i]` is an item read at `i`, which has no known type: type the index -> `let i: i64 = 0; let j: i64 = 0` (i64, as the lengths they meet)
45. (unclear, fixed) "a comparator answers a number ... and `byDistrictThenAge(a, b)` isn't one", for an i64 answer: `sort` reads only the sign, and an i64 is a safe integer, so kava now takes an integer comparator (comparator-integer.kava, its near miss comparator-not-number.kava)

**Stopped at a decision (2026-12-07):** "type: `expected.sort(a function)` hands the items of a { id: i64, name: string, district: string, age: i32, house: i32, job: string }[] to untyped code, which could change them: loop with `for (const item of ...)`, where each item keeps its type" (the sort check, `expected.sort((a, b) => byDistrictThenAge(a, b))`). A comparator over an array of records is refused by rule, and the loop it names is no fix for a sort. The choices are the maintainer's.

46. (decided, fixed) the sort of typed records by a comparator at the call now passes; a named comparator's refusal now says to write it at the call
47. `ordered.every(a function)` hands Residents to untyped code -> a loop comparing ids, as city.roc does (JS too; ids are unique, so the verdict is identity's)
48. `entries` on a Resident[] isn't among the methods the type rules know: use a loop -> every 25th by `k += 25` (JS too; the same ids in the same order)
49. `place` is an item of a value with no known type (the Dijkstra scan over `distance`) -> `const distance: Map<string, i32> = new Map(); distance.set(start, 0)` (JS too)
50. `start` is a parameter with no type -> `function shortestWalks(start: string): Walks`, `type Walks = { distance, previous }`
51. `to` is an item of a value with no known type (the streets out of `nearest`) -> `const streets: Map<string, Street[]>`
52. `from` is an item of an array written in the loop's head (`[[a, b], [b, a]]`), which has no type; its example `const items: string[]` misnames a pair -> the two ways as records, `const ways: Way[] = [{ from: a, to: b }, { from: b, to: a }]`, as city.roc's, and `connect` typed (JS too)
53. `1 + draw(random, 5)` is i64, and `connect`'s `length` is i32: `toI32(...)` -> instead a street's length and the distances are i64, as `draw` answers
54. `to` is a part of a typed value, taken apart (`for (const { to, length } of ...)`): read it as a field -> `street.to`, `street.length` (JS too)
55. `previous` is a Map made with no declared type -> `Map<string, string>`
56. a pattern takes the Walks record apart (`const { distance, previous } = ...`): read its parts by their typed name -> `const walks: Walks = ...`, read as `walks.distance`, `walks.previous` (JS too)
57. `totalDistance` starts as an integer literal, and `+= d` gives it an i64 -> `let totalDistance: i64 = 0`
58. `residents.filter(a function)` hands Residents to untyped code -> the residents at a prime counted in a loop, `let lucky: i32` (JS and city.roc too: only the count was used)

Where it stands: stages 1 to 5 pass the type rules; the next refusal is stage 6's, the words' `[...counts]` pairs, which want records (`{ word, count }`, as city.roc's `Usage`). `registry.set(r.id, r)` has met no refusal yet: ownership runs once the types pass.

59. `word` is an item of a value with no known type (`[...counts]`'s pairs) -> the words as records, `type Usage = { word: string, count: i32 }`, ranked in a typed array by a comparator at the call, the longest found by a loop over the keys, the most used printed by laidOut (JS too; city.roc's longest folds the keys, as the JS, not a Set of them)
60. (unclear, fixed) refusal 52's example, `const items: string[]`, misnamed rows taken apart in a loop's head: kava now says the rows want records of a type (refused/loop-head-rows.kava)
61. `residents` is a Resident[], and `litIn`'s parameters have no type -> `function litIn(residents: Resident[], hour: i32): i32`, counting in a loop (its `filter` would hand records over; JS and city.roc count too)
62. `hour` starts as an integer literal, and `litIn`'s `hour` is i32 -> `let hour: i32` (the evening's loop and the finale's clock)
63. `sums` is an array written with no type, and `Day`'s `sums` is i32[] -> `const sums: i32[] = []`
64. a pattern takes the Day record apart (`const { sums, residents } = day(...)`): read its parts by name -> `const today: Day = day(...)`, the sums by index (JS too)
65. (unclear, fixed) `ledgers[k].sum` "is a property, whose type isn't known": the cause was `ledgers`, an array with no type; kava now says so (refused/field-of-untyped-item.kava) -> `const ledgers: Checksum[]`, a ledger pushed for each stage (JS too)
66. `lastCity` has no type of its own, so a Resident[] written to it would hide it -> `let lastCity: Resident[] = []`
67. `combined` is an object written with no type, and `add`'s `checksum` is { sum: i32 } -> `const combined: Checksum`
68. `i` and `size * 20` are compared without a common type -> `let i: i32 = 0` (the census loop)
69. `FIRST[draw(...)]` is a template's slot with no proved type (an item of an array written with no type) -> the word lists typed `string[]` (FIRST, LAST, DISTRICTS, JOBS, NEWS, STAGES)
70. `fields` is joined, but its items mix strings and numbers -> the census line's fields as strings, `String(...)` of the numbers, typed string[] (JS too; the same text)

Where it stands: every stage's own code passes the type rules; the next refusal, "`lookups` is converted, but it has no proved type" (the clerk's counters, `let lookups = 0`), is the first of the stragglers in the functions' bodies, which kava walks after the top level. Ownership has not run yet, so `registry.set(r.id, r)` has met no refusal.

71. `lookups` is converted, but it has no proved type -> the clerk's counters `let lookups: i32`, `let missing: i32`
72. `walk.length` is converted, but it has no proved type -> `const walk: string[] = []`
73. `closed.size` is a template's slot with no proved type -> `const closed: Set<string>`
74. (unclear, fixed) "`n` and `2` are compared, but a comparison takes two numbers or two strings": the cause was `n`, `Array.from`'s callback's parameter, with no proved type; kava now names the unproved side (three held tests' lines follow) -> the sieve's booleans pushed in a loop, `const isPrime: boolean[]`, as city.roc builds it (JS too)
75. `isPrime[multiple]` stores at `multiple`, which is no integer: type the index -> `let multiple: i32 = p * p`, and `p` with it
76. `n` and `LIMIT` are compared, but `n` has no proved type -> `let n: i32`, and `let primeCount: i32` beside it
77. (unclear, fixed: kava gave `replaceAll` an answer in lane commit 58a412a9 but no argument types) "kava doesn't know `a string's replaceAll`'s types yet" -> kava now takes `replaceAll(string, string)`, a pattern or a replacer refused
78. (unclear, not fixed) "`newsletter.indexOf(".") + 1` is a built-in's index or count, ... but it has no proved type": the cause was `newsletter`, a local typed only by its `""`; `let newsletter: string` passed it

**Stopped at a decision (2026-12-07):** "type: kava doesn't know `setTimeout`'s types yet: write what it does with the built-ins it knows, or out of typed code" (the finale's timers, `setTimeout`, `clearTimeout`, `setInterval`, `clearInterval`, their callbacks capturing `lastCity` and `hour`). Every day's code passes the type rules; ownership has not run yet.

71. `lookups` is converted, but it has no proved type -> the clerk's counters `let lookups: i32`, `let missing: i32`
72. `walk.length` is converted, but it has no proved type -> `const walk: string[] = []`
73. `closed.size` is a template's slot with no proved type -> `const closed: Set<string>`
74. (unclear, fixed) "`n` and `2` are compared, but a comparison takes two numbers or two strings": the cause was `n`, `Array.from`'s callback's parameter, with no proved type; kava now names the unproved side (three held tests' lines follow) -> the sieve's booleans pushed in a loop, `const isPrime: boolean[]`, as city.roc builds it (JS too)
75. `isPrime[multiple]` stores at `multiple`, which is no integer: type the index -> `let multiple: i32 = p * p`, and `p` with it
76. `n` and `LIMIT` are compared, but `n` has no proved type -> `let n: i32`, and `let primeCount: i32` beside it
77. (unclear, fixed: kava gave `replaceAll` an answer in lane commit 58a412a9 but no argument types) "kava doesn't know `a string's replaceAll`'s types yet" -> kava now takes `replaceAll(string, string)`, a pattern or a replacer refused
78. (unclear, not fixed) "`newsletter.indexOf(".") + 1` is a built-in's index or count, ... but it has no proved type": the cause was `newsletter`, a local typed only by its `""`; `let newsletter: string` passed it
78 (now fixed). the `newsletter.indexOf(".") + 1` refusal now blames `newsletter`, typed only by its `""` (refused/string-local-index.kava)
79. (decided) "`setInterval`: timers run only in the playground, not in typed Kava: run the work in order (a loop) instead" (its first wording, "Kava has no async", was wrong: Kava does a small, deliberate part of async) -> the evening is a loop over hours 19 to 22 after the last day, then the ledgers and the midnight line (laidOut), in JS and Kava alike, as city.roc does; node's output is unchanged

**city.kava passes kava's checked mode whole, ownership included** (2026-12-07), and js-x86's kava mode compiles it. `registry.set(r.id, r)` met no ownership refusal: a resident is a record of scalars, whose items are values (kava/LANGUAGE.md, section 2.10), so the array and the registry share them freely. Its strip build under node prints the full size's ledgers held in benchmark_races/run_city_race.shale.
