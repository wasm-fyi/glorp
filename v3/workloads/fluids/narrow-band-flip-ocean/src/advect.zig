const tg = @import("tile_grid.zig");

const NX = tg.NX;
const NY = tg.NY;
const NZ = tg.NZ;
const DX = tg.DX;
const INV_DX = tg.INV_DX;

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,
};

pub fn sampleU(u: *const [tg.NU]f32, x: f32, y: f32, z: f32) f32 {
    const gx = x * INV_DX;
    const gy = y * INV_DX - 0.5;
    const gz = z * INV_DX - 0.5;

    const ix0_i: i32 = @intFromFloat(@floor(gx));
    const iy0_i: i32 = @intFromFloat(@floor(gy));
    const iz0_i: i32 = @intFromFloat(@floor(gz));

    const fx = @max(0.0, @min(1.0, gx - @as(f32, @floatFromInt(ix0_i))));
    const fy = @max(0.0, @min(1.0, gy - @as(f32, @floatFromInt(iy0_i))));
    const fz = @max(0.0, @min(1.0, gz - @as(f32, @floatFromInt(iz0_i))));

    const ix0 = tg.clampIdx(ix0_i, NX + 1);
    const ix1 = tg.clampIdx(ix0_i + 1, NX + 1);
    const j0 = tg.clampIdx(iy0_i, NY);
    const j1 = tg.clampIdx(iy0_i + 1, NY);
    const k0 = tg.clampIdx(iz0_i, NZ);
    const k1 = tg.clampIdx(iz0_i + 1, NZ);

    const c000 = u[tg.uIdx(ix0, j0, k0)];
    const c100 = u[tg.uIdx(ix1, j0, k0)];
    const c010 = u[tg.uIdx(ix0, j1, k0)];
    const c110 = u[tg.uIdx(ix1, j1, k0)];
    const c001 = u[tg.uIdx(ix0, j0, k1)];
    const c101 = u[tg.uIdx(ix1, j0, k1)];
    const c011 = u[tg.uIdx(ix0, j1, k1)];
    const c111 = u[tg.uIdx(ix1, j1, k1)];

    const c00 = c000 + fx * (c100 - c000);
    const c10 = c010 + fx * (c110 - c010);
    const c01 = c001 + fx * (c101 - c001);
    const c11 = c011 + fx * (c111 - c011);
    const c0 = c00 + fy * (c10 - c00);
    const c1 = c01 + fy * (c11 - c01);
    return c0 + fz * (c1 - c0);
}

pub fn sampleV(v: *const [tg.NV]f32, x: f32, y: f32, z: f32) f32 {
    const gx = x * INV_DX - 0.5;
    const gy = y * INV_DX;
    const gz = z * INV_DX - 0.5;

    const ix0_i: i32 = @intFromFloat(@floor(gx));
    const iy0_i: i32 = @intFromFloat(@floor(gy));
    const iz0_i: i32 = @intFromFloat(@floor(gz));

    const fx = @max(0.0, @min(1.0, gx - @as(f32, @floatFromInt(ix0_i))));
    const fy = @max(0.0, @min(1.0, gy - @as(f32, @floatFromInt(iy0_i))));
    const fz = @max(0.0, @min(1.0, gz - @as(f32, @floatFromInt(iz0_i))));

    const ix0 = tg.clampIdx(ix0_i, NX);
    const ix1 = tg.clampIdx(ix0_i + 1, NX);
    const j0 = tg.clampIdx(iy0_i, NY + 1);
    const j1 = tg.clampIdx(iy0_i + 1, NY + 1);
    const k0 = tg.clampIdx(iz0_i, NZ);
    const k1 = tg.clampIdx(iz0_i + 1, NZ);

    const c000 = v[tg.vIdx(ix0, j0, k0)];
    const c100 = v[tg.vIdx(ix1, j0, k0)];
    const c010 = v[tg.vIdx(ix0, j1, k0)];
    const c110 = v[tg.vIdx(ix1, j1, k0)];
    const c001 = v[tg.vIdx(ix0, j0, k1)];
    const c101 = v[tg.vIdx(ix1, j0, k1)];
    const c011 = v[tg.vIdx(ix0, j1, k1)];
    const c111 = v[tg.vIdx(ix1, j1, k1)];

    const c00 = c000 + fx * (c100 - c000);
    const c10 = c010 + fx * (c110 - c010);
    const c01 = c001 + fx * (c101 - c001);
    const c11 = c011 + fx * (c111 - c011);
    const c0 = c00 + fy * (c10 - c00);
    const c1 = c01 + fy * (c11 - c01);
    return c0 + fz * (c1 - c0);
}

