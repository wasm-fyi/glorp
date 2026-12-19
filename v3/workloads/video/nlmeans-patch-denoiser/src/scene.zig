const std = @import("std");
const types = @import("types.zig");
const FrameYcc = types.FrameYcc;
const Plane = types.Plane;
const WIDTH = types.WIDTH;
const HEIGHT = types.HEIGHT;

const PixelYcc = struct {
    y: f32,
    cb: f32,
    cr: f32,
};

// Synthesizes a 3-frame video test scene rich in repeating textures & fine patterns
// ideal for demonstrating Non-Local Means patch self-similarity:
//  - Top-left: fine diagonal Gabor fabric grating (preserves sharp ridges)
//  - Top-right: crisp repeating architectural window louvers / Venetian blinds
//  - Bottom-left: smooth studio color vignette & curved vase silhouette
//  - Bottom-right: concentric zone-plate rings & checkerboard micro-tiles
fn evalTexturedScene(fx: f32, fy: f32, t_rel: f32) PixelYcc {
    // Gentle camera drift (+1.0 px/frame X, -0.5 px/frame Y) across the 3-frame window
    const sx = fx - 1.0 * t_rel;
    const sy = fy + 0.5 * t_rel;

    var y_val: f32 = 110.0;
    var cb_val: f32 = 128.0;
    var cr_val: f32 = 128.0;

    if (sy < 60.0 and sx < 80.0) {
        // Quadrant 1: Diagonal Gabor woven fabric texture
        const u_rot = sx * 0.78 + sy * 0.62;
        const v_rot = -sx * 0.62 + sy * 0.78;
        const env = 0.55 + 0.45 * @cos((sx - 40.0) * 0.045) * @cos((sy - 30.0) * 0.055);
        const weave = 28.0 * @sin(u_rot * 0.92) + 14.0 * @cos(v_rot * 1.18);
        y_val = 118.0 + env * weave;
        cb_val = 112.0 + 16.0 * @sin(u_rot * 0.14);
        cr_val = 142.0 - 12.0 * @cos(v_rot * 0.16);
    } else if (sy < 60.0) {
        // Quadrant 2: Architectural repeating louvers / window slats
        const lx = sx - 80.0;
        const slat = @mod(sy, 7.0);
        const mullion = @mod(lx, 20.0);
        if (mullion < 2.2) {
            y_val = 52.0;
            cb_val = 132.0;
            cr_val = 124.0;
        } else if (slat < 2.5) {
            y_val = 186.0 - 0.35 * lx;
            cb_val = 116.0;
            cr_val = 138.0;
        } else {
            y_val = 84.0 + 10.0 * @sin(lx * 0.25);
            cb_val = 144.0;
            cr_val = 118.0;
        }
    } else if (sx < 80.0) {
        // Quadrant 3: Smooth vignette gradient with crisp geometric medallion
        const dx = sx - 40.0;
        const dy = sy - 90.0;
        const r = @sqrt(dx * dx + dy * dy);
        y_val = 165.0 - 1.35 * r + 8.0 * @sin(sx * 0.06);
        cb_val = 148.0 - 0.45 * sx;
        cr_val = 110.0 + 0.45 * (sy - 60.0);

        // Crisp concentric rings inside r < 18
        if (r < 18.0 and r > 13.5) {
            y_val = 212.0;
            cb_val = 104.0;
            cr_val = 156.0;
        } else if (r <= 13.5) {
            y_val = 64.0 + 1.8 * r;
            cb_val = 158.0;
            cr_val = 108.0;
        }
    } else {
        // Quadrant 4: Multi-frequency zone plate & micro-checkerboard
        const lx = sx - 120.0;
        const ly = sy - 90.0;
        const r2 = lx * lx + ly * ly;
        if (r2 < 520.0) {
            const chirp = 36.0 * @cos(r2 * 0.048);
            y_val = 124.0 + chirp;
            cb_val = 122.0 + 18.0 * @sin(r2 * 0.024);
            cr_val = 136.0 - 16.0 * @cos(r2 * 0.024);
        } else {
            const cx: i32 = @intFromFloat(@floor(sx / 8.0));
            const cy: i32 = @intFromFloat(@floor(sy / 8.0));
            const odd = ((cx + cy) & 1) != 0;
            y_val = if (odd) 168.0 else 72.0;
            cb_val = if (odd) 114.0 else 142.0;
            cr_val = if (odd) 146.0 else 114.0;
        }
    }

    // Crisp horizontal/vertical divider bar between quadrants
    if (@abs(sx - 80.0) < 1.3 or @abs(sy - 60.0) < 1.3) {
        y_val = 40.0;
        cb_val = 128.0;
        cr_val = 128.0;
    }

    return .{
        .y = types.clampByte(y_val),
        .cb = types.clampByte(cb_val),
        .cr = types.clampByte(cr_val),
    };
}

