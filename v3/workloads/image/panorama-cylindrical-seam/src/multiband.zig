const std = @import("std");
const types = @import("types.zig");

const PYR_LEVELS: usize = 4;

const BandPlane = struct {
    w: usize,
    h: usize,
    data: []f32,

    fn init(alloc: std.mem.Allocator, w: usize, h: usize) !BandPlane {
        const d = try alloc.alloc(f32, w * h);
        @memset(d, 0.0);
        return .{ .w = w, .h = h, .data = d };
    }
};

// Separable 5-tap Burt-Adelson Gaussian blur [1, 4, 6, 4, 1] / 16 with SIMD inner loop
fn blur5Tap(src: *const BandPlane, tmp: *BandPlane, dst: *BandPlane) void {
    const w = src.w;
    const h = src.h;
    const k0: f32 = 1.0 / 16.0;
    const k1: f32 = 4.0 / 16.0;
    const k2: f32 = 6.0 / 16.0;
    const vk0: types.Vec4f = @splat(k0);
    const vk1: types.Vec4f = @splat(k1);
    const vk2: types.Vec4f = @splat(k2);

    // Horizontal pass
    for (0..h) |y| {
        const row = y * w;
        for (0..w) |x| {
            if (x >= 2 and x + 6 <= w and (x & 3) == 2) {
                // Vectorized 4-wide interior
                const v_m2: types.Vec4f = src.data[row + x - 2 ..][0..4].*;
                const v_m1: types.Vec4f = src.data[row + x - 1 ..][0..4].*;
                const v_0: types.Vec4f = src.data[row + x ..][0..4].*;
                const v_p1: types.Vec4f = src.data[row + x + 1 ..][0..4].*;
                const v_p2: types.Vec4f = src.data[row + x + 2 ..][0..4].*;
                tmp.data[row + x ..][0..4].* = (v_m2 + v_p2) * vk0 + (v_m1 + v_p1) * vk1 + v_0 * vk2;
            } else {
                const xi: i32 = @intCast(x);
                const wm1: i32 = @intCast(w - 1);
                const xm2: usize = @intCast(types.clampi(xi - 2, 0, wm1));
                const xm1: usize = @intCast(types.clampi(xi - 1, 0, wm1));
                const xp1: usize = @intCast(types.clampi(xi + 1, 0, wm1));
                const xp2: usize = @intCast(types.clampi(xi + 2, 0, wm1));
                tmp.data[row + x] = (src.data[row + xm2] + src.data[row + xp2]) * k0 +
                    (src.data[row + xm1] + src.data[row + xp1]) * k1 +
                    src.data[row + x] * k2;
            }
        }
    }

    // Vertical pass
    const hm1: i32 = @intCast(h - 1);
    for (0..h) |y| {
        const yi: i32 = @intCast(y);
        const ym2: usize = @intCast(types.clampi(yi - 2, 0, hm1));
        const ym1: usize = @intCast(types.clampi(yi - 1, 0, hm1));
        const yp1: usize = @intCast(types.clampi(yi + 1, 0, hm1));
        const yp2: usize = @intCast(types.clampi(yi + 2, 0, hm1));

        const r_m2 = ym2 * w;
        const r_m1 = ym1 * w;
        const r_0 = y * w;
        const r_p1 = yp1 * w;
        const r_p2 = yp2 * w;

        var x: usize = 0;
        while (x + 4 <= w) : (x += 4) {
            const v_m2: types.Vec4f = tmp.data[r_m2 + x ..][0..4].*;
            const v_m1: types.Vec4f = tmp.data[r_m1 + x ..][0..4].*;
            const v_0: types.Vec4f = tmp.data[r_0 + x ..][0..4].*;
            const v_p1: types.Vec4f = tmp.data[r_p1 + x ..][0..4].*;
            const v_p2: types.Vec4f = tmp.data[r_p2 + x ..][0..4].*;
            dst.data[r_0 + x ..][0..4].* = (v_m2 + v_p2) * vk0 + (v_m1 + v_p1) * vk1 + v_0 * vk2;
        }
        while (x < w) : (x += 1) {
            dst.data[r_0 + x] = (tmp.data[r_m2 + x] + tmp.data[r_p2 + x]) * k0 +
                (tmp.data[r_m1 + x] + tmp.data[r_p1 + x]) * k1 +
                tmp.data[r_0 + x] * k2;
        }
    }
}

