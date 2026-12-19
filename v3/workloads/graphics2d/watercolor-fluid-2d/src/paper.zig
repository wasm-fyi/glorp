const std = @import("std");

pub const W: usize = 64;
pub const H: usize = 64;
pub const CELLS: usize = W * H;

pub const Vec4 = @Vector(4, f32);

pub const PaperGrid = struct {
    height: []f32,
    capacity: []f32,
    grad_x: []f32,
    grad_y: []f32,
    wet_mask: []f32,
    wet_blur: []f32,
    pore_sat: []f32,
    edge_force_x: []f32,
    edge_force_y: []f32,

    pub fn init(alloc: std.mem.Allocator) !PaperGrid {
        const height = try alloc.alloc(f32, CELLS);
        const capacity = try alloc.alloc(f32, CELLS);
        const grad_x = try alloc.alloc(f32, CELLS);
        const grad_y = try alloc.alloc(f32, CELLS);
        const wet_mask = try alloc.alloc(f32, CELLS);
        const wet_blur = try alloc.alloc(f32, CELLS);
        const pore_sat = try alloc.alloc(f32, CELLS);
        const edge_force_x = try alloc.alloc(f32, CELLS);
        const edge_force_y = try alloc.alloc(f32, CELLS);

        @memset(wet_mask, 0.0);
        @memset(wet_blur, 0.0);
        @memset(pore_sat, 0.0);
        @memset(edge_force_x, 0.0);
        @memset(edge_force_y, 0.0);

        return .{
            .height = height,
            .capacity = capacity,
            .grad_x = grad_x,
            .grad_y = grad_y,
            .wet_mask = wet_mask,
            .wet_blur = wet_blur,
            .pore_sat = pore_sat,
            .edge_force_x = edge_force_x,
            .edge_force_y = edge_force_y,
        };
    }

    pub fn clearTransientWet(self: *PaperGrid) void {
        @memset(self.wet_mask, 0.0);
        @memset(self.wet_blur, 0.0);
        @memset(self.pore_sat, 0.0);
        @memset(self.edge_force_x, 0.0);
        @memset(self.edge_force_y, 0.0);
    }

    /// Generates procedural cold-press watercolor paper texture:
    /// 5-octave isotropic FBM + 2 directional anisotropic fiber networks,
    /// yielding paper height h(x,y), fluid capacity c(x,y), and slope gradients.
    pub fn generate(self: *PaperGrid, seed: u64) void {
        const c_min: f32 = 0.14;
        const c_max: f32 = 0.88;

        // Precompute rotation cosines/sines for two crossed fiber grain directions
        const cos1: f32 = 0.9393727; // cos(0.35 rad)
        const sin1: f32 = 0.3428978; // sin(0.35 rad)
        const cos2: f32 = -0.2755902; // cos(1.85 rad)
        const sin2: f32 = 0.9612752; // sin(1.85 rad)

        for (0..H) |y| {
            const fy: f32 = @floatFromInt(y);
            for (0..W) |x| {
                const fx: f32 = @floatFromInt(x);
                const idx = y * W + x;

                // Multi-octave isotropic FBM for cold-press pulp bumps
                var fbm: f32 = 0.0;
                var amp: f32 = 0.5;
                var freq: f32 = 0.11;
                var norm: f32 = 0.0;
                for (0..5) |oct| {
                    const oct_seed = seed +% @as(u64, oct) *% 0x9E37_79B9_7F4A_7C15;
                    fbm += amp * valueNoise2d(fx * freq + 64.0, fy * freq + 64.0, oct_seed);
                    norm += amp;
                    amp *= 0.5;
                    freq *= 2.03;
                }
                const iso = fbm / norm;

                // Directional fiber anisotropy (elongated cotton rag strands)
                const fu1 = fx * cos1 - fy * sin1;
                const fv1 = fx * sin1 + fy * cos1;
                const fiber1 = valueNoise2d(fu1 * 0.09 + 128.0, fv1 * 0.58 + 128.0, seed ^ 0xA1B2_C3D4_E5F6_0718);

                const fu2 = fx * cos2 - fy * sin2;
                const fv2 = fx * sin2 + fy * cos2;
                const fiber2 = valueNoise2d(fu2 * 0.11 + 128.0, fv2 * 0.52 + 128.0, seed ^ 0x1928_3746_5564_7382);

                const aniso = 0.55 * fiber1 + 0.45 * fiber2;
                const raw_h = 0.62 * iso + 0.38 * aniso;

                // Contrast stretch into [0.05, 0.95] so valleys & peaks are pronounced
                const h = clamp01((raw_h - 0.18) * 1.56);
                const h_clamped = 0.05 + 0.90 * h;
                self.height[idx] = h_clamped;
                self.capacity[idx] = c_min + h_clamped * (c_max - c_min);
            }
        }

        // Compute central-difference paper slope gradients (dh/dx, dh/dy)
        for (0..H) |y| {
            const ym = if (y > 0) y - 1 else 0;
            const yp = if (y + 1 < H) y + 1 else H - 1;
            const dy_scale: f32 = if (y > 0 and y + 1 < H) 0.5 else 1.0;

            for (0..W) |x| {
                const xm = if (x > 0) x - 1 else 0;
                const xp = if (x + 1 < W) x + 1 else W - 1;
                const dx_scale: f32 = if (x > 0 and x + 1 < W) 0.5 else 1.0;

                const idx = y * W + x;
                self.grad_x[idx] = (self.height[y * W + xp] - self.height[y * W + xm]) * dx_scale;
                self.grad_y[idx] = (self.height[yp * W + x] - self.height[ym * W + x]) * dy_scale;
            }
        }
    }

    /// Computes smoothed wet mask and edge-darkening outward boundary force
    /// (Curtis Section 4.2: stronger evaporation at wet perimeter draws fluid outward).
    pub fn updateEdgeDarkeningMask(self: *PaperGrid) void {
        const w16: Vec4 = @splat(0.0625);
        const w216: Vec4 = @splat(0.125);
        const w416: Vec4 = @splat(0.25);

        // 3x3 Gaussian blur of wet_mask into wet_blur; interior rows SIMD-vectorized
        for (0..H) |y| {
            const ym = if (y > 0) y - 1 else 0;
            const yp = if (y + 1 < H) y + 1 else H - 1;

            if (y > 0 and y + 1 < H) {
                // Handle x = 0 and x = W - 1 scalar edges, and SIMD chunks for interior
                self.wet_blur[y * W] = blurCell(self.wet_mask, 0, y, ym, yp);
                var x: usize = 1;
                while (x + 4 <= W - 1) : (x += 4) {
                    const row_m = ym * W + x;
                    const row_c = y * W + x;
                    const row_p = yp * W + x;

                    const tl = load4(self.wet_mask, row_m - 1);
                    const tc = load4(self.wet_mask, row_m);
                    const tr = load4(self.wet_mask, row_m + 1);

                    const cl = load4(self.wet_mask, row_c - 1);
                    const cc = load4(self.wet_mask, row_c);
                    const cr = load4(self.wet_mask, row_c + 1);

                    const bl = load4(self.wet_mask, row_p - 1);
                    const bc = load4(self.wet_mask, row_p);
                    const br = load4(self.wet_mask, row_p + 1);

                    const corners = (tl + tr + bl + br) * w16;
                    const edges = (tc + cl + cr + bc) * w216;
                    const center = cc * w416;
                    store4(self.wet_blur, row_c, corners + edges + center);
                }
                while (x < W) : (x += 1) {
                    self.wet_blur[y * W + x] = blurCell(self.wet_mask, x, y, ym, yp);
                }
            } else {
                for (0..W) |x| {
                    self.wet_blur[y * W + x] = blurCell(self.wet_mask, x, y, ym, yp);
                }
            }
        }

        // Outward boundary force points down the gradient of wet_blur where mask transitions
        const half_v: Vec4 = @splat(0.5);
        const min_v: Vec4 = @splat(-1.0);
        const max_v: Vec4 = @splat(1.0);

        for (0..H) |y| {
            const ym = if (y > 0) y - 1 else 0;
            const yp = if (y + 1 < H) y + 1 else H - 1;
            // x = 0 edge
            self.computeEdgeForceScalar(0, y, ym, yp);
            var x: usize = 1;
            while (x + 4 <= W - 1) : (x += 4) {
                const idx = y * W + x;
                const mask = load4(self.wet_mask, idx);
                const blur = load4(self.wet_blur, idx);
                // Perimeter weight peaks at the drying boundary (0 < blur < 1)
                const perim = @max(@as(Vec4, @splat(0.0)), mask * (@as(Vec4, @splat(1.0)) - blur));

                const bx_l = load4(self.wet_blur, idx - 1);
                const bx_r = load4(self.wet_blur, idx + 1);
                const by_u = load4(self.wet_blur, ym * W + x);
                const by_d = load4(self.wet_blur, yp * W + x);

                const fx = @min(max_v, @max(min_v, (bx_l - bx_r) * half_v * (@as(Vec4, @splat(0.35)) + perim)));
                const fy = @min(max_v, @max(min_v, (by_u - by_d) * half_v * (@as(Vec4, @splat(0.35)) + perim)));

                store4(self.edge_force_x, idx, fx);
                store4(self.edge_force_y, idx, fy);
            }
            while (x < W) : (x += 1) {
                self.computeEdgeForceScalar(x, y, ym, yp);
            }
        }
    }

    fn computeEdgeForceScalar(self: *PaperGrid, x: usize, y: usize, ym: usize, yp: usize) void {
        const xm = if (x > 0) x - 1 else 0;
        const xp = if (x + 1 < W) x + 1 else W - 1;
        const idx = y * W + x;
        const mask = self.wet_mask[idx];
        const blur = self.wet_blur[idx];
        const perim = @max(@as(f32, 0.0), mask * (1.0 - blur));
        const gx = (self.wet_blur[y * W + xm] - self.wet_blur[y * W + xp]) * 0.5;
        const gy = (self.wet_blur[ym * W + x] - self.wet_blur[yp * W + x]) * 0.5;
        self.edge_force_x[idx] = std.math.clamp(gx * (0.35 + perim), -1.0, 1.0);
        self.edge_force_y[idx] = std.math.clamp(gy * (0.35 + perim), -1.0, 1.0);
    }
};

