//! MSCKF Sliding Camera-Clone Augmentation, Nullspace Feature Marginalization,
//! QR Measurement Compression, Chi-Square Gating & Joseph-Form Covariance Update.

use core::arch::wasm32::{f64x2, f64x2_extract_lane, f64x2_relaxed_madd, f64x2_splat};
use nalgebra::{DMatrix, DVector, Matrix2x3, Matrix3, Vector2, Vector3};

use crate::imu_propagator::{quat_exp, skew, ImuState};
use crate::mem64_ffi;
use crate::triangulation::{triangulate_feature_track, CameraClonePose};

pub const MAX_ACTIVE_CLONES: usize = 10;
const SIGMA_OBS: f64 = 0.0035;
const VAR_OBS: f64 = SIGMA_OBS * SIGMA_OBS;

/// 95% Chi-Square critical values indexed by DOF (1..30) for Mahalanobis outlier gating.
const CHI2_95: [f64; 31] = [
    0.0, 3.841, 5.991, 7.815, 9.488, 11.070, 12.592, 14.067, 15.507, 16.919, 18.307, 19.675,
    21.026, 22.362, 23.685, 24.996, 26.296, 27.587, 28.869, 30.144, 31.410, 32.671, 33.924,
    35.172, 36.415, 37.652, 38.885, 40.113, 41.337, 42.557, 43.773,
];

#[derive(Clone)]
pub struct FeatureTrack {
    pub landmark_id: u32,
    pub obs: Vec<(u32, Vector2<f64>)>, // (clone_id, normalized uv)
    pub last_seen_clone: u32,
}

pub struct MsckfFilter {
    pub imu: ImuState,
    pub clones: Vec<CameraClonePose>,
    pub cov: DMatrix<f64>,
    pub r_ic: Matrix3<f64>,
    pub p_ic: Vector3<f64>,
    pub next_clone_id: u32,
    pub tracks: Vec<FeatureTrack>,
    pub total_marginalized_tracks: u64,
    pub total_gated_outliers: u64,
    pub total_qr_updates: u64,
}

impl MsckfFilter {
    pub fn new(init_imu: ImuState, r_ic: Matrix3<f64>, p_ic: Vector3<f64>) -> Self {
        let mut cov = DMatrix::<f64>::zeros(15, 15);
        for k in 0..3 {
            cov[(k, k)] = 0.008 * 0.008;         // initial attitude variance
            cov[(3 + k, 3 + k)] = 0.006 * 0.006; // gyro bias variance
            cov[(6 + k, 6 + k)] = 0.025 * 0.025; // velocity variance
            cov[(9 + k, 9 + k)] = 0.025 * 0.025; // accel bias variance
            cov[(12 + k, 12 + k)] = 0.01 * 0.01; // position variance
        }

        Self {
            imu: init_imu,
            clones: Vec::with_capacity(MAX_ACTIVE_CLONES + 2),
            cov,
            r_ic,
            p_ic,
            next_clone_id: 0,
            tracks: Vec::with_capacity(160),
            total_marginalized_tracks: 0,
            total_gated_outliers: 0,
            total_qr_updates: 0,
        }
    }

    #[inline]
    pub fn state_dim(&self) -> usize {
        15 + 6 * self.clones.len()
    }

