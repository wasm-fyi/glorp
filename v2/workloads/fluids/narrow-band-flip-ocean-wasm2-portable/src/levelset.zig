const tg = @import("tile_grid.zig");
const advect = @import("advect.zig");

const NX = tg.NX;
const NY = tg.NY;
const NZ = tg.NZ;
const DX = tg.DX;
const INV_DX = tg.INV_DX;

/// Trilinear sampling of cell-centered signed distance field phi(x, y, z).
pub fn samplePhi(phi: *const [tg.NCELLS]f32, x: f32, y: f32, z: f32) f32 {
    const gx = x * INV_DX - 0.5;
    const gy = y * INV_DX - 0.5;
    const gz = z * INV_DX - 0.5;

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
    const k0 = tg.clampIdx(iz0_i, NZ);
    const k1 = tg.clampIdx(iz0_i + 1, NZ);

    const c000 = phi[tg.cellIdx(ix0, j0, k0)];
    const c100 = phi[tg.cellIdx(ix1, j0, k0)];
    const c010 = phi[tg.cellIdx(ix0, j1, k0)];
    const c110 = phi[tg.cellIdx(ix1, j1, k0)];
    const c001 = phi[tg.cellIdx(ix0, j0, k1)];
    const c101 = phi[tg.cellIdx(ix1, j0, k1)];
    const c011 = phi[tg.cellIdx(ix0, j1, k1)];
    const c111 = phi[tg.cellIdx(ix1, j1, k1)];

    const c00 = c000 + fx * (c100 - c000);
    const c10 = c010 + fx * (c110 - c010);
    const c01 = c001 + fx * (c101 - c001);
    const c11 = c011 + fx * (c111 - c011);

    const c0 = c00 + fy * (c10 - c00);
    const c1 = c01 + fy * (c11 - c01);
    return c0 + fz * (c1 - c0);
}

