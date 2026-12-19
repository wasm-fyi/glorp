use nalgebra::{Matrix3, Matrix5, Vector3};

#[link(wasm_import_module = "env")]
extern "C" {
    fn iekf_sinc_series_tail(theta2: f64) -> f64;
}

#[derive(Clone, Copy, Debug)]
pub struct Se23 {
    pub r: Matrix3<f64>,
    pub v: Vector3<f64>,
    pub p: Vector3<f64>,
}

#[allow(dead_code)]
impl Se23 {
    pub fn identity() -> Self {
        Self {
            r: Matrix3::identity(),
            v: Vector3::zeros(),
            p: Vector3::zeros(),
        }
    }

    pub fn mul(&self, rhs: &Self) -> Self {
        Self {
            r: self.r * rhs.r,
            v: self.r * rhs.v + self.v,
            p: self.r * rhs.p + self.p,
        }
    }

    pub fn inverse(&self) -> Self {
        let rt = self.r.transpose();
        Self {
            r: rt,
            v: -rt * self.v,
            p: -rt * self.p,
        }
    }

    pub fn to_matrix5(&self) -> Matrix5<f64> {
        let mut m = Matrix5::identity();
        m.fixed_view_mut::<3, 3>(0, 0).copy_from(&self.r);
        m.fixed_view_mut::<3, 1>(0, 3).copy_from(&self.v);
        m.fixed_view_mut::<3, 1>(0, 4).copy_from(&self.p);
        m
    }
}

#[inline]
pub fn skew(w: &Vector3<f64>) -> Matrix3<f64> {
    Matrix3::new(
        0.0, -w.z, w.y,
        w.z, 0.0, -w.x,
        -w.y, w.x, 0.0,
    )
}

pub fn so3_exp(phi: &Vector3<f64>) -> Matrix3<f64> {
    let theta2 = phi.norm_squared();
    let k = skew(phi);
    let k2 = k * k;
    let (a, b) = if theta2 < 1e-8 {
        let a = unsafe { iekf_sinc_series_tail(theta2) };
        let b = 0.5 - theta2 / 24.0 + theta2 * theta2 / 720.0;
        (a, b)
    } else {
        let theta = libm::sqrt(theta2);
        let a = libm::sin(theta) / theta;
        let b = (1.0 - libm::cos(theta)) / theta2;
        (a, b)
    };
    Matrix3::identity() + k * a + k2 * b
}

pub fn so3_left_jacobian(phi: &Vector3<f64>) -> Matrix3<f64> {
    let theta2 = phi.norm_squared();
    let k = skew(phi);
    let k2 = k * k;
    let (b, c) = if theta2 < 1e-8 {
        (
            0.5 - theta2 / 24.0 + theta2 * theta2 / 720.0,
            1.0 / 6.0 - theta2 / 120.0 + theta2 * theta2 / 5040.0,
        )
    } else {
        let theta = libm::sqrt(theta2);
        let b = (1.0 - libm::cos(theta)) / theta2;
        let c = (theta - libm::sin(theta)) / (theta2 * theta);
        (b, c)
    };
    Matrix3::identity() + k * b + k2 * c
}

pub fn so3_log(r: &Matrix3<f64>) -> Vector3<f64> {
    let tr = r.trace();
    let cos_theta = ((tr - 1.0) * 0.5).clamp(-1.0, 1.0);
    let theta = libm::acos(cos_theta);
    let vee = Vector3::new(r[(2, 1)] - r[(1, 2)], r[(0, 2)] - r[(2, 0)], r[(1, 0)] - r[(0, 1)]);
    if theta < 1e-6 {
        vee * (0.5 + theta * theta / 12.0)
    } else {
        let factor = theta / (2.0 * libm::sin(theta));
        vee * factor
    }
}

pub fn se23_exp(xi_phi: &Vector3<f64>, xi_v: &Vector3<f64>, xi_p: &Vector3<f64>) -> Se23 {
    let r = so3_exp(xi_phi);
    let jl = so3_left_jacobian(xi_phi);
    Se23 {
        r,
        v: jl * xi_v,
        p: jl * xi_p,
    }
}

/// Orthonormalize R in SO(3) via polar/SVD projection to prevent floating drift
pub fn project_so3(r: &Matrix3<f64>) -> Matrix3<f64> {
    let svd = r.svd(true, true);
    match (svd.u, svd.v_t) {
        (Some(u), Some(vt)) => {
            let mut rot = u * vt;
            if rot.determinant() < 0.0 {
                let mut u_fix = u;
                u_fix.column_mut(2).neg_mut();
                rot = u_fix * vt;
            }
            rot
        }
        _ => *r,
    }
}
