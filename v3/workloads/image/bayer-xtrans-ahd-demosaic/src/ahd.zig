const std = @import("std");
const raw_mod = @import("raw.zig");

const W = raw_mod.W;
const H = raw_mod.H;
const N_PX = raw_mod.N_PX;
const RgbImage = raw_mod.RgbImage;
const idx = raw_mod.idx;
const bayerColor = raw_mod.bayerColor;
const clamp01 = raw_mod.clamp01;

pub const LabPlane = struct {
    l: []f32,
    a: []f32,
    b: []f32,

    pub fn alloc(allocator: std.mem.Allocator) !LabPlane {
        return .{
            .l = try allocator.alloc(f32, N_PX),
            .a = try allocator.alloc(f32, N_PX),
            .b = try allocator.alloc(f32, N_PX),
        };
    }
};

pub const AhdResult = struct {
    rgb: RgbImage,
    horiz_selected: u32,
    vert_selected: u32,
};

inline fn labF(t: f32) f32 {
    if (t > 0.008856) {
        return std.math.cbrt(t);
    }
    return 7.787 * t + (16.0 / 116.0);
}

/// Convert linear RGB plane to perceptual CIELAB (D65 white point)
fn rgbToLab(allocator: std.mem.Allocator, rgb: RgbImage) !LabPlane {
    const lab = try LabPlane.alloc(allocator);
    for (0..N_PX) |i| {
        const r = rgb.r[i];
        const g = rgb.g[i];
        const b = rgb.b[i];
        // sRGB linear -> XYZ (D65)
        const x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047;
        const y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b;
        const z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883;

        const fx = labF(@max(@as(f32, 0.0), x));
        const fy = labF(@max(@as(f32, 0.0), y));
        const fz = labF(@max(@as(f32, 0.0), z));

        lab.l[i] = 116.0 * fy - 16.0;
        lab.a[i] = 500.0 * (fx - fy);
        lab.b[i] = 200.0 * (fy - fz);
    }
    return lab;
}

/// Step 1 & 2: Hamilton-Adams 5-tap directional Green + color-difference R/B interpolation.
fn interpolateDirectional(allocator: std.mem.Allocator, raw: []const f32, horizontal: bool) !RgbImage {
    const out = try RgbImage.alloc(allocator);

    // 1. Directional Green interpolation
    for (0..H) |y| {
        const iy: isize = @intCast(y);
        for (0..W) |x| {
            const ix: isize = @intCast(x);
            const p = y * W + x;
            const c = bayerColor(x, y);
            if (c == 1) {
                out.g[p] = raw[p];
            } else if (horizontal) {
                const g_est = 0.5 * (raw[idx(ix - 1, iy)] + raw[idx(ix + 1, iy)]) +
                    0.25 * (2.0 * raw[p] - raw[idx(ix - 2, iy)] - raw[idx(ix + 2, iy)]);
                out.g[p] = clamp01(g_est);
            } else {
                const g_est = 0.5 * (raw[idx(ix, iy - 1)] + raw[idx(ix, iy + 1)]) +
                    0.25 * (2.0 * raw[p] - raw[idx(ix, iy - 2)] - raw[idx(ix, iy + 2)]);
                out.g[p] = clamp01(g_est);
            }
        }
    }

    // 2. Color-difference (R - G, B - G) interpolation
    for (0..H) |y| {
        const iy: isize = @intCast(y);
        for (0..W) |x| {
            const ix: isize = @intCast(x);
            const p = y * W + x;
            const c = bayerColor(x, y);
            const g_here = out.g[p];
            switch (c) {
                0 => {
                    out.r[p] = raw[p];
                    const db = 0.25 * (
                        (raw[idx(ix - 1, iy - 1)] - out.g[idx(ix - 1, iy - 1)]) +
                        (raw[idx(ix + 1, iy - 1)] - out.g[idx(ix + 1, iy - 1)]) +
                        (raw[idx(ix - 1, iy + 1)] - out.g[idx(ix - 1, iy + 1)]) +
                        (raw[idx(ix + 1, iy + 1)] - out.g[idx(ix + 1, iy + 1)])
                    );
                    out.b[p] = clamp01(g_here + db);
                },
                2 => {
                    out.b[p] = raw[p];
                    const dr = 0.25 * (
                        (raw[idx(ix - 1, iy - 1)] - out.g[idx(ix - 1, iy - 1)]) +
                        (raw[idx(ix + 1, iy - 1)] - out.g[idx(ix + 1, iy - 1)]) +
                        (raw[idx(ix - 1, iy + 1)] - out.g[idx(ix - 1, iy + 1)]) +
                        (raw[idx(ix + 1, iy + 1)] - out.g[idx(ix + 1, iy + 1)])
                    );
                    out.r[p] = clamp01(g_here + dr);
                },
                1 => {
                    if ((y & 1) == 0) {
                        const dr = 0.5 * ((raw[idx(ix - 1, iy)] - out.g[idx(ix - 1, iy)]) + (raw[idx(ix + 1, iy)] - out.g[idx(ix + 1, iy)]));
                        const db = 0.5 * ((raw[idx(ix, iy - 1)] - out.g[idx(ix, iy - 1)]) + (raw[idx(ix, iy + 1)] - out.g[idx(ix, iy + 1)]));
                        out.r[p] = clamp01(g_here + dr);
                        out.b[p] = clamp01(g_here + db);
                    } else {
                        const dr = 0.5 * ((raw[idx(ix, iy - 1)] - out.g[idx(ix, iy - 1)]) + (raw[idx(ix, iy + 1)] - out.g[idx(ix, iy + 1)]));
                        const db = 0.5 * ((raw[idx(ix - 1, iy)] - out.g[idx(ix - 1, iy)]) + (raw[idx(ix + 1, iy)] - out.g[idx(ix + 1, iy)]));
                        out.r[p] = clamp01(g_here + dr);
                        out.b[p] = clamp01(g_here + db);
                    }
                },
                3 => unreachable,
            }
        }
    }

    return out;
}

