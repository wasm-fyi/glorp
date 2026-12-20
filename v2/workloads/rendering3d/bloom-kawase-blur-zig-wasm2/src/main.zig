const std = @import("std");
const bl = @import("bloom.zig");

var g_pipe: bl.BloomPipeline = undefined;

inline fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xff;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn verifyGoldenKarisFirefly(checksum_in: u64) ?u64 {
    // A single extreme HDR firefly (120.0) next to 3 dark pixels (0.4):
    // Naive average would yield ~30.3; Karis averaging suppresses the spike to < 2.0!
    const firefly = bl.RGBf{ .r = 120.0, .g = 120.0, .b = 120.0 };
    const dark = bl.RGBf{ .r = 0.4, .g = 0.4, .b = 0.4 };
    const karis = bl.BloomPipeline.karisAverage4(firefly, dark, dark, dark);
    if (karis.luma() > 2.0 or karis.luma() < 0.5) return null;

    // Soft threshold must reject dim pixels below threshold - knee and pass HDR highlights
    const dim = bl.BloomPipeline.softThreshold(.{ .r = 0.5, .g = 0.5, .b = 0.5 }, 1.1, 0.45);
    if (dim.luma() != 0.0) return null;
    const bright = bl.BloomPipeline.softThreshold(.{ .r = 4.0, .g = 2.0, .b = 1.0 }, 1.1, 0.45);
    if (bright.r <= 2.5) return null;

    var h = fnv1a64U64(checksum_in, @intFromFloat(@round(karis.luma() * 10000.0)));
    h = fnv1a64U64(h, @intFromFloat(@round(bright.r * 10000.0)));
    return h;
}

fn generateHdrScene(pipe: *bl.BloomPipeline, seed: usize) void {
    const shift: f32 = @floatFromInt(seed);
    for (0..bl.SCENE_H) |y| {
        const fy = (@as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(bl.SCENE_H))) * 2.0 - 1.0;
        for (0..bl.SCENE_W) |x| {
            const fx = (@as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(bl.SCENE_W))) * 2.0 - 1.0;
            const idx = y * bl.SCENE_W + x;

            // Soft night sky + horizon gradient
            var col = bl.RGBf{
                .r = 0.06 + 0.14 * @max(0.0, 1.0 - @abs(fy + 0.2)),
                .g = 0.08 + 0.10 * @max(0.0, 1.0 - @abs(fy)),
                .b = 0.18 + 0.22 * @max(0.0, 1.0 - fy * 0.5),
            };

            // Glowing solar / plasma orb (intensity ~ 8.0)
            const sx = fx - 0.35 * @cos(shift * 0.6);
            const sy = fy + 0.25 * @sin(shift * 0.8);
            const d2 = sx * sx + sy * sy;
            if (d2 < 0.05) {
                const fall = (0.05 - d2) * 20.0;
                col.r += 9.5 * fall;
                col.g += 5.2 * fall;
                col.b += 1.6 * fall;
            }

            // Neon grid lines on lower half
            if (fy > 0.15) {
                const gz = 1.0 / (fy + 0.05);
                const gx = fx * gz * 1.4 + shift * 0.2;
                const line_x = @abs(gx - @round(gx));
                const line_z = @abs(gz - @round(gz));
                if (line_x < 0.06 or line_z < 0.06) {
                    col.r += 0.8;
                    col.g += 3.8;
                    col.b += 5.4;
                }
            }

            // Sub-pixel specular fireflies (intensity 40..90) testing Karis suppression
            const hash = ((x *% 73856093) ^ (y *% 19349663) ^ (seed *% 83492791)) & 1023;
            if (hash == 17) {
                col.r += 65.0;
                col.g += 52.0;
                col.b += 38.0;
            }

            pipe.hdr_scene[idx] = col;
        }
    }
}

export fn benchmark() u64 {
    g_pipe.initOffsets();

    var checksum: u64 = 14695981039346656037;
    checksum = verifyGoldenKarisFirefly(checksum) orelse return 0xDEAD0001;

    for (0..4) |frame| {
        generateHdrScene(&g_pipe, frame);
        g_pipe.run(1.1, 0.45, 0.42);
        if (g_pipe.total_bloom_energy < 100.0) return 0xDEAD0002;

        checksum = fnv1a64U64(checksum, @intFromFloat(@round(g_pipe.total_bloom_energy * 100.0)));
        var i: usize = 0;
        while (i < bl.SCENE_PIXELS * 4) : (i += 8) {
            const w = std.mem.readInt(u64, g_pipe.ldr_out[i..][0..8], .little);
            checksum = fnv1a64U64(checksum, w);
        }
    }

    return checksum;
}
