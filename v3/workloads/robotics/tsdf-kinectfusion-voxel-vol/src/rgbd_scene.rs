//! Synthetic RGB-D stream simulator + Relaxed-SIMD bilateral depth filter + VMap/NMap builder.

use core::arch::wasm32::{f32x4, f32x4_extract_lane, f32x4_relaxed_madd, f32x4_splat};
use glam::{Mat3, Mat4, Vec3};
use libm::{cosf, expf, fabsf, sinf, sqrtf};
use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;

pub const IMG_W: usize = 64;
pub const IMG_H: usize = 48;
pub const NUM_FRAMES: usize = 10;

#[derive(Clone, Copy)]
pub struct CameraIntrinsics {
    pub fx: f32,
    pub fy: f32,
    pub cx: f32,
    pub cy: f32,
}

impl CameraIntrinsics {
    pub const fn default_rgbd() -> Self {
        Self {
            fx: 58.0,
            fy: 58.0,
            cx: 31.5,
            cy: 23.5,
        }
    }
}

pub struct RgbdFrame {
    pub depth: Vec<f32>,
    pub luma: Vec<u8>,
}

pub struct SurfaceMap {
    pub vertices: Vec<Vec3>,
    pub normals: Vec<Vec3>,
    pub valid: Vec<u8>,
}

/// Evaluate analytical signed distance & albedo of a rich 3D robotics tabletop workspace.
/// Scene spans roughly [-0.65..0.65] x [-0.55..0.55] x [-0.15..0.75] meters.
#[inline]
fn scene_sdf_and_luma(p: Vec3) -> (f32, u8) {
    // 1. Tabletop plane at z = 0.0 (bounded slab)
    let table_q = Vec3::new(
        fabsf(p.x) - 0.62,
        fabsf(p.y) - 0.50,
        fabsf(p.z + 0.04) - 0.04,
    );
    let table_d = table_q.max(Vec3::ZERO).length()
        + table_q.x.max(table_q.y.max(table_q.z)).min(0.0);
    let mut best_d = table_d;
    let mut best_luma: u8 = 165;

    // 2. Central sphere on pedestal
    let sp_d = (p - Vec3::new(-0.14, 0.04, 0.16)).length() - 0.155;
    if sp_d < best_d {
        best_d = sp_d;
        best_luma = 220;
    }

    // 3. Axis-aligned precision calibration block
    let box_c = p - Vec3::new(0.20, -0.06, 0.13);
    let box_q = Vec3::new(
        fabsf(box_c.x) - 0.11,
        fabsf(box_c.y) - 0.13,
        fabsf(box_c.z) - 0.13,
    );
    let box_d = box_q.max(Vec3::ZERO).length()
        + box_q.x.max(box_q.y.max(box_q.z)).min(0.0);
    if box_d < best_d {
        best_d = box_d;
        best_luma = 120;
    }

    // 4. Vertical robotic cylinder target
    let cyl_c = p - Vec3::new(0.02, -0.22, 0.15);
    let cyl_r = sqrtf(cyl_c.x * cyl_c.x + cyl_c.y * cyl_c.y) - 0.085;
    let cyl_z = fabsf(cyl_c.z) - 0.15;
    let cyl_d = sqrtf(cyl_r.max(0.0) * cyl_r.max(0.0) + cyl_z.max(0.0) * cyl_z.max(0.0))
        + cyl_r.max(cyl_z).min(0.0);
    if cyl_d < best_d {
        best_d = cyl_d;
        best_luma = 195;
    }

    // 5. Tilted torus ring resting toward back-left
    let tor_p = p - Vec3::new(0.05, 0.21, 0.17);
    let qx = sqrtf(tor_p.x * tor_p.x + tor_p.z * tor_p.z) - 0.11;
    let tor_d = sqrtf(qx * qx + tor_p.y * tor_p.y) - 0.038;
    if tor_d < best_d {
        best_d = tor_d;
        best_luma = 240;
    }

    // 6. Back wall behind tabletop
    let wall_d = 0.48 - p.y;
    if wall_d < best_d && p.z >= -0.05 && p.z <= 0.60 && fabsf(p.x) <= 0.70 {
        best_d = wall_d;
        best_luma = 95;
    }

    (best_d, best_luma)
}

