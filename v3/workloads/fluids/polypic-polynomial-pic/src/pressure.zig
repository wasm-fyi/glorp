const std = @import("std");
const basis = @import("basis.zig");
const mac = @import("mac_grid.zig");
const F32x4 = basis.F32x4;

/// Apply gravity and enforce solid boundary conditions (no-penetration walls + baffle).
pub fn applyForcesAndBoundary(grid: *mac.MacGrid, dt: f32) void {
    const grav_dt = -9.81 * dt;
    for (0..mac.NZ) |iz| {
        for (0..mac.NY + 1) |iy| {
            for (0..mac.NX) |ix| {
                const vi = mac.vIdx(ix, iy, iz);
                if (grid.wv[vi] > 1e-8) {
                    grid.v[vi] += grav_dt;
                }
            }
        }
    }
    enforceSolidWalls(grid);
}

pub fn enforceSolidWalls(grid: *mac.MacGrid) void {
    for (0..mac.NZ) |iz| {
        for (0..mac.NY) |iy| {
            for (0..mac.NX + 1) |ix| {
                const left_solid = (ix == 0) or (grid.cell_type[mac.cellIdx(ix - 1, iy, iz)] == mac.CELL_SOLID);
                const right_solid = (ix == mac.NX) or (grid.cell_type[mac.cellIdx(ix, iy, iz)] == mac.CELL_SOLID);
                if (left_solid or right_solid) {
                    grid.u[mac.uIdx(ix, iy, iz)] = 0.0;
                }
            }
        }
    }
    for (0..mac.NZ) |iz| {
        for (0..mac.NY + 1) |iy| {
            for (0..mac.NX) |ix| {
                const bot_solid = (iy == 0) or (grid.cell_type[mac.cellIdx(ix, iy - 1, iz)] == mac.CELL_SOLID);
                const top_solid = (iy == mac.NY) or (grid.cell_type[mac.cellIdx(ix, iy, iz)] == mac.CELL_SOLID);
                if (bot_solid or top_solid) {
                    grid.v[mac.vIdx(ix, iy, iz)] = 0.0;
                }
            }
        }
    }
    for (0..mac.NZ + 1) |iz| {
        for (0..mac.NY) |iy| {
            for (0..mac.NX) |ix| {
                const back_solid = (iz == 0) or (grid.cell_type[mac.cellIdx(ix, iy, iz - 1)] == mac.CELL_SOLID);
                const front_solid = (iz == mac.NZ) or (grid.cell_type[mac.cellIdx(ix, iy, iz)] == mac.CELL_SOLID);
                if (back_solid or front_solid) {
                    grid.w[mac.wIdx(ix, iy, iz)] = 0.0;
                }
            }
        }
    }
}

/// Apply the 7-point 3D MAC Poisson operator A * x -> y on LIQUID cells.
fn applyLaplacian(grid: *const mac.MacGrid, x: []const f32, y: []f32) void {
    @memset(y, 0.0);
    for (1..mac.NZ - 1) |iz| {
        for (1..mac.NY - 1) |iy| {
            for (1..mac.NX - 1) |ix| {
                const id = mac.cellIdx(ix, iy, iz);
                if (grid.cell_type[id] != mac.CELL_LIQUID) continue;

                var sum = grid.diag_a[id] * x[id];
                const xm = mac.cellIdx(ix - 1, iy, iz);
                const xp = mac.cellIdx(ix + 1, iy, iz);
                const ym = mac.cellIdx(ix, iy - 1, iz);
                const yp = mac.cellIdx(ix, iy + 1, iz);
                const zm = mac.cellIdx(ix, iy, iz - 1);
                const zp = mac.cellIdx(ix, iy, iz + 1);

                if (grid.cell_type[xm] == mac.CELL_LIQUID) sum -= x[xm];
                if (grid.cell_type[xp] == mac.CELL_LIQUID) sum -= x[xp];
                if (grid.cell_type[ym] == mac.CELL_LIQUID) sum -= x[ym];
                if (grid.cell_type[yp] == mac.CELL_LIQUID) sum -= x[yp];
                if (grid.cell_type[zm] == mac.CELL_LIQUID) sum -= x[zm];
                if (grid.cell_type[zp] == mac.CELL_LIQUID) sum -= x[zp];

                y[id] = sum;
            }
        }
    }
}

