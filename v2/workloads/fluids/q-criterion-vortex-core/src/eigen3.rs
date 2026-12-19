use glam::Mat3;

/// Computes the sorted real eigenvalues (lambda1 >= lambda2 >= lambda3)
/// of a real symmetric 3x3 matrix `m` using Cardano's trigonometric method
/// (Smith 1961 / Kopp 2008), returning `(lambda1, lambda2, lambda3)`.
#[inline]
pub fn symmetric_eigenvalues(m: Mat3) -> (f32, f32, f32) {
    let a00 = m.x_axis.x;
    let a11 = m.y_axis.y;
    let a22 = m.z_axis.z;
    let a01 = 0.5 * (m.x_axis.y + m.y_axis.x);
    let a02 = 0.5 * (m.x_axis.z + m.z_axis.x);
    let a12 = 0.5 * (m.y_axis.z + m.z_axis.y);

    let p1 = a01 * a01 + a02 * a02 + a12 * a12;
    let q = (a00 + a11 + a22) * (1.0 / 3.0);

    if p1 < 1e-14 {
        // Already diagonal
        let mut e = [a00, a11, a22];
        if e[0] < e[1] {
            e.swap(0, 1);
        }
        if e[1] < e[2] {
            e.swap(1, 2);
        }
        if e[0] < e[1] {
            e.swap(0, 1);
        }
        return (e[0], e[1], e[2]);
    }

    let d0 = a00 - q;
    let d1 = a11 - q;
    let d2 = a22 - q;
    let p2 = d0 * d0 + d1 * d1 + d2 * d2 + 2.0 * p1;
    let p = libm::sqrtf(p2 * (1.0 / 6.0));
    if p < 1e-12 {
        return (q, q, q);
    }
    let inv_p = 1.0 / p;

    // B = (1 / p) * (A - q * I)
    let b00 = d0 * inv_p;
    let b11 = d1 * inv_p;
    let b22 = d2 * inv_p;
    let b01 = a01 * inv_p;
    let b02 = a02 * inv_p;
    let b12 = a12 * inv_p;

    let det_b = b00 * (b11 * b22 - b12 * b12)
        - b01 * (b01 * b22 - b12 * b02)
        + b02 * (b01 * b12 - b11 * b02);
    let r = (0.5 * det_b).clamp(-1.0, 1.0);

    let phi = libm::acosf(r) * (1.0 / 3.0);
    let two_pi_3 = core::f32::consts::TAU * (1.0 / 3.0);

    let eig1 = q + 2.0 * p * libm::cosf(phi);
    let eig3 = q + 2.0 * p * libm::cosf(phi + two_pi_3);
    let eig2 = 3.0 * q - eig1 - eig3;

    // Sort descending: lambda1 >= lambda2 >= lambda3
    let mut e = [eig1, eig2, eig3];
    if e[0] < e[1] {
        e.swap(0, 1);
    }
    if e[1] < e[2] {
        e.swap(1, 2);
    }
    if e[0] < e[1] {
        e.swap(0, 1);
    }
    (e[0], e[1], e[2])
}

/// Evaluates Hunt's Q-criterion and Jeong-Hussain's lambda-2 from a 3x3 velocity gradient Jacobian `j`.
/// `j` columns represent derivatives w.r.t. x, y, z: `j.col(0) = du/dx`, etc.
#[inline]
pub fn q_and_lambda2(j: Mat3) -> (f32, f32, f32) {
    let jt = j.transpose();
    // Strain-rate tensor S = 0.5 * (J + J^T)
    let s = (j + jt) * 0.5;
    // Vorticity (spin) tensor Omega = 0.5 * (J - J^T)
    let omega = (j - jt) * 0.5;

    let s_frob2 = s.x_axis.length_squared() + s.y_axis.length_squared() + s.z_axis.length_squared();
    let o_frob2 =
        omega.x_axis.length_squared() + omega.y_axis.length_squared() + omega.z_axis.length_squared();
    let q = 0.5 * (o_frob2 - s_frob2);

    // S^2 + Omega^2 is symmetric because S is symmetric and Omega is antisymmetric (Omega^T = -Omega -> (Omega^2)^T = Omega^2)
    let m = s * s + omega * omega;
    let (_, lambda2, _) = symmetric_eigenvalues(m);

    // Vortex-stretching helicity/swirl proxy: |omega_vec|
    let wx = j.y_axis.z - j.z_axis.y;
    let wy = j.z_axis.x - j.x_axis.z;
    let wz = j.x_axis.y - j.y_axis.x;
    let enstrophy = 0.5 * (wx * wx + wy * wy + wz * wz);

    (q, lambda2, enstrophy)
}
