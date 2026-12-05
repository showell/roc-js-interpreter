/*
 * native/platform/host.c: the host of the native platform (main.roc beside
 * it), on which kava, KavaDrafts, js-x86 and js-to-wasm are built. It is
 * Roc's default platform, the one built into the compiler, redone in C for
 * one reason: memory. The default platform's runtime takes memory from brk
 * alone and crashes "out of memory" when brk can't grow, and valgrind gives
 * a program at most 8 MiB of brk, so a compiler counted under valgrind
 * crashed past 8 MiB though it ran natively. This host takes memory from
 * glibc's malloc, which maps memory when brk can't grow.
 *
 * Everything else is the default platform's, word for word, so a program
 * can't tell the two apart (native/README.md says what is held, and
 * tools/native_parity.shale holds it): the crash text, `dbg`'s and a failed
 * expect's, an expect's exit status, the stack-overflow and signal texts,
 * and argv[0] dropped from the arguments.
 *
 * The seam (native/README.md, "The seam"): Roc calls roc_main with the
 * arguments as List(List(U8)), each already valid UTF-8 (the platform makes
 * each a Str), and roc_echo_line with a Str it hands over: this host owns
 * the Str and releases it. roc glue's layouts hold the structs below
 * (native/seam.shale).
 *
 * Built with -DROC_HOST_COUNT, the host counts its allocations, frees and
 * reallocations and writes them to stderr when roc_main returns: the seam
 * test holds allocations to frees. -DROC_HOST_PLANT_ECHO_LEAK is that
 * test's plant, an echo that never releases its Str, which it must catch.
 * Neither is in a build of an app.
 */
#define _GNU_SOURCE
#include <malloc.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <ucontext.h>
#include <unistd.h>

/* A Roc Str: its bytes, then its capacity shifted left once (or, for a
 * seamless slice, the allocation's data pointer with bit 0 set), then its
 * length. A small Str holds its bytes in the struct itself: bit 7 of the
 * last byte set, the length in that byte's low 7 bits. */
typedef struct {
    uint8_t *bytes;
    size_t capacity_or_alloc_ptr;
    size_t length;
} RocStr;

/* A Roc List: its elements, its length, then its capacity shifted left once
 * (or, for a seamless slice, the allocation's data pointer with bit 0 set).
 * The field order differs from RocStr's, so they are two structs. */
typedef struct {
    uint8_t *elements;
    size_t length;
    size_t capacity_or_alloc_ptr;
} RocList;

/* Roc's refcount of a static literal: never decremented, never freed. */
#define REFCOUNT_STATIC_DATA 0

extern int8_t roc_main(RocList arguments);

#ifdef ROC_HOST_COUNT
static size_t counted_allocs, counted_frees, counted_reallocs;
#define COUNT(n) ((n) += 1)
#else
#define COUNT(n) ((void)0)
#endif

static int inline_expect_failed = 0;

/* Every byte to `fd`, stopping silently on an error, as the default does. */
static void write_all(int fd, const void *bytes, size_t length) {
    const uint8_t *p = bytes;
    while (length != 0) {
        ssize_t written = write(fd, p, length);
        if (written <= 0) return;
        p += written;
        length -= (size_t)written;
    }
}

static void write_text(int fd, const char *text) { write_all(fd, text, strlen(text)); }

/* `value` in decimal, as the default's formatUnsigned writes it. */
static void write_unsigned(int fd, uint64_t value) {
    char buf[20];
    size_t i = sizeof buf;
    do {
        buf[--i] = (char)('0' + value % 10);
        value /= 10;
    } while (value != 0);
    write_all(fd, buf + i, sizeof buf - i);
}

/* `value` as `0x` and lowercase hex, as the default's formatHex writes it. */
static void write_hex(int fd, uint64_t value) {
    char buf[18];
    size_t i = sizeof buf;
    if (value == 0) buf[--i] = '0';
    while (value != 0) {
        buf[--i] = "0123456789abcdef"[value & 0xf];
        value >>= 4;
    }
    buf[--i] = 'x';
    buf[--i] = '0';
    write_all(fd, buf + i, sizeof buf - i);
}

static _Noreturn void crash_with(const uint8_t *bytes, size_t length) {
    write_text(2, "Roc application crashed with this message:\n\n\t");
    write_all(2, bytes, length);
    write_text(2, "\n\n");
    _exit(1);
}

static _Noreturn void crash_text(const char *text) { crash_with((const uint8_t *)text, strlen(text)); }

/* glibc's malloc aligns to 16, and Roc asks for at most 16 (U128, Dec). */
static void check_alignment(size_t alignment) {
    if (alignment > 16) {
        write_text(2, "Roc application crashed with this message:\n\n\troc_alloc: an alignment of ");
        write_unsigned(2, alignment);
        write_text(2, ", past 16\n\n");
        _exit(1);
    }
}