fn simdDot(a: []const f32, b: []const f32) f32 {
    var acc0: F32x4 = @splat(0.0);
    var acc1: F32x4 = @splat(0.0);
    var i: usize = 0;
    while (i + 8 <= a.len) : (i += 8) {
        const a0: F32x4 = a[i..][0..4].*;
        const b0: F32x4 = b[i..][0..4].*;
        const a1: F32x4 = a[i + 4 ..][0..4].*;
        const b1: F32x4 = b[i + 4 ..][0..4].*;
        acc0 = @mulAdd(F32x4, a0, b0, acc0);
        acc1 = @mulAdd(F32x4, a1, b1, acc1);
    }
    const s = acc0 + acc1;
    var sum = (s[0] + s[1]) + (s[2] + s[3]);
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

fn simdAxpy(dst: []f32, src: []const f32, alpha: f32) void {
    const va: F32x4 = @splat(alpha);
    var i: usize = 0;
    while (i + 4 <= dst.len) : (i += 4) {
        const vd: F32x4 = dst[i..][0..4].*;
        const vs: F32x4 = src[i..][0..4].*;
        dst[i..][0..4].* = @mulAdd(F32x4, va, vs, vd);
    }
    while (i < dst.len) : (i += 1) {
        dst[i] += alpha * src[i];
    }
}

/// Assemble divergence & diagonal, solve MAC Poisson system via Relaxed-SIMD PCG,
/// and project staggered MAC velocities to be divergence-free.
pub fn projectPressurePCG(grid: *mac.MacGrid, max_iters: usize) u32 {
    @memset(grid.p, 0.0);
    @memset(grid.div, 0.0);
    @memset(grid.diag_a, 0.0);
    @memset(grid.inv_diag, 0.0);

    for (1..mac.NZ - 1) |iz| {
        for (1..mac.NY - 1) |iy| {
            for (1..mac.NX - 1) |ix| {
                const id = mac.cellIdx(ix, iy, iz);
                if (grid.cell_type[id] != mac.CELL_LIQUID) continue;

                const du = grid.u[mac.uIdx(ix + 1, iy, iz)] - grid.u[mac.uIdx(ix, iy, iz)];
                const dv = grid.v[mac.vIdx(ix, iy + 1, iz)] - grid.v[mac.vIdx(ix, iy, iz)];
                const dw = grid.w[mac.wIdx(ix, iy, iz + 1)] - grid.w[mac.wIdx(ix, iy, iz)];
                grid.div[id] = -(du + dv + dw);

                var diag: f32 = 0.0;
                if (grid.cell_type[mac.cellIdx(ix - 1, iy, iz)] != mac.CELL_SOLID) diag += 1.0;
                if (grid.cell_type[mac.cellIdx(ix + 1, iy, iz)] != mac.CELL_SOLID) diag += 1.0;
                if (grid.cell_type[mac.cellIdx(ix, iy - 1, iz)] != mac.CELL_SOLID) diag += 1.0;
                if (grid.cell_type[mac.cellIdx(ix, iy + 1, iz)] != mac.CELL_SOLID) diag += 1.0;
                if (grid.cell_type[mac.cellIdx(ix, iy, iz - 1)] != mac.CELL_SOLID) diag += 1.0;
                if (grid.cell_type[mac.cellIdx(ix, iy, iz + 1)] != mac.CELL_SOLID) diag += 1.0;

                if (diag > 0.0) {
                    diag += 1e-5; // Regularize enclosed fluid pockets
                    grid.diag_a[id] = diag;
                    grid.inv_diag[id] = 1.0 / diag;
                }
            }
        }
    }

    // Initial residual r = rhs (= -div)
    @memcpy(grid.r, grid.div);
    var rz: f32 = 0.0;
    for (0..mac.NCELLS) |i| {
        const zi = grid.r[i] * grid.inv_diag[i];
        grid.z[i] = zi;
        grid.d[i] = zi;
        rz += grid.r[i] * zi;
    }

    const tol2 = 1e-8 * @max(1.0, rz);
    var iters: u32 = 0;

    while (iters < max_iters and rz > tol2) : (iters += 1) {
        applyLaplacian(grid, grid.d, grid.ad);
        const dad = simdDot(grid.d, grid.ad);
        if (dad <= 1e-18) break;

        const alpha = rz / dad;
        simdAxpy(grid.p, grid.d, alpha);
        simdAxpy(grid.r, grid.ad, -alpha);

        var rz_new: f32 = 0.0;
        var i: usize = 0;
        while (i + 4 <= mac.NCELLS) : (i += 4) {
            const vr: F32x4 = grid.r[i..][0..4].*;
            const vd: F32x4 = grid.inv_diag[i..][0..4].*;
            const vz = vr * vd;
            grid.z[i..][0..4].* = vz;
            const prod = vr * vz;
            rz_new += (prod[0] + prod[1]) + (prod[2] + prod[3]);
        }
        while (i < mac.NCELLS) : (i += 1) {
            const zi = grid.r[i] * grid.inv_diag[i];
            grid.z[i] = zi;
            rz_new += grid.r[i] * zi;
        }

        if (rz_new <= tol2) {
            iters += 1;
            break;
        }

        const beta = rz_new / rz;
        const vb: F32x4 = @splat(beta);
        i = 0;
        while (i + 4 <= mac.NCELLS) : (i += 4) {
            const vd: F32x4 = grid.d[i..][0..4].*;
            const vz: F32x4 = grid.z[i..][0..4].*;
            grid.d[i..][0..4].* = @mulAdd(F32x4, vb, vd, vz);
        }
        while (i < mac.NCELLS) : (i += 1) {
            grid.d[i] = grid.z[i] + beta * grid.d[i];
        }
        rz = rz_new;
    }

    // Subtract pressure gradient from staggered MAC faces
    for (1..mac.NZ - 1) |iz| {
        for (1..mac.NY - 1) |iy| {
            for (1..mac.NX) |ix| {
                const t0 = grid.cell_type[mac.cellIdx(ix - 1, iy, iz)];
                const t1 = grid.cell_type[mac.cellIdx(ix, iy, iz)];
                if (t0 == mac.CELL_SOLID or t1 == mac.CELL_SOLID) continue;
                if (t0 == mac.CELL_LIQUID or t1 == mac.CELL_LIQUID) {
                    const p0 = grid.p[mac.cellIdx(ix - 1, iy, iz)];
                    const p1 = grid.p[mac.cellIdx(ix, iy, iz)];
                    grid.u[mac.uIdx(ix, iy, iz)] -= (p1 - p0);
                }
            }
        }
    }
    for (1..mac.NZ - 1) |iz| {
        for (1..mac.NY) |iy| {
            for (1..mac.NX - 1) |ix| {
                const t0 = grid.cell_type[mac.cellIdx(ix, iy - 1, iz)];
                const t1 = grid.cell_type[mac.cellIdx(ix, iy, iz)];
                if (t0 == mac.CELL_SOLID or t1 == mac.CELL_SOLID) continue;
                if (t0 == mac.CELL_LIQUID or t1 == mac.CELL_LIQUID) {
                    const p0 = grid.p[mac.cellIdx(ix, iy - 1, iz)];
                    const p1 = grid.p[mac.cellIdx(ix, iy, iz)];
                    grid.v[mac.vIdx(ix, iy, iz)] -= (p1 - p0);
                }
            }
        }
    }
    for (1..mac.NZ) |iz| {
        for (1..mac.NY - 1) |iy| {
            for (1..mac.NX - 1) |ix| {
                const t0 = grid.cell_type[mac.cellIdx(ix, iy, iz - 1)];
                const t1 = grid.cell_type[mac.cellIdx(ix, iy, iz)];
                if (t0 == mac.CELL_SOLID or t1 == mac.CELL_SOLID) continue;
                if (t0 == mac.CELL_LIQUID or t1 == mac.CELL_LIQUID) {
                    const p0 = grid.p[mac.cellIdx(ix, iy, iz - 1)];
                    const p1 = grid.p[mac.cellIdx(ix, iy, iz)];
                    grid.w[mac.wIdx(ix, iy, iz)] -= (p1 - p0);
                }
            }
        }
    }
    enforceSolidWalls(grid);
    return iters;
}
