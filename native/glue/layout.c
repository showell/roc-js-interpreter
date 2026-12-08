/*
 * native/glue/layout.c: the sizes and field offsets of host.c's Roc layouts
 * (native/platform/roc_abi.h), one per line, in the form layout.zig prints
 * glue's; quality_assurance/check_native_host_matches_roc_glue.shale holds the two outputs equal.
 */
#include <stdio.h>

#include "../platform/roc_abi.h"

int main(void) {
    printf("Str size %zu\n", sizeof(RocStr));
    printf("Str bytes %zu\n", offsetof(RocStr, bytes));
    printf("Str capacity_or_alloc_ptr %zu\n", offsetof(RocStr, capacity_or_alloc_ptr));
    printf("Str length %zu\n", offsetof(RocStr, length));
    printf("List size %zu\n", sizeof(RocList));
    printf("List elements %zu\n", offsetof(RocList, elements));
    printf("List length %zu\n", offsetof(RocList, length));
    printf("List capacity_or_alloc_ptr %zu\n", offsetof(RocList, capacity_or_alloc_ptr));
    return 0;
}
