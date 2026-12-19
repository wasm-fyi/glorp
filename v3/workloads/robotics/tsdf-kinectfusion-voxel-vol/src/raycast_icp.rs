//! KinectFusion TSDF Volume Raycasting + Projective Point-to-Plane ICP Pose Tracking.

use core::arch::wasm32::{f64x2, f64x2_extract_lane, f64x2_relaxed_madd, f64x2_splat};
use glam::{Mat3, Mat4, Quat, Vec3};
use libm::{fabsf, floorf, sqrt};

use crate::rgbd_scene::{CameraIntrinsics, SurfaceMap, IMG_H, IMG_W};
use crate::tsdf_fusion::{sample_tsdf_normal, sample_tsdf_trilinear, TRUNC_DIST, VOXEL_SIZE};

/// Raycast the Memory64 hashed TSDF volume to synthesize predicted world-space (V_model, N_model).
pub fn raycast_tsdf_volume(cam_to_world: &Mat4, intr: &CameraIntrinsics) -> SurfaceMap {
    let n = IMG_W * IMG_H;
    let mut vertices = vec![Vec3::ZERO; n];
    let mut normals = vec![Vec3::ZERO; n];
    let mut valid = vec![0u8; n];

    let origin = cam_to_world.w_axis.truncate();
    let r_mat = Mat3::from_mat4(*cam_to_world);

    for v in 0..IMG_H {
        let ny = (v as f32 - intr.cy) / intr.fy;
        for u in 0..IMG_W {
            let nx = (u as f32 - intr.cx) / intr.fx;
            let dir = (r_mat * Vec3::new(nx, ny, 1.0)).normalize();

            let mut t = 0.30f32;
            let mut prev_t = t;
            let mut prev_tsdf = 1.0f32;
            let mut has_prev = false;

            while t < 2.20 {
                let p = origin + dir * t;
                if let Some(tsdf) = sample_tsdf_trilinear(p) {
                    if has_prev && prev_tsdf > 0.0 && tsdf <= 0.0 {
                        // Zero-crossing linear interpolation refinement
                        let alpha = prev_tsdf / (prev_tsdf - tsdf + 1e-6);
                        let t_hit = prev_t + alpha * (t - prev_t);
                        let p_hit = origin + dir * t_hit;
                        if let Some(nrm) = sample_tsdf_normal(p_hit) {
                            let idx = v * IMG_W + u;
                            vertices[idx] = p_hit;
                            normals[idx] = nrm;
                            valid[idx] = 1;
                        }
                        break;
                    }
                    prev_t = t;
                    prev_tsdf = tsdf;
                    has_prev = true;
                    // Adaptive sphere-tracing step
                    let step = (tsdf * TRUNC_DIST * 0.75).max(VOXEL_SIZE * 0.85);
                    t += step;
                } else {
                    has_prev = false;
                    t += VOXEL_SIZE * 3.5;
                }
            }
        }
    }

    SurfaceMap {
        vertices,
        normals,
        valid,
    }
}

fn solve_6x6_ldlt(h: &[f64; 36], b: &[f64; 6]) -> Option<[f64; 6]> {
    let mut l = [0.0f64; 36];
    let mut d = [0.0f64; 6];
    for i in 0..6 {
        l[i * 6 + i] = 1.0;
    }

    for i in 0..6 {
        let mut sum = h[i * 6 + i];
        for k in 0..i {
            sum -= l[i * 6 + k] * l[i * 6 + k] * d[k];
        }
        if sum <= 1e-10 {
            return None;
        }
        d[i] = sum;
        for j in (i + 1)..6 {
            let mut s2 = h[j * 6 + i];
            for k in 0..i {
                s2 -= l[j * 6 + k] * l[i * 6 + k] * d[k];
            }
            l[j * 6 + i] = s2 / d[i];
        }
    }

    let mut y = [0.0f64; 6];
    for i in 0..6 {
        let mut s = b[i];
        for k in 0..i {
            s -= l[i * 6 + k] * y[k];
        }
        y[i] = s;
    }

    let mut x = [0.0f64; 6];
    for i in (0..6).rev() {
        let mut s = y[i] / d[i];
        for k in (i + 1)..6 {
            s -= l[k * 6 + i] * x[k];
        }
        x[i] = s;
    }
    Some(x)
}

