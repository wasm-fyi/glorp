// PowerVR2 CLX2 Texture & Shading Processor (TSP):
// Procedural textures, SIMD bilinear filtering, Gouraud modulation,
// modifier-volume shadow attenuation, and sorted translucent alpha blending.
const std = @import("std");
const ta = @import("ta_binner.zig");

pub const TEX_SIZE: usize = 32;
pub const TEX_MASK: usize = 31;
pub const TEX_COUNT: usize = 4;
pub const TEX_BYTES: usize = TEX_SIZE * TEX_SIZE * 4;

pub const TEX_CHECKER: u8 = 0;
pub const TEX_SWIRL: u8 = 1;
pub const TEX_BRICK: u8 = 2;
pub const TEX_GRATE: u8 = 3;

pub const Vec4i = @Vector(4, i32);

inline fn packRgba(r: u8, g: u8, b: u8, a: u8) u32 {
    return (@as(u32, a) << 24) | (@as(u32, b) << 16) | (@as(u32, g) << 8) | @as(u32, r);
}

inline fn unpackVec4(c: u32) Vec4i {
    return .{
        @intCast(c & 0xFF),
        @intCast((c >> 8) & 0xFF),
        @intCast((c >> 16) & 0xFF),
        @intCast((c >> 24) & 0xFF),
    };
}

inline fn packVec4(v: Vec4i) u32 {
    const r: u32 = @intCast(std.math.clamp(v[0], 0, 255));
    const g: u32 = @intCast(std.math.clamp(v[1], 0, 255));
    const b: u32 = @intCast(std.math.clamp(v[2], 0, 255));
    const a: u32 = @intCast(std.math.clamp(v[3], 0, 255));
    return (a << 24) | (b << 16) | (g << 8) | r;
}

pub fn initTextures(vram: []u8) void {
    for (0..TEX_COUNT) |t| {
        const base = ta.TEX_MEM_OFF + t * TEX_BYTES;
        for (0..TEX_SIZE) |y| {
            for (0..TEX_SIZE) |x| {
                const px_off = base + (y * TEX_SIZE + x) * 4;
                var rgba: u32 = 0xFFFFFFFF;
                switch (t) {
                    TEX_CHECKER => {
                        const blk = ((x >> 3) ^ (y >> 3)) & 1;
                        const edge = (x & 7) == 0 or (y & 7) == 0;
                        if (edge) {
                            rgba = packRgba(210, 215, 225, 255);
                        } else if (blk == 0) {
                            rgba = packRgba(230, 220, 200, 255);
                        } else {
                            rgba = packRgba(48, 62, 88, 255);
                        }
                    },
                    TEX_SWIRL => {
                        const dx: i32 = @as(i32, @intCast(x)) - 16;
                        const dy: i32 = @as(i32, @intCast(y)) - 16;
                        const r2: i32 = dx * dx + dy * dy;
                        const ring = ((r2 >> 4) + ((dx + dy) >> 2)) & 3;
                        if (ring == 0 or ring == 1) {
                            rgba = packRgba(255, 112, 32, 255); // Dreamcast orange
                        } else {
                            rgba = packRgba(40, 128, 240, 255); // Cobalt accent
                        }
                    },
                    TEX_BRICK => {
                        const row = y >> 3;
                        const shift_x = (x + ((row & 1) * 8)) & 15;
                        const mortar = (y & 7) == 0 or shift_x == 0;
                        if (mortar) {
                            rgba = packRgba(175, 170, 160, 255);
                        } else {
                            const grain: u8 = @intCast(((x * 13 + y * 29) & 31));
                            rgba = packRgba(165 + grain, 72 + (grain >> 1), 54 + (grain >> 2), 255);
                        }
                    },
                    else => {
                        // TEX_GRATE: lattice bars with transparent punch-through holes
                        const bx = x & 7;
                        const by = y & 7;
                        const is_bar = bx <= 1 or by <= 1;
                        if (is_bar) {
                            const hi: u8 = if (bx == 0 or by == 0) 220 else 145;
                            rgba = packRgba(hi, hi + 10, hi + 20, 255);
                        } else {
                            rgba = packRgba(24, 36, 48, 0);
                        }
                    },
                }
                std.mem.writeInt(u32, vram[px_off..][0..4], rgba, .little);
            }
        }
    }
}

pub inline fn loadTexel(vram: []const u8, tex_id: u8, tx: usize, ty: usize) u32 {
    const tid: usize = @as(usize, tex_id) & 3;
    const off = ta.TEX_MEM_OFF + tid * TEX_BYTES + ((ty & TEX_MASK) * TEX_SIZE + (tx & TEX_MASK)) * 4;
    return std.mem.readInt(u32, vram[off..][0..4], .little);
}

pub fn sampleBilinear(vram: []const u8, tex_id: u8, u_q8: i32, v_q8: i32) Vec4i {
    const u_pos = @max(@as(i32, 0), u_q8);
    const v_pos = @max(@as(i32, 0), v_q8);
    const tx0: usize = @intCast((u_pos >> 8) & 31);
    const ty0: usize = @intCast((v_pos >> 8) & 31);
    const tx1: usize = (tx0 + 1) & TEX_MASK;
    const ty1: usize = (ty0 + 1) & TEX_MASK;

    const fx: i32 = u_pos & 255;
    const fy: i32 = v_pos & 255;
    const ifx: i32 = 256 - fx;
    const ify: i32 = 256 - fy;

    const c00 = unpackVec4(loadTexel(vram, tex_id, tx0, ty0));
    const c10 = unpackVec4(loadTexel(vram, tex_id, tx1, ty0));
    const c01 = unpackVec4(loadTexel(vram, tex_id, tx0, ty1));
    const c11 = unpackVec4(loadTexel(vram, tex_id, tx1, ty1));

    const vfx: Vec4i = @splat(fx);
    const vifx: Vec4i = @splat(ifx);
    const vfy: Vec4i = @splat(fy);
    const vify: Vec4i = @splat(ify);

    const top = c00 * vifx + c10 * vfx;
    const bot = c01 * vifx + c11 * vfx;
    const blended = top * vify + bot * vfy;
    return blended >> @as(@Vector(4, u5), @splat(16));
}

