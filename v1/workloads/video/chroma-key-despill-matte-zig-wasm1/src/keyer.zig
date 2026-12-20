const std = @import("std");

pub const WIDTH: usize = 128;
pub const HEIGHT: usize = 96;
pub const PIXELS: usize = WIDTH * HEIGHT;
pub const LUT_SIZE: usize = 64;

pub const Vec4f = @Vector(4, f32);
pub const Vec4i = @Vector(4, i32);

pub const KeyMode = enum {
    green_screen,
    blue_screen,
};

pub const KeyParams = struct {
    mode: KeyMode,
    key_cb: f32,
    key_cr: f32,
    t_inner: f32,
    t_outer: f32,
    despill_strength: f32,
};

pub const KeyerWorkspace = struct {
    src_rgba: [PIXELS * 4]u8 = undefined,
    bg_rgba: [PIXELS * 4]u8 = undefined,
    out_rgba: [PIXELS * 4]u8 = undefined,
    raw_alpha: [PIXELS]u8 = undefined,
    eroded_alpha: [PIXELS]u8 = undefined,
    clean_alpha: [PIXELS]u8 = undefined,
    chroma_lut: [LUT_SIZE * LUT_SIZE]u8 = undefined,
    spill_removed_sum: u64 = 0,
};

inline fn clampByteF32(v: f32) u8 {
    if (v <= 0.0) return 0;
    if (v >= 255.0) return 255;
    return @intFromFloat(v + 0.5);
}

inline fn clampVec4ToU8(v: Vec4f) [4]u8 {
    const zero: Vec4f = @splat(0.0);
    const maxv: Vec4f = @splat(255.0);
    const half: Vec4f = @splat(0.5);
    const clamped = @min(maxv, @max(zero, v + half));
    const ints: Vec4i = @intFromFloat(clamped);
    return .{
        @intCast(ints[0]),
        @intCast(ints[1]),
        @intCast(ints[2]),
        @intCast(ints[3]),
    };
}

/// Builds a 64x64 2D (Cb, Cr) chroma-distance LUT mapping quantized chroma bins to alpha [0..255].
pub fn buildChromaLut(ws: *KeyerWorkspace, p: KeyParams) void {
    const inv_span = 1.0 / @max(1.0, p.t_outer - p.t_inner);
    for (0..LUT_SIZE) |iy| {
        const cr = (@as(f32, @floatFromInt(iy)) + 0.5) * (256.0 / @as(f32, LUT_SIZE));
        const dcr = (cr - p.key_cr) * 1.15;
        for (0..LUT_SIZE) |ix| {
            const cb = (@as(f32, @floatFromInt(ix)) + 0.5) * (256.0 / @as(f32, LUT_SIZE));
            const dcb = (cb - p.key_cb) * 0.95;
            const dist = @sqrt(dcb * dcb + dcr * dcr);
            const t = std.math.clamp((dist - p.t_inner) * inv_span, 0.0, 1.0);
            // Smoothstep curve for natural semi-transparent matte edge
            const smooth = t * t * (3.0 - 2.0 * t);
            ws.chroma_lut[iy * LUT_SIZE + ix] = clampByteF32(smooth * 255.0);
        }
    }
}

