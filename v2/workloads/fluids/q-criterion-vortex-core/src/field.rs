use core::arch::wasm32::*;
use glam::{Mat3, Vec3};

pub const NX: usize = 24;
pub const NY: usize = 24;
pub const NZ: usize = 24;
pub const NCELLS: usize = NX * NY * NZ;

pub struct FlowField {
    pub u: [f32; NCELLS],
    pub v: [f32; NCELLS],
    pub w: [f32; NCELLS],
    pub q_field: [f32; NCELLS],
    pub l2_field: [f32; NCELLS],
    pub class_mask: [i8; NCELLS],
}

impl FlowField {
    pub const fn new() -> Self {
        Self {
            u: [0.0; NCELLS],
            v: [0.0; NCELLS],
            w: [0.0; NCELLS],
            q_field: [0.0; NCELLS],
            l2_field: [0.0; NCELLS],
            class_mask: [0; NCELLS],
        }
    }

    #[inline]
    pub fn idx(x: usize, y: usize, z: usize) -> usize {
        (z * NY + y) * NX + x
    }

    /// Generates a 3D Taylor-Green vortex lattice superimposed with a Burgers-like
    /// trailing wingtip vortex wake tube along X.
    pub fn generate_wake_field(&mut self, re_scale: f32, swirl: f32) {
        let domain = core::f32::consts::TAU;
        let inv_n = 1.0 / (NX as f32);

        for z in 0..NZ {
            let pz = (z as f32) * inv_n * domain;
            let sz = libm::sinf(pz);
            let cz = libm::cosf(pz);
            let dz_tube = (z as f32) - 11.5;

            for y in 0..NY {
                let py = (y as f32) * inv_n * domain;
                let sy = libm::sinf(py);
                let cy = libm::cosf(py);
                let dy_tube = (y as f32) - 11.5;
                let r2 = dy_tube * dy_tube + dz_tube * dz_tube + 0.75;
                let core = 1.0 - libm::expf(-r2 / 14.0);
                let azim = swirl * core / r2;

                for x in 0..NX {
                    let px = (x as f32) * inv_n * domain;
                    let sx = libm::sinf(px);
                    let cx = libm::cosf(px);

                    // Taylor-Green 3D vortex + axial wake shear + Lamb-Oseen vortex tube
                    let u_tg = re_scale * sx * cy * cz;
                    let v_tg = -re_scale * cx * sy * cz;
                    let w_tg = 0.35 * re_scale * libm::sinf(2.0 * px) * libm::cosf(2.0 * py) * sz;

                    // Trailing vortex tube swirling in (y, z) plane with axial jet deficit
                    let u_wake = 1.2 - 0.65 * libm::expf(-r2 / 18.0) * (1.0 + 0.15 * sx);
                    let v_wake = -azim * dz_tube;
                    let w_wake = azim * dy_tube;

                    let idx = Self::idx(x, y, z);
                    self.u[idx] = u_tg + u_wake;
                    self.v[idx] = v_tg + v_wake;
                    self.w[idx] = w_tg + w_wake;
                }
            }
        }
    }

