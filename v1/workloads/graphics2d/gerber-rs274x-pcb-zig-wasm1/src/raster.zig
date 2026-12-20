const std = @import("std");
const parser = @import("parser.zig");

pub const WIDTH = 256;
pub const HEIGHT = 256;
pub const BOARD_MM: f32 = 32.0; // 32mm x 32mm view => 8 px/mm

const F32x4 = @Vector(4, f32);
const U8x16 = @Vector(16, u8);

pub const RasterStats = struct {
    dark_hits: u64,
    clear_hits: u64,
    final_copper_pixels: u32,
};

pub const Compositor = struct {
    fb: []u8,
    px_per_mm: f32,
    mm_per_px: f32,
    dark_hits: u64,
    clear_hits: u64,

    pub fn init(allocator: std.mem.Allocator) !Compositor {
        const fb = try allocator.alloc(u8, WIDTH * HEIGHT);
        @memset(fb, 0);
        return .{
            .fb = fb,
            .px_per_mm = @as(f32, WIDTH) / BOARD_MM,
            .mm_per_px = BOARD_MM / @as(f32, WIDTH),
            .dark_hits = 0,
            .clear_hits = 0,
        };
    }

    inline fn putPixel(self: *Compositor, x: usize, y: usize, val: u8, pol: parser.Polarity) void {
        const idx = y * WIDTH + x;
        if (pol == .dark) {
            if (val > self.fb[idx]) self.fb[idx] = val;
            if (val >= 128) self.dark_hits += 1;
        } else {
            if (val >= 128) {
                self.fb[idx] = 0;
                self.clear_hits += 1;
            } else if (val > 0) {
                const inv = 255 - val;
                if (inv < self.fb[idx]) self.fb[idx] = inv;
            }
        }
    }

    fn bboxPixels(self: *const Compositor, min_x: f32, min_y: f32, max_x: f32, max_y: f32) struct { x0: usize, y0: usize, x1: usize, y1: usize } {
        const fx0 = @max(0.0, @floor(min_x * self.px_per_mm) - 1.0);
        const fy0 = @max(0.0, @floor(min_y * self.px_per_mm) - 1.0);
        const fx1 = @min(@as(f32, WIDTH - 1), @ceil(max_x * self.px_per_mm) + 1.0);
        const fy1 = @min(@as(f32, HEIGHT - 1), @ceil(max_y * self.px_per_mm) + 1.0);
        return .{
            .x0 = @intFromFloat(fx0),
            .y0 = @intFromFloat(fy0),
            .x1 = @intFromFloat(fx1),
            .y1 = @intFromFloat(fy1),
        };
    }

    fn rasterCircle(self: *Compositor, cx: f32, cy: f32, radius: f32, hole_r: f32, pol: parser.Polarity) void {
        if (radius <= 0.0) return;
        const b = self.bboxPixels(cx - radius, cy - radius, cx + radius, cy + radius);
        if (b.x0 > b.x1 or b.y0 > b.y1) return;

        const r2 = radius * radius;
        const h2 = hole_r * hole_r;
        const vcx: F32x4 = @splat(cx);
        const vr2: F32x4 = @splat(r2);
        const vh2: F32x4 = @splat(h2);
        const step_x = F32x4{ 0.5, 1.5, 2.5, 3.5 } * @as(F32x4, @splat(self.mm_per_px));
        const v_dx4: F32x4 = @splat(4.0 * self.mm_per_px);

        var py = b.y0;
        while (py <= b.y1) : (py += 1) {
            const wy = (@as(f32, @floatFromInt(py)) + 0.5) * self.mm_per_px;
            const dy = wy - cy;
            const vdy2: F32x4 = @splat(dy * dy);

            var px = b.x0;
            var vx = @as(F32x4, @splat(@as(f32, @floatFromInt(px)) * self.mm_per_px)) + step_x;
            while (px + 3 <= b.x1) : (px += 4) {
                const dx = vx - vcx;
                const d2 = dx * dx + vdy2;
                const in_outer = d2 <= vr2;
                const out_hole = if (hole_r > 0.0) d2 >= vh2 else @Vector(4, bool){ true, true, true, true };
                const inside = @select(bool, in_outer, out_hole, @Vector(4, bool){ false, false, false, false });
                const mask: [4]bool = inside;
                inline for (0..4) |lane| {
                    if (mask[lane]) self.putPixel(px + lane, py, 255, pol);
                }
                vx += v_dx4;
            }
            while (px <= b.x1) : (px += 1) {
                const wx = (@as(f32, @floatFromInt(px)) + 0.5) * self.mm_per_px;
                const dx = wx - cx;
                const d2 = dx * dx + dy * dy;
                if (d2 <= r2 and (hole_r <= 0.0 or d2 >= h2)) {
                    self.putPixel(px, py, 255, pol);
                }
            }
        }
    }

    fn rasterRect(self: *Compositor, cx: f32, cy: f32, hw: f32, hh: f32, angle_rad: f32, pol: parser.Polarity) void {
        const bound = @sqrt(hw * hw + hh * hh);
        const b = self.bboxPixels(cx - bound, cy - bound, cx + bound, cy + bound);
        if (b.x0 > b.x1 or b.y0 > b.y1) return;

        const ca = @cos(angle_rad);
        const sa = @sin(angle_rad);
        var py = b.y0;
        while (py <= b.y1) : (py += 1) {
            const dy = (@as(f32, @floatFromInt(py)) + 0.5) * self.mm_per_px - cy;
            var px = b.x0;
            while (px <= b.x1) : (px += 1) {
                const dx = (@as(f32, @floatFromInt(px)) + 0.5) * self.mm_per_px - cx;
                const lx = dx * ca + dy * sa;
                const ly = -dx * sa + dy * ca;
                if (@abs(lx) <= hw and @abs(ly) <= hh) {
                    self.putPixel(px, py, 255, pol);
                }
            }
        }
    }

    fn rasterObround(self: *Compositor, cx: f32, cy: f32, w: f32, h: f32, pol: parser.Polarity) void {
        const hw = w * 0.5;
        const hh = h * 0.5;
        if (w >= h) {
            const r = hh;
            const span = hw - r;
            self.rasterCapsule(cx - span, cy, cx + span, cy, r, pol);
        } else {
            const r = hw;
            const span = hh - r;
            self.rasterCapsule(cx, cy - span, cx, cy + span, r, pol);
        }
    }

    fn rasterThermal(self: *Compositor, cx: f32, cy: f32, outer_d: f32, inner_d: f32, gap: f32, angle_deg: f32, pol: parser.Polarity) void {
        const ro = outer_d * 0.5;
        const ri = inner_d * 0.5;
        const half_gap = gap * 0.5;
        const b = self.bboxPixels(cx - ro, cy - ro, cx + ro, cy + ro);
        if (b.x0 > b.x1 or b.y0 > b.y1) return;

        const rad = angle_deg * (std.math.pi / 180.0);
        const ca = @cos(rad);
        const sa = @sin(rad);
        const ro2 = ro * ro;
        const ri2 = ri * ri;

        var py = b.y0;
        while (py <= b.y1) : (py += 1) {
            const dy = (@as(f32, @floatFromInt(py)) + 0.5) * self.mm_per_px - cy;
            var px = b.x0;
            while (px <= b.x1) : (px += 1) {
                const dx = (@as(f32, @floatFromInt(px)) + 0.5) * self.mm_per_px - cx;
                const d2 = dx * dx + dy * dy;
                if (d2 <= ro2 and d2 >= ri2) {
                    const lx = dx * ca + dy * sa;
                    const ly = -dx * sa + dy * ca;
                    if (@abs(lx) > half_gap and @abs(ly) > half_gap) {
                        self.putPixel(px, py, 255, pol);
                    }
                }
            }
        }
    }

    fn rasterRegularPoly(self: *Compositor, cx: f32, cy: f32, verts: usize, radius: f32, rot_deg: f32, pol: parser.Polarity) void {
        if (verts < 3 or verts > 16 or radius <= 0.0) return;
        var pts: [16]parser.Point2 = undefined;
        const rot = rot_deg * (std.math.pi / 180.0);
        var i: usize = 0;
        while (i < verts) : (i += 1) {
            const a = rot + (@as(f32, @floatFromInt(i)) * 2.0 * std.math.pi) / @as(f32, @floatFromInt(verts));
            pts[i] = .{ .x = cx + radius * @cos(a), .y = cy + radius * @sin(a) };
        }
        self.rasterPolygon(pts[0..verts], pol);
    }

    pub fn rasterCapsule(self: *Compositor, x0: f32, y0: f32, x1: f32, y1: f32, r: f32, pol: parser.Polarity) void {
        if (r <= 0.0) return;
        const min_x = @min(x0, x1) - r;
        const min_y = @min(y0, y1) - r;
        const max_x = @max(x0, x1) + r;
        const max_y = @max(y0, y1) + r;
        const b = self.bboxPixels(min_x, min_y, max_x, max_y);
        if (b.x0 > b.x1 or b.y0 > b.y1) return;

        const vx = x1 - x0;
        const vy = y1 - y0;
        const seg_len2 = vx * vx + vy * vy;
        const inv_len2: f32 = if (seg_len2 > 1e-8) 1.0 / seg_len2 else 0.0;
        const r2 = r * r;

        const v_x0: F32x4 = @splat(x0);
        const v_y0: F32x4 = @splat(y0);
        const v_vx: F32x4 = @splat(vx);
        const v_vy: F32x4 = @splat(vy);
        const v_inv: F32x4 = @splat(inv_len2);
        const v_r2: F32x4 = @splat(r2);
        const v_zero: F32x4 = @splat(0.0);
        const v_one: F32x4 = @splat(1.0);
        const step_x = F32x4{ 0.5, 1.5, 2.5, 3.5 } * @as(F32x4, @splat(self.mm_per_px));
        const v_dx4: F32x4 = @splat(4.0 * self.mm_per_px);

        var py = b.y0;
        while (py <= b.y1) : (py += 1) {
            const wy = (@as(f32, @floatFromInt(py)) + 0.5) * self.mm_per_px;
            const v_wy: F32x4 = @splat(wy);

            var px = b.x0;
            var v_wx = @as(F32x4, @splat(@as(f32, @floatFromInt(px)) * self.mm_per_px)) + step_x;
            while (px + 3 <= b.x1) : (px += 4) {
                const dx = v_wx - v_x0;
                const dy = v_wy - v_y0;
                const t = std.math.clamp((dx * v_vx + dy * v_vy) * v_inv, v_zero, v_one);
                const px_proj = dx - v_vx * t;
                const py_proj = dy - v_vy * t;
                const d2 = px_proj * px_proj + py_proj * py_proj;
                const mask: [4]bool = d2 <= v_r2;
                inline for (0..4) |lane| {
                    if (mask[lane]) self.putPixel(px + lane, py, 255, pol);
                }
                v_wx += v_dx4;
            }
            while (px <= b.x1) : (px += 1) {
                const wx = (@as(f32, @floatFromInt(px)) + 0.5) * self.mm_per_px;
                const dx = wx - x0;
                const dy = wy - y0;
                const t = std.math.clamp((dx * vx + dy * vy) * inv_len2, 0.0, 1.0);
                const px_proj = dx - vx * t;
                const py_proj = dy - vy * t;
                if (px_proj * px_proj + py_proj * py_proj <= r2) {
                    self.putPixel(px, py, 255, pol);
                }
            }
        }
    }

    pub fn rasterPolygon(self: *Compositor, pts: []const parser.Point2, pol: parser.Polarity) void {
        if (pts.len < 3) return;
        var min_x = pts[0].x;
        var max_x = pts[0].x;
        var min_y = pts[0].y;
        var max_y = pts[0].y;
        for (pts[1..]) |p| {
            if (p.x < min_x) min_x = p.x;
            if (p.x > max_x) max_x = p.x;
            if (p.y < min_y) min_y = p.y;
            if (p.y > max_y) max_y = p.y;
        }
        const b = self.bboxPixels(min_x, min_y, max_x, max_y);
        if (b.x0 > b.x1 or b.y0 > b.y1) return;

        var xs: [parser.MAX_POLY_PTS]f32 = undefined;
        var py = b.y0;
        while (py <= b.y1) : (py += 1) {
            const wy = (@as(f32, @floatFromInt(py)) + 0.5) * self.mm_per_px;
            var hit_count: usize = 0;
            var j = pts.len - 1;
            var i: usize = 0;
            while (i < pts.len) : (i += 1) {
                const yi = pts[i].y;
                const yj = pts[j].y;
                if ((yi <= wy and yj > wy) or (yj <= wy and yi > wy)) {
                    const x_int = pts[i].x + (wy - yi) * (pts[j].x - pts[i].x) / (yj - yi);
                    if (hit_count < xs.len) {
                        xs[hit_count] = x_int;
                        hit_count += 1;
                    }
                }
                j = i;
            }
            std.sort.insertion(f32, xs[0..hit_count], {}, std.sort.asc(f32));
            var k: usize = 0;
            while (k + 1 < hit_count) : (k += 2) {
                const sx0 = @max(0, @as(i32, @intFromFloat(@ceil(xs[k] * self.px_per_mm - 0.5))));
                const sx1 = @min(@as(i32, WIDTH - 1), @as(i32, @intFromFloat(@floor(xs[k + 1] * self.px_per_mm - 0.5))));
                if (sx0 <= sx1) {
                    var px = @as(usize, @intCast(sx0));
                    const px_end = @as(usize, @intCast(sx1));
                    while (px <= px_end) : (px += 1) {
                        self.putPixel(px, py, 255, pol);
                    }
                }
            }
        }
    }

    fn flashAperture(self: *Compositor, prog: *const parser.GerberProgram, ap_idx: u16, cx: f32, cy: f32, pol: parser.Polarity) void {
        if (ap_idx >= prog.aperture_count) return;
        const ap = prog.apertures[ap_idx];
        switch (ap.kind) {
            .circle => {
                const r = ap.params[0] * 0.5;
                const hole = if (ap.param_count > 1) ap.params[1] * 0.5 else 0.0;
                self.rasterCircle(cx, cy, r, hole, pol);
            },
            .rect => {
                const hw = ap.params[0] * 0.5;
                const hh = if (ap.param_count > 1) ap.params[1] * 0.5 else hw;
                self.rasterRect(cx, cy, hw, hh, 0.0, pol);
            },
            .obround => {
                const w = ap.params[0];
                const h = if (ap.param_count > 1) ap.params[1] else w;
                self.rasterObround(cx, cy, w, h, pol);
            },
            .polygon => {
                const r = ap.params[0] * 0.5;
                const verts: usize = if (ap.param_count > 1) @intCast(@max(3, @min(16, @as(i32, @intFromFloat(ap.params[1]))))) else 6;
                const rot = if (ap.param_count > 2) ap.params[2] else 0.0;
                self.rasterRegularPoly(cx, cy, verts, r, rot, pol);
            },
            .macro => {
                if (ap.macro_idx < 0 or ap.macro_idx >= prog.macro_count) return;
                const macro = prog.macros[@intCast(ap.macro_idx)];
                const vars = ap.macro_args[0..ap.macro_arg_count];
                var p: u8 = 0;
                while (p < macro.prim_count) : (p += 1) {
                    const prim = macro.prims[p];
                    const exp = if (prim.expr_count > 0) parser.evalMacroExpr(prim.exprs[0], vars) else 1.0;
                    const prim_pol: parser.Polarity = if (exp >= 0.5) pol else (if (pol == .dark) .clear else .dark);
                    switch (prim.kind) {
                        .circle => {
                            if (prim.expr_count >= 4) {
                                const dia = parser.evalMacroExpr(prim.exprs[1], vars);
                                const ox = parser.evalMacroExpr(prim.exprs[2], vars);
                                const oy = parser.evalMacroExpr(prim.exprs[3], vars);
                                self.rasterCircle(cx + ox, cy + oy, dia * 0.5, 0.0, prim_pol);
                            }
                        },
                        .thermal => {
                            if (prim.expr_count >= 6) {
                                const ox = parser.evalMacroExpr(prim.exprs[1], vars);
                                const oy = parser.evalMacroExpr(prim.exprs[2], vars);
                                const od = parser.evalMacroExpr(prim.exprs[3], vars);
                                const id = parser.evalMacroExpr(prim.exprs[4], vars);
                                const gap = parser.evalMacroExpr(prim.exprs[5], vars);
                                const rot = if (prim.expr_count >= 7) parser.evalMacroExpr(prim.exprs[6], vars) else 0.0;
                                self.rasterThermal(cx + ox, cy + oy, od, id, gap, rot, prim_pol);
                            }
                        },
                        .center_line => {
                            if (prim.expr_count >= 5) {
                                const w = parser.evalMacroExpr(prim.exprs[1], vars);
                                const h = parser.evalMacroExpr(prim.exprs[2], vars);
                                const ox = parser.evalMacroExpr(prim.exprs[3], vars);
                                const oy = parser.evalMacroExpr(prim.exprs[4], vars);
                                const rot = if (prim.expr_count >= 6) parser.evalMacroExpr(prim.exprs[5], vars) * (std.math.pi / 180.0) else 0.0;
                                self.rasterRect(cx + ox, cy + oy, w * 0.5, h * 0.5, rot, prim_pol);
                            }
                        },
                        .vector_line => {
                            if (prim.expr_count >= 6) {
                                const w = parser.evalMacroExpr(prim.exprs[1], vars);
                                const sx = parser.evalMacroExpr(prim.exprs[2], vars);
                                const sy = parser.evalMacroExpr(prim.exprs[3], vars);
                                const ex = parser.evalMacroExpr(prim.exprs[4], vars);
                                const ey = parser.evalMacroExpr(prim.exprs[5], vars);
                                self.rasterCapsule(cx + sx, cy + sy, cx + ex, cy + ey, w * 0.5, prim_pol);
                            }
                        },
                        .polygon => {
                            if (prim.expr_count >= 6) {
                                const verts: usize = @intCast(@max(3, @min(16, @as(i32, @intFromFloat(parser.evalMacroExpr(prim.exprs[1], vars))))));
                                const ox = parser.evalMacroExpr(prim.exprs[2], vars);
                                const oy = parser.evalMacroExpr(prim.exprs[3], vars);
                                const dia = parser.evalMacroExpr(prim.exprs[4], vars);
                                const rot = parser.evalMacroExpr(prim.exprs[5], vars);
                                self.rasterRegularPoly(cx + ox, cy + oy, verts, dia * 0.5, rot, prim_pol);
                            }
                        },
                        .outline => {
                            if (prim.expr_count >= 8) {
                                const npts: usize = @intCast(@max(3, @min(12, @as(i32, @intFromFloat(parser.evalMacroExpr(prim.exprs[1], vars))))));
                                var pts: [12]parser.Point2 = undefined;
                                var k: usize = 0;
                                while (k < npts and (2 + k * 2 + 1) < prim.expr_count) : (k += 1) {
                                    pts[k] = .{
                                        .x = cx + parser.evalMacroExpr(prim.exprs[2 + k * 2], vars),
                                        .y = cy + parser.evalMacroExpr(prim.exprs[3 + k * 2], vars),
                                    };
                                }
                                if (k >= 3) self.rasterPolygon(pts[0..k], prim_pol);
                            }
                        },
                    }
                }
            },
        }
    }

    pub fn execute(self: *Compositor, prog: *const parser.GerberProgram) RasterStats {
        var sr_nx: u8 = 1;
        var sr_ny: u8 = 1;
        var sr_dx: f32 = 0.0;
        var sr_dy: f32 = 0.0;

        var ci: u16 = 0;
        while (ci < prog.cmd_count) : (ci += 1) {
            const cmd = prog.commands[ci];
            if (cmd.kind == .set_step_repeat) {
                sr_nx = cmd.sr_nx;
                sr_ny = cmd.sr_ny;
                sr_dx = cmd.sr_dx;
                sr_dy = cmd.sr_dy;
                continue;
            }
            if (cmd.kind == .set_polarity) continue;

            var iy: u8 = 0;
            while (iy < sr_ny) : (iy += 1) {
                var ix: u8 = 0;
                while (ix < sr_nx) : (ix += 1) {
                    const ox = @as(f32, @floatFromInt(ix)) * sr_dx;
                    const oy = @as(f32, @floatFromInt(iy)) * sr_dy;
                    switch (cmd.kind) {
                        .flash => self.flashAperture(prog, cmd.aperture_idx, cmd.x0 + ox, cmd.y0 + oy, cmd.polarity),
                        .draw_line => {
                            const r = if (cmd.aperture_idx < prog.aperture_count) prog.apertures[cmd.aperture_idx].params[0] * 0.5 else 0.2;
                            self.rasterCapsule(cmd.x0 + ox, cmd.y0 + oy, cmd.x1 + ox, cmd.y1 + oy, r, cmd.polarity);
                        },
                        .draw_arc => {
                            const r = if (cmd.aperture_idx < prog.aperture_count) prog.apertures[cmd.aperture_idx].params[0] * 0.5 else 0.2;
                            const acx = cmd.x0 + ox + cmd.ci;
                            const acy = cmd.y0 + oy + cmd.cj;
                            const ar = @sqrt(cmd.ci * cmd.ci + cmd.cj * cmd.cj);
                            const a0 = std.math.atan2(cmd.y0 + oy - acy, cmd.x0 + ox - acx);
                            var a1 = std.math.atan2(cmd.y1 + oy - acy, cmd.x1 + ox - acx);
                            if (cmd.ccw) {
                                if (a1 <= a0) a1 += 2.0 * std.math.pi;
                            } else {
                                if (a1 >= a0) a1 -= 2.0 * std.math.pi;
                            }
                            const segs: usize = 12;
                            var px_prev = cmd.x0 + ox;
                            var py_prev = cmd.y0 + oy;
                            var s: usize = 1;
                            while (s <= segs) : (s += 1) {
                                const t = @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(segs));
                                const ang = a0 + (a1 - a0) * t;
                                const nx = acx + ar * @cos(ang);
                                const ny = acy + ar * @sin(ang);
                                self.rasterCapsule(px_prev, py_prev, nx, ny, r, cmd.polarity);
                                px_prev = nx;
                                py_prev = ny;
                            }
                        },
                        .fill_region => {
                            var shifted: [parser.MAX_POLY_PTS]parser.Point2 = undefined;
                            var k: usize = 0;
                            while (k < cmd.poly_count) : (k += 1) {
                                shifted[k] = .{ .x = cmd.poly_pts[k].x + ox, .y = cmd.poly_pts[k].y + oy };
                            }
                            self.rasterPolygon(shifted[0..cmd.poly_count], cmd.polarity);
                        },
                        else => {},
                    }
                }
            }
        }

        // SIMD128 popcount of lit copper pixels
        var lit: u32 = 0;
        var idx: usize = 0;
        const v_thresh: U8x16 = @splat(127);
        while (idx + 16 <= self.fb.len) : (idx += 16) {
            const chunk: U8x16 = self.fb[idx..][0..16].*;
            const cmp = chunk > v_thresh;
            const ones: U8x16 = @select(u8, cmp, @as(U8x16, @splat(1)), @as(U8x16, @splat(0)));
            lit += @reduce(.Add, ones);
        }

        return .{
            .dark_hits = self.dark_hits,
            .clear_hits = self.clear_hits,
            .final_copper_pixels = lit,
        };
    }
};