/* Never NULL: a failed malloc crashes, as the default's roc_alloc does. */
void *roc_alloc(size_t length, size_t alignment) {
    COUNT(counted_allocs);
    check_alignment(alignment);
    void *p = malloc(length);
    if (p == NULL) crash_text("out of memory");
    return p;
}

/* A new block, the old one's bytes copied by the archive's own memcpy, the
 * old one freed. Not glibc's realloc: its copy picks a variant by the CPU
 * (IFUNC), and a count must not follow the CPU (native/README.md, "Counted
 * runs"). Roc tells no old length; malloc_usable_size is at least it. */
void *roc_realloc(void *old, size_t length, size_t alignment) {
    COUNT(counted_reallocs);
    check_alignment(alignment);
    void *p = malloc(length);
    if (p == NULL) crash_text("out of memory");
    size_t usable = malloc_usable_size(old);
    memcpy(p, old, usable < length ? usable : length);
    free(old);
    return p;
}

void roc_dealloc(void *p, size_t alignment) {
    (void)alignment;
    COUNT(counted_frees);
    free(p);
}

void roc_crashed(const uint8_t *bytes, size_t length) { crash_with(bytes, length); }

void roc_dbg(const uint8_t *bytes, size_t length) {
    write_text(2, "[dbg] ");
    write_all(2, bytes, length);
    write_text(2, "\n");
}

void roc_expect_failed(const uint8_t *bytes, size_t length) {
    inline_expect_failed = 1;
    write_text(2, "Expect failed: ");
    write_all(2, bytes, length);
    write_text(2, "\n");
}

/* Echo.line!: the Str's bytes to stdout, then the Str released, since a
 * hosted function owns its refcounted arguments (roc glue's rule). A small
 * Str has no allocation; a literal's refcount is REFCOUNT_STATIC_DATA and is
 * never touched; a seamless slice names its allocation's data pointer. */
void roc_echo_line(RocStr s) {
    uint8_t last = ((const uint8_t *)&s)[sizeof s - 1];
    if (last & 0x80) {
        write_all(1, &s, last & 0x7f);
        return;
    }
    write_all(1, s.bytes, s.length);
#ifdef ROC_HOST_PLANT_ECHO_LEAK
    return; /* the seam test's plant: a Str never released */
#endif
    uint8_t *data = (s.capacity_or_alloc_ptr & 1) ? (uint8_t *)(s.capacity_or_alloc_ptr & ~(size_t)1) : s.bytes;
    if (data == NULL) return;
    intptr_t *refcount = (intptr_t *)data - 1;
    if (*refcount == REFCOUNT_STATIC_DATA) return;
    if (*refcount == 1) {
        roc_dealloc(refcount, 8);
    } else {
        *refcount -= 1;
    }
}

/* Within this distance of the interrupted stack pointer a SIGSEGV is the
 * stack's overflow; past it, a stray access. RC1's classifyFault
 * (src/base/memory_fault.zig, stack_overflow_proximity), with no stack
 * bounds, as its Linux runtime calls it. */
#define STACK_OVERFLOW_PROXIMITY ((uintptr_t)16 * 1024 * 1024)

static void on_signal(int sig, siginfo_t *info, void *context) {
    if (sig == SIGSEGV) {
        uintptr_t fault = (uintptr_t)info->si_addr;
        int overflow = 0;
        if (context != NULL) {
            uintptr_t sp = (uintptr_t)((ucontext_t *)context)->uc_mcontext.gregs[REG_RSP];
            uintptr_t distance = fault >= sp ? fault - sp : sp - fault;
            overflow = distance <= STACK_OVERFLOW_PROXIMITY;
        }
        if (overflow) {
            write_text(2, "Roc application overflowed its stack memory\n\n");
        } else {
            write_text(2, "Roc process terminated by a segmentation fault at address ");
            write_hex(2, fault);
            write_text(2, "\n\n");
        }
    } else {
        write_text(2, "Roc process terminated by signal ");
        write_unsigned(2, (uint64_t)sig);
        write_text(2, "\n\n");
    }
    _exit(1);
}

#define SIGNAL_STACK_SIZE (64 * 1024)

/* The default's six signals, on a stack of their own so an overflowed stack
 * can still be reported. */
