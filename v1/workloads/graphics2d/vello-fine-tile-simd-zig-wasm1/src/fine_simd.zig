const std = @import("std");
const flatten = @import("flatten.zig");
const tile_bin = @import("tile_bin.zig");

pub const Vec4f = @Vector(4, f32);
pub const Vec4i = @Vector(4, i32);
pub const Vec4u = @Vector(4, u32);

pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,
};

pub const Brush = union(enum) {
    solid: Color,
    linear: struct {
        x0: f32,
        y0: f32,
        dx: f32, // (x1 - x0) / len^2
        dy: f32, // (y1 - y0) / len^2
        c0: Color,
        c1: Color,
        c2: Color,
    },
    radial: struct {
        cx: f32,
        cy: f32,
        inv_r: f32,
        c0: Color,
        c1: Color,
        c2: Color,
    },
};

pub const Framebuffer = struct {
    // Premultiplied linear RGBA float tiles or planar RGBA channels for fast SIMD128 compositing!
    // Stored in tiled layout [tile_idx][row][col_chunk] for cache-optimal 16x16 SIMD writes.
    r: [tile_bin.WIDTH * tile_bin.HEIGHT]f32 = @splat(0.0),
    g: [tile_bin.WIDTH * tile_bin.HEIGHT]f32 = @splat(0.0),
    b: [tile_bin.WIDTH * tile_bin.HEIGHT]f32 = @splat(0.0),
    a: [tile_bin.WIDTH * tile_bin.HEIGHT]f32 = @splat(0.0),

    pub fn clear(self: *Framebuffer, bg: Color) void {
        const pr = bg.r * bg.a;
        const pg = bg.g * bg.a;
        const pb = bg.b * bg.a;
        @memset(&self.r, pr);
        @memset(&self.g, pg);
        @memset(&self.b, pb);
        @memset(&self.a, bg.a);
    }

    /// Pack premultiplied f32 RGBA framebuffer to RGBA8 u8 buffer using SIMD128 clamping & saturating f2i.
    pub fn packRgba8(self: *const Framebuffer, out: []u8) void {
        const zero: Vec4f = @splat(0.0);
        const scale: Vec4f = @splat(255.0);
        const half: Vec4f = @splat(0.5);
        const n = tile_bin.WIDTH * tile_bin.HEIGHT;

        var i: usize = 0;
        while (i < n) : (i += 4) {
            const vr = @min(@max(@as(Vec4f, self.r[i..][0..4].*), zero), @as(Vec4f, @splat(1.0))) * scale + half;
            const vg = @min(@max(@as(Vec4f, self.g[i..][0..4].*), zero), @as(Vec4f, @splat(1.0))) * scale + half;
            const vb = @min(@max(@as(Vec4f, self.b[i..][0..4].*), zero), @as(Vec4f, @splat(1.0))) * scale + half;
            const va = @min(@max(@as(Vec4f, self.a[i..][0..4].*), zero), @as(Vec4f, @splat(1.0))) * scale + half;

            const ir: Vec4i = @intFromFloat(vr);
            const ig: Vec4i = @intFromFloat(vg);
            const ib: Vec4i = @intFromFloat(vb);
            const ia: Vec4i = @intFromFloat(va);

            inline for (0..4) |lane| {
                const p = (i + lane) * 4;
                out[p + 0] = @intCast(ir[lane]);
                out[p + 1] = @intCast(ig[lane]);
                out[p + 2] = @intCast(ib[lane]);
                out[p + 3] = @intCast(ia[lane]);
            }
        }
    }
};

pub const RenderStats = struct {
    active_tiles: u32 = 0,
    solid_tiles: u32 = 0,
    segments_evaluated: u32 = 0,
};

inline fn clamp01(v: Vec4f) Vec4f {
    return @min(@max(v, @as(Vec4f, @splat(0.0))), @as(Vec4f, @splat(1.0)));
}

