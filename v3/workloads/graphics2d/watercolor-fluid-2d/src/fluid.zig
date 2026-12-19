const std = @import("std");
const paper_mod = @import("paper.zig");

const W = paper_mod.W;
const H = paper_mod.H;
const CELLS = paper_mod.CELLS;
const U_STRIDE: usize = W + 1;
const Vec4 = paper_mod.Vec4;
const PaperGrid = paper_mod.PaperGrid;

pub const FluidGrid = struct {
    u: []f32,
    v: []f32,
    u_tmp: []f32,
    v_tmp: []f32,
    p: []f32,
    p_tmp: []f32,
    div: []f32,
    phi: []f32,
    phi_tmp: []f32,

    pub fn init(alloc: std.mem.Allocator) !FluidGrid {
        const u_len = U_STRIDE * H;
        const v_len = W * (H + 1);

        const u = try alloc.alloc(f32, u_len);
        const v = try alloc.alloc(f32, v_len);
        const u_tmp = try alloc.alloc(f32, u_len);
        const v_tmp = try alloc.alloc(f32, v_len);
        const p = try alloc.alloc(f32, CELLS);
        const p_tmp = try alloc.alloc(f32, CELLS);
        const div = try alloc.alloc(f32, CELLS);
        const phi = try alloc.alloc(f32, CELLS);
        const phi_tmp = try alloc.alloc(f32, CELLS);

        var grid = FluidGrid{
            .u = u,
            .v = v,
            .u_tmp = u_tmp,
            .v_tmp = v_tmp,
            .p = p,
            .p_tmp = p_tmp,
            .div = div,
            .phi = phi,
            .phi_tmp = phi_tmp,
        };
        grid.reset();
        return grid;
    }

    pub fn reset(self: *FluidGrid) void {
        @memset(self.u, 0.0);
        @memset(self.v, 0.0);
        @memset(self.u_tmp, 0.0);
        @memset(self.v_tmp, 0.0);
        @memset(self.p, 0.0);
        @memset(self.p_tmp, 0.0);
        @memset(self.div, 0.0);
        @memset(self.phi, 0.0);
        @memset(self.phi_tmp, 0.0);
    }

    /// Updates staggered MAC velocities (u, v) from pressure gradient, paper slope,
    /// viscous drag, and Curtis edge-darkening outward flow force.
    pub fn updateVelocities(
        self: *FluidGrid,
        paper: *const PaperGrid,
        dt: f32,
        viscosity: f32,
        slope_strength: f32,
        edge_strength: f32,
    ) void {
        const damp_v: Vec4 = @splat(std.math.clamp(1.0 - viscosity * dt, 0.1, 0.995));
        const dt_v: Vec4 = @splat(dt);
        const slope_v: Vec4 = @splat(slope_strength);
        const edge_v: Vec4 = @splat(edge_strength);
        const half_v: Vec4 = @splat(0.5);
        const thresh_v: Vec4 = @splat(0.01);
        const zero_v: Vec4 = @splat(0.0);
        const vmin: Vec4 = @splat(-2.5);
        const vmax: Vec4 = @splat(2.5);

        // Update u on vertical cell faces (x in 1..W-1, y in 0..H-1)
        for (0..H) |y| {
            self.u[y * U_STRIDE] = 0.0;
            self.u[y * U_STRIDE + W] = 0.0;

            const row_cell = y * W;
            const row_u = y * U_STRIDE;

            var x: usize = 1;
            while (x + 4 <= W) : (x += 4) {
                const wl = paper_mod.load4(paper.wet_mask, row_cell + x - 1);
                const wr = paper_mod.load4(paper.wet_mask, row_cell + x);
                const is_wet = (wl > thresh_v) & (wr > thresh_v);

                const u_cur = paper_mod.load4(self.u, row_u + x);
                const dp = paper_mod.load4(self.p, row_cell + x) - paper_mod.load4(self.p, row_cell + x - 1);
                const dh = paper_mod.load4(paper.height, row_cell + x) - paper_mod.load4(paper.height, row_cell + x - 1);
                const ef = (paper_mod.load4(paper.edge_force_x, row_cell + x - 1) +
                    paper_mod.load4(paper.edge_force_x, row_cell + x)) * half_v;

                const accel = -dp - dh * slope_v + ef * edge_v;
                const u_next = @min(vmax, @max(vmin, u_cur * damp_v + accel * dt_v));
                const masked = @select(f32, is_wet, u_next, zero_v);
                paper_mod.store4(self.u, row_u + x, masked);
            }

            while (x < W) : (x += 1) {
                const c_l = row_cell + x - 1;
                const c_r = row_cell + x;
                if (paper.wet_mask[c_l] > 0.01 and paper.wet_mask[c_r] > 0.01) {
                    const dp = self.p[c_r] - self.p[c_l];
                    const dh = paper.height[c_r] - paper.height[c_l];
                    const ef = 0.5 * (paper.edge_force_x[c_l] + paper.edge_force_x[c_r]);
                    const u_next = self.u[row_u + x] * damp_v[0] + (-dp - dh * slope_strength + ef * edge_strength) * dt;
                    self.u[row_u + x] = std.math.clamp(u_next, -2.5, 2.5);
                } else {
                    self.u[row_u + x] = 0.0;
                }
            }
        }

        // Update v on horizontal cell faces (x in 0..W-1, y in 1..H-1)
        @memset(self.v[0..W], 0.0);
        @memset(self.v[H * W .. (H + 1) * W], 0.0);

        for (1..H) |y| {
            const row_t = (y - 1) * W;
            const row_b = y * W;
            var x: usize = 0;
            while (x < W) : (x += 4) {
                const wt = paper_mod.load4(paper.wet_mask, row_t + x);
                const wb = paper_mod.load4(paper.wet_mask, row_b + x);
                const is_wet = (wt > thresh_v) & (wb > thresh_v);

                const v_cur = paper_mod.load4(self.v, row_b + x);
                const dp = paper_mod.load4(self.p, row_b + x) - paper_mod.load4(self.p, row_t + x);
                const dh = paper_mod.load4(paper.height, row_b + x) - paper_mod.load4(paper.height, row_t + x);
                const ef = (paper_mod.load4(paper.edge_force_y, row_t + x) +
                    paper_mod.load4(paper.edge_force_y, row_b + x)) * half_v;

                const accel = -dp - dh * slope_v + ef * edge_v;
                const v_next = @min(vmax, @max(vmin, v_cur * damp_v + accel * dt_v));
                const masked = @select(f32, is_wet, v_next, zero_v);
                paper_mod.store4(self.v, row_b + x, masked);
            }
        }
    }

    /// Computes divergence with perimeter evaporation sink and runs SIMD Jacobi
    /// pressure projection to enforce nearly divergence-free interior flow while
    /// preserving outward surge toward drying boundaries.
    pub fn relaxDivergence(
        self: *FluidGrid,
        paper: *const PaperGrid,
        iterations: usize,
        evap_rate: f32,
        dt: f32,
    ) void {
        const thresh_v: Vec4 = @splat(0.01);
        const zero_v: Vec4 = @splat(0.0);
        const one_v: Vec4 = @splat(1.0);
        const evap_v: Vec4 = @splat(evap_rate);
        const perim_boost_v: Vec4 = @splat(evap_rate * 2.4);

        // Compute cell divergence + evaporation sink
        for (0..H) |y| {
            const row_c = y * W;
            const row_u = y * U_STRIDE;
            var x: usize = 0;
            while (x < W) : (x += 4) {
                const w = paper_mod.load4(paper.wet_mask, row_c + x);
                const wb = paper_mod.load4(paper.wet_blur, row_c + x);
                const is_wet = w > thresh_v;

                const u_r = paper_mod.load4(self.u, row_u + x + 1);
                const u_l = paper_mod.load4(self.u, row_u + x);
                const v_d = paper_mod.load4(self.v, (y + 1) * W + x);
                const v_u = paper_mod.load4(self.v, row_c + x);

                // Drying perimeter has stronger evaporative sink (drives edge darkening)
                const perim = @max(zero_v, w * (one_v - wb));
                const sink = evap_v + perim * perim_boost_v;
                const d = (u_r - u_l) + (v_d - v_u) + sink;

                paper_mod.store4(self.div, row_c + x, @select(f32, is_wet, d, zero_v));
                paper_mod.store4(self.phi, row_c + x, zero_v);
            }
        }

        // Jacobi Poisson solve: Laplacian(phi) = div
        const quarter_v: Vec4 = @splat(0.25);
        const phi_min: Vec4 = @splat(-4.0);
        const phi_max: Vec4 = @splat(4.0);

        for (0..iterations) |_| {
            for (0..H) |y| {
                const ym = if (y > 0) y - 1 else 0;
                const yp = if (y + 1 < H) y + 1 else H - 1;
                const row_c = y * W;

                if (y > 0 and y + 1 < H) {
                    self.phi_tmp[row_c] = self.jacobiCell(0, y, ym, yp, paper.wet_mask);
                    var x: usize = 1;
                    while (x + 4 <= W - 1) : (x += 4) {
                        const idx = row_c + x;
                        const w = paper_mod.load4(paper.wet_mask, idx);
                        const is_wet = w > thresh_v;

                        const pl = paper_mod.load4(self.phi, idx - 1);
                        const pr = paper_mod.load4(self.phi, idx + 1);
                        const pu = paper_mod.load4(self.phi, ym * W + x);
                        const pd = paper_mod.load4(self.phi, yp * W + x);
                        const rhs = paper_mod.load4(self.div, idx);

                        const next_phi = @min(phi_max, @max(phi_min, (pl + pr + pu + pd - rhs) * quarter_v));
                        paper_mod.store4(self.phi_tmp, idx, @select(f32, is_wet, next_phi, zero_v));
                    }
                    while (x < W) : (x += 1) {
                        self.phi_tmp[row_c + x] = self.jacobiCell(x, y, ym, yp, paper.wet_mask);
                    }
                } else {
                    for (0..W) |x| {
                        self.phi_tmp[row_c + x] = self.jacobiCell(x, y, ym, yp, paper.wet_mask);
                    }
                }
            }

            // Ping-pong phi <-> phi_tmp
            const tmp = self.phi;
            self.phi = self.phi_tmp;
            self.phi_tmp = tmp;
        }

        // Subtract pressure correction gradient from velocities & update shallow-water p
        const vmin: Vec4 = @splat(-2.5);
        const vmax: Vec4 = @splat(2.5);
        const p_max: Vec4 = @splat(3.5);
        const dt_v: Vec4 = @splat(dt);

        for (0..H) |y| {
            const row_c = y * W;
            const row_u = y * U_STRIDE;
            var x: usize = 1;
            while (x + 4 <= W) : (x += 4) {
                const wl = paper_mod.load4(paper.wet_mask, row_c + x - 1);
                const wr = paper_mod.load4(paper.wet_mask, row_c + x);
                const is_wet = (wl > thresh_v) & (wr > thresh_v);

                const u_cur = paper_mod.load4(self.u, row_u + x);
                const g = paper_mod.load4(self.phi, row_c + x) - paper_mod.load4(self.phi, row_c + x - 1);
                const u_corr = @min(vmax, @max(vmin, u_cur - g));
                paper_mod.store4(self.u, row_u + x, @select(f32, is_wet, u_corr, zero_v));
            }
            while (x < W) : (x += 1) {
                const c_l = row_c + x - 1;
                const c_r = row_c + x;
                if (paper.wet_mask[c_l] > 0.01 and paper.wet_mask[c_r] > 0.01) {
                    self.u[row_u + x] = std.math.clamp(self.u[row_u + x] - (self.phi[c_r] - self.phi[c_l]), -2.5, 2.5);
                }
            }
        }

        for (1..H) |y| {
            const row_t = (y - 1) * W;
            const row_b = y * W;
            var x: usize = 0;
            while (x < W) : (x += 4) {
                const wt = paper_mod.load4(paper.wet_mask, row_t + x);
                const wb = paper_mod.load4(paper.wet_mask, row_b + x);
                const is_wet = (wt > thresh_v) & (wb > thresh_v);

                const v_cur = paper_mod.load4(self.v, row_b + x);
                const g = paper_mod.load4(self.phi, row_b + x) - paper_mod.load4(self.phi, row_t + x);
                const v_corr = @min(vmax, @max(vmin, v_cur - g));
                paper_mod.store4(self.v, row_b + x, @select(f32, is_wet, v_corr, zero_v));
            }
        }

        // Update shallow-water pressure/height p via -dt * post-projection divergence + evap
        const phi_scale: Vec4 = @splat(0.15);
        for (0..H) |y| {
            const row_c = y * W;
            const row_u = y * U_STRIDE;
            var x: usize = 0;
            while (x < W) : (x += 4) {
                const w = paper_mod.load4(paper.wet_mask, row_c + x);
                const is_wet = w > thresh_v;

                const u_r = paper_mod.load4(self.u, row_u + x + 1);
                const u_l = paper_mod.load4(self.u, row_u + x);
                const v_d = paper_mod.load4(self.v, (y + 1) * W + x);
                const v_u = paper_mod.load4(self.v, row_c + x);
                const div_now = (u_r - u_l) + (v_d - v_u);

                const p_cur = paper_mod.load4(self.p, row_c + x);
                const phi_c = paper_mod.load4(self.phi, row_c + x);
                const p_next = @min(p_max, @max(zero_v, p_cur - (div_now + evap_v) * dt_v + phi_c * phi_scale));
                paper_mod.store4(self.p, row_c + x, @select(f32, is_wet, p_next, zero_v));
            }
        }
    }

    fn jacobiCell(self: *const FluidGrid, x: usize, y: usize, ym: usize, yp: usize, wet: []const f32) f32 {
        const idx = y * W + x;
        if (wet[idx] <= 0.01) return 0.0;
        const xm = if (x > 0) x - 1 else 0;
        const xp = if (x + 1 < W) x + 1 else W - 1;
        const sum = self.phi[y * W + xm] + self.phi[y * W + xp] + self.phi[ym * W + x] + self.phi[yp * W + x];
        return std.math.clamp((sum - self.div[idx]) * 0.25, -4.0, 4.0);
    }

    /// Semi-Lagrangian advection of velocities (u, v) and fluid depth p.
    pub fn advectFluid(self: *FluidGrid, paper: *const PaperGrid, dt: f32) void {
        // Advect u at vertical faces
        for (0..H) |y| {
            self.u_tmp[y * U_STRIDE] = 0.0;
            self.u_tmp[y * U_STRIDE + W] = 0.0;
            const fy: f32 = @floatFromInt(y);

            for (1..W) |x| {
                const c_l = y * W + x - 1;
                const c_r = y * W + x;
                if (paper.wet_mask[c_l] <= 0.01 or paper.wet_mask[c_r] <= 0.01) {
                    self.u_tmp[y * U_STRIDE + x] = 0.0;
                    continue;
                }
                const u_val = self.u[y * U_STRIDE + x];
                const v_val = 0.25 * (self.v[y * W + x - 1] + self.v[y * W + x] +
                    self.v[(y + 1) * W + x - 1] + self.v[(y + 1) * W + x]);
                const bx = @as(f32, @floatFromInt(x)) - dt * u_val;
                const by = fy - dt * v_val;
                self.u_tmp[y * U_STRIDE + x] = std.math.clamp(sampleU(self.u, bx, by), -2.5, 2.5);
            }
        }

        // Advect v at horizontal faces
        @memset(self.v_tmp[0..W], 0.0);
        @memset(self.v_tmp[H * W .. (H + 1) * W], 0.0);
        for (1..H) |y| {
            const fy: f32 = @floatFromInt(y);
            for (0..W) |x| {
                const c_t = (y - 1) * W + x;
                const c_b = y * W + x;
                if (paper.wet_mask[c_t] <= 0.01 or paper.wet_mask[c_b] <= 0.01) {
                    self.v_tmp[y * W + x] = 0.0;
                    continue;
                }
                const v_val = self.v[y * W + x];
                const u_val = 0.25 * (self.u[(y - 1) * U_STRIDE + x] + self.u[(y - 1) * U_STRIDE + x + 1] +
                    self.u[y * U_STRIDE + x] + self.u[y * U_STRIDE + x + 1]);
                const bx = @as(f32, @floatFromInt(x)) - dt * u_val;
                const by = fy - dt * v_val;
                self.v_tmp[y * W + x] = std.math.clamp(sampleV(self.v, bx, by), -2.5, 2.5);
            }
        }

        // Advect p at cell centers
        for (0..H) |y| {
            const fy: f32 = @floatFromInt(y);
            for (0..W) |x| {
                const idx = y * W + x;
                if (paper.wet_mask[idx] <= 0.01) {
                    self.p_tmp[idx] = 0.0;
                    continue;
                }
                const u_c = 0.5 * (self.u[y * U_STRIDE + x] + self.u[y * U_STRIDE + x + 1]);
                const v_c = 0.5 * (self.v[y * W + x] + self.v[(y + 1) * W + x]);
                const bx = @as(f32, @floatFromInt(x)) - dt * u_c;
                const by = fy - dt * v_c;
                self.p_tmp[idx] = std.math.clamp(sampleCell(self.p, bx, by), 0.0, 3.5);
            }
        }

        @memcpy(self.u, self.u_tmp);
        @memcpy(self.v, self.v_tmp);
        @memcpy(self.p, self.p_tmp);
    }

    /// Curtis Section 4.3: Capillary water absorption into paper pores and
    /// feathered wicking expansion of wet_mask into adjacent dry valleys.
    pub fn capillaryFlow(self: *FluidGrid, paper: *PaperGrid, absorb_rate: f32, diffuse_rate: f32, dt: f32) void {
        // 1. Absorb shallow water into paper pores up to cell capacity
        for (0..CELLS) |i| {
            if (paper.wet_mask[i] > 0.01 and self.p[i] > 0.0) {
                const cap = paper.capacity[i];
                const room = @max(@as(f32, 0.0), cap - paper.pore_sat[i]);
                const absorb = @min(self.p[i] * 0.4, @min(room, absorb_rate * dt));
                paper.pore_sat[i] += absorb;
                self.p[i] = @max(@as(f32, 0.0), self.p[i] - absorb * 0.35);
            }
        }

        // 2. Diffuse capillary water into neighbor pores (use p_tmp as scratch for pore_sat_next)
        for (0..H) |y| {
            const ym = if (y > 0) y - 1 else 0;
            const yp = if (y + 1 < H) y + 1 else H - 1;
            for (0..W) |x| {
                const xm = if (x > 0) x - 1 else 0;
                const xp = if (x + 1 < W) x + 1 else W - 1;
                const idx = y * W + x;

                const s_c = paper.pore_sat[idx];
                const cap_c = paper.capacity[idx];
                var influx: f32 = 0.0;

                const nbrs = [_]usize{ y * W + xm, y * W + xp, ym * W + x, yp * W + x };
                for (nbrs) |n_idx| {
                    const s_n = paper.pore_sat[n_idx];
                    // Wicking spreads when neighbor pore saturation exceeds valley threshold
                    if (s_n > 0.16 and s_n > s_c) {
                        const valley_affinity = 1.15 - 0.55 * paper.height[idx];
                        influx += (s_n - s_c) * diffuse_rate * valley_affinity * dt;
                    }
                }
                self.p_tmp[idx] = std.math.clamp(s_c + influx * 0.25, 0.0, cap_c * 1.15);
            }
        }

        for (0..CELLS) |i| {
            paper.pore_sat[i] = self.p_tmp[i];
            if (paper.pore_sat[i] > 0.20) {
                const target_wet = paper_mod.clamp01((paper.pore_sat[i] - 0.18) * 3.2);
                if (target_wet > paper.wet_mask[i]) {
                    paper.wet_mask[i] = target_wet;
                }
            }
        }
    }
};

