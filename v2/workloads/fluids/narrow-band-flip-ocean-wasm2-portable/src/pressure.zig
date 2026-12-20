const tg = @import("tile_grid.zig");

const NX = tg.NX;
const NY = tg.NY;
const NZ = tg.NZ;
const DX = tg.DX;
const INV_DX = tg.INV_DX;

const MAX_PCG_ITERS: usize = 42;
const THETA_MIN: f32 = 0.05;

/// Enforces no-penetration boundary conditions on tank walls and sloped reef seabed.
pub fn enforceSolidBoundaries(sim: *tg.OceanSim) void {
    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            sim.u[tg.uIdx(0, j, k)] = 0.0;
            sim.u[tg.uIdx(NX, j, k)] = 0.0;
            var i: usize = 1;
            while (i < NX) : (i += 1) {
                if (sim.solid[tg.cellIdx(i - 1, j, k)] != 0 or sim.solid[tg.cellIdx(i, j, k)] != 0) {
                    sim.u[tg.uIdx(i, j, k)] = 0.0;
                }
            }
        }
    }

    k = 0;
    while (k < NZ) : (k += 1) {
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            sim.v[tg.vIdx(i, 0, k)] = 0.0;
            sim.v[tg.vIdx(i, NY, k)] = 0.0;
            var j: usize = 1;
            while (j < NY) : (j += 1) {
                if (sim.solid[tg.cellIdx(i, j - 1, k)] != 0 or sim.solid[tg.cellIdx(i, j, k)] != 0) {
                    sim.v[tg.vIdx(i, j, k)] = 0.0;
                }
            }
        }
    }

    var j: usize = 0;
    while (j < NY) : (j += 1) {
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            sim.w[tg.wIdx(i, j, 0)] = 0.0;
            sim.w[tg.wIdx(i, j, NZ)] = 0.0;
            var kz: usize = 1;
            while (kz < NZ) : (kz += 1) {
                if (sim.solid[tg.cellIdx(i, j, kz - 1)] != 0 or sim.solid[tg.cellIdx(i, j, kz)] != 0) {
                    sim.w[tg.wIdx(i, j, kz)] = 0.0;
                }
            }
        }
    }
}

/// Applies gravity + ocean surface wind shear forcing across active MAC faces.
pub fn applyExternalForces(sim: *tg.OceanSim, dt: f32, step_idx: usize) void {
    const dv_grav = dt * tg.GRAVITY_Y;
    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 1;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const idx = tg.vIdx(i, j, k);
                sim.v[idx] += dv_grav;
            }
        }
    }

    // Gentle onshore wind forcing near the free surface to drive wave steepening/breaking
    const wind_accel: f32 = if (step_idx < 8) 1.35 else 0.45;
    const du_wind = dt * wind_accel;
    k = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 1;
            while (i < NX) : (i += 1) {
                const c = tg.cellIdx(i, j, k);
                if (sim.solid[c] == 0 and sim.phi[c] < 0.0 and sim.phi[c] > -1.5 * DX) {
                    sim.u[tg.uIdx(i, j, k)] += du_wind;
                }
            }
        }
    }

    enforceSolidBoundaries(sim);
}

fn applyA(sim: *const tg.OceanSim, x: *const [tg.NCELLS]f32, out: *[tg.NCELLS]f32) void {
    @memset(out, 0.0);
    var ti: usize = 0;
    while (ti < sim.num_active_tiles) : (ti += 1) {
        const tid: usize = sim.active_tiles[ti];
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
                    const diag = sim.a_diag[c];
                    if (diag == 0.0) continue;

                    var val = diag * x[c];
                    if (i + 1 < NX) val += sim.a_px[c] * x[tg.cellIdx(i + 1, j, k)];
                    if (i > 0) val += sim.a_px[tg.cellIdx(i - 1, j, k)] * x[tg.cellIdx(i - 1, j, k)];
                    if (j + 1 < NY) val += sim.a_py[c] * x[tg.cellIdx(i, j + 1, k)];
                    if (j > 0) val += sim.a_py[tg.cellIdx(i, j - 1, k)] * x[tg.cellIdx(i, j - 1, k)];
                    if (k + 1 < NZ) val += sim.a_pz[c] * x[tg.cellIdx(i, j, k + 1)];
                    if (k > 0) val += sim.a_pz[tg.cellIdx(i, j, k - 1)] * x[tg.cellIdx(i, j, k - 1)];
                    out[c] = val;
                }
            }
        }
    }
}

