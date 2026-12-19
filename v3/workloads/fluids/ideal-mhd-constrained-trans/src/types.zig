const std = @import("std");

pub const NX: usize = 64;
pub const NY: usize = 64;
pub const NCELLS: usize = NX * NY;
pub const NFACE_X: usize = (NX + 1) * NY;
pub const NFACE_Y: usize = NX * (NY + 1);
pub const NCORNER: usize = (NX + 1) * (NY + 1);

pub const GAMMA: f64 = 5.0 / 3.0;
pub const GAMMA_M1: f64 = GAMMA - 1.0;
pub const INV_GAMMA_M1: f64 = 1.0 / GAMMA_M1;
pub const RHO_FLOOR: f64 = 1.0e-6;
pub const P_FLOOR: f64 = 1.0e-6;
pub const CFL: f64 = 0.35;

pub const Vec4 = @Vector(4, f64);

pub const Prim = struct {
    rho: f64,
    vx: f64,
    vy: f64,
    vz: f64,
    p: f64,
    bx: f64,
    by: f64,
    bz: f64,
};

pub const Cons = struct {
    rho: f64,
    mx: f64,
    my: f64,
    mz: f64,
    e: f64,
    bx: f64,
    by: f64,
    bz: f64,
};

pub const Flux = struct {
    rho: f64,
    mx: f64,
    my: f64,
    mz: f64,
    e: f64,
    bx: f64,
    by: f64,
    bz: f64,
};

pub inline fn cellIdx(i: usize, j: usize) usize {
    return j * NX + i;
}

pub inline fn wrapX(i: isize) usize {
    const n: isize = @intCast(NX);
    return @intCast(@mod(i, n));
}

pub inline fn wrapY(j: isize) usize {
    const n: isize = @intCast(NY);
    return @intCast(@mod(j, n));
}

pub inline fn faceXIdx(i: usize, j: usize) usize {
    return j * (NX + 1) + i;
}

pub inline fn faceYIdx(i: usize, j: usize) usize {
    return j * NX + i;
}

pub inline fn cornerIdx(i: usize, j: usize) usize {
    return j * (NX + 1) + i;
}

pub inline fn primToCons(w: Prim) Cons {
    const ke = 0.5 * w.rho * (w.vx * w.vx + w.vy * w.vy + w.vz * w.vz);
    const me = 0.5 * (w.bx * w.bx + w.by * w.by + w.bz * w.bz);
    return .{
        .rho = w.rho,
        .mx = w.rho * w.vx,
        .my = w.rho * w.vy,
        .mz = w.rho * w.vz,
        .e = w.p * INV_GAMMA_M1 + ke + me,
        .bx = w.bx,
        .by = w.by,
        .bz = w.bz,
    };
}

pub inline fn consToPrim(u: Cons) Prim {
    const rho = @max(u.rho, RHO_FLOOR);
    const inv_rho = 1.0 / rho;
    const vx = u.mx * inv_rho;
    const vy = u.my * inv_rho;
    const vz = u.mz * inv_rho;
    const ke = 0.5 * rho * (vx * vx + vy * vy + vz * vz);
    const me = 0.5 * (u.bx * u.bx + u.by * u.by + u.bz * u.bz);
    const p = @max((u.e - ke - me) * GAMMA_M1, P_FLOOR);
    return .{
        .rho = rho,
        .vx = vx,
        .vy = vy,
        .vz = vz,
        .p = p,
        .bx = u.bx,
        .by = u.by,
        .bz = u.bz,
    };
}

