use core::arch::wasm32::{f64x2, f64x2_extract_lane, f64x2_relaxed_madd, f64x2_splat, v128};
use smallvec::SmallVec;

pub const NZ: usize = 36;
pub const NR: usize = 12;
pub const NCELLS: usize = NZ * NR;

pub const DZ: f64 = 0.004; // 14.4 cm monolith length
pub const DR: f64 = 0.003; // 3.6 cm radius

#[inline]
pub fn idx(r: usize, z: usize) -> usize {
    r * NZ + z
}

pub struct ReactorBed {
    pub c_co: Vec<f64>,
    pub c_hc: Vec<f64>,
    pub c_o2: Vec<f64>,
    pub temp: Vec<f64>,
    pub vel_z: Vec<f64>,
    pub porosity: Vec<f64>,
    pub peak_temp: f64,
    pub total_conversions: f64,
}

impl ReactorBed {
    pub fn new() -> Self {
        let mut bed = Self {
            c_co: vec![0.001; NCELLS],
            c_hc: vec![0.0004; NCELLS],
            c_o2: vec![0.08; NCELLS],
            temp: vec![470.0; NCELLS],
            vel_z: vec![0.0; NCELLS],
            porosity: vec![0.42; NCELLS],
            peak_temp: 470.0,
            total_conversions: 0.0,
        };

        // Initialize packed-bed porosity variation (wall channeling) and Ergun interstitial velocity
        for r in 0..NR {
            let rf = (r as f64 + 0.5) / (NR as f64);
            // Higher porosity near converter wall (Brinkman channeling)
            let eps = 0.39 + 0.14 * rf * rf;
            // Ergun-derived axial velocity profile
            let u = 1.45 * (1.0 - 0.35 * rf * rf) * (eps / 0.42);
            for z in 0..NZ {
                let id = idx(r, z);
                bed.porosity[id] = eps;
                bed.vel_z[id] = u;
                // Preheated catalytic entrance zone
                bed.temp[id] = if z < 8 { 535.0 - 4.0 * (z as f64) } else { 465.0 };
            }
        }
        bed
    }

    /// Solves tridiagonal system A x = rhs using Thomas algorithm (purely deterministic).
    fn solve_tridiag(a: &[f64], b: &[f64], c: &[f64], d: &[f64], x: &mut [f64], n: usize) {
        let mut cp: SmallVec<[f64; 64]> = SmallVec::from_elem(0.0, n);
        let mut dp: SmallVec<[f64; 64]> = SmallVec::from_elem(0.0, n);
        cp[0] = c[0] / b[0];
        dp[0] = d[0] / b[0];
        for i in 1..n {
            let denom = b[i] - a[i] * cp[i - 1];
            let inv = if denom.abs() > 1e-15 { 1.0 / denom } else { 1.0 };
            cp[i] = if i + 1 < n { c[i] * inv } else { 0.0 };
            dp[i] = (d[i] - a[i] * dp[i - 1]) * inv;
        }
        x[n - 1] = dp[n - 1];
        for i in (0..n - 1).rev() {
            x[i] = dp[i] - cp[i] * x[i + 1];
        }
    }

    /// Crank-Nicolson implicit axial convection-diffusion sweep for one field.
    pub fn crank_nicolson_axial_sweep(
        &mut self,
        field_kind: usize,
        diff_coef: f64,
        inlet_val: f64,
        dt: f64,
    ) {
        let half_dt = 0.5 * dt;
        let inv_dz = 1.0 / DZ;
        let inv_dz2 = inv_dz * inv_dz;

        let mut a = [0.0f64; NZ];
        let mut b = [0.0f64; NZ];
        let mut c = [0.0f64; NZ];
        let mut d = [0.0f64; NZ];
        let mut x = [0.0f64; NZ];

        for r in 0..NR {
            for z in 0..NZ {
                let id = idx(r, z);
                let val = match field_kind {
                    0 => self.c_co[id],
                    1 => self.c_hc[id],
                    2 => self.c_o2[id],
                    _ => self.temp[id],
                };
                let u = self.vel_z[id];
                let d_eff = diff_coef * self.porosity[id];
                let adv = u * inv_dz;
                let dif = d_eff * inv_dz2;

                let val_l = if z > 0 {
                    match field_kind {
                        0 => self.c_co[idx(r, z - 1)],
                        1 => self.c_hc[idx(r, z - 1)],
                        2 => self.c_o2[idx(r, z - 1)],
                        _ => self.temp[idx(r, z - 1)],
                    }
                } else {
                    inlet_val
                };
                let val_r = if z + 1 < NZ {
                    match field_kind {
                        0 => self.c_co[idx(r, z + 1)],
                        1 => self.c_hc[idx(r, z + 1)],
                        2 => self.c_o2[idx(r, z + 1)],
                        _ => self.temp[idx(r, z + 1)],
                    }
                } else {
                    val // zero-gradient outflow
                };

                // Explicit half-step RHS (Crank-Nicolson theta = 0.5)
                let exp_op = adv * (val_l - val) + dif * (val_l - 2.0 * val + val_r);
                d[z] = val + half_dt * exp_op;

                // Implicit half-step tridiagonal coefficients
                let lo = -(adv + dif) * half_dt;
                let hi = -dif * half_dt;
                let diag = 1.0 + (adv + 2.0 * dif) * half_dt;

                a[z] = if z > 0 { lo } else { 0.0 };
                b[z] = diag;
                c[z] = if z + 1 < NZ { hi } else { 0.0 };
                if z == 0 {
                    d[z] -= lo * inlet_val;
                }
                if z + 1 == NZ {
                    b[z] += hi; // Neumann outflow fold
                }
            }

            Self::solve_tridiag(&a, &b, &c, &d, &mut x, NZ);

            for z in 0..NZ {
                let id = idx(r, z);
                match field_kind {
                    0 => self.c_co[id] = x[z].max(0.0),
                    1 => self.c_hc[id] = x[z].max(0.0),
                    2 => self.c_o2[id] = x[z].max(0.0),
                    _ => self.temp[id] = x[z].clamp(300.0, 1400.0),
                }
            }
        }
    }

