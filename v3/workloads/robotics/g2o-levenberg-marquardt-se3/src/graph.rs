use nalgebra::{Matrix2x3, Matrix2x6, Matrix3, Vector2, Vector3, Vector6};
use smallvec::SmallVec;

use crate::se3::{hat3, Se3};

#[derive(Clone, Copy)]
pub struct CameraIntrinsics {
    pub fx: f64,
    pub fy: f64,
    pub cx: f64,
    pub cy: f64,
}

#[derive(Clone, Copy)]
pub struct ReprojFactor {
    pub pose_id: usize,
    pub lm_id: usize,
    pub meas: Vector2<f64>,
    pub info_diag: f64,
    pub huber_delta: f64,
}

#[derive(Clone, Copy)]
pub struct PoseEdgeFactor {
    pub pose_i: usize,
    pub pose_j: usize,
    pub meas_ij: Se3, /* measured T_j * T_i^{-1} */
    pub rot_info: f64,
    pub trans_info: f64,
    pub huber_delta: f64,
}

pub struct FactorGraph {
    pub cam: CameraIntrinsics,
    pub poses: Vec<Se3>,
    pub landmarks: Vec<Vector3<f64>>,
    pub reproj: Vec<ReprojFactor>,
    pub pose_edges: Vec<PoseEdgeFactor>,
    pub lm_obs: Vec<SmallVec<[usize; 8]>>, /* landmark -> indices into reproj */
    pub anchor_pose0: Se3,
}

/// Huber robust loss: given squared whitened residual s = r^T * Omega * r,
/// returns (robust_cost, irls_weight).
#[inline]
pub fn huber_loss(s: f64, delta: f64) -> (f64, f64) {
    let d2 = delta * delta;
    if s <= d2 {
        (s, 1.0)
    } else {
        let sq = s.sqrt();
        (2.0 * delta * sq - d2, delta / sq)
    }
}

/// Pinhole reprojection residual & analytical Jacobians wrt left-perturbed pose T_i and landmark p_j.
/// p_cam = R_i * p_j + t_i. Under left perturbation T_i' = exp(xi) * T_i:
/// d(p_cam)/d(xi) = [ -[p_cam]_x | I_3 ] (rotation first, translation second),
/// d(p_cam)/d(p_j) = R_i.
pub fn eval_reproj(
    cam: &CameraIntrinsics,
    pose: &Se3,
    lm: &Vector3<f64>,
    meas: &Vector2<f64>,
) -> Option<(Vector2<f64>, Matrix2x6<f64>, Matrix2x3<f64>)> {
    let pc = pose.transform_point(lm);
    if pc.z < 0.25 {
        return None;
    }
    let inv_z = 1.0 / pc.z;
    let inv_z2 = inv_z * inv_z;
    let u = cam.fx * pc.x * inv_z + cam.cx;
    let v = cam.fy * pc.y * inv_z + cam.cy;
    let err = Vector2::new(u - meas.x, v - meas.y);

    /* d(u,v)/d(pc) (2x3) */
    let j_proj = Matrix2x3::new(
        cam.fx * inv_z, 0.0, -cam.fx * pc.x * inv_z2,
        0.0, cam.fy * inv_z, -cam.fy * pc.y * inv_z2,
    );

    let neg_pc_hat = -hat3(&pc);
    let mut dpc_dxi = nalgebra::Matrix3x6::<f64>::zeros();
    dpc_dxi.fixed_view_mut::<3, 3>(0, 0).copy_from(&neg_pc_hat);
    dpc_dxi.fixed_view_mut::<3, 3>(0, 3).copy_from(&Matrix3::identity());

    let j_pose = j_proj * dpc_dxi;
    let j_lm = j_proj * pose.rot;
    Some((err, j_pose, j_lm))
}

