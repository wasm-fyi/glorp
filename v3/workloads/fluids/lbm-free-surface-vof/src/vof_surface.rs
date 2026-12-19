use glam::Vec3;
use libm::sqrtf;

use crate::d3q19::{
    bgk_collide_batch4, cidx, feq_batch4, feq_single, CELLS, CX, CY, CZ, NX, NY, NZ, OPP, Q, W,
};

pub const FLAG_GAS: u8 = 1;
pub const FLAG_IFACE: u8 = 2;
pub const FLAG_FLUID: u8 = 4;
pub const FLAG_SOLID: u8 = 8;

#[link(wasm_import_module = "lbm_rt")]
extern "C" {
    pub fn vof_mm_reset();
    pub fn vof_store_cell(id: i32, flag: i32, eps: f32, mass: f32);
    pub fn vof_store_pressure_curv(id: i32, rho_a: f32, curv: f32);
    pub fn vof_mm_tally(n: i32) -> f64;
}

pub struct VofLbmDomain {
    pub f: Vec<f32>,
    pub f_next: Vec<f32>,
    pub flags: Vec<u8>,
    pub mass: Vec<f32>,
    pub eps: Vec<f32>,
    pub rho: Vec<f32>,
    pub ux: Vec<f32>,
    pub uy: Vec<f32>,
    pub uz: Vec<f32>,
    pub nx_surf: Vec<f32>,
    pub ny_surf: Vec<f32>,
    pub nz_surf: Vec<f32>,
    pub curv: Vec<f32>,
    pub excess_mass: Vec<f32>,
    pub sigma: f32,
    pub omega0: f32,
    pub grav_y: f32,
}

