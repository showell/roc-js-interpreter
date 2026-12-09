/*
 * native/platform/string_routines.c: memcpy, memmove, memset, memcmp, bcmp
 * and strlen for a release build, linked after the app's archive (the
 * prelude's native_link). Never glibc's: its copies pick a variant by the
 * CPU (IFUNC), and a count or a timing must not follow the CPU
 * (native/README.md, "Counted runs").
 *
 * A dev build's archive exports Roc's own copies of these six, weak, so
 * nothing here is used: the linker keeps the first weak definition it
 * meets, and the archive comes first. A release build's archive (`roc build
 * --opt=speed`) makes its copies local to itself, so host.c's calls and
 * glibc's own would go to glibc's; these, weak too, take them instead.
 *
 * Compiled with -fno-builtin (native_routines_cflags), so clang can't turn
 * a loop below into a call of the routine it is.
 */
#include <stddef.h>
#include <stdint.h>

#define WEAK __attribute__((weak))

WEAK void *memcpy(void *restrict to, const void *restrict from, size_t length) {
    uint8_t *t = to;
    const uint8_t *f = from;
    for (size_t i = 0; i < length; i++) t[i] = f[i];
    return to;
}

WEAK void *memmove(void *to, const void *from, size_t length) {
    uint8_t *t = to;
    const uint8_t *f = from;
    if (t < f) {
        for (size_t i = 0; i < length; i++) t[i] = f[i];
    } else {
        for (size_t i = length; i != 0; i--) t[i - 1] = f[i - 1];
    }
    return to;
}

WEAK void *memset(void *to, int byte, size_t length) {
    uint8_t *t = to;
    for (size_t i = 0; i < length; i++) t[i] = (uint8_t)byte;
    return to;
}

WEAK int memcmp(const void *a, const void *b, size_t length) {
    const uint8_t *x = a;
    const uint8_t *y = b;
    for (size_t i = 0; i < length; i++) {
        if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
    }
    return 0;
}

/* memcmp asked only whether two runs are equal: LLVM calls bcmp for that. */
WEAK int bcmp(const void *a, const void *b, size_t length) { return memcmp(a, b, length); }

WEAK size_t strlen(const char *text) {
    size_t n = 0;
    while (text[n] != 0) n++;
    return n;
}
