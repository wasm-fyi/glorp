use crate::features::{FRAME_H, FRAME_W};
use crate::ransac_motion::{pose_to_homography, Motion2D};
use libm::{exp, fabs, log};
use nalgebra::{Matrix3, SMatrix, SVector};

pub const NUM_FRAMES: usize = 16;

#[derive(Clone, Copy, Default)]
pub struct PoseState {
    pub x: f64,
    pub y: f64,
    pub theta: f64,
    pub log_s: f64,
}

/// Forward Kalman filter + Rauch-Tung-Striebel (RTS) backward smoother
/// over the 8D constant-velocity state [x, y, theta, log_s, vx, vy, vtheta, vlog_s].
pub fn kalman_rts_smooth_trajectory(
    deltas: &[Motion2D; NUM_FRAMES],
    raw_traj: &mut [PoseState; NUM_FRAMES],
    smooth_traj: &mut [PoseState; NUM_FRAMES],
) {
    // Accumulate raw trajectory from inter-frame motions
    raw_traj[0] = PoseState::default();
    for t in 1..NUM_FRAMES {
        raw_traj[t] = PoseState {
            x: raw_traj[t - 1].x + deltas[t].dx,
            y: raw_traj[t - 1].y + deltas[t].dy,
            theta: raw_traj[t - 1].theta + deltas[t].dtheta,
            log_s: raw_traj[t - 1].log_s + log(deltas[t].dscale.max(1e-4)),
        };
    }

    type Mat8 = SMatrix<f64, 8, 8>;
    type Vec8 = SVector<f64, 8>;
    type Mat4x8 = SMatrix<f64, 4, 8>;
    type Mat4 = SMatrix<f64, 4, 4>;
    type Vec4 = SVector<f64, 4>;

    // Constant-velocity transition matrix F
    let mut f = Mat8::identity();
    for i in 0..4 {
        f[(i, i + 4)] = 1.0;
    }

    // Observation matrix H (observes position/angle/scale)
    let mut h = Mat4x8::zeros();
    for i in 0..4 {
        h[(i, i)] = 1.0;
    }

    // Process noise Q (smooth underlying camera path)
    let mut q = Mat8::zeros();
    for i in 0..4 {
        let pos_q = if i == 2 { 1e-5 } else if i == 3 { 2e-6 } else { 0.04 };
        let vel_q = if i == 2 { 2e-5 } else if i == 3 { 4e-6 } else { 0.06 };
        q[(i, i)] = pos_q;
        q[(i + 4, i + 4)] = vel_q;
    }

    // Measurement noise R (high-frequency handheld tremor)
    let mut r = Mat4::zeros();
    r[(0, 0)] = 2.5;
    r[(1, 1)] = 2.5;
    r[(2, 2)] = 0.008;
    r[(3, 3)] = 0.002;

    let mut x_filt = [Vec8::zeros(); NUM_FRAMES];
    let mut p_filt = [Mat8::zeros(); NUM_FRAMES];
    let mut x_pred = [Vec8::zeros(); NUM_FRAMES];
    let mut p_pred = [Mat8::zeros(); NUM_FRAMES];

    x_filt[0] = Vec8::zeros();
    p_filt[0] = Mat8::identity() * 0.5;

    for t in 1..NUM_FRAMES {
        let xp = f * x_filt[t - 1];
        let pp = f * p_filt[t - 1] * f.transpose() + q;
        x_pred[t] = xp;
        p_pred[t] = pp;

        let z = Vec4::new(
            raw_traj[t].x,
            raw_traj[t].y,
            raw_traj[t].theta,
            raw_traj[t].log_s,
        );
        let y_inn = z - h * xp;
        let s_inn = h * pp * h.transpose() + r;
        let s_inv = s_inn.try_inverse().unwrap_or_else(Mat4::identity);
        let k = pp * h.transpose() * s_inv;

        x_filt[t] = xp + k * y_inn;
        p_filt[t] = (Mat8::identity() - k * h) * pp;
    }

    // Rauch-Tung-Striebel backward smoothing pass
    let mut x_smooth = x_filt;
    for t in (0..(NUM_FRAMES - 1)).rev() {
        let p_inv = p_pred[t + 1].try_inverse().unwrap_or_else(Mat8::identity);
        let c_gain = p_filt[t] * f.transpose() * p_inv;
        x_smooth[t] = x_filt[t] + c_gain * (x_smooth[t + 1] - x_pred[t + 1]);
    }

    for t in 0..NUM_FRAMES {
        smooth_traj[t] = PoseState {
            x: x_smooth[t][0],
            y: x_smooth[t][1],
            theta: x_smooth[t][2],
            log_s: x_smooth[t][3],
        };
    }
}

/// Solves crop-constrained homographies:
/// First computes delta stabilization homography `H_corr = H_smooth * H_raw^{-1}`,
/// then solves the minimum global zoom factor `crop_zoom >= 1.0` around frame center
/// so all four frame corners stay within a safe border margin (no black borders).
pub fn solve_crop_constrained_transforms(
    raw_traj: &[PoseState; NUM_FRAMES],
    smooth_traj: &[PoseState; NUM_FRAMES],
    out_warps: &mut [Matrix3<f64>; NUM_FRAMES],
) -> f64 {
    let cx = (FRAME_W as f64) * 0.5;
    let cy = (FRAME_H as f64) * 0.5;

    let mut max_req_zoom = 1.02f64;
    let mut corr_mats = [Matrix3::<f64>::identity(); NUM_FRAMES];

    for t in 0..NUM_FRAMES {
        let dx = smooth_traj[t].x - raw_traj[t].x;
        let dy = smooth_traj[t].y - raw_traj[t].y;
        let dth = smooth_traj[t].theta - raw_traj[t].theta;
        let ds = exp(smooth_traj[t].log_s - raw_traj[t].log_s);

        let h_corr = pose_to_homography(dx, dy, dth, ds);
        corr_mats[t] = h_corr;

        // Evaluate inverse-mapped corners of the output frame inside source coordinates
        let h_inv = h_corr.try_inverse().unwrap_or_else(Matrix3::identity);
        let corners = [
            (0.0, 0.0),
            ((FRAME_W - 1) as f64, 0.0),
            (0.0, (FRAME_H - 1) as f64),
            ((FRAME_W - 1) as f64, (FRAME_H - 1) as f64),
        ];
        for &(ux, uy) in &corners {
            let sx = h_inv[(0, 0)] * ux + h_inv[(0, 1)] * uy + h_inv[(0, 2)];
            let sy = h_inv[(1, 0)] * ux + h_inv[(1, 1)] * uy + h_inv[(1, 2)];
            let rx = fabs(sx - cx) / cx;
            let ry = fabs(sy - cy) / cy;
            if rx > max_req_zoom {
                max_req_zoom = rx;
            }
            if ry > max_req_zoom {
                max_req_zoom = ry;
            }
        }
    }

    let crop_zoom = max_req_zoom.min(1.28);
    let inv_zoom = 1.0 / crop_zoom;
    let zoom_in = pose_to_homography(0.0, 0.0, 0.0, inv_zoom);

    for t in 0..NUM_FRAMES {
        // Output-to-input inverse homography including crop-zoom safety
        let fwd = corr_mats[t] * pose_to_homography(0.0, 0.0, 0.0, crop_zoom);
        let _ = zoom_in;
        out_warps[t] = fwd.try_inverse().unwrap_or_else(Matrix3::identity);
    }

    crop_zoom
}
