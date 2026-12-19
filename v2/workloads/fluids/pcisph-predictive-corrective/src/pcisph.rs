use core::arch::wasm32::*;
use glam::Vec3;
use crate::hash_grid::SpatialHash;

pub const NUM_PARTICLES: usize = 384; // divisible by 4 for SoA SIMD128
pub const H_RAD: f32 = 0.085;
pub const H2: f32 = H_RAD * H_RAD;
pub const INV_H: f32 = 1.0 / H_RAD;
pub const REST_DENSITY: f32 = 1000.0;
pub const PARTICLE_SPACING: f32 = 0.042;
pub const PARTICLE_MASS: f32 = REST_DENSITY * PARTICLE_SPACING * PARTICLE_SPACING * PARTICLE_SPACING;
pub const VISCOSITY: f32 = 0.018;
pub const DT: f32 = 0.008;
pub const MAX_PCISPH_ITERS: usize = 7;

const PI: f32 = 3.14159265358979;

#[inline(always)]
fn poly6_coeff() -> f32 {
    315.0 / (64.0 * PI * libm::powf(H_RAD, 9.0))
}

#[inline(always)]
fn spiky_grad_coeff() -> f32 {
    -45.0 / (PI * libm::powf(H_RAD, 6.0))
}

#[inline(always)]
fn visc_lap_coeff() -> f32 {
    45.0 / (PI * libm::powf(H_RAD, 6.0))
}

pub struct PcisphSim {
    // Structure-of-Arrays (SoA) particle state
    pub px: [f32; NUM_PARTICLES],
    pub py: [f32; NUM_PARTICLES],
    pub pz: [f32; NUM_PARTICLES],

    pub vx: [f32; NUM_PARTICLES],
    pub vy: [f32; NUM_PARTICLES],
    pub vz: [f32; NUM_PARTICLES],

    pub ppx: [f32; NUM_PARTICLES],
    pub ppy: [f32; NUM_PARTICLES],
    pub ppz: [f32; NUM_PARTICLES],

    pub pvx: [f32; NUM_PARTICLES],
    pub pvy: [f32; NUM_PARTICLES],
    pub pvz: [f32; NUM_PARTICLES],

    pub fx_ext: [f32; NUM_PARTICLES],
    pub fy_ext: [f32; NUM_PARTICLES],
    pub fz_ext: [f32; NUM_PARTICLES],

    pub fx_p: [f32; NUM_PARTICLES],
    pub fy_p: [f32; NUM_PARTICLES],
    pub fz_p: [f32; NUM_PARTICLES],

    pub rho: [f32; NUM_PARTICLES],
    pub rho_err: [f32; NUM_PARTICLES],
    pub pressure: [f32; NUM_PARTICLES],

    pub hash: SpatialHash,
    pub delta_scale: f32,
    pub total_pcisph_iters: u32,
}

impl PcisphSim {
    pub const fn new() -> Self {
        Self {
            px: [0.0; NUM_PARTICLES],
            py: [0.0; NUM_PARTICLES],
            pz: [0.0; NUM_PARTICLES],
            vx: [0.0; NUM_PARTICLES],
            vy: [0.0; NUM_PARTICLES],
            vz: [0.0; NUM_PARTICLES],
            ppx: [0.0; NUM_PARTICLES],
            ppy: [0.0; NUM_PARTICLES],
            ppz: [0.0; NUM_PARTICLES],
            pvx: [0.0; NUM_PARTICLES],
            pvy: [0.0; NUM_PARTICLES],
            pvz: [0.0; NUM_PARTICLES],
            fx_ext: [0.0; NUM_PARTICLES],
            fy_ext: [0.0; NUM_PARTICLES],
            fz_ext: [0.0; NUM_PARTICLES],
            fx_p: [0.0; NUM_PARTICLES],
            fy_p: [0.0; NUM_PARTICLES],
            fz_p: [0.0; NUM_PARTICLES],
            rho: [REST_DENSITY; NUM_PARTICLES],
            rho_err: [0.0; NUM_PARTICLES],
            pressure: [0.0; NUM_PARTICLES],
            hash: SpatialHash::new(),
            delta_scale: 1.0,
            total_pcisph_iters: 0,
        }
    }