pub fn evalTriangleFragment(
    vram: []const u8,
    tri: *const ta.TriangleObj,
    e0: i64,
    e1: i64,
    e2: i64,
) Vec4i {
    const iw_num = e0 * tri.inv_w[0] + e1 * tri.inv_w[1] + e2 * tri.inv_w[2];
    const safe_iw: i64 = if (iw_num > 0) iw_num else 1;
    const uw_num = e0 * tri.uw[0] + e1 * tri.uw[1] + e2 * tri.uw[2];
    const vw_num = e0 * tri.vw[0] + e1 * tri.vw[1] + e2 * tri.vw[2];

    const u_q8: i32 = @intCast(@divTrunc(uw_num, safe_iw));
    const v_q8: i32 = @intCast(@divTrunc(vw_num, safe_iw));

    const texel = sampleBilinear(vram, tri.tex_id, u_q8, v_q8);

    const area = tri.area2;
    const gr: i32 = @intCast(std.math.clamp(@divTrunc(e0 * tri.r[0] + e1 * tri.r[1] + e2 * tri.r[2], area), 0, 255));
    const gg: i32 = @intCast(std.math.clamp(@divTrunc(e0 * tri.g[0] + e1 * tri.g[1] + e2 * tri.g[2], area), 0, 255));
    const gb: i32 = @intCast(std.math.clamp(@divTrunc(e0 * tri.b[0] + e1 * tri.b[1] + e2 * tri.b[2], area), 0, 255));
    const ga: i32 = @intCast(std.math.clamp(@divTrunc(e0 * tri.a[0] + e1 * tri.a[1] + e2 * tri.a[2], area), 0, 255));

    const gouraud = Vec4i{ gr, gg, gb, ga };
    return (texel * gouraud) >> @as(@Vector(4, u5), @splat(8));
}

pub fn shadeTileDeferred(
    ta_state: *const ta.TaState,
    tile_x: i32,
    tile_y: i32,
    tag_buf: *const [1024]i32,
    stencil_buf: *const [1024]u8,
    color_buf: *[1024]u32,
    stats: *ShadeStats,
) void {
    const base_x = tile_x * ta.TILE_SIZE;
    const base_y = tile_y * ta.TILE_SIZE;

    var ly: i32 = 0;
    while (ly < ta.TILE_SIZE) : (ly += 1) {
        const py = base_y + ly;
        const py_sub: i64 = (@as(i64, py) << ta.SUBPIX_SHIFT) + 8;

        // Procedural horizon/sky gradient for background pixels
        const sky_r: i32 = 22 + @divTrunc(py * 38, ta.SCREEN_H);
        const sky_g: i32 = 34 + @divTrunc(py * 52, ta.SCREEN_H);
        const sky_b: i32 = 68 + @divTrunc(py * 95, ta.SCREEN_H);
        const sky_rgba = packRgba(@intCast(sky_r), @intCast(sky_g), @intCast(sky_b), 255);

        var lx: i32 = 0;
        while (lx < ta.TILE_SIZE) : (lx += 1) {
            const p_idx: usize = @intCast(ly * ta.TILE_SIZE + lx);
            const tag = tag_buf[p_idx];
            if (tag < 0) {
                color_buf[p_idx] = sky_rgba;
                continue;
            }

            stats.non_bg_px += 1;
            const px = base_x + lx;
            const px_sub: i64 = (@as(i64, px) << ta.SUBPIX_SHIFT) + 8;

            const tri = ta_state.triObj(@intCast(tag));
            const e0 = (py_sub - tri.y1) * (tri.x2 - tri.x1) - (px_sub - tri.x1) * (tri.y2 - tri.y1);
            const e1 = (py_sub - tri.y2) * (tri.x0 - tri.x2) - (px_sub - tri.x2) * (tri.y0 - tri.y2);
            const e2 = (py_sub - tri.y0) * (tri.x1 - tri.x0) - (px_sub - tri.x0) * (tri.y1 - tri.y0);

            var shaded = evalTriangleFragment(ta_state.vram, tri, @max(@as(i64, 0), e0), @max(@as(i64, 0), e1), @max(@as(i64, 0), e2));
            shaded[3] = 255;

            if (stencil_buf[p_idx] != 0) {
                // Modifier-volume hardware shadow tint (cool 55% attenuation)
                stats.shadow_px += 1;
                shaded = Vec4i{
                    (shaded[0] * 5) >> 3,
                    (shaded[1] * 5) >> 3,
                    (shaded[2] * 6) >> 3,
                    255,
                };
            }
            color_buf[p_idx] = packVec4(shaded);
        }
    }
}

pub inline fn blendOver(dst_rgba: u32, src: Vec4i) u32 {
    const dst = unpackVec4(dst_rgba);
    const a: i32 = std.math.clamp(src[3], 0, 255);
    const ia: i32 = 255 - a;
    const va: Vec4i = @splat(a);
    const via: Vec4i = @splat(ia);
    var out = @divTrunc(src * va + dst * via, @as(Vec4i, @splat(255)));
    out[3] = 255;
    return packVec4(out);
}

pub const ShadeStats = struct {
    non_bg_px: u64 = 0,
    shadow_px: u64 = 0,
    trans_px: u64 = 0,
};