/// Evaluate exact 16x16 analytic area coverage for a single tile using SIMD128 (`@Vector(4, f32)`).
/// Stores 16 rows x 4 SIMD chunks (64 Vec4f = 256 pixels) of coverage in `[0, 1]` into `cov_out`.
pub fn solveTileCoverageSimd(
    backdrop: i32,
    row_backdrop: *const [16]f32,
    segs: []const tile_bin.TileSegment,
    fill_rule: flatten.FillRule,
    cov_out: *[16][4]Vec4f,
) void {
    const one: Vec4f = @splat(1.0);
    const half: Vec4f = @splat(0.5);
    const two: Vec4f = @splat(2.0);
    const px_offsets = [4]Vec4f{
        .{ 0.0, 1.0, 2.0, 3.0 },
        .{ 4.0, 5.0, 6.0, 7.0 },
        .{ 8.0, 9.0, 10.0, 11.0 },
        .{ 12.0, 13.0, 14.0, 15.0 },
    };

    const bd_f: f32 = @floatFromInt(backdrop);
    for (0..16) |row| {
        const bd_v: Vec4f = @splat(bd_f + row_backdrop[row]);
        cov_out[row][0] = bd_v;
        cov_out[row][1] = bd_v;
        cov_out[row][2] = bd_v;
        cov_out[row][3] = bd_v;
    }

    // Accumulate exact analytic signed trapezoidal area per segment into the 16x16 tile
    for (segs) |seg| {
        const y_start_i: usize = @intFromFloat(@max(0.0, @floor(seg.y_top)));
        const y_end_i: usize = @min(16, @as(usize, @intFromFloat(@ceil(seg.y_bot))));
        if (y_start_i >= y_end_i) continue;

        const seg_dy = seg.y_bot - seg.y_top;
        const slope_x = (seg.x_bot - seg.x_top) / seg_dy;
        const v_sign: Vec4f = @splat(seg.sign);

        var row = y_start_i;
        while (row < y_end_i) : (row += 1) {
            const fy: f32 = @floatFromInt(row);
            const ry0 = @max(seg.y_top, fy);
            const ry1 = @min(seg.y_bot, fy + 1.0);
            const h = ry1 - ry0;
            if (h <= 1e-6) continue;

            const xa = seg.x_top + (ry0 - seg.y_top) * slope_x;
            const xb = seg.x_top + (ry1 - seg.y_top) * slope_x;

            const xl_raw = @min(xa, xb);
            const xr_raw = @max(xa, xb);
            const w_raw = xr_raw - xl_raw;
            const v_h: Vec4f = @splat(h);

            if (w_raw < 1e-3) {
                // Exact vertical-edge SIMD fast path (zero f32 cancellation!)
                const v_xm: Vec4f = @splat(0.5 * (xl_raw + xr_raw));
                const v_sh = v_sign * v_h;
                inline for (0..4) |c| {
                    const v_px1 = px_offsets[c] + one;
                    cov_out[row][c] += v_sh * clamp01(v_px1 - v_xm);
                }
            } else {
                const v_xl: Vec4f = @splat(xl_raw);
                const v_xr: Vec4f = @splat(xr_raw);
                const v_inv_w: Vec4f = @splat(1.0 / w_raw);

                // Vectorized analytic trapezoidal coverage across all 16 columns (4 SIMD4 chunks)
                inline for (0..4) |c| {
                    const v_px = px_offsets[c];
                    const v_px1 = v_px + one;

                    // Full-width contribution for pixels strictly right of x(y)
                    const v_t_full = clamp01((v_px - v_xl) * v_inv_w);
                    const v_h_full = v_t_full * v_h;

                    // Clamped trapezoidal span inside pixel [px, px + 1]
                    const v_c0 = @min(@max(v_xl, v_px), v_px1);
                    const v_c1 = @min(@max(v_xr, v_px), v_px1);
                    const v_h_trap = (v_c1 - v_c0) * v_inv_w * v_h;
                    const v_avg_right = v_px1 - half * (v_c0 + v_c1);

                    cov_out[row][c] += v_sign * (v_h_full + v_h_trap * v_avg_right);
                }
            }
        }
    }

    // Apply FillRule (NonZero or EvenOdd) across all 16 rows in SIMD128
    switch (fill_rule) {
        .non_zero => {
            for (0..16) |row| {
                inline for (0..4) |c| {
                    cov_out[row][c] = @min(@abs(cov_out[row][c]), one);
                }
            }
        },
        .even_odd => {
            for (0..16) |row| {
                inline for (0..4) |c| {
                    const a = cov_out[row][c];
                    const folded = @abs(a - two * @round(a * half));
                    cov_out[row][c] = @min(folded, one);
                }
            }
        },
    }
}

