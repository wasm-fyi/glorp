const std = @import("std");
const tg = @import("tile_grid.zig");
const advect = @import("advect.zig");
const pressure = @import("pressure.zig");

const NX = tg.NX;
const NY = tg.NY;
const NZ = tg.NZ;
const DX = tg.DX;
const TWO_PI: f32 = 2.0 * std.math.pi;

/// Analytical Gerstner + shoaling solitary ocean wave surface height eta(x, z).
inline fn waveSurfaceHeight(x: f32, z: f32) f32 {
    const lx = @as(f32, @floatFromInt(NX)) * DX;
    const lz = @as(f32, @floatFromInt(NZ)) * DX;
    const mean_depth: f32 = 3.25;
    const k1 = TWO_PI / (0.65 * lx);
    const k2 = TWO_PI / (0.50 * lz);
    const wave1 = 0.62 * @cos(k1 * (x - 2.6)) * (1.0 + 0.14 * @cos(k2 * z));
    const crest_bump = 0.48 * @exp(-0.55 * (x - 2.8) * (x - 2.8)) * (0.88 + 0.12 * @cos(k2 * (z - 0.5 * lz)));
    return mean_depth + wave1 + crest_bump;
}

/// Sloped bathymetry reef profile y_bed(x, z) rising toward the onshore end x -> Lx.
inline fn seabedHeight(x: f32, z: f32) f32 {
    const lx = @as(f32, @floatFromInt(NX)) * DX;
    const s = @max(0.0, (x - 0.42 * lx) / (0.58 * lx));
    const reef_ridge = 0.22 * @sin(TWO_PI * z / (@as(f32, @floatFromInt(NZ)) * DX));
    return 0.25 + 1.55 * s * s + @max(0.0, reef_ridge) * s;
}

/// Initializes the deep breaking ocean domain:
///   - Sloped seabed bathymetry solid mask
///   - Analytical level set phi = y - eta(x, z)
///   - Gerstner deep-water orbital velocity field across the entire MAC grid
///   - FLIP particles seeded ONLY in the narrow surface layer [-BAND_OUTER, 0]
pub fn initBreakingOcean(sim: *tg.OceanSim) void {
    sim.n_particles = 0;
    sim.rng_state = 0xD1B54A32D192ED03;
    sim.total_seeded = 0;
    sim.total_culled = 0;
    sim.total_pcg_iters = 0;

    @memset(&sim.u, 0.0);
    @memset(&sim.v, 0.0);
    @memset(&sim.w, 0.0);
    @memset(&sim.u_old, 0.0);
    @memset(&sim.v_old, 0.0);
    @memset(&sim.w_old, 0.0);
    @memset(&sim.pressure, 0.0);
    @memset(&sim.solid, 0);

    // 1. Bathymetry solid cells and initial level set phi
    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                const c = tg.cellIdx(i, j, k);
                if (y < seabedHeight(x, z)) {
                    sim.solid[c] = 1;
                }
                sim.phi[c] = y - waveSurfaceHeight(x, z);
            }
        }
    }

    // 2. Initialize Gerstner orbital ocean velocities on MAC grid (exponentially decaying with depth)
    const lx = @as(f32, @floatFromInt(NX)) * DX;
    const kw = TWO_PI / (0.65 * lx);
    const c_wave: f32 = 3.2;

    k = 0;
    while (k < NZ) : (k += 1) {
        const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
            var i: usize = 1;
            while (i < NX) : (i += 1) {
                const x = @as(f32, @floatFromInt(i)) * DX;
                const eta = waveSurfaceHeight(x, z);
                if (y <= eta + DX) {
                    const depth = @max(0.0, eta - y);
                    const decay = @exp(-kw * depth);
                    const phase = kw * (x - 2.6);
                    sim.u[tg.uIdx(i, j, k)] = c_wave * 0.48 * decay * (@cos(phase) + 0.65);
                }
            }
        }
    }

    k = 0;
    while (k < NZ) : (k += 1) {
        const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
        var j: usize = 1;
        while (j < NY) : (j += 1) {
            const y = @as(f32, @floatFromInt(j)) * DX;
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                const eta = waveSurfaceHeight(x, z);
                if (y <= eta + DX) {
                    const depth = @max(0.0, eta - y);
                    const decay = @exp(-kw * depth);
                    const phase = kw * (x - 2.6);
                    sim.v[tg.vIdx(i, j, k)] = c_wave * 0.36 * decay * @sin(phase);
                }
            }
        }
    }

    k = 1;
    while (k < NZ) : (k += 1) {
        const z = @as(f32, @floatFromInt(k)) * DX;
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                const eta = waveSurfaceHeight(x, z);
                if (y <= eta + DX) {
                    const depth = @max(0.0, eta - y);
                    const decay = @exp(-kw * depth);
                    sim.w[tg.wIdx(i, j, k)] = 0.25 * decay * @sin(TWO_PI * z / (@as(f32, @floatFromInt(NZ)) * DX));
                }
            }
        }
    }

    pressure.enforceSolidBoundaries(sim);
    sim.rebuildActiveTiles();

    // 3. Seed FLIP particles ONLY in the Ferstl narrow surface band [-BAND_OUTER, 0]
    //    (Deep interior tiles remain 100% particle-free pure MAC grid!)
    k = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const c = tg.cellIdx(i, j, k);
                if (sim.solid[c] != 0) continue;
                const phi_c = sim.phi[c];
                if (phi_c >= 0.0 or phi_c < -tg.BAND_OUTER) continue;

                var s: usize = 0;
                while (s < tg.TARGET_PARTS_PER_CELL) : (s += 1) {
                    const rx = (@as(f32, @floatFromInt(i)) + 0.12 + 0.76 * sim.nextRand01()) * DX;
                    const ry = (@as(f32, @floatFromInt(j)) + 0.12 + 0.76 * sim.nextRand01()) * DX;
                    const rz = (@as(f32, @floatFromInt(k)) + 0.12 + 0.76 * sim.nextRand01()) * DX;
                    if (ry <= waveSurfaceHeight(rx, rz)) {
                        const vel = advect.sampleVelocity(sim, rx, ry, rz);
                        _ = sim.addParticle(rx, ry, rz, vel.x, vel.y, vel.z);
                    }
                }
            }
        }
    }
}