    /// Precompute Solenthaler & Pajarola (2009) PCISPH density-error scaling factor delta
    /// using a filled reference neighborhood of spacing PARTICLE_SPACING inside radius H_RAD.
    fn compute_delta_factor() -> f32 {
        let mut sum_grad = Vec3::ZERO;
        let mut sum_grad_sq = 0.0f32;
        let spiky = spiky_grad_coeff();

        let range = 2i32;
        for iz in -range..=range {
            for iy in -range..=range {
                for ix in -range..=range {
                    if ix == 0 && iy == 0 && iz == 0 {
                        continue;
                    }
                    let d = Vec3::new(
                        ix as f32 * PARTICLE_SPACING,
                        iy as f32 * PARTICLE_SPACING,
                        iz as f32 * PARTICLE_SPACING,
                    );
                    let r2 = d.length_squared();
                    if r2 < H2 && r2 > 1e-12 {
                        let r = libm::sqrtf(r2);
                        let hr = H_RAD - r;
                        let gw = d * (spiky * hr * hr / r);
                        sum_grad += gw;
                        sum_grad_sq += gw.length_squared();
                    }
                }
            }
        }

        let beta = DT * DT * PARTICLE_MASS * PARTICLE_MASS * (2.0 / (REST_DENSITY * REST_DENSITY));
        let denom = -sum_grad.length_squared() - sum_grad_sq;
        let raw = -1.0 / (beta * denom);
        raw * 0.45 // under-relaxation factor for rock-solid boundary stability
    }

    pub fn init(&mut self) {
        self.delta_scale = Self::compute_delta_factor();
        self.total_pcisph_iters = 0;
        self.vx.fill(0.0);
        self.vy.fill(0.0);
        self.vz.fill(0.0);
        self.pressure.fill(0.0);
        self.rho.fill(REST_DENSITY);
        self.rho_err.fill(0.0);

        // Breaking dam block: 8 x 8 x 6 = 384 particles in [0.06, 0.40] x [0.06, 0.40] x [0.06, 0.31]
        let mut idx = 0usize;
        for iz in 0..6 {
            for iy in 0..8 {
                for ix in 0..8 {
                    let jitter = ((idx.wrapping_mul(2654435761)) & 15) as f32 * 0.0002;
                    self.px[idx] = 0.06 + ix as f32 * PARTICLE_SPACING + jitter;
                    self.py[idx] = 0.06 + iy as f32 * PARTICLE_SPACING;
                    self.pz[idx] = 0.06 + iz as f32 * PARTICLE_SPACING;
                    self.vx[idx] = 0.15;
                    self.vy[idx] = -0.05;
                    self.vz[idx] = 0.0;
                    idx += 1;
                }
            }
        }
    }

