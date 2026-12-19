const std = @import("std");
const types = @import("types.zig");
const kernel = @import("kernel.zig");

const GRID_NX = types.GRID_NX;
const GRID_NY = types.GRID_NY;
const GRID_NZ = types.GRID_NZ;
const GRID_CELLS = types.GRID_CELLS;

inline fn clampCell(v: i32, max_v: usize) usize {
    if (v <= 0) return 0;
    const lim: i32 = @intCast(max_v - 1);
    if (v >= lim) return max_v - 1;
    return @intCast(v);
}

pub inline fn cellCoords(x: f32, y: f32, z: f32) struct { cx: usize, cy: usize, cz: usize } {
    const fx: i32 = @intFromFloat(@floor((x - types.GRID_MIN_X) * types.INV_H));
    const fy: i32 = @intFromFloat(@floor((y - types.GRID_MIN_Y) * types.INV_H));
    const fz: i32 = @intFromFloat(@floor((z - types.GRID_MIN_Z) * types.INV_H));
    return .{
        .cx = clampCell(fx, GRID_NX),
        .cy = clampCell(fy, GRID_NY),
        .cz = clampCell(fz, GRID_NZ),
    };
}

pub inline fn cellHash(cx: usize, cy: usize, cz: usize) usize {
    return (cz * GRID_NY + cy) * GRID_NX + cx;
}

fn expandBits(v_in: u32) u32 {
    var v = v_in & 0x3FF;
    v = (v | (v << 16)) & 0x030000FF;
    v = (v | (v << 8)) & 0x0300F00F;
    v = (v | (v << 4)) & 0x030C30C3;
    v = (v | (v << 2)) & 0x09249249;
    return v;
}

fn morton3D(x: u32, y: u32, z: u32) u32 {
    return (expandBits(x) << 2) | (expandBits(y) << 1) | expandBits(z);
}

fn mortonLessThan(_: void, a: types.MortonEntry, b: types.MortonEntry) bool {
    if (a.code != b.code) return a.code < b.code;
    return a.idx < b.idx;
}

fn permuteArray(arr: *[types.MAX_FLUID]f32, tmp: *[types.MAX_FLUID]f32, pairs: []const types.MortonEntry) void {
    const n = pairs.len;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        tmp[i] = arr[pairs[i].idx];
    }
    @memcpy(arr[0..n], tmp[0..n]);
}

/// Z-order Morton spatial sort of fluid particles using std.sort.pdq for cache-coherent neighbor sweeps.
pub fn mortonSortFluid(sim: *types.SimState) void {
    const n = sim.n_fluid;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const c = cellCoords(sim.px[i], sim.py[i], sim.pz[i]);
        sim.morton_pairs[i] = .{
            .code = morton3D(@intCast(c.cx), @intCast(c.cy), @intCast(c.cz)),
            .idx = @intCast(i),
        };
    }
    std.sort.pdq(types.MortonEntry, sim.morton_pairs[0..n], {}, mortonLessThan);

    const pairs = sim.morton_pairs[0..n];
    permuteArray(&sim.px, &sim.tmp_f, pairs);
    permuteArray(&sim.py, &sim.tmp_f, pairs);
    permuteArray(&sim.pz, &sim.tmp_f, pairs);
    permuteArray(&sim.vx, &sim.tmp_f, pairs);
    permuteArray(&sim.vy, &sim.tmp_f, pairs);
    permuteArray(&sim.vz, &sim.tmp_f, pairs);
    permuteArray(&sim.p, &sim.tmp_f, pairs);
}

