use core::arch::wasm32::*;
use glam::{EulerRot, Mat3, Vec3};

#[derive(Clone, Copy)]
pub struct Obb {
    pub center: Vec3,
    pub axes: Mat3, // orthonormal columns u0, u1, u2
    pub half: Vec3, // half-extents (e0, e1, e2)
}

/// SoA 4-wide OBB packet for SIMD128 15-axis SAT evaluation.
#[repr(C, align(16))]
pub struct ObbPacket4 {
    pub cx: v128,
    pub cy: v128,
    pub cz: v128,
    /// Rotation columns (axis 0, 1, 2) each with (x, y, z) across 4 boxes.
    pub ux: [v128; 3],
    pub uy: [v128; 3],
    pub uz: [v128; 3],
    /// Half-extents (e0, e1, e2) across 4 boxes.
    pub h: [v128; 3],
}

pub struct SatBatchResult {
    /// Bit `k` (0..4) is 1 iff box A overlaps box B[k].
    pub overlap_mask: u32,
    /// Minimum penetration depth (positive when overlapping, negative gap when separated).
    pub min_margin: [f32; 4],
    /// Winning axis index (0..15) for each of the 4 lanes.
    pub best_axis: [i32; 4],
}

#[inline(always)]
fn dot3_soa(ax: v128, ay: v128, az: v128, bx: v128, by: v128, bz: v128) -> v128 {
    let p0 = f32x4_mul(ax, bx);
    let p1 = f32x4_mul(ay, by);
    let p2 = f32x4_mul(az, bz);
    f32x4_add(f32x4_add(p0, p1), p2)
}

#[inline(always)]
fn update_axis(
    axis_id: i32,
    ra: v128,
    rb: v128,
    dist: v128,
    min_margin: &mut v128,
    best_axis: &mut v128,
    sep_mask: &mut v128,
) {
    let margin = f32x4_sub(f32x4_add(ra, rb), dist);
    let is_sep = f32x4_lt(margin, f32x4_splat(0.0));
    *sep_mask = v128_or(*sep_mask, is_sep);
    let better = f32x4_lt(margin, *min_margin);
    *min_margin = v128_bitselect(margin, *min_margin, better);
    *best_axis = v128_bitselect(i32x4_splat(axis_id), *best_axis, better);
}

impl ObbPacket4 {
    pub fn from_obbs(b: &[Obb; 4]) -> Self {
        Self {
            cx: f32x4(b[0].center.x, b[1].center.x, b[2].center.x, b[3].center.x),
            cy: f32x4(b[0].center.y, b[1].center.y, b[2].center.y, b[3].center.y),
            cz: f32x4(b[0].center.z, b[1].center.z, b[2].center.z, b[3].center.z),
            ux: [
                f32x4(b[0].axes.x_axis.x, b[1].axes.x_axis.x, b[2].axes.x_axis.x, b[3].axes.x_axis.x),
                f32x4(b[0].axes.y_axis.x, b[1].axes.y_axis.x, b[2].axes.y_axis.x, b[3].axes.y_axis.x),
                f32x4(b[0].axes.z_axis.x, b[1].axes.z_axis.x, b[2].axes.z_axis.x, b[3].axes.z_axis.x),
            ],
            uy: [
                f32x4(b[0].axes.x_axis.y, b[1].axes.x_axis.y, b[2].axes.x_axis.y, b[3].axes.x_axis.y),
                f32x4(b[0].axes.y_axis.y, b[1].axes.y_axis.y, b[2].axes.y_axis.y, b[3].axes.y_axis.y),
                f32x4(b[0].axes.z_axis.y, b[1].axes.z_axis.y, b[2].axes.z_axis.y, b[3].axes.z_axis.y),
            ],
            uz: [
                f32x4(b[0].axes.x_axis.z, b[1].axes.x_axis.z, b[2].axes.x_axis.z, b[3].axes.x_axis.z),
                f32x4(b[0].axes.y_axis.z, b[1].axes.y_axis.z, b[2].axes.y_axis.z, b[3].axes.y_axis.z),
                f32x4(b[0].axes.z_axis.z, b[1].axes.z_axis.z, b[2].axes.z_axis.z, b[3].axes.z_axis.z),
            ],
            h: [
                f32x4(b[0].half.x, b[1].half.x, b[2].half.x, b[3].half.x),
                f32x4(b[0].half.y, b[1].half.y, b[2].half.y, b[3].half.y),
                f32x4(b[0].half.z, b[1].half.z, b[2].half.z, b[3].half.z),
            ],
        }
    }
}