/// Synthesizes a realistic studio chroma-key frame with:
/// - Unevenly lit green or blue cyclorama backdrop
/// - Solid foreground figure (skin, jacket, emblem)
/// - Translucent hair/shoulder fringe with color spill contamination
pub fn synthesizeStudioFrame(ws: *KeyerWorkspace, mode: KeyMode, variant: usize) void {
    const v_f: f32 = @floatFromInt(variant);
    for (0..HEIGHT) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..WIDTH) |x| {
            const fx: f32 = @floatFromInt(x);
            const idx = (y * WIDTH + x) * 4;

            // Background cyclorama with subtle lighting falloff
            const vig = 1.0 - 0.000022 * ((fx - 64.0) * (fx - 64.0) + (fy - 40.0) * (fy - 40.0));
            var r_bg: f32 = undefined;
            var g_bg: f32 = undefined;
            var b_bg: f32 = undefined;
            if (mode == .green_screen) {
                r_bg = (22.0 + v_f * 3.0) * vig;
                g_bg = (205.0 - v_f * 4.0) * vig;
                b_bg = (34.0 + v_f * 2.0) * vig;
            } else {
                r_bg = (24.0 + v_f * 2.0) * vig;
                g_bg = (52.0 + v_f * 3.0) * vig;
                b_bg = (212.0 - v_f * 4.0) * vig;
            }

            // Foreground silhouette: torso ellipse + head circle + soft hair fringe
            const hx = fx - (64.0 + v_f * 3.0);
            const hy = fy - 34.0;
            const head_d = @sqrt(hx * hx + hy * hy);
            const tx = (fx - (64.0 + v_f * 3.0)) * 0.72;
            const ty = (fy - 86.0) * 0.55;
            const torso_d = @sqrt(tx * tx + ty * ty);

            const min_d = @min(head_d - 20.0, torso_d - 22.0);
            // Coverage: 1 inside foreground, smooth transition over [-3.5, +3.5] fringe
            const cov = std.math.clamp((3.5 - min_d) / 7.0, 0.0, 1.0);

            // Foreground color (warm skin on head, crimson/slate jacket on torso)
            var r_fg: f32 = 212.0 - hy * 0.6;
            var g_fg: f32 = 156.0 - hy * 0.4;
            var b_fg: f32 = 128.0;
            if (fy > 54.0) {
                r_fg = 178.0 + @sin(fx * 0.15) * 18.0;
                g_fg = 64.0 + @cos(fy * 0.12) * 10.0;
                b_fg = 76.0;
            }

            // Edge spill bounce from backdrop onto foreground rim
            const rim = std.math.clamp(1.0 - @abs(min_d) / 5.0, 0.0, 1.0);
            if (mode == .green_screen) {
                g_fg += rim * 42.0;
            } else {
                b_fg += rim * 42.0;
            }

            const r = r_fg * cov + r_bg * (1.0 - cov);
            const g = g_fg * cov + g_bg * (1.0 - cov);
            const b = b_fg * cov + b_bg * (1.0 - cov);

            ws.src_rgba[idx + 0] = clampByteF32(r);
            ws.src_rgba[idx + 1] = clampByteF32(g);
            ws.src_rgba[idx + 2] = clampByteF32(b);
            ws.src_rgba[idx + 3] = 255;

            // Synthetic replacement backdrop (warm sunset studio gradient + grid)
            const grid: f32 = if (((x >> 3) + (y >> 3)) & 1 == 0) 14.0 else 0.0;
            ws.bg_rgba[idx + 0] = clampByteF32(45.0 + fx * 0.9 + grid);
            ws.bg_rgba[idx + 1] = clampByteF32(36.0 + fy * 1.1 + grid);
            ws.bg_rgba[idx + 2] = clampByteF32(82.0 + (128.0 - fx) * 0.7);
            ws.bg_rgba[idx + 3] = 255;
        }
    }
}

/// Extracts raw alpha matte using SIMD128 RGB -> YCbCr conversion + 2D chroma distance LUT.
pub fn extractAlphaMatteSimd(ws: *KeyerWorkspace, p: KeyParams) void {
    // BT.601 RGB -> Cb/Cr coefficients for 4 pixels at once
    const k_cb_r: Vec4f = @splat(-0.168736);
    const k_cb_g: Vec4f = @splat(-0.331264);
    const k_cb_b: Vec4f = @splat(0.5);
    const k_cr_r: Vec4f = @splat(0.5);
    const k_cr_g: Vec4f = @splat(-0.418688);
    const k_cr_b: Vec4f = @splat(-0.081312);
    const k_128: Vec4f = @splat(128.0);
    const k_key_cb: Vec4f = @splat(p.key_cb);
    const k_key_cr: Vec4f = @splat(p.key_cr);
    const k_scale_cb: Vec4f = @splat(0.95);
    const k_scale_cr: Vec4f = @splat(1.15);
    const k_lut_scale: Vec4f = @splat(0.25); // 64 / 256
    const k_zero: Vec4f = @splat(0.0);
    const k_lut_max: Vec4f = @splat(@as(f32, LUT_SIZE - 1));
    const k_inner: Vec4f = @splat(p.t_inner);
    const k_inv_span: Vec4f = @splat(1.0 / @max(1.0, p.t_outer - p.t_inner));
    const k_one: Vec4f = @splat(1.0);
    const k_255: Vec4f = @splat(255.0);

    var i: usize = 0;
    while (i + 3 < PIXELS) : (i += 4) {
        const b0 = i * 4;
        const r: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 0]),
            @floatFromInt(ws.src_rgba[b0 + 4]),
            @floatFromInt(ws.src_rgba[b0 + 8]),
            @floatFromInt(ws.src_rgba[b0 + 12]),
        };
        const g: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 1]),
            @floatFromInt(ws.src_rgba[b0 + 5]),
            @floatFromInt(ws.src_rgba[b0 + 9]),
            @floatFromInt(ws.src_rgba[b0 + 13]),
        };
        const b: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 2]),
            @floatFromInt(ws.src_rgba[b0 + 6]),
            @floatFromInt(ws.src_rgba[b0 + 10]),
            @floatFromInt(ws.src_rgba[b0 + 14]),
        };

        const cb = k_128 + r * k_cb_r + g * k_cb_g + b * k_cb_b;
        const cr = k_128 + r * k_cr_r + g * k_cr_g + b * k_cr_b;

        // Quantize to 2D LUT coordinates via saturating float-to-int
        const lx_f = @min(k_lut_max, @max(k_zero, cb * k_lut_scale));
        const ly_f = @min(k_lut_max, @max(k_zero, cr * k_lut_scale));
        const lx: Vec4i = @intFromFloat(lx_f);
        const ly: Vec4i = @intFromFloat(ly_f);

        // Also compute exact SIMD Euclidean chroma distance and average with LUT entry
        const dcb = (cb - k_key_cb) * k_scale_cb;
        const dcr = (cr - k_key_cr) * k_scale_cr;
        const dist = @sqrt(dcb * dcb + dcr * dcr);
        const t = @min(k_one, @max(k_zero, (dist - k_inner) * k_inv_span));
        const exact_alpha = t * t * (@as(Vec4f, @splat(3.0)) - @as(Vec4f, @splat(2.0)) * t) * k_255;
        const exact_u8 = clampVec4ToU8(exact_alpha);

        inline for (0..4) |k| {
            const lut_idx = @as(usize, @intCast(ly[k])) * LUT_SIZE + @as(usize, @intCast(lx[k]));
            const lut_a: u16 = ws.chroma_lut[lut_idx];
            const ex_a: u16 = exact_u8[k];
            // If exact is completely keyed (0) or solid (255), preserve exact endpoint
            if (ex_a == 0 or ex_a == 255) {
                ws.raw_alpha[i + k] = @intCast(ex_a);
            } else {
                ws.raw_alpha[i + k] = @intCast((lut_a + ex_a) >> 1);
            }
        }
    }
}

