const std = @import("std");
const scene = @import("scene.zig");
const arcs = @import("arcs.zig");
const taubin = @import("taubin.zig");

const IMG_W: usize = 96;
const IMG_H: usize = 96;

var g_arena: [2 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

export fn benchmark() u64 {
    var checksum: u64 = 0xcbf29ce484222325;

    for (0..2) |frame_idx| {
        var fba = std.heap.FixedBufferAllocator.init(&g_arena);
        const alloc = fba.allocator();

        const img = scene.renderIndustrialTarget(alloc, IMG_W, IMG_H, @intCast(frame_idx)) catch unreachable;
        const arc_res = arcs.extractDirectionalArcs(alloc, img, IMG_W, IMG_H) catch unreachable;
        const ellipses = taubin.detectEllipsesFromArcs(alloc, arc_res) catch unreachable;

        checksum = fnvMix(checksum, arc_res.arcs.len);
        checksum = fnvMix(checksum, arc_res.points.len);
        checksum = fnvMix(checksum, ellipses.len);

        var hasher = std.hash.Wyhash.init(0xE11A_5E00 +% @as(u64, frame_idx));
        for (ellipses) |e| {
            const qcx: i32 = @intFromFloat(std.math.round(e.cx * 16.0));
            const qcy: i32 = @intFromFloat(std.math.round(e.cy * 16.0));
            const qrx: i32 = @intFromFloat(std.math.round(e.rx * 16.0));
            const qry: i32 = @intFromFloat(std.math.round(e.ry * 16.0));
            const qth: i32 = @intFromFloat(std.math.round(e.theta * 100.0));
            const qrms: u32 = @intFromFloat(std.math.clamp(std.math.round(e.sampson_rms * 100.0), 0.0, 10000.0));

            const buf = [_]u32{
                @bitCast(qcx),
                @bitCast(qcy),
                @bitCast(qrx),
                @bitCast(qry),
                @bitCast(qth),
                e.inliers,
                qrms,
            };
            hasher.update(std.mem.asBytes(&buf));
        }
        checksum = fnvMix(checksum, hasher.final());
    }

    return checksum;
}