    /// Augment sliding-window state & covariance with a new stochastic camera clone.
    pub fn augment_camera_clone(&mut self, t_sec: f64) -> u32 {
        let r_gi = self.imu.q_gi.to_rotation_matrix().into_inner();
        let r_gc = r_gi * self.r_ic;
        let q_gc = nalgebra::UnitQuaternion::from_matrix(&r_gc);
        let p_gc = self.imu.p_g + r_gi * self.p_ic;

        let cid = self.next_clone_id;
        self.next_clone_id += 1;

        // Archive clone pose into Wasm 3.0 Memory64 ring
        mem64_ffi::archive_clone(&q_gc, &p_gc, t_sec);

        let old_dim = self.cov.nrows();
        let mut j_aug = DMatrix::<f64>::zeros(6, old_dim);
        // d_theta_C = R_IC^T * d_theta_I
        j_aug.view_mut((0, 0), (3, 3)).copy_from(&self.r_ic.transpose());
        // d_p_C = -R_GI * [p_IC]_x * d_theta_I + d_p_I
        let dp_dth = -(r_gi * skew(&self.p_ic));
        j_aug.view_mut((3, 0), (3, 3)).copy_from(&dp_dth);
        j_aug.view_mut((3, 12), (3, 3)).copy_from(&Matrix3::<f64>::identity());

        let new_dim = old_dim + 6;
        let mut new_cov = DMatrix::<f64>::zeros(new_dim, new_dim);
        new_cov.view_mut((0, 0), (old_dim, old_dim)).copy_from(&self.cov);

        let p_xc = &self.cov * j_aug.transpose();
        let p_cc = &j_aug * &p_xc;
        new_cov.view_mut((0, old_dim), (old_dim, 6)).copy_from(&p_xc);
        new_cov.view_mut((old_dim, 0), (6, old_dim)).copy_from(&p_xc.transpose());
        new_cov.view_mut((old_dim, old_dim), (6, 6)).copy_from(&p_cc);

        self.cov = new_cov;
        self.clones.push(CameraClonePose {
            clone_id: cid,
            q_gc,
            p_gc,
        });
        cid
    }

    /// Update feature track table with new normalized camera observations.
    pub fn ingest_observations(&mut self, clone_id: u32, obs: &[crate::drone_sim::FeatureObs]) {
        for ob in obs {
            if let Some(tr) = self.tracks.iter_mut().find(|t| t.landmark_id == ob.landmark_id) {
                tr.obs.push((clone_id, ob.uv));
                tr.last_seen_clone = clone_id;
            } else {
                let mut v = Vec::with_capacity(12);
                v.push((clone_id, ob.uv));
                self.tracks.push(FeatureTrack {
                    landmark_id: ob.landmark_id,
                    obs: v,
                    last_seen_clone: clone_id,
                });
            }
        }
    }