/// Smooth orbiting RGB-D camera pose looking toward tabletop workspace center.
pub fn ground_truth_camera_pose(frame_idx: usize) -> Mat4 {
    let t = frame_idx as f32 / (NUM_FRAMES as f32);
    let az = -0.58 + 1.16 * t;
    let radius = 1.05 + 0.05 * sinf(t * 4.0);
    let eye = Vec3::new(
        radius * sinf(az),
        -radius * cosf(az),
        0.58 + 0.08 * sinf(t * 3.1415927),
    );
    let target = Vec3::new(0.02, 0.0, 0.14);
    let forward = (target - eye).normalize();
    let world_up = Vec3::new(0.0, 0.0, 1.0);
    let right = forward.cross(world_up).normalize();
    let down = forward.cross(right).normalize();

    // OpenCV camera convention: +X right, +Y down, +Z forward
    Mat4::from_cols(
        right.extend(0.0),
        down.extend(0.0),
        forward.extend(0.0),
        eye.extend(1.0),
    )
}

/// Sphere-trace a synthetic RGB-D frame from `cam_to_world` with deterministic noise.
pub fn render_synthetic_rgbd(
    cam_to_world: &Mat4,
    intr: &CameraIntrinsics,
    rng: &mut ChaCha8Rng,
) -> RgbdFrame {
    let n = IMG_W * IMG_H;
    let mut depth = vec![0.0f32; n];
    let mut luma = vec![0u8; n];

    let origin = cam_to_world.w_axis.truncate();
    let r_mat = Mat3::from_mat4(*cam_to_world);

    for v in 0..IMG_H {
        let ny = (v as f32 - intr.cy) / intr.fy;
        for u in 0..IMG_W {
            let nx = (u as f32 - intr.cx) / intr.fx;
            let ray_cam = Vec3::new(nx, ny, 1.0);
            let ray_len = ray_cam.length();
            let dir_world = (r_mat * (ray_cam / ray_len)).normalize();

            let mut t = 0.25f32;
            let mut hit_t = 0.0f32;
            let mut hit_luma = 0u8;
            for _ in 0..42 {
                let p = origin + dir_world * t;
                let (d, col) = scene_sdf_and_luma(p);
                if d < 0.0015 {
                    hit_t = t;
                    hit_luma = col;
                    break;
                }
                t += d.max(0.008);
                if t > 2.4 {
                    break;
                }
            }

            if hit_t > 0.25 && hit_t < 2.35 {
                // Convert ray distance to Z-depth in camera frame
                let z_depth = hit_t / ray_len;
                let rbits = rng.next_u32();
                let u1 = (rbits & 0xFFFF) as f32 * (1.0 / 65535.0);
                let u2 = ((rbits >> 16) & 0xFFFF) as f32 * (1.0 / 65535.0);
                let noise = (u1 - u2) * 0.0035;
                depth[v * IMG_W + u] = (z_depth + noise).max(0.20);
                luma[v * IMG_W + u] = hit_luma;
            }
        }
    }

    RgbdFrame { depth, luma }
}