/// Builds static uniform grid for Akinci boundary particles and computes boundary volume psi_b.
pub fn buildBoundaryGridAndPsi(sim: *types.SimState) void {
    const nb = sim.n_bound;
    @memset(&sim.b_cell_count, 0);

    var i: usize = 0;
    while (i < nb) : (i += 1) {
        const c = cellCoords(sim.bx[i], sim.by[i], sim.bz[i]);
        const h = cellHash(c.cx, c.cy, c.cz);
        sim.b_part_cell[i] = @intCast(h);
        sim.b_cell_count[h] += 1;
    }

    var prefix: u32 = 0;
    var cidx: usize = 0;
    while (cidx < GRID_CELLS) : (cidx += 1) {
        sim.b_cell_start[cidx] = prefix;
        prefix += sim.b_cell_count[cidx];
        sim.b_cell_count[cidx] = 0;
    }
    sim.b_cell_start[GRID_CELLS] = prefix;

    i = 0;
    while (i < nb) : (i += 1) {
        const h = sim.b_part_cell[i];
        const dst = sim.b_cell_start[h] + sim.b_cell_count[h];
        sim.b_sorted_idx[dst] = @intCast(i);
        sim.b_cell_count[h] += 1;
    }

    // Akinci et al. (2012): psi_b = 1 / sum_{b'} W(|x_b - x_{b'}|, h)
    i = 0;
    while (i < nb) : (i += 1) {
        const x = sim.bx[i];
        const y = sim.by[i];
        const z = sim.bz[i];
        const cc = cellCoords(x, y, z);

        const x0 = if (cc.cx > 0) cc.cx - 1 else 0;
        const x1 = @min(cc.cx + 1, GRID_NX - 1);
        const y0 = if (cc.cy > 0) cc.cy - 1 else 0;
        const y1 = @min(cc.cy + 1, GRID_NY - 1);
        const z0 = if (cc.cz > 0) cc.cz - 1 else 0;
        const z1 = @min(cc.cz + 1, GRID_NZ - 1);

        var delta_b: f32 = 0.0;
        var cz = z0;
        while (cz <= z1) : (cz += 1) {
            var cy = y0;
            while (cy <= y1) : (cy += 1) {
                var cx = x0;
                while (cx <= x1) : (cx += 1) {
                    const ch = cellHash(cx, cy, cz);
                    const start = sim.b_cell_start[ch];
                    const end = sim.b_cell_start[ch + 1];
                    var k = start;
                    while (k < end) : (k += 1) {
                        const j = sim.b_sorted_idx[k];
                        const dx = x - sim.bx[j];
                        const dy = y - sim.by[j];
                        const dz = z - sim.bz[j];
                        const r2 = dx * dx + dy * dy + dz * dz;
                        if (r2 < types.H2) {
                            delta_b += kernel.cubicSplineW(@sqrt(r2));
                        }
                    }
                }
            }
        }
        sim.b_psi[i] = if (delta_b > 1.0e-6) (1.0 / delta_b) else (types.DX * types.DX * types.DX);
    }
}