    /// Marginalize lost or full-window feature tracks via Left Nullspace Projection + QR Compression + Joseph EKF update.
    pub fn process_feature_updates(&mut self, current_clone_id: u32) {
        let force_prune = self.clones.len() > MAX_ACTIVE_CLONES;
        let oldest_cid = self.clones.first().map(|c| c.clone_id).unwrap_or(0);

        let mut ready_tracks = Vec::new();
        let mut kept_tracks = Vec::with_capacity(self.tracks.len());

        for tr in self.tracks.drain(..) {
            let lost = tr.last_seen_clone < current_clone_id;
            let touches_oldest = force_prune && tr.obs.iter().any(|(c, _)| *c == oldest_cid);
            let mature = tr.obs.len() >= 7;
            if lost || touches_oldest || mature {
                if tr.obs.len() >= 3 {
                    ready_tracks.push(tr);
                }
            } else {
                kept_tracks.push(tr);
            }
        }
        self.tracks = kept_tracks;

        let dim = self.state_dim();
        let mut h_rows: Vec<DMatrix<f64>> = Vec::new();
        let mut r_vecs: Vec<DVector<f64>> = Vec::new();
        let mut total_rows = 0usize;

        for tr in &ready_tracks {
            // Map track observations to currently active clones
            let mut poses = Vec::with_capacity(tr.obs.len());
            let mut uvs = Vec::with_capacity(tr.obs.len());
            let mut clone_slots = Vec::with_capacity(tr.obs.len());

            for &(cid, uv) in &tr.obs {
                if let Some(slot) = self.clones.iter().position(|c| c.clone_id == cid) {
                    poses.push(self.clones[slot]);
                    uvs.push(uv);
                    clone_slots.push(slot);
                }
            }
            let m = poses.len();
            if m < 3 {
                continue;
            }

            let Some(p_f) = triangulate_feature_track(&poses, &uvs) else {
                continue;
            };

            // Build measurement residual r_j (2m), camera-clone Jacobian H_x (2m x dim),
            // and 3D feature Jacobian H_f (2m x 3)
            let rows = 2 * m;
            let mut r_j = DVector::<f64>::zeros(rows);
            let mut h_x = DMatrix::<f64>::zeros(rows, dim);
            let mut h_f = DMatrix::<f64>::zeros(rows, 3);

            for i in 0..m {
                let pose = &poses[i];
                let r_gc = pose.q_gc.to_rotation_matrix().into_inner();
                let r_cg = r_gc.transpose();
                let p_c = r_cg * (p_f - pose.p_gc);
                if p_c.z <= 0.25 {
                    continue;
                }
                let pred = Vector2::new(p_c.x / p_c.z, p_c.y / p_c.z);
                let res = uvs[i] - pred;
                r_j[2 * i] = res.x;
                r_j[2 * i + 1] = res.y;

                let inv_z = 1.0 / p_c.z;
                let j_proj = Matrix2x3::new(
                    inv_z,
                    0.0,
                    -p_c.x * inv_z * inv_z,
                    0.0,
                    inv_z,
                    -p_c.y * inv_z * inv_z,
                );

                let hf_i = j_proj * r_cg;
                let h_th_i = j_proj * skew(&p_c);
                let h_p_i = -hf_i;

                h_f.view_mut((2 * i, 0), (2, 3)).copy_from(&hf_i);
                let col_off = 15 + 6 * clone_slots[i];
                h_x.view_mut((2 * i, col_off), (2, 3)).copy_from(&h_th_i);
                h_x.view_mut((2 * i, col_off + 3), (2, 3)).copy_from(&h_p_i);
            }

            // Left Nullspace Projection via Householder QR:
            // H_f = Q_full * R  =>  bottom (2m - 3) rows of Q_full^T * H_f are identically 0!
            let qr_f = h_f.qr();
            let null_dim = rows - 3;
            qr_f.q_tr_mul(&mut h_x);
            qr_f.q_tr_mul(&mut r_j);

            let h_0 = h_x.rows(3, null_dim).into_owned();
            let r_0 = r_j.rows(3, null_dim).into_owned();

            // Mahalanobis Chi-Square Outlier Gating: gamma = r_0^T * (H_0 P H_0^T + R)^{-1} * r_0
            let mut s_0 = &h_0 * &self.cov * h_0.transpose();
            for k in 0..null_dim {
                s_0[(k, k)] += VAR_OBS;
            }
            let Some(s_chol) = s_0.cholesky() else {
                self.total_gated_outliers += 1;
                continue;
            };
            let s_inv_r = s_chol.solve(&r_0);
            let gamma = dot_relaxed_f64(r_0.as_slice(), s_inv_r.as_slice());
            let dof = null_dim.min(30);
            if gamma > CHI2_95[dof] * 1.25 {
                self.total_gated_outliers += 1;
                continue;
            }

            total_rows += null_dim;
            h_rows.push(h_0);
            r_vecs.push(r_0);
            self.total_marginalized_tracks += 1;
        }

        if total_rows > 0 {
            let mut h_stack = DMatrix::<f64>::zeros(total_rows, dim);
            let mut r_stack = DVector::<f64>::zeros(total_rows);
            let mut row_cursor = 0usize;
            for (h_i, r_i) in h_rows.iter().zip(r_vecs.iter()) {
                let nr = h_i.nrows();
                h_stack.view_mut((row_cursor, 0), (nr, dim)).copy_from(h_i);
                r_stack.rows_mut(row_cursor, nr).copy_from(r_i);
                row_cursor += nr;
            }

            // QR Compression when stacked rows exceed state dimension (classic MSCKF Householder trick)
            let (t_h, r_n) = if total_rows > dim {
                let qr = h_stack.qr();
                qr.q_tr_mul(&mut r_stack);
                let r_mat = qr.r(); // dim x dim upper triangular
                let r_comp = r_stack.rows(0, dim).into_owned();
                (r_mat, r_comp)
            } else {
                (h_stack, r_stack)
            };

            let meas_dim = t_h.nrows();
            let p_ht = &self.cov * t_h.transpose();
            let mut s_mat = &t_h * &p_ht;
            for k in 0..meas_dim {
                s_mat[(k, k)] += VAR_OBS;
            }

            if let Some(s_chol) = s_mat.cholesky() {
                // Kalman Gain K = P * T_H^T * S^{-1} (dim x meas_dim)
                let k_t = s_chol.solve(&p_ht.transpose());
                let k_gain = k_t.transpose();
                let dx = &k_gain * &r_n;

                // Numerically stable Joseph-form covariance update in Wasm 3.0 Memory64:
                // P_new = (I - K * T_H) * P * (I - K * T_H)^T + K * (VAR_OBS * I) * K^T
                let i_kh = DMatrix::<f64>::identity(dim, dim) - (&k_gain * &t_h);
                let term1 = mem64_ffi::congruent_apa_t(&i_kh, &self.cov);
                let term2 = (&k_gain * k_gain.transpose()) * VAR_OBS;
                let mut p_new = term1 + term2;
                for r in 0..dim {
                    for c in (r + 1)..dim {
                        let avg = 0.5 * (p_new[(r, c)] + p_new[(c, r)]);
                        p_new[(r, c)] = avg;
                        p_new[(c, r)] = avg;
                    }
                }
                self.cov = p_new;
                self.inject_error_state(&dx);
                self.total_qr_updates += 1;
            }
        }

        // Prune oldest camera clone when sliding window exceeds MAX_ACTIVE_CLONES
        if self.clones.len() > MAX_ACTIVE_CLONES {
            self.marginalize_clone_slot(0);
        }
    }