/// 3x3 morphological matte erode followed by 3x3 dilate-feather to suppress speckle noise.
pub fn morphologicalMatteClean(ws: *KeyerWorkspace) void {
    // Pass 1: 3x3 erode (conservative inward shrink by 1px on noisy fringe)
    for (0..HEIGHT) |y| {
        const y0 = if (y > 0) y - 1 else 0;
        const y2 = if (y + 1 < HEIGHT) y + 1 else HEIGHT - 1;
        for (0..WIDTH) |x| {
            const x0 = if (x > 0) x - 1 else 0;
            const x2 = if (x + 1 < WIDTH) x + 1 else WIDTH - 1;
            var m: u8 = ws.raw_alpha[y * WIDTH + x];
            m = @min(m, ws.raw_alpha[y0 * WIDTH + x]);
            m = @min(m, ws.raw_alpha[y2 * WIDTH + x]);
            m = @min(m, ws.raw_alpha[y * WIDTH + x0]);
            m = @min(m, ws.raw_alpha[y * WIDTH + x2]);
            // Blend 50% with center to avoid harsh hard shrinkage
            const center: u16 = ws.raw_alpha[y * WIDTH + x];
            ws.eroded_alpha[y * WIDTH + x] = @intCast((center + @as(u16, m)) >> 1);
        }
    }

    // Pass 2: 3x3 feather on interior semi-transparent matte edges
    for (0..HEIGHT) |y| {
        const y0 = if (y > 0) y - 1 else 0;
        const y2 = if (y + 1 < HEIGHT) y + 1 else HEIGHT - 1;
        for (0..WIDTH) |x| {
            const x0 = if (x > 0) x - 1 else 0;
            const x2 = if (x + 1 < WIDTH) x + 1 else WIDTH - 1;
            const c = ws.eroded_alpha[y * WIDTH + x];
            if (c == 0 or c == 255) {
                ws.clean_alpha[y * WIDTH + x] = c;
            } else {
                var sum: u32 = @as(u32, c) * 2;
                sum += ws.eroded_alpha[y0 * WIDTH + x];
                sum += ws.eroded_alpha[y2 * WIDTH + x];
                sum += ws.eroded_alpha[y * WIDTH + x0];
                sum += ws.eroded_alpha[y * WIDTH + x2];
                sum += ws.eroded_alpha[y0 * WIDTH + x0];
                sum += ws.eroded_alpha[y2 * WIDTH + x2];
                ws.clean_alpha[y * WIDTH + x] = @intCast(sum >> 3);
            }
        }
    }
}