pub fn digestOcean(sim: *const tg.OceanSim, max_div_seen: f32) u64 {
    var hasher = std.hash.Wyhash.init(0x2D358DCCAA6C78A5);

    var grid_ke: f64 = 0.0;
    var fluid_volume: f64 = 0.0;
    var max_crest_y: f32 = 0.0;

    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const c = tg.cellIdx(i, j, k);
                if (sim.solid[c] != 0) continue;
                const phi_c = sim.phi[c];
                if (phi_c < 0.0) {
                    fluid_volume += @as(f64, DX * DX * DX);
                    if (y > max_crest_y) max_crest_y = y;

                    const uc = 0.5 * (sim.u[tg.uIdx(i, j, k)] + sim.u[tg.uIdx(i + 1, j, k)]);
                    const vc = 0.5 * (sim.v[tg.vIdx(i, j, k)] + sim.v[tg.vIdx(i, j + 1, k)]);
                    const wc = 0.5 * (sim.w[tg.wIdx(i, j, k)] + sim.w[tg.wIdx(i, j, k + 1)]);
                    grid_ke += 0.5 * (@as(f64, uc) * uc + @as(f64, vc) * vc + @as(f64, wc) * wc);
                }

                if (((i ^ j ^ k) & 7) == 0) {
                    tg.hashF32(&hasher, phi_c);
                    tg.hashF32(&hasher, sim.pressure[c]);
                }
            }
        }
    }

    var part_ke: f64 = 0.0;
    var part_max_y: f32 = 0.0;
    var p: usize = 0;
    while (p < sim.n_particles) : (p += 1) {
        const vx: f64 = sim.vx[p];
        const vy: f64 = sim.vy[p];
        const vz: f64 = sim.vz[p];
        part_ke += 0.5 * (vx * vx + vy * vy + vz * vz);
        if (sim.py[p] > part_max_y) part_max_y = sim.py[p];
        if ((p & 15) == 0) {
            tg.hashF32(&hasher, sim.px[p]);
            tg.hashF32(&hasher, sim.py[p]);
            tg.hashF32(&hasher, sim.pz[p]);
            tg.hashF32(&hasher, sim.vx[p]);
            tg.hashF32(&hasher, sim.vy[p]);
        }
    }

    const counts = [6]u64{
        @intCast(sim.n_particles),
        @intCast(sim.num_active_tiles),
        @intCast(sim.num_band_tiles),
        @intCast(sim.num_deep_tiles),
        @intCast(sim.total_seeded + sim.total_culled),
        @intCast(sim.total_pcg_iters),
    };
    hasher.update(std.mem.asBytes(&counts));
    tg.hashF64(&hasher, grid_ke);
    tg.hashF64(&hasher, part_ke);
    tg.hashF64(&hasher, fluid_volume);
    tg.hashF32(&hasher, max_crest_y);
    tg.hashF32(&hasher, part_max_y);
    tg.hashF32(&hasher, max_div_seen);

    return hasher.final();
}
