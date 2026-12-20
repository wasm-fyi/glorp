const std = @import("std");
const workload = @import("workload.zig");

// 4 MiB deterministic static scratch arena (reset cleanly on every benchmark() call)
var g_arena: [4 * 1024 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    return workload.runWorkload(fba.allocator()) catch unreachable;
}
