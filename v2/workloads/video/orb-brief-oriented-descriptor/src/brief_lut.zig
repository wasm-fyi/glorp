const std = @import("std");

pub const BriefPair = struct {
    x1: i8,
    y1: i8,
    x2: i8,
    y2: i8,
};

pub const NUM_TESTS: usize = 256;
pub const NUM_ANGLE_BINS: usize = 30;

// Comptime-generated 256-pair rBRIEF test pattern (Gaussian-like offset distribution in [-12, 12])
pub const BRIEF_PATTERN: [NUM_TESTS]BriefPair = blk: {
    @setEvalBranchQuota(20000);
    var pairs: [NUM_TESTS]BriefPair = undefined;
    var state: u64 = 0x517cc1b727220a95;

    for (0..NUM_TESTS) |i| {
        var coords: [4]i8 = undefined;
        for (0..4) |c| {
            // Sum 3 uniform samples for triangular/Gaussian-like central concentration in [-12, 12]
            var acc: i32 = 0;
            for (0..3) |_| {
                state = state *% 6364136223846793005 +% 1442695040888963407;
                const u: i32 = @intCast((state >> 32) % 9); // 0..8
                acc += u - 4; // -4..4
            }
            coords[c] = @intCast(acc);
        }
        if (coords[0] == coords[2] and coords[1] == coords[3]) {
            coords[2] = if (coords[2] < 10) coords[2] + 2 else coords[2] - 2;
        }
        pairs[i] = .{
            .x1 = coords[0],
            .y1 = coords[1],
            .x2 = coords[2],
            .y2 = coords[3],
        };
    }
    break :blk pairs;
};

// Precomputed rotated 256-pair LUT across 30 quantized orientation bins (12-degree steps)
pub const ROTATED_BRIEF_LUT: [NUM_ANGLE_BINS][NUM_TESTS]BriefPair = blk: {
    @setEvalBranchQuota(200000);
    var lut: [NUM_ANGLE_BINS][NUM_TESTS]BriefPair = undefined;
    const two_pi: f64 = 2.0 * std.math.pi;
    for (0..NUM_ANGLE_BINS) |b| {
        const theta = two_pi * @as(f64, @floatFromInt(b)) / @as(f64, @floatFromInt(NUM_ANGLE_BINS));
        const c = @cos(theta);
        const s = @sin(theta);
        for (0..NUM_TESTS) |i| {
            const p = BRIEF_PATTERN[i];
            const fx1: f64 = @floatFromInt(p.x1);
            const fy1: f64 = @floatFromInt(p.y1);
            const fx2: f64 = @floatFromInt(p.x2);
            const fy2: f64 = @floatFromInt(p.y2);

            const rx1: i32 = @intFromFloat(@round(c * fx1 - s * fy1));
            const ry1: i32 = @intFromFloat(@round(s * fx1 + c * fy1));
            const rx2: i32 = @intFromFloat(@round(c * fx2 - s * fy2));
            const ry2: i32 = @intFromFloat(@round(s * fx2 + c * fy2));

            lut[b][i] = .{
                .x1 = @intCast(std.math.clamp(rx1, -15, 15)),
                .y1 = @intCast(std.math.clamp(ry1, -15, 15)),
                .x2 = @intCast(std.math.clamp(rx2, -15, 15)),
                .y2 = @intCast(std.math.clamp(ry2, -15, 15)),
            };
        }
    }
    break :blk lut;
};