/// Rebuilds the combined Narrow-Band Level Set:
///   1. Semi-Lagrangian advection of the Eulerian interior level set phi
///   2. Narrow-band particle union SDF rasterization phi_p = min_p(|x - x_p| - r_p)
///   3. Ferstl union-blending (particles control surface band, grid controls deep interior)
///   4. Godunov upwind Eikonal redistancing so |grad(phi)| = 1
pub fn updateAndRedistance(sim: *tg.OceanSim, dt: f32) void {
    // 1. Advect grid level set on active tiles (RK2 semi-Lagrangian)
    @memcpy(&sim.phi_tmp, &sim.phi);
    var ti: usize = 0;
    while (ti < sim.num_active_tiles) : (ti += 1) {
        const tid: usize = sim.active_tiles[ti];
        const tx = tid % tg.TNX;
        const ty = (tid / tg.TNX) % tg.TNY;
        const tz = tid / (tg.TNX * tg.TNY);

        var lz: usize = 0;
        while (lz < tg.TILE_DIM) : (lz += 1) {
            const k = tz * tg.TILE_DIM + lz;
            const z = (@as(f32, @floatFromInt(k)) + 0.5) * DX;
            var ly: usize = 0;
            while (ly < tg.TILE_DIM) : (ly += 1) {
                const j = ty * tg.TILE_DIM + ly;
                const y = (@as(f32, @floatFromInt(j)) + 0.5) * DX;
                var lx: usize = 0;
                while (lx < tg.TILE_DIM) : (lx += 1) {
                    const i = tx * tg.TILE_DIM + lx;
                    const c = tg.cellIdx(i, j, k);
                    if (sim.solid[c] != 0) continue;

                    const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                    const v0 = advect.sampleVelocity(sim, x, y, z);
                    const xm = x - 0.5 * dt * v0.x;
                    const ym = y - 0.5 * dt * v0.y;
                    const zm = z - 0.5 * dt * v0.z;
                    const vm = advect.sampleVelocity(sim, xm, ym, zm);
                    sim.phi_tmp[c] = samplePhi(&sim.phi, x - dt * vm.x, y - dt * vm.y, z - dt * vm.z);
                }
            }
        }
    }

    // 2. Rasterize particle union SDF in a +-2 cell stencil around each surface-band particle
    @memset(&sim.phi_part, 4.0 * DX);
    var p: usize = 0;
    while (p < sim.n_particles) : (p += 1) {
        const px = sim.px[p];
        const py = sim.py[p];
        const pz = sim.pz[p];

        const ci: i32 = @intFromFloat(@floor(px * INV_DX));
        const cj: i32 = @intFromFloat(@floor(py * INV_DX));
        const ck: i32 = @intFromFloat(@floor(pz * INV_DX));

        const ix0 = tg.clampIdx(ci - 2, NX);
        const ix1 = tg.clampIdx(ci + 2, NX);
        const j0 = tg.clampIdx(cj - 2, NY);
        const j1 = tg.clampIdx(cj + 2, NY);
        const k0 = tg.clampIdx(ck - 2, NZ);
        const k1 = tg.clampIdx(ck + 2, NZ);

        var k = k0;
        while (k <= k1) : (k += 1) {
            const dz = (@as(f32, @floatFromInt(k)) + 0.5) * DX - pz;
            var j = j0;
            while (j <= j1) : (j += 1) {
                const dy = (@as(f32, @floatFromInt(j)) + 0.5) * DX - py;
                var i = ix0;
                while (i <= ix1) : (i += 1) {
                    const dx = (@as(f32, @floatFromInt(i)) + 0.5) * DX - px;
                    const d = @sqrt(dx * dx + dy * dy + dz * dz) - tg.PARTICLE_RADIUS;
                    const c = tg.cellIdx(i, j, k);
                    if (d < sim.phi_part[c]) {
                        sim.phi_part[c] = d;
                    }
                }
            }
        }
    }

    // 3. Ferstl narrow-band level-set merge:
    //    Deep interior (phi_grid < -BAND_INNER): trust pure-grid level set
    //    Surface band & air: union particle SDF with grid interior, preserving crisp crests/spray
    var idx: usize = 0;
    while (idx < tg.NCELLS) : (idx += 1) {
        const pg = sim.phi_tmp[idx];
        const pp = sim.phi_part[idx];
        if (pg < -tg.BAND_INNER) {
            sim.phi[idx] = @min(pg, pp);
        } else if (pp < 2.5 * DX) {
            // Inside particle influence near the surface: particle union defines the crisp ocean surface
            sim.phi[idx] = @min(pp, @max(pg, -tg.BAND_INNER));
        } else {
            // Air far from particles (prevent phantom grid fluid in air where particles vacated)
            sim.phi[idx] = @max(pg, 0.25 * DX);
        }
    }

    // 4. Godunov upwind Eikonal redistancing (5 pseudo-time iterations)
    const dtau: f32 = 0.35 * DX;
    @memcpy(&sim.phi_part, &sim.phi); // phi_part stores initial sign reference phi0

    var iter: usize = 0;
    while (iter < 5) : (iter += 1) {
        @memcpy(&sim.phi_tmp, &sim.phi);

        var k: usize = 0;
        while (k < NZ) : (k += 1) {
            const km = if (k > 0) k - 1 else 0;
            const kp = if (k + 1 < NZ) k + 1 else NZ - 1;
            var j: usize = 0;
            while (j < NY) : (j += 1) {
                const jm = if (j > 0) j - 1 else 0;
                const jp = if (j + 1 < NY) j + 1 else NY - 1;
                var i: usize = 0;
                while (i < NX) : (i += 1) {
                    const im = if (i > 0) i - 1 else 0;
                    const ip = if (i + 1 < NX) i + 1 else NX - 1;
                    const c = tg.cellIdx(i, j, k);
                    const p0 = sim.phi_part[c];
                    const pc = sim.phi[c];

                    // Smoothed sign function S(phi0)
                    const sgn = p0 / @sqrt(p0 * p0 + DX * DX);

                    const dxm = (pc - sim.phi[tg.cellIdx(im, j, k)]) * INV_DX;
                    const dxp = (sim.phi[tg.cellIdx(ip, j, k)] - pc) * INV_DX;
                    const dym = (pc - sim.phi[tg.cellIdx(i, jm, k)]) * INV_DX;
                    const dyp = (sim.phi[tg.cellIdx(i, jp, k)] - pc) * INV_DX;
                    const dzm = (pc - sim.phi[tg.cellIdx(i, j, km)]) * INV_DX;
                    const dzp = (sim.phi[tg.cellIdx(i, j, kp)] - pc) * INV_DX;

                    var gx2: f32 = 0.0;
                    var gy2: f32 = 0.0;
                    var gz2: f32 = 0.0;
                    if (p0 >= 0.0) {
                        const a = @max(dxm, 0.0);
                        const b = @min(dxp, 0.0);
                        gx2 = @max(a * a, b * b);
                        const c1 = @max(dym, 0.0);
                        const d1 = @min(dyp, 0.0);
                        gy2 = @max(c1 * c1, d1 * d1);
                        const e1 = @max(dzm, 0.0);
                        const f1 = @min(dzp, 0.0);
                        gz2 = @max(e1 * e1, f1 * f1);
                    } else {
                        const a = @min(dxm, 0.0);
                        const b = @max(dxp, 0.0);
                        gx2 = @max(a * a, b * b);
                        const c1 = @min(dym, 0.0);
                        const d1 = @max(dyp, 0.0);
                        gy2 = @max(c1 * c1, d1 * d1);
                        const e1 = @min(dzm, 0.0);
                        const f1 = @max(dzp, 0.0);
                        gz2 = @max(e1 * e1, f1 * f1);
                    }

                    const grad_mag = @sqrt(gx2 + gy2 + gz2);
                    sim.phi_tmp[c] = pc - dtau * sgn * (grad_mag - 1.0);
                }
            }
        }
        @memcpy(&sim.phi, &sim.phi_tmp);
    }

    sim.rebuildActiveTiles();
}