pub const StateGrid = struct {
    // Cell-centered conserved SoA arrays (memory64 aligned)
    rho: [NCELLS]f64 = undefined,
    mx: [NCELLS]f64 = undefined,
    my: [NCELLS]f64 = undefined,
    mz: [NCELLS]f64 = undefined,
    e: [NCELLS]f64 = undefined,
    bx_c: [NCELLS]f64 = undefined,
    by_c: [NCELLS]f64 = undefined,
    bz_c: [NCELLS]f64 = undefined,

    // Staggered face-centered magnetic fields:
    // bx_f lives at (i - 1/2, j) for i in 0..NX, j in 0..NY-1
    // by_f lives at (i, j - 1/2) for i in 0..NX-1, j in 0..NY
    bx_f: [NFACE_X]f64 = undefined,
    by_f: [NFACE_Y]f64 = undefined,

    pub fn loadCons(self: *const StateGrid, idx: usize) Cons {
        return .{
            .rho = self.rho[idx],
            .mx = self.mx[idx],
            .my = self.my[idx],
            .mz = self.mz[idx],
            .e = self.e[idx],
            .bx = self.bx_c[idx],
            .by = self.by_c[idx],
            .bz = self.bz_c[idx],
        };
    }

    pub fn storeCons(self: *StateGrid, idx: usize, u: Cons) void {
        self.rho[idx] = u.rho;
        self.mx[idx] = u.mx;
        self.my[idx] = u.my;
        self.mz[idx] = u.mz;
        self.e[idx] = u.e;
        self.bx_c[idx] = u.bx;
        self.by_c[idx] = u.by;
        self.bz_c[idx] = u.bz;
    }

    pub fn syncFaceBToCenters(self: *StateGrid) void {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const c = cellIdx(i, j);
                const old_bx = self.bx_c[c];
                const old_by = self.by_c[c];
                const new_bx = 0.5 * (self.bx_f[faceXIdx(i, j)] + self.bx_f[faceXIdx(i + 1, j)]);
                const new_by = 0.5 * (self.by_f[faceYIdx(i, j)] + self.by_f[faceYIdx(i, j + 1)]);
                const old_me = 0.5 * (old_bx * old_bx + old_by * old_by);
                const new_me = 0.5 * (new_bx * new_bx + new_by * new_by);
                self.bx_c[c] = new_bx;
                self.by_c[c] = new_by;
                // Keep internal energy consistent with exact face-averaged magnetic energy
                const e_adj = self.e[c] - old_me + new_me;
                const rho = @max(self.rho[c], RHO_FLOOR);
                const ke = 0.5 * (self.mx[c] * self.mx[c] + self.my[c] * self.my[c] + self.mz[c] * self.mz[c]) / rho;
                const bz_me = 0.5 * self.bz_c[c] * self.bz_c[c];
                const e_min = P_FLOOR * INV_GAMMA_M1 + ke + new_me + bz_me;
                self.e[c] = @max(e_adj, e_min);
            }
        }
    }
};