pub fn sampleW(w: *const [tg.NW]f32, x: f32, y: f32, z: f32) f32 {
    const gx = x * INV_DX - 0.5;
    const gy = y * INV_DX - 0.5;
    const gz = z * INV_DX;

    const ix0_i: i32 = @intFromFloat(@floor(gx));
    const iy0_i: i32 = @intFromFloat(@floor(gy));
    const iz0_i: i32 = @intFromFloat(@floor(gz));

    const fx = @max(0.0, @min(1.0, gx - @as(f32, @floatFromInt(ix0_i))));
    const fy = @max(0.0, @min(1.0, gy - @as(f32, @floatFromInt(iy0_i))));
    const fz = @max(0.0, @min(1.0, gz - @as(f32, @floatFromInt(iz0_i))));

    const ix0 = tg.clampIdx(ix0_i, NX);
    const ix1 = tg.clampIdx(ix0_i + 1, NX);
    const j0 = tg.clampIdx(iy0_i, NY);
    const j1 = tg.clampIdx(iy0_i + 1, NY);
    const k0 = tg.clampIdx(iz0_i, NZ + 1);
    const k1 = tg.clampIdx(iz0_i + 1, NZ + 1);

    const c000 = w[tg.wIdx(ix0, j0, k0)];
    const c100 = w[tg.wIdx(ix1, j0, k0)];
    const c010 = w[tg.wIdx(ix0, j1, k0)];
    const c110 = w[tg.wIdx(ix1, j1, k0)];
    const c001 = w[tg.wIdx(ix0, j0, k1)];
    const c101 = w[tg.wIdx(ix1, j0, k1)];
    const c011 = w[tg.wIdx(ix0, j1, k1)];
    const c111 = w[tg.wIdx(ix1, j1, k1)];

    const c00 = c000 + fx * (c100 - c000);
    const c10 = c010 + fx * (c110 - c010);
    const c01 = c001 + fx * (c101 - c001);
    const c11 = c011 + fx * (c111 - c011);
    const c0 = c00 + fy * (c10 - c00);
    const c1 = c01 + fy * (c11 - c01);
    return c0 + fz * (c1 - c0);
}

pub inline fn sampleVelocity(sim: *const tg.OceanSim, x: f32, y: f32, z: f32) Vec3 {
    return .{
        .x = sampleU(&sim.u, x, y, z),
        .y = sampleV(&sim.v, x, y, z),
        .z = sampleW(&sim.w, x, y, z),
    };
}

pub inline fn sampleOldVelocity(sim: *const tg.OceanSim, x: f32, y: f32, z: f32) Vec3 {
    return .{
        .x = sampleU(&sim.u_old, x, y, z),
        .y = sampleV(&sim.v_old, x, y, z),
        .z = sampleW(&sim.w_old, x, y, z),
    };
}