/// Rebuilds fluid counting-sort spatial grid and explicit CSR neighbor graphs (fluid & boundary)
/// while simultaneously computing exact SPH densities rho_i.
pub fn buildFluidGraphAndDensity(sim: *types.SimState) void {
    const nf = sim.n_fluid;
    @memset(&sim.f_cell_count, 0);

    var i: usize = 0;
    while (i < nf) : (i += 1) {
        const c = cellCoords(sim.px[i], sim.py[i], sim.pz[i]);
        const h = cellHash(c.cx, c.cy, c.cz);
        sim.f_part_cell[i] = @intCast(h);
        sim.f_cell_count[h] += 1;
    }

    var prefix: u32 = 0;
    var cidx: usize = 0;
    while (cidx < GRID_CELLS) : (cidx += 1) {
        sim.f_cell_start[cidx] = prefix;
        prefix += sim.f_cell_count[cidx];
        sim.f_cell_count[cidx] = 0;
    }
    sim.f_cell_start[GRID_CELLS] = prefix;

    i = 0;
    while (i < nf) : (i += 1) {
        const h = sim.f_part_cell[i];
        const dst = sim.f_cell_start[h] + sim.f_cell_count[h];
        sim.f_sorted_idx[dst] = @intCast(i);
        sim.f_cell_count[h] += 1;
    }

    var f_edge: usize = 0;
    var b_edge: usize = 0;
    const w0 = kernel.wZero();

    i = 0;
    while (i < nf) : (i += 1) {
        sim.fnbr_off[i] = @intCast(f_edge);
        sim.bnbr_off[i] = @intCast(b_edge);

        const xi = sim.px[i];
        const yi = sim.py[i];
        const zi = sim.pz[i];
        const cc = cellCoords(xi, yi, zi);

        const x0 = if (cc.cx > 0) cc.cx - 1 else 0;
        const x1 = @min(cc.cx + 1, GRID_NX - 1);
        const y0 = if (cc.cy > 0) cc.cy - 1 else 0;
        const y1 = @min(cc.cy + 1, GRID_NY - 1);
        const z0 = if (cc.cz > 0) cc.cz - 1 else 0;
        const z1 = @min(cc.cz + 1, GRID_NZ - 1);

        var rho_i: f32 = types.PARTICLE_MASS * w0;

        var cz = z0;
        while (cz <= z1) : (cz += 1) {
            var cy = y0;
            while (cy <= y1) : (cy += 1) {
                var cx = x0;
                while (cx <= x1) : (cx += 1) {
                    const ch = cellHash(cx, cy, cz);

                    // Fluid-fluid neighbors
                    const fs = sim.f_cell_start[ch];
                    const fe = sim.f_cell_start[ch + 1];
                    var fk = fs;
                    while (fk < fe) : (fk += 1) {
                        const j = sim.f_sorted_idx[fk];
                        if (j == i) continue;
                        const dx = xi - sim.px[j];
                        const dy = yi - sim.py[j];
                        const dz = zi - sim.pz[j];
                        const r2 = dx * dx + dy * dy + dz * dz;
                        if (r2 < types.H2) {
                            const r = @sqrt(r2);
                            rho_i += types.PARTICLE_MASS * kernel.cubicSplineW(r);
                            if (f_edge < types.MAX_FLUID_EDGES) {
                                const gw = kernel.cubicSplineGradW(dx, dy, dz, r);
                                sim.fnbr_idx[f_edge] = j;
                                sim.fnbr_wx[f_edge] = gw.x;
                                sim.fnbr_wy[f_edge] = gw.y;
                                sim.fnbr_wz[f_edge] = gw.z;
                                f_edge += 1;
                            }
                        }
                    }

                    // Fluid-boundary neighbors (Akinci)
                    const bs = sim.b_cell_start[ch];
                    const be = sim.b_cell_start[ch + 1];
                    var bk = bs;
                    while (bk < be) : (bk += 1) {
                        const b = sim.b_sorted_idx[bk];
                        const dx = xi - sim.bx[b];
                        const dy = yi - sim.by[b];
                        const dz = zi - sim.bz[b];
                        const r2 = dx * dx + dy * dy + dz * dz;
                        if (r2 < types.H2) {
                            const r = @sqrt(r2);
                            rho_i += types.RHO0 * sim.b_psi[b] * kernel.cubicSplineW(r);
                            if (b_edge < types.MAX_BOUND_EDGES) {
                                const gw = kernel.cubicSplineGradW(dx, dy, dz, r);
                                sim.bnbr_idx[b_edge] = b;
                                sim.bnbr_wx[b_edge] = gw.x;
                                sim.bnbr_wy[b_edge] = gw.y;
                                sim.bnbr_wz[b_edge] = gw.z;
                                b_edge += 1;
                            }
                        }
                    }
                }
            }
        }
        sim.rho[i] = @max(rho_i, 0.25 * types.RHO0);
    }

    sim.fnbr_off[nf] = @intCast(f_edge);
    sim.bnbr_off[nf] = @intCast(b_edge);
    sim.fnbr_total = f_edge;
    sim.bnbr_total = b_edge;
}
