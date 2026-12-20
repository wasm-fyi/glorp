const std = @import("std");

pub const GroundEllipse = struct {
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
    theta: f32,
};

pub fn renderIndustrialTarget(
    alloc: std.mem.Allocator,
    width: usize,
    height: usize,
    frame_idx: u32,
) ![]f32 {
    const img = try alloc.alloc(f32, width * height);

    const targets_0 = [_]GroundEllipse{
        .{ .cx = 34.5, .cy = 32.0, .rx = 21.0, .ry = 12.5, .theta = 0.42 },
        .{ .cx = 70.0, .cy = 29.0, .rx = 16.0, .ry = 10.0, .theta = -0.58 },
        .{ .cx = 52.0, .cy = 67.5, .rx = 26.0, .ry = 15.0, .theta = 0.18 },
        .{ .cx = 52.0, .cy = 67.5, .rx = 14.0, .ry = 8.0, .theta = 0.18 },
    };

    const targets_1 = [_]GroundEllipse{
        .{ .cx = 31.0, .cy = 48.0, .rx = 19.5, .ry = 11.0, .theta = -0.35 },
        .{ .cx = 68.5, .cy = 52.0, .rx = 20.0, .ry = 14.0, .theta = 0.72 },
        .{ .cx = 49.0, .cy = 24.0, .rx = 15.5, .ry = 9.0, .theta = 0.05 },
    };

    const ellipses: []const GroundEllipse = if (frame_idx == 0) &targets_0 else &targets_1;

    var rng_state: u64 = 0xE11A_5E00_0000_0001 +% @as(u64, frame_idx) *% 0x9E3779B97F4A7C15;

    for (0..height) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..width) |x| {
            const fx: f32 = @floatFromInt(x);

            // Subtle non-uniform industrial lighting ramp
            var val: f32 = 28.0 + 0.18 * fx + 0.14 * fy;

            for (ellipses, 0..) |e, idx| {
                const dx = fx - e.cx;
                const dy = fy - e.cy;
                const ct = @cos(e.theta);
                const st = @sin(e.theta);
                const xr = dx * ct + dy * st;
                const yr = -dx * st + dy * ct;
                const q = @sqrt((xr * xr) / (e.rx * e.rx) + (yr * yr) / (e.ry * e.ry));

                // Smooth antialiased ring/disk profile (~1.5px edge transition)
                const dist_px = (q - 1.0) * @min(e.rx, e.ry);
                const mask = 0.5 - 0.5 * std.math.clamp(dist_px / 1.35, -1.0, 1.0);
                const polarity: f32 = if (idx == 3) -110.0 else 155.0;
                val = @mulAdd(f32, mask, polarity, val);
            }

            // Deterministic zero-mean sensor noise
            rng_state = rng_state *% 6364136223846793005 +% 1442695040888963407;
            const n_bits: i32 = @as(i32, @intCast((rng_state >> 48) & 0xFF)) - 128;
            const noise = @as(f32, @floatFromInt(n_bits)) * 0.025;
            img[y * width + x] = std.math.clamp(val + noise, 0.0, 255.0);
        }
    }

    return img;
}
