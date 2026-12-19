const std = @import("std");
const noise3d = @import("noise3d.zig");
const raymarcher = @import("raymarcher.zig");

var g_arena_buf: [1024 * 1024]u8 align(16) = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const lut_hash = noise3d.buildAndUploadCloudLuts(alloc) catch return 0;

    var hasher = std.crypto.hash.Blake3.init(.{});
    hasher.update(std.mem.asBytes(&lut_hash));

    for (0..2) |frame| {
        const res = raymarcher.raymarchCloudscape(72, 48, frame);
        var words: [5]u64 = .{
            res.digest,
            res.primary_steps,
            res.shadow_steps,
            res.nonempty_samples,
            res.avg_transmittance_q,
        };
        hasher.update(std.mem.sliceAsBytes(&words));
    }

    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.mem.readInt(u64, out[0..8], .little);
}
