use glam::{Mat3A, Quat, Vec3, Vec3A};

#[derive(Clone, Copy)]
pub struct GyroBody {
    pub quat: Quat,
    pub omega_body: Vec3A,
    pub inertia_diag: Vec3A,
    pub rotor_bias_body: Vec3A,
    pub com_offset_body: Vec3A,
    pub mass: f32,
}

impl GyroBody {
    #[inline]
    pub fn kinetic_energy(&self) -> f32 {
        let i_w = self.inertia_diag * self.omega_body;
        0.5 * self.omega_body.dot(i_w)
    }

    #[inline]
    pub fn angular_momentum_world(&self) -> Vec3A {
        let l_body = self.inertia_diag * self.omega_body + self.rotor_bias_body;
        Vec3A::from(self.quat * Vec3::from(l_body))
    }
}

/// Builds the 3x3 skew-symmetric matrix [v]_x such that [v]_x * u = v.cross(u).
#[inline]
pub fn skew_symmetric(v: Vec3A) -> Mat3A {
    Mat3A::from_cols(
        Vec3A::new(0.0, v.z, -v.y),
        Vec3A::new(-v.z, 0.0, v.x),
        Vec3A::new(v.y, -v.x, 0.0),
    )
}

/// Solves A * x = b for 3x3 matrix A via partial-pivoting Gaussian elimination.
/// Robust even for extreme 1000:1 inertia tensor ratios.
#[inline]
pub fn solve_3x3(a: Mat3A, b: Vec3A) -> Vec3A {
    let mut m = [
        [a.x_axis.x, a.y_axis.x, a.z_axis.x, b.x],
        [a.x_axis.y, a.y_axis.y, a.z_axis.y, b.y],
        [a.x_axis.z, a.y_axis.z, a.z_axis.z, b.z],
    ];

    for col in 0..3 {
        let mut piv = col;
        let mut best = m[col][col].abs();
        for row in (col + 1)..3 {
            let v = m[row][col].abs();
            if v > best {
                best = v;
                piv = row;
            }
        }
        if piv != col {
            m.swap(col, piv);
        }
        let diag = m[col][col];
        if diag.abs() < 1e-18 {
            return Vec3A::ZERO;
        }
        let inv_diag = 1.0 / diag;
        for row in (col + 1)..3 {
            let factor = m[row][col] * inv_diag;
            for k in col..4 {
                m[row][k] -= factor * m[col][k];
            }
        }
    }

    let x2 = m[2][3] / m[2][2];
    let x1 = (m[1][3] - m[1][2] * x2) / m[1][1];
    let x0 = (m[0][3] - m[0][1] * x1 - m[0][2] * x2) / m[0][0];
    Vec3A::new(x0, x1, x2)
}