/// Tests one query OBB `a` against 4 candidate OBBs `b` in parallel across all 15 SAT axes.
pub fn sat_obb_15axis_simd(a: &Obb, b: &ObbPacket4) -> SatBatchResult {
    let ax = [
        f32x4_splat(a.axes.x_axis.x),
        f32x4_splat(a.axes.y_axis.x),
        f32x4_splat(a.axes.z_axis.x),
    ];
    let ay = [
        f32x4_splat(a.axes.x_axis.y),
        f32x4_splat(a.axes.y_axis.y),
        f32x4_splat(a.axes.z_axis.y),
    ];
    let az = [
        f32x4_splat(a.axes.x_axis.z),
        f32x4_splat(a.axes.y_axis.z),
        f32x4_splat(a.axes.z_axis.z),
    ];
    let ea = [
        f32x4_splat(a.half.x),
        f32x4_splat(a.half.y),
        f32x4_splat(a.half.z),
    ];

    // Translation vector in world space, then projected onto A's local frame.
    let dx = f32x4_sub(b.cx, f32x4_splat(a.center.x));
    let dy = f32x4_sub(b.cy, f32x4_splat(a.center.y));
    let dz = f32x4_sub(b.cz, f32x4_splat(a.center.z));
    let t = [
        dot3_soa(dx, dy, dz, ax[0], ay[0], az[0]),
        dot3_soa(dx, dy, dz, ax[1], ay[1], az[1]),
        dot3_soa(dx, dy, dz, ax[2], ay[2], az[2]),
    ];

    // Rotation matrix R[i][j] = A_i . B_j and AbsR[i][j] = |R[i][j]| + eps
    let eps = f32x4_splat(1e-6);
    let mut r = [[eps; 3]; 3];
    let mut abs_r = [[eps; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            let rij = dot3_soa(ax[i], ay[i], az[i], b.ux[j], b.uy[j], b.uz[j]);
            r[i][j] = rij;
            abs_r[i][j] = f32x4_add(f32x4_abs(rij), eps);
        }
    }

    let mut min_margin = f32x4_splat(1e30);
    let mut best_axis = i32x4_splat(-1);
    let mut sep_mask = i32x4_splat(0);

    // Axes 0..3: L = A0, A1, A2
    for i in 0..3 {
        let ra = ea[i];
        let rb = f32x4_add(
            f32x4_add(f32x4_mul(b.h[0], abs_r[i][0]), f32x4_mul(b.h[1], abs_r[i][1])),
            f32x4_mul(b.h[2], abs_r[i][2]),
        );
        let dist = f32x4_abs(t[i]);
        update_axis(i as i32, ra, rb, dist, &mut min_margin, &mut best_axis, &mut sep_mask);
    }

    // Axes 3..6: L = B0, B1, B2
    for j in 0..3 {
        let ra = f32x4_add(
            f32x4_add(f32x4_mul(ea[0], abs_r[0][j]), f32x4_mul(ea[1], abs_r[1][j])),
            f32x4_mul(ea[2], abs_r[2][j]),
        );
        let rb = b.h[j];
        let proj = f32x4_add(
            f32x4_add(f32x4_mul(t[0], r[0][j]), f32x4_mul(t[1], r[1][j])),
            f32x4_mul(t[2], r[2][j]),
        );
        let dist = f32x4_abs(proj);
        update_axis((3 + j) as i32, ra, rb, dist, &mut min_margin, &mut best_axis, &mut sep_mask);
    }

    // Axes 6..15: L = A_i x B_j
    let pairs = [(0, 1, 2), (1, 2, 0), (2, 0, 1)];
    let mut axis_id = 6i32;
    for &(i, i1, i2) in &pairs {
        for &(j, j1, j2) in &pairs {
            let ra = f32x4_add(f32x4_mul(ea[i1], abs_r[i2][j]), f32x4_mul(ea[i2], abs_r[i1][j]));
            let rb = f32x4_add(f32x4_mul(b.h[j1], abs_r[i][j2]), f32x4_mul(b.h[j2], abs_r[i][j1]));
            let proj = f32x4_sub(f32x4_mul(t[i2], r[i1][j]), f32x4_mul(t[i1], r[i2][j]));
            let dist = f32x4_abs(proj);
            update_axis(axis_id, ra, rb, dist, &mut min_margin, &mut best_axis, &mut sep_mask);
            axis_id += 1;
        }
    }

    let sep_bits = i32x4_bitmask(sep_mask) as u32;
    let overlap_mask = (!sep_bits) & 0xF;

    SatBatchResult {
        overlap_mask,
        min_margin: [
            f32x4_extract_lane::<0>(min_margin),
            f32x4_extract_lane::<1>(min_margin),
            f32x4_extract_lane::<2>(min_margin),
            f32x4_extract_lane::<3>(min_margin),
        ],
        best_axis: [
            i32x4_extract_lane::<0>(best_axis),
            i32x4_extract_lane::<1>(best_axis),
            i32x4_extract_lane::<2>(best_axis),
            i32x4_extract_lane::<3>(best_axis),
        ],
    }
}