static void install_signal_handlers(void) {
    void *stack = mmap(NULL, SIGNAL_STACK_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_STACK, -1, 0);
    if (stack == MAP_FAILED) {
        write_text(2, "Roc runtime failed to allocate signal stack\n");
        _exit(1);
    }
    stack_t ss = {.ss_sp = stack, .ss_flags = 0, .ss_size = SIGNAL_STACK_SIZE};
    if (sigaltstack(&ss, NULL) != 0) {
        write_text(2, "Roc runtime failed to install signal stack\n");
        _exit(1);
    }
    static const int signals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP};
    for (size_t i = 0; i < sizeof signals / sizeof signals[0]; i++) {
        struct sigaction action;
        memset(&action, 0, sizeof action);
        action.sa_sigaction = on_signal;
        action.sa_flags = SA_SIGINFO | SA_ONSTACK;
        sigemptyset(&action.sa_mask);
        if (sigaction(signals[i], &action, NULL) != 0) {
            write_text(2, "Roc runtime failed to install signal handler\n");
            _exit(1);
        }
    }
}

/* The length of the valid UTF-8 sequence starting `s` (of `n` bytes), or 0
 * when it isn't one: Zig's utf8ByteSequenceLength then utf8Decode, as RC1's
 * default platform reads an argument (src/default_platform/roc_args.zig):
 * no stray continuation byte, no overlong form, no surrogate, nothing past
 * U+10FFFF, no sequence cut short. */
static size_t valid_sequence_length(const uint8_t *s, size_t n) {
    uint8_t b = s[0];
    size_t length;
    uint32_t value;
    if (b < 0x80) return 1;
    if ((b & 0xe0) == 0xc0) {
        length = 2;
        value = b & 0x1f;
    } else if ((b & 0xf0) == 0xe0) {
        length = 3;
        value = b & 0x0f;
    } else if ((b & 0xf8) == 0xf0) {
        length = 4;
        value = b & 0x07;
    } else {
        return 0;
    }
    if (length > n) return 0;
    for (size_t i = 1; i < length; i++) {
        if ((s[i] & 0xc0) != 0x80) return 0;
        value = (value << 6) | (s[i] & 0x3f);
    }
    if (length == 2 && value < 0x80) return 0;
    if (length == 3 && (value < 0x800 || (value >= 0xd800 && value <= 0xdfff))) return 0;
    if (length == 4 && (value < 0x10000 || value > 0x10ffff)) return 0;
    return length;
}

/* `arg` with each byte that starts no valid sequence written as U+FFFD, into
 * `out` when it isn't NULL; gives the length written. */
static size_t sanitized(const uint8_t *arg, size_t n, uint8_t *out) {
    static const uint8_t replacement[3] = {0xef, 0xbf, 0xbd};
    size_t written = 0;
    size_t i = 0;
    while (i < n) {
        size_t length = valid_sequence_length(arg + i, n - i);
        const uint8_t *from = arg + i;
        size_t count = length;
        if (length == 0) {
            from = replacement;
            count = 3;
            length = 1;
        }
        if (out != NULL) memcpy(out + written, from, count);
        written += count;
        i += length;
    }
    return written;
}

/* The arguments after argv[0] as List(List(U8)), each argument's bytes made
 * valid UTF-8 as the default platform makes them (sanitized, above): each a
 * list of its bytes (one refcount word before them), in a list whose
 * elements are refcounted, so two words before them: the element count,
 * then the refcount. */
static RocList arguments_of(int argc, char **argv) {
    RocList none = {NULL, 0, 0};
    if (argc <= 1) return none;
    size_t count = (size_t)argc - 1;
    uint8_t *outer = roc_alloc(2 * sizeof(size_t) + count * sizeof(RocList), 8);
    ((size_t *)outer)[0] = count;
    ((intptr_t *)outer)[1] = 1;
    RocList *items = (RocList *)(outer + 2 * sizeof(size_t));
    for (size_t i = 0; i < count; i++) {
        const uint8_t *arg = (const uint8_t *)argv[i + 1];
        size_t length = sanitized(arg, strlen((const char *)arg), NULL);
        if (length == 0) {
            items[i] = none;
            continue;
        }
        uint8_t *inner = roc_alloc(sizeof(intptr_t) + length, 8);
        ((intptr_t *)inner)[0] = 1;
        sanitized(arg, strlen((const char *)arg), inner + sizeof(intptr_t));
        items[i] = (RocList){inner + sizeof(intptr_t), length, length << 1};
    }
    return (RocList){(uint8_t *)items, count, count << 1};
}

int main(int argc, char **argv) {
    install_signal_handlers();
    int8_t status = roc_main(arguments_of(argc, argv));
#ifdef ROC_HOST_COUNT
    write_text(2, "roc host: allocs ");
    write_unsigned(2, counted_allocs);
    write_text(2, " frees ");
    write_unsigned(2, counted_frees);
    write_text(2, " reallocs ");
    write_unsigned(2, counted_reallocs);
    write_text(2, "\n");
#endif
    if (status == 0 && inline_expect_failed) _exit(1);
    _exit((uint8_t)status);
}
