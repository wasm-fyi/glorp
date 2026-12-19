use nalgebra::{RowVector3, RowVector4, SMatrix, SVector};

pub const PREVIEW_LEN: usize = 320; // 1.60 s at dt = 0.005 s (~3 footsteps lookahead)

pub type Mat3 = SMatrix<f64, 3, 3>;
pub type Vec3 = SVector<f64, 3>;
pub type Mat4 = SMatrix<f64, 4, 4>;
pub type Vec4 = SVector<f64, 4>;

pub struct LipmPreviewController {
    pub a: Mat3,
    pub b: Vec3,
    pub c: RowVector3<f64>,
    pub ks: f64,
    pub kx: RowVector3<f64>,
    pub gp: [f64; PREVIEW_LEN],
    pub dare_residual: f64,
}

impl LipmPreviewController {
    pub fn solve(dt: f64, z_c: f64, g: f64, q_e: f64, r_u: f64) -> Option<Self> {
        let dt2 = dt * dt;
        let dt3 = dt2 * dt;

        let mut a = Mat3::identity();
        a[(0, 1)] = dt;
        a[(0, 2)] = 0.5 * dt2;
        a[(1, 2)] = dt;

        let b = Vec3::new(dt3 / 6.0, 0.5 * dt2, dt);
        let c = RowVector3::new(1.0, 0.0, -z_c / g);

        // Augmented incremental system:
        // X_{k+1} = A_aug X_k + B_aug du_k - I_aug dp_{k+1}
        let ca = c * a;
        let cb = (c * b)[0];

        let mut a_aug = Mat4::zeros();
        a_aug[(0, 0)] = 1.0;
        a_aug[(0, 1)] = ca[0];
        a_aug[(0, 2)] = ca[1];
        a_aug[(0, 3)] = ca[2];
        for r in 0..3 {
            for col in 0..3 {
                a_aug[(r + 1, col + 1)] = a[(r, col)];
            }
        }

        let b_aug = Vec4::new(cb, b[0], b[1], b[2]);
        let i_aug = Vec4::new(1.0, 0.0, 0.0, 0.0);

        let mut q_aug = Mat4::zeros();
        q_aug[(0, 0)] = q_e;

        // Solve 4x4 Discrete Algebraic Riccati Equation via fixed-point iteration
        let mut p = q_aug;
        let mut residual = 1.0;
        for _ in 0..2500 {
            let pb = p * b_aug;
            let denom = r_u + b_aug.dot(&pb);
            let pa = p * a_aug;
            let bt_pa = b_aug.transpose() * pa;
            let p_next = q_aug + a_aug.transpose() * pa - (pb * bt_pa) / denom;
            let p_sym = 0.5 * (p_next + p_next.transpose());

            let mut max_diff = 0.0;
            for idx in 0..16 {
                let d = libm::fabs(p_sym[idx] - p[idx]);
                if d > max_diff {
                    max_diff = d;
                }
            }
            p = p_sym;
            residual = max_diff;
            if residual < 1e-12 {
                break;
            }
        }

        if residual > 1e-8 {
            return None;
        }

        let inv_denom = 1.0 / (r_u + (b_aug.transpose() * p * b_aug)[0]);
        let k_aug: RowVector4<f64> = inv_denom * (b_aug.transpose() * p * a_aug);
        let ks = k_aug[0];
        let kx = RowVector3::new(k_aug[1], k_aug[2], k_aug[3]);

        let a_c = a_aug - b_aug * k_aug;
        let a_c_t = a_c.transpose();

        let mut gp = [0.0; PREVIEW_LEN];
        let mut x_p = p * i_aug;
        for j in 0..PREVIEW_LEN {
            gp[j] = inv_denom * b_aug.dot(&x_p);
            x_p = a_c_t * x_p;
        }

        Some(Self {
            a,
            b,
            c,
            ks,
            kx,
            gp,
            dare_residual: residual,
        })
    }
}

pub struct PreviewAxisState {
    pub x: Vec3,
    pub x_prev: Vec3,
    pub u: f64,
}

impl PreviewAxisState {
    pub fn new(pos0: f64) -> Self {
        let x = Vec3::new(pos0, 0.0, 0.0);
        Self {
            x,
            x_prev: x,
            u: 0.0,
        }
    }

    pub fn step(&mut self, ctrl: &LipmPreviewController, p_ref_window: &[f64]) -> f64 {
        let zmp = (ctrl.c * self.x)[0];
        let err = zmp - p_ref_window[0];
        let dx = self.x - self.x_prev;

        let mut preview_sum = 0.0;
        for j in 0..PREVIEW_LEN {
            let dp = p_ref_window[j + 1] - p_ref_window[j];
            preview_sum += ctrl.gp[j] * dp;
        }

        let du = -ctrl.ks * err - (ctrl.kx * dx)[0] + preview_sum;
        self.u += du;
        self.x_prev = self.x;
        self.x = ctrl.a * self.x + ctrl.b * self.u;
        (ctrl.c * self.x)[0]
    }
}
