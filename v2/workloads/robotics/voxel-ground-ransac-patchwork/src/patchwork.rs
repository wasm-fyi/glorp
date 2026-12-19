use core::arch::wasm32::*;
use glam::Vec3;
use crate::lidar_synth::LidarPoint;

const NUM_ZONES: usize = 4;
const ZONE_R_MIN: [f32; NUM_ZONES] = [2.7, 12.36, 22.02, 41.34];
const ZONE_R_MAX: [f32; NUM_ZONES] = [12.36, 22.02, 41.34, 80.0];
const ZONE_NR: [usize; NUM_ZONES] = [2, 4, 4, 4];
const ZONE_NTHETA: [usize; NUM_ZONES] = [16, 32, 54, 32];

#[derive(Clone, Copy)]
pub struct PlaneModel {
    pub normal: Vec3,
    pub mean: Vec3,
    pub flatness: f32,
    pub valid_ground: bool,
}

pub struct PatchworkResult {
    pub ground_flags: Vec<u8>,
    pub ground_count: usize,
    pub obstacle_count: usize,
    pub valid_bins: usize,
    pub normal_hash_acc: u64,
}

/// Exact 3x3 symmetric Jacobi eigensolver returning (smallest_eigenvalue, smallest_eigenvector, trace).
fn smallest_eig_3x3(cov: [[f32; 3]; 3]) -> (f32, Vec3, f32) {
    let mut a = cov;
    let mut v = [[1.0f32, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    let trace = a[0][0] + a[1][1] + a[2][2];

    for _ in 0..8 {
        for p in 0..2 {
            for q in (p + 1)..3 {
                let apq = a[p][q];
                if libm::fabsf(apq) < 1e-10 {
                    continue;
                }
                let tau = (a[q][q] - a[p][p]) / (2.0 * apq);
                let t = if tau >= 0.0 {
                    1.0 / (tau + libm::sqrtf(1.0 + tau * tau))
                } else {
                    -1.0 / (-tau + libm::sqrtf(1.0 + tau * tau))
                };
                let c = 1.0 / libm::sqrtf(1.0 + t * t);
                let s = t * c;

                a[p][p] -= t * apq;
                a[q][q] += t * apq;
                a[p][q] = 0.0;
                a[q][p] = 0.0;

                for r in 0..3 {
                    if r != p && r != q {
                        let arp = a[r][p];
                        let arq = a[r][q];
                        a[r][p] = c * arp - s * arq;
                        a[p][r] = a[r][p];
                        a[r][q] = s * arp + c * arq;
                        a[q][r] = a[r][q];
                    }
                    let vrp = v[r][p];
                    let vrq = v[r][q];
                    v[r][p] = c * vrp - s * vrq;
                    v[r][q] = s * vrp + c * vrq;
                }
            }
        }
    }

    let mut min_i = 0;
    if a[1][1] < a[min_i][min_i] {
        min_i = 1;
    }
    if a[2][2] < a[min_i][min_i] {
        min_i = 2;
    }

    let mut n = Vec3::new(v[0][min_i], v[1][min_i], v[2][min_i]);
    let len = n.length();
    if len > 1e-8 {
        n /= len;
    } else {
        n = Vec3::Z;
    }
    if n.z < 0.0 {
        n = -n;
    }
    (a[min_i][min_i].max(0.0), n, trace.max(1e-9))
}

fn fit_pca_plane(pts: &[LidarPoint], indices: &[usize]) -> Option<PlaneModel> {
    if indices.len() < 4 {
        return None;
    }

    // 1. Lowest Point Representative (LPR) seed extraction
    let mut zs: Vec<f32> = indices.iter().map(|&idx| pts[idx].pos.z).collect();
    let n_lpr = zs.len().min(12);
    zs.select_nth_unstable_by(n_lpr - 1, |a, b| a.total_cmp(b));
    let mut z_lpr = 0.0f32;
    for &z in &zs[..n_lpr] {
        z_lpr += z;
    }
    z_lpr /= n_lpr as f32;

    let mut seeds: Vec<usize> = Vec::with_capacity(indices.len());
    for &idx in indices {
        if pts[idx].pos.z <= z_lpr + 0.35 {
            seeds.push(idx);
        }
    }
    if seeds.len() < 3 {
        return None;
    }

    let mut normal = Vec3::Z;
    let mut mean = Vec3::ZERO;
    let mut eig_min = 0.0f32;
    let mut trace = 1.0f32;

    // 2. Iterative 3x3 Covariance PCA refinement (3 iterations)
    for iter in 0..3 {
        if seeds.len() < 3 {
            break;
        }
        let mut sum = Vec3::ZERO;
        for &idx in &seeds {
            sum += pts[idx].pos;
        }
        mean = sum / (seeds.len() as f32);

        let mut cov = [[0.0f32; 3]; 3];
        for &idx in &seeds {
            let d = pts[idx].pos - mean;
            cov[0][0] += d.x * d.x;
            cov[0][1] += d.x * d.y;
            cov[0][2] += d.x * d.z;
            cov[1][1] += d.y * d.y;
            cov[1][2] += d.y * d.z;
            cov[2][2] += d.z * d.z;
        }
        let inv_n = 1.0 / (seeds.len() as f32);
        cov[0][0] *= inv_n;
        cov[0][1] *= inv_n;
        cov[0][2] *= inv_n;
        cov[1][0] = cov[0][1];
        cov[1][1] *= inv_n;
        cov[1][2] *= inv_n;
        cov[2][0] = cov[0][2];
        cov[2][1] = cov[1][2];
        cov[2][2] *= inv_n;

        let (emin, n, tr) = smallest_eig_3x3(cov);
        eig_min = emin;
        normal = n;
        trace = tr;

        if iter < 2 {
            seeds.clear();
            let th_dist = if iter == 0 { 0.22 } else { 0.16 };
            for &idx in indices {
                let d = normal.dot(pts[idx].pos - mean);
                if libm::fabsf(d) < th_dist {
                    seeds.push(idx);
                }
            }
        }
    }

    let uprightness = normal.z;
    let flatness = eig_min / trace;
    let valid_ground = uprightness > 0.78 && flatness < 0.045 && mean.z < -0.5;

    Some(PlaneModel {
        normal,
        mean,
        flatness,
        valid_ground,
    })
}

pub fn segment_patchwork(pts: &[LidarPoint]) -> PatchworkResult {
    let mut zone_offsets = [0usize; NUM_ZONES + 1];
    for z in 0..NUM_ZONES {
        zone_offsets[z + 1] = zone_offsets[z] + ZONE_NR[z] * ZONE_NTHETA[z];
    }
    let total_bins = zone_offsets[NUM_ZONES];
    let mut bins: Vec<Vec<usize>> = vec![Vec::new(); total_bins];

    let tau = core::f32::consts::TAU;
    for (idx, pt) in pts.iter().enumerate() {
        let r = libm::sqrtf(pt.pos.x * pt.pos.x + pt.pos.y * pt.pos.y);
        if r < ZONE_R_MIN[0] || r > ZONE_R_MAX[NUM_ZONES - 1] {
            continue;
        }
        let mut z = 0;
        while z + 1 < NUM_ZONES && r >= ZONE_R_MAX[z] {
            z += 1;
        }
        let r_span = ZONE_R_MAX[z] - ZONE_R_MIN[z];
        let mut r_idx = (((r - ZONE_R_MIN[z]) / r_span) * (ZONE_NR[z] as f32)) as usize;
        if r_idx >= ZONE_NR[z] {
            r_idx = ZONE_NR[z] - 1;
        }
        let mut theta = libm::atan2f(pt.pos.y, pt.pos.x);
        if theta < 0.0 {
            theta += tau;
        }
        let mut th_idx = ((theta / tau) * (ZONE_NTHETA[z] as f32)) as usize;
        if th_idx >= ZONE_NTHETA[z] {
            th_idx = ZONE_NTHETA[z] - 1;
        }
        let bin_id = zone_offsets[z] + r_idx * ZONE_NTHETA[z] + th_idx;
        bins[bin_id].push(idx);
    }

    let mut ground_flags = vec![0u8; pts.len()];
    let mut valid_bins = 0usize;
    let mut normal_hash_acc = 14695981039346656037u64;

    for bin in &bins {
        if bin.len() < 4 {
            continue;
        }
        if let Some(model) = fit_pca_plane(pts, bin) {
            if model.valid_ground {
                valid_bins += 1;

                // SIMD128 quantized normal digest using saturating f32->i32 conversion
                let vn = f32x4(
                    model.normal.x * 10000.0,
                    model.normal.y * 10000.0,
                    model.normal.z * 10000.0,
                    model.flatness * 100000.0,
                );
                let qn = i32x4_trunc_sat_f32x4(vn);
                let q0 = i32x4_extract_lane::<0>(qn) as u32 as u64;
                let q1 = i32x4_extract_lane::<1>(qn) as u32 as u64;
                let q2 = i32x4_extract_lane::<2>(qn) as u32 as u64;
                let q3 = i32x4_extract_lane::<3>(qn) as u32 as u64;
                normal_hash_acc = (normal_hash_acc ^ (q0 | (q1 << 32))).wrapping_mul(1099511628211);
                normal_hash_acc = (normal_hash_acc ^ (q2 | (q3 << 32))).wrapping_mul(1099511628211);

                // Vectorized batch distance evaluation over 4 points at a time
                let nx = f32x4_splat(model.normal.x);
                let ny = f32x4_splat(model.normal.y);
                let nz = f32x4_splat(model.normal.z);
                let d_plane = f32x4_splat(model.normal.dot(model.mean));
                let th = f32x4_splat(0.16);

                let mut k = 0;
                while k + 4 <= bin.len() {
                    let p0 = pts[bin[k]].pos;
                    let p1 = pts[bin[k + 1]].pos;
                    let p2 = pts[bin[k + 2]].pos;
                    let p3 = pts[bin[k + 3]].pos;

                    let vx = f32x4(p0.x, p1.x, p2.x, p3.x);
                    let vy = f32x4(p0.y, p1.y, p2.y, p3.y);
                    let vz = f32x4(p0.z, p1.z, p2.z, p3.z);

                    let dot = f32x4_add(
                        f32x4_add(f32x4_mul(vx, nx), f32x4_mul(vy, ny)),
                        f32x4_mul(vz, nz),
                    );
                    let dist = f32x4_abs(f32x4_sub(dot, d_plane));
                    let mask = f32x4_lt(dist, th);
                    let bits = i32x4_bitmask(mask);

                    if (bits & 1) != 0 { ground_flags[bin[k]] = 1; }
                    if (bits & 2) != 0 { ground_flags[bin[k + 1]] = 1; }
                    if (bits & 4) != 0 { ground_flags[bin[k + 2]] = 1; }
                    if (bits & 8) != 0 { ground_flags[bin[k + 3]] = 1; }
                    k += 4;
                }
                while k < bin.len() {
                    let d = libm::fabsf(model.normal.dot(pts[bin[k]].pos - model.mean));
                    if d < 0.16 {
                        ground_flags[bin[k]] = 1;
                    }
                    k += 1;
                }
            }
        }
    }

    let ground_count = ground_flags.iter().filter(|&&f| f == 1).count();
    let obstacle_count = ground_flags.len() - ground_count;

    PatchworkResult {
        ground_flags,
        ground_count,
        obstacle_count,
        valid_bins,
        normal_hash_acc,
    }
}
