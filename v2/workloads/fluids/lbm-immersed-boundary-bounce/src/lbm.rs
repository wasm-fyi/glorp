use core::arch::wasm32::*;

use crate::bouzidi::BoundaryMesh;
use crate::lattice::{CELLS, CX, CXF, CY, CYF, NX, NY, OPP, WEIGHTS};

pub struct LbmSolver {
    pub f: [[f32; CELLS]; 9],
    pub f_post: [[f32; CELLS]; 9],
    pub rho: [f32; CELLS],
    pub ux: [f32; CELLS],
    pub uy: [f32; CELLS],
    pub omega: f32,
    pub u_in: f32,
}

impl LbmSolver {
    pub fn new(omega: f32, u_in: f32, mesh: &BoundaryMesh) -> Self {
        let mut s = Self {
            f: [[0.0; CELLS]; 9],
            f_post: [[0.0; CELLS]; 9],
            rho: [1.0; CELLS],
            ux: [0.0; CELLS],
            uy: [0.0; CELLS],
            omega,
            u_in,
        };

        for y in 0..NY {
            let yn = (y as f32) / ((NY - 1) as f32);
            // Poiseuille-like parabolic inflow + slight asymmetry to seed vortex wake
            let u0 = u_in * (4.0 * yn * (1.0 - yn)) * (0.98 + 0.04 * libm::sinf(6.2831853 * yn));
            for x in 0..NX {
                let idx = y * NX + x;
                let (ux0, uy0) = if mesh.solid[idx] { (0.0, 0.0) } else { (u0, 0.0) };
                s.ux[idx] = ux0;
                s.uy[idx] = uy0;
                let u2 = ux0 * ux0 + uy0 * uy0;
                for k in 0..9 {
                    let cu = CXF[k] * ux0 + CYF[k] * uy0;
                    let feq = WEIGHTS[k] * (1.0 + 3.0 * cu + 4.5 * cu * cu - 1.5 * u2);
                    s.f[k][idx] = feq;
                    s.f_post[k][idx] = feq;
                }
            }
        }
        s
    }

    /// SIMD128 macroscopic moment recovery + BGK collision across all 9 populations.
    pub fn collide_simd(&mut self) {
        let v_omega = f32x4_splat(self.omega);
        let v_one = f32x4_splat(1.0);
        let v_three = f32x4_splat(3.0);
        let v_four_half = f32x4_splat(4.5);
        let v_one_half = f32x4_splat(1.5);
        let v_min_rho = f32x4_splat(0.1);
        let v_max_u = f32x4_splat(0.35);
        let v_min_u = f32x4_splat(-0.35);

        for i in (0..CELLS).step_by(4) {
            unsafe {
                let f0 = v128_load(self.f[0].as_ptr().add(i) as *const v128);
                let f1 = v128_load(self.f[1].as_ptr().add(i) as *const v128);
                let f2 = v128_load(self.f[2].as_ptr().add(i) as *const v128);
                let f3 = v128_load(self.f[3].as_ptr().add(i) as *const v128);
                let f4 = v128_load(self.f[4].as_ptr().add(i) as *const v128);
                let f5 = v128_load(self.f[5].as_ptr().add(i) as *const v128);
                let f6 = v128_load(self.f[6].as_ptr().add(i) as *const v128);
                let f7 = v128_load(self.f[7].as_ptr().add(i) as *const v128);
                let f8 = v128_load(self.f[8].as_ptr().add(i) as *const v128);

                let rho = f32x4_max(
                    v_min_rho,
                    f32x4_add(
                        f0,
                        f32x4_add(
                            f32x4_add(f32x4_add(f1, f2), f32x4_add(f3, f4)),
                            f32x4_add(f32x4_add(f5, f6), f32x4_add(f7, f8)),
                        ),
                    ),
                );
                let inv_rho = f32x4_div(v_one, rho);

                let mom_x = f32x4_sub(
                    f32x4_add(f1, f32x4_add(f5, f8)),
                    f32x4_add(f3, f32x4_add(f6, f7)),
                );
                let mom_y = f32x4_sub(
                    f32x4_add(f2, f32x4_add(f5, f6)),
                    f32x4_add(f4, f32x4_add(f7, f8)),
                );

                let ux = f32x4_max(v_min_u, f32x4_min(v_max_u, f32x4_mul(mom_x, inv_rho)));
                let uy = f32x4_max(v_min_u, f32x4_min(v_max_u, f32x4_mul(mom_y, inv_rho)));

                v128_store(self.rho.as_mut_ptr().add(i) as *mut v128, rho);
                v128_store(self.ux.as_mut_ptr().add(i) as *mut v128, ux);
                v128_store(self.uy.as_mut_ptr().add(i) as *mut v128, uy);

                let u2 = f32x4_mul(
                    v_one_half,
                    f32x4_add(f32x4_mul(ux, ux), f32x4_mul(uy, uy)),
                );
                let base = f32x4_sub(v_one, u2);

                let pops = [f0, f1, f2, f3, f4, f5, f6, f7, f8];
                for k in 0..9 {
                    let v_cx = f32x4_splat(CXF[k]);
                    let v_cy = f32x4_splat(CYF[k]);
                    let v_w = f32x4_splat(WEIGHTS[k]);

                    let cu = f32x4_add(f32x4_mul(v_cx, ux), f32x4_mul(v_cy, uy));
                    let poly = f32x4_add(
                        base,
                        f32x4_add(
                            f32x4_mul(v_three, cu),
                            f32x4_mul(v_four_half, f32x4_mul(cu, cu)),
                        ),
                    );
                    let feq = f32x4_mul(f32x4_mul(v_w, rho), poly);
                    let f_coll = f32x4_sub(pops[k], f32x4_mul(v_omega, f32x4_sub(pops[k], feq)));
                    v128_store(self.f_post[k].as_mut_ptr().add(i) as *mut v128, f_coll);
                }
            }
        }
    }

