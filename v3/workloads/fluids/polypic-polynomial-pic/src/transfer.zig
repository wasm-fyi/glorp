const std = @import("std");
const basis = @import("basis.zig");
const mac = @import("mac_grid.zig");
const Basis1D = basis.Basis1D;
const F32x4 = basis.F32x4;

/// PolyPIC Particle-to-Grid (P2G):
/// Scatters each particle's 27 orthonormal polynomial velocity modes onto the 3x3x3
/// quadratic B-spline stencil of each staggered MAC face lattice (u, v, w).
pub fn polypicP2G(grid: *mac.MacGrid) void {
    @memset(grid.u, 0.0);
    @memset(grid.v, 0.0);
    @memset(grid.w, 0.0);
    @memset(grid.wu, 0.0);
    @memset(grid.wv, 0.0);
    @memset(grid.ww, 0.0);

    // Reset fluid/air tags while preserving solid walls and baffle
    for (0..mac.NZ) |iz| {
        for (0..mac.NY) |iy| {
            for (0..mac.NX) |ix| {
                grid.cell_type[mac.cellIdx(ix, iy, iz)] = if (mac.isSolidCell(ix, iy, iz))
                    mac.CELL_SOLID
                else
                    mac.CELL_AIR;
            }
        }
    }

    for (grid.particles[0..grid.particle_count]) |*pt| {
        // Particle coordinates in grid-index space [0, N]
        const gx = pt.x * mac.INV_DX;
        const gy = pt.y * mac.INV_DX;
        const gz = pt.z * mac.INV_DX;

        // Mark containing cell as LIQUID
        const cx = @min(@max(@as(usize, @intFromFloat(@floor(gx))), 1), mac.NX - 2);
        const cy = @min(@max(@as(usize, @intFromFloat(@floor(gy))), 1), mac.NY - 2);
        const cz = @min(@max(@as(usize, @intFromFloat(@floor(gz))), 1), mac.NZ - 2);
        const cid = mac.cellIdx(cx, cy, cz);
        if (grid.cell_type[cid] != mac.CELL_SOLID) {
            grid.cell_type[cid] = mac.CELL_LIQUID;
        }

        // Precompute the 6 1D bases: face-aligned (coord) and cell-centered (coord - 0.5)
        const bx_f = Basis1D.compute(gx, mac.NX + 1);
        const by_f = Basis1D.compute(gy, mac.NY + 1);
        const bz_f = Basis1D.compute(gz, mac.NZ + 1);

        const bx_c = Basis1D.compute(gx - 0.5, mac.NX);
        const by_c = Basis1D.compute(gy - 0.5, mac.NY);
        const bz_c = Basis1D.compute(gz - 0.5, mac.NZ);

        // 1. Scatter U-component onto staggered U faces: (bx_f, by_c, bz_c)
        for (0..3) |dk| {
            const iz = bz_c.base + dk;
            const wz = bz_c.w[dk];
            for (0..3) |dj| {
                const iy = by_c.base + dj;
                const wyz = by_c.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_f.base + di;
                    const w = bx_f.w[di] * wyz;
                    const g = basis.evalTensorBasis27(&bx_f, &by_c, &bz_c, di, dj, dk);
                    const vel = basis.dotModes27(&pt.cu, &g);
                    const ui = mac.uIdx(ix, iy, iz);
                    grid.u[ui] += w * vel;
                    grid.wu[ui] += w;
                }
            }
        }

        // 2. Scatter V-component onto staggered V faces: (bx_c, by_f, bz_c)
        for (0..3) |dk| {
            const iz = bz_c.base + dk;
            const wz = bz_c.w[dk];
            for (0..3) |dj| {
                const iy = by_f.base + dj;
                const wyz = by_f.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_c.base + di;
                    const w = bx_c.w[di] * wyz;
                    const g = basis.evalTensorBasis27(&bx_c, &by_f, &bz_c, di, dj, dk);
                    const vel = basis.dotModes27(&pt.cv, &g);
                    const vi = mac.vIdx(ix, iy, iz);
                    grid.v[vi] += w * vel;
                    grid.wv[vi] += w;
                }
            }
        }

        // 3. Scatter W-component onto staggered W faces: (bx_c, by_c, bz_f)
        for (0..3) |dk| {
            const iz = bz_f.base + dk;
            const wz = bz_f.w[dk];
            for (0..3) |dj| {
                const iy = by_c.base + dj;
                const wyz = by_c.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_c.base + di;
                    const w = bx_c.w[di] * wyz;
                    const g = basis.evalTensorBasis27(&bx_c, &by_c, &bz_f, di, dj, dk);
                    const vel = basis.dotModes27(&pt.cw, &g);
                    const wi = mac.wIdx(ix, iy, iz);
                    grid.w[wi] += w * vel;
                    grid.ww[wi] += w;
                }
            }
        }
    }

    // Normalize staggered face momenta by accumulated B-spline weights
    for (0..mac.NU) |i| {
        if (grid.wu[i] > 1e-8) grid.u[i] /= grid.wu[i] else grid.u[i] = 0.0;
    }
    for (0..mac.NV) |i| {
        if (grid.wv[i] > 1e-8) grid.v[i] /= grid.wv[i] else grid.v[i] = 0.0;
    }
    for (0..mac.NW) |i| {
        if (grid.ww[i] > 1e-8) grid.w[i] /= grid.ww[i] else grid.w[i] = 0.0;
    }
}