fn downsample2(src: *const BandPlane, dst: *BandPlane) void {
    for (0..dst.h) |y| {
        const sy = @min(y * 2, src.h - 1);
        for (0..dst.w) |x| {
            const sx = @min(x * 2, src.w - 1);
            dst.data[y * dst.w + x] = src.data[sy * src.w + sx];
        }
    }
}

fn upsampleBilinear(src: *const BandPlane, dst: *BandPlane) void {
    for (0..dst.h) |y| {
        const fy = @as(f32, @floatFromInt(y)) * 0.5;
        const y0: usize = @min(@as(usize, @intFromFloat(fy)), src.h - 1);
        const y1: usize = @min(y0 + 1, src.h - 1);
        const wy = fy - @as(f32, @floatFromInt(y0));
        for (0..dst.w) |x| {
            const fx = @as(f32, @floatFromInt(x)) * 0.5;
            const x0: usize = @min(@as(usize, @intFromFloat(fx)), src.w - 1);
            const x1: usize = @min(x0 + 1, src.w - 1);
            const wx = fx - @as(f32, @floatFromInt(x0));

            const v00 = src.data[y0 * src.w + x0];
            const v10 = src.data[y0 * src.w + x1];
            const v01 = src.data[y1 * src.w + x0];
            const v11 = src.data[y1 * src.w + x1];
            const top = v00 + (v10 - v00) * wx;
            const bot = v01 + (v11 - v01) * wx;
            dst.data[y * dst.w + x] = top + (bot - top) * wy;
        }
    }
}