/// Ghost-Fluid Free-Surface Pressure Projection via Preconditioned Conjugate Gradient (PCG).
/// Returns (iterations, max_post_divergence).
pub fn projectPressurePCG(sim: *tg.OceanSim, dt: f32) struct { iters: usize, max_div: f32 } {
    @memset(&sim.a_diag, 0.0);
    @memset(&sim.a_px, 0.0);
    @memset(&sim.a_py, 0.0);
    @memset(&sim.a_pz, 0.0);
    @memset(&sim.rhs, 0.0);
    @memset(&sim.pressure, 0.0);
    @memset(&sim.precond, 0.0);

    const scale_rhs = DX / dt;
    var rhs_norm2: f64 = 0.0;

    // 1. Assemble 7-point SPD Ghost-Fluid Poisson system over active ocean tiles
    var ti: usize = 0;
    while (ti < sim.num_active_tiles) : (ti += 1) {
        const tid: usize = sim.active_tiles[ti];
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
                    if (sim.solid[c] != 0 or sim.phi[c] >= 0.0) continue;

                    const phi_c = sim.phi[c];
                    var diag: f32 = 0.0;

                    // -X neighbor
                    if (i > 0) {
                        const cn = tg.cellIdx(i - 1, j, k);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }
                    // +X neighbor
                    if (i + 1 < NX) {
                        const cn = tg.cellIdx(i + 1, j, k);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                                sim.a_px[c] = -1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }
                    // -Y neighbor
                    if (j > 0) {
                        const cn = tg.cellIdx(i, j - 1, k);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }
                    // +Y neighbor
                    if (j + 1 < NY) {
                        const cn = tg.cellIdx(i, j + 1, k);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                                sim.a_py[c] = -1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }
                    // -Z neighbor
                    if (k > 0) {
                        const cn = tg.cellIdx(i, j, k - 1);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }
                    // +Z neighbor
                    if (k + 1 < NZ) {
                        const cn = tg.cellIdx(i, j, k + 1);
                        if (sim.solid[cn] == 0) {
                            const phi_n = sim.phi[cn];
                            if (phi_n < 0.0) {
                                diag += 1.0;
                                sim.a_pz[c] = -1.0;
                            } else {
                                const theta = @max(THETA_MIN, (-phi_c) / @max(phi_n - phi_c, 1.0e-5));
                                diag += 1.0 / theta;
                            }
                        }
                    }

                    if (diag > 0.0) {
                        sim.a_diag[c] = diag;
                        sim.precond[c] = 1.0 / diag;
                        const div = (sim.u[tg.uIdx(i + 1, j, k)] - sim.u[tg.uIdx(i, j, k)]) +
                            (sim.v[tg.vIdx(i, j + 1, k)] - sim.v[tg.vIdx(i, j, k)]) +
                            (sim.w[tg.wIdx(i, j, k + 1)] - sim.w[tg.wIdx(i, j, k)]);
                        const b_val = -div * scale_rhs;
                        sim.rhs[c] = b_val;
                        rhs_norm2 += @as(f64, b_val) * @as(f64, b_val);
                    }
                }
            }
        }
    }

    // 2. Jacobi-Preconditioned Conjugate Gradient (PCG)
    var iters: usize = 0;
    if (rhs_norm2 > 1.0e-12) {
        var rz: f64 = 0.0;
        var idx: usize = 0;
        while (idx < tg.NCELLS) : (idx += 1) {
            const r0 = sim.rhs[idx];
            const z0 = sim.precond[idx] * r0;
            sim.pcg_r[idx] = r0;
            sim.pcg_z[idx] = z0;
            sim.pcg_p[idx] = z0;
            rz += @as(f64, r0) * @as(f64, z0);
        }

        const tol2 = rhs_norm2 * 1.0e-9;
        while (iters < MAX_PCG_ITERS) : (iters += 1) {
            applyA(sim, &sim.pcg_p, &sim.pcg_ap);

            var p_ap: f64 = 0.0;
            idx = 0;
            while (idx < tg.NCELLS) : (idx += 1) {
                p_ap += @as(f64, sim.pcg_p[idx]) * @as(f64, sim.pcg_ap[idx]);
            }
            if (p_ap <= 1.0e-14) break;

            const alpha: f32 = @floatCast(rz / p_ap);
            var rz_new: f64 = 0.0;
            var r_norm2: f64 = 0.0;

            idx = 0;
            while (idx < tg.NCELLS) : (idx += 1) {
                sim.pressure[idx] += alpha * sim.pcg_p[idx];
                const rn = sim.pcg_r[idx] - alpha * sim.pcg_ap[idx];
                sim.pcg_r[idx] = rn;
                const zn = sim.precond[idx] * rn;
                sim.pcg_z[idx] = zn;
                rz_new += @as(f64, rn) * @as(f64, zn);
                r_norm2 += @as(f64, rn) * @as(f64, rn);
            }

            if (r_norm2 <= tol2) {
                iters += 1;
                break;
            }

            const beta: f32 = @floatCast(rz_new / rz);
            idx = 0;
            while (idx < tg.NCELLS) : (idx += 1) {
                sim.pcg_p[idx] = sim.pcg_z[idx] + beta * sim.pcg_p[idx];
            }
            rz = rz_new;
        }
    }
    sim.total_pcg_iters += iters;

    // 3. Subtract dt * grad(p) / DX from MAC faces (with Ghost-Fluid free-surface scaling)
    const scale_p = dt * INV_DX;

    // U faces
    var k: usize = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 1;
            while (i < NX) : (i += 1) {
                const cl = tg.cellIdx(i - 1, j, k);
                const cr = tg.cellIdx(i, j, k);
                if (sim.solid[cl] != 0 or sim.solid[cr] != 0) {
                    sim.u[tg.uIdx(i, j, k)] = 0.0;
                    continue;
                }
                const pl = sim.phi[cl];
                const pr = sim.phi[cr];
                if (pl < 0.0 and pr < 0.0) {
                    sim.u[tg.uIdx(i, j, k)] -= scale_p * (sim.pressure[cr] - sim.pressure[cl]);
                } else if (pl < 0.0 and pr >= 0.0) {
                    const theta = @max(THETA_MIN, (-pl) / @max(pr - pl, 1.0e-5));
                    sim.u[tg.uIdx(i, j, k)] -= scale_p * (0.0 - sim.pressure[cl]) / theta;
                } else if (pl >= 0.0 and pr < 0.0) {
                    const theta = @max(THETA_MIN, (-pr) / @max(pl - pr, 1.0e-5));
                    sim.u[tg.uIdx(i, j, k)] -= scale_p * (sim.pressure[cr] - 0.0) / theta;
                }
            }
        }
    }

    // V faces
    k = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 1;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const cb = tg.cellIdx(i, j - 1, k);
                const ct = tg.cellIdx(i, j, k);
                if (sim.solid[cb] != 0 or sim.solid[ct] != 0) {
                    sim.v[tg.vIdx(i, j, k)] = 0.0;
                    continue;
                }
                const pb = sim.phi[cb];
                const pt = sim.phi[ct];
                if (pb < 0.0 and pt < 0.0) {
                    sim.v[tg.vIdx(i, j, k)] -= scale_p * (sim.pressure[ct] - sim.pressure[cb]);
                } else if (pb < 0.0 and pt >= 0.0) {
                    const theta = @max(THETA_MIN, (-pb) / @max(pt - pb, 1.0e-5));
                    sim.v[tg.vIdx(i, j, k)] -= scale_p * (0.0 - sim.pressure[cb]) / theta;
                } else if (pb >= 0.0 and pt < 0.0) {
                    const theta = @max(THETA_MIN, (-pt) / @max(pb - pt, 1.0e-5));
                    sim.v[tg.vIdx(i, j, k)] -= scale_p * (sim.pressure[ct] - 0.0) / theta;
                }
            }
        }
    }

    // W faces
    k = 1;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const cf = tg.cellIdx(i, j, k - 1);
                const cb = tg.cellIdx(i, j, k);
                if (sim.solid[cf] != 0 or sim.solid[cb] != 0) {
                    sim.w[tg.wIdx(i, j, k)] = 0.0;
                    continue;
                }
                const pf = sim.phi[cf];
                const pb = sim.phi[cb];
                if (pf < 0.0 and pb < 0.0) {
                    sim.w[tg.wIdx(i, j, k)] -= scale_p * (sim.pressure[cb] - sim.pressure[cf]);
                } else if (pf < 0.0 and pb >= 0.0) {
                    const theta = @max(THETA_MIN, (-pf) / @max(pb - pf, 1.0e-5));
                    sim.w[tg.wIdx(i, j, k)] -= scale_p * (0.0 - sim.pressure[cf]) / theta;
                } else if (pf >= 0.0 and pb < 0.0) {
                    const theta = @max(THETA_MIN, (-pb) / @max(pf - pb, 1.0e-5));
                    sim.w[tg.wIdx(i, j, k)] -= scale_p * (sim.pressure[cb] - 0.0) / theta;
                }
            }
        }
    }

    enforceSolidBoundaries(sim);

    // 4. Compute post-projection max divergence in interior fluid cells
    var max_div: f32 = 0.0;
    k = 0;
    while (k < NZ) : (k += 1) {
        var j: usize = 0;
        while (j < NY) : (j += 1) {
            var i: usize = 0;
            while (i < NX) : (i += 1) {
                const c = tg.cellIdx(i, j, k);
                if (sim.solid[c] != 0 or sim.phi[c] >= -DX) continue;
                const div = @abs((sim.u[tg.uIdx(i + 1, j, k)] - sim.u[tg.uIdx(i, j, k)]) +
                    (sim.v[tg.vIdx(i, j + 1, k)] - sim.v[tg.vIdx(i, j, k)]) +
                    (sim.w[tg.wIdx(i, j, k + 1)] - sim.w[tg.wIdx(i, j, k)])) * INV_DX;
                if (div > max_div) max_div = div;
            }
        }
    }

    return .{ .iters = iters, .max_div = max_div };
}