impl VofLbmDomain {
    pub fn new() -> Self {
        let mut flags = vec![FLAG_GAS; CELLS];
        let mut mass = vec![0.0f32; CELLS];
        let mut eps = vec![0.0f32; CELLS];
        let mut rho = vec![1.0f32; CELLS];
        let ux = vec![0.0f32; CELLS];
        let mut uy = vec![0.0f32; CELLS];
        let uz = vec![0.0f32; CELLS];
        let mut f = vec![0.0f32; CELLS * Q];

        // Solid outer container walls + central impact pillar
        for z in 0..NZ {
            for y in 0..NY {
                for x in 0..NX {
                    let id = cidx(x, y, z);
                    let is_wall = x == 0
                        || x == NX - 1
                        || y == 0
                        || y == NY - 1
                        || z == 0
                        || z == NZ - 1;
                    let is_pillar = x >= 11 && x <= 14 && z >= 8 && z <= 11 && y <= 6;
                    if is_wall || is_pillar {
                        flags[id] = FLAG_SOLID;
                        continue;
                    }
                    // Dam-break liquid column (x <= 8, y <= 14) + bottom shallow pool (y <= 3)
                    let in_dam = x >= 1 && x <= 8 && y >= 1 && y <= 14;
                    let in_pool = y >= 1 && y <= 3;
                    if in_dam || in_pool {
                        flags[id] = FLAG_FLUID;
                        eps[id] = 1.0;
                        mass[id] = 1.0;
                        rho[id] = 1.0;
                        if in_dam {
                            uy[id] = -0.015;
                        }
                    }
                }
            }
        }

        // Convert boundary liquid cells adjacent to GAS into INTERFACE cells
        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = cidx(x, y, z);
                    if flags[id] != FLAG_FLUID {
                        continue;
                    }
                    let mut touches_gas = false;
                    for q in 1..Q {
                        let nx_i = (x as i32 + CX[q]) as usize;
                        let ny_i = (y as i32 + CY[q]) as usize;
                        let nz_i = (z as i32 + CZ[q]) as usize;
                        if flags[cidx(nx_i, ny_i, nz_i)] == FLAG_GAS {
                            touches_gas = true;
                            break;
                        }
                    }
                    if touches_gas {
                        flags[id] = FLAG_IFACE;
                        eps[id] = 0.65;
                        mass[id] = 0.65;
                    }
                }
            }
        }

        for id in 0..CELLS {
            for q in 0..Q {
                f[id * Q + q] = feq_single(rho[id], ux[id], uy[id], uz[id], q);
            }
        }

        Self {
            f: f.clone(),
            f_next: f,
            flags,
            mass,
            eps,
            rho,
            ux,
            uy,
            uz,
            nx_surf: vec![0.0f32; CELLS],
            ny_surf: vec![0.0f32; CELLS],
            nz_surf: vec![0.0f32; CELLS],
            curv: vec![0.0f32; CELLS],
            excess_mass: vec![0.0f32; CELLS],
            sigma: 0.008,
            omega0: 1.48,
            grav_y: -0.0012,
        }
    }

    pub fn compute_surface_normals_and_curvature(&mut self) {
        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = cidx(x, y, z);
                    if self.flags[id] != FLAG_IFACE {
                        self.nx_surf[id] = 0.0;
                        self.ny_surf[id] = 0.0;
                        self.nz_surf[id] = 0.0;
                        self.curv[id] = 0.0;
                        continue;
                    }
                    // Parker-Youngs central gradient of fill fraction eps
                    let gx = 0.5 * (self.eps[cidx(x - 1, y, z)] - self.eps[cidx(x + 1, y, z)]);
                    let gy = 0.5 * (self.eps[cidx(x, y - 1, z)] - self.eps[cidx(x, y + 1, z)]);
                    let gz = 0.5 * (self.eps[cidx(x, y, z - 1)] - self.eps[cidx(x, y, z + 1)]);
                    let n = Vec3::new(gx, gy, gz);
                    let len = sqrtf(n.length_squared() + 1.0e-8);
                    let nn = n / len;
                    self.nx_surf[id] = nn.x;
                    self.ny_surf[id] = nn.y;
                    self.nz_surf[id] = nn.z;

                    // Approximate mean curvature via 6-neighbor eps Laplacian
                    let lap = self.eps[cidx(x - 1, y, z)]
                        + self.eps[cidx(x + 1, y, z)]
                        + self.eps[cidx(x, y - 1, z)]
                        + self.eps[cidx(x, y + 1, z)]
                        + self.eps[cidx(x, y, z - 1)]
                        + self.eps[cidx(x, y, z + 1)]
                        - 6.0 * self.eps[id];
                    self.curv[id] = lap.clamp(-1.5, 1.5);
                }
            }
        }
    }

    pub fn collide_and_stream_vof(&mut self) {
        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = cidx(x, y, z);
                    let fl = self.flags[id];
                    if fl == FLAG_SOLID || fl == FLAG_GAS {
                        continue;
                    }
                    let base = id * Q;
                    // Reconstruct macroscopic rho & velocity
                    let mut r = 0.0f32;
                    let mut vx = 0.0f32;
                    let mut vy = 0.0f32;
                    let mut vz = 0.0f32;
                    for q in 0..Q {
                        let fq = self.f[base + q];
                        r += fq;
                        vx += CX[q] as f32 * fq;
                        vy += CY[q] as f32 * fq;
                        vz += CZ[q] as f32 * fq;
                    }
                    r = r.clamp(0.75, 1.35);
                    let inv_r = 1.0 / r;
                    vx = (vx * inv_r).clamp(-0.22, 0.22);
                    vy = (vy * inv_r + 0.5 * self.grav_y).clamp(-0.22, 0.22);
                    vz = (vz * inv_r).clamp(-0.22, 0.22);
                    self.rho[id] = r;
                    self.ux[id] = vx;
                    self.uy[id] = vy;
                    self.uz[id] = vz;

                    // Smagorinsky LES adaptive relaxation omega_eff
                    let mut pi_xx = 0.0f32;
                    let mut pi_yy = 0.0f32;
                    let mut pi_xy = 0.0f32;
                    for q in 0..Q {
                        let neq = self.f[base + q] - feq_single(r, vx, vy, vz, q);
                        pi_xx += (CX[q] * CX[q]) as f32 * neq;
                        pi_yy += (CY[q] * CY[q]) as f32 * neq;
                        pi_xy += (CX[q] * CY[q]) as f32 * neq;
                    }
                    let q_norm = sqrtf(pi_xx * pi_xx + pi_yy * pi_yy + 2.0 * pi_xy * pi_xy);
                    let tau_0 = 1.0 / self.omega0;
                    let tau_eff = 0.5 * (tau_0 + sqrtf(tau_0 * tau_0 + 0.08 * q_norm));
                    let omega_eff = (1.0 / tau_eff).clamp(0.6, 1.85);

                    // Collide q=0 plus 4-wide relaxed-SIMD batches for q=1..16 and tail q=17..18
                    let feq0 = feq_single(r, vx, vy, vz, 0);
                    self.f[base] = (1.0 - omega_eff) * self.f[base] + omega_eff * feq0;

                    for chunk in 0..4 {
                        let q0 = 1 + chunk * 4;
                        let dirs = [q0, q0 + 1, q0 + 2, q0 + 3];
                        let feq4 = feq_batch4(r, vx, vy, vz, dirs);
                        let force4 = [
                            3.0 * W[dirs[0]] * r * (CY[dirs[0]] as f32) * self.grav_y,
                            3.0 * W[dirs[1]] * r * (CY[dirs[1]] as f32) * self.grav_y,
                            3.0 * W[dirs[2]] * r * (CY[dirs[2]] as f32) * self.grav_y,
                            3.0 * W[dirs[3]] * r * (CY[dirs[3]] as f32) * self.grav_y,
                        ];
                        bgk_collide_batch4(&mut self.f[base + q0..base + q0 + 4], feq4, omega_eff, force4);
                    }
                    for q in 17..19 {
                        let feqq = feq_single(r, vx, vy, vz, q);
                        let fyq = 3.0 * W[q] * r * (CY[q] as f32) * self.grav_y;
                        self.f[base + q] = (1.0 - omega_eff) * self.f[base + q] + omega_eff * feqq + fyq;
                    }
                }
            }
        }

        // Pull-streaming with free-surface anti-bounce-back and VOF mass exchange
        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = cidx(x, y, z);
                    let fl = self.flags[id];
                    if fl == FLAG_SOLID || fl == FLAG_GAS {
                        continue;
                    }
                    let base = id * Q;
                    self.f_next[base] = self.f[base];

                    let rho_a = (1.0 + 3.0 * self.sigma * self.curv[id]).clamp(0.88, 1.12);
                    if fl == FLAG_IFACE {
                        unsafe { vof_store_pressure_curv(id as i32, rho_a, self.curv[id]) };
                    }

                    let mut dm = 0.0f32;
                    for q in 1..Q {
                        let sx = (x as i32 - CX[q]) as usize;
                        let sy = (y as i32 - CY[q]) as usize;
                        let sz = (z as i32 - CZ[q]) as usize;
                        let nid = cidx(sx, sy, sz);
                        let nfl = self.flags[nid];
                        let q_opp = OPP[q];

                        if nfl == FLAG_SOLID {
                            // No-slip bounce-back
                            self.f_next[base + q] = self.f[base + q_opp];
                        } else if nfl == FLAG_GAS {
                            // Free-surface anti-bounce-back from gas neighbor
                            let feq_q = feq_single(rho_a, self.ux[id], self.uy[id], self.uz[id], q);
                            let feq_opp = feq_single(rho_a, self.ux[id], self.uy[id], self.uz[id], q_opp);
                            self.f_next[base + q] = feq_q + feq_opp - self.f[base + q_opp];
                        } else {
                            // Fluid or Interface neighbor: stream f_in
                            let f_in = self.f[nid * Q + q];
                            self.f_next[base + q] = f_in;

                            if fl == FLAG_IFACE {
                                let f_out = self.f[base + q_opp];
                                if nfl == FLAG_FLUID {
                                    dm += f_in - f_out;
                                } else if nfl == FLAG_IFACE {
                                    dm += 0.5 * (self.eps[id] + self.eps[nid]) * (f_in - f_out);
                                }
                            }
                        }
                    }

                    if fl == FLAG_IFACE {
                        self.mass[id] += dm;
                        self.eps[id] = (self.mass[id] / self.rho[id]).clamp(-0.2, 1.2);
                    }
                }
            }
        }

        self.f.copy_from_slice(&self.f_next);
    }
}
