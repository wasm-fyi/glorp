//! Projective TSDF depth-map fusion into Memory64 hashed 8x8x8 voxel chunks.

use core::arch::wasm32::{f32x4, f32x4_extract_lane, f32x4_relaxed_madd, f32x4_splat};
use glam::{Mat4, Vec3};
use libm::floorf;

use crate::mem64_ffi;
use crate::rgbd_scene::{CameraIntrinsics, RgbdFrame, IMG_H, IMG_W};

pub const CHUNK_DIM: i32 = 8;
pub const VOXEL_SIZE: f32 = 0.016; // 1.6 cm voxels -> 12.8 cm 8x8x8 chunks
pub const TRUNC_DIST: f32 = 0.048; // 3 * voxel_size truncation band

#[inline]
pub fn world_to_voxel(p: Vec3) -> (i32, i32, i32) {
    (
        floorf(p.x / VOXEL_SIZE) as i32,
        floorf(p.y / VOXEL_SIZE) as i32,
        floorf(p.z / VOXEL_SIZE) as i32,
    )
}

#[inline]
pub fn voxel_to_chunk_local(vx: i32, vy: i32, vz: i32) -> (i32, i32, i32, i32) {
    let cx = vx.div_euclid(CHUNK_DIM);
    let cy = vy.div_euclid(CHUNK_DIM);
    let cz = vz.div_euclid(CHUNK_DIM);
    let lx = vx.rem_euclid(CHUNK_DIM);
    let ly = vy.rem_euclid(CHUNK_DIM);
    let lz = vz.rem_euclid(CHUNK_DIM);
    let local_idx = (lz << 6) | (ly << 3) | lx;
    (cx, cy, cz, local_idx)
}

/// Step 1: Allocate all 8x8x8 Memory64 TSDF chunks intersecting the depth truncation band.
pub fn allocate_frustum_chunks(
    frame: &RgbdFrame,
    cam_to_world: &Mat4,
    intr: &CameraIntrinsics,
) -> u32 {
    let origin = cam_to_world.w_axis.truncate();
    let mut touched = 0u32;

    // Stride-2 ray allocation hits every chunk within [d - mu, d + mu]
    for v in (0..IMG_H).step_by(2) {
        let ny = (v as f32 - intr.cy) / intr.fy;
        for u in (0..IMG_W).step_by(2) {
            let d = frame.depth[v * IMG_W + u];
            if d <= 0.20 || d >= 2.25 {
                continue;
            }
            let p_cam_dir = Vec3::new((u as f32 - intr.cx) / intr.fx, ny, 1.0);
            let p_start = cam_to_world.transform_point3(p_cam_dir * (d - TRUNC_DIST).max(0.15));
            let p_end = cam_to_world.transform_point3(p_cam_dir * (d + TRUNC_DIST));
            let delta = p_end - p_start;
            let steps = 4;
            for s in 0..=steps {
                let frac = s as f32 / steps as f32;
                let pw = p_start + delta * frac;
                let _ = origin;
                let (vx, vy, vz) = world_to_voxel(pw);
                let (cx, cy, cz, _) = voxel_to_chunk_local(vx, vy, vz);
                if mem64_ffi::get_or_alloc_chunk(cx, cy, cz) >= 0 {
                    touched += 1;
                }
            }
        }
    }
    touched
}

