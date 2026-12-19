const std = @import("std");

pub const Vec16i = @Vector(16, i32);
pub const Vec16u = @Vector(16, u32);
pub const Vec16f = @Vector(16, f32);

pub const Bc1Block = extern struct {
    c0: u16,
    c1: u16,
    indices: u32,
};

inline fn expand565(c: u16) [3]i32 {
    const r5: i32 = @intCast((c >> 11) & 0x1F);
    const g6: i32 = @intCast((c >> 5) & 0x3F);
    const b5: i32 = @intCast(c & 0x1F);
    return .{
        (r5 << 3) | (r5 >> 2),
        (g6 << 2) | (g6 >> 4),
        (b5 << 3) | (b5 >> 2),
    };
}

inline fn pack565(r_in: i32, g_in: i32, b_in: i32) u16 {
    const rc = std.math.clamp(r_in, 0, 255);
    const gc = std.math.clamp(g_in, 0, 255);
    const bc = std.math.clamp(b_in, 0, 255);
    const r: u16 = @intCast(@divTrunc(rc * 31 + 127, 255));
    const g: u16 = @intCast(@divTrunc(gc * 63 + 127, 255));
    const b: u16 = @intCast(@divTrunc(bc * 31 + 127, 255));
    return (r << 11) | (g << 5) | b;
}

inline fn evalPalette4(c0: u16, c1: u16) [4][3]i32 {
    const p0 = expand565(c0);
    const p1 = expand565(c1);
    if (c0 > c1) {
        return .{
            p0,
            p1,
            .{
                @divTrunc(2 * p0[0] + p1[0] + 1, 3),
                @divTrunc(2 * p0[1] + p1[1] + 1, 3),
                @divTrunc(2 * p0[2] + p1[2] + 1, 3),
            },
            .{
                @divTrunc(p0[0] + 2 * p1[0] + 1, 3),
                @divTrunc(p0[1] + 2 * p1[1] + 1, 3),
                @divTrunc(p0[2] + 2 * p1[2] + 1, 3),
            },
        };
    } else {
        return .{
            p0,
            p1,
            .{
                (p0[0] + p1[0]) >> 1,
                (p0[1] + p1[1]) >> 1,
                (p0[2] + p1[2]) >> 1,
            },
            .{ 0, 0, 0 },
        };
    }
}

/// Vectorized SIMD128 squared-error evaluation over all 16 pixels in a 4x4 block.
fn matchPaletteSimd(
    vr: Vec16i,
    vg: Vec16i,
    vb: Vec16i,
    pal: [4][3]i32,
) struct { indices: u32, sse: u64 } {
    const pr0: Vec16i = @splat(pal[0][0]);
    const pg0: Vec16i = @splat(pal[0][1]);
    const pb0: Vec16i = @splat(pal[0][2]);
    const dr0 = vr - pr0;
    const dg0 = vg - pg0;
    const db0 = vb - pb0;
    var best_err = dr0 * dr0 + dg0 * dg0 + db0 * db0;
    var best_idx: Vec16i = @splat(0);

    inline for (1..4) |k| {
        const pr: Vec16i = @splat(pal[k][0]);
        const pg: Vec16i = @splat(pal[k][1]);
        const pb: Vec16i = @splat(pal[k][2]);
        const dr = vr - pr;
        const dg = vg - pg;
        const db = vb - pb;
        const err = dr * dr + dg * dg + db * db;
        const mask = err < best_err;
        best_err = @select(i32, mask, err, best_err);
        best_idx = @select(i32, mask, @as(Vec16i, @splat(@as(i32, @intCast(k)))), best_idx);
    }

    const total_sse: u64 = @intCast(@reduce(.Add, best_err));
    const idx_arr: [16]i32 = best_idx;
    var packed_idx: u32 = 0;
    for (0..16) |i| {
        const code: u32 = @intCast(idx_arr[i] & 3);
        packed_idx |= code << @intCast(i * 2);
    }
    return .{ .indices = packed_idx, .sse = total_sse };
}

