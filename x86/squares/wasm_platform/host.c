// host.c: the squares race's wasm host, the door onto the Roc race
// (../race_wasm.roc on main.roc), and the memory and crash functions.
//
// x86/squares.shale compiles it with clang (--target=wasm32-unknown-unknown)
// to an object, wasm_platform/targets/wasm32/host.wasm, and Roc links that
// with the app. The module is a WASI command, as js-to-wasm's are, so
// wasm/host.mjs runs both contestants one way: node's WASI calls `_start`,
// which reads the race's four numbers from the module's arguments, calls the
// Roc once, and writes its line to stdout with `fd_write`. Its only imports
// are WASI's.
//
// Memory is a free list per power of two, from 16 bytes up, so what Roc
// frees is reused. Each block keeps its size class in the 16 bytes before
// what Roc is given, for `roc_dealloc` and `roc_realloc`; a freed block goes
// back on its class's list. New blocks are carved from the end of the heap,
// which grows by memory.grow as it needs. It is a copy of
// js/wasm/platform/host.c's allocator, its twin: a fix to one is a fix to
// look at in the other.

#include <stddef.h>
#include <stdint.h>

// Roc's `List(U8)`: its bytes, how many, and its capacity.
typedef struct {
    unsigned char *bytes;
    size_t length;
    size_t capacity_or_alloc_ptr;
} RocBytes;

RocBytes roc_race(uint64_t maps, uint64_t size, uint64_t density, uint64_t seed);

// ---- WASI (preview 1) -------------------------------------------------------

typedef struct {
    const unsigned char *buf;
    size_t len;
} Iovec;

__attribute__((import_module("wasi_snapshot_preview1"), import_name("args_sizes_get")))
uint32_t args_sizes_get(uint32_t *count, uint32_t *bytes);
__attribute__((import_module("wasi_snapshot_preview1"), import_name("args_get")))
uint32_t args_get(unsigned char **argv, unsigned char *buf);
__attribute__((import_module("wasi_snapshot_preview1"), import_name("fd_write")))
uint32_t fd_write(uint32_t fd, const Iovec *iovs, size_t count, size_t *written);
__attribute__((import_module("wasi_snapshot_preview1"), import_name("proc_exit")))
_Noreturn void proc_exit(uint32_t code);

static void write_all(uint32_t fd, const unsigned char *bytes, size_t len) {
    while (len > 0) {
        Iovec iov = {bytes, len};
        size_t written = 0;
        if (fd_write(fd, &iov, 1, &written) != 0 || written == 0) proc_exit(1);
        bytes += written;
        len -= written;
    }
}

static const char USAGE[] = "usage: race_wasm MAPS SIZE DENSITY SEED, each a number\n";

static _Noreturn void usage(void) {
    write_all(2, (const unsigned char *)USAGE, sizeof USAGE - 1);
    proc_exit(2);
}

// A whole number in decimal, or the usage line.
static uint64_t number(const unsigned char *word) {
    if (*word == 0) usage();
    uint64_t n = 0;
    for (; *word; word++) {
        if (*word < '0' || *word > '9') usage();
        uint64_t digit = (uint64_t)(*word - '0');
        if (n > (UINT64_MAX - digit) / 10) usage();
        n = n * 10 + digit;
    }
    return n;
}

#define MAX_ARGS 8
#define ARG_BYTES 512

// The arguments are the module's path, then MAPS SIZE DENSITY SEED.
void _start(void) {
    static unsigned char *argv[MAX_ARGS];
    static unsigned char buf[ARG_BYTES];
    uint32_t count = 0;
    uint32_t bytes = 0;
    if (args_sizes_get(&count, &bytes) != 0 || count != 5 || bytes > ARG_BYTES) usage();
    if (args_get(argv, buf) != 0) usage();
    RocBytes line = roc_race(number(argv[1]), number(argv[2]), number(argv[3]), number(argv[4]));
    write_all(1, line.bytes, line.length);
}

// ---- memory and crashes -----------------------------------------------------

#define HEADER 16
#define CLASSES 32
#define PAGE 65536

extern unsigned char __heap_base;

static size_t top = 0;
static size_t limit = 0;
static void *free_list[CLASSES];

// The smallest class whose blocks hold `total` bytes: 1 << class. A size
// past the largest class traps.
static int class_of(size_t len) {
    if (len > ((size_t)1 << (CLASSES - 1)) - HEADER) __builtin_trap();
    size_t total = HEADER + len;
    int c = 4;
    while (((size_t)1 << c) < total) c++;
    return c;
}

// `bytes` fresh bytes from the end of the heap, grown as it needs.
static void *carve(size_t bytes) {
    if (top == 0) {
        top = ((size_t)&__heap_base + 15) & ~(size_t)15;
        limit = __builtin_wasm_memory_size(0) * PAGE;
    }
    while (bytes > limit - top) {
        size_t pages = (top + bytes - limit + PAGE - 1) / PAGE;
        if (__builtin_wasm_memory_grow(0, pages) == (size_t)-1) __builtin_trap();
        limit += pages * PAGE;
    }
    void *p = (void *)top;
    top += bytes;
    return p;
}

static unsigned char *allocate(size_t len, size_t alignment) {
    if (alignment > HEADER) __builtin_trap();
    int c = class_of(len);
    size_t *block = free_list[c];
    if (block) free_list[c] = *(void **)block;
    else block = carve((size_t)1 << c);
    block[0] = (size_t)c;
    return (unsigned char *)block + HEADER;
}

static void release(void *ptr) {
    size_t *block = (size_t *)((unsigned char *)ptr - HEADER);
    int c = (int)block[0];
    *(void **)block = free_list[c];
    free_list[c] = block;
}

void *roc_alloc(size_t len, size_t alignment) {
    return allocate(len, alignment);
}

// A block that already holds `len` bytes is kept as it is.
void *roc_realloc(void *ptr, size_t len, size_t alignment) {
    size_t *block = (size_t *)((unsigned char *)ptr - HEADER);
    size_t was = ((size_t)1 << block[0]) - HEADER;
    if (len <= was) return ptr;
    unsigned char *fresh = allocate(len, alignment);
    __builtin_memcpy(fresh, ptr, was);
    release(ptr);
    return fresh;
}

void roc_dealloc(void *ptr, size_t alignment) {
    (void)alignment;
    release(ptr);
}

// A Roc crash (a read off the map) says what the Roc said on stderr and
// traps, so node exits non-zero, as js-to-wasm's module traps there.
void roc_crashed(const unsigned char *bytes, size_t len) {
    write_all(2, bytes, len);
    write_all(2, (const unsigned char *)"\n", 1);
    __builtin_trap();
}

void roc_dbg(const unsigned char *bytes, size_t len) {
    (void)bytes;
    (void)len;
}

void roc_expect_failed(const unsigned char *bytes, size_t len) {
    (void)bytes;
    (void)len;
}