/// Pure-grid RK2 semi-Lagrangian MAC advection for deep ocean interior velocities
/// (runs on active tiles only, leaving deep air untouched).
pub fn advectDeepGridVelocities(sim: *tg.OceanSim, dt: f32) void {
    @memset(&sim.u_grid, 0.0);
    @memset(&sim.v_grid, 0.0);
    @memset(&sim.w_grid, 0.0);

    var ti: usize = 0;
    while (ti < sim.num_active_tiles) : (ti += 1) {
        const tid: usize = sim.active_tiles[ti];
        const tx = tid % tg.TNX;
        const ty = (tid / tg.TNX) % tg.TNY;
        const tz = tid / (tg.TNX * tg.TNY);

        const i_start = tx * tg.TILE_DIM;
        const j_start = ty * tg.TILE_DIM;
        const k_start = tz * tg.TILE_DIM;

        // U faces inside tile (plus right border if last tile)
        const i_u_end = if (tx + 1 == tg.TNX) NX + 1 else i_start + tg.TILE_DIM;
        var k = k_start;
        while (k < k_start + tg.TILE_DIM) : (k += 1) {
            const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
            var j = j_start;
            while (j < j_start + tg.TILE_DIM) : (j += 1) {
                const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
                var i = i_start;
                while (i < i_u_end) : (i += 1) {
                    const x = @as(f32, @floatFromInt(i)) * DX;
                    const v0 = sampleVelocity(sim, x, y, z);
                    const vm = sampleVelocity(sim, x - 0.5 * dt * v0.x, y - 0.5 * dt * v0.y, z - 0.5 * dt * v0.z);
                    sim.u_grid[tg.uIdx(i, j, k)] = sampleU(&sim.u, x - dt * vm.x, y - dt * vm.y, z - dt * vm.z);
                }
            }
        }

        // V faces inside tile
        const j_v_end = if (ty + 1 == tg.TNY) NY + 1 else j_start + tg.TILE_DIM;
        k = k_start;
        while (k < k_start + tg.TILE_DIM) : (k += 1) {
            const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
            var j = j_start;
            while (j < j_v_end) : (j += 1) {
                const y = @as(f32, @floatFromInt(j)) * DX;
                var i = i_start;
                while (i < i_start + tg.TILE_DIM) : (i += 1) {
                    const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                    const v0 = sampleVelocity(sim, x, y, z);
                    const vm = sampleVelocity(sim, x - 0.5 * dt * v0.x, y - 0.5 * dt * v0.y, z - 0.5 * dt * v0.z);
                    sim.v_grid[tg.vIdx(i, j, k)] = sampleV(&sim.v, x - dt * vm.x, y - dt * vm.y, z - dt * vm.z);
                }
            }
        }

        // W faces inside tile
        const k_w_end = if (tz + 1 == tg.TNZ) NZ + 1 else k_start + tg.TILE_DIM;
        k = k_start;
        while (k < k_w_end) : (k += 1) {
            const z = @as(f32, @floatFromInt(k)) * DX;
            var j = j_start;
            while (j < j_start + tg.TILE_DIM) : (j += 1) {
                const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
                var i = i_start;
                while (i < i_start + tg.TILE_DIM) : (i += 1) {
                    const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                    const v0 = sampleVelocity(sim, x, y, z);
                    const vm = sampleVelocity(sim, x - 0.5 * dt * v0.x, y - 0.5 * dt * v0.y, z - 0.5 * dt * v0.z);
                    sim.w_grid[tg.wIdx(i, j, k)] = sampleW(&sim.w, x - dt * vm.x, y - dt * vm.y, z - dt * vm.z);
                }
            }
        }
    }
}