/// Step 2: Projective TSDF fusion of all active 8x8x8 Memory64 chunks using Relaxed SIMD.
pub fn integrate_depth_frame(
    frame: &RgbdFrame,
    filtered_depth: &[f32],
    cam_to_world: &Mat4,
    intr: &CameraIntrinsics,
) -> u64 {
    let world_to_cam = cam_to_world.inverse();
    let cols = world_to_cam.to_cols_array();

    // World-to-camera row scalars for 4-wide X-axis vectorized projection
    let r00 = cols[0];
    let r01 = cols[4];
    let r02 = cols[8];
    let t0 = cols[12];

    let r10 = cols[1];
    let r11 = cols[5];
    let r12 = cols[9];
    let t1 = cols[13];

    let r20 = cols[2];
    let r21 = cols[6];
    let r22 = cols[10];
    let t2 = cols[14];

    let v_r00 = f32x4_splat(r00);
    let v_r10 = f32x4_splat(r10);
    let v_r20 = f32x4_splat(r20);
    let v_dx0123 = f32x4(0.5 * VOXEL_SIZE, 1.5 * VOXEL_SIZE, 2.5 * VOXEL_SIZE, 3.5 * VOXEL_SIZE);
    let v_dx4567 = f32x4(4.5 * VOXEL_SIZE, 5.5 * VOXEL_SIZE, 6.5 * VOXEL_SIZE, 7.5 * VOXEL_SIZE);

    let inv_trunc = 1.0 / TRUNC_DIST;
    let chunk_span = (CHUNK_DIM as f32) * VOXEL_SIZE;
    let n_chunks = mem64_ffi::chunk_count();
    let mut updated_voxels = 0u64;

    for cid in 0..n_chunks {
        let (cx, cy, cz) = mem64_ffi::chunk_coord(cid);
        let base_x = (cx as f32) * chunk_span;
        let base_y = (cy as f32) * chunk_span;
        let base_z = (cz as f32) * chunk_span;

        // Coarse chunk frustum culling on chunk center
        let center_w = Vec3::new(
            base_x + 0.5 * chunk_span,
            base_y + 0.5 * chunk_span,
            base_z + 0.5 * chunk_span,
        );
        let center_c = world_to_cam.transform_point3(center_w);
        if center_c.z < 0.10 || center_c.z > 2.45 {
            continue;
        }
        let cu = center_c.x * intr.fx / center_c.z + intr.cx;
        let cv = center_c.y * intr.fy / center_c.z + intr.cy;
        if cu < -14.0 || cu > (IMG_W as f32 + 14.0) || cv < -14.0 || cv > (IMG_H as f32 + 14.0) {
            continue;
        }

        for lz in 0..8i32 {
            let wz = base_z + (lz as f32 + 0.5) * VOXEL_SIZE;
            for ly in 0..8i32 {
                let wy = base_y + (ly as f32 + 0.5) * VOXEL_SIZE;

                let bx = r01 * wy + r02 * wz + t0 + r00 * base_x;
                let by = r11 * wy + r12 * wz + t1 + r10 * base_x;
                let bz = r21 * wy + r22 * wz + t2 + r20 * base_x;

                let v_bx = f32x4_splat(bx);
                let v_by = f32x4_splat(by);
                let v_bz = f32x4_splat(bz);

                // Two 4-voxel Relaxed SIMD quads along X (lx = 0..4 and lx = 4..8)
                for half in 0..2i32 {
                    let v_dx = if half == 0 { v_dx0123 } else { v_dx4567 };
                    let cam_x = f32x4_relaxed_madd(v_r00, v_dx, v_bx);
                    let cam_y = f32x4_relaxed_madd(v_r10, v_dx, v_by);
                    let cam_z = f32x4_relaxed_madd(v_r20, v_dx, v_bz);

                    let xs = [
                        f32x4_extract_lane::<0>(cam_x),
                        f32x4_extract_lane::<1>(cam_x),
                        f32x4_extract_lane::<2>(cam_x),
                        f32x4_extract_lane::<3>(cam_x),
                    ];
                    let ys = [
                        f32x4_extract_lane::<0>(cam_y),
                        f32x4_extract_lane::<1>(cam_y),
                        f32x4_extract_lane::<2>(cam_y),
                        f32x4_extract_lane::<3>(cam_y),
                    ];
                    let zs = [
                        f32x4_extract_lane::<0>(cam_z),
                        f32x4_extract_lane::<1>(cam_z),
                        f32x4_extract_lane::<2>(cam_z),
                        f32x4_extract_lane::<3>(cam_z),
                    ];

                    let mut sdfs = [0.0f32; 4];
                    let mut ws = [0.0f32; 4];
                    let mut lumas = [128i32; 4];
                    let mut any_valid = false;

                    for lane in 0..4usize {
                        let zc = zs[lane];
                        if zc <= 0.20 || zc >= 2.35 {
                            continue;
                        }
                        let uf = xs[lane] * intr.fx / zc + intr.cx;
                        let vf = ys[lane] * intr.fy / zc + intr.cy;
                        let ui = floorf(uf + 0.5) as i32;
                        let vi = floorf(vf + 0.5) as i32;
                        if ui < 0 || ui >= IMG_W as i32 || vi < 0 || vi >= IMG_H as i32 {
                            continue;
                        }
                        let pidx = (vi as usize) * IMG_W + (ui as usize);
                        let d_meas = filtered_depth[pidx];
                        if d_meas <= 0.20 {
                            continue;
                        }
                        let signed_dist = d_meas - zc;
                        if signed_dist >= -TRUNC_DIST {
                            let tsdf_val = (signed_dist * inv_trunc).clamp(-1.0, 1.0);
                            // Distance-weighted confidence (stronger close to surface)
                            let w_obs = if signed_dist > 0.0 { 2.0 } else { 1.5 };
                            sdfs[lane] = tsdf_val;
                            ws[lane] = w_obs;
                            lumas[lane] = frame.luma[pidx] as i32;
                            any_valid = true;
                            updated_voxels += 1;
                        }
                    }

                    if any_valid {
                        let base_idx = (lz << 6) | (ly << 3) | (half << 2);
                        mem64_ffi::fuse_quad(cid, base_idx, sdfs, ws, lumas);
                    }
                }
            }
        }
    }

    updated_voxels
}

