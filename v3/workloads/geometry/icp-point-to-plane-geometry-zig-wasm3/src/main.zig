const std = @import("std");
const linalg = @import("linalg.zig");
const kd = @import("kdtree.zig");
const icp = @import("icp.zig");

const ARENA_SIZE: usize = 2 * 1024 * 1024;
var arena_buf: [ARENA_SIZE]u8 align(16) = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn quantizeVecHash(h_in: u64, v: linalg.Vec4, scale: f32) u64 {
    const vf: @Vector(4, f32) = .{
        @floatCast(v[0]),
        @floatCast(v[1]),
        @floatCast(v[2]),
        @floatCast(v[3]),
    };
    const scaled = vf * @as(@Vector(4, f32), @splat(scale));
    const qi: @Vector(4, i32) = @intFromFloat(scaled);
    const arr: [4]i32 = qi;
    var h = h_in;
    for (arr) |lane| {
        const u: u32 = @bitCast(lane);
        h = fnv1a64(h, u);
    }
    return h;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const twists = [_][6]f64{
        .{ 0.14, -0.11, 0.16, 0.12, -0.09, 0.08 },
        .{ -0.16, 0.13, -0.10, -0.10, 0.11, -0.07 },
        .{ 0.12, 0.15, -0.14, 0.08, 0.12, 0.10 },
    };

    var hash: u64 = 14695981039346656037;

    for (0..3) |case_idx| {
        const ref_cloud = icp.generateRefCloud(alloc, @intCast(case_idx), 22, 22) catch return 0xDEAD0001;
        const tree = kd.KdTree.build(alloc, ref_cloud) catch return 0xDEAD0002;
        const misalign = linalg.se3Exp(twists[case_idx]);
        const scan = icp.generateScanCloud(
            alloc,
            @intCast(case_idx),
            220,
            misalign,
            0x9E3779B97F4A7C15 +% @as(u64, @intCast(case_idx)) *% 997,
        ) catch return 0xDEAD0003;

        const res = icp.runPointToPlaneIcp(&tree, ref_cloud, scan, 28);
        if (res.final_rms >= res.initial_rms * 0.25 or res.inliers < 100) {
            return 0xDEAD0004;
        }

        hash = fnv1a64(hash, res.inliers);
        hash = fnv1a64(hash, res.iterations);
        hash = quantizeVecHash(hash, res.transform.rows[0], 10000.0);
        hash = quantizeVecHash(hash, res.transform.rows[1], 10000.0);
        hash = quantizeVecHash(hash, res.transform.rows[2], 10000.0);
        hash = quantizeVecHash(hash, res.transform.t, 10000.0);
        const rms_q: i64 = @intFromFloat(res.final_rms * 100000.0);
        hash = fnv1a64(hash, @bitCast(rms_q));
    }

    return hash;
}