#[inline]
fn accumulate_icp_normal_eq(h: &mut [f64; 36], g: &mut [f64; 6], j: &[f64; 6], r: f64, w: f64) {
    let vw = f64x2_splat(w);
    let vwr = f64x2_splat(-w * r);

    let j01 = f64x2(j[0], j[1]);
    let j23 = f64x2(j[2], j[3]);
    let j45 = f64x2(j[4], j[5]);

    let g01 = f64x2_relaxed_madd(j01, vwr, f64x2(g[0], g[1]));
    let g23 = f64x2_relaxed_madd(j23, vwr, f64x2(g[2], g[3]));
    let g45 = f64x2_relaxed_madd(j45, vwr, f64x2(g[4], g[5]));
    g[0] = f64x2_extract_lane::<0>(g01);
    g[1] = f64x2_extract_lane::<1>(g01);
    g[2] = f64x2_extract_lane::<0>(g23);
    g[3] = f64x2_extract_lane::<1>(g23);
    g[4] = f64x2_extract_lane::<0>(g45);
    g[5] = f64x2_extract_lane::<1>(g45);

    for row in 0..6 {
        let wjr = f64x2_relaxed_madd(vw, f64x2_splat(j[row]), f64x2_splat(0.0));
        let base = row * 6;
        let h01 = f64x2_relaxed_madd(wjr, j01, f64x2(h[base], h[base + 1]));
        let h23 = f64x2_relaxed_madd(wjr, j23, f64x2(h[base + 2], h[base + 3]));
        let h45 = f64x2_relaxed_madd(wjr, j45, f64x2(h[base + 4], h[base + 5]));
        h[base] = f64x2_extract_lane::<0>(h01);
        h[base + 1] = f64x2_extract_lane::<1>(h01);
        h[base + 2] = f64x2_extract_lane::<0>(h23);
        h[base + 3] = f64x2_extract_lane::<1>(h23);
        h[base + 4] = f64x2_extract_lane::<0>(h45);
        h[base + 5] = f64x2_extract_lane::<1>(h45);
    }
}

/// Track live camera pose against the raycasted TSDF surface model via Point-to-Plane ICP.
/// Returns (refined_pose, inlier_correspondence_count).
pub fn track_icp_point_to_plane(
    live: &SurfaceMap,
    model: &SurfaceMap,
    prev_pose: &Mat4,
    init_pose: &Mat4,
    intr: &CameraIntrinsics,
) -> (Mat4, u32) {
    let mut pose = *init_pose;
    let prev_world_to_cam = prev_pose.inverse();
    let mut last_inliers = 0u32;

    for _iter in 0..5 {
        let mut h = [0.0f64; 36];
        let mut g = [0.0f64; 6];
        let mut inliers = 0u32;

        let r_cur = Mat3::from_mat4(pose);

        for v in 1..(IMG_H - 1) {
            for u in 1..(IMG_W - 1) {
                let idx = v * IMG_W + u;
                if live.valid[idx] == 0 {
                    continue;
                }
                let p_world = pose.transform_point3(live.vertices[idx]);
                let n_world = (r_cur * live.normals[idx]).normalize();

                // Projective data association into previous camera frame
                let p_prev = prev_world_to_cam.transform_point3(p_world);
                if p_prev.z <= 0.15 {
                    continue;
                }
                let pu = floorf(p_prev.x * intr.fx / p_prev.z + intr.cx + 0.5) as i32;
                let pv = floorf(p_prev.y * intr.fy / p_prev.z + intr.cy + 0.5) as i32;
                if pu < 0 || pu >= IMG_W as i32 || pv < 0 || pv >= IMG_H as i32 {
                    continue;
                }
                let midx = (pv as usize) * IMG_W + (pu as usize);
                if model.valid[midx] == 0 {
                    continue;
                }

                let pm = model.vertices[midx];
                let nm = model.normals[midx];

                let diff = p_world - pm;
                if diff.length_squared() > 0.08 * 0.08 {
                    continue;
                }
                if n_world.dot(nm) < 0.70 {
                    continue;
                }

                // Point-to-plane residual r = (p_world - pm) . nm
                let res = diff.dot(nm) as f64;
                let abs_r = fabsf(res as f32) as f64;
                let huber = if abs_r > 0.025 { 0.025 / abs_r } else { 1.0 };

                // Left-perturbation SE(3) Jacobian: [(p_world x nm)^T, nm^T]
                let pxn = p_world.cross(nm);
                let jac = [
                    pxn.x as f64,
                    pxn.y as f64,
                    pxn.z as f64,
                    nm.x as f64,
                    nm.y as f64,
                    nm.z as f64,
                ];
                accumulate_icp_normal_eq(&mut h, &mut g, &jac, res, huber);
                inliers += 1;
            }
        }

        last_inliers = inliers;
        if inliers < 24 {
            break;
        }

        // Mild Levenberg damping
        for d in 0..6 {
            h[d * 6 + d] += 1e-2;
        }

        let Some(xi) = solve_6x6_ldlt(&h, &g) else {
            break;
        };

        let rot_mag = sqrt(xi[0] * xi[0] + xi[1] * xi[1] + xi[2] * xi[2]);
        let tr_mag = sqrt(xi[3] * xi[3] + xi[4] * xi[4] + xi[5] * xi[5]);
        let scale_r = if rot_mag > 0.15 { 0.15 / rot_mag } else { 1.0 };
        let scale_t = if tr_mag > 0.15 { 0.15 / tr_mag } else { 1.0 };

        let d_rot = Quat::from_scaled_axis(Vec3::new(
            (xi[0] * scale_r) as f32,
            (xi[1] * scale_r) as f32,
            (xi[2] * scale_r) as f32,
        ));
        let d_tr = Vec3::new(
            (xi[3] * scale_t) as f32,
            (xi[4] * scale_t) as f32,
            (xi[5] * scale_t) as f32,
        );
        let d_mat = Mat4::from_rotation_translation(d_rot, d_tr);
        pose = d_mat * pose;

        if rot_mag < 2e-4 && tr_mag < 2e-4 {
            break;
        }
    }

    (pose, last_inliers)
}