    fn inject_error_state(&mut self, dx: &DVector<f64>) {
        let d_theta = Vector3::new(dx[0], dx[1], dx[2]);
        let d_bg = Vector3::new(dx[3], dx[4], dx[5]);
        let d_v = Vector3::new(dx[6], dx[7], dx[8]);
        let d_ba = Vector3::new(dx[9], dx[10], dx[11]);
        let d_p = Vector3::new(dx[12], dx[13], dx[14]);

        self.imu.q_gi = self.imu.q_gi * quat_exp(&d_theta);
        self.imu.bg += d_bg;
        self.imu.v_g += d_v;
        self.imu.ba += d_ba;
        self.imu.p_g += d_p;

        for (i, cl) in self.clones.iter_mut().enumerate() {
            let off = 15 + 6 * i;
            let c_th = Vector3::new(dx[off], dx[off + 1], dx[off + 2]);
            let c_p = Vector3::new(dx[off + 3], dx[off + 4], dx[off + 5]);
            cl.q_gc = cl.q_gc * quat_exp(&c_th);
            cl.p_gc += c_p;
        }
    }

    fn marginalize_clone_slot(&mut self, slot: usize) {
        let removed_cid = self.clones[slot].clone_id;
        self.clones.remove(slot);

        let old_dim = self.cov.nrows();
        let new_dim = old_dim - 6;
        let rem_start = 15 + 6 * slot;
        let rem_end = rem_start + 6;

        let mut new_cov = DMatrix::<f64>::zeros(new_dim, new_dim);
        let mut r_dst = 0usize;
        for r_src in 0..old_dim {
            if r_src >= rem_start && r_src < rem_end {
                continue;
            }
            let mut c_dst = 0usize;
            for c_src in 0..old_dim {
                if c_src >= rem_start && c_src < rem_end {
                    continue;
                }
                new_cov[(r_dst, c_dst)] = self.cov[(r_src, c_src)];
                c_dst += 1;
            }
            r_dst += 1;
        }
        self.cov = new_cov;

        // Drop references to marginalized clone from remaining feature tracks
        for tr in &mut self.tracks {
            tr.obs.retain(|(cid, _)| *cid != removed_cid);
        }
        self.tracks.retain(|tr| !tr.obs.is_empty());
    }
}

/// Relaxed-SIMD `f64x2_relaxed_madd` dot product used for Mahalanobis innovation scoring.
#[inline]
fn dot_relaxed_f64(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len().min(b.len());
    let mut acc = f64x2_splat(0.0);
    let mut i = 0usize;
    while i + 2 <= n {
        let va = f64x2(a[i], a[i + 1]);
        let vb = f64x2(b[i], b[i + 1]);
        acc = f64x2_relaxed_madd(va, vb, acc);
        i += 2;
    }
    let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    if i < n {
        sum += a[i] * b[i];
    }
    sum
}