    fn compute_non_pressure_forces(&mut self) {
        let poly6 = poly6_coeff();
        let visc_c = visc_lap_coeff();

        // First compute current density for viscosity denominator
        for i in 0..NUM_PARTICLES {
            let pi = Vec3::new(self.px[i], self.py[i], self.pz[i]);
            let cx = SpatialHash::cell_coord(pi.x, INV_H);
            let cy = SpatialHash::cell_coord(pi.y, INV_H);
            let cz = SpatialHash::cell_coord(pi.z, INV_H);
            let mut r_sum = 0.0f32;
            for dz in -1..=1 {
                for dy in -1..=1 {
                    for dx in -1..=1 {
                        let h = SpatialHash::hash_cell(cx + dx, cy + dy, cz + dz);
                        let mut j_idx = self.hash.cell_head[h];
                        while j_idx >= 0 {
                            let j = j_idx as usize;
                            let pj = Vec3::new(self.px[j], self.py[j], self.pz[j]);
                            let r2 = (pi - pj).length_squared();
                            if r2 < H2 {
                                let d = H2 - r2;
                                r_sum += PARTICLE_MASS * poly6 * d * d * d;
                            }
                            j_idx = self.hash.next_p[j];
                        }
                    }
                }
            }
            self.rho[i] = r_sum.max(0.5 * REST_DENSITY);
        }

        // Viscosity + Gravity
        for i in 0..NUM_PARTICLES {
            let pi = Vec3::new(self.px[i], self.py[i], self.pz[i]);
            let vi = Vec3::new(self.vx[i], self.vy[i], self.vz[i]);
            let cx = SpatialHash::cell_coord(pi.x, INV_H);
            let cy = SpatialHash::cell_coord(pi.y, INV_H);
            let cz = SpatialHash::cell_coord(pi.z, INV_H);
            let mut fv = Vec3::ZERO;

            for dz in -1..=1 {
                for dy in -1..=1 {
                    for dx in -1..=1 {
                        let h = SpatialHash::hash_cell(cx + dx, cy + dy, cz + dz);
                        let mut j_idx = self.hash.cell_head[h];
                        while j_idx >= 0 {
                            let j = j_idx as usize;
                            if j != i {
                                let pj = Vec3::new(self.px[j], self.py[j], self.pz[j]);
                                let r2 = (pi - pj).length_squared();
                                if r2 < H2 && r2 > 1e-12 {
                                    let r = libm::sqrtf(r2);
                                    let vj = Vec3::new(self.vx[j], self.vy[j], self.vz[j]);
                                    fv += (vj - vi) * (PARTICLE_MASS / self.rho[j] * visc_c * (H_RAD - r));
                                }
                            }
                            j_idx = self.hash.next_p[j];
                        }
                    }
                }
            }

            let fg = Vec3::new(0.0, -9.81 * PARTICLE_MASS, 0.0);
            let ftot = fv * (VISCOSITY * PARTICLE_MASS) + fg;
            self.fx_ext[i] = ftot.x;
            self.fy_ext[i] = ftot.y;
            self.fz_ext[i] = ftot.z;
        }
    }

    #[inline(always)]
    fn simd_predict_positions(&mut self) {
        let dt_m = f32x4_splat(DT / PARTICLE_MASS);
        let dt_v = f32x4_splat(DT);
        let lo_v = f32x4_splat(0.03);
        let hi_x = f32x4_splat(0.68);
        let hi_y = f32x4_splat(0.95);
        let hi_z = f32x4_splat(0.45);
        let damp = f32x4_splat(-0.35);

        for i in (0..NUM_PARTICLES).step_by(4) {
            unsafe {
                let fx = f32x4_add(v128_load(self.fx_ext.as_ptr().add(i) as *const v128), v128_load(self.fx_p.as_ptr().add(i) as *const v128));
                let fy = f32x4_add(v128_load(self.fy_ext.as_ptr().add(i) as *const v128), v128_load(self.fy_p.as_ptr().add(i) as *const v128));
                let fz = f32x4_add(v128_load(self.fz_ext.as_ptr().add(i) as *const v128), v128_load(self.fz_p.as_ptr().add(i) as *const v128));

                let mut nvx = f32x4_add(v128_load(self.vx.as_ptr().add(i) as *const v128), f32x4_mul(fx, dt_m));
                let mut nvy = f32x4_add(v128_load(self.vy.as_ptr().add(i) as *const v128), f32x4_mul(fy, dt_m));
                let mut nvz = f32x4_add(v128_load(self.vz.as_ptr().add(i) as *const v128), f32x4_mul(fz, dt_m));

                let mut npx = f32x4_add(v128_load(self.px.as_ptr().add(i) as *const v128), f32x4_mul(nvx, dt_v));
                let mut npy = f32x4_add(v128_load(self.py.as_ptr().add(i) as *const v128), f32x4_mul(nvy, dt_v));
                let mut npz = f32x4_add(v128_load(self.pz.as_ptr().add(i) as *const v128), f32x4_mul(nvz, dt_v));

                // Clamp against tank walls with SIMD bitselect
                let mx_lo = f32x4_lt(npx, lo_v);
                let mx_hi = f32x4_gt(npx, hi_x);
                npx = f32x4_min(hi_x, f32x4_max(lo_v, npx));
                nvx = v128_bitselect(f32x4_mul(nvx, damp), nvx, v128_or(mx_lo, mx_hi));

                let my_lo = f32x4_lt(npy, lo_v);
                let my_hi = f32x4_gt(npy, hi_y);
                npy = f32x4_min(hi_y, f32x4_max(lo_v, npy));
                nvy = v128_bitselect(f32x4_mul(nvy, damp), nvy, v128_or(my_lo, my_hi));

                let mz_lo = f32x4_lt(npz, lo_v);
                let mz_hi = f32x4_gt(npz, hi_z);
                npz = f32x4_min(hi_z, f32x4_max(lo_v, npz));
                nvz = v128_bitselect(f32x4_mul(nvz, damp), nvz, v128_or(mz_lo, mz_hi));

                v128_store(self.pvx.as_mut_ptr().add(i) as *mut v128, nvx);
                v128_store(self.pvy.as_mut_ptr().add(i) as *mut v128, nvy);
                v128_store(self.pvz.as_mut_ptr().add(i) as *mut v128, nvz);
                v128_store(self.ppx.as_mut_ptr().add(i) as *mut v128, npx);
                v128_store(self.ppy.as_mut_ptr().add(i) as *mut v128, npy);
                v128_store(self.ppz.as_mut_ptr().add(i) as *mut v128, npz);
            }
        }
    }