/// Sample a single voxel's (tsdf, weight) from Memory64 across arbitrary chunk coordinates.
#[inline]
pub fn sample_voxel_raw(vx: i32, vy: i32, vz: i32) -> (f32, u16) {
    let (cx, cy, cz, local_idx) = voxel_to_chunk_local(vx, vy, vz);
    let cid = mem64_ffi::find_chunk(cx, cy, cz);
    if cid < 0 {
        return (1.0, 0);
    }
    (
        mem64_ffi::read_tsdf(cid, local_idx),
        mem64_ffi::read_weight(cid, local_idx),
    )
}

/// Trilinear TSDF interpolation at continuous world point `p`.
pub fn sample_tsdf_trilinear(p: Vec3) -> Option<f32> {
    let gx = p.x / VOXEL_SIZE - 0.5;
    let gy = p.y / VOXEL_SIZE - 0.5;
    let gz = p.z / VOXEL_SIZE - 0.5;

    let x0 = floorf(gx) as i32;
    let y0 = floorf(gy) as i32;
    let z0 = floorf(gz) as i32;
    let fx = gx - x0 as f32;
    let fy = gy - y0 as f32;
    let fz = gz - z0 as f32;

    let (d000, w000) = sample_voxel_raw(x0, y0, z0);
    let (d100, w100) = sample_voxel_raw(x0 + 1, y0, z0);
    let (d010, w010) = sample_voxel_raw(x0, y0 + 1, z0);
    let (d110, w110) = sample_voxel_raw(x0 + 1, y0 + 1, z0);
    let (d001, w001) = sample_voxel_raw(x0, y0, z0 + 1);
    let (d101, w101) = sample_voxel_raw(x0 + 1, y0, z0 + 1);
    let (d011, w011) = sample_voxel_raw(x0, y0 + 1, z0 + 1);
    let (d111, w111) = sample_voxel_raw(x0 + 1, y0 + 1, z0 + 1);

    if (w000 | w100 | w010 | w110 | w001 | w101 | w011 | w111) == 0 {
        return None;
    }

    let c00 = d000 * (1.0 - fx) + d100 * fx;
    let c10 = d010 * (1.0 - fx) + d110 * fx;
    let c01 = d001 * (1.0 - fx) + d101 * fx;
    let c11 = d011 * (1.0 - fx) + d111 * fx;
    let c0 = c00 * (1.0 - fy) + c10 * fy;
    let c1 = c01 * (1.0 - fy) + c11 * fy;
    Some(c0 * (1.0 - fz) + c1 * fz)
}

/// Central-difference TSDF surface normal gradient in world space.
pub fn sample_tsdf_normal(p: Vec3) -> Option<Vec3> {
    let h = VOXEL_SIZE;
    let dx = sample_tsdf_trilinear(p + Vec3::new(h, 0.0, 0.0))?
        - sample_tsdf_trilinear(p - Vec3::new(h, 0.0, 0.0))?;
    let dy = sample_tsdf_trilinear(p + Vec3::new(0.0, h, 0.0))?
        - sample_tsdf_trilinear(p - Vec3::new(0.0, h, 0.0))?;
    let dz = sample_tsdf_trilinear(p + Vec3::new(0.0, 0.0, h))?
        - sample_tsdf_trilinear(p - Vec3::new(0.0, 0.0, h))?;
    let g = Vec3::new(dx, dy, dz);
    let len = g.length();
    if len < 1e-5 {
        return None;
    }
    Some(g / len)
}