/// Scalar 15-axis SAT reference check for cross-validation.
pub fn sat_obb_15axis_scalar(a: &Obb, b: &Obb) -> bool {
    const EPS: f32 = 1e-6;
    let a_axes = [a.axes.x_axis, a.axes.y_axis, a.axes.z_axis];
    let b_axes = [b.axes.x_axis, b.axes.y_axis, b.axes.z_axis];
    let ea = [a.half.x, a.half.y, a.half.z];
    let eb = [b.half.x, b.half.y, b.half.z];

    let mut r = [[0.0f32; 3]; 3];
    let mut abs_r = [[0.0f32; 3]; 3];
    for i in 0..3 {
        for j in 0..3 {
            r[i][j] = a_axes[i].dot(b_axes[j]);
            abs_r[i][j] = libm::fabsf(r[i][j]) + EPS;
        }
    }

    let d = b.center - a.center;
    let t = [d.dot(a_axes[0]), d.dot(a_axes[1]), d.dot(a_axes[2])];

    for i in 0..3 {
        let ra = ea[i];
        let rb = eb[0] * abs_r[i][0] + eb[1] * abs_r[i][1] + eb[2] * abs_r[i][2];
        if libm::fabsf(t[i]) > ra + rb {
            return false;
        }
    }
    for j in 0..3 {
        let ra = ea[0] * abs_r[0][j] + ea[1] * abs_r[1][j] + ea[2] * abs_r[2][j];
        let rb = eb[j];
        let proj = t[0] * r[0][j] + t[1] * r[1][j] + t[2] * r[2][j];
        if libm::fabsf(proj) > ra + rb {
            return false;
        }
    }
    let idx = [(0, 1, 2), (1, 2, 0), (2, 0, 1)];
    for &(i, i1, i2) in &idx {
        for &(j, j1, j2) in &idx {
            let ra = ea[i1] * abs_r[i2][j] + ea[i2] * abs_r[i1][j];
            let rb = eb[j1] * abs_r[i][j2] + eb[j2] * abs_r[i][j1];
            let proj = t[i2] * r[i1][j] - t[i1] * r[i2][j];
            if libm::fabsf(proj) > ra + rb {
                return false;
            }
        }
    }
    true
}

#[inline]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

#[inline]
pub fn rand_f32(state: &mut u64, lo: f32, hi: f32) -> f32 {
    let u = (splitmix64(state) >> 40) as f32 / 16_777_216.0f32;
    lo + (hi - lo) * u
}

pub fn make_obb(state: &mut u64, spread: f32) -> Obb {
    let center = Vec3::new(
        rand_f32(state, -spread, spread),
        rand_f32(state, -spread, spread),
        rand_f32(state, -spread, spread),
    );
    let yaw = rand_f32(state, -3.1415926, 3.1415926);
    let pitch = rand_f32(state, -1.57, 1.57);
    let roll = rand_f32(state, -3.1415926, 3.1415926);
    let axes = Mat3::from_euler(EulerRot::YXZ, yaw, pitch, roll);
    let half = Vec3::new(
        rand_f32(state, 0.35, 1.85),
        rand_f32(state, 0.35, 1.85),
        rand_f32(state, 0.35, 1.85),
    );
    Obb { center, axes, half }
}