    pub fn step(&mut self) {
        self.hash.build(&self.px, &self.py, &self.pz, INV_H);
        self.compute_non_pressure_forces();

        self.pressure.fill(0.0);
        self.fx_p.fill(0.0);
        self.fy_p.fill(0.0);
        self.fz_p.fill(0.0);

        let poly6 = poly6_coeff();
        let spiky = spiky_grad_coeff();
        let delta_v = f32x4_splat(self.delta_scale);
        let zero_v = f32x4_splat(0.0);

        for iter in 0..MAX_PCISPH_ITERS {
            self.total_pcisph_iters += 1;
            self.simd_predict_positions();

            // Compute predicted density & density error
            let mut max_err = 0.0f32;
            for i in 0..NUM_PARTICLES {
                let ppi = Vec3::new(self.ppx[i], self.ppy[i], self.ppz[i]);
                let cx = SpatialHash::cell_coord(self.px[i], INV_H);
                let cy = SpatialHash::cell_coord(self.py[i], INV_H);
                let cz = SpatialHash::cell_coord(self.pz[i], INV_H);
                let mut rho_star = 0.0f32;

                for dz in -1..=1 {
                    for dy in -1..=1 {
                        for dx in -1..=1 {
                            let h = SpatialHash::hash_cell(cx + dx, cy + dy, cz + dz);
                            let mut j_idx = self.hash.cell_head[h];
                            while j_idx >= 0 {
                                let j = j_idx as usize;
                                let ppj = Vec3::new(self.ppx[j], self.ppy[j], self.ppz[j]);
                                let r2 = (ppi - ppj).length_squared();
                                if r2 < H2 {
                                    let d = H2 - r2;
                                    rho_star += PARTICLE_MASS * poly6 * d * d * d;
                                }
                                j_idx = self.hash.next_p[j];
                            }
                        }
                    }
                }
                let err = (rho_star - REST_DENSITY).max(0.0);
                self.rho_err[i] = err;
                if err > max_err {
                    max_err = err;
                }
            }

            // SIMD128 pressure update: p = max(0, p + delta * rho_err)
            for i in (0..NUM_PARTICLES).step_by(4) {
                unsafe {
                    let p_v = v128_load(self.pressure.as_ptr().add(i) as *const v128);
                    let e_v = v128_load(self.rho_err.as_ptr().add(i) as *const v128);
                    let np_v = f32x4_max(zero_v, f32x4_add(p_v, f32x4_mul(delta_v, e_v)));
                    v128_store(self.pressure.as_mut_ptr().add(i) as *mut v128, np_v);
                }
            }

            // Compute corrective pressure forces using Spiky gradient
            let inv_rho0_sq = 1.0 / (REST_DENSITY * REST_DENSITY);
            for i in 0..NUM_PARTICLES {
                let ppi = Vec3::new(self.ppx[i], self.ppy[i], self.ppz[i]);
                let cx = SpatialHash::cell_coord(self.px[i], INV_H);
                let cy = SpatialHash::cell_coord(self.py[i], INV_H);
                let cz = SpatialHash::cell_coord(self.pz[i], INV_H);
                let mut fp = Vec3::ZERO;
                let pi_press = self.pressure[i];

                for dz in -1..=1 {
                    for dy in -1..=1 {
                        for dx in -1..=1 {
                            let h = SpatialHash::hash_cell(cx + dx, cy + dy, cz + dz);
                            let mut j_idx = self.hash.cell_head[h];
                            while j_idx >= 0 {
                                let j = j_idx as usize;
                                if j != i {
                                    let ppj = Vec3::new(self.ppx[j], self.ppy[j], self.ppz[j]);
                                    let diff = ppi - ppj;
                                    let r2 = diff.length_squared();
                                    if r2 < H2 && r2 > 1e-12 {
                                        let r = libm::sqrtf(r2);
                                        let hr = H_RAD - r;
                                        let p_term = (pi_press + self.pressure[j]) * inv_rho0_sq;
                                        let mag = -PARTICLE_MASS * PARTICLE_MASS * p_term * spiky * hr * hr / r;
                                        fp += diff * mag;
                                    }
                                }
                                j_idx = self.hash.next_p[j];
                            }
                        }
                    }
                }
                self.fx_p[i] = fp.x;
                self.fy_p[i] = fp.y;
                self.fz_p[i] = fp.z;
            }

            if iter >= 2 && max_err <= 0.012 * REST_DENSITY {
                break;
            }
        }

        // Final commit of predicted positions & velocities
        self.simd_predict_positions();
        self.px.copy_from_slice(&self.ppx);
        self.py.copy_from_slice(&self.ppy);
        self.pz.copy_from_slice(&self.ppz);
        self.vx.copy_from_slice(&self.pvx);
        self.vy.copy_from_slice(&self.pvy);
        self.vz.copy_from_slice(&self.pvz);
    }

