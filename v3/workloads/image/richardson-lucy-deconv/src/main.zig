const std = @import("std");
const deconv = @import("deconv.zig");

var arena_buf: [2 * 1024 * 1024]u8 align(32) = undefined;

fn fnv1aU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const metrics = deconv.runDampedRichardsonLucy(fba.allocator(), 10) catch return 0;

    var h: u64 = 14695981039346656037;
    h = fnv1aU64(h, metrics.checksum);
    h = fnv1aU64(h, @as(u32, @bitCast(metrics.blurred_mse)));
    h = fnv1aU64(h, @as(u32, @bitCast(metrics.restored_mse)));
    h = fnv1aU64(h, @as(u32, @bitCast(metrics.total_flux)));
    if (metrics.restored_mse < metrics.blurred_mse) {
        h = fnv1aU64(h, 0x1111_2222_3333_4444);
    }
    return h;
}