fn pcaEndpoints(vr: Vec16i, vg: Vec16i, vb: Vec16i) struct { c0: u16, c1: u16 } {
    const sum_r: f32 = @floatFromInt(@reduce(.Add, vr));
    const sum_g: f32 = @floatFromInt(@reduce(.Add, vg));
    const sum_b: f32 = @floatFromInt(@reduce(.Add, vb));
    const mean_r = sum_r / 16.0;
    const mean_g = sum_g / 16.0;
    const mean_b = sum_b / 16.0;

    var fr: Vec16f = @floatFromInt(vr);
    var fg: Vec16f = @floatFromInt(vg);
    var fb: Vec16f = @floatFromInt(vb);
    fr -= @as(Vec16f, @splat(mean_r));
    fg -= @as(Vec16f, @splat(mean_g));
    fb -= @as(Vec16f, @splat(mean_b));

    // Covariance matrix elements
    const cxx = @reduce(.Add, fr * fr);
    const cyy = @reduce(.Add, fg * fg);
    const czz = @reduce(.Add, fb * fb);
    const cxy = @reduce(.Add, fr * fg);
    const cxz = @reduce(.Add, fr * fb);
    const cyz = @reduce(.Add, fg * fb);

    // 6-step power iteration for dominant eigenvector
    var ax: f32 = 1.0;
    var ay: f32 = 1.0;
    var az: f32 = 1.0;
    for (0..6) |_| {
        const nx = cxx * ax + cxy * ay + cxz * az;
        const ny = cxy * ax + cyy * ay + cyz * az;
        const nz = cxz * ax + cyz * ay + czz * az;
        const mag = @sqrt(nx * nx + ny * ny + nz * nz);
        if (mag < 1e-6) break;
        ax = nx / mag;
        ay = ny / mag;
        az = nz / mag;
    }

    const proj = fr * @as(Vec16f, @splat(ax)) + fg * @as(Vec16f, @splat(ay)) + fb * @as(Vec16f, @splat(az));
    const proj_arr: [16]f32 = proj;
    var min_p: f32 = proj_arr[0];
    var max_p: f32 = proj_arr[0];
    var min_i: usize = 0;
    var max_i: usize = 0;
    for (1..16) |i| {
        if (proj_arr[i] < min_p) {
            min_p = proj_arr[i];
            min_i = i;
        }
        if (proj_arr[i] > max_p) {
            max_p = proj_arr[i];
            max_i = i;
        }
    }

    const r_arr: [16]i32 = vr;
    const g_arr: [16]i32 = vg;
    const b_arr: [16]i32 = vb;
    var c0 = pack565(r_arr[max_i], g_arr[max_i], b_arr[max_i]);
    var c1 = pack565(r_arr[min_i], g_arr[min_i], b_arr[min_i]);
    if (c0 < c1) {
        const tmp = c0;
        c0 = c1;
        c1 = tmp;
    }
    return .{ .c0 = c0, .c1 = c1 };
}

fn refineLeastSquares(
    vr: Vec16i,
    vg: Vec16i,
    vb: Vec16i,
    indices: u32,
) ?struct { c0: u16, c1: u16 } {
    // BC1 weights for selectors 0,1,2,3 in 4-color mode: w0 = 3,0,2,1 (divided by 3)
    const w0_lut = [4]f32{ 3.0, 0.0, 2.0, 1.0 };
    const w1_lut = [4]f32{ 0.0, 3.0, 1.0, 2.0 };

    const r_arr: [16]i32 = vr;
    const g_arr: [16]i32 = vg;
    const b_arr: [16]i32 = vb;

    var aa: f32 = 0.0;
    var ab: f32 = 0.0;
    var bb: f32 = 0.0;
    var ar: f32 = 0.0;
    var ag: f32 = 0.0;
    var acb: f32 = 0.0;
    var br: f32 = 0.0;
    var bg: f32 = 0.0;
    var bcb: f32 = 0.0;

    for (0..16) |i| {
        const code = (indices >> @intCast(i * 2)) & 3;
        const a = w0_lut[code];
        const b = w1_lut[code];
        aa += a * a;
        ab += a * b;
        bb += b * b;
        const fr: f32 = @floatFromInt(r_arr[i]);
        const fg: f32 = @floatFromInt(g_arr[i]);
        const fb: f32 = @floatFromInt(b_arr[i]);
        ar += a * fr;
        ag += a * fg;
        acb += a * fb;
        br += b * fr;
        bg += b * fg;
        bcb += b * fb;
    }

    const det = aa * bb - ab * ab;
    if (@abs(det) < 1e-4) return null;
    const inv_det = 3.0 / det;

    const r0: i32 = @intFromFloat(@round((bb * ar - ab * br) * inv_det));
    const g0: i32 = @intFromFloat(@round((bb * ag - ab * bg) * inv_det));
    const b0: i32 = @intFromFloat(@round((bb * acb - ab * bcb) * inv_det));
    const r1: i32 = @intFromFloat(@round((aa * br - ab * ar) * inv_det));
    const g1: i32 = @intFromFloat(@round((aa * bg - ab * ag) * inv_det));
    const b1: i32 = @intFromFloat(@round((aa * bcb - ab * acb) * inv_det));

    var c0 = pack565(r0, g0, b0);
    var c1 = pack565(r1, g1, b1);
    if (c0 < c1) {
        const tmp = c0;
        c0 = c1;
        c1 = tmp;
    }
    return .{ .c0 = c0, .c1 = c1 };
}