pub const Workspace = struct {
    u0: StateGrid = .{},
    u1: StateGrid = .{},

    // Cached primitive arrays for vectorized slope reconstruction
    w_rho: [NCELLS]f64 = undefined,
    w_vx: [NCELLS]f64 = undefined,
    w_vy: [NCELLS]f64 = undefined,
    w_vz: [NCELLS]f64 = undefined,
    w_p: [NCELLS]f64 = undefined,
    w_bx: [NCELLS]f64 = undefined,
    w_by: [NCELLS]f64 = undefined,
    w_bz: [NCELLS]f64 = undefined,

    // Face fluxes for X and Y sweeps
    fx_rho: [NFACE_X]f64 = undefined,
    fx_mx: [NFACE_X]f64 = undefined,
    fx_my: [NFACE_X]f64 = undefined,
    fx_mz: [NFACE_X]f64 = undefined,
    fx_e: [NFACE_X]f64 = undefined,
    fx_by: [NFACE_X]f64 = undefined,
    fx_bz: [NFACE_X]f64 = undefined,

    fy_rho: [NFACE_Y]f64 = undefined,
    fy_mx: [NFACE_Y]f64 = undefined,
    fy_my: [NFACE_Y]f64 = undefined,
    fy_mz: [NFACE_Y]f64 = undefined,
    fy_e: [NFACE_Y]f64 = undefined,
    fy_bx: [NFACE_Y]f64 = undefined,
    fy_bz: [NFACE_Y]f64 = undefined,

    // Constrained Transport cell-centered and corner-centered EMF (Ez)
    ez_cell: [NCELLS]f64 = undefined,
    ez_corner: [NCORNER]f64 = undefined,

    pub fn fillPrimitivesAndEmf(self: *Workspace, g: *const StateGrid) void {
        const half: Vec4 = @splat(0.5);
        const gm1: Vec4 = @splat(GAMMA_M1);
        const r_floor: Vec4 = @splat(RHO_FLOOR);
        const p_floor: Vec4 = @splat(P_FLOOR);
        const one: Vec4 = @splat(1.0);

        var idx: usize = 0;
        while (idx < NCELLS) : (idx += 4) {
            const rho_raw: Vec4 = g.rho[idx..][0..4].*;
            const rho = @max(rho_raw, r_floor);
            const inv_rho = one / rho;

            const mx: Vec4 = g.mx[idx..][0..4].*;
            const my: Vec4 = g.my[idx..][0..4].*;
            const mz: Vec4 = g.mz[idx..][0..4].*;
            const e: Vec4 = g.e[idx..][0..4].*;
            const bx: Vec4 = g.bx_c[idx..][0..4].*;
            const by: Vec4 = g.by_c[idx..][0..4].*;
            const bz: Vec4 = g.bz_c[idx..][0..4].*;

            const vx = mx * inv_rho;
            const vy = my * inv_rho;
            const vz = mz * inv_rho;
            const ke = half * rho * (vx * vx + vy * vy + vz * vz);
            const me = half * (bx * bx + by * by + bz * bz);
            const p = @max((e - ke - me) * gm1, p_floor);
            // Reference cell-centered electric field Ez = vy*Bx - vx*By
            const ez = vy * bx - vx * by;

            self.w_rho[idx..][0..4].* = rho;
            self.w_vx[idx..][0..4].* = vx;
            self.w_vy[idx..][0..4].* = vy;
            self.w_vz[idx..][0..4].* = vz;
            self.w_p[idx..][0..4].* = p;
            self.w_bx[idx..][0..4].* = bx;
            self.w_by[idx..][0..4].* = by;
            self.w_bz[idx..][0..4].* = bz;
            self.ez_cell[idx..][0..4].* = ez;
        }
    }

    pub fn loadPrim(self: *const Workspace, idx: usize) Prim {
        return .{
            .rho = self.w_rho[idx],
            .vx = self.w_vx[idx],
            .vy = self.w_vy[idx],
            .vz = self.w_vz[idx],
            .p = self.w_p[idx],
            .bx = self.w_bx[idx],
            .by = self.w_by[idx],
            .bz = self.w_bz[idx],
        };
    }

    pub fn computeDt(self: *const Workspace, dx: f64, dy: f64) f64 {
        var max_rate: f64 = 1.0e-12;
        var idx: usize = 0;
        while (idx < NCELLS) : (idx += 1) {
            const rho = self.w_rho[idx];
            const inv_rho = 1.0 / rho;
            const a2 = GAMMA * self.w_p[idx] * inv_rho;
            const bx = self.w_bx[idx];
            const by = self.w_by[idx];
            const bz = self.w_bz[idx];
            const b2_rho = (bx * bx + by * by + bz * bz) * inv_rho;
            const sum_v2 = a2 + b2_rho;

            const disc_x = @max(0.0, sum_v2 * sum_v2 - 4.0 * a2 * (bx * bx * inv_rho));
            const cfx = @sqrt(0.5 * (sum_v2 + @sqrt(disc_x)));

            const disc_y = @max(0.0, sum_v2 * sum_v2 - 4.0 * a2 * (by * by * inv_rho));
            const cfy = @sqrt(0.5 * (sum_v2 + @sqrt(disc_y)));

            const rx = (@abs(self.w_vx[idx]) + cfx) / dx;
            const ry = (@abs(self.w_vy[idx]) + cfy) / dy;
            const rate = @max(rx, ry);
            if (rate > max_rate) max_rate = rate;
        }
        return CFL / max_rate;
    }
};

pub fn hashF64(h: *std.hash.Wyhash, v: f64) void {
    const bits: u64 = @bitCast(if (v == 0.0) @as(f64, 0.0) else v);
    h.update(std.mem.asBytes(&bits));
}
