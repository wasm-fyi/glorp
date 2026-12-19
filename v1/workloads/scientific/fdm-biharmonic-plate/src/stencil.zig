const std = @import("std");

pub const GridSpec = struct {
    nx: usize,
    ny: usize,
    lx: f64,
    ly: f64,
    flexural_d: f64,
    poisson_nu: f64,

    pub fn hx(self: GridSpec) f64 {
        return self.lx / @as(f64, @floatFromInt(self.nx + 1));
    }

    pub fn hy(self: GridSpec) f64 {
        return self.ly / @as(f64, @floatFromInt(self.ny + 1));
    }

    pub fn totalNodes(self: GridSpec) usize {
        return self.nx * self.ny;
    }
};

/// Read w at grid coordinates (ix, iy) in [-2 .. nx+1] x [-2 .. ny+1]
/// applying clamped boundary conditions: w = 0 on boundary, w_{-2} = w_0 (dw/dn = 0).
inline fn sampleClamped(w: []const f64, nx: usize, ny: usize, ix: isize, iy: isize) f64 {
    var sx = ix;
    var sy = iy;
    if (sx == -1 or sx == @as(isize, @intCast(nx))) return 0.0;
    if (sy == -1 or sy == @as(isize, @intCast(ny))) return 0.0;
    if (sx == -2) sx = 0 else if (sx == @as(isize, @intCast(nx)) + 1) sx = @as(isize, @intCast(nx)) - 1;
    if (sy == -2) sy = 0 else if (sy == @as(isize, @intCast(ny)) + 1) sy = @as(isize, @intCast(ny)) - 1;
    return w[@as(usize, @intCast(sy)) * nx + @as(usize, @intCast(sx))];
}

/// Apply 13-point Kirchhoff-Love biharmonic operator D * nabla^4 w on clamped rectangular grid.
pub fn applyBiharmonic(spec: GridSpec, w: []const f64, out: []f64) void {
    const nx = spec.nx;
    const ny = spec.ny;
    const hx = spec.hx();
    const hy = spec.hy();
    const hx2 = hx * hx;
    const hy2 = hy * hy;
    const ax = spec.flexural_d / (hx2 * hx2);
    const ay = spec.flexural_d / (hy2 * hy2);
    const axy = 2.0 * spec.flexural_d / (hx2 * hy2);

    for (0..ny) |j| {
        const jy: isize = @intCast(j);
        for (0..nx) |i| {
            const ix: isize = @intCast(i);
            const c = w[j * nx + i];

            const wx_m2 = sampleClamped(w, nx, ny, ix - 2, jy);
            const wx_m1 = sampleClamped(w, nx, ny, ix - 1, jy);
            const wx_p1 = sampleClamped(w, nx, ny, ix + 1, jy);
            const wx_p2 = sampleClamped(w, nx, ny, ix + 2, jy);

            const wy_m2 = sampleClamped(w, nx, ny, ix, jy - 2);
            const wy_m1 = sampleClamped(w, nx, ny, ix, jy - 1);
            const wy_p1 = sampleClamped(w, nx, ny, ix, jy + 1);
            const wy_p2 = sampleClamped(w, nx, ny, ix, jy + 2);

            const w_mm = sampleClamped(w, nx, ny, ix - 1, jy - 1);
            const w_pm = sampleClamped(w, nx, ny, ix + 1, jy - 1);
            const w_mp = sampleClamped(w, nx, ny, ix - 1, jy + 1);
            const w_pp = sampleClamped(w, nx, ny, ix + 1, jy + 1);

            const d4x = ax * (wx_m2 - 4.0 * wx_m1 + 6.0 * c - 4.0 * wx_p1 + wx_p2);
            const d4y = ay * (wy_m2 - 4.0 * wy_m1 + 6.0 * c - 4.0 * wy_p1 + wy_p2);
            const d2x2y = axy * (4.0 * c - 2.0 * (wx_m1 + wx_p1 + wy_m1 + wy_p1) + (w_mm + w_pm + w_mp + w_pp));

            out[j * nx + i] = d4x + d4y + d2x2y;
        }
    }
}

/// Exact diagonal entry A_{ii} at node (i, j) including clamped ghost reflection contributions.
pub fn diagEntry(spec: GridSpec, i: usize, j: usize) f64 {
    const hx = spec.hx();
    const hy = spec.hy();
    const hx2 = hx * hx;
    const hy2 = hy * hy;
    const ax = spec.flexural_d / (hx2 * hx2);
    const ay = spec.flexural_d / (hy2 * hy2);
    const axy = 2.0 * spec.flexural_d / (hx2 * hy2);

    var d = 6.0 * ax + 6.0 * ay + 4.0 * axy;
    if (i == 0) d += ax;
    if (i + 1 == spec.nx) d += ax;
    if (j == 0) d += ay;
    if (j + 1 == spec.ny) d += ay;
    return d;
}

