# Maps and Sets in js-to-wasm: the design

The code here was written by AI coding agents (Claude), with human supervision.

**Decided 2026-12-08:** the maintainer took every lean below (D1 to D7). D1's layout is confirmed against the pinned Roc's source (section 7, 2026-12-09); D5 changes city's Roc contestant to do Kava's lookups (`has` then `get`), and city's x86 verdict is rerun after. Nothing here is built yet; slice 1 comes first.

**Summary.**
1. A Map or a Set is a record over two blocks: its **entries**, 16 bytes each (key word, value word), kept dense in insertion order, and a **bucket index**, 8 bytes each (distance and fingerprint, entry number), robin-hood probed. That is the pinned Roc's Dict layout (15177e9, read in section 7), and it is the race's fairness target.
2. Keys are kava's only: a string (hashed from its bytes, compared by fingerprint and then by bytes) or an integer (the raw `i64`, which needs no canonical form). Values are stored as Objects.roc's entries already store them, so a Map adds no new value encoding.
3. The runtime is one new module, `wasm/roc/Maps.roc`, with seven routines. Its lowering is one new module, `wasm/roc/LowerMaps.roc`, with one entry point. Every other lowering site only recognises a Map kind and hands it on.
4. **Slice 1 must close a hole in PassReset first.** Lower.roc's `reset_view` ends in `_ => Inert`, and an `Inert` method call is allowed, so a Map loop would be proved and its pass's heap reused: a use after free. Maps leak through slice 3, and slice 4 frees them under rule O1 once x86's Escapes treats `new Map()` as a site.
5. Slice 1 is that fix, plus `Map<string, number type>` with `new`, `set`, `get` (and its trap), `has`, `.size` and the entries loop. That alone covers city's `sectors` and `counts`.

The checkout read is master at 14df9089 (2026-12-08). **wasm/README.md on master has no section "City's road to wasm"**, and I found that title in no `.md` of the checkout. This draft therefore takes city's uses from benchmark_kava_programs/city.kava itself.

## 1. What has to be compiled

### What kava allows (kava/LANGUAGE.md 2.10, 2.11, 2.14)

