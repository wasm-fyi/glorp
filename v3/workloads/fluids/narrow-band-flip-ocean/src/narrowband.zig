const tg = @import("tile_grid.zig");
const advect = @import("advect.zig");
const levelset = @import("levelset.zig");

const NX = tg.NX;
const NY = tg.NY;
const NZ = tg.NZ;
const DX = tg.DX;
const INV_DX = tg.INV_DX;

inline fn scatterFaceU(sim: *tg.OceanSim, x: f32, y: f32, z: f32, val: f32) void {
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

    const wx = [2]f32{ 1.0 - fx, fx };
    const wy = [2]f32{ 1.0 - fy, fy };
    const wz = [2]f32{ 1.0 - fz, fz };
    const is = [2]usize{ ix0, ix1 };
    const js = [2]usize{ j0, j1 };
    const ks = [2]usize{ k0, k1 };

    inline for (0..2) |dk| {
        inline for (0..2) |dj| {
            inline for (0..2) |di| {
                const wt = wx[di] * wy[dj] * wz[dk];
                const idx = tg.uIdx(is[di], js[dj], ks[dk]);
                sim.u_acc[idx] += wt * val;
                sim.u_wt[idx] += wt;
            }
        }
    }
}

inline fn scatterFaceV(sim: *tg.OceanSim, x: f32, y: f32, z: f32, val: f32) void {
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

    const wx = [2]f32{ 1.0 - fx, fx };
    const wy = [2]f32{ 1.0 - fy, fy };
    const wz = [2]f32{ 1.0 - fz, fz };
    const is = [2]usize{ ix0, ix1 };
    const js = [2]usize{ j0, j1 };
    const ks = [2]usize{ k0, k1 };

    inline for (0..2) |dk| {
        inline for (0..2) |dj| {
            inline for (0..2) |di| {
                const wt = wx[di] * wy[dj] * wz[dk];
                const idx = tg.vIdx(is[di], js[dj], ks[dk]);
                sim.v_acc[idx] += wt * val;
                sim.v_wt[idx] += wt;
            }
        }
    }
}

inline fn scatterFaceW(sim: *tg.OceanSim, x: f32, y: f32, z: f32, val: f32) void {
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

    const wx = [2]f32{ 1.0 - fx, fx };
    const wy = [2]f32{ 1.0 - fy, fy };
    const wz = [2]f32{ 1.0 - fz, fz };
    const is = [2]usize{ ix0, ix1 };
    const js = [2]usize{ j0, j1 };
    const ks = [2]usize{ k0, k1 };

    inline for (0..2) |dk| {
        inline for (0..2) |dj| {
            inline for (0..2) |di| {
                const wt = wx[di] * wy[dj] * wz[dk];
                const idx = tg.wIdx(is[di], js[dj], ks[dk]);
                sim.w_acc[idx] += wt * val;
                sim.w_wt[idx] += wt;
            }
        }
    }
}