/// Applies spill neutralization on foreground/fringe pixels and composites over replacement backdrop.
pub fn despillAndCompositeSimd(ws: *KeyerWorkspace, p: KeyParams) void {
    const k_inv255: Vec4f = @splat(1.0 / 255.0);
    const k_one: Vec4f = @splat(1.0);
    const k_zero: Vec4f = @splat(0.0);
    const k_strength: Vec4f = @splat(p.despill_strength);
    const k_half: Vec4f = @splat(0.5);
    const k_bias: Vec4f = @splat(4.0);

    var i: usize = 0;
    while (i + 3 < PIXELS) : (i += 4) {
        const b0 = i * 4;
        var r_fg: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 0]),
            @floatFromInt(ws.src_rgba[b0 + 4]),
            @floatFromInt(ws.src_rgba[b0 + 8]),
            @floatFromInt(ws.src_rgba[b0 + 12]),
        };
        var g_fg: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 1]),
            @floatFromInt(ws.src_rgba[b0 + 5]),
            @floatFromInt(ws.src_rgba[b0 + 9]),
            @floatFromInt(ws.src_rgba[b0 + 13]),
        };
        var b_fg: Vec4f = .{
            @floatFromInt(ws.src_rgba[b0 + 2]),
            @floatFromInt(ws.src_rgba[b0 + 6]),
            @floatFromInt(ws.src_rgba[b0 + 10]),
            @floatFromInt(ws.src_rgba[b0 + 14]),
        };

        const alpha_v: Vec4f = .{
            @floatFromInt(ws.clean_alpha[i + 0]),
            @floatFromInt(ws.clean_alpha[i + 1]),
            @floatFromInt(ws.clean_alpha[i + 2]),
            @floatFromInt(ws.clean_alpha[i + 3]),
        };
        const a = alpha_v * k_inv255;
        const inv_a = k_one - a;

        // Despill excess key color channel
        if (p.mode == .green_screen) {
            const limit = (r_fg * @as(Vec4f, @splat(0.55)) + b_fg * @as(Vec4f, @splat(0.45))) + k_bias;
            const excess = @max(k_zero, g_fg - limit) * k_strength;
            g_fg -= excess;
            r_fg += excess * @as(Vec4f, @splat(0.20));
            b_fg += excess * @as(Vec4f, @splat(0.15));
            const ex_i: Vec4i = @intFromFloat(excess);
            ws.spill_removed_sum += @intCast(ex_i[0] + ex_i[1] + ex_i[2] + ex_i[3]);
        } else {
            const limit = (r_fg + g_fg) * k_half + k_bias;
            const excess = @max(k_zero, b_fg - limit) * k_strength;
            b_fg -= excess;
            r_fg += excess * @as(Vec4f, @splat(0.18));
            g_fg += excess * @as(Vec4f, @splat(0.18));
            const ex_i: Vec4i = @intFromFloat(excess);
            ws.spill_removed_sum += @intCast(ex_i[0] + ex_i[1] + ex_i[2] + ex_i[3]);
        }

        const r_bg: Vec4f = .{
            @floatFromInt(ws.bg_rgba[b0 + 0]),
            @floatFromInt(ws.bg_rgba[b0 + 4]),
            @floatFromInt(ws.bg_rgba[b0 + 8]),
            @floatFromInt(ws.bg_rgba[b0 + 12]),
        };
        const g_bg: Vec4f = .{
            @floatFromInt(ws.bg_rgba[b0 + 1]),
            @floatFromInt(ws.bg_rgba[b0 + 5]),
            @floatFromInt(ws.bg_rgba[b0 + 9]),
            @floatFromInt(ws.bg_rgba[b0 + 13]),
        };
        const b_bg: Vec4f = .{
            @floatFromInt(ws.bg_rgba[b0 + 2]),
            @floatFromInt(ws.bg_rgba[b0 + 6]),
            @floatFromInt(ws.bg_rgba[b0 + 10]),
            @floatFromInt(ws.bg_rgba[b0 + 14]),
        };

        const out_r = clampVec4ToU8(r_fg * a + r_bg * inv_a);
        const out_g = clampVec4ToU8(g_fg * a + g_bg * inv_a);
        const out_b = clampVec4ToU8(b_fg * a + b_bg * inv_a);

        inline for (0..4) |k| {
            const off = (i + k) * 4;
            ws.out_rgba[off + 0] = out_r[k];
            ws.out_rgba[off + 1] = out_g[k];
            ws.out_rgba[off + 2] = out_b[k];
            ws.out_rgba[off + 3] = 255;
        }
    }
}