fn blurCell(src: []const f32, x: usize, y: usize, ym: usize, yp: usize) f32 {
    const xm = if (x > 0) x - 1 else 0;
    const xp = if (x + 1 < W) x + 1 else W - 1;
    const corners = src[ym * W + xm] + src[ym * W + xp] + src[yp * W + xm] + src[yp * W + xp];
    const edges = src[ym * W + x] + src[y * W + xm] + src[y * W + xp] + src[yp * W + x];
    const center = src[y * W + x];
    return corners * 0.0625 + edges * 0.125 + center * 0.25;
}

pub inline fn load4(slice: []const f32, idx: usize) Vec4 {
    return slice[idx..][0..4].*;
}

pub inline fn store4(slice: []f32, idx: usize, val: Vec4) void {
    slice[idx..][0..4].* = val;
}

pub inline fn clamp01(v: f32) f32 {
    return @min(@as(f32, 1.0), @max(@as(f32, 0.0), v));
}

fn hash2d(ix: u32, iy: u32, seed: u64) f32 {
    var h: u64 = seed ^ (@as(u64, ix) *% 0x9E37_79B1_85EB_CA87) ^ (@as(u64, iy) *% 0xC2B2_AE3D_27D4_EB4F);
    h ^= h >> 30;
    h *%= 0xBF58_476D_1CE4_E5B9;
    h ^= h >> 27;
    h *%= 0x94D0_49BB_1331_11EB;
    h ^= h >> 31;
    // Convert top 24 bits to [0, 1]
    const bits: u32 = @truncate(h >> 40);
    return @as(f32, @floatFromInt(bits)) / 16777215.0;
}

fn valueNoise2d(x_in: f32, y_in: f32, seed: u64) f32 {
    const x = @max(@as(f32, 0.0), x_in);
    const y = @max(@as(f32, 0.0), y_in);
    const fx = @floor(x);
    const fy = @floor(y);
    const ix: u32 = @intFromFloat(@min(fx, 1_000_000.0));
    const iy: u32 = @intFromFloat(@min(fy, 1_000_000.0));
    const tx = x - fx;
    const ty = y - fy;

    // Quintic Hermite smoothstep: 6t^5 - 15t^4 + 10t^3
    const ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0);
    const uy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0);

    const n00 = hash2d(ix, iy, seed);
    const n10 = hash2d(ix + 1, iy, seed);
    const n01 = hash2d(ix, iy + 1, seed);
    const n11 = hash2d(ix + 1, iy + 1, seed);

    const nx0 = n00 + (n10 - n00) * ux;
    const nx1 = n01 + (n11 - n01) * ux;
    return nx0 + (nx1 - nx0) * uy;
}
