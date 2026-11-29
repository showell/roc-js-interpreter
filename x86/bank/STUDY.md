# The bank race: where a transfer's instructions go now (2026-11-28)

The code here was written by AI coding agents (Claude), with human supervision.

**A dated study, kept as a record.** Its numbers and its reads of the machine code are of the commit it names, and it is not kept current; the races' latest verdicts are x86/RACES.md's.

The bank race runs at 1.51 times node's time and 0.83 times Roc's on a quiet box at 227ba1d (x86/RACES.md). Its last study, x86/bank/TRIAGE.md, read the machine code by hand before FieldSlots, MethodTables and most of today's passes. This study counts it again on today's master with the counter, ranks the five largest costs, and proposes a general compiler change for each, in the shape of x86/satrace/STUDY.md at tag parked/sat-race and x86/fourteen/STUDY.md. No compiler code changed.

## The runs

Every number comes from these runs, from the lane's tree at master 24115cf (js-x86 dev build 7872a727ec072a7b), at the counted size of 2,000,000 transfers (`shale x86/ladder.shale race=bank rung=1 plan=1` names it):

| run | command | what it gave |
|---|---|---|
| A | `shale x86/cost.shale races=bank counted=1 loop=1` | 2,746,608,638 instructions, 2,049,684,420 in the program's code and 696,924,218 in the runtime; the hottest loop read by llvm-mca |
| B | `shale x86/cost.shale races=bank counted=1 remarks=1` | the same counts, and every remark with its count |
| C | `shale x86/study.shale race=bank fs=3,9,6,5` (and `fs=1,2`) | each function by place, by kind and by bank_race.js line |
| D | `shale x86/cost.shale counted=1 loop=1 remarks=1` with `races=x86/kernels/method.js,x86/kernels/text_keys.js` | the two kernels cut from this study |

x86/study.shale (then x86/satstudy.shale) now takes `race=bank`, with regions for transfers (function 3), deposit (5), withdraw (6) and Random's next (9). Functions 1 and 2 are audit and checksum; 4 is race.

A transfer costs 1,373 instructions, against TRIAGE.md's estimate of about 1,390 after its fixes 1 and 2. The hot loop, transfers' `while`, runs 480 instructions of its own a transfer; llvm-mca puts its hot path (562 micro-ops) at a reciprocal throughput of 93.7 cycles, bound on port 0.

## Where the instructions go

By function (run A):

| function | instructions | share | calls | a call |
|---|---|---|---|---|
| transfers (3) | 959,126,505 | 34.9% | 2 | |
| Random's next (9) | 654,000,000 | 23.8% | 6,000,000 | 109 |
| the dictionary's runtime routines | 648,758,000 | 23.6% | 4,100,500 | 158 |
| withdraw (6) | 272,483,269 | 9.9% | 1,996,048 | 137 |
| deposit (5) | 158,700,575 | 5.8% | 1,311,575 | 121 |
| the rest of the runtime | 48,166,000 | 1.8% | | |

The dictionary's routines are `runtime_get_index` and the eighteen routines below it that ran for `accounts[name]`: the hashing (`runtime_text_hash`, `_hash_byte`, `_hash_done`), the index and its probe (`runtime_object_index`, `_index_kept`, `_entry_hashed_probe`, `_entry_probe`, `_entry`, `_entry_hit`), and the key compare (`runtime_text_equal` and its exits).

transfers by line (run C):

| bank_race.js | what | instructions | share |
|---|---|---|---|
| 120 | `payer !== payee`, `payer.withdraw(amount)`, `payee.deposit(amount)` | 253,110,237 | 26.4% |
| 118 | the payee: `random.next()`, `% COUNT`, `names[...]`, `accounts[...]` | 222,000,000 | 23.1% |
| 117 | the payer, the same | 220,000,000 | 22.9% |
| 119 | `random.next() % MAX_AMOUNT + 1` | 180,000,000 | 18.8% |
| 121-122 | `step + 1`, `step % AUDIT_EVERY === 0` | 72,000,200 | 7.5% |
| 116 | `step < to` | 12,000,014 | 1.3% |

By kind, transfers spends 149.1M on jumps (15.5%), 77.2M saving and reloading the spare registers around its calls (8.1%), 69.2M on other frame loads and stores, 63.8M untagging and 53.2M on tag tests. Its frame-to-frame copies are only 6.6M: FrameValues' forwarding (SAT's fix 1) took most of them.

Next is 66% the seed's update at line 81 (432M), 25% `return this.seed` at line 82 (162M), and its prologue (60M). Its three field accesses are 306M, 46.8% of it. Field accesses are 53.7% of withdraw and 56.2% of deposit.

The remarks (run B) are small here: the bounds checks of `names[...]` at 117:33 and 118:33 miss their whole-number and range tests (`receiver-not-numbers`, 14M each), and audit's and checksum's reads make `kinds-untested` remarks at a count too small to matter. The race's costs are calls, field accesses and the dictionary, which make no remarks yet.

## The top five

### 1. The method calls: 720.1M (26.2%)

