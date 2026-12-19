//! Multi-View Inverse-Depth Levenberg-Marquardt 3D Visual Feature Triangulation.

use nalgebra::{Matrix2, Matrix2x3, Matrix3, UnitQuaternion, Vector2, Vector3};

#[derive(Clone, Copy)]
pub struct CameraClonePose {
    pub clone_id: u32,
    pub q_gc: UnitQuaternion<f64>,
    pub p_gc: Vector3<f64>,
}

/// Triangulate a 3D world landmark observed across `m >= 3` camera clones.
/// Uses closed-form linear initial guess followed by inverse-depth LM refinement in anchor frame C_0.
pub fn triangulate_feature_track(
    poses: &[CameraClonePose],
    uvs: &[Vector2<f64>],
) -> Option<Vector3<f64>> {
    let m = poses.len();
    if m < 3 || m != uvs.len() {
        return None;
    }

    // Anchor view is first observation C_0
    let r_gc0 = poses[0].q_gc.to_rotation_matrix().into_inner();
    let p_gc0 = poses[0].p_gc;

    // Find observation with maximum baseline from C_0 for linear initialization
    let mut best_k = m - 1;
    let mut max_base2 = 0.0f64;
    for k in 1..m {
        let b2 = (poses[k].p_gc - p_gc0).norm_squared();
        if b2 > max_base2 {
            max_base2 = b2;
            best_k = k;
        }
    }
    if max_base2 < 0.04 * 0.04 {
        return None; // Insufficient translation baseline
    }

    // Linear two-view ray triangulation between view 0 and view best_k
    let r_gck = poses[best_k].q_gc.to_rotation_matrix().into_inner();
    let d0 = Vector3::new(uvs[0].x, uvs[0].y, 1.0).normalize();
    let dk_in_0 = r_gc0.transpose() * r_gck * Vector3::new(uvs[best_k].x, uvs[best_k].y, 1.0).normalize();
    let t_k_in_0 = r_gc0.transpose() * (poses[best_k].p_gc - p_gc0);

    // Solve least-squares min || s0 * d0 - sk * dk_in_0 - t_k_in_0 ||^2
    let a00 = d0.dot(&d0);
    let a01 = -d0.dot(&dk_in_0);
    let a11 = dk_in_0.dot(&dk_in_0);
    let b0 = d0.dot(&t_k_in_0);
    let b1 = -dk_in_0.dot(&t_k_in_0);
    let det = a00 * a11 - a01 * a01;
    if det.abs() < 1e-6 {
        return None; // Near-zero parallax
    }
    let s0 = (a11 * b0 - a01 * b1) / det;
    if s0 < 0.4 || s0 > 40.0 {
        return None;
    }
    let p_init_0 = d0 * s0;
    if p_init_0.z < 0.35 {
        return None;
    }

    // Inverse-depth parameterization in anchor frame C_0: x = [alpha, beta, rho] = [X/Z, Y/Z, 1/Z]
    let mut x = Vector3::new(
        p_init_0.x / p_init_0.z,
        p_init_0.y / p_init_0.z,
        1.0 / p_init_0.z,
    );

    // Precompute relative poses T_{C_i <- C_0}: p_{C_i} = R_i0 * p_{C_0} + t_i0
    let mut rel_r = Vec::with_capacity(m);
    let mut rel_t = Vec::with_capacity(m);
    for i in 0..m {
        let r_gci = poses[i].q_gc.to_rotation_matrix().into_inner();
        let r_i0 = r_gci.transpose() * r_gc0;
        let t_i0 = r_gci.transpose() * (p_gc0 - poses[i].p_gc);
        rel_r.push(r_i0);
        rel_t.push(t_i0);
    }

    let mut lambda = 1e-3f64;
    let mut prev_cost = 1e30f64;

    for _iter in 0..7 {
        let mut h = Matrix3::<f64>::zeros();
        let mut g = Vector3::<f64>::zeros();
        let mut cost = 0.0f64;

        let ray = Vector3::new(x.x, x.y, 1.0);
        let rho = x.z;

        for i in 0..m {
            // h_i = R_i0 * [alpha, beta, 1]^T + rho * t_i0
            let hi = rel_r[i] * ray + rel_t[i] * rho;
            if hi.z.abs() < 1e-4 {
                return None;
            }
            let pred = Vector2::new(hi.x / hi.z, hi.y / hi.z);
            let res = pred - uvs[i];
            let err2 = res.norm_squared();
            cost += 0.5 * err2;

            // Huber robust weight for outlier resilience during triangulation
            let err = err2.sqrt();
            let w = if err > 0.02 { 0.02 / err } else { 1.0 };

            let inv_z = 1.0 / hi.z;
            let j_proj = Matrix2x3::new(
                inv_z,
                0.0,
                -hi.x * inv_z * inv_z,
                0.0,
                inv_z,
                -hi.y * inv_z * inv_z,
            );
            let dh_dx = Matrix3::from_columns(&[
                rel_r[i].column(0).into_owned(),
                rel_r[i].column(1).into_owned(),
                rel_t[i],
            ]);
            let j_i = j_proj * dh_dx;
            h += (j_i.transpose() * j_i) * w;
            g += (j_i.transpose() * res) * w;
        }

        let h_damp = h + Matrix3::<f64>::identity() * lambda;
        let Some(chol) = h_damp.cholesky() else {
            lambda *= 10.0;
            continue;
        };
        let dx = chol.solve(&(-g));
        let x_cand = x + dx;
        if x_cand.z <= 0.015 || x_cand.z > 2.5 {
            lambda *= 5.0;
            continue;
        }

        if cost < prev_cost {
            x = x_cand;
            prev_cost = cost;
            lambda = (lambda * 0.4).max(1e-6);
            if dx.norm() < 1e-5 {
                break;
            }
        } else {
            lambda *= 5.0;
        }
    }

    // Final positive-depth & reprojection sanity check across all observing clones
    if x.z <= 0.02 || x.z > 2.0 {
        return None;
    }
    let p_c0 = Vector3::new(x.x / x.z, x.y / x.z, 1.0 / x.z);
    let p_world = r_gc0 * p_c0 + p_gc0;

    let mut max_reproj = 0.0f64;
    for i in 0..m {
        let r_gci = poses[i].q_gc.to_rotation_matrix().into_inner();
        let p_ci = r_gci.transpose() * (p_world - poses[i].p_gc);
        if p_ci.z < 0.35 || p_ci.z > 40.0 {
            return None;
        }
        let err = (Vector2::new(p_ci.x / p_ci.z, p_ci.y / p_ci.z) - uvs[i]).norm();
        if err > max_reproj {
            max_reproj = err;
        }
    }
    let _ = Matrix2::<f64>::zeros();
    if max_reproj > 0.08 {
        return None;
    }

    Some(p_world)
}
