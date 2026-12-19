//! Projective TSDF Voxel Depth-Map Fusion Volume (KinectFusion + VoxelHashing in Memory64).
//!
//! Pipeline per RGB-D frame:
//!   1. Procedural RGB-D raycast + deterministic structured-light noise (`rand_chacha`)
//!   2. Relaxed-SIMD edge-preserving 5x5 bilateral depth filter + vertex/normal pyramid
//!   3. TSDF raycasting & projective Point-to-Plane ICP 6-DOF camera pose tracking (`glam`)
//!   4. Frustum 8x8x8 voxel chunk allocation in Wasm 3.0 Memory64 hash table
//!   5. 4-wide Relaxed-SIMD projective TSDF & color fusion into Memory64 chunks
//!   6. Sub-centimeter Marching Tetrahedra isosurface mesh extraction & `xxh64` digest

mod marching_cubes;
mod mem64_ffi;
mod raycast_icp;
mod rgbd_scene;
mod tsdf_fusion;

use libm::floor;
use rand_chacha::rand_core::SeedableRng;
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::xxh64;

use crate::marching_cubes::extract_isosurface_mesh;
use crate::raycast_icp::{raycast_tsdf_volume, track_icp_point_to_plane};
use crate::rgbd_scene::{
    bilateral_filter_depth, build_surface_map, ground_truth_camera_pose, render_synthetic_rgbd,
    CameraIntrinsics, NUM_FRAMES,
};
use crate::tsdf_fusion::{allocate_frustum_chunks, integrate_depth_frame};

#[inline]
fn q1e4(v: f64) -> i64 {
    floor(v * 10000.0 + 0.5) as i64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    mem64_ffi::reset();

    let intr = CameraIntrinsics::default_rgbd();
    let mut rng = ChaCha8Rng::seed_from_u64(0x4B494E4543544655u64);

    let mut cur_pose = ground_truth_camera_pose(0);
    let mut prev_pose = cur_pose;
    let mut digest_words: Vec<i64> = Vec::with_capacity(NUM_FRAMES * 8 + 16);

    let mut total_fused_voxels = 0u64;
    let mut total_icp_inliers = 0u64;

    for frame_idx in 0..NUM_FRAMES {
        let gt_pose = ground_truth_camera_pose(frame_idx);
        let raw_frame = render_synthetic_rgbd(&gt_pose, &intr, &mut rng);
        let filtered_depth = bilateral_filter_depth(&raw_frame.depth);

        if frame_idx > 0 {
            let live_map = build_surface_map(&filtered_depth, &intr);
            let model_map = raycast_tsdf_volume(&prev_pose, &intr);

            // Track frame pose starting from previous pose (classic KinectFusion ICP)
            let (tracked_pose, inliers) =
                track_icp_point_to_plane(&live_map, &model_map, &prev_pose, &prev_pose, &intr);
            cur_pose = tracked_pose;
            total_icp_inliers += inliers as u64;
        }

        let touched = allocate_frustum_chunks(&raw_frame, &cur_pose, &intr);
        let fused = integrate_depth_frame(&raw_frame, &filtered_depth, &cur_pose, &intr);
        total_fused_voxels += fused;

        let pos = cur_pose.w_axis.truncate();
        let err = (pos - gt_pose.w_axis.truncate()).length() as f64;

        digest_words.push(q1e4(pos.x as f64));
        digest_words.push(q1e4(pos.y as f64));
        digest_words.push(q1e4(pos.z as f64));
        digest_words.push(q1e4(err));
        digest_words.push(touched as i64);
        digest_words.push(fused as i64);
        digest_words.push(mem64_ffi::chunk_count() as i64);

        prev_pose = cur_pose;
    }

    // Extract crisp sub-centimeter surface mesh from Memory64 hashed TSDF volume
    let mesh = extract_isosurface_mesh();

    // Sample voxel luma checksum across active chunks
    let n_chunks = mem64_ffi::chunk_count();
    let mut luma_sum = 0i64;
    for cid in 0..n_chunks {
        for k in (0..512i32).step_by(17) {
            if mem64_ffi::read_weight(cid, k) > 0 {
                luma_sum += mem64_ffi::read_luma(cid, k) as i64;
            }
        }
    }

    digest_words.push(mesh.num_triangles as i64);
    digest_words.push(q1e4(mesh.surface_area));
    digest_words.push(q1e4(mesh.centroid[0]));
    digest_words.push(q1e4(mesh.centroid[1]));
    digest_words.push(q1e4(mesh.centroid[2]));
    digest_words.push(mesh.vertex_digest as i64);
    digest_words.push(total_fused_voxels as i64);
    digest_words.push(total_icp_inliers as i64);
    digest_words.push(luma_sum);

    let bytes: &[u8] = bytemuck::cast_slice(&digest_words);
    xxh64(bytes, 0x54534446564F4C36u64)
}
