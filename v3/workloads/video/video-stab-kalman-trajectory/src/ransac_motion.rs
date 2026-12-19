use crate::features::{FeaturePair, FRAME_H, FRAME_W, MAX_FEATURES};
use libm::{atan2, cos, fabs, hypot, sin, sqrt};
use nalgebra::{Matrix3, Matrix4, Vector4};

#[derive(Clone, Copy, Default)]
pub struct Motion2D {
    pub dx: f64,
    pub dy: f64,
    pub dtheta: f64,
    pub dscale: f64,
    pub inliers: usize,
}

/// Fits a similarity transform (tx, ty, a = s*cos(th)-1, b = s*sin(th))
/// centered around frame midpoint (cx, cy) using nalgebra 4x4 linear least squares.
fn fit_similarity_ls(
    pairs: &[FeaturePair; MAX_FEATURES],
    indices: &[usize],
    weights: &[f64],
) -> Option<[f64; 4]> {
    let cx = (FRAME_W as f64) * 0.5;
    let cy = (FRAME_H as f64) * 0.5;

    let mut ata = Matrix4::<f64>::zeros();
    let mut atb = Vector4::<f64>::zeros();

    for (&idx, &w) in indices.iter().zip(weights.iter()) {
        let p = pairs[idx];
        let x0 = p.x0 - cx;
        let y0 = p.y0 - cy;
        let dx = p.x1 - p.x0;
        let dy = p.y1 - p.y0;

        // Row 1: [1, 0, x0, -y0] * [tx, ty, a, b]^T = dx
        // Row 2: [0, 1, y0,  x0] * [tx, ty, a, b]^T = dy
        let r1 = Vector4::new(1.0, 0.0, x0, -y0);
        let r2 = Vector4::new(0.0, 1.0, y0, x0);

        ata += w * (r1 * r1.transpose() + r2 * r2.transpose());
        atb += w * (r1 * dx + r2 * dy);
    }

    let sol = ata.lu().solve(&atb)?;
    Some([sol[0], sol[1], sol[2], sol[3]])
}

/// Deterministic RANSAC + IRLS refinement for inter-frame SE(2)+scale motion.
/// Rejects foreground moving-object outliers.
pub fn estimate_interframe_motion(
    pairs: &[FeaturePair; MAX_FEATURES],
    n_pairs: usize,
) -> Motion2D {
    if n_pairs < 3 {
        return Motion2D {
            dscale: 1.0,
            ..Default::default()
        };
    }

    let cx = (FRAME_W as f64) * 0.5;
    let cy = (FRAME_H as f64) * 0.5;
    let mut best_inliers = 0usize;
    let mut best_err = 1e18f64;
    let mut best_params = [0.0f64; 4];

    // Deterministic stratified 2-point RANSAC hypotheses
    let step = (n_pairs / 6).max(1);
    for i in (0..n_pairs).step_by(step) {
        for j in ((i + 1)..n_pairs).step_by(step) {
            let idxs = [i, j];
            let ws = [1.0, 1.0];
            if let Some(params) = fit_similarity_ls(pairs, &idxs, &ws) {
                let mut inliers = 0usize;
                let mut err_sum = 0.0f64;
                for k in 0..n_pairs {
                    let p = pairs[k];
                    let x0 = p.x0 - cx;
                    let y0 = p.y0 - cy;
                    let px = params[0] + params[2] * x0 - params[3] * y0;
                    let py = params[1] + params[3] * x0 + params[2] * y0;
                    let ex = px - (p.x1 - p.x0);
                    let ey = py - (p.y1 - p.y0);
                    let d = sqrt(ex * ex + ey * ey);
                    if d < 0.75 {
                        inliers += 1;
                        err_sum += d * d;
                    }
                }
                if inliers > best_inliers || (inliers == best_inliers && err_sum < best_err) {
                    best_inliers = inliers;
                    best_err = err_sum;
                    best_params = params;
                }
            }
        }
    }

    // Refine with IRLS over all inliers
    let mut inlier_idx = [0usize; MAX_FEATURES];
    let mut inlier_w = [1.0f64; MAX_FEATURES];
    let mut m = 0usize;
    for k in 0..n_pairs {
        let p = pairs[k];
        let x0 = p.x0 - cx;
        let y0 = p.y0 - cy;
        let px = best_params[0] + best_params[2] * x0 - best_params[3] * y0;
        let py = best_params[1] + best_params[3] * x0 + params_b(&best_params) * y0;
        let ex = px - (p.x1 - p.x0);
        let ey = py - (p.y1 - p.y0);
        let d = hypot(ex, ey);
        if d < 0.90 {
            inlier_idx[m] = k;
            inlier_w[m] = 1.0 / (0.1 + d);
            m += 1;
        }
    }

    if m >= 3 {
        if let Some(refined) = fit_similarity_ls(pairs, &inlier_idx[..m], &inlier_w[..m]) {
            best_params = refined;
        }
    }

    let a1 = 1.0 + best_params[2];
    let b = best_params[3];
    let dscale = hypot(a1, b);
    let dtheta = atan2(b, a1);
    let mut dx = best_params[0];
    let mut dy = best_params[1];
    if fabs(dx) > 15.0 {
        dx = 0.0;
    }
    if fabs(dy) > 15.0 {
        dy = 0.0;
    }

    Motion2D {
        dx,
        dy,
        dtheta,
        dscale: if dscale < 0.85 || dscale > 1.15 { 1.0 } else { dscale },
        inliers: m.max(best_inliers),
    }
}

#[inline]
fn params_b(p: &[f64; 4]) -> f64 {
    p[3]
}

/// Converts a 4-DOF pose delta (dx, dy, dtheta, scale) around frame center into a 3x3 homography matrix.
pub fn pose_to_homography(dx: f64, dy: f64, dtheta: f64, scale: f64) -> Matrix3<f64> {
    let cx = (FRAME_W as f64) * 0.5;
    let cy = (FRAME_H as f64) * 0.5;
    let c = scale * cos(dtheta);
    let s = scale * sin(dtheta);

    let to_center = Matrix3::new(1.0, 0.0, -cx, 0.0, 1.0, -cy, 0.0, 0.0, 1.0);
    let rot_scale = Matrix3::new(c, -s, dx, s, c, dy, 0.0, 0.0, 1.0);
    let from_center = Matrix3::new(1.0, 0.0, cx, 0.0, 1.0, cy, 0.0, 0.0, 1.0);

    from_center * rot_scale * to_center
}