/// Extrapolates fluid MAC face velocities into adjacent air cells (4 BFS layers)
/// so breaking wave crests and newly airborne particles have smooth velocity fields.
pub fn extrapolateVelocities(sim: *tg.OceanSim, layers: usize) void {
    // Mark faces touching at least one fluid cell (phi < 0) as valid
    @memset(&sim.u_valid, 0);
    @memset(&sim.v_valid, 0);
    @memset(&sim.w_valid, 0);

    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const c = tg.cellIdx(i, j, k);
                if (sim.solid[c] == 0 and sim.phi[c] < 0.0) {
                    sim.u_valid[tg.uIdx(i, j, k)] = 1;
                    sim.u_valid[tg.uIdx(i + 1, j, k)] = 1;
                    sim.v_valid[tg.vIdx(i, j, k)] = 1;
                    sim.v_valid[tg.vIdx(i, j + 1, k)] = 1;
                    sim.w_valid[tg.wIdx(i, j, k)] = 1;
                    sim.w_valid[tg.wIdx(i, j, k + 1)] = 1;
                }
            }
        }
    }

    var layer: usize = 0;
    while (layer < layers) : (layer += 1) {
        // Extrapolate U
        @memcpy(&sim.u_valid_tmp, &sim.u_valid);
        @memcpy(&sim.u_acc, &sim.u);
        k = 0;
        while (k < NZ) : (k += 1) {
            var j: usize = 0;
            while (j < NY) : (j += 1) {
                var i: usize = 0;
                while (i <= NX) : (i += 1) {
                    const idx = tg.uIdx(i, j, k);
                    if (sim.u_valid[idx] != 0) continue;
                    var sum: f32 = 0.0;
                    var cnt: f32 = 0.0;
                    if (i > 0 and sim.u_valid[tg.uIdx(i - 1, j, k)] != 0) {
                        sum += sim.u[tg.uIdx(i - 1, j, k)];
                        cnt += 1.0;
                    }
                    if (i < NX and sim.u_valid[tg.uIdx(i + 1, j, k)] != 0) {
                        sum += sim.u[tg.uIdx(i + 1, j, k)];
                        cnt += 1.0;
                    }
                    if (j > 0 and sim.u_valid[tg.uIdx(i, j - 1, k)] != 0) {
                        sum += sim.u[tg.uIdx(i, j - 1, k)];
                        cnt += 1.0;
                    }
                    if (j + 1 < NY and sim.u_valid[tg.uIdx(i, j + 1, k)] != 0) {
                        sum += sim.u[tg.uIdx(i, j + 1, k)];
                        cnt += 1.0;
                    }
                    if (k > 0 and sim.u_valid[tg.uIdx(i, j, k - 1)] != 0) {
                        sum += sim.u[tg.uIdx(i, j, k - 1)];
                        cnt += 1.0;
                    }
                    if (k + 1 < NZ and sim.u_valid[tg.uIdx(i, j, k + 1)] != 0) {
                        sum += sim.u[tg.uIdx(i, j, k + 1)];
                        cnt += 1.0;
                    }
                    if (cnt > 0.0) {
                        sim.u_acc[idx] = sum / cnt;
                        sim.u_valid_tmp[idx] = 1;
                    }
                }
            }
        }
        @memcpy(&sim.u, &sim.u_acc);
        @memcpy(&sim.u_valid, &sim.u_valid_tmp);

        // Extrapolate V
        @memcpy(&sim.v_valid_tmp, &sim.v_valid);
        @memcpy(&sim.v_acc, &sim.v);
        k = 0;
        while (k < NZ) : (k += 1) {
            var j: usize = 0;
            while (j <= NY) : (j += 1) {
                var i: usize = 0;
                while (i < NX) : (i += 1) {
                    const idx = tg.vIdx(i, j, k);
                    if (sim.v_valid[idx] != 0) continue;
                    var sum: f32 = 0.0;
                    var cnt: f32 = 0.0;
                    if (i > 0 and sim.v_valid[tg.vIdx(i - 1, j, k)] != 0) {
                        sum += sim.v[tg.vIdx(i - 1, j, k)];
                        cnt += 1.0;
                    }
                    if (i + 1 < NX and sim.v_valid[tg.vIdx(i + 1, j, k)] != 0) {
                        sum += sim.v[tg.vIdx(i + 1, j, k)];
                        cnt += 1.0;
                    }
                    if (j > 0 and sim.v_valid[tg.vIdx(i, j - 1, k)] != 0) {
                        sum += sim.v[tg.vIdx(i, j - 1, k)];
                        cnt += 1.0;
                    }
                    if (j < NY and sim.v_valid[tg.vIdx(i, j + 1, k)] != 0) {
                        sum += sim.v[tg.vIdx(i, j + 1, k)];
                        cnt += 1.0;
                    }
                    if (k > 0 and sim.v_valid[tg.vIdx(i, j, k - 1)] != 0) {
                        sum += sim.v[tg.vIdx(i, j, k - 1)];
                        cnt += 1.0;
                    }
                    if (k + 1 < NZ and sim.v_valid[tg.vIdx(i, j, k + 1)] != 0) {
                        sum += sim.v[tg.vIdx(i, j, k + 1)];
                        cnt += 1.0;
                    }
                    if (cnt > 0.0) {
                        sim.v_acc[idx] = sum / cnt;
                        sim.v_valid_tmp[idx] = 1;
                    }
                }
            }
        }
        @memcpy(&sim.v, &sim.v_acc);
        @memcpy(&sim.v_valid, &sim.v_valid_tmp);

        // Extrapolate W
        @memcpy(&sim.w_valid_tmp, &sim.w_valid);
        @memcpy(&sim.w_acc, &sim.w);
        k = 0;
        while (k <= NZ) : (k += 1) {
            var j: usize = 0;
            while (j < NY) : (j += 1) {
                var i: usize = 0;
                while (i < NX) : (i += 1) {
                    const idx = tg.wIdx(i, j, k);
                    if (sim.w_valid[idx] != 0) continue;
                    var sum: f32 = 0.0;
                    var cnt: f32 = 0.0;
                    if (i > 0 and sim.w_valid[tg.wIdx(i - 1, j, k)] != 0) {
                        sum += sim.w[tg.wIdx(i - 1, j, k)];
                        cnt += 1.0;
                    }
                    if (i + 1 < NX and sim.w_valid[tg.wIdx(i + 1, j, k)] != 0) {
                        sum += sim.w[tg.wIdx(i + 1, j, k)];
                        cnt += 1.0;
                    }
                    if (j > 0 and sim.w_valid[tg.wIdx(i, j - 1, k)] != 0) {
                        sum += sim.w[tg.wIdx(i, j - 1, k)];
                        cnt += 1.0;
                    }
                    if (j + 1 < NY and sim.w_valid[tg.wIdx(i, j + 1, k)] != 0) {
                        sum += sim.w[tg.wIdx(i, j + 1, k)];
                        cnt += 1.0;
                    }
                    if (k > 0 and sim.w_valid[tg.wIdx(i, j, k - 1)] != 0) {
                        sum += sim.w[tg.wIdx(i, j, k - 1)];
                        cnt += 1.0;
                    }
                    if (k < NZ and sim.w_valid[tg.wIdx(i, j, k + 1)] != 0) {
                        sum += sim.w[tg.wIdx(i, j, k + 1)];
                        cnt += 1.0;
                    }
                    if (cnt > 0.0) {
                        sim.w_acc[idx] = sum / cnt;
                        sim.w_valid_tmp[idx] = 1;
                    }
                }
            }
        }
        @memcpy(&sim.w, &sim.w_acc);
        @memcpy(&sim.w_valid, &sim.w_valid_tmp);
    }
}

