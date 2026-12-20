const std = @import("std");
const m3 = @import("math3d.zig");
const mip = @import("mipmap.zig");

pub const FB_W: usize = 256;
pub const FB_H: usize = 192;
pub const FB_PIXELS: usize = FB_W * FB_H;

pub const TexMode = enum {
    ps1_affine,
    perspective_trilinear,
};

pub const Vertex = struct {
    pos: m3.Vec3,
    u: f32,
    v: f32,
    shade: f32,
};

const ScreenVert = struct {
    sx: f32,
    sy: f32,
    inv_w: f32,
    u: f32,
    v: f32,
    shade: f32,
};

// Classic PlayStation 1 4x4 ordered Bayer dither table (-4..+3)
const PS1_DITHER: [16]i32 = .{
    -4, 0,  -3, 1,
    2,  -2, 3,  -1,
    -3, 1,  -4, 0,
    3,  -1, 2,  -2,
};

pub const Framebuffer = struct {
    rgba: [FB_PIXELS * 4]u8,
    inv_z: [FB_PIXELS]f32,
    pixels_drawn: u64,
    lod_accum: f64,

    pub fn clear(self: *Framebuffer, r: u8, g: u8, b: u8) void {
        for (0..FB_PIXELS) |i| {
            self.rgba[i * 4 + 0] = r;
            self.rgba[i * 4 + 1] = g;
            self.rgba[i * 4 + 2] = b;
            self.rgba[i * 4 + 3] = 255;
            self.inv_z[i] = 0.0;
        }
        self.pixels_drawn = 0;
        self.lod_accum = 0.0;
    }

    inline fn edgeFn(ax: f32, ay: f32, bx: f32, by: f32, px: f32, py: f32) f32 {
        return (bx - ax) * (py - ay) - (by - ay) * (px - ax);
    }

    pub fn drawTriangle(
        self: *Framebuffer,
        mvp: m3.Mat4,
        v0: Vertex,
        v1: Vertex,
        v2: Vertex,
        tex: *const mip.MipPyramid,
        mode: TexMode,
    ) void {
        const c0 = mvp.transformPoint(v0.pos);
        const c1 = mvp.transformPoint(v1.pos);
        const c2 = mvp.transformPoint(v2.pos);

        // Simple near-plane guard (keep geometry in front of camera)
        if (c0.w <= 0.15 or c1.w <= 0.15 or c2.w <= 0.15) return;

        const fw: f32 = @floatFromInt(FB_W);
        const fh: f32 = @floatFromInt(FB_H);

        const iw0 = 1.0 / c0.w;
        const iw1 = 1.0 / c1.w;
        const iw2 = 1.0 / c2.w;

        const sv0 = ScreenVert{
            .sx = (c0.x * iw0 * 0.5 + 0.5) * fw,
            .sy = (0.5 - c0.y * iw0 * 0.5) * fh,
            .inv_w = iw0,
            .u = v0.u,
            .v = v0.v,
            .shade = v0.shade,
        };
        const sv1 = ScreenVert{
            .sx = (c1.x * iw1 * 0.5 + 0.5) * fw,
            .sy = (0.5 - c1.y * iw1 * 0.5) * fh,
            .inv_w = iw1,
            .u = v1.u,
            .v = v1.v,
            .shade = v1.shade,
        };
        const sv2 = ScreenVert{
            .sx = (c2.x * iw2 * 0.5 + 0.5) * fw,
            .sy = (0.5 - c2.y * iw2 * 0.5) * fh,
            .inv_w = iw2,
            .u = v2.u,
            .v = v2.v,
            .shade = v2.shade,
        };

        // Signed screen area (accept CCW front-facing triangles in Y-down screen coords -> area < 0 or > 0)
        const area = edgeFn(sv0.sx, sv0.sy, sv1.sx, sv1.sy, sv2.sx, sv2.sy);
        if (@abs(area) < 1e-4) return;

        // Flip winding to positive area if needed for double-sided corridor walls/cubes
        const flip = area < 0.0;
        const a = sv0;
        const b = if (flip) sv2 else sv1;
        const c = if (flip) sv1 else sv2;
        const pos_area = if (flip) -area else area;
        const inv_area = 1.0 / pos_area;

        const min_xf = @floor(@min(a.sx, @min(b.sx, c.sx)));
        const max_xf = @ceil(@max(a.sx, @max(b.sx, c.sx)));
        const min_yf = @floor(@min(a.sy, @min(b.sy, c.sy)));
        const max_yf = @ceil(@max(a.sy, @max(b.sy, c.sy)));

        const x0: usize = @intFromFloat(@max(0.0, min_xf));
        const x1: usize = @intFromFloat(@min(@as(f32, @floatFromInt(FB_W - 1)), max_xf));
        const y0: usize = @intFromFloat(@max(0.0, min_yf));
        const y1: usize = @intFromFloat(@min(@as(f32, @floatFromInt(FB_H - 1)), max_yf));
        if (x0 > x1 or y0 > y1) return;

        // Precompute u/w, v/w, and screen derivatives for mip LOD calculation
        const uow_a = a.u * a.inv_w;
        const uow_b = b.u * b.inv_w;
        const uow_c = c.u * c.inv_w;
        const vow_a = a.v * a.inv_w;
        const vow_b = b.v * b.inv_w;
        const vow_c = c.v * c.inv_w;

        // Screen-space partial derivatives of barycentrics (l0, l1, l2) w.r.t. x and y
        const dl0_dx = (b.sy - c.sy) * inv_area;
        const dl1_dx = (c.sy - a.sy) * inv_area;
        const dl2_dx = (a.sy - b.sy) * inv_area;
        const dl0_dy = (c.sx - b.sx) * inv_area;
        const dl1_dy = (a.sx - c.sx) * inv_area;
        const dl2_dy = (b.sx - a.sx) * inv_area;

        const diw_dx = dl0_dx * a.inv_w + dl1_dx * b.inv_w + dl2_dx * c.inv_w;
        const diw_dy = dl0_dy * a.inv_w + dl1_dy * b.inv_w + dl2_dy * c.inv_w;
        const duow_dx = dl0_dx * uow_a + dl1_dx * uow_b + dl2_dx * uow_c;
        const duow_dy = dl0_dy * uow_a + dl1_dy * uow_b + dl2_dy * uow_c;
        const dvow_dx = dl0_dx * vow_a + dl1_dx * vow_b + dl2_dx * vow_c;
        const dvow_dy = dl0_dy * vow_a + dl1_dy * vow_b + dl2_dy * vow_c;

        const tex_dim: f32 = @floatFromInt(mip.TEX_SIZE);

        var py = y0;
        while (py <= y1) : (py += 1) {
            const cy: f32 = @as(f32, @floatFromInt(py)) + 0.5;
            var px = x0;
            while (px <= x1) : (px += 1) {
                const cx: f32 = @as(f32, @floatFromInt(px)) + 0.5;
                const e0 = edgeFn(b.sx, b.sy, c.sx, c.sy, cx, cy);
                const e1 = edgeFn(c.sx, c.sy, a.sx, a.sy, cx, cy);
                const e2 = edgeFn(a.sx, a.sy, b.sx, b.sy, cx, cy);
                if (e0 < 0.0 or e1 < 0.0 or e2 < 0.0) continue;

                const l0 = e0 * inv_area;
                const l1 = e1 * inv_area;
                const l2 = e2 * inv_area;

                const iw = l0 * a.inv_w + l1 * b.inv_w + l2 * c.inv_w;
                const p_idx = py * FB_W + px;
                if (iw <= self.inv_z[p_idx]) continue;
                self.inv_z[p_idx] = iw;

                const shade = l0 * a.shade + l1 * b.shade + l2 * c.shade;

                var r_out: u8 = 0;
                var g_out: u8 = 0;
                var b_out: u8 = 0;

                switch (mode) {
                    .ps1_affine => {
                        // Retro PS1 affine screen-space UV interpolation (no perspective division!)
                        const u_aff = l0 * a.u + l1 * b.u + l2 * c.u;
                        const v_aff = l0 * a.v + l1 * b.v + l2 * c.v;
                        const col = tex.sampleNearestLevel0(u_aff, v_aff);
                        const dither = PS1_DITHER[((py & 3) << 2) | (px & 3)];
                        const rf = @as(i32, @intFromFloat(col.r * shade)) + dither;
                        const gf = @as(i32, @intFromFloat(col.g * shade)) + dither;
                        const bf = @as(i32, @intFromFloat(col.b * shade)) + dither;
                        // Quantize to 5-bit per channel (PS1 15-bit framebuffer)
                        r_out = @intCast((std.math.clamp(rf, 0, 255) >> 3) << 3);
                        g_out = @intCast((std.math.clamp(gf, 0, 255) >> 3) << 3);
                        b_out = @intCast((std.math.clamp(bf, 0, 255) >> 3) << 3);
                    },
                    .perspective_trilinear => {
                        const w = 1.0 / iw;
                        const uow = l0 * uow_a + l1 * uow_b + l2 * uow_c;
                        const vow = l0 * vow_a + l1 * vow_b + l2 * vow_c;
                        const u_persp = uow * w;
                        const v_persp = vow * w;

                        // Quotient rule for exact screen-space UV Jacobian -> isotropic mip LOD
                        const du_dx = (duow_dx - u_persp * diw_dx) * w * tex_dim;
                        const du_dy = (duow_dy - u_persp * diw_dy) * w * tex_dim;
                        const dv_dx = (dvow_dx - v_persp * diw_dx) * w * tex_dim;
                        const dv_dy = (dvow_dy - v_persp * diw_dy) * w * tex_dim;

                        const rho2 = @max(du_dx * du_dx + dv_dx * dv_dx, du_dy * du_dy + dv_dy * dv_dy);
                        const lod = if (rho2 > 1e-6) 0.5 * @log2(rho2) else 0.0;
                        const clamped_lod = std.math.clamp(lod, 0.0, @as(f32, @floatFromInt(mip.MIP_LEVELS - 1)));
                        self.lod_accum += @as(f64, clamped_lod);

                        const col = tex.sampleTrilinear(u_persp, v_persp, clamped_lod);
                        r_out = @intFromFloat(std.math.clamp(col.r * shade, 0.0, 255.0));
                        g_out = @intFromFloat(std.math.clamp(col.g * shade, 0.0, 255.0));
                        b_out = @intFromFloat(std.math.clamp(col.b * shade, 0.0, 255.0));
                    },
                }

                self.rgba[p_idx * 4 + 0] = r_out;
                self.rgba[p_idx * 4 + 1] = g_out;
                self.rgba[p_idx * 4 + 2] = b_out;
                self.rgba[p_idx * 4 + 3] = 255;
                self.pixels_drawn += 1;
            }
        }
    }
};
