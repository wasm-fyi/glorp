const std = @import("std");
const types = @import("types.zig");
const Plane = types.Plane;
const DistanceLut = types.DistanceLut;
const NlmParams = types.NlmParams;
const LUT_SIZE = types.LUT_SIZE;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;

// Blind noise sigma estimator via Immerkaer 3x3 Laplacian + MAD (std.sort.pdq)
pub fn estimateNoiseSigma(plane: Plane, scratch: []f32) f32 {
    var count: usize = 0;
    for (1..plane.h - 1) |y| {
        const rm = plane.rowConst(y - 1);
        const r0 = plane.rowConst(y);
        const rp = plane.rowConst(y + 1);
        for (1..plane.w - 1) |x| {
            const lap = (rm[x - 1] - 2.0 * rm[x] + rm[x + 1]) -
                2.0 * (r0[x - 1] - 2.0 * r0[x] + r0[x + 1]) +
                (rp[x - 1] - 2.0 * rp[x] + rp[x + 1]);
            scratch[count] = @abs(lap);
            count += 1;
        }
    }
    if (count == 0) return 12.0;
    const slice = scratch[0..count];
    std.sort.pdq(f32, slice, {}, std.sort.asc(f32));
    const mad = slice[count / 2];
    const sigma = mad / (6.0 * 0.67448975);
    return std.math.clamp(sigma, 2.5, 45.0);
}

// Precomputes the 4096-entry summed-patch distance exponential LUT:
//   LUT[i] = exp(-x), for x in [0 .. max_x]
// where x = max(0, patch_mse - bias) / h^2
pub fn buildDistanceLut(lut: *DistanceLut, params: NlmParams) void {
    lut.max_x = params.lut_max_x;
    lut.inv_step = @as(f32, @floatFromInt(LUT_SIZE - 1)) / params.lut_max_x;
    const step = params.lut_max_x / @as(f32, @floatFromInt(LUT_SIZE - 1));

    for (0..LUT_SIZE) |i| {
        const x = @as(f32, @floatFromInt(i)) * step;
        lut.table[i] = @exp(-x);
    }
    lut.table[0] = 1.0;
    lut.table[LUT_SIZE - 1] = 0.0;
}

// Computes a 2x2 local structure tensor (Jxx, Jxy, Jyy) smoothed over 5x5 neighborhoods
// to modulate the local NLM bandwidth h_scale(x, y):
//   - Flat regions -> h_scale ~ 1.18 (aggressive noise smoothing)
//   - Coherent textured / edge regions -> h_scale ~ 0.84 (preserve fine ridges & micro-contrast)
pub fn buildTextureScaleMap(y_plane: Plane, sigma: f32, out_scale: Plane, scratch_gx: []f32, scratch_gy: []f32) void {
    // 1. Scharr 3x3 spatial gradients
    for (0..HEIGHT) |y| {
        const iy: isize = @intCast(y);
        for (0..WIDTH) |x| {
            const ix: isize = @intCast(x);
            const tl = y_plane.getClamped(ix - 1, iy - 1);
            const tc = y_plane.getClamped(ix, iy - 1);
            const tr = y_plane.getClamped(ix + 1, iy - 1);
            const ml = y_plane.getClamped(ix - 1, iy);
            const mr = y_plane.getClamped(ix + 1, iy);
            const bl = y_plane.getClamped(ix - 1, iy + 1);
            const bc = y_plane.getClamped(ix, iy + 1);
            const br = y_plane.getClamped(ix + 1, iy + 1);

            const gx = (3.0 * (tr - tl) + 10.0 * (mr - ml) + 3.0 * (br - bl)) * (1.0 / 32.0);
            const gy = (3.0 * (bl - tl) + 10.0 * (bc - tc) + 3.0 * (br - tr)) * (1.0 / 32.0);
            scratch_gx[y * WIDTH + x] = gx;
            scratch_gy[y * WIDTH + x] = gy;
        }
    }

    // 2. Aggregate 5x5 local structure tensor and compute coherence & energy above noise floor
    const noise_grad_e = 0.42 * sigma * sigma;
    for (0..HEIGHT) |y| {
        const iy: isize = @intCast(y);
        for (0..WIDTH) |x| {
            const ix: isize = @intCast(x);
            var jxx: f32 = 0.0;
            var jxy: f32 = 0.0;
            var jyy: f32 = 0.0;

            var dy: isize = -2;
            while (dy <= 2) : (dy += 1) {
                const sy: usize = @intCast(std.math.clamp(iy + dy, 0, @as(isize, HEIGHT) - 1));
                const row_off = sy * WIDTH;
                var dx: isize = -2;
                while (dx <= 2) : (dx += 1) {
                    const sx: usize = @intCast(std.math.clamp(ix + dx, 0, @as(isize, WIDTH) - 1));
                    const gx = scratch_gx[row_off + sx];
                    const gy = scratch_gy[row_off + sx];
                    jxx = @mulAdd(f32, gx, gx, jxx);
                    jxy = @mulAdd(f32, gx, gy, jxy);
                    jyy = @mulAdd(f32, gy, gy, jyy);
                }
            }

            const trace = (jxx + jyy) * (1.0 / 25.0);
            const diff = (jxx - jyy) * (1.0 / 25.0);
            const xy2 = 2.0 * jxy * (1.0 / 25.0);
            const disc = @sqrt(diff * diff + xy2 * xy2);
            const coherence = disc / (trace + 1.0e-3);

            // Normalized signal-above-noise texture activity in [0, 1]
            const excess = @max(0.0, trace - noise_grad_e);
            const activity = std.math.clamp((excess / (excess + 2.2 * noise_grad_e)) * (0.45 + 0.55 * coherence), 0.0, 1.0);

            // Map activity 0 (flat) -> 1.18, activity 1 (strong coherent texture) -> 0.84
            const scale = 1.18 - 0.34 * activity;
            out_scale.set(x, y, scale);
        }
    }
}