/// Ferstl Narrow-Band P2G transfer:
///   - Surface-band faces receive trilinear FLIP particle momentum
///   - Deep-interior faces (no particles) inherit pure-grid semi-Lagrangian velocities
///   - Transition zone [-BAND_OUTER, -BAND_INNER] blends smoothly for zero seam artifacts
pub fn particleToGridNarrowBand(sim: *tg.OceanSim) void {
    @memset(&sim.u_acc, 0.0);
    @memset(&sim.u_wt, 0.0);
    @memset(&sim.v_acc, 0.0);
    @memset(&sim.v_wt, 0.0);
    @memset(&sim.w_acc, 0.0);
    @memset(&sim.w_wt, 0.0);

    var p: usize = 0;
    while (p < sim.n_particles) : (p += 1) {
        const x = sim.px[p];
        const y = sim.py[p];
        const z = sim.pz[p];
        scatterFaceU(sim, x, y, z, sim.vx[p]);
        scatterFaceV(sim, x, y, z, sim.vy[p]);
        scatterFaceW(sim, x, y, z, sim.vz[p]);
    }

    const inv_blend = 1.0 / (tg.BAND_OUTER - tg.BAND_INNER);

    // Blend U faces
    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i <= NX) : (i += 1) {
                const idx = tg.uIdx(i, j, k);
                const wt = sim.u_wt[idx];
                const vg = sim.u_grid[idx];
                if (wt > 1.0e-5) {
                    const vp = sim.u_acc[idx] / wt;
                    const cl = tg.cellIdx(if (i > 0) i - 1 else 0, j, k);
                    const cr = tg.cellIdx(if (i < NX) i else NX - 1, j, k);
                    const phi_f = 0.5 * (sim.phi[cl] + sim.phi[cr]);
                    if (phi_f >= -tg.BAND_INNER) {
                        sim.u[idx] = vp;
                    } else if (phi_f <= -tg.BAND_OUTER) {
                        sim.u[idx] = vg;
                    } else {
                        const alpha = (phi_f + tg.BAND_OUTER) * inv_blend;
                        sim.u[idx] = alpha * vp + (1.0 - alpha) * vg;
                    }
                } else {
                    sim.u[idx] = vg;
                }
            }
        }
    }

    // Blend V faces
    k = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j <= NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const idx = tg.vIdx(i, j, k);
                const wt = sim.v_wt[idx];
                const vg = sim.v_grid[idx];
                if (wt > 1.0e-5) {
                    const vp = sim.v_acc[idx] / wt;
                    const cb = tg.cellIdx(i, if (j > 0) j - 1 else 0, k);
                    const ct = tg.cellIdx(i, if (j < NY) j else NY - 1, k);
                    const phi_f = 0.5 * (sim.phi[cb] + sim.phi[ct]);
                    if (phi_f >= -tg.BAND_INNER) {
                        sim.v[idx] = vp;
                    } else if (phi_f <= -tg.BAND_OUTER) {
                        sim.v[idx] = vg;
                    } else {
                        const alpha = (phi_f + tg.BAND_OUTER) * inv_blend;
                        sim.v[idx] = alpha * vp + (1.0 - alpha) * vg;
                    }
                } else {
                    sim.v[idx] = vg;
                }
            }
        }
    }

    // Blend W faces
    k = 0;
    while (k <= NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const idx = tg.wIdx(i, j, k);
                const wt = sim.w_wt[idx];
                const vg = sim.w_grid[idx];
                if (wt > 1.0e-5) {
                    const vp = sim.w_acc[idx] / wt;
                    const cf = tg.cellIdx(i, j, if (k > 0) k - 1 else 0);
                    const cb = tg.cellIdx(i, j, if (k < NZ) k else NZ - 1);
                    const phi_f = 0.5 * (sim.phi[cf] + sim.phi[cb]);
                    if (phi_f >= -tg.BAND_INNER) {
                        sim.w[idx] = vp;
                    } else if (phi_f <= -tg.BAND_OUTER) {
                        sim.w[idx] = vg;
                    } else {
                        const alpha = (phi_f + tg.BAND_OUTER) * inv_blend;
                        sim.w[idx] = alpha * vp + (1.0 - alpha) * vg;
                    }
                } else {
                    sim.w[idx] = vg;
                }
            }
        }
    }

    // Save pre-force/pre-projection MAC velocities for FLIP delta update
    @memcpy(&sim.u_old, &sim.u);
    @memcpy(&sim.v_old, &sim.v);
    @memcpy(&sim.w_old, &sim.w);
}

/// Hybrid PIC/FLIP G2P velocity update for narrow-band surface particles.
pub fn gridToParticleFlip(sim: *tg.OceanSim) void {
    const a_flip = tg.FLIP_ALPHA;
    const a_pic = 1.0 - a_flip;

    var p: usize = 0;
    while (p < sim.n_particles) : (p += 1) {
        const x = sim.px[p];
        const y = sim.py[p];
        const z = sim.pz[p];

        const v_new = advect.sampleVelocity(sim, x, y, z);
        const v_old = advect.sampleOldVelocity(sim, x, y, z);

        sim.vx[p] = a_pic * v_new.x + a_flip * (sim.vx[p] + (v_new.x - v_old.x));
        sim.vy[p] = a_pic * v_new.y + a_flip * (sim.vy[p] + (v_new.y - v_old.y));
        sim.vz[p] = a_pic * v_new.z + a_flip * (sim.vz[p] + (v_new.z - v_old.z));
    }
}

