use nalgebra::{Matrix3, Vector3, Vector6};

/// Rigid-body pose in SE(3): transforms points from world to camera/frame via `R * p + t`.
#[derive(Clone, Copy, Debug)]
pub struct Se3 {
    pub rot: Matrix3<f64>,
    pub trans: Vector3<f64>,
}

#[inline]
pub fn hat3(w: &Vector3<f64>) -> Matrix3<f64> {
    Matrix3::new(
        0.0, -w.z, w.y,
        w.z, 0.0, -w.x,
        -w.y, w.x, 0.0,
    )
}

#[inline]
pub fn exp_so3(w: &Vector3<f64>) -> Matrix3<f64> {
    let theta2 = w.norm_squared();
    let wx = hat3(w);
    let wx2 = wx * wx;
    if theta2 < 1e-10 {
        Matrix3::identity() + wx + 0.5 * wx2
    } else {
        let theta = theta2.sqrt();
        let a = theta.sin() / theta;
        let b = (1.0 - theta.cos()) / theta2;
        Matrix3::identity() + a * wx + b * wx2
    }
}

#[inline]
pub fn log_so3(r: &Matrix3<f64>) -> Vector3<f64> {
    let tr = (r[(0, 0)] + r[(1, 1)] + r[(2, 2)] - 1.0) * 0.5;
    let cos_t = tr.clamp(-1.0, 1.0);
    let theta = cos_t.acos();
    let v = Vector3::new(
        r[(2, 1)] - r[(1, 2)],
        r[(0, 2)] - r[(2, 0)],
        r[(1, 0)] - r[(0, 1)],
    );
    if theta < 1e-6 {
        0.5 * v
    } else {
        let s = theta.sin();
        if s.abs() < 1e-8 {
            0.5 * v
        } else {
            (0.5 * theta / s) * v
        }
    }
}

/// Left Jacobian V(w) for SE(3) exponential map
#[inline]
fn left_jac_so3(w: &Vector3<f64>) -> Matrix3<f64> {
    let theta2 = w.norm_squared();
    let wx = hat3(w);
    let wx2 = wx * wx;
    if theta2 < 1e-10 {
        Matrix3::identity() + 0.5 * wx + (1.0 / 6.0) * wx2
    } else {
        let theta = theta2.sqrt();
        let a = (1.0 - theta.cos()) / theta2;
        let b = (theta - theta.sin()) / (theta2 * theta);
        Matrix3::identity() + a * wx + b * wx2
    }
}

/// Inverse left Jacobian V(w)^{-1} for SE(3) logarithm map
#[inline]
fn left_jac_inv_so3(w: &Vector3<f64>) -> Matrix3<f64> {
    let theta2 = w.norm_squared();
    let wx = hat3(w);
    let wx2 = wx * wx;
    if theta2 < 1e-8 {
        Matrix3::identity() - 0.5 * wx + (1.0 / 12.0) * wx2
    } else {
        let theta = theta2.sqrt();
        let half_t = 0.5 * theta;
        let cot_half = half_t.cos() / half_t.sin();
        let coeff = (1.0 - half_t * cot_half) / theta2;
        Matrix3::identity() - 0.5 * wx + coeff * wx2
    }
}

impl Se3 {
    #[allow(dead_code)]
    #[inline]
    pub fn identity() -> Self {
        Self {
            rot: Matrix3::identity(),
            trans: Vector3::zeros(),
        }
    }

    /// Twist ordering: xi = [omega (3), upsilon (3)] (rotation first, translation second)
    #[inline]
    pub fn exp(xi: &Vector6<f64>) -> Self {
        let w = Vector3::new(xi[0], xi[1], xi[2]);
        let u = Vector3::new(xi[3], xi[4], xi[5]);
        let rot = exp_so3(&w);
        let v = left_jac_so3(&w);
        let trans = v * u;
        Self { rot, trans }
    }

    #[inline]
    pub fn log(&self) -> Vector6<f64> {
        let w = log_so3(&self.rot);
        let v_inv = left_jac_inv_so3(&w);
        let u = v_inv * self.trans;
        Vector6::new(w.x, w.y, w.z, u.x, u.y, u.z)
    }

    #[inline]
    pub fn compose(&self, rhs: &Se3) -> Self {
        Self {
            rot: self.rot * rhs.rot,
            trans: self.rot * rhs.trans + self.trans,
        }
    }

    #[inline]
    pub fn inverse(&self) -> Self {
        let rt = self.rot.transpose();
        Self {
            rot: rt,
            trans: -(rt * self.trans),
        }
    }

    #[inline]
    pub fn transform_point(&self, p: &Vector3<f64>) -> Vector3<f64> {
        self.rot * p + self.trans
    }

    /// Right-perturbation manifold retraction: T <- exp(delta) * T (left-perturbation matches J_cam)
    #[inline]
    pub fn retract_left(&self, delta: &Vector6<f64>) -> Self {
        Self::exp(delta).compose(self)
    }

    /// Re-orthonormalize rotation matrix via polar projection to prevent drift
    pub fn orthonormalize(&mut self) {
        let c0 = self.rot.column(0).normalize();
        let c1_raw = self.rot.column(1) - c0 * c0.dot(&self.rot.column(1));
        let c1 = c1_raw.normalize();
        let c2 = c0.cross(&c1);
        self.rot.set_column(0, &c0);
        self.rot.set_column(1, &c1);
        self.rot.set_column(2, &c2);
    }
}
