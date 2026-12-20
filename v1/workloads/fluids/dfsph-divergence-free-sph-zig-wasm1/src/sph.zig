const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub const NUM_PARTICLES: usize = 360;
pub const MAX_NEIGHBORS: usize = 48;
pub const GRID_W: usize = 24;
pub const GRID_H: usize = 16;
pub const GRID_CELLS: usize = GRID_W * GRID_H;

pub const H: f32 = 0.14;
pub const INV_H: f32 = 1.0 / H;
pub const H2: f32 = H * H;
pub const DOMAIN_W: f32 = @as(f32, @floatFromInt(GRID_W)) * H;
pub const DOMAIN_H: f32 = @as(f32, @floatFromInt(GRID_H)) * H;

pub const PARTICLE_DIAM: f32 = 0.056;
pub const REST_DENS: f32 = 1000.0;
pub const MASS: f32 = REST_DENS * PARTICLE_DIAM * PARTICLE_DIAM; // ~3.136 kg/m
pub const GRAVITY_Y: f32 = -9.81;
pub const VISC_XSPH: f32 = 0.06;
pub const DT: f32 = 0.004;

// 2D Cubic Spline normalization: 40 / (7 * pi * h^2)
pub const SIGMA_2D: f32 = 40.0 / (7.0 * std.math.pi * H * H);
pub const GRAD_SIGMA: f32 = SIGMA_2D * INV_H;

pub const SphState = struct {
    x: []f32,
    y: []f32,
    vx: []f32,
    vy: []f32,
    dens: []f32,
    alpha: []f32,
    kappa: []f32,
    kappa_v: []f32,
    drho_dt: []f32,
    cell_head: []i32,
    part_next: []i32,
    nbr_idx: []u16,
    nbr_gx: []f32,
    nbr_gy: []f32,
    nbr_w: []f32,
    nbr_cnt: []u16,

    pub fn init(alloc: std.mem.Allocator) !SphState {
        return .{
            .x = try alloc.alloc(f32, NUM_PARTICLES),
            .y = try alloc.alloc(f32, NUM_PARTICLES),
            .vx = try alloc.alloc(f32, NUM_PARTICLES),
            .vy = try alloc.alloc(f32, NUM_PARTICLES),
            .dens = try alloc.alloc(f32, NUM_PARTICLES),
            .alpha = try alloc.alloc(f32, NUM_PARTICLES),
            .kappa = try alloc.alloc(f32, NUM_PARTICLES),
            .kappa_v = try alloc.alloc(f32, NUM_PARTICLES),
            .drho_dt = try alloc.alloc(f32, NUM_PARTICLES),
            .cell_head = try alloc.alloc(i32, GRID_CELLS),
            .part_next = try alloc.alloc(i32, NUM_PARTICLES),
            .nbr_idx = try alloc.alloc(u16, NUM_PARTICLES * MAX_NEIGHBORS),
            .nbr_gx = try alloc.alloc(f32, NUM_PARTICLES * MAX_NEIGHBORS),
            .nbr_gy = try alloc.alloc(f32, NUM_PARTICLES * MAX_NEIGHBORS),
            .nbr_w = try alloc.alloc(f32, NUM_PARTICLES * MAX_NEIGHBORS),
            .nbr_cnt = try alloc.alloc(u16, NUM_PARTICLES),
        };
    }

    pub fn setupDamBreak(self: *SphState) void {
        // 18 columns x 20 rows = 360 particles in left water column
        const cols: usize = 18;
        const rows: usize = NUM_PARTICLES / cols;
        var idx: usize = 0;
        for (0..rows) |r| {
            for (0..cols) |c| {
                const px = 0.08 + @as(f32, @floatFromInt(c)) * PARTICLE_DIAM +
                    @as(f32, @floatFromInt(r & 1)) * 0.004;
                const py = 0.08 + @as(f32, @floatFromInt(r)) * PARTICLE_DIAM;
                self.x[idx] = px;
                self.y[idx] = py;
                self.vx[idx] = 0.0;
                self.vy[idx] = 0.0;
                self.kappa[idx] = 0.0;
                self.kappa_v[idx] = 0.0;
                idx += 1;
            }
        }
    }
};

pub inline fn cubicSplineW(r: f32) f32 {
    const q = r * INV_H;
    if (q >= 1.0) return 0.0;
    if (q <= 0.5) {
        const q2 = q * q;
        return SIGMA_2D * (6.0 * q2 * q - 6.0 * q2 + 1.0);
    } else {
        const t = 1.0 - q;
        return SIGMA_2D * 2.0 * t * t * t;
    }
}

pub inline fn cubicSplineGradFactor(r: f32) f32 {
    if (r < 1e-6) return 0.0;
    const q = r * INV_H;
    if (q >= 1.0) return 0.0;
    const dwdq = if (q <= 0.5)
        GRAD_SIGMA * (18.0 * q * q - 12.0 * q)
    else blk: {
        const t = 1.0 - q;
        break :blk -GRAD_SIGMA * 6.0 * t * t;
    };
    return dwdq / r;
}