/// RK2 midpoint particle advection through the projected MAC field with seabed reef collision.
pub fn advectParticlesRK2(sim: *tg.OceanSim, dt: f32) void {
    const min_x: f32 = 0.25 * DX;
    const max_x: f32 = (@as(f32, @floatFromInt(NX)) - 0.25) * DX;
    const min_y: f32 = 0.25 * DX;
    const max_y: f32 = (@as(f32, @floatFromInt(NY)) - 0.25) * DX;
    const min_z: f32 = 0.25 * DX;
    const max_z: f32 = (@as(f32, @floatFromInt(NZ)) - 0.25) * DX;

    var p: usize = 0;
    while (p < sim.n_particles) : (p += 1) {
        const x0 = sim.px[p];
        const y0 = sim.py[p];
        const z0 = sim.pz[p];

        const v0 = sampleVelocity(sim, x0, y0, z0);
        const xm = x0 + 0.5 * dt * v0.x;
        const ym = y0 + 0.5 * dt * v0.y;
        const zm = z0 + 0.5 * dt * v0.z;
        const vm = sampleVelocity(sim, xm, ym, zm);

        var x1 = x0 + dt * vm.x;
        var y1 = y0 + dt * vm.y;
        var z1 = z0 + dt * vm.z;

        if (x1 < min_x) {
            x1 = min_x;
            if (sim.vx[p] < 0.0) sim.vx[p] = 0.0;
        } else if (x1 > max_x) {
            x1 = max_x;
            if (sim.vx[p] > 0.0) sim.vx[p] = 0.0;
        }
        if (y1 < min_y) {
            y1 = min_y;
            if (sim.vy[p] < 0.0) sim.vy[p] = 0.0;
        } else if (y1 > max_y) {
            y1 = max_y;
            if (sim.vy[p] > 0.0) sim.vy[p] = 0.0;
        }
        if (z1 < min_z) {
            z1 = min_z;
            if (sim.vz[p] < 0.0) sim.vz[p] = 0.0;
        } else if (z1 > max_z) {
            z1 = max_z;
            if (sim.vz[p] > 0.0) sim.vz[p] = 0.0;
        }

        // Push particle out of sloped seabed solid cells if needed
        const ci = tg.clampIdx(@intFromFloat(@floor(x1 * INV_DX)), NX);
        const cj = tg.clampIdx(@intFromFloat(@floor(y1 * INV_DX)), NY);
        const ck = tg.clampIdx(@intFromFloat(@floor(z1 * INV_DX)), NZ);
        if (sim.solid[tg.cellIdx(ci, cj, ck)] != 0) {
            var j_up = cj + 1;
            while (j_up < NY and sim.solid[tg.cellIdx(ci, j_up, ck)] != 0) : (j_up += 1) {}
            y1 = (@as(f32, @floatFromInt(j_up)) + 0.15) * DX;
            if (sim.vy[p] < 0.0) sim.vy[p] = 0.0;
        }

        sim.px[p] = x1;
        sim.py[p] = y1;
        sim.pz[p] = z1;
    }
}
