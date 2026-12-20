const std = @import("std");
const orb = @import("orb.zig");

var pyr_a: orb.Pyramid = undefined;
var pyr_b: orb.Pyramid = undefined;
var kps_a: [orb.MAX_FEATURES]orb.Keypoint = undefined;
var kps_b: [orb.MAX_FEATURES]orb.Keypoint = undefined;

fn synthesizeScene(dst: *[orb.W0 * orb.H0]u8, angle_rad: f32, shift_x: f32, shift_y: f32) void {
    const c = @cos(angle_rad);
    const s = @sin(angle_rad);
    const cx: f32 = 64.0;
    const cy: f32 = 48.0;

    for (0..orb.H0) |y| {
        for (0..orb.W0) |x| {
            const dx = @as(f32, @floatFromInt(x)) - cx - shift_x;
            const dy = @as(f32, @floatFromInt(y)) - cy - shift_y;
            const u = c * dx + s * dy + cx;
            const v = -s * dx + c * dy + cy;

            // Rich corner-producing multi-scale geometric features + sinusoidal texture
            var val: f32 = 128.0 + 42.0 * @sin(u * 0.29) * @cos(v * 0.31);
            val += 28.0 * @sin(u * 0.14 + v * 0.17);

            const iu: i32 = @intFromFloat(@floor(u));
            const iv: i32 = @intFromFloat(@floor(v));
            if (((iu >> 4) ^ (iv >> 4)) & 1 != 0) {
                val += 34.0;
            } else {
                val -= 34.0;
            }
            if (((@divFloor(iu + 5, 19)) & 1) == 0 and ((@divFloor(iv + 3, 17)) & 1) == 0) {
                val += 26.0;
            }
            const clamped = std.math.clamp(val, 0.0, 255.0);
            dst[y * orb.W0 + x] = @intFromFloat(@round(clamped));
        }
    }
}

export fn benchmark() u64 {
    synthesizeScene(&pyr_a.l0, 0.0, 0.0, 0.0);
    orb.buildPyramid(&pyr_a);
    const na = orb.extractOrbFeatures(&pyr_a, &kps_a);

    // Frame B rotated by ~28 degrees + subpixel translation
    synthesizeScene(&pyr_b.l0, 0.49, 3.25, -2.4);
    orb.buildPyramid(&pyr_b);
    const nb = orb.extractOrbFeatures(&pyr_b, &kps_b);

    const m = orb.matchDescriptors(kps_a[0..na], kps_b[0..nb]);

    var h = std.hash.Fnv1a_64.init();
    const counts = [4]u32{ @intCast(na), @intCast(nb), m.matches, m.dist_sum };
    h.update(std.mem.asBytes(&counts));

    for (kps_a[0..na]) |kp| {
        const meta_bytes = [4]i16{ kp.x, kp.y, kp.level, kp.angle_bin };
        h.update(std.mem.asBytes(&meta_bytes));
        h.update(std.mem.asBytes(&kp.desc));
    }
    for (kps_b[0..nb]) |kp| {
        const meta_bytes = [4]i16{ kp.x, kp.y, kp.level, kp.angle_bin };
        h.update(std.mem.asBytes(&meta_bytes));
        h.update(std.mem.asBytes(&kp.desc));
    }

    return h.final();
}
