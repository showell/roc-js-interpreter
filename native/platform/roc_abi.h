/*
 * native/platform/roc_abi.h: the two Roc layouts that cross the native
 * platform's seam, for host.c. They are held to what `roc glue` makes of
 * main.roc (RC1's Zig glue spec), field by field, by
 * quality_assurance/check_native_host_matches_roc_glue.shale, never by hand: native/glue/layout.c prints these
 * structs' sizes and offsets, a Zig program prints glue's, and the two must
 * match.
 */
#ifndef ROC_ABI_H
#define ROC_ABI_H

#include <stddef.h>
#include <stdint.h>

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

#endif