**Where:** transfers' five method calls, `random.next()` three times (lines 117-119), `payer.withdraw(amount)` and `payee.deposit(amount)` (line 120). Each is MethodTables' guarded direct call (TRIAGE.md's fix 2), in four parts:

| part | places | instructions |
|---|---|---|
| the lookup in line: the receiver an object, the shadowed flag, its first entry the class's mark, the class table's count and its key at the method's place, the method loaded | 3_9, 3_19, 3_27, 3_39, 3_44 (31 or 32 each) | 292.5M |
| the found value tested to be the method's code, the receiver pushed, the spare registers saved, the call, the reloads | 3_10, 3_20, 3_28, 3_41, 3_46 (22 to 26 each) | 219.4M |
| the callees' prologues and epilogues, each saving and reloading all four spare registers | next 108M, withdraw 38M, deposit 24.9M | 170.9M |
| `runtime_truthy` of withdraw's result, at the site and in the runtime | 3_42 and `runtime_truthy*` | 37.3M |

**The change: call by the class's mark alone, in CallLowering's `method_call_items` and MethodTables.** When exactly one class's table holds the method's name, the receiver's mark (its first entry's key, already compared in the lookup) decides the code, so the table's count, its key compare, the method's load and the test of the loaded value (about 26 of the 54 instructions at each site) can go: a mark that matches calls that class's direct entry, any other takes today's way. **What makes it sound:** a class's table is a literal that no code writes, and the shadowed flag, which the site still tests, covers an instance that has its own property of the method's name. A program that could write a table (a write through a class's value) keeps today's guards; MethodTables can see that from the bytecode. **And:** the caller saves the spare registers it holds around the call and the callee saves all four again in its prologue. One side is enough (gap 4 of x86/kernels/README.md, "saving only the places live after a call").

**Kernel:** x86/kernels/method.js, Random.next alone called 20 million times on one instance. Run D: 231 instructions a trip, 122 in the loop and 109 in `next`, as in the race; the loop's rthroughput is 22.5 cycles (port 0, 29.5).

### 2. The dictionary lookups: 678.8M (24.7%)

**Where:** `accounts[names[...]]` at lines 117 and 118, through `runtime_get_index` (4,000,000 calls, and 100,500 more from the audits' `accounts[name]` at line 94). The routines run 158 instructions a lookup, and the call sites (3_14, 3_24) 30M more. **The hashing alone is 316.9M, 11.5% of the race**: FNV-1a over the name's bytes (`runtime_text_hash_byte`, 64 instructions a lookup for the 6 to 8 bytes of `acct-217`), every lookup, for a string that never changes. The rest, about 80 a lookup, is seven routines deep: the index, its probe, and a key compare that pointer equality settles at once (`runtime_text_equal_yes`), since each name in `names` is the very string the dictionary was keyed with.

**The change: a string's hash kept with the string, in Runtime.roc and RuntimeTexts.roc (TRIAGE.md's fix 4, open and now twice its share).** A word before the length holds the hash, 0 for not yet: the first lookup computes and stores it, every later one reads it. A literal's word is written by the compiler. ObjectTable.roc's probe and Collections.roc's Map and Set read it in place of hashing. **What makes it sound:** a string is never changed after it is made, so its hash never goes stale; a site that forgets to write the word leaves 0, which is only slow. The second step, after it: an in-line probe for `o[s]` of a string key on a hashed object, taking the probe out of the seven-routine chain.

**Kernel:** x86/kernels/text_keys.js, a plain object of 500 names looked up 10 million times by names kept in an array. Run D: 269.13 instructions a trip, 112 in the loop and 157 in the runtime; `runtime_text_hash_byte` is 23.9% of the run (642.5M).

### 3. The field accesses in the methods: 541.6M (19.7%)

**Where:** each of the 31.9M accesses of `this.seed`, `this.balance`, `this.deposits`, `this.withdrawals` and `this.declined` is FieldSlots' guarded access, 17 instructions: `this` tested to be an object, untagged, its count compared with the key's place, the key at the place compared with the literal's address, then the load or the store. Next's three are 306M (lines 81 and 82), withdraw's 146.4M (lines 62-68), deposit's 89.2M (lines 55-56). Two of the reads repeat what was just done: `return this.seed` reads the seed that line 81 wrote (102M), and withdraw reads `this.balance` again for `-=` after the compare (22.3M).

**The change: guard `this`'s shape once at the method's entry, in FieldSlots.** This is SAT's fix 2 (x86/satrace/STUDY.md at tag parked/sat-race, cost 2; the x86-shapeguard lane), with `this` as the parameter: a method never reassigns `this`. After one guard at the entry, each access is a load or a store at the place's offset, and the guard is tested again only after a call that may reshape (none of these three methods makes one). With the guard held, TRIAGE.md's fix 5 is a load saved, not a lookup: a read of `this.k` after a write of it, with no call between, takes the value written. **What makes it sound:** FieldSlots writes a key the shape has in place, so a write never changes the shape; only adding or deleting a key does, and the methods do neither. **What it saves:** about 15 of 17 at each access less one guard a call, near 338M.

**Kernel:** method.js again: its `next` is 109 instructions a call, 51 of them its three field accesses.

### 4. `%` of values that have no kind: 384M (14.0%)

**Where:** next's update, `(this.seed * MULTIPLIER) % MODULUS` (places 9_4 and 9_6, 32 a call, 192M), and transfers' three `%`s of next's result (3_12, 3_22, 3_30, 28 each, 168M), whose results are then tested to be whole again for `names[...]` (3_13, 3_23, 24M). Each `%` tests the value's tag, makes it an integer and checks the round trip (`cvttsd2si`, `cvtsi2sd`, `ucomisd`, `jp`, `jne`), multiplies by the magic constant, and converts back with -0's sign put back. The values are whole all along: seeds, indices and cents.

**The change, in two steps.** First, **a method's direct entry gives its result's kind** (TRIAGE.md fix 2's "better kinds", still open): with cost 3's forwarding, next returns `(x * M) % MOD`, a `Number`, so the call sites' tag tests go. Second, **an `Integer` remainder in OperatorLowering**: `x % C`, with C a positive whole constant and x a double that passed the whole test, gives an `Integer` when x is not negative, tested with one `test` and a jump to today's way. The result is in [0, C), never -0, so the convert back, the sign, and the next use's whole test (an index, `+ 1`) go. **What makes it sound:** for a whole x ≥ 0 and whole C > 0, `x % C` is a whole number in [0, C), exactly what the integer remainder gives, and every other x takes today's code.

**Kernel:** method.js's loop holds two of them: `random.next() % 500` (place 0_17, 28 a trip) and the fold `% 1000000007` (0_20, 23).

### 5. `step` is a double: 84M (3.1%)

**Where:** lines 116 and 121-122. `from` reaches transfers as a double (`step` starts in `r9` from `[rbp-0x28]`), while `to` reaches it as an `Integer` (`cvtsi2sd` of `[rbp-0x30]` for each compare). So `step < to` is a convert and a `ucomisd` (6 a trip), `step + 1` an `addsd` with `1.0` made by `movabs` (7), and `step % AUDIT_EVERY` the double's remainder (22), with a compare with 0 (4).

**The change: narrow a counter whose start is a double, in Lowering's loop-head widening.** The only write of `step` is `step + 1`, under `step < to` with `to` an `Integer`, so at each head `step ≤ to`. Test the start once before the loop (whole, and within `to`'s range), and take `step` as an `Integer` from there; a start that fails the test runs today's loop. This is gap 1 of x86/kernels/README.md with the start, not the bound, as the missing fact. **What makes it sound:** the loop's own bytecode is checked for the bound, as for a counter from 0, and the entry's test proves what the start's kind can't.

## What still holds of TRIAGE.md

- **Fix 1, fixed slots for fields: done**, and now cost 3: the slot is fixed, but its guard is paid at every access.
- **Fix 2, direct method calls: done**, and now cost 1: the call is direct, but the lookup and the test of the found code remain in line, about 54 instructions a site. Its "better kinds", parameters and results kept by a method's direct entry, are still open (cost 4).
- **Fix 3, runtime routines that keep r9 to r11: parked** (`parked/x86-leafregs`) and still right to be: transfers' runtime calls are now only the dictionary's and `!==`'s. The spills that remain are around program calls (77.2M in transfers), the second half of cost 1.
- **Fix 4, a string's hash kept with the string: open**, and twice the share TRIAGE.md gave it (11.5% against about 5%), since the rest shrank. Cost 2.
- **Fix 5, forwarding a field just written: open**, and worth a load once cost 3's guard holds.
- **The seven keys under the hash index's threshold** no longer matter: FieldSlots doesn't search.

## The walk at line 102

checksum's `for (const name of names)` runs 1,000 trips in the race (two checksums of 500), and the whole of checksum is 288,068 instructions, 0.01%. Its step (place 2_7) is 15 instructions: the array loaded from the frame and untagged, the walk's place a double in the frame (`cvttsd2si`, then `cvtsi2sd` back after the `+ 1`), the length compared and the item loaded. The body has a call, `accounts[name]`'s `runtime_get_index`, so LoopInvariants plans no counted loop for it. The x86-forof branch counts a walk (CountedWalks) only when LoopInvariants plans its loop, since without the kept facts the counted loop untags the array twice a step where the in-line step untags it once, so its later commit leaves line 102's walk as it was. That +0.1% (about 2.7M instructions) can't come from line 102 alone, which would need 2,700 instructions a trip more. audit's walk at line 94 has the same shape (`Object.keys`, whose array is known, and a call to `runtime_get_index` in its body) and runs 100,500 trips. Its 27 or so instructions a trip more, untagging twice, would be that +0.1%; this study did not count the branch to confirm it.

## What comes next

The order to try them in: cost 3 first, since x86-shapeguard is building its guard and `this` is one more parameter. Then cost 2's kept hash, which is runtime only and conflicts with no lane. Then cost 1's call by the mark, then cost 4's two steps, which lean on cost 3's forwarding. Cost 5 is small here but common: every counted loop with a start from a parameter has it.