inline fn evalRamp3(t: Vec4f, c0: Color, c1: Color, c2: Color) [4]Vec4f {
    const half: Vec4f = @splat(0.5);
    const two: Vec4f = @splat(2.0);
    const zero: Vec4f = @splat(0.0);
    const one: Vec4f = @splat(1.0);

    const t_lo = @min(t * two, one);
    const t_hi = @max((t - half) * two, zero);
    const mask = t < half;

    const r0: Vec4f = @splat(c0.r);
    const r1: Vec4f = @splat(c1.r);
    const r2: Vec4f = @splat(c2.r);
    const g0: Vec4f = @splat(c0.g);
    const g1: Vec4f = @splat(c1.g);
    const g2: Vec4f = @splat(c2.g);
    const b0: Vec4f = @splat(c0.b);
    const b1: Vec4f = @splat(c1.b);
    const b2: Vec4f = @splat(c2.b);
    const a0: Vec4f = @splat(c0.a);
    const a1: Vec4f = @splat(c1.a);
    const a2: Vec4f = @splat(c2.a);

    const r = @select(f32, mask, r0 + (r1 - r0) * t_lo, r1 + (r2 - r1) * t_hi);
    const g = @select(f32, mask, g0 + (g1 - g0) * t_lo, g1 + (g2 - g1) * t_hi);
    const b = @select(f32, mask, b0 + (b1 - b0) * t_lo, b1 + (b2 - b1) * t_hi);
    const a = @select(f32, mask, a0 + (a1 - a0) * t_lo, a1 + (a2 - a1) * t_hi);
    return .{ r * a, g * a, b * a, a };
}