inline fn median9(arr: *[9]f32) f32 {
    // Insertion sort on 9 elements
    for (1..9) |i| {
        const key = arr[i];
        var j: usize = i;
        while (j > 0 and arr[j - 1] > key) : (j -= 1) {
            arr[j] = arr[j - 1];
        }
        arr[j] = key;
    }
    return arr[4];
}

/// Hirakawa-Parks Adaptive Homogeneity-Directed (AHD) Demosaicing.
pub fn demosaicAhd(allocator: std.mem.Allocator, raw: []const f32) !AhdResult {
    const rgb_h = try interpolateDirectional(allocator, raw, true);
    const rgb_v = try interpolateDirectional(allocator, raw, false);

    const lab_h = try rgbToLab(allocator, rgb_h);
    const lab_v = try rgbToLab(allocator, rgb_v);

    const hom_h = try allocator.alloc(i32, N_PX);
    const hom_v = try allocator.alloc(i32, N_PX);

    // Step 3: Local CIELAB Homogeneity Map over 3x3 ball with adaptive L & C thresholds
    for (0..H) |y| {
        const iy: isize = @intCast(y);
        for (0..W) |x| {
            const ix: isize = @intCast(x);
            const p = y * W + x;

            const lh = lab_h.l[p];
            const ah = lab_h.a[p];
            const bh = lab_h.b[p];

            const lv = lab_v.l[p];
            const av = lab_v.a[p];
            const bv = lab_v.b[p];

            const p_l = idx(ix - 1, iy);
            const p_r = idx(ix + 1, iy);
            const p_u = idx(ix, iy - 1);
            const p_d = idx(ix, iy + 1);

            const dl_h = @max(@abs(lh - lab_h.l[p_l]), @abs(lh - lab_h.l[p_r]));
            const dl_v = @max(@abs(lv - lab_v.l[p_u]), @abs(lv - lab_v.l[p_d]));
            const eps_l = @min(dl_h, dl_v) + 1.0e-4;

            const dch_l = (ah - lab_h.a[p_l]) * (ah - lab_h.a[p_l]) + (bh - lab_h.b[p_l]) * (bh - lab_h.b[p_l]);
            const dch_r = (ah - lab_h.a[p_r]) * (ah - lab_h.a[p_r]) + (bh - lab_h.b[p_r]) * (bh - lab_h.b[p_r]);
            const dcv_u = (av - lab_v.a[p_u]) * (av - lab_v.a[p_u]) + (bv - lab_v.b[p_u]) * (bv - lab_v.b[p_u]);
            const dcv_d = (av - lab_v.a[p_d]) * (av - lab_v.a[p_d]) + (bv - lab_v.b[p_d]) * (bv - lab_v.b[p_d]);
            const eps_c = @min(@max(dch_l, dch_r), @max(dcv_u, dcv_d)) + 1.0e-4;

            var cnt_h: i32 = 0;
            var cnt_v: i32 = 0;
            var dy: isize = -1;
            while (dy <= 1) : (dy += 1) {
                var dx: isize = -1;
                while (dx <= 1) : (dx += 1) {
                    const q = idx(ix + dx, iy + dy);
                    if (@abs(lh - lab_h.l[q]) <= eps_l) {
                        const da = ah - lab_h.a[q];
                        const db = bh - lab_h.b[q];
                        if (da * da + db * db <= eps_c) cnt_h += 1;
                    }
                    if (@abs(lv - lab_v.l[q]) <= eps_l) {
                        const da = av - lab_v.a[q];
                        const db = bv - lab_v.b[q];
                        if (da * da + db * db <= eps_c) cnt_v += 1;
                    }
                }
            }
            hom_h[p] = cnt_h;
            hom_v[p] = cnt_v;
        }
    }

    // Step 4: Smooth homogeneity maps with 3x3 box filter & select H vs V per pixel
    const out = try RgbImage.alloc(allocator);
    var h_cnt: u32 = 0;
    var v_cnt: u32 = 0;

    for (0..H) |y| {
        const iy: isize = @intCast(y);
        for (0..W) |x| {
            const ix: isize = @intCast(x);
            const p = y * W + x;
            var sh: i32 = 0;
            var sv: i32 = 0;
            var dy: isize = -1;
            while (dy <= 1) : (dy += 1) {
                var dx: isize = -1;
                while (dx <= 1) : (dx += 1) {
                    const q = idx(ix + dx, iy + dy);
                    sh += hom_h[q];
                    sv += hom_v[q];
                }
            }
            if (sh >= sv) {
                out.r[p] = rgb_h.r[p];
                out.g[p] = rgb_h.g[p];
                out.b[p] = rgb_h.b[p];
                h_cnt += 1;
            } else {
                out.r[p] = rgb_v.r[p];
                out.g[p] = rgb_v.g[p];
                out.b[p] = rgb_v.b[p];
                v_cnt += 1;
            }
        }
    }

    // Step 5: 2-pass 3x3 color-difference median artifact suppression (Hirakawa-Parks Sec. IV)
    const tmp_rg = try allocator.alloc(f32, N_PX);
    const tmp_bg = try allocator.alloc(f32, N_PX);
    var pass: usize = 0;
    while (pass < 2) : (pass += 1) {
        for (0..H) |y| {
            const iy: isize = @intCast(y);
            for (0..W) |x| {
                const ix: isize = @intCast(x);
                const p = y * W + x;
                var rg_win: [9]f32 = undefined;
                var bg_win: [9]f32 = undefined;
                var k: usize = 0;
                var dy: isize = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: isize = -1;
                    while (dx <= 1) : (dx += 1) {
                        const q = idx(ix + dx, iy + dy);
                        rg_win[k] = out.r[q] - out.g[q];
                        bg_win[k] = out.b[q] - out.g[q];
                        k += 1;
                    }
                }
                tmp_rg[p] = median9(&rg_win);
                tmp_bg[p] = median9(&bg_win);
            }
        }
        for (0..H) |y| {
            for (0..W) |x| {
                const p = y * W + x;
                const c = bayerColor(x, y);
                if (c != 0) {
                    out.r[p] = clamp01(out.g[p] + tmp_rg[p]);
                }
                if (c != 2) {
                    out.b[p] = clamp01(out.g[p] + tmp_bg[p]);
                }
            }
        }
    }

    return .{
        .rgb = out,
        .horiz_selected = h_cnt,
        .vert_selected = v_cnt,
    };
}