fn nextGaussianPair(rng: *std.Random.Xoshiro256) struct { f32, f32 } {
    const r = rng.random();
    const r1 = @max(1.0e-6, r.float(f32));
    const r2 = r.float(f32);
    const mag = @sqrt(-2.0 * @log(r1));
    const angle = 2.0 * std.math.pi * r2;
    return .{ mag * @cos(angle), mag * @sin(angle) };
}

pub fn generateCleanFrame(dst: FrameYcc, t_rel: f32) void {
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const p = evalTexturedScene(fx, fy, t_rel);
            dst.y.set(x, y, p.y);
            dst.cb.set(x, y, p.cb);
            dst.cr.set(x, y, p.cr);
        }
    }
}

// Corrupts a clean frame with realistic hybrid Gaussian sensor noise +
// spatially correlated silver-halide film grain (mildly low-pass filtered grain field).
pub fn generateNoisyFrame(
    dst: FrameYcc,
    t_rel: f32,
    seed: u64,
    grain_raw: []f32,
    grain_filt: []f32,
) void {
    generateCleanFrame(dst, t_rel);
    var rng = std.Random.Xoshiro256.init(seed);

    const awgn_sigma_y: f32 = 13.5;
    const film_sigma_y: f32 = 8.5;
    const awgn_sigma_c: f32 = 9.0;

    // 1. Generate white noise field for film grain
    var i: usize = 0;
    while (i < WIDTH * HEIGHT) : (i += 2) {
        const g0, const g1 = nextGaussianPair(&rng);
        grain_raw[i] = g0;
        if (i + 1 < WIDTH * HEIGHT) grain_raw[i + 1] = g1;
    }

    // 2. Convolve with 3-tap isotropic film grain clump kernel [0.22, 0.56, 0.22]
    for (0..HEIGHT) |y| {
        const row_off = y * WIDTH;
        for (0..WIDTH) |x| {
            const xm = if (x > 0) x - 1 else 0;
            const xp = if (x + 1 < WIDTH) x + 1 else WIDTH - 1;
            const ym = if (y > 0) y - 1 else 0;
            const yp = if (y + 1 < HEIGHT) y + 1 else HEIGHT - 1;
            const h_blur = 0.22 * grain_raw[row_off + xm] +
                0.56 * grain_raw[row_off + x] +
                0.22 * grain_raw[row_off + xp];
            const v_part = 0.16 * (grain_raw[ym * WIDTH + x] + grain_raw[yp * WIDTH + x]);
            // Normalize variance back to ~1.0
            grain_filt[row_off + x] = (h_blur + v_part) * 1.38;
        }
    }

    // 3. Apply AWGN + luminance-modulated film grain to Y, and AWGN to Cb/Cr
    for (0..HEIGHT) |y| {
        const ry = dst.y.row(y);
        const rcb = dst.cb.row(y);
        const rcr = dst.cr.row(y);
        const goff = y * WIDTH;

        var x: usize = 0;
        while (x < WIDTH) : (x += 2) {
            const g0, const g1 = nextGaussianPair(&rng);
            const c0, const c1 = nextGaussianPair(&rng);
            const d0, const d1 = nextGaussianPair(&rng);

            // Film grain peaks in midtones (authentic sensitometric D-logE response)
            const mid0 = 0.65 + 0.55 * (1.0 - @abs(ry[x] - 128.0) * (1.0 / 128.0));
            ry[x] = types.clampByte(ry[x] + g0 * awgn_sigma_y + grain_filt[goff + x] * film_sigma_y * mid0);
            rcb[x] = types.clampByte(rcb[x] + c0 * awgn_sigma_c);
            rcr[x] = types.clampByte(rcr[x] + d0 * awgn_sigma_c);

            if (x + 1 < WIDTH) {
                const mid1 = 0.65 + 0.55 * (1.0 - @abs(ry[x + 1] - 128.0) * (1.0 / 128.0));
                ry[x + 1] = types.clampByte(ry[x + 1] + g1 * awgn_sigma_y + grain_filt[goff + x + 1] * film_sigma_y * mid1);
                rcb[x + 1] = types.clampByte(rcb[x + 1] + c1 * awgn_sigma_c);
                rcr[x + 1] = types.clampByte(rcr[x + 1] + d1 * awgn_sigma_c);
            }
        }
    }
}