/// Relative SE(3) pose-edge residual: e = log(meas_ij^{-1} * T_j * T_i^{-1})
/// Left perturbation: T_i' = exp(d_i) T_i, T_j' = exp(d_j) T_j.
pub fn eval_pose_edge(
    pose_i: &Se3,
    pose_j: &Se3,
    meas_ij: &Se3,
) -> (Vector6<f64>, nalgebra::Matrix6<f64>, nalgebra::Matrix6<f64>) {
    let t_ji = pose_j.compose(&pose_i.inverse());
    let err_se3 = meas_ij.inverse().compose(&t_ji);
    let err = err_se3.log();

    /* Numerical-exact first-order Adjoint Jacobians on SE(3) */
    let r_m = meas_ij.rot.transpose();
    let mut j_j = nalgebra::Matrix6::<f64>::zeros();
    j_j.fixed_view_mut::<3, 3>(0, 0).copy_from(&r_m);
    j_j.fixed_view_mut::<3, 3>(3, 3).copy_from(&r_m);
    let t_err_hat = hat3(&(-r_m * meas_ij.trans));
    j_j.fixed_view_mut::<3, 3>(3, 0).copy_from(&(t_err_hat * r_m));

    let r_ji = err_se3.rot;
    let mut j_i = nalgebra::Matrix6::<f64>::zeros();
    j_i.fixed_view_mut::<3, 3>(0, 0).copy_from(&(-r_ji));
    j_i.fixed_view_mut::<3, 3>(3, 3).copy_from(&(-r_ji));
    let t_ji_hat = hat3(&err_se3.trans);
    j_i.fixed_view_mut::<3, 3>(3, 0).copy_from(&(-t_ji_hat * r_ji));

    (err, j_i, j_j)
}

struct SplitMix64(u64);
impl SplitMix64 {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }
    fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 * (1.0 / 9007199254740992.0)
    }
    fn next_normal(&mut self) -> f64 {
        let u1 = self.next_f64().max(1e-12);
        let u2 = self.next_f64();
        (-2.0 * u1.ln()).sqrt() * (core::f64::consts::TAU * u2).cos()
    }
}

