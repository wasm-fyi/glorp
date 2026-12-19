const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;

// Pure deterministic polynomial cosine (no platform libm variance)
fn fastCos(x: f32) f32 {
    const two_pi: f32 = 6.283185307179586;
    const inv_two_pi: f32 = 0.15915494309189535;
    const pi: f32 = 3.141592653589793;
    const half_pi: f32 = 1.5707963267948966;

    const k: f32 = @round(x * inv_two_pi);
    var t: f32 = x - k * two_pi;
    var sign: f32 = 1.0;
    if (t > half_pi) {
        t = pi - t;
        sign = -1.0;
    } else if (t < -half_pi) {
        t = -pi - t;
        sign = -1.0;
    }
    const t2 = t * t;
    return sign * (1.0 + t2 * (-0.5 + t2 * (0.041666668 - t2 * 0.0013888889)));
}

// Smooth anti-aliased edge step function
inline fn smoothStep(edge0: f32, edge1: f32, x: f32) f32 {
    var t = (x - edge0) / (edge1 - edge0);
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    return t * t * (3.0 - 2.0 * t);
}

// Generates a high-detail progressive video frame designed to stress EEDI3:
//   - Very shallow long diagonal edges (slopes 1:5, 1:8, -1:6) spanning 20+ px disparities
//   - Curved concentric zone-plate rings (continuously varying edge angles)
//   - Fine diagonal hatch stripes + sharp triangular polygon
pub fn generateProgressiveFrame(dst: Plane, phase: f32) void {
    const w = dst.w;
    const h = dst.h;

    for (0..h) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..w) |x| {
            const fx: f32 = @floatFromInt(x);

            // Base smooth vignette
            var val: f32 = 36.0 + 0.45 * fx + 0.35 * fy;

            // 1. Long shallow diagonal stripe (slope 1:6 -> disparity d = +6) in upper region
            if (y < 42) {
                const dist1 = (fy - 14.0 - phase) - (fx - 12.0) * 0.1666667;
                const band1 = smoothStep(-1.1, 1.1, dist1) - smoothStep(4.5, 6.7, dist1);
                val += 172.0 * band1;

                // Counter-angled shallow diagonal (slope -1:4 -> disparity d = -4)
                const dist2 = (fy - 30.0 + phase * 0.5) + (fx - 54.0) * 0.25;
                const band2 = smoothStep(-1.0, 1.0, dist2) - smoothStep(3.0, 5.0, dist2);
                val = val * (1.0 - 0.65 * band2) + 225.0 * (0.65 * band2);
            }

            // 2. Very shallow long ramp (slope 1:9 -> disparity d = +9!) across middle
            {
                const dist3 = (fy - 52.0 - phase * 0.7) - (fx - 8.0) * 0.1111111;
                const band3 = smoothStep(-0.9, 0.9, dist3) - smoothStep(3.8, 5.6, dist3);
                val = val * (1.0 - band3) + 236.0 * band3;
            }

            // 3. Concentric curved rings (tests smooth disparity variation along curved arcs)
            const cx: f32 = 94.0 + phase * 1.5;
            const cy: f32 = 58.0;
            const dx = fx - cx;
            const dy = fy - cy;
            const r2 = dx * dx + dy * dy;
            if (r2 < 784.0) { // radius 28
                const r = @sqrt(r2);
                const ring = 128.0 + 96.0 * fastCos(r * 0.52);
                const mask = smoothStep(28.0, 25.0, r);
                val = val * (1.0 - mask) + ring * mask;
            }

            // 4. Steep diagonal parallel hatching in bottom-left quadrant (slope 1:3 -> d = +3)
            if (x >= 6 and x < 58 and y >= 62 and y < 90) {
                const u = fx * 0.32 - fy * 0.95 + phase;
                const hatch = 126.0 + 92.0 * fastCos(u * 1.15);
                val = hatch;
            }

            dst.set(x, y, types.clampPixel(val));
        }
    }
}

// Extracts an interlaced field (even lines: offset=0, odd lines: offset=1)
pub fn extractField(src: Plane, dst: Plane, field_offset: usize) void {
    for (0..dst.h) |y| {
        const sy = y * 2 + field_offset;
        @memcpy(dst.row(y), src.rowConst(sy));
    }
}

// Extracts 2x2 downsampled plane via 2x2 box average for eedi3_rpow2 upscaling test
pub fn downsample2x2(src: Plane, dst: Plane) void {
    for (0..dst.h) |y| {
        const r0 = src.rowConst(y * 2);
        const r1 = src.rowConst(y * 2 + 1);
        const out = dst.row(y);
        for (0..dst.w) |x| {
            const sx = x * 2;
            out[x] = 0.25 * (r0[sx] + r0[sx + 1] + r1[sx] + r1[sx + 1]);
        }
    }
}
