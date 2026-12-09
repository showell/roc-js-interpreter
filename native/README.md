# The native platform

kava, KavaDrafts, js-x86 and js-to-wasm are built on `native/platform/`. It
is Roc's default platform (the one the compiler gives an app whose header
names no platform), redone with a host of our own, `platform/host.c`, for
one reason: memory.

## Why

RC1's default platform has its runtime compiled into the `roc` binary. That
runtime takes memory from `brk` alone, 64 KiB at a time, in power-of-two
size classes, and when `brk` can't grow it crashes "out of memory". It
never falls back to `mmap`. Natively that's fine. Under valgrind, a program
gets a brk segment of at most 8 MiB, and no valgrind option raises it. So a
compiler counted under valgrind crashed once its heap passed 8 MiB, though it
ran natively: kava's `methods` kernel at n = 160 (about 8 MB of heap) did.
Each build also wastes between 0 and 64 KiB of the 8 MiB, rounding its brk
base, so a kernel near the limit passed on one build and failed on the next.
RC2's default platform fails the same way.

The host takes memory from glibc's `malloc` instead. When `brk` fails,
glibc maps memory, and it maps big blocks anyway.

## The host

`host.c` is linked statically against glibc (the prelude's `native_link`).

- **The allocator:**
  - `roc_alloc` is `malloc` and `roc_dealloc` is `free`.
  - `roc_realloc` is `malloc`, the archive's own `memcpy`, then `free`.
    glibc's `realloc` copies through a variant picked by the CPU (IFUNC),
    and a count must not follow the CPU. Roc asks realloc only to grow and
    tells no old length; `malloc_usable_size` is at least it.
  - An alignment past 16 (glibc's) crashes, named.
  - A failed `malloc` crashes "out of memory", as the default does.
- **The rest is the default platform's, word for word:**
  - the crash text;
  - `[dbg] `;
  - `Expect failed: `, after which an exit of 0 becomes 1;
  - the six signals on an alternate stack, with RC1's stack-overflow
    classifier: a SIGSEGV within 16 MiB of the interrupted stack pointer is
    an overflow, and any other is "a segmentation fault at address";
  - argv[0] dropped;
  - each argument's bytes made valid UTF-8 as RC1's `roc_args` makes them,
    each byte that starts no valid sequence replaced by U+FFFD.
    `Str.from_utf8_lossy` doesn't do this: it replaces a bad sequence's
    longest valid prefix once, so the host replaces the bytes and the
    platform takes them with `Str.from_utf8`.

## The seam

- **Three layouts cross it, and no record does:**
  - the arguments, as `List(List(U8))`, from the host to Roc;
  - `Echo.write!`'s `Str`, from Roc to the host;
  - the exit status, an `I8`.
- **The structs are held to glue, not by hand.** host.c mirrors Str and List
  in `platform/roc_abi.h`, as two structs: their field orders differ.
  `quality_assurance/check_native_host_matches_roc_glue.shale` holds both to what `roc glue` (RC1's Zig spec)
  makes of `platform/main.roc`: each size and field offset, the two
  functions' declarations, and that `Echo.write!` owns its Str.
- **The hosted function releases its argument.** A small Str has no
  allocation. A literal's refcount is 0 and is never touched. A seamless
  slice names its allocation's data pointer. Otherwise the Str is freed when
  its refcount is 1, and decremented when it's higher.

## Where the two differ

- **Out of memory under an address-space limit.** The native host prints
  the crash text "out of memory" and exits 1. RC1's default platform dies of
  a bare SIGSEGV with no message (exit 139), so there is nothing to match.
  `quality_assurance/check_native_platform_parity.shale` holds those two cases on the native platform
  alone.
- **A release build's crash.** The default platform prints a Backtrace of
  Roc procedures after a crash's text when the build emits the table it
  reads; the dev backend emits none, so a dev build prints none on either
  platform. A release build on the native platform prints no Backtrace (the
  scripts build these apps dev, but for benchmark_races/run_build_race.shale's release build
  of js-x86).
- **Memory.** glibc's malloc keeps less than RC1's power-of-two classes:
  kava's checked mode of methods, natively, peaked at 11,580 kB at n = 160
  (14,080 kB on the default platform) and 16,088 kB at n = 320 (20,736 kB),
  its output byte for byte the same.

## Counted runs

A valgrind count depends on the environment, on either platform:

- **Its size.** It moves the stack, and so the alignment of argv's strings
  and the cost of every scan over them. On the default platform, one 60-byte
  variable moved kava's count on a small program from 107,341,628 to
  107,348,469.
- **Its content, for a static glibc.** Start-up reads `GLIBC_TUNABLES` and
  `MALLOC_*`, and picks its string functions' variants by the CPU's
  features.

- **Its working folder.** valgrind keeps the folder's path where it moves
  the program's start: a folder 12 bytes longer moved kava's empty run by
  17 to 68 instructions, on both platforms.

So every counted run goes through the prelude's `counted_argv`: `env -i -C`
with one constant folder as both the working folder and `TMPDIR` (the same
path from every checkout, which valgrind needs), `GLIBC_TUNABLES` pinned to
the SSE2 baseline, and nothing else.
`quality_assurance/check_scaling_scripts_count_with_valgrind.shale` holds the scaling scripts to it. Measured on
kava's checked mode of `kava/tests/appends.kava`:

- **Two outer environments:** one with `A=1`, one with `A=1` plus a
  500-byte variable and `MALLOC_PERTURB_=85`. Both gave the same count
  through the pin, 107,765,620.
- **Two CPU-feature settings,** with FSRM and BMI2 turned off and on and the
  environment the same length. Under the pinned baseline, the count less
  start-up was the same, 106,908,575. Without the baseline it was 14
  instructions off. A per-function diff puts every CPU-dependent function in
  glibc's start-up (tunables, string functions), which every scaling script
  subtracts. After start-up, nothing glibc runs picks a variant by the CPU.
- **Two checkouts,** whose paths differ in length (40 and 52 bytes), gave
  the same counts for the same kava on the `calls` kernel: start-up 866,082
  and 66,080,614, 117,831,934, 222,056,615 and 430,195,447 less start-up.
  Before the working folder was pinned, they differed by 89 to 391
  instructions a count.

valgrind's own synthetic CPUID on another machine is an input only a second
machine can test. memcheck and massif can't see a static glibc's `malloc`;
the counting host (below) counts allocations instead.

## The link

The prelude's `native_link` compiles host.c and links it with the app's
archive, and checks the result:

- no linker warning;
- an RW stack (`-z noexecstack`);
- static, with no interpreter;
- `memcpy`, `memmove`, `memset`, `memcmp`, `bcmp` and `strlen` the
  platform's own, weak, never glibc's. A dev build's archive exports Roc's
  copies, and they win, since the archive comes first in the link. A
  release build's archive (`--opt=speed`) keeps its copies local to itself,
  so `platform/string_routines.c`, linked after the archive, gives the
  copies that host.c's calls and glibc's own take;
- host.o's calls an allow-list (`native_host_needs`), so no `calloc` and
  no `realloc`.

No `-lm` is ever linked, so the archive's math stays its own.
`tools/roc_build.shale`'s key holds clang's and ld's versions, the flags and
the hash of every file the link opens (`native_linked_files`, held to a
traced link).

## Tests

- **`quality_assurance/check_native_platform_parity.shale`** builds `parity/Parity.roc` on both
  platforms, and holds each case's output and exit status equal, byte for
  byte. The cases cover:
  - arguments, including invalid UTF-8, empty ones and argc 0
    (`parity/argc0.c`);
  - crash, overflow and division by zero;
  - dbg, and a failed expect;
  - stack overflow and a stray SIGSEGV, natively and under valgrind;
  - the other five signals;
  - SIGPIPE and a full device;
  - exit codes.

  On the counting host (`-DROC_HOST_COUNT`), each Str kind echoed fifty
  times must free every allocation, and a planted leak
  (`-DROC_HOST_PLANT_ECHO_LEAK`) must show.
- **`quality_assurance/check_native_host_matches_roc_glue.shale`** holds the seam to glue. A planted swap of
  List's two last fields turns it red.
- **`kava/compile_scaling.shale`**'s stress check runs `methods` at n = 320,
  its heap well past 8 MiB, under valgrind.