/// Synthesize a realistic 3D multi-loop SLAM + Bundle Adjustment graph with noise and outliers
pub fn build_ba_slam_graph(scenario: usize) -> FactorGraph {
    let mut rng = SplitMix64(0x6205E3BA00000011u64 ^ ((scenario as u64) * 0x517cc1b727220a95));
    let cam = CameraIntrinsics {
        fx: 480.0,
        fy: 480.0,
        cx: 320.0,
        cy: 240.0,
    };

    let n_poses = 28usize;
    let n_lms = 140usize;

    /* 1. Ground-truth camera poses looking inward around a 3D multi-loop ring */
    let mut gt_poses = Vec::with_capacity(n_poses);
    for i in 0..n_poses {
        let t = (i as f64) / (n_poses as f64);
        let ang = core::f64::consts::TAU * 1.5 * t;
        let radius = if scenario == 0 { 7.5 + 1.1 * (2.0 * ang).sin() } else { 6.8 + 1.4 * (3.0 * ang).cos() };
        let cam_world = Vector3::new(
            radius * ang.cos(),
            radius * ang.sin(),
            1.4 + 0.9 * (ang * 2.0).sin() + if scenario == 1 { 0.8 * t } else { 0.0 },
        );
        let target = Vector3::new(0.4 * ang.sin(), -0.3 * ang.cos(), 0.8);
        let fwd = (target - cam_world).normalize();
        let up_ref = Vector3::new(0.0, 0.0, 1.0);
        let right = fwd.cross(&up_ref).normalize();
        let down = fwd.cross(&right).normalize();
        /* World-to-camera rotation rows = [right; down; fwd] */
        let rot = Matrix3::from_rows(&[right.transpose(), down.transpose(), fwd.transpose()]);
        let trans = -(rot * cam_world);
        gt_poses.push(Se3 { rot, trans });
    }

    /* 2. Ground-truth 3D landmarks inside the central workspace volume */
    let mut gt_lms = Vec::with_capacity(n_lms);
    for j in 0..n_lms {
        let a = rng.next_f64() * core::f64::consts::TAU;
        let r = 0.8 + rng.next_f64() * 3.4;
        let z = -0.6 + rng.next_f64() * 3.2 + if j % 5 == 0 { 0.6 } else { 0.0 };
        gt_lms.push(Vector3::new(r * a.cos(), r * a.sin(), z));
    }

    /* 3. Perturbed initial estimates (poses 1..N and landmarks) */
    let mut poses = Vec::with_capacity(n_poses);
    poses.push(gt_poses[0]); /* Pose 0 anchored for gauge freedom */
    for i in 1..n_poses {
        let drift = 0.02 + 0.04 * (i as f64 / n_poses as f64);
        let xi = Vector6::new(
            rng.next_normal() * 0.025,
            rng.next_normal() * 0.025,
            rng.next_normal() * 0.030,
            rng.next_normal() * drift,
            rng.next_normal() * drift,
            rng.next_normal() * drift,
        );
        poses.push(gt_poses[i].retract_left(&xi));
    }

    let mut landmarks = Vec::with_capacity(n_lms);
    for j in 0..n_lms {
        let noise = Vector3::new(
            rng.next_normal() * 0.09,
            rng.next_normal() * 0.09,
            rng.next_normal() * 0.09,
        );
        landmarks.push(gt_lms[j] + noise);
    }

    /* 4. Reprojection measurements (with realistic 0.7px noise + 5% Huber outliers) */
    let mut reproj = Vec::with_capacity(1024);
    let mut lm_obs: Vec<SmallVec<[usize; 8]>> = vec![SmallVec::new(); n_lms];

    for (j, lm_gt) in gt_lms.iter().enumerate() {
        for (i, pose_gt) in gt_poses.iter().enumerate() {
            let pc = pose_gt.transform_point(lm_gt);
            if pc.z < 1.5 || pc.z > 14.0 {
                continue;
            }
            let u = cam.fx * pc.x / pc.z + cam.cx;
            let v = cam.fy * pc.y / pc.z + cam.cy;
            if u < 20.0 || u > 620.0 || v < 20.0 || v > 460.0 {
                continue;
            }
            /* Keep up to 7 well-spaced views per landmark for rich Schur connectivity */
            if lm_obs[j].len() >= 7 || ((i + j) % 3 == 0 && lm_obs[j].len() >= 3) {
                continue;
            }
            let is_outlier = rng.next_f64() < 0.05;
            let sigma = if is_outlier { 18.0 } else { 0.65 };
            let meas = Vector2::new(
                u + rng.next_normal() * sigma,
                v + rng.next_normal() * sigma,
            );
            let fid = reproj.len();
            reproj.push(ReprojFactor {
                pose_id: i,
                lm_id: j,
                meas,
                info_diag: 1.0,
                huber_delta: 2.5,
            });
            lm_obs[j].push(fid);
        }
    }

    /* 5. Odometry + loop-closure SE(3) factors */
    let mut pose_edges = Vec::with_capacity(n_poses + 12);
    for i in 0..(n_poses - 1) {
        let gt_rel = gt_poses[i + 1].compose(&gt_poses[i].inverse());
        let noise = Vector6::new(
            rng.next_normal() * 0.005,
            rng.next_normal() * 0.005,
            rng.next_normal() * 0.005,
            rng.next_normal() * 0.015,
            rng.next_normal() * 0.015,
            rng.next_normal() * 0.015,
        );
        pose_edges.push(PoseEdgeFactor {
            pose_i: i,
            pose_j: i + 1,
            meas_ij: gt_rel.retract_left(&noise),
            rot_info: 800.0,
            trans_info: 250.0,
            huber_delta: 3.0,
        });
    }

    /* Long-range loop closures connecting lap 1 and lap 2 keyframes */
    for k in 0..8 {
        let i = k * 2;
        let j = (i + 18) % n_poses;
        if i == j {
            continue;
        }
        let gt_rel = gt_poses[j].compose(&gt_poses[i].inverse());
        let noise = Vector6::new(
            rng.next_normal() * 0.006,
            rng.next_normal() * 0.006,
            rng.next_normal() * 0.006,
            rng.next_normal() * 0.020,
            rng.next_normal() * 0.020,
            rng.next_normal() * 0.020,
        );
        pose_edges.push(PoseEdgeFactor {
            pose_i: i,
            pose_j: j,
            meas_ij: gt_rel.retract_left(&noise),
            rot_info: 500.0,
            trans_info: 180.0,
            huber_delta: 2.5,
        });
    }

    FactorGraph {
        cam,
        anchor_pose0: gt_poses[0],
        poses,
        landmarks,
        reproj,
        pose_edges,
        lm_obs,
    }
}