/// PolyPIC Grid-to-Particle (G2P):
/// Projects the post-projection divergence-free MAC velocities back onto all 27
/// orthonormal polynomial modes per particle with near-zero energy dissipation.
pub fn polypicG2P(grid: *mac.MacGrid) void {
    const zero_modes = [7]F32x4{
        @splat(0.0), @splat(0.0), @splat(0.0), @splat(0.0),
        @splat(0.0), @splat(0.0), @splat(0.0),
    };

    for (grid.particles[0..grid.particle_count]) |*pt| {
        const gx = pt.x * mac.INV_DX;
        const gy = pt.y * mac.INV_DX;
        const gz = pt.z * mac.INV_DX;

        const bx_f = Basis1D.compute(gx, mac.NX + 1);
        const by_f = Basis1D.compute(gy, mac.NY + 1);
        const bz_f = Basis1D.compute(gz, mac.NZ + 1);

        const bx_c = Basis1D.compute(gx - 0.5, mac.NX);
        const by_c = Basis1D.compute(gy - 0.5, mac.NY);
        const bz_c = Basis1D.compute(gz - 0.5, mac.NZ);

        var cu = zero_modes;
        var cv = zero_modes;
        var cw = zero_modes;

        // 1. Project U faces -> 27 orthonormal modes
        for (0..3) |dk| {
            const iz = bz_c.base + dk;
            const wz = bz_c.w[dk];
            for (0..3) |dj| {
                const iy = by_c.base + dj;
                const wyz = by_c.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_f.base + di;
                    const w = bx_f.w[di] * wyz;
                    const vel = grid.u[mac.uIdx(ix, iy, iz)];
                    const g = basis.evalTensorBasis27(&bx_f, &by_c, &bz_c, di, dj, dk);
                    basis.accumModes27(&cu, &g, w * vel);
                }
            }
        }

        // 2. Project V faces -> 27 orthonormal modes
        for (0..3) |dk| {
            const iz = bz_c.base + dk;
            const wz = bz_c.w[dk];
            for (0..3) |dj| {
                const iy = by_f.base + dj;
                const wyz = by_f.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_c.base + di;
                    const w = bx_c.w[di] * wyz;
                    const vel = grid.v[mac.vIdx(ix, iy, iz)];
                    const g = basis.evalTensorBasis27(&bx_c, &by_f, &bz_c, di, dj, dk);
                    basis.accumModes27(&cv, &g, w * vel);
                }
            }
        }

        // 3. Project W faces -> 27 orthonormal modes
        for (0..3) |dk| {
            const iz = bz_f.base + dk;
            const wz = bz_f.w[dk];
            for (0..3) |dj| {
                const iy = by_c.base + dj;
                const wyz = by_c.w[dj] * wz;
                for (0..3) |di| {
                    const ix = bx_c.base + di;
                    const w = bx_c.w[di] * wyz;
                    const vel = grid.w[mac.wIdx(ix, iy, iz)];
                    const g = basis.evalTensorBasis27(&bx_c, &by_c, &bz_f, di, dj, dk);
                    basis.accumModes27(&cw, &g, w * vel);
                }
            }
        }

        // Apply gentle high-order mode spectral filter (100% linear/APIC preservation)
        inline for (0..7) |k| {
            pt.cu[k] = cu[k] * basis.MODE_DECAY[k];
            pt.cv[k] = cv[k] * basis.MODE_DECAY[k];
            pt.cw[k] = cw[k] * basis.MODE_DECAY[k];
        }
    }
}
