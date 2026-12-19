use core::arch::wasm32::{f32x4, f32x4_extract_lane, f32x4_relaxed_madd, f32x4_splat};
use glam::Vec3;
use nalgebra::Matrix3;
use smallvec::SmallVec;

pub const GRID_N: usize = 24;
pub const GRID_TOTAL: usize = GRID_N * GRID_N * GRID_N;
pub const GRID_DX: f32 = 1.0 / (GRID_N as f32);

#[link(wasm_import_module = "skin_mm")]
extern "C" {
    fn skin_mm_reset(nvoxels: i32);
    fn skin_bh_is_isolated(nbr_cnt: i32, min_cnt: i32) -> i32;
    fn skin_mm_splat(voxel_idx: i32, q2: f32, weight_scale: f32) -> i32;
    fn skin_mm_load_voxel(voxel_idx: i32) -> f32;
    fn skin_mm_classify_cell(mask: i32);
    fn skin_mm_digest(nvoxels: i32) -> u64;
}

pub struct AnisotropicEllipsoid {
    pub center: Vec3,
    pub g_rows: [Vec3; 3], // Rows of G_i = (1/h) * R * Sigma_tilde^{-1} * R^T
    pub det_g: f32,
    pub radius_bound: f32,
    pub stretch_ratio: f32,
}

#[inline]
fn cov_weight(r: f32, rs: f32) -> f32 {
    if r >= rs {
        0.0
    } else {
        let q = 1.0 - r / rs;
        q * q * q
    }
}

/// Computes Yu-Turk (2013) smoothed centers, weighted 3x3 covariance matrices,
/// and 3x3 SVD via nalgebra::Matrix3::svd to produce stretched ellipsoid kernels.
pub fn compute_anisotropic_ellipsoids(pos: &[Vec3]) -> Vec<AnisotropicEllipsoid> {
    let n = pos.len();
    let rs = 0.145f32;
    let rs2 = rs * rs;
    let h_iso = 0.085f32;
    let lambda_smooth = 0.88f32;
    let kr = 4.0f32;
    let ks = 1.35f32;
    let kn = 0.50f32;

    let mut smoothed = Vec::with_capacity(n);
    let mut nbr_lists: Vec<SmallVec<[u16; 32]>> = vec![SmallVec::new(); n];

    // 1. Laplacian position smoothing
    for i in 0..n {
        let mut wsum = 0.0f32;
        let mut xsum = Vec3::ZERO;
        let xi = pos[i];
        for j in 0..n {
            let d = pos[j] - xi;
            let d2 = d.length_squared();
            if d2 < rs2 {
                let w = cov_weight(d2.sqrt(), rs);
                wsum += w;
                xsum += pos[j] * w;
                if i != j {
                    nbr_lists[i].push(j as u16);
                }
            }
        }
        let xbar = if wsum > 1e-6 {
            xi * (1.0 - lambda_smooth) + (xsum / wsum) * lambda_smooth
        } else {
            xi
        };
        smoothed.push(xbar);
    }

    // 2. Weighted 3x3 covariance + nalgebra 3x3 SVD
    let mut ellipsoids = Vec::with_capacity(n);
    for i in 0..n {
        let xbar = smoothed[i];
        let nbrs = &nbr_lists[i];
        let is_iso = unsafe { skin_bh_is_isolated(nbrs.len() as i32, 7) } != 0;

        if is_iso {
            let inv_h = 1.0 / (kn * h_iso);
            ellipsoids.push(AnisotropicEllipsoid {
                center: xbar,
                g_rows: [
                    Vec3::new(inv_h, 0.0, 0.0),
                    Vec3::new(0.0, inv_h, 0.0),
                    Vec3::new(0.0, 0.0, inv_h),
                ],
                det_g: inv_h * inv_h * inv_h,
                radius_bound: kn * h_iso,
                stretch_ratio: 1.0,
            });
            continue;
        }

        let mut cov = Matrix3::<f32>::zeros();
        let mut wsum = 0.0f32;
        for &ju in nbrs.iter() {
            let j = ju as usize;
            let diff = pos[j] - xbar;
            let r = diff.length();
            let w = cov_weight(r, rs);
            if w > 0.0 {
                wsum += w;
                cov[(0, 0)] += w * diff.x * diff.x;
                cov[(0, 1)] += w * diff.x * diff.y;
                cov[(0, 2)] += w * diff.x * diff.z;
                cov[(1, 1)] += w * diff.y * diff.y;
                cov[(1, 2)] += w * diff.y * diff.z;
                cov[(2, 2)] += w * diff.z * diff.z;
            }
        }
        cov[(1, 0)] = cov[(0, 1)];
        cov[(2, 0)] = cov[(0, 2)];
        cov[(2, 1)] = cov[(1, 2)];

        if wsum > 1e-6 {
            cov /= wsum;
        }

        // Full 3x3 SVD via nalgebra
        let svd = cov.svd(true, true);
        let u = svd.u.unwrap_or_else(Matrix3::identity);
        let svals = svd.singular_values;

        let s0 = svals[0].max(1e-6);
        let s_floor = s0 / kr;
        let sig0 = (ks * s0.sqrt()).clamp(0.45 * h_iso, 1.85 * h_iso);
        let sig1 = (ks * svals[1].max(s_floor).sqrt()).clamp(0.45 * h_iso, 1.85 * h_iso);
        let sig2 = (ks * svals[2].max(s_floor).sqrt()).clamp(0.45 * h_iso, 1.85 * h_iso);

        let inv_sig = Matrix3::from_diagonal(&nalgebra::Vector3::new(
            1.0 / sig0,
            1.0 / sig1,
            1.0 / sig2,
        ));
        let g_mat = u * inv_sig * u.transpose();
        let det_g = (1.0 / (sig0 * sig1 * sig2)).max(1.0);
        let r_bound = sig0.max(sig1).max(sig2) * 1.05;

        ellipsoids.push(AnisotropicEllipsoid {
            center: xbar,
            g_rows: [
                Vec3::new(g_mat[(0, 0)], g_mat[(0, 1)], g_mat[(0, 2)]),
                Vec3::new(g_mat[(1, 0)], g_mat[(1, 1)], g_mat[(1, 2)]),
                Vec3::new(g_mat[(2, 0)], g_mat[(2, 1)], g_mat[(2, 2)]),
            ],
            det_g,
            radius_bound: r_bound,
            stretch_ratio: sig0 / sig2.max(1e-6),
        });
    }

    ellipsoids
}