/// Edge-preserving 5x5 bilateral depth filter accelerated with Relaxed SIMD FMA.
pub fn bilateral_filter_depth(raw: &[f32]) -> Vec<f32> {
    let mut out = vec![0.0f32; IMG_W * IMG_H];
    let inv_2sig_s2 = -0.5 / (1.8f32 * 1.8f32);
    let inv_2sig_r2 = -0.5 / (0.035f32 * 0.035f32);

    // Precompute spatial weights for [-2..2]
    let mut sp_w = [0.0f32; 25];
    for dy in -2i32..=2 {
        for dx in -2i32..=2 {
            sp_w[((dy + 2) * 5 + (dx + 2)) as usize] =
                expf(((dx * dx + dy * dy) as f32) * inv_2sig_s2);
        }
    }

    for y in 0..IMG_H {
        for x in 0..IMG_W {
            let dc = raw[y * IMG_W + x];
            if dc <= 0.15 {
                continue;
            }
            let mut sum_wd = f32x4_splat(0.0);
            let mut sum_w = f32x4_splat(0.0);
            let mut scalar_wd = 0.0f32;
            let mut scalar_w = 0.0f32;

            for dy in -2i32..=2 {
                let ny = y as i32 + dy;
                if ny < 0 || ny >= IMG_H as i32 {
                    continue;
                }
                let row_off = (ny as usize) * IMG_W;
                let sp_row = ((dy + 2) * 5) as usize;

                // Process 4 of the 5 horizontal taps via Relaxed SIMD FMA
                let mut d_arr = [0.0f32; 4];
                let mut w_arr = [0.0f32; 4];
                for lane in 0..4usize {
                    let nx = x as i32 + (lane as i32 - 2);
                    if nx >= 0 && nx < IMG_W as i32 {
                        let dn = raw[row_off + nx as usize];
                        if dn > 0.15 {
                            let diff = dn - dc;
                            if fabsf(diff) < 0.09 {
                                d_arr[lane] = dn;
                                w_arr[lane] = sp_w[sp_row + lane] * expf(diff * diff * inv_2sig_r2);
                            }
                        }
                    }
                }
                let vd = f32x4(d_arr[0], d_arr[1], d_arr[2], d_arr[3]);
                let vw = f32x4(w_arr[0], w_arr[1], w_arr[2], w_arr[3]);
                sum_wd = f32x4_relaxed_madd(vw, vd, sum_wd);
                sum_w = f32x4_relaxed_madd(vw, f32x4_splat(1.0), sum_w);

                // 5th horizontal tap (dx = +2)
                let nx4 = x as i32 + 2;
                if nx4 < IMG_W as i32 {
                    let dn = raw[row_off + nx4 as usize];
                    if dn > 0.15 {
                        let diff = dn - dc;
                        if fabsf(diff) < 0.09 {
                            let w = sp_w[sp_row + 4] * expf(diff * diff * inv_2sig_r2);
                            scalar_wd += w * dn;
                            scalar_w += w;
                        }
                    }
                }
            }

            let tot_wd = scalar_wd
                + f32x4_extract_lane::<0>(sum_wd)
                + f32x4_extract_lane::<1>(sum_wd)
                + f32x4_extract_lane::<2>(sum_wd)
                + f32x4_extract_lane::<3>(sum_wd);
            let tot_w = scalar_w
                + f32x4_extract_lane::<0>(sum_w)
                + f32x4_extract_lane::<1>(sum_w)
                + f32x4_extract_lane::<2>(sum_w)
                + f32x4_extract_lane::<3>(sum_w);

            if tot_w > 1e-5 {
                out[y * IMG_W + x] = tot_wd / tot_w;
            }
        }
    }

    out
}

/// Back-project depth map into camera-space vertex map and surface normal map.
pub fn build_surface_map(depth: &[f32], intr: &CameraIntrinsics) -> SurfaceMap {
    let n = IMG_W * IMG_H;
    let mut vertices = vec![Vec3::ZERO; n];
    let mut normals = vec![Vec3::ZERO; n];
    let mut valid = vec![0u8; n];

    for v in 0..IMG_H {
        for u in 0..IMG_W {
            let d = depth[v * IMG_W + u];
            if d > 0.15 {
                vertices[v * IMG_W + u] = Vec3::new(
                    (u as f32 - intr.cx) * d / intr.fx,
                    (v as f32 - intr.cy) * d / intr.fy,
                    d,
                );
            }
        }
    }

    for v in 1..(IMG_H - 1) {
        for u in 1..(IMG_W - 1) {
            let idx = v * IMG_W + u;
            let vc = vertices[idx];
            let vr = vertices[idx + 1];
            let vl = vertices[idx - 1];
            let vd = vertices[idx + IMG_W];
            let vu = vertices[idx - IMG_W];
            if vc.z <= 0.15 || vr.z <= 0.15 || vl.z <= 0.15 || vd.z <= 0.15 || vu.z <= 0.15 {
                continue;
            }
            let dx = vr - vl;
            let dy = vd - vu;
            if dx.length_squared() > 0.015 || dy.length_squared() > 0.015 {
                continue;
            }
            let cross = dy.cross(dx);
            let len = cross.length();
            if len > 1e-6 {
                let mut nrm = cross / len;
                if nrm.dot(-vc) < 0.0 {
                    nrm = -nrm;
                }
                normals[idx] = nrm;
                valid[idx] = 1;
            }
        }
    }

    SurfaceMap {
        vertices,
        normals,
        valid,
    }
}