/// Symmetric Gauss-Seidel (SSOR) preconditioner sweep: solves M z = r symmetrically.
pub fn applySsorPrecond(spec: GridSpec, r: []const f64, z: []f64, omega: f64) void {
    const nx = spec.nx;
    const ny = spec.ny;
    const hx = spec.hx();
    const hy = spec.hy();
    const hx2 = hx * hx;
    const hy2 = hy * hy;
    const ax = spec.flexural_d / (hx2 * hx2);
    const ay = spec.flexural_d / (hy2 * hy2);
    const axy = 2.0 * spec.flexural_d / (hx2 * hy2);

    @memset(z, 0.0);

    // Forward sweep
    for (0..ny) |j| {
        const jy: isize = @intCast(j);
        for (0..nx) |i| {
            const ix: isize = @intCast(i);
            const idx = j * nx + i;
            const diag = diagEntry(spec, i, j);

            const wx_m2 = sampleClamped(z, nx, ny, ix - 2, jy);
            const wx_m1 = sampleClamped(z, nx, ny, ix - 1, jy);
            const wx_p1 = sampleClamped(z, nx, ny, ix + 1, jy);
            const wx_p2 = sampleClamped(z, nx, ny, ix + 2, jy);

            const wy_m2 = sampleClamped(z, nx, ny, ix, jy - 2);
            const wy_m1 = sampleClamped(z, nx, ny, ix, jy - 1);
            const wy_p1 = sampleClamped(z, nx, ny, ix, jy + 1);
            const wy_p2 = sampleClamped(z, nx, ny, ix, jy + 2);

            const w_mm = sampleClamped(z, nx, ny, ix - 1, jy - 1);
            const w_pm = sampleClamped(z, nx, ny, ix + 1, jy - 1);
            const w_mp = sampleClamped(z, nx, ny, ix - 1, jy + 1);
            const w_pp = sampleClamped(z, nx, ny, ix + 1, jy + 1);

            const full = ax * (wx_m2 - 4.0 * wx_m1 + 6.0 * z[idx] - 4.0 * wx_p1 + wx_p2) +
                ay * (wy_m2 - 4.0 * wy_m1 + 6.0 * z[idx] - 4.0 * wy_p1 + wy_p2) +
                axy * (4.0 * z[idx] - 2.0 * (wx_m1 + wx_p1 + wy_m1 + wy_p1) + (w_mm + w_pm + w_mp + w_pp));
            const off_diag = full - diag * z[idx];
            z[idx] = (1.0 - omega) * z[idx] + omega * (r[idx] - off_diag) / diag;
        }
    }

    // Backward sweep (ensures exact symmetry M = M^T > 0)
    var j_rev: usize = ny;
    while (j_rev > 0) {
        j_rev -= 1;
        const jy: isize = @intCast(j_rev);
        var i_rev: usize = nx;
        while (i_rev > 0) {
            i_rev -= 1;
            const ix: isize = @intCast(i_rev);
            const idx = j_rev * nx + i_rev;
            const diag = diagEntry(spec, i_rev, j_rev);

            const wx_m2 = sampleClamped(z, nx, ny, ix - 2, jy);
            const wx_m1 = sampleClamped(z, nx, ny, ix - 1, jy);
            const wx_p1 = sampleClamped(z, nx, ny, ix + 1, jy);
            const wx_p2 = sampleClamped(z, nx, ny, ix + 2, jy);

            const wy_m2 = sampleClamped(z, nx, ny, ix, jy - 2);
            const wy_m1 = sampleClamped(z, nx, ny, ix, jy - 1);
            const wy_p1 = sampleClamped(z, nx, ny, ix, jy + 1);
            const wy_p2 = sampleClamped(z, nx, ny, ix, jy + 2);

            const w_mm = sampleClamped(z, nx, ny, ix - 1, jy - 1);
            const w_pm = sampleClamped(z, nx, ny, ix + 1, jy - 1);
            const w_mp = sampleClamped(z, nx, ny, ix - 1, jy + 1);
            const w_pp = sampleClamped(z, nx, ny, ix + 1, jy + 1);

            const full = ax * (wx_m2 - 4.0 * wx_m1 + 6.0 * z[idx] - 4.0 * wx_p1 + wx_p2) +
                ay * (wy_m2 - 4.0 * wy_m1 + 6.0 * z[idx] - 4.0 * wy_p1 + wy_p2) +
                axy * (4.0 * z[idx] - 2.0 * (wx_m1 + wx_p1 + wy_m1 + wy_p1) + (w_mm + w_pm + w_mp + w_pp));
            const off_diag = full - diag * z[idx];
            z[idx] = (1.0 - omega) * z[idx] + omega * (r[idx] - off_diag) / diag;
        }
    }
}

pub const PlateMoments = struct {
    max_w: f64,
    strain_energy: f64,
    max_mxx: f64,
    max_myy: f64,
};

pub fn computePlateMetrics(spec: GridSpec, w: []const f64, q: []const f64) PlateMoments {
    const nx = spec.nx;
    const ny = spec.ny;
    const hx = spec.hx();
    const hy = spec.hy();
    const inv_hx2 = 1.0 / (hx * hx);
    const inv_hy2 = 1.0 / (hy * hy);
    const cell_area = hx * hy;

    var max_w: f64 = 0.0;
    var energy: f64 = 0.0;
    var max_mxx: f64 = 0.0;
    var max_myy: f64 = 0.0;

    for (0..ny) |j| {
        const jy: isize = @intCast(j);
        for (0..nx) |i| {
            const ix: isize = @intCast(i);
            const idx = j * nx + i;
            const c = w[idx];
            max_w = @max(max_w, @abs(c));
            energy += 0.5 * c * q[idx] * cell_area;

            const wxx = (sampleClamped(w, nx, ny, ix - 1, jy) - 2.0 * c + sampleClamped(w, nx, ny, ix + 1, jy)) * inv_hx2;
            const wyy = (sampleClamped(w, nx, ny, ix, jy - 1) - 2.0 * c + sampleClamped(w, nx, ny, ix, jy + 1)) * inv_hy2;
            const mxx = -spec.flexural_d * (wxx + spec.poisson_nu * wyy);
            const myy = -spec.flexural_d * (wyy + spec.poisson_nu * wxx);
            max_mxx = @max(max_mxx, @abs(mxx));
            max_myy = @max(max_myy, @abs(myy));
        }
    }

    return PlateMoments{
        .max_w = max_w,
        .strain_energy = energy,
        .max_mxx = max_mxx,
        .max_myy = max_myy,
    };
}