pub fn compressBlockOpaque(vr: Vec16i, vg: Vec16i, vb: Vec16i) Bc1Block {
    const rmin = @reduce(.Min, vr);
    const rmax = @reduce(.Max, vr);
    const gmin = @reduce(.Min, vg);
    const gmax = @reduce(.Max, vg);
    const bmin = @reduce(.Min, vb);
    const bmax = @reduce(.Max, vb);

    if (rmin == rmax and gmin == gmax and bmin == bmax) {
        const c = pack565(rmin, gmin, bmin);
        return .{ .c0 = c, .c1 = c, .indices = 0 };
    }

    const init_ep = pcaEndpoints(vr, vg, vb);
    var best_c0 = init_ep.c0;
    var best_c1 = init_ep.c1;
    var best = matchPaletteSimd(vr, vg, vb, evalPalette4(best_c0, best_c1));

    if (best_c0 == best_c1) {
        return .{ .c0 = best_c0, .c1 = best_c1, .indices = 0 };
    }

    for (0..3) |_| {
        if (refineLeastSquares(vr, vg, vb, best.indices)) |cand| {
            if (cand.c0 == cand.c1) break;
            const res = matchPaletteSimd(vr, vg, vb, evalPalette4(cand.c0, cand.c1));
            if (res.sse < best.sse) {
                best = res;
                best_c0 = cand.c0;
                best_c1 = cand.c1;
            } else {
                break;
            }
        } else break;
    }

    return .{ .c0 = best_c0, .c1 = best_c1, .indices = best.indices };
}

/// 1-bit punch-through alpha BC1 block compression (c0 <= c1 mode).
pub fn compressBlockAlpha(vr: Vec16i, vg: Vec16i, vb: Vec16i, va: Vec16i) Bc1Block {
    const a_arr: [16]i32 = va;
    const r_arr: [16]i32 = vr;
    const g_arr: [16]i32 = vg;
    const b_arr: [16]i32 = vb;

    var min_r: i32 = 255;
    var min_g: i32 = 255;
    var min_b: i32 = 255;
    var max_r: i32 = 0;
    var max_g: i32 = 0;
    var max_b: i32 = 0;
    var opaque_cnt: u32 = 0;

    for (0..16) |i| {
        if (a_arr[i] >= 128) {
            opaque_cnt += 1;
            min_r = @min(min_r, r_arr[i]);
            min_g = @min(min_g, g_arr[i]);
            min_b = @min(min_b, b_arr[i]);
            max_r = @max(max_r, r_arr[i]);
            max_g = @max(max_g, g_arr[i]);
            max_b = @max(max_b, b_arr[i]);
        }
    }

    if (opaque_cnt == 0) {
        return .{ .c0 = 0, .c1 = 0, .indices = 0xFFFFFFFF };
    }

    var c0 = pack565(min_r, min_g, min_b);
    var c1 = pack565(max_r, max_g, max_b);
    if (c0 > c1) {
        const tmp = c0;
        c0 = c1;
        c1 = tmp;
    }

    const pal = evalPalette4(c0, c1);
    var indices: u32 = 0;
    for (0..16) |i| {
        if (a_arr[i] < 128) {
            indices |= @as(u32, 3) << @intCast(i * 2);
        } else {
            var best_k: u32 = 0;
            var best_d: i32 = std.math.maxInt(i32);
            for (0..3) |k| {
                const dr = r_arr[i] - pal[k][0];
                const dg = g_arr[i] - pal[k][1];
                const db = b_arr[i] - pal[k][2];
                const d = dr * dr + dg * dg + db * db;
                if (d < best_d) {
                    best_d = d;
                    best_k = @intCast(k);
                }
            }
            indices |= best_k << @intCast(i * 2);
        }
    }

    return .{ .c0 = c0, .c1 = c1, .indices = indices };
}

pub fn decodeBlock(blk: Bc1Block, out_rgba: *[16 * 4]u8) void {
    const pal = evalPalette4(blk.c0, blk.c1);
    const has_alpha = blk.c0 <= blk.c1;
    for (0..16) |i| {
        const code = (blk.indices >> @intCast(i * 2)) & 3;
        const c = pal[code];
        out_rgba[i * 4 + 0] = @intCast(std.math.clamp(c[0], 0, 255));
        out_rgba[i * 4 + 1] = @intCast(std.math.clamp(c[1], 0, 255));
        out_rgba[i * 4 + 2] = @intCast(std.math.clamp(c[2], 0, 255));
        out_rgba[i * 4 + 3] = if (has_alpha and code == 3) 0 else 255;
    }
}