    pub fn checksum(&self) -> u64 {
        let mut buf = [0u8; NUM_PARTICLES * 16];
        let s_pos = f32x4_splat(10000.0);
        let s_vel = f32x4_splat(1000.0);
        let s_prs = f32x4_splat(0.1);

        for i in (0..NUM_PARTICLES).step_by(4) {
            unsafe {
                let qx = i32x4_trunc_sat_f32x4(f32x4_mul(v128_load(self.px.as_ptr().add(i) as *const v128), s_pos));
                let qy = i32x4_trunc_sat_f32x4(f32x4_mul(v128_load(self.py.as_ptr().add(i) as *const v128), s_pos));
                let qz = i32x4_trunc_sat_f32x4(f32x4_mul(v128_load(self.pz.as_ptr().add(i) as *const v128), s_pos));
                let qp = i32x4_trunc_sat_f32x4(f32x4_mul(
                    f32x4_add(v128_load(self.pressure.as_ptr().add(i) as *const v128), f32x4_mul(v128_load(self.vx.as_ptr().add(i) as *const v128), s_vel)),
                    s_prs,
                ));

                v128_store(buf.as_mut_ptr().add(i * 16) as *mut v128, qx);
                v128_store(buf.as_mut_ptr().add(i * 16 + 16) as *mut v128, qy);
                v128_store(buf.as_mut_ptr().add(i * 16 + 32) as *mut v128, qz);
                v128_store(buf.as_mut_ptr().add(i * 16 + 48) as *mut v128, qp);
            }
        }
        let h = xxhash_rust::xxh3::xxh3_64(&buf);
        h ^ ((self.total_pcisph_iters as u64).wrapping_mul(0x9E3779B97F4A7C15))
    }
}