/// Core Ferstl Narrow-Band Maintenance:
///   1. Cull particles that sank deep below the surface band (phi < -BAND_OUTER)
///   2. Reseed particles in active surface-band cells (-BAND_OUTER <= phi < -0.1*DX)
///      that dropped below TARGET_PARTS_PER_CELL, sampling velocity from the MAC grid.
pub fn maintainNarrowBandParticles(sim: *tg.OceanSim) void {
    @memset(&sim.part_count, 0);

    // 1. In-place compaction removing deep-interior particles
    var write_idx: usize = 0;
    var read_idx: usize = 0;
    while (read_idx < sim.n_particles) : (read_idx += 1) {
        const x = sim.px[read_idx];
        const y = sim.py[read_idx];
        const z = sim.pz[read_idx];
        const phi_p = levelset.samplePhi(&sim.phi, x, y, z);

        if (phi_p < -tg.BAND_OUTER) {
            sim.total_culled += 1;
            continue;
        }

        const ci = tg.clampIdx(@intFromFloat(@floor(x * INV_DX)), NX);
        const cj = tg.clampIdx(@intFromFloat(@floor(y * INV_DX)), NY);
        const ck = tg.clampIdx(@intFromFloat(@floor(z * INV_DX)), NZ);
        const c = tg.cellIdx(ci, cj, ck);
        if (sim.solid[c] != 0) {
            sim.total_culled += 1;
            continue;
        }

        if (sim.part_count[c] < 255) {
            sim.part_count[c] += 1;
        }

        if (write_idx != read_idx) {
            sim.px[write_idx] = x;
            sim.py[write_idx] = y;
            sim.pz[write_idx] = z;
            sim.vx[write_idx] = sim.vx[read_idx];
            sim.vy[write_idx] = sim.vy[read_idx];
            sim.vz[write_idx] = sim.vz[read_idx];
        }
        write_idx += 1;
    }
    sim.n_particles = write_idx;

    // 2. Reseed under-populated cells inside SURFACE_BAND tiles
    var ti: usize = 0;
    while (ti < sim.num_active_tiles) : (ti += 1) {
        const tid: usize = sim.active_tiles[ti];
        if (sim.tile_kind[tid] != tg.TILE_SURFACE_BAND) continue;

        const tx = tid % tg.TNX;
        const ty = (tid / tg.TNX) % tg.TNY;
        const tz = tid / (tg.TNX * tg.TNY);

        var lz: usize = 0;
        while (lz < tg.TILE_DIM) : (lz += 1) {
            const k = tz * tg.TILE_DIM + lz;
            var ly: usize = 0;
            while (ly < tg.TILE_DIM) : (ly += 1) {
                const j = ty * tg.TILE_DIM + ly;
                var lx: usize = 0;
                while (lx < tg.TILE_DIM) : (lx += 1) {
                    const i = tx * tg.TILE_DIM + lx;
                    const c = tg.cellIdx(i, j, k);
                    if (sim.solid[c] != 0) continue;

                    const phi_c = sim.phi[c];
                    if (phi_c >= -0.1 * DX or phi_c < -tg.BAND_OUTER) continue;

                    while (sim.part_count[c] < tg.TARGET_PARTS_PER_CELL) {
                        if (sim.n_particles >= tg.MAX_PARTICLES) return;
                        const rx = (@as(f32, @floatFromInt(i)) + 0.1 + 0.8 * sim.nextRand01()) * DX;
                        const ry = (@as(f32, @floatFromInt(j)) + 0.1 + 0.8 * sim.nextRand01()) * DX;
                        const rz = (@as(f32, @floatFromInt(k)) + 0.1 + 0.8 * sim.nextRand01()) * DX;
                        if (levelset.samplePhi(&sim.phi, rx, ry, rz) < 0.0) {
                            const vel = advect.sampleVelocity(sim, rx, ry, rz);
                            if (sim.addParticle(rx, ry, rz, vel.x, vel.y, vel.z)) {
                                sim.total_seeded += 1;
                                sim.part_count[c] += 1;
                            } else {
                                return;
                            }
                        } else {
                            // Avoid spinning if cell is mostly air
                            break;
                        }
                    }
                }
            }
        }
    }
}