/// Composite an entire TileGrid onto the framebuffer using SIMD128 coverage + brush shading + SrcOver blending.
pub fn rasterizeGridSimd(
    grid: *const tile_bin.TileGrid,
    fill_rule: flatten.FillRule,
    brush: Brush,
    fb: *Framebuffer,
) RenderStats {
    var stats = RenderStats{};
    const one: Vec4f = @splat(1.0);
    const px_offsets = [4]Vec4f{
        .{ 0.5, 1.5, 2.5, 3.5 },
        .{ 4.5, 5.5, 6.5, 7.5 },
        .{ 8.5, 9.5, 10.5, 11.5 },
        .{ 12.5, 13.5, 14.5, 15.5 },
    };

    var cov: [16][4]Vec4f = undefined;

    for (0..tile_bin.TILES_Y) |ty| {
        const base_y = ty * tile_bin.TILE_SIZE;
        for (0..tile_bin.TILES_X) |tx| {
            const tidx = ty * tile_bin.TILES_X + tx;
            const bd = grid.backdrop[tidx];
            const seg_start = grid.tile_offsets[tidx];
            const seg_end = grid.tile_offsets[tidx + 1];
            const segs = grid.binned.items[seg_start..seg_end];

            // Fast-skip completely empty tiles with zero backdrop and zero row_backdrop
            if (segs.len == 0 and !grid.tile_has_row_bd[tidx]) {
                const is_covered = switch (fill_rule) {
                    .non_zero => bd != 0,
                    .even_odd => (@abs(bd) & 1) != 0,
                };
                if (!is_covered) continue;
                stats.solid_tiles += 1;
                for (0..16) |row| {
                    cov[row][0] = one;
                    cov[row][1] = one;
                    cov[row][2] = one;
                    cov[row][3] = one;
                }
            } else {
                stats.active_tiles += 1;
                stats.segments_evaluated += @intCast(segs.len);
                solveTileCoverageSimd(bd, &grid.row_backdrop[tidx], segs, fill_rule, &cov);
            }

            const base_x = tx * tile_bin.TILE_SIZE;
            const bx_f: f32 = @floatFromInt(base_x);
            const by_f: f32 = @floatFromInt(base_y);

            for (0..16) |row| {
                const py_f = by_f + @as(f32, @floatFromInt(row)) + 0.5;
                const row_off = (base_y + row) * tile_bin.WIDTH + base_x;

                inline for (0..4) |c| {
                    const v_cov = cov[row][c];
                    const off = row_off + c * 4;

                    const src: [4]Vec4f = switch (brush) {
                        .solid => |col| .{
                            @splat(col.r * col.a),
                            @splat(col.g * col.a),
                            @splat(col.b * col.a),
                            @splat(col.a),
                        },
                        .linear => |lg| blk: {
                            const vx = @as(Vec4f, @splat(bx_f)) + px_offsets[c];
                            const vy: Vec4f = @splat(py_f);
                            const t = clamp01((vx - @as(Vec4f, @splat(lg.x0))) * @as(Vec4f, @splat(lg.dx)) +
                                (vy - @as(Vec4f, @splat(lg.y0))) * @as(Vec4f, @splat(lg.dy)));
                            break :blk evalRamp3(t, lg.c0, lg.c1, lg.c2);
                        },
                        .radial => |rg| blk: {
                            const vx = @as(Vec4f, @splat(bx_f)) + px_offsets[c] - @as(Vec4f, @splat(rg.cx));
                            const vy: Vec4f = @splat(py_f - rg.cy);
                            const dist = @sqrt(vx * vx + vy * vy);
                            const t = clamp01(dist * @as(Vec4f, @splat(rg.inv_r)));
                            break :blk evalRamp3(t, rg.c0, rg.c1, rg.c2);
                        },
                    };

                    // Premultiplied Source-Over compositing in SIMD128: dst = src * cov + dst * (1 - src.a * cov)
                    const sa = src[3] * v_cov;
                    const inv_sa = one - sa;

                    const dr: Vec4f = fb.r[off..][0..4].*;
                    const dg: Vec4f = fb.g[off..][0..4].*;
                    const db: Vec4f = fb.b[off..][0..4].*;
                    const da: Vec4f = fb.a[off..][0..4].*;

                    fb.r[off..][0..4].* = src[0] * v_cov + dr * inv_sa;
                    fb.g[off..][0..4].* = src[1] * v_cov + dg * inv_sa;
                    fb.b[off..][0..4].* = src[2] * v_cov + db * inv_sa;
                    fb.a[off..][0..4].* = sa + da * inv_sa;
                }
            }
        }
    }

    return stats;
}

/// Compute exact total analytic coverage sum across the entire 256x256 grid (for mathematical self-checks).
pub fn totalCoverageSum(grid: *const tile_bin.TileGrid, fill_rule: flatten.FillRule) f64 {
    var cov: [16][4]Vec4f = undefined;
    var sum: f64 = 0.0;
    for (0..tile_bin.NUM_TILES) |tidx| {
        const bd = grid.backdrop[tidx];
        const segs = grid.binned.items[grid.tile_offsets[tidx]..grid.tile_offsets[tidx + 1]];
        if (segs.len == 0 and !grid.tile_has_row_bd[tidx]) {
            const full = switch (fill_rule) {
                .non_zero => bd != 0,
                .even_odd => (@abs(bd) & 1) != 0,
            };
            if (full) sum += 256.0;
            continue;
        }
        solveTileCoverageSimd(bd, &grid.row_backdrop[tidx], segs, fill_rule, &cov);
        var tile_acc: Vec4f = @splat(0.0);
        for (0..16) |row| {
            tile_acc += cov[row][0] + cov[row][1] + cov[row][2] + cov[row][3];
        }
        sum += @as(f64, tile_acc[0]) + @as(f64, tile_acc[1]) + @as(f64, tile_acc[2]) + @as(f64, tile_acc[3]);
    }
    return sum;
}