fn sampleCell(grid: []const f32, x_in: f32, y_in: f32) f32 {
    const x = std.math.clamp(x_in, 0.0, @as(f32, @floatFromInt(W - 1)));
    const y = std.math.clamp(y_in, 0.0, @as(f32, @floatFromInt(H - 1)));
    const fx = @floor(x);
    const fy = @floor(y);
    const x0: usize = @intFromFloat(fx);
    const y0: usize = @intFromFloat(fy);
    const x1: usize = @min(x0 + 1, W - 1);
    const y1: usize = @min(y0 + 1, H - 1);
    const tx = x - fx;
    const ty = y - fy;

    const c00 = grid[y0 * W + x0];
    const c10 = grid[y0 * W + x1];
    const c01 = grid[y1 * W + x0];
    const c11 = grid[y1 * W + x1];
    return (c00 + (c10 - c00) * tx) * (1.0 - ty) + (c01 + (c11 - c01) * tx) * ty;
}

fn sampleU(grid: []const f32, x_in: f32, y_in: f32) f32 {
    const x = std.math.clamp(x_in, 0.0, @as(f32, @floatFromInt(W)));
    const y = std.math.clamp(y_in, 0.0, @as(f32, @floatFromInt(H - 1)));
    const fx = @floor(x);
    const fy = @floor(y);
    const x0: usize = @intFromFloat(fx);
    const y0: usize = @intFromFloat(fy);
    const x1: usize = @min(x0 + 1, W);
    const y1: usize = @min(y0 + 1, H - 1);
    const tx = x - fx;
    const ty = y - fy;

    const c00 = grid[y0 * U_STRIDE + x0];
    const c10 = grid[y0 * U_STRIDE + x1];
    const c01 = grid[y1 * U_STRIDE + x0];
    const c11 = grid[y1 * U_STRIDE + x1];
    return (c00 + (c10 - c00) * tx) * (1.0 - ty) + (c01 + (c11 - c01) * tx) * ty;
}

fn sampleV(grid: []const f32, x_in: f32, y_in: f32) f32 {
    const x = std.math.clamp(x_in, 0.0, @as(f32, @floatFromInt(W - 1)));
    const y = std.math.clamp(y_in, 0.0, @as(f32, @floatFromInt(H)));
    const fx = @floor(x);
    const fy = @floor(y);
    const x0: usize = @intFromFloat(fx);
    const y0: usize = @intFromFloat(fy);
    const x1: usize = @min(x0 + 1, W - 1);
    const y1: usize = @min(y0 + 1, H);
    const tx = x - fx;
    const ty = y - fy;

    const c00 = grid[y0 * W + x0];
    const c10 = grid[y0 * W + x1];
    const c01 = grid[y1 * W + x0];
    const c11 = grid[y1 * W + x1];
    return (c00 + (c10 - c00) * tx) * (1.0 - ty) + (c01 + (c11 - c01) * tx) * ty;
}