/// Splats anisotropic ellipsoid kernels into secondary Memory 1 ($field_mem)
/// using Wasm 3.0 relaxed-SIMD f32x4_relaxed_madd for G_i * dx evaluation.
pub fn splat_and_extract_surface(ellipsoids: &[AnisotropicEllipsoid]) -> (u32, u32, u64) {
    unsafe { skin_mm_reset(GRID_TOTAL as i32) };

    let mut total_hits = 0u32;
    let norm_const = 315.0 / (64.0 * core::f32::consts::PI) * 0.00055;

    for e in ellipsoids {
        let r = e.radius_bound;
        let x0 = (((e.center.x - r) / GRID_DX).floor() as i32).clamp(0, GRID_N as i32 - 1);
        let x1 = (((e.center.x + r) / GRID_DX).ceil() as i32).clamp(0, GRID_N as i32 - 1);
        let y0 = (((e.center.y - r) / GRID_DX).floor() as i32).clamp(0, GRID_N as i32 - 1);
        let y1 = (((e.center.y + r) / GRID_DX).ceil() as i32).clamp(0, GRID_N as i32 - 1);
        let z0 = (((e.center.z - r) / GRID_DX).floor() as i32).clamp(0, GRID_N as i32 - 1);
        let z1 = (((e.center.z + r) / GRID_DX).ceil() as i32).clamp(0, GRID_N as i32 - 1);

        let col0 = f32x4(e.g_rows[0].x, e.g_rows[1].x, e.g_rows[2].x, 0.0);
        let col1 = f32x4(e.g_rows[0].y, e.g_rows[1].y, e.g_rows[2].y, 0.0);
        let col2 = f32x4(e.g_rows[0].z, e.g_rows[1].z, e.g_rows[2].z, 0.0);
        let w_scale = norm_const * e.det_g;

        for gz in z0..=z1 {
            let dz = (gz as f32 + 0.5) * GRID_DX - e.center.z;
            let vdz = f32x4_splat(dz);
            for gy in y0..=y1 {
                let dy = (gy as f32 + 0.5) * GRID_DX - e.center.y;
                let vdy = f32x4_splat(dy);
                let yz_vec = f32x4_relaxed_madd(col1, vdy, f32x4_relaxed_madd(col2, vdz, f32x4_splat(0.0)));
                for gx in x0..=x1 {
                    let dx = (gx as f32 + 0.5) * GRID_DX - e.center.x;
                    let gdx = f32x4_relaxed_madd(col0, f32x4_splat(dx), yz_vec);
                    let qx = f32x4_extract_lane::<0>(gdx);
                    let qy = f32x4_extract_lane::<1>(gdx);
                    let qz = f32x4_extract_lane::<2>(gdx);
                    let q2 = qx * qx + qy * qy + qz * qz;
                    let vid = (gz * (GRID_N as i32) + gy) * (GRID_N as i32) + gx;
                    let hit = unsafe { skin_mm_splat(vid, q2, w_scale) };
                    total_hits += hit as u32;
                }
            }
        }
    }

    // Marching-cubes surface cell classification over Memory 1 scalar field
    let iso = 0.45f32;
    let mut surf_cells = 0u32;
    for gz in 0..(GRID_N as i32 - 1) {
        for gy in 0..(GRID_N as i32 - 1) {
            for gx in 0..(GRID_N as i32 - 1) {
                let corners = [
                    (gz * 24 + gy) * 24 + gx,
                    (gz * 24 + gy) * 24 + (gx + 1),
                    (gz * 24 + (gy + 1)) * 24 + (gx + 1),
                    (gz * 24 + (gy + 1)) * 24 + gx,
                    ((gz + 1) * 24 + gy) * 24 + gx,
                    ((gz + 1) * 24 + gy) * 24 + (gx + 1),
                    ((gz + 1) * 24 + (gy + 1)) * 24 + (gx + 1),
                    ((gz + 1) * 24 + (gy + 1)) * 24 + gx,
                ];
                let mut mask = 0i32;
                for (bit, &cid) in corners.iter().enumerate() {
                    let val = unsafe { skin_mm_load_voxel(cid) };
                    if val >= iso {
                        mask |= 1 << bit;
                    }
                }
                unsafe { skin_mm_classify_cell(mask) };
                if mask != 0 && mask != 255 {
                    surf_cells += 1;
                }
            }
        }
    }

    let mm_dig = unsafe { skin_mm_digest(GRID_TOTAL as i32) };
    (total_hits, surf_cells, mm_dig)
}
