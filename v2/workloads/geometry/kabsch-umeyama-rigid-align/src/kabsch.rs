use alloc::vec::Vec;
use core::arch::wasm32::*;
use glam::{Mat3, Quat, Vec3, Vec3A};

use crate::svd3::{det3, jacobi_svd3};

pub struct AlignResult {
    pub rotation: Mat3,
    pub translation: Vec3,
    pub scale: f64,
    pub rmsd_before: f64,
    pub rmsd_after: f64,
    pub svd_recon_err: f64,
    pub ortho_err: f64,
    pub det_r: f64,
    pub quantized_hash: u64,
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

pub fn generate_point_cloud(n: usize, kind: u32, seed: u64) -> Vec<Vec3A> {
    let mut pts = Vec::with_capacity(n);
    let mut st = seed;
    for i in 0..n {
        let t = (i as f32) / (n as f32);
        let r1 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let r2 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let r3 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let p = match kind {
            0 => {
                // Alpha-helix backbone + sidechain jitter
                let ang = t * 18.0;
                Vec3A::new(
                    2.4 * libm::cosf(ang) + 0.35 * r1,
                    (t - 0.5) * 9.0 + 0.25 * r2,
                    2.4 * libm::sinf(ang) + 0.35 * r3,
                )
            }
            1 => {
                // Toroidal point cloud
                let u = t * 6.2831855 * 7.0;
                let v = t * 6.2831855 * 19.0;
                let rr = 3.2 + 1.1 * libm::cosf(v);
                Vec3A::new(
                    rr * libm::cosf(u) + 0.1 * r1,
                    1.1 * libm::sinf(v) + 0.1 * r2,
                    rr * libm::sinf(u) + 0.1 * r3,
                )
            }
            _ => {
                // Nearly flat tilted lattice (tests near-singular rank-2 covariance)
                let gx = ((i % 20) as f32 - 9.5) * 0.45;
                let gy = ((i / 20) as f32 - 9.5) * 0.45;
                Vec3A::new(gx + 0.08 * r1, gy + 0.08 * r2, 0.04 * (gx - gy) + 0.02 * r3)
            }
        };
        pts.push(p);
    }
    pts
}

pub fn transform_cloud(
    src: &[Vec3A],
    rot: Quat,
    scale: f32,
    trans: Vec3,
    noise_amp: f32,
    seed: u64,
) -> Vec<Vec3A> {
    let mut out = Vec::with_capacity(src.len());
    let mut st = seed;
    let rot_mat = Mat3::from_quat(rot);
    for &p in src {
        let r1 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let r2 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let r3 = ((splitmix64(&mut st) & 0xFFFF) as f32) / 65535.0 - 0.5;
        let noise = Vec3A::new(r1, r2, r3) * noise_amp;
        let q = Vec3A::from(rot_mat * (Vec3::from(p) * scale) + trans) + noise;
        out.push(q);
    }
    out
}

#[inline]
unsafe fn vec3a_to_v128(v: Vec3A) -> v128 {
    let a = v.to_array();
    f32x4(a[0], a[1], a[2], 0.0)
}

#[inline]
unsafe fn v128_lanes_xyz(v: v128) -> (f32, f32, f32) {
    (
        f32x4_extract_lane::<0>(v),
        f32x4_extract_lane::<1>(v),
        f32x4_extract_lane::<2>(v),
    )
}

#[inline]
fn v128_dot3(a: v128, b: v128) -> f32 {
    let prod = f32x4_mul(a, b);
    f32x4_extract_lane::<0>(prod) + f32x4_extract_lane::<1>(prod) + f32x4_extract_lane::<2>(prod)
}

pub fn kabsch_umeyama_align(
    src: &[Vec3A],
    dst: &[Vec3A],
    estimate_scale: bool,
) -> AlignResult {
    let n = src.len();
    let inv_n = 1.0 / (n as f64);

    // 1. SIMD centroid accumulation
    let (mu_p, mu_q) = unsafe {
        let mut sp = f32x4_splat(0.0);
        let mut sq = f32x4_splat(0.0);
        for i in 0..n {
            sp = f32x4_add(sp, vec3a_to_v128(src[i]));
            sq = f32x4_add(sq, vec3a_to_v128(dst[i]));
        }
        let (px, py, pz) = v128_lanes_xyz(sp);
        let (qx, qy, qz) = v128_lanes_xyz(sq);
        (
            [px as f64 * inv_n, py as f64 * inv_n, pz as f64 * inv_n],
            [qx as f64 * inv_n, qy as f64 * inv_n, qz as f64 * inv_n],
        )
    };

    // 2. SIMD variance and 3x3 cross-covariance H = (1/N) sum (q_i - mu_q)(p_i - mu_p)^T
    let mut h = [[0.0f64; 3]; 3];
    let mut var_p = 0.0f64;
    let mut rmsd_before_sum = 0.0f64;

    unsafe {
        let vmu_p = f32x4(mu_p[0] as f32, mu_p[1] as f32, mu_p[2] as f32, 0.0);
        let vmu_q = f32x4(mu_q[0] as f32, mu_q[1] as f32, mu_q[2] as f32, 0.0);
        for i in 0..n {
            let vp = vec3a_to_v128(src[i]);
            let vq = vec3a_to_v128(dst[i]);
            let dp = f32x4_sub(vp, vmu_p);
            let dq = f32x4_sub(vq, vmu_q);
            let diff = f32x4_sub(vp, vq);
            let dp2 = f32x4_mul(dp, dp);
            let d2 = f32x4_mul(diff, diff);

            let (dx, dy, dz) = v128_lanes_xyz(dp);
            let (qx, qy, qz) = v128_lanes_xyz(dq);
            let (p0, p1, p2) = v128_lanes_xyz(dp2);
            let (e0, e1, e2) = v128_lanes_xyz(d2);

            var_p += (p0 as f64) + (p1 as f64) + (p2 as f64);
            rmsd_before_sum += (e0 as f64) + (e1 as f64) + (e2 as f64);

            let dxf = dx as f64;
            let dyf = dy as f64;
            let dzf = dz as f64;
            let qxf = qx as f64;
            let qyf = qy as f64;
            let qzf = qz as f64;

            h[0][0] += qxf * dxf;
            h[0][1] += qxf * dyf;
            h[0][2] += qxf * dzf;
            h[1][0] += qyf * dxf;
            h[1][1] += qyf * dyf;
            h[1][2] += qyf * dzf;
            h[2][0] += qzf * dxf;
            h[2][1] += qzf * dyf;
            h[2][2] += qzf * dzf;
        }
    }

    var_p *= inv_n;
    for r in 0..3 {
        for c in 0..3 {
            h[r][c] *= inv_n;
        }
    }

    // 3. 3x3 Jacobi SVD of H = U * Sigma * V^T
    let svd = jacobi_svd3(h);

    let mut svd_recon_err = 0.0;
    for r in 0..3 {
        for c in 0..3 {
            let mut recon = 0.0;
            for k in 0..3 {
                recon += svd.u[r][k] * svd.s[k] * svd.v[c][k];
            }
            let diff = recon - h[r][c];
            svd_recon_err += diff * diff;
        }
    }
    svd_recon_err = libm::sqrt(svd_recon_err);

    // 4. Umeyama reflection correction: S = diag(1, 1, sign(det(U)*det(V)))
    let d_sign = if det3(&svd.u) * det3(&svd.v) < 0.0 {
        -1.0
    } else {
        1.0
    };
    let s_mat = [1.0, 1.0, d_sign];

    let mut r_mat = [[0.0f64; 3]; 3];
    for r in 0..3 {
        for c in 0..3 {
            let mut sum = 0.0;
            for k in 0..3 {
                sum += svd.u[r][k] * s_mat[k] * svd.v[c][k];
            }
            r_mat[r][c] = sum;
        }
    }

    let scale = if estimate_scale && var_p > 1e-12 {
        (svd.s[0] * s_mat[0] + svd.s[1] * s_mat[1] + svd.s[2] * s_mat[2]) / var_p
    } else {
        1.0
    };

    let t_vec = [
        mu_q[0] - scale * (r_mat[0][0] * mu_p[0] + r_mat[0][1] * mu_p[1] + r_mat[0][2] * mu_p[2]),
        mu_q[1] - scale * (r_mat[1][0] * mu_p[0] + r_mat[1][1] * mu_p[1] + r_mat[1][2] * mu_p[2]),
        mu_q[2] - scale * (r_mat[2][0] * mu_p[0] + r_mat[2][1] * mu_p[1] + r_mat[2][2] * mu_p[2]),
    ];

    // Orthogonality check ||R^T R - I||_F and det(R)
    let mut ortho_err = 0.0;
    for i in 0..3 {
        for j in 0..3 {
            let mut dot = 0.0;
            for k in 0..3 {
                dot += r_mat[k][i] * r_mat[k][j];
            }
            let target = if i == j { 1.0 } else { 0.0 };
            let d = dot - target;
            ortho_err += d * d;
        }
    }
    ortho_err = libm::sqrt(ortho_err);
    let det_r = det3(&r_mat);

    let rot_glam = Mat3::from_cols(
        Vec3::new(r_mat[0][0] as f32, r_mat[1][0] as f32, r_mat[2][0] as f32),
        Vec3::new(r_mat[0][1] as f32, r_mat[1][1] as f32, r_mat[2][1] as f32),
        Vec3::new(r_mat[0][2] as f32, r_mat[1][2] as f32, r_mat[2][2] as f32),
    );
    let trans_glam = Vec3::new(t_vec[0] as f32, t_vec[1] as f32, t_vec[2] as f32);

    // 5. Evaluate aligned RMSD and quantize aligned points with i32x4_trunc_sat_f32x4
    let mut rmsd_after_sum = 0.0f64;
    let mut qhash = 14695981039346656037u64;
    let row0 = f32x4(r_mat[0][0] as f32, r_mat[0][1] as f32, r_mat[0][2] as f32, 0.0);
    let row1 = f32x4(r_mat[1][0] as f32, r_mat[1][1] as f32, r_mat[1][2] as f32, 0.0);
    let row2 = f32x4(r_mat[2][0] as f32, r_mat[2][1] as f32, r_mat[2][2] as f32, 0.0);
    let v_scale = f32x4_splat(scale as f32);
    let v_trans = f32x4(trans_glam.x, trans_glam.y, trans_glam.z, 0.0);
    let v_qmul = f32x4_splat(1000.0);

    for i in 0..n {
        unsafe {
            let p = vec3a_to_v128(src[i]);
            let q = vec3a_to_v128(dst[i]);
            let rx = v128_dot3(row0, p);
            let ry = v128_dot3(row1, p);
            let rz = v128_dot3(row2, p);
            let aligned = f32x4_add(f32x4_mul(f32x4(rx, ry, rz, 0.0), v_scale), v_trans);
            let err = f32x4_sub(aligned, q);
            let err2 = f32x4_mul(err, err);
            let (ex, ey, ez) = v128_lanes_xyz(err2);
            rmsd_after_sum += (ex as f64) + (ey as f64) + (ez as f64);

            if (i & 7) == 0 {
                let sat = i32x4_trunc_sat_f32x4(f32x4_mul(aligned, v_qmul));
                qhash = fnv1a64(qhash, i64x2_extract_lane::<0>(sat) as u64);
                qhash = fnv1a64(qhash, i64x2_extract_lane::<1>(sat) as u64);
            }
        }
    }

    AlignResult {
        rotation: rot_glam,
        translation: trans_glam,
        scale,
        rmsd_before: libm::sqrt(rmsd_before_sum * inv_n),
        rmsd_after: libm::sqrt(rmsd_after_sum * inv_n),
        svd_recon_err,
        ortho_err,
        det_r,
        quantized_hash: qhash,
    }
}