// Burt & Adelson 4-band Multi-Band Laplacian Pyramid Blender over the global cylindrical canvas
pub fn multibandBlend(
    alloc: std.mem.Allocator,
    frames: *const [types.NUM_FRAMES]types.WarpedFrame,
    pano_w: usize,
    pano_h: usize,
) !types.ImageRGBF {
    var lvl_w: [PYR_LEVELS]usize = undefined;
    var lvl_h: [PYR_LEVELS]usize = undefined;
    lvl_w[0] = pano_w;
    lvl_h[0] = pano_h;
    for (1..PYR_LEVELS) |l| {
        lvl_w[l] = @max(1, (lvl_w[l - 1] + 1) / 2);
        lvl_h[l] = @max(1, (lvl_h[l - 1] + 1) / 2);
    }

    // Global accumulators per pyramid band: 3 RGB channels + weight plane
    var acc_r: [PYR_LEVELS]BandPlane = undefined;
    var acc_g: [PYR_LEVELS]BandPlane = undefined;
    var acc_b: [PYR_LEVELS]BandPlane = undefined;
    var acc_w: [PYR_LEVELS]BandPlane = undefined;

    for (0..PYR_LEVELS) |l| {
        acc_r[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        acc_g[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        acc_b[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        acc_w[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
    }

    // Scratch pyramids reused across all frames
    var tmp_lvl: [PYR_LEVELS]BandPlane = undefined;
    var blur_lvl: [PYR_LEVELS]BandPlane = undefined;
    var up_lvl: [PYR_LEVELS]BandPlane = undefined;
    var g_w: [PYR_LEVELS]BandPlane = undefined;
    var g_c: [PYR_LEVELS]BandPlane = undefined;

    for (0..PYR_LEVELS) |l| {
        tmp_lvl[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        blur_lvl[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        up_lvl[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        g_w[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
        g_c[l] = try BandPlane.init(alloc, lvl_w[l], lvl_h[l]);
    }

    for (0..types.NUM_FRAMES) |fi| {
        const f = &frames[fi];

        // 1. Build Gaussian pyramid of the GraphCut seam mask
        @memset(g_w[0].data, 0.0);
        for (0..f.roi.h) |ly| {
            const gy: usize = @intCast(f.roi.y0 + @as(i32, @intCast(ly)));
            const dst_row = gy * pano_w + @as(usize, @intCast(f.roi.x0));
            const src_row = ly * f.roi.w;
            for (0..f.roi.w) |lx| {
                if (f.valid[src_row + lx] != 0 and f.seam[src_row + lx] != 0) {
                    g_w[0].data[dst_row + lx] = 1.0;
                }
            }
        }
        for (0..PYR_LEVELS - 1) |l| {
            blur5Tap(&g_w[l], &tmp_lvl[l], &blur_lvl[l]);
            downsample2(&blur_lvl[l], &g_w[l + 1]);
        }

        // Accumulate mask weights per band
        for (0..PYR_LEVELS) |l| {
            const n = lvl_w[l] * lvl_h[l];
            for (0..n) |i| {
                acc_w[l].data[i] += g_w[l].data[i];
            }
        }

        // 2. For each color channel (R, G, B), build Laplacian pyramid & accumulate weighted bands
        inline for (0..3) |ch| {
            const src_plane = switch (ch) {
                0 => f.img.r,
                1 => f.img.g,
                else => f.img.b,
            };
            const acc_ch = switch (ch) {
                0 => &acc_r,
                1 => &acc_g,
                else => &acc_b,
            };

            @memset(g_c[0].data, 0.0);
            for (0..f.roi.h) |ly| {
                const gy: usize = @intCast(f.roi.y0 + @as(i32, @intCast(ly)));
                const dst_row = gy * pano_w + @as(usize, @intCast(f.roi.x0));
                const src_row = ly * f.roi.w;
                for (0..f.roi.w) |lx| {
                    if (f.valid[src_row + lx] != 0) {
                        g_c[0].data[dst_row + lx] = src_plane[src_row + lx];
                    }
                }
            }

            for (0..PYR_LEVELS - 1) |l| {
                blur5Tap(&g_c[l], &tmp_lvl[l], &blur_lvl[l]);
                downsample2(&blur_lvl[l], &g_c[l + 1]);
                upsampleBilinear(&g_c[l + 1], &up_lvl[l]);

                const n = lvl_w[l] * lvl_h[l];
                var i: usize = 0;
                while (i + 4 <= n) : (i += 4) {
                    const vc: types.Vec4f = g_c[l].data[i..][0..4].*;
                    const vu: types.Vec4f = up_lvl[l].data[i..][0..4].*;
                    const vw: types.Vec4f = g_w[l].data[i..][0..4].*;
                    const va: types.Vec4f = acc_ch[l].data[i..][0..4].*;
                    acc_ch[l].data[i..][0..4].* = va + (vc - vu) * vw;
                }
                while (i < n) : (i += 1) {
                    acc_ch[l].data[i] += (g_c[l].data[i] - up_lvl[l].data[i]) * g_w[l].data[i];
                }
            }

            // Coarsest baseband level
            const last = PYR_LEVELS - 1;
            const nl = lvl_w[last] * lvl_h[last];
            for (0..nl) |i| {
                acc_ch[last].data[i] += g_c[last].data[i] * g_w[last].data[i];
            }
        }
    }

    // 3. Normalize each accumulated Laplacian band by its weight and collapse pyramid top-down
    const out = try types.ImageRGBF.init(alloc, pano_w, pano_h);
    inline for (0..3) |ch| {
        const acc_ch = switch (ch) {
            0 => &acc_r,
            1 => &acc_g,
            else => &acc_b,
        };
        const out_plane = switch (ch) {
            0 => out.r,
            1 => out.g,
            else => out.b,
        };

        for (0..PYR_LEVELS) |l| {
            const n = lvl_w[l] * lvl_h[l];
            for (0..n) |i| {
                const wt = acc_w[l].data[i];
                if (wt > 1e-5) {
                    acc_ch[l].data[i] /= wt;
                } else {
                    acc_ch[l].data[i] = 0.0;
                }
            }
        }

        // Collapse from coarsest to finest
        var lvl: usize = PYR_LEVELS - 1;
        while (lvl > 0) {
            lvl -= 1;
            upsampleBilinear(&acc_ch[lvl + 1], &up_lvl[lvl]);
            const n = lvl_w[lvl] * lvl_h[lvl];
            var i: usize = 0;
            while (i + 4 <= n) : (i += 4) {
                const vl: types.Vec4f = acc_ch[lvl].data[i..][0..4].*;
                const vu: types.Vec4f = up_lvl[lvl].data[i..][0..4].*;
                acc_ch[lvl].data[i..][0..4].* = vl + vu;
            }
            while (i < n) : (i += 1) {
                acc_ch[lvl].data[i] += up_lvl[lvl].data[i];
            }
        }

        const n0 = pano_w * pano_h;
        var i: usize = 0;
        while (i + 4 <= n0) : (i += 4) {
            const v: types.Vec4f = acc_ch[0].data[i..][0..4].*;
            out_plane[i..][0..4].* = types.simdClamp01(v);
        }
        while (i < n0) : (i += 1) {
            out_plane[i] = types.clampf(acc_ch[0].data[i], 0.0, 1.0);
        }
    }

    return out;
}