pub fn buildNeighborhoods(s: *SphState) void {
    @memset(s.cell_head, -1);

    for (0..NUM_PARTICLES) |i| {
        const cx_raw: i32 = @intFromFloat(s.x[i] * INV_H);
        const cy_raw: i32 = @intFromFloat(s.y[i] * INV_H);
        const cx: usize = @intCast(std.math.clamp(cx_raw, 0, @as(i32, @intCast(GRID_W - 1))));
        const cy: usize = @intCast(std.math.clamp(cy_raw, 0, @as(i32, @intCast(GRID_H - 1))));
        const cell = cy * GRID_W + cx;
        s.part_next[i] = s.cell_head[cell];
        s.cell_head[cell] = @intCast(i);
    }

    for (0..NUM_PARTICLES) |i| {
        const xi = s.x[i];
        const yi = s.y[i];
        const cx_raw: i32 = @intFromFloat(xi * INV_H);
        const cy_raw: i32 = @intFromFloat(yi * INV_H);
        const cx = std.math.clamp(cx_raw, 0, @as(i32, @intCast(GRID_W - 1)));
        const cy = std.math.clamp(cy_raw, 0, @as(i32, @intCast(GRID_H - 1)));

        const base = i * MAX_NEIGHBORS;
        var cnt: usize = 0;

        var oy: i32 = -1;
        while (oy <= 1) : (oy += 1) {
            const ny = cy + oy;
            if (ny < 0 or ny >= @as(i32, @intCast(GRID_H))) continue;
            var ox: i32 = -1;
            while (ox <= 1) : (ox += 1) {
                const nx = cx + ox;
                if (nx < 0 or nx >= @as(i32, @intCast(GRID_W))) continue;
                var j = s.cell_head[@as(usize, @intCast(ny)) * GRID_W + @as(usize, @intCast(nx))];
                while (j >= 0) {
                    const ju: usize = @intCast(j);
                    if (ju != i) {
                        const dx = xi - s.x[ju];
                        const dy = yi - s.y[ju];
                        const r2 = dx * dx + dy * dy;
                        if (r2 < H2 and cnt < MAX_NEIGHBORS) {
                            const r = @sqrt(r2);
                            const gf = cubicSplineGradFactor(r);
                            s.nbr_idx[base + cnt] = @intCast(ju);
                            s.nbr_w[base + cnt] = cubicSplineW(r);
                            s.nbr_gx[base + cnt] = dx * gf;
                            s.nbr_gy[base + cnt] = dy * gf;
                            cnt += 1;
                        }
                    }
                    j = s.part_next[ju];
                }
            }
        }
        // Pad remainder up to multiple of 4 with zero-weight self slots for branchless SIMD
        const pad_to = (cnt + 3) & ~@as(usize, 3);
        const lim = @min(pad_to, MAX_NEIGHBORS);
        for (cnt..lim) |k| {
            s.nbr_idx[base + k] = @intCast(i);
            s.nbr_w[base + k] = 0.0;
            s.nbr_gx[base + k] = 0.0;
            s.nbr_gy[base + k] = 0.0;
        }
        s.nbr_cnt[i] = @intCast(cnt);
    }
}

/// Computes SPH density and Bender-Koschier stiffness factor alpha_i using 4-lane SIMD128.
pub fn computeDensitiesAndAlpha(s: *SphState) void {
    const w0 = cubicSplineW(0.0);
    const mass_v: Vec4 = @splat(MASS);

    for (0..NUM_PARTICLES) |i| {
        const cnt: usize = s.nbr_cnt[i];
        const base = i * MAX_NEIGHBORS;

        var v_dens: Vec4 = @splat(0.0);
        var v_gx_sum: Vec4 = @splat(0.0);
        var v_gy_sum: Vec4 = @splat(0.0);
        var v_g2_sum: Vec4 = @splat(0.0);

        var k: usize = 0;
        while (k < cnt) : (k += 4) {
            const vw: Vec4 = s.nbr_w[base + k ..][0..4].*;
            const vgx: Vec4 = s.nbr_gx[base + k ..][0..4].* * mass_v;
            const vgy: Vec4 = s.nbr_gy[base + k ..][0..4].* * mass_v;

            v_dens += vw * mass_v;
            v_gx_sum += vgx;
            v_gy_sum += vgy;
            v_g2_sum += vgx * vgx + vgy * vgy;
        }

        const rho = @max(MASS * w0 + @reduce(.Add, v_dens), 0.1 * REST_DENS);
        const gx_tot = @reduce(.Add, v_gx_sum);
        const gy_tot = @reduce(.Add, v_gy_sum);
        const g2_tot = @reduce(.Add, v_g2_sum);
        const denom = (gx_tot * gx_tot + gy_tot * gy_tot) + g2_tot;

        s.dens[i] = rho;
        s.alpha[i] = if (denom > 1e-6) (rho / denom) else 0.0;
    }
}