| Use | Typed meaning | Cost (kava's table) |
|---|---|---|
| `new Map()`, `new Set()` | typed only from a typed place, as `[]` is | constant |
| `new Set(xs)` | `Set<T>` from a `T[]` | linear |
| `m.set(k, v)`, `s.add(x)` | key, value and item held to their types; **answers the receiver** | one, hashed |
| `m.get(k)` | the value type; **a missing key traps** with kava's `Missing` message | one |
| `m.take(k)` | `get`, then `delete`; traps the same way | one |
| `has`, `delete` | `boolean` | one |
| `.size` | `i64` | one |
| `for (const [k, v] of m)`, `of m.entries()`, `of m.keys()`, `of m.values()`, `for (const x of s)` | typed names; `keys()` and `values()` are walked in place and never kept | n |
| any other method | refused by kava | |

A key or an item is `string`, `i32` or `i64`; a `number` key is refused. Values are lent: `m.get(k).balance += 5` changes the value in place.

### What city uses (benchmark_kava_programs/city.kava)

| Map or Set | Line | Uses |
|---|---|---|
| `sectors: Map<string, i32>` | 163 | `has ? get : 0`, `set` in a loop (164); `for [k, v] of .entries()` and `of m` |
| `byDistrict: Map<string, DistrictCount>` | 199 | `has ? get : {literal}`, mutate the record, `set` it back; `for [k, v] of m`; `.size` |
| `registry: Map<i64, Resident>` | 232 | `set(r.id, r)`, where the record is also held by `residents`; `has`; `get(id).name` |
| `streets: Map<string, Street[]>` | 287 | `has`, `set(k, [])`, `get(k).push(...)` (an array value grown in place); captured by `connect` |
| `closed: Set<string>` | 288 | `add`, `delete` (once), `has`, `.size`; never walked |
| `distance: Map<string, i64>`, `previous: Map<string, string>` | 314 | `set`, `get`, `has`, walked while other Maps are looked up; **returned as fields of a record** (`Walks`), then `walks.distance.values()` |
| `done = new Set()` | 317 | **untyped**; `add` and `has` of strings |
| `counts: Map<string, i32>` | 396 | as `sectors`, `set` in a loop (401); `.keys()`; `.size` |

City never deletes from a Map, never walks a Set, never prints a Map, and never sets inside a walk of the same Map.

## 2. Layout in linear memory

### The record (`Maps.roc`, after the heap's 8-byte header)

| Offset | Word | Meaning |
|---|---|---|
| 0 | size | live entries: `.size` is this one load |
| 8 | used | entries written, deleted ones included; a walk runs from 0 to here |
| 16 | entries | address of the entries block (0 until the first `set`) |
| 24 | buckets | address of the bucket block (0 until the first `set`) |
| 32 | shift | 64 minus log2 of the bucket count (Roc's `shifts`) |
| 40 | room | entries allowed before growth: 4/5 of the buckets |
| 48 | walks | the walks of this Map open now (below, "Compaction") |

The boxed value is the record's address under js-x86's collection tag 0xFFFE (x86/roc/Boxing.roc `collection_tag`), as an array is under 0xFFFB. A Set is the same record. Its value word is unused (0), and whether a value is a Map or a Set is known at compile time, so no word records it.

**The header's kind codes** (for the record, the entries and the buckets) are new codes kept wasm-side, in Maps.roc. That follows Arrays.roc's header (line 22), whose codes 16 and 17 are the typed-array design's and are not in x86's HeapKinds.kinds.

### Entries

An entry is 16 bytes: the key word, then the value word.

- **A string key** is its NaN-boxed `i64` (tag 0xFFFA), the very value the program holds. There is no copy, so a key costs 8 bytes.
- **An integer key** is the raw `i64`. A key that arrives as a `Number` (an `i64` field such as `r.id`, which Fields.roc keeps as a double) is made an integer by `i64.trunc_f64_s`, exact because kava has proved it whole. So `-0` becomes `0`, which is SameValueZero's meaning, and no canonical step is needed (x86's `canonical_key` exists for untyped doubles).
- **The value word** is what Objects.roc stores for a field of that kind: a number's double bits, a boolean as Boxing's constant, a string, array, record or Map as its boxed `i64`. Load and store reuse Objects.roc's `load_instructions` and `store_instructions` by the value's `Fields.Field`, so the encoding has one home. An array or record value never moves when it grows, because only its items block moves (Arrays.roc's header). So `streets.get(k).push(...)` leaves the Map's word valid.
- **A deleted entry** keeps its place. Its key word becomes a tombstone: 0 for strings (no string lives at address 0) and `i64` min for integers (outside kava's ±2^53, which the range traps enforce). Its value word becomes 0. A walk skips tombstones, so insertion order holds as JavaScript's does: a key set again after its `delete` goes last.

### Buckets

A bucket is 8 bytes:

- `dist_and_fingerprint: u32`: the distance from the key's home bucket plus one, times 256, plus the hash's low 8 bits;
- `entry: u32`: the entry's number.

These are the checkout's `DictBucket` and its constants (`dict_dist_inc` 256, fingerprint mask 255). The bucket count is a power of two, at least 8. A key's home bucket is the hash's top bits (`hash >> shift`). Insertion places the new bucket where its probe stopped and moves every bucket after it, up to the next empty one, one place on (Roc's `dict_place_and_shift_up`). Deletion shifts the following buckets back while their distance is above 1, so the index never holds a tombstone; only the entries do.

A probe compares the fingerprint first and reads the key only when it matches. For strings that is one `i64` compare (the same string value), then the byte counts, then the bytes (Strings.roc's `equal`). The probe ends at the first bucket whose whole word (distance and fingerprint) is below the probe's; an empty bucket's word is 0.

### Hashing

- **An integer key:** multiply by 2^64/φ (x86's constant in Collections.roc) and take the top bits by `shift`. This is js-x86's mix, not Roc's: Roc hashes an `I64` with wyhash (section 7).
- **A string key:** hashed from its bytes on every operation, since wasm's string has no hash word (StringLayout.roc: two words, then UTF-8). The function is D3's: wyhash with Roc's framing (section 7). It reads the tail by the byte count rather than trusting the padding, since I didn't verify that `concat`'s reused blocks keep StringLayout's zero padding.

### Growth and compaction

When `used` reaches `room`:

1. **If no walk is open** (`walks` is 0) **and tombstones outnumber live entries** (`used - size > size`), the entries are compacted in place, in order, and the buckets are rebuilt at the same count. Nothing doubles.
2. **Otherwise**, the bucket count doubles (`shift` minus 1). A new entries block is made, the entries are copied in order (tombstones dropped only when `walks` is 0), and every key is rehashed into a new bucket block, as the checkout's `dict_fill_buckets_from_entries` does.

Both old blocks are freed with Strings.roc's `free`, under Arrays.roc's audit: the record's two address words are the only holders, and every reader loads them from the record and uses them at once. A walk's `next` rereads them on every step. The first `set` makes 8 buckets and room for 6 entries (the checkout's `dict_initial_shifts` 61).

**The `walks` count.** The lowering adds 1 at each `IterStart` of a Map. It subtracts 1 on every way out of that loop:

- the IterNext exit;
- each `break` or labelled `break` that leaves the loop;
- each `return` inside the loop.

These are the edges where Lower.roc's `reset_actions` already places a proved loop's restores. A trap ends the run, so it needs no decrement. Without the count, either a walk would skip or repeat entries across a compaction, or a delete followed by a re-add would grow the Map without bound.

## 3. Memory without a collector

### PassReset: the blocker, fixed in slice 1

Today Lower.roc's `reset_view` maps every kind it doesn't name to `Inert` (`_ => Inert`). PassReset.roc's `pass_walk` allows an `Inert` `CallMethod` (its `Inert` arm, near line 889). `range_allocates` counts the call as allocating (near line 497). `reset_code`'s `pointer_slots` keep only `HoldsText`, `HoldsArray`, `HoldsObject` and `HoldsScalar` (Lower.roc, near line 1016). `clean_codes` reads the same views.

So a Map local would be no pointer, its methods `Inert`, and a loop such as city's `sectors.set` (city.kava:164) or `counts.set(word, ...)` (:401) would be **proved**. Its new entries, buckets and key strings would be made in the pass's heap and reused by the next pass: a use after free. The fix, in slice 1, before any Map compiles:

- `reset_view` lists every Kind with **no `_` arm**, the allow-list habit, so a new kind can't default to `Inert`.
- `Map(..)` and `Set(..)` are `Pointer`. `reset_code`'s `pointer_slots` gains their `Holds` forms. `MapWalk` and `MapEntry` are `Pointer` too, since they hold the Map or an entry's address.
- `MapMethod(..)` gets a view of its own, `Collector`. `pass_walk` refuses it, `range_allocates` counts it as allocating, and a code calling one is not clean (`clean_codes`).
- Test: `wasm/tests/map-loop-kept.kava` and its port. A loop sets fresh string keys (`"k" + i`) into a Map made before it, and the Map is walked and printed after the loop. Under a wrong reset, the keys' bytes are overwritten and the output differs from node.

A later, optional allow-list (slice 5) can admit `has`, `get` and `.size` as reads, and `set`, `add` and `delete` only into a Map made in the pass (`Fresh`).

### Can a Map that outlives a pass be detected?

Yes, by the facts that already exist. A Map stored in a record (`Walks`), returned, captured, or written into a top-level constant is an escape in x86/roc/Escapes.roc's sense. A Map slot live at a loop head with another value at the jump back fails PassReset's rule 1, once Maps are pointers (above).

What is missing is that Escapes doesn't see a Map. `new Map()` is a `LoadBuiltin` and a `Construct` (x86/roc/BuiltinLowering.roc `CollectionClass`), which is no site. `method_events` escapes every receiver that isn't a known string or array site, and every argument (`PassedToUnknown`, or `StoredInto` for `push` and `unshift`).

### Rule O1 for Maps (slice 4)

Escapes learns:

- the `Construct` of the builtin `Map` or `Set` as a site of a new kind, `Collection`;
- in `method_events`, a `Collection` receiver of a priced Map method (`get`, `has`, `size`, `keys`, `values`, `entries`, `delete`, `set`, `add`, `take`) as kept: a read, not an escape.

**Arguments stay `PassedToUnknown`.** That outcome is still an escape, so it is just as safe, and it leaves every existing argument fact as it is.

Kinds.roc's `is_owned` then admits `Collection` sites, and LowerOwned.roc frees them at each return with `Maps.owned_freed_instructions`: the entries block, the bucket block and the record, each by its size class. The values a Map holds escaped into it and are never freed by it.

**What this changes for js-x86.** The new site adds lines to the facts dump (`fN alloc ... collection ...`), so the Facts goldens change and are reviewed in the slice's commit. js-x86's executables must stay byte-identical, since a `Collection` site is never scalar-replaced (ScalarSites only takes object literals). That is held by running x86's identity check before and after.

**Rule O2 (RemadeDead.roc) excludes `Collection` sites,** explicitly in LowerOwned.roc's `owned_sites`. A Map made in a loop is freed only at its code's return. RemadeDead's proof that the earlier value is dead was built for object, array and string slots, and a Map's blocks hang off its record in ways it doesn't model.

### What is freed, and what leaks until slice 4

In city, `sectors`, `byDistrict`, `registry`, `counts` and `done` would be `Local` to `day` (or to `shortestWalks`) and freed at its return. `streets` and `closed` are captured by `connect`, and `distance` and `previous` escape into `Walks`, so those four leak until closures and records are freed. By a rough, unmeasured count, a day's Map blocks come to tens of KB, or a few hundred MB over 15,000 days.

## 4. The operations: routine and cost

Each routine is plain Roc data, `List(Wasm.Instruction)`, as Strings.roc's are. A routine that depends on the key kind comes in two copies, `_text` and `_whole`, made by one builder given the kind's hash, compare and tombstone. A module gets only the copies it calls.

| Operation | Lowered as | Cost |
|---|---|---|
| `new Map()`, `new Set()` | `call Maps.new`: the record, zeroed | one 56-byte allocation |
| `new Map(v)`, `new Set(v)` of anything but a `T[]` | refused by name: "a Map made from items" | |
| `m.set(k, v)` | `call slot_K(record, key)` gives the entry's address, inserting the key if missing; the value is stored inline by Objects' encoding; **the Map is left as the answer**, so `m.set(a, 1).set(b, 2)` chains, and a statement's `Pop` drops it | hash + expected O(1) probes; growth amortised O(1); a string key O(its length) |
| `s.add(x)` | `call slot_K`; the Set is the answer, as for `set` | the same |
| `m.get(k)` | `call find_K(record, key)` gives the entry or 0; 0 calls the kava trap (`LowerTraps.missing_guarded`, new, with kava's `Missing` message at the call's place); else the value loaded inline | hash + probes |
| `m.has(k)`, `s.has(x)` | `find_K`, then `i32.ne 0` | the same |
| `m.delete(k)`, `s.delete(x)` | `call remove_K(record, key)`: shift the buckets back, tombstone the entry, size minus 1; gives 0 or 1 | plus O(cluster) |
| `m.take(k)` | `find_K`, trap, load, `remove_K` | two finds |
| `.size` | `i64.load` of word 0; kind `Integer` | one load |
| `for (const [k, v] of m)`, `of m.entries()` | IterStart keeps the Map in the loop's slot and adds 1 to `walks`. Each IterNext calls `next(record, place)`, which gives the next live place or `used`; past the end it exits, otherwise it loads key and value straight into the pattern's two locals | O(1) amortised a step; **no entry array is made** (x86's `runtime_collection_next` makes one per step) |
| `of m.keys()`, `of m.values()`, `of s` | the same walk, loading one word | the same |
| `new Set(xs)` of a `T[]` | `call added_all_K(record, array)` | linear |
| a Map as a record's field or an array's item, or passed and returned | its boxed `i64` | none |
| `console.log(m)`, `String(m)`, a template of a Map, `===` of Maps | refused by name ("printing a Map", as objects' printing is) | |

### Walking without an entry array

The bytecode of `for (const [k, v] of m)` is `IterStart`, `IterNext`, then the pattern: `DestructureItems`, `ItemOf(0)`, `ItemOf(1)` (js/roc/Bytecode.roc). The exact sequence for a loop's head is unverified and is the lane's first check.

IterNext over a Map pushes a kind `MapEntry`, whose wasm value is the entry's `i32` address. On a `MapEntry`:

- `DestructureItems` is a no-op;
- `ItemOf(0)` and `ItemOf(1)` load the key and the value;
- each of these is **refused by name**: `ItemOf(n)` for n > 1, `ItemsFrom` (a rest), a pattern default (its `SkipIfDefined`, already refused as "`??` or a default value", gets a Map-specific text), and any other use (kept, passed, printed).

`m.keys()`, `m.values()` and `m.entries()` push a kind `MapWalk(Keys | Values | Entries)`, which only `IterStart` takes. Any other use is refused, as kava's "never kept" already implies.

### Kinds

- **Fields.** `Fields.Field` gains `Map({ key : Fields.Key, value : Fields.Field })` and `Set(Fields.Key)`, with `Key := [Text, Whole]`.
- **From kava's types.** LowerSignatures.roc's `shape_field` maps kava's `Keyed(k, v)` and `Members(t)` (kava/roc/KavaTypes.roc) to those fields. So typed locals, parameters, results and record fields (`Walks`) get their kinds from kava's types. `new Map()` takes its consumer's kind through `consumer_hints`, as an empty `[]` does.
- **LowerTypes.Kind** gains `Map(..)` and `Set(..)` (a boxed `i64`), `MapMethod(Str)` (no value at run time, the receiver under it), `MapWalk` and `MapEntry`.
- **Keys read back.** A key read from a walk is `Integer` or `Text`. That LowerStack's conversions reach every typed local an `i32` key can is unverified.

## 5. Where it lives

Following the maintainer's rule (one algorithmic module, one entry point; lowering sites reduced to calls):

- **`wasm/roc/Maps.roc`**, the runtime. Its header holds the layout, the kind codes, the audit of address words and the fairness note. Its entry point is `Maps.routines({ allocate, free, equal, uses })`, which gives:
  - the routines `new`, `find_K`, `slot_K`, `remove_K`, `next` and `added_all_K`, and the internal `grow_K` and `hash_text`;
  - the builders `value_load`, `value_store` (both delegating to Objects.roc) and `owned_freed_instructions`.
- **Placement.** Maps' routines go after Printing's own and Arguments.roc's, **only when the program uses a Map** (Arguments.roc's `Uses` pattern). A module with no Map is byte-identical to today's, and wasm/identity.shale holds that (D7).
- **`wasm/roc/LowerMaps.roc`**, the lowering's one home for Maps. Its entry point `LowerMaps.lowered(context, low, instruction)` takes every instruction whose operand kind is a Map, a Set, a `MapMethod`, a `MapWalk` or a `MapEntry`:
  - `Construct` of the builtin;
  - `MethodLookup` and `CallMethod` of the priced names;
  - `GetProperty("size")`;
  - `IterStart`, the IterNext step and the `walks` count's exits;
  - `DestructureItems` and `ItemOf`.

  Each other site gains one arm that hands an instruction over: LowerInstructions.roc's `instruction_lowered` and its IterNext arm, LowerHeap.roc for fields holding a Map, LowerSignatures.roc's `shape_field`, Lower.roc's `reset_view` and `reset_code`, and (in slice 4) LowerOwned.roc.
- **The trap** is a new `LowerTraps.missing_guarded`, beside `item_guarded`, reading kava's trap of kind `Missing` at the call's place.

## 6. Slices

**What every slice must hold:**

- `shale quality_assurance/run_default_gates.shale` green at the end of the slice.
- Each new program is a wasm/tests/<name>.kava original (untyped; node runs its strip build) with its typed port kava/tests/wasm/<name>.kava. wasm/programs.shale holds it to node under node and wasmtime, and kava/wasm_ports.shale holds the ports one for one.
- A trap goes in wasm/tests/traps/ with `// trap:`; a refusal goes in wasm/tests/refused/ with `// refused:`.
- Maps.roc gets `expect`s in JsToWasm.roc's `roc test`.
- wasm/identity.shale holds every existing module byte-identical.

| Slice | Builds | Its tests |
|---|---|---|
| **1** | **First, the PassReset fix** (section 3: an exhaustive `reset_view`, Map pointers, the `Collector` view). Then `Map<string, number type>`: fields and kinds, `new`, `set` (chaining), `get` with its trap, `has`, `.size`, entries walks with the `walks` count. Maps.roc with `new`, `find_text`, `slot_text`, `next`, `grow_text`, `hash_text`. No frees. | `map-loop-kept` (the refused loop, held to node); `map-counts` (city's stage 6, in insertion order, a re-set keeping its place, a chained set); `map-growth` (1,000 keys over 8 to 2,048 buckets; 2-, 3- and 4-byte characters; equal keys made apart); traps/`map-get-missing`; refused/`map-printed`, `map-of-items` (`new Map(v)`), `map-entry-third` (`ItemOf(2)`), `map-entry-default` |
| **2** | Integer keys (`_whole`) and Sets: `add`, `has`, `delete` with the backward shift and tombstone, compaction at growth, `for (const x of s)`, `keys()`, `values()` | `set-basics`; `map-delete-order` (re-add goes last, walks skip tombstones, `.size` follows, a `break` out of a walk then a growth); integer keys at -0, ±2^53 - 1 and negatives; wasm/pages.shale: 1,000 keys deleted and re-added 1,000 times stay within a few pages |
| **3** | Values of every kind, `get(k).f += v`, `get(k).push(x)`, Maps in records and through calls, `take`, `new Set(xs)` | `map-records` (city's `byDistrict` and `streets`), `map-in-record` (city's `Walks`), traps/`map-take-missing`. This unblocks every Map use in city |
| **4** | Frees: the `Collection` site, kept receivers, `is_owned`, O2 excluded, `Maps.owned_freed_instructions` | wasm/pages.shale: 2,000 calls each making and dropping a Map of 1,000 keys take a few pages; x86's executables byte-identical; the Facts goldens' new site lines reviewed |
| **5** (as measured) | A PassReset allow-list for Map reads; a fused `has`/`get` if D5 asks for it | pages and the race's counts |

After slice 3, no Map or Set use in city refuses. The remaining blockers are other features: closures such as `connect`, `sort` with comparators, string methods, and `console.log` of an array. The untyped `done` needs D4 settled first.

## 7. Fairness with Roc on wasm

### Roc's Dict at the pin (read 2026-12-09)

**The source read is the pin's.** `roc-version` is `0.1.0_RC1`, which is commit 15177e9 (quality_assurance/check_native_host_matches_roc_glue.shale, `RELEASE_COMMITS`). Its source tree is the box's `tools:roc-15177e9`; this section reads its src/build/roc/Builtin.roc (Dict at line 6131, the `dict_*` helpers at lines 23933-24363) and src/builtins/hash.zig. The earlier draft read `repos:roc` (d6312ed7c4, 2026-09-16), which is not the pin. Its Dict helpers are the same in every constant and step listed below; its hash.zig differs only in how short inputs are framed, with the same result.

**The value.** `Dict(k, v) :: [HashMap({ entries : List((k, v)), buckets : List({ dist_and_fingerprint : U32, entry_index : U32 }), max_entries_before_grow : U64, shifts : U8 })]`. `Set(item)` is `Dict(item, {})`, so a Set's entry is its key alone.

**The constants.**

| Name | Value | Meaning |
|---|---|---|
| `dict_dist_inc` | 256 | one step of distance in a bucket's word |
| `dict_fingerprint_mask` | 255 | the word's low byte is the fingerprint |
| `dict_initial_shifts` | 61 | 8 buckets |
| `dict_min_shifts` | 32 | at most 2^32 buckets |
| `dict_shifts_mask`, `dict_runtime_seed_bit` | 127, 128 | `shifts`' low 7 bits are the shift; its high bit says which seed built the buckets (below) |
| room | `bucket_count * 4 / 5`, integer division | 8 buckets hold 6, 16 hold 12, 32 hold 25, 64 hold 51 |

**The index.**

- A key's hash `h` gives its home bucket `h >> shift` (the top bits) and its first word `(h & 255) | 256`: distance 1, fingerprint the low byte. An empty bucket's word is 0.
- **Find** (`dict_find_from`) walks from home, adding 256 to the probe's word at each step, wrapping at the end. At a bucket whose word equals the probe's, it reads the entry's key and compares; a match is found, a mismatch walks on. It stops, missing, at the first bucket whose word is below the probe's (an empty bucket is 0, so it stops there too). The comparison is of the whole word, distance and fingerprint together, not of distances alone.
- **Insert** of a missing key takes the bucket where find stopped. If `len(entries) < room`, the entry is appended and the new bucket placed there; every bucket from that one up to the first empty bucket moves one place on, its distance plus 1 (`dict_place_and_shift_up`). A key already present has its pair replaced in place, so its order is kept.
- **Growth** comes on the insert of a missing key when `len(entries) == room`: the smallest bucket count whose room holds `len + 1` (in effect, double), new buckets, and every entry's key **rehashed** into them in entry order (`dict_fill_buckets_from_entries`, the same placement as insert). Then the key is found again in the grown index before it is placed, so a growing insert hashes its key twice. The entries list is reserved to the new room (`List.reserve`).
- **The first insert.** `Dict.empty()` has no buckets and room 0, so the first insert grows to 8 buckets and room 6.
- **Remove** (`dict_remove_bucket_data`) shifts the following buckets back one place while their distance is 2 or more (word at least 512), each word minus 256, and empties the last. It then **swap-removes**: the last entry moves into the removed entry's place, its key is hashed again, and the index is scanned from that key's home for the bucket naming the last entry, which is changed to name the hole. So a remove can cost a second hash, and it changes the walk order of what remains.

**The hash** (src/builtins/hash.zig): wyhash, with 64-bit multiplies folded to 64 bits from their 128-bit product (`mum`), over the primes `0xa0761d6478bd642f`, `0xe7037ed1a0b428db`, `0x8ebc6af09c88c6e3`, `0x589965cc75374cc3`, `0x1d8e4e27c47d124f`. A key's hash is `hasher_finish(to_hash(key, hasher_start(seed)))`, two wyhash passes:

1. **A string key** (the lowlevel `hasher_write_str`, Zig's `hasher_write_bytes`): wyhash, seeded, of one domain byte `0x10`, the byte count as a little-endian `u64`, then the UTF-8 bytes. It reads 32 bytes a round, then the rest by its length (cases 0 to 31).
2. **An `I64` key** (the lowlevel `hasher_write_i64`, Zig's `hasher_write_u64`): the same, with domain byte `0x0a` and the 8 little-endian bytes (17 bytes in all).
3. **The finish** (`hasher_finish`): wyhash, seeded with step 1's or 2's result, of the domain byte `0xff` and a zero `u64` (9 bytes).

**The seed.** `dict_pseudo_seed` is the address of a builtin function with bit 63 set. On wasm it is constant for a build (a table index). `shifts`' high bit selects it (1) or seed 0 (a compile-time constant Dict); an insert into a seed-0 Dict rebuilds its buckets with the runtime seed first. Every insert of a missing key reads the seed once to check the bit (`dict_prepare_for_insert`).

**On wasm,** Roc's backend calls these Zig builtins compiled to wasm (WasmCodeGen.zig `emitHasherLowLevel`), so each hash is two calls, and `mum`'s 128-bit product is built from 64-bit multiplies, since wasm has no wide multiply.

**What the earlier draft had wrong:**

- It took the probe's stop to be "a bucket whose distance is below the probe's own"; it is a bucket whose whole word is below the probe's.
- It described insertion as robin-hood swapping; Roc places the new bucket and shifts the run after it up to the next empty bucket. The resulting index is the same; the code to copy is the shift.
- Its integer hash (multiply by 2^64/φ, take the top bits) is js-x86's, not Roc's. Roc hashes an `I64` with the same two wyhash passes as a string.
- It did not say that growth and remove each hash a key a second time, or that the first insert grows from no buckets.
- It called the hash "the host's seeded `hasher_finish`"; it is a builtin (hash.zig), not the host's, and the seed is fixed per build on wasm.

**What D1 and D3 become.** D1 (the robin-hood index) holds as written: the layout, the constants and the probe are Roc's. D3 is decided as Roc's hash exactly: wyhash with its framing and both passes, since a single pass of the same rounds would hash cheaper than Roc does.

**What fairness requires:**

1. **The same layout and probe sequence** (D1). The tombstone on delete is the one forced difference, since JavaScript keeps the order. City deletes once, from a Set it never walks.
2. **The same number of lookups** (D5).
3. **Values.** Roc keeps a `DistrictCount` by value and builds a new one per update; kava keeps a reference updated in place. The JS's meaning forces this, and the README already lists it.
4. **Hash cost per operation.** Neither side caches a string's hash, and both run Roc's two-pass wyhash (D3).
5. **The same run.** `node wasm/host.mjs <module> ROUNDS SIZE` for both (benchmark_races/city/README.md, "The wasm contestants").

## 8. What is shared with js-x86, and what can't be

| | Shared | Why or why not |
|---|---|---|
| Boxing's collection tag 0xFFFE | yes | one fact in x86/roc/Boxing.roc |
| Entries in insertion order, 16 bytes; delete by tombstone | in idea | x86's `gone_bits` fits a `Value`; wasm's tombstones are per key kind |
| The index | no | x86's is linear-probe slots built lazily, with a linear search below 8 entries (`Collections.threshold`); wasm's follows D1 |
| The string's cached hash word | no | wasm's string has no third word |
| `canonical_key` (-0, NaN) | not needed | typed keys are strings or integers |
| Dispatch by number (`runtime_collection_method`), the tag guards | not needed | the kind is known, so every call is direct |
| An entry array per walk step | avoided | the `MapEntry` kind |
| Old blocks left for the collector | can't | wasm frees at growth and at return |
| The heap kind codes | no | wasm-side, as Arrays.roc's 16 and 17 are |
| Escapes' `Collection` site | yes | one home for escape facts; js-x86's executables unchanged, its facts dump gains lines |
| The instructions | no | x86 statements against `List(Wasm.Instruction)` |

## Unverified, for the first lane to check

- The bytecode of a destructured `for ... of` head over a Map.
- Whether `concat`'s strings keep their zero padding. The hash masks by the byte count regardless.
- That LowerStack's conversions bring a walk's `Integer` key into every typed local it reaches.
- That `reset_actions`' edges cover every exit a `walks` decrement needs (labelled `continue` to an outer loop among them).
- City's per-day Map memory before slice 4 (a rough count, not measured).

## Decisions for the maintainer

**D1. The index's layout.**
- (a) The checkout's Roc layout: robin hood with fingerprints, 4/5 full.
- (b) js-x86's: linear-probe slots built lazily, with a linear search below 8 entries.

*Lean (a).* Confirmed against 15177e9 on 2026-12-09 (section 7).

**D2. Delete.**
- (a) Tombstones, with compaction gated by the `walks` count. JavaScript's order is kept.
- (b) Swap-remove: walks after a delete differ from node.

*Lean (a).*

**D3. The string hash.**
- (a) FNV-1a a byte at a time, js-x86's `runtime_text_hash`.
- (b) Roc's own: wyhash with Roc's framing (section 7). The first pass, seeded, hashes the domain byte `0x10`, the byte count as a little-endian `u64`, then the UTF-8 bytes; the finish pass hashes `0xff` and a zero `u64`, seeded with the first's result.

**Decided 2026-12-09: (b).** It is the hash both backends share, so each side pays what Roc pays per key. It lives in one module that wasm and x86 both import (lane M2), and x86 moves off FNV-1a in its own measured lane.

**D4. City's untyped `const done = new Set()`.**
- (a) Type it in the port (`Set<string>`). One line, the JS unchanged, and js-to-wasm's rule that an unproved name is refused with "type it" stays.
- (b) A `Pending` key settled by its `add`s, as an empty `[]` gets.

*Lean (a).*

**D5. Lookup counts against Roc.** city.kava (and city.js) asks `has`, then `get`, then `set` for `sectors`, `byDistrict` and `counts`; city.roc does `get` and `insert`. In Dijkstra, city.kava asks `streets.has(nearest)` and then `get` (city.kava:325-326), where CityRace.roc does one `get` (line 452).
- (a) Change CityRace.roc to match every one of these, `contains` then `value_at`, as the README's precedent did for the clerk stage.
- (b) Change city.kava and city.js to one lookup. It can't be done: `get` of a missing key traps, and there is no get-or-default.
- (c) Fuse `has` then `get` in the lowering.

*Lean (a).* **CityRace.roc is also js-x86's opponent** (city.roc), so the x86 city standings (RACES.md, the memory's standings file) must be rerun after the change. (c) can come later as an optimisation Roc would face too.

**D6. Freeing.**
- (a) Leak through slices 1 to 3, then rule O1 through Escapes' `Collection` site, with arguments kept `PassedToUnknown`, O2 excluded, and js-x86's executables held byte-identical.
- (b) A wasm-only rule.
- (c) Never free.

*Lean (a).*

**D7. Routine placement.**
- (a) After Printing's and Arguments.roc's routines, only when used, so existing modules stay byte-identical.
- (b) Fixed places with stubs, so every heap module changes.

*Lean (a)*, Arguments.roc's precedent.