    /// SIMD128 pass computing fast central-difference Hunt Q-criterion across 4 X-cells at once
    /// and storing into `q_field`.
    #[target_feature(enable = "simd128")]
    pub unsafe fn compute_q_simd(&mut self, inv_2h: f32) {
        let scale = f32x4_splat(inv_2h);
        let half = f32x4_splat(0.5);
        let two = f32x4_splat(2.0);
        let stride_y = NX;
        let stride_z = NX * NY;

        for z in 1..(NZ - 1) {
            for y in 1..(NY - 1) {
                let row = (z * NY + y) * NX;
                let mut x = 1;
                while x + 4 <= NX - 1 {
                    let i = row + x;

                    let ux = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.u.as_ptr().add(i + 1) as *const v128),
                            v128_load(self.u.as_ptr().add(i - 1) as *const v128),
                        ),
                        scale,
                    );
                    let vx = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.v.as_ptr().add(i + 1) as *const v128),
                            v128_load(self.v.as_ptr().add(i - 1) as *const v128),
                        ),
                        scale,
                    );
                    let wx = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.w.as_ptr().add(i + 1) as *const v128),
                            v128_load(self.w.as_ptr().add(i - 1) as *const v128),
                        ),
                        scale,
                    );

                    let uy = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.u.as_ptr().add(i + stride_y) as *const v128),
                            v128_load(self.u.as_ptr().add(i - stride_y) as *const v128),
                        ),
                        scale,
                    );
                    let vy = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.v.as_ptr().add(i + stride_y) as *const v128),
                            v128_load(self.v.as_ptr().add(i - stride_y) as *const v128),
                        ),
                        scale,
                    );
                    let wy = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.w.as_ptr().add(i + stride_y) as *const v128),
                            v128_load(self.w.as_ptr().add(i - stride_y) as *const v128),
                        ),
                        scale,
                    );

                    let uz = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.u.as_ptr().add(i + stride_z) as *const v128),
                            v128_load(self.u.as_ptr().add(i - stride_z) as *const v128),
                        ),
                        scale,
                    );
                    let vz = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.v.as_ptr().add(i + stride_z) as *const v128),
                            v128_load(self.v.as_ptr().add(i - stride_z) as *const v128),
                        ),
                        scale,
                    );
                    let wz = f32x4_mul(
                        f32x4_sub(
                            v128_load(self.w.as_ptr().add(i + stride_z) as *const v128),
                            v128_load(self.w.as_ptr().add(i - stride_z) as *const v128),
                        ),
                        scale,
                    );

                    // Q = 0.5*(||Omega||_F^2 - ||S||_F^2) = -0.5 * Tr(J^2)
                    //   = -0.5 * (ux^2 + vy^2 + wz^2 + 2*(uy*vx + uz*wx + vz*wy))
                    let diag = f32x4_add(
                        f32x4_mul(ux, ux),
                        f32x4_add(f32x4_mul(vy, vy), f32x4_mul(wz, wz)),
                    );
                    let cross = f32x4_add(
                        f32x4_mul(uy, vx),
                        f32x4_add(f32x4_mul(uz, wx), f32x4_mul(vz, wy)),
                    );
                    let tr_j2 = f32x4_add(diag, f32x4_mul(two, cross));
                    let q = f32x4_mul(f32x4_splat(-0.5), tr_j2);
                    let _ = half;

                    v128_store(self.q_field.as_mut_ptr().add(i) as *mut v128, q);
                    x += 4;
                }
            }
        }
    }

    #[inline]
    pub fn jacobian_at(&self, x: usize, y: usize, z: usize, inv_2h: f32) -> Mat3 {
        let i = Self::idx(x, y, z);
        let sy = NX;
        let sz = NX * NY;

        let du_dx = (self.u[i + 1] - self.u[i - 1]) * inv_2h;
        let dv_dx = (self.v[i + 1] - self.v[i - 1]) * inv_2h;
        let dw_dx = (self.w[i + 1] - self.w[i - 1]) * inv_2h;

        let du_dy = (self.u[i + sy] - self.u[i - sy]) * inv_2h;
        let dv_dy = (self.v[i + sy] - self.v[i - sy]) * inv_2h;
        let dw_dy = (self.w[i + sy] - self.w[i - sy]) * inv_2h;

        let du_dz = (self.u[i + sz] - self.u[i - sz]) * inv_2h;
        let dv_dz = (self.v[i + sz] - self.v[i - sz]) * inv_2h;
        let dw_dz = (self.w[i + sz] - self.w[i - sz]) * inv_2h;

        Mat3::from_cols(
            Vec3::new(du_dx, dv_dx, dw_dx),
            Vec3::new(du_dy, dv_dy, dw_dy),
            Vec3::new(du_dz, dv_dz, dw_dz),
        )
    }
}
