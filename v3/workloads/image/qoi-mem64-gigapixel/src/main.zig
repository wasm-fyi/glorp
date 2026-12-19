const std = @import("std");
const gp = @import("gigapixel_dir.zig");

var g_arena: [512 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    gp.slab_reset();
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    return gp.runGigapixelStream(fba.allocator()) catch 0xDEAD_FFFF_FFFF_FFFF;
}
