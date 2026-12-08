//! native/glue/layout.zig: the sizes and field offsets of the layouts `roc
//! glue` makes of native/platform/main.roc, one per line, in the form
//! layout.c prints host.c's. quality_assurance/check_native_host_matches_roc_glue.shale writes glue's
//! roc_platform_abi.zig beside a copy of this file and runs it; it is a
//! test's reference, never part of a build.
const std = @import("std");
const abi = @import("roc_platform_abi.zig");

pub fn main() void {
    const Bytes = abi.RocListWith(u8, false);
    const Args = abi.RocList(Bytes);
    std.debug.print("Str size {d}\n", .{@sizeOf(abi.RocStr)});
    std.debug.print("Str bytes {d}\n", .{@offsetOf(abi.RocStr, "bytes")});
    std.debug.print("Str capacity_or_alloc_ptr {d}\n", .{@offsetOf(abi.RocStr, "capacity_or_alloc_ptr")});
    std.debug.print("Str length {d}\n", .{@offsetOf(abi.RocStr, "length")});
    inline for (.{ Bytes, Args }) |L| {
        if (@sizeOf(L) != @sizeOf(Bytes) or @offsetOf(L, "length") != @offsetOf(Bytes, "length")) @compileError("List(U8) and List(List(U8)) differ in layout");
    }
    std.debug.print("List size {d}\n", .{@sizeOf(Bytes)});
    std.debug.print("List elements {d}\n", .{@offsetOf(Bytes, "elements_ptr")});
    std.debug.print("List length {d}\n", .{@offsetOf(Bytes, "length")});
    std.debug.print("List capacity_or_alloc_ptr {d}\n", .{@offsetOf(Bytes, "capacity_or_alloc_ptr")});
}