    /// Crank-Nicolson implicit radial cylindrical diffusion sweep.
    pub fn crank_nicolson_radial_sweep(&mut self, field_kind: usize, diff_r: f64, wall_temp: f64, dt: f64) {
        let half_dt = 0.5 * dt;
        let inv_dr2 = 1.0 / (DR * DR);

        let mut a = [0.0f64; NR];
        let mut b = [0.0f64; NR];
        let mut c = [0.0f64; NR];
        let mut d = [0.0f64; NR];
        let mut x = [0.0f64; NR];

        for z in 0..NZ {
            for r in 0..NR {
                let id = idx(r, z);
                let val = match field_kind {
                    0 => self.c_co[id],
                    1 => self.c_hc[id],
                    2 => self.c_o2[id],
                    _ => self.temp[id],
                };
                let rc = (r as f64 + 0.5) * DR;
                let rp = (r as f64 + 1.0) * DR;
                let rm = (r as f64) * DR;

                let coef_p = diff_r * (rp / rc) * inv_dr2;
                let coef_m = if r > 0 { diff_r * (rm / rc) * inv_dr2 } else { 0.0 };

                let val_m = if r > 0 {
                    match field_kind {
                        0 => self.c_co[idx(r - 1, z)],
                        1 => self.c_hc[idx(r - 1, z)],
                        2 => self.c_o2[idx(r - 1, z)],
                        _ => self.temp[idx(r - 1, z)],
                    }
                } else {
                    val
                };
                let val_p = if r + 1 < NR {
                    match field_kind {
                        0 => self.c_co[idx(r + 1, z)],
                        1 => self.c_hc[idx(r + 1, z)],
                        2 => self.c_o2[idx(r + 1, z)],
                        _ => self.temp[idx(r + 1, z)],
                    }
                } else if field_kind == 3 {
                    // Convective wall cooling for temperature
                    0.85 * val + 0.15 * wall_temp
                } else {
                    val
                };

                d[r] = val + half_dt * (coef_m * (val_m - val) + coef_p * (val_p - val));
                a[r] = -half_dt * coef_m;
                c[r] = if r + 1 < NR { -half_dt * coef_p } else { 0.0 };
                b[r] = 1.0 + half_dt * (coef_m + coef_p);
                if r + 1 == NR {
                    if field_kind == 3 {
                        b[r] -= half_dt * coef_p * 0.85;
                        d[r] += half_dt * coef_p * 0.15 * wall_temp;
                    } else {
                        b[r] -= half_dt * coef_p;
                    }
                }
            }

            Self::solve_tridiag(&a, &b, &c, &d, &mut x, NR);

            for r in 0..NR {
                let id = idx(r, z);
                match field_kind {
                    0 => self.c_co[id] = x[z_or_r(r)].max(0.0),
                    1 => self.c_hc[id] = x[r].max(0.0),
                    2 => self.c_o2[id] = x[r].max(0.0),
                    _ => self.temp[id] = x[r].clamp(300.0, 1400.0),
                }
            }
        }
    }

    /// Vectorized Wasm 3.0 relaxed-SIMD energy + species integral reduction.
    pub fn relaxed_simd_energy_norm(&self) -> f64 {
        let mut acc: v128 = f64x2_splat(0.0);
        let w_t = f64x2_splat(1.0);
        let w_c = f64x2_splat(12000.0);
        let mut i = 0;
        while i + 2 <= NCELLS {
            let vt = f64x2(self.temp[i], self.temp[i + 1]);
            let vc = f64x2(self.c_co[i] + self.c_hc[i], self.c_co[i + 1] + self.c_hc[i + 1]);
            acc = f64x2_relaxed_madd(vt, w_t, acc);
            acc = f64x2_relaxed_madd(vc, w_c, acc);
            i += 2;
        }
        f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc)
    }
}

#[inline]
fn z_or_r(r: usize) -> usize {
    r
}