    /// Pull-streaming + Bouzidi interpolated curved-boundary bounce-back + channel BCs.
    pub fn stream_and_bouzidi(&mut self, mesh: &BoundaryMesh) -> (f32, f32) {
        // 1. Interior pull-streaming
        for k in 0..9 {
            let cx = CX[k];
            let cy = CY[k];
            for y in 0..NY {
                let sy = y as i32 - cy;
                let row = y * NX;
                for x in 0..NX {
                    let sx = x as i32 - cx;
                    if sx >= 0 && sx < NX as i32 && sy >= 0 && sy < NY as i32 {
                        self.f[k][row + x] = self.f_post[k][sy as usize * NX + sx as usize];
                    } else {
                        self.f[k][row + x] = self.f_post[k][row + x];
                    }
                }
            }
        }

        // 2. Top & bottom no-slip wall bounce-back
        for x in 0..NX {
            let bot = x;
            let top = (NY - 1) * NX + x;
            for k in 1..9 {
                let ok = OPP[k];
                self.f[k][bot] = self.f_post[ok][bot];
                self.f[k][top] = self.f_post[ok][top];
            }
        }

        // 3. Zou-He velocity inlet at x = 0 & convective zero-gradient outlet at x = NX - 1
        for y in 1..(NY - 1) {
            let idx_in = y * NX;
            let yn = (y as f32) / ((NY - 1) as f32);
            let ux = self.u_in * (4.0 * yn * (1.0 - yn));
            let rho_in = (self.f[0][idx_in]
                + self.f[2][idx_in]
                + self.f[4][idx_in]
                + 2.0 * (self.f[3][idx_in] + self.f[6][idx_in] + self.f[7][idx_in]))
                / (1.0 - ux);
            self.f[1][idx_in] = self.f[3][idx_in] + (2.0 / 3.0) * rho_in * ux;
            self.f[5][idx_in] = self.f[7][idx_in]
                - 0.5 * (self.f[2][idx_in] - self.f[4][idx_in])
                + (1.0 / 6.0) * rho_in * ux;
            self.f[8][idx_in] = self.f[6][idx_in]
                + 0.5 * (self.f[2][idx_in] - self.f[4][idx_in])
                + (1.0 / 6.0) * rho_in * ux;

            let idx_out = y * NX + (NX - 1);
            let idx_prev = y * NX + (NX - 2);
            self.f[3][idx_out] = self.f[3][idx_prev];
            self.f[6][idx_out] = self.f[6][idx_prev];
            self.f[7][idx_out] = self.f[7][idx_prev];
        }

        // 4. Bouzidi et al. (2001) linear-interpolated curved boundary bounce-back + momentum exchange
        let mut drag = 0.0_f32;
        let mut lift = 0.0_f32;
        for link in &mesh.links {
            let f_idx = link.fluid_idx as usize;
            let b_idx = link.back_idx as usize;
            let k = link.dir as usize;
            let ok = link.opp as usize;
            let q = link.q;

            let f_star_k = self.f_post[k][f_idx];
            let bounced = if q < 0.5 {
                let f_star_back = self.f_post[k][b_idx];
                2.0 * q * f_star_k + (1.0 - 2.0 * q) * f_star_back
            } else {
                let inv_2q = 0.5 / q;
                inv_2q * f_star_k + (1.0 - inv_2q) * self.f_post[ok][f_idx]
            };

            self.f[ok][f_idx] = bounced;
            // Momentum transferred to solid wall: c_k * (f*_k + f_opp)
            let mom = f_star_k + bounced;
            drag += CXF[k] * mom;
            lift += CYF[k] * mom;
        }

        (drag, lift)
    }
}
