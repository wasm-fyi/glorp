use glam::{Mat3, Quat, Vec3};

pub const NUM_HOA_CH: usize = 16; // (3 + 1)^2 for 3rd-order HOA

/// Evaluates 3rd-order ACN/SN3D real spherical harmonics directly from a unit
/// Cartesian direction vector `(x, y, z)` (Ambisonic convention: +X front, +Y left, +Z up).
#[inline]
pub fn eval_acn_sn3d(dir: Vec3) -> [f32; NUM_HOA_CH] {
    let d = dir.normalize_or_zero();
    let x = d.x;
    let y = d.y;
    let z = d.z;
    let x2 = x * x;
    let y2 = y * y;
    let z2 = z * z;

    // SN3D normalization constants
    const S3_M3: f32 = 0.790569415; // sqrt(5/8)
    const S3_M2: f32 = 1.936491673; // sqrt(15)/2
    const S3_M1: f32 = 0.612372436; // sqrt(3/8)
    const S2_M2: f32 = 0.866025404; // sqrt(3)/2
    const S2_M1: f32 = 1.732050808; // sqrt(3)

    let mut sh = [0.0f32; NUM_HOA_CH];

    // Order l = 0 (ACN 0)
    sh[0] = 1.0;

    // Order l = 1 (ACN 1..3: Y, Z, X)
    sh[1] = y;
    sh[2] = z;
    sh[3] = x;

    // Order l = 2 (ACN 4..8)
    sh[4] = S2_M1 * x * y;
    sh[5] = S2_M1 * y * z;
    sh[6] = 0.5 * (3.0 * z2 - 1.0);
    sh[7] = S2_M1 * x * z;
    sh[8] = S2_M2 * (x2 - y2);

    // Order l = 3 (ACN 9..15)
    sh[9] = S3_M3 * y * (3.0 * x2 - y2);
    sh[10] = S3_M2 * 2.0 * x * y * z;
    sh[11] = S3_M1 * y * (5.0 * z2 - 1.0);
    sh[12] = 0.5 * z * (5.0 * z2 - 3.0);
    sh[13] = S3_M1 * x * (5.0 * z2 - 1.0);
    sh[14] = S3_M2 * z * (x2 - y2);
    sh[15] = S3_M3 * x * (x2 - 3.0 * y2);

    sh
}

/// Builds a 16x16 block-diagonal 3rd-order Ambisonics rotation matrix from a `glam::Quat`
/// by least-squares projection over a spherical t-design / rotated canonical basis.
/// Orders l=0 (1x1), l=1 (3x3), l=2 (5x5), l=3 (7x7) stay strictly decoupled.
pub struct HoaRotator {
    pub mat: [[f32; NUM_HOA_CH]; NUM_HOA_CH],
}

impl HoaRotator {
    pub fn from_quat(q: Quat) -> Self {
        let mut mat = [[0.0f32; NUM_HOA_CH]; NUM_HOA_CH];
        mat[0][0] = 1.0;

        // Order l = 1 exact rotation in (Y, Z, X) basis from Mat3
        let r3 = Mat3::from_quat(q);
        // Basis vector mapping: ACN 1=Y, 2=Z, 3=X
        let dirs_l1 = [Vec3::Y, Vec3::Z, Vec3::X];
        for (col, &d) in dirs_l1.iter().enumerate() {
            let rd = r3 * d;
            mat[1][1 + col] = rd.y;
            mat[2][1 + col] = rd.z;
            mat[3][1 + col] = rd.x;
        }

        // Order l = 2 (5x5) and l = 3 (7x7) via golden-spiral evaluation + Gram-Schmidt / pinv
        // Using 20 icosahedral directions (exact spherical 5-design for l<=2 and well-conditioned for l=3)
        let dirs = dodeca_directions();
        // Precompute Y_ref[20][16] and Y_rot[20][16]
        let mut y_ref = [[0.0f32; NUM_HOA_CH]; 20];
        let mut y_rot = [[0.0f32; NUM_HOA_CH]; 20];
        for k in 0..20 {
            y_ref[k] = eval_acn_sn3d(dirs[k]);
            y_rot[k] = eval_acn_sn3d(r3 * dirs[k]);
        }

        // Compute per-order Gram matrix G = Y_ref^T * Y_ref and solve via Gauss-Jordan for l=2 (5x5) & l=3 (7x7)
        solve_order_block(&y_ref, &y_rot, 4, 5, &mut mat);
        solve_order_block(&y_ref, &y_rot, 9, 7, &mut mat);

        Self { mat }
    }

    #[inline]
    pub fn rotate(&self, input: &[f32; NUM_HOA_CH]) -> [f32; NUM_HOA_CH] {
        let mut out = [0.0f32; NUM_HOA_CH];
        for row in 0..NUM_HOA_CH {
            out[row] = dot16_simd(&self.mat[row], input);
        }
        out
    }
}

fn solve_order_block(
    y_ref: &[[f32; NUM_HOA_CH]; 20],
    y_rot: &[[f32; NUM_HOA_CH]; 20],
    offset: usize,
    dim: usize,
    out_mat: &mut [[f32; NUM_HOA_CH]; NUM_HOA_CH],
) {
    // Solve G * R^T = Y_ref^T * Y_rot using Gaussian elimination
    let mut aug = [[0.0f32; 14]; 7]; // max dim = 7 -> [G | rhs_col]
    for i in 0..dim {
        for j in 0..dim {
            let mut g = 0.0f32;
            let mut r = 0.0f32;
            for k in 0..20 {
                g += y_ref[k][offset + i] * y_ref[k][offset + j];
                r += y_ref[k][offset + i] * y_rot[k][offset + j];
            }
            aug[i][j] = g;
            aug[i][dim + j] = r;
        }
    }

    for p in 0..dim {
        let inv = 1.0 / aug[p][p];
        for j in p..(2 * dim) {
            aug[p][j] *= inv;
        }
        for i in 0..dim {
            if i != p {
                let f = aug[i][p];
                for j in p..(2 * dim) {
                    aug[i][j] -= f * aug[p][j];
                }
            }
        }
    }

    // Transpose into out_mat so out_col = sum_in mat[row][col] * in[col]
    for row in 0..dim {
        for col in 0..dim {
            out_mat[offset + row][offset + col] = aug[col][dim + row];
        }
    }
}

/// 20-vertex regular dodecahedron directions on the unit sphere (symmetric 3D speaker dome).
pub fn dodeca_directions() -> [Vec3; 20] {
    let phi = 1.618033988749895_f32;
    let inv_phi = 1.0 / phi;
    let raw = [
        Vec3::new(1.0, 1.0, 1.0),
        Vec3::new(1.0, 1.0, -1.0),
        Vec3::new(1.0, -1.0, 1.0),
        Vec3::new(1.0, -1.0, -1.0),
        Vec3::new(-1.0, 1.0, 1.0),
        Vec3::new(-1.0, 1.0, -1.0),
        Vec3::new(-1.0, -1.0, 1.0),
        Vec3::new(-1.0, -1.0, -1.0),
        Vec3::new(0.0, inv_phi, phi),
        Vec3::new(0.0, inv_phi, -phi),
        Vec3::new(0.0, -inv_phi, phi),
        Vec3::new(0.0, -inv_phi, -phi),
        Vec3::new(inv_phi, phi, 0.0),
        Vec3::new(inv_phi, -phi, 0.0),
        Vec3::new(-inv_phi, phi, 0.0),
        Vec3::new(-inv_phi, -phi, 0.0),
        Vec3::new(phi, 0.0, inv_phi),
        Vec3::new(phi, 0.0, -inv_phi),
        Vec3::new(-phi, 0.0, inv_phi),
        Vec3::new(-phi, 0.0, -inv_phi),
    ];
    let mut out = [Vec3::ZERO; 20];
    for (i, v) in raw.iter().enumerate() {
        out[i] = v.normalize();
    }
    out
}

/// 16-element SIMD128 dot product using `f32x4` intrinsics on wasm32.
#[inline]
pub fn dot16_simd(a: &[f32; 16], b: &[f32; 16]) -> f32 {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        use core::arch::wasm32::*;
        let mut acc = f32x4_splat(0.0);
        let ap = a.as_ptr() as *const v128;
        let bp = b.as_ptr() as *const v128;
        for i in 0..4 {
            let va = v128_load(ap.add(i));
            let vb = v128_load(bp.add(i));
            acc = f32x4_add(acc, f32x4_mul(va, vb));
        }
        let s1 = f32x4_add(acc, i32x4_shuffle::<2, 3, 0, 1>(acc, acc));
        let s2 = f32x4_add(s1, i32x4_shuffle::<1, 0, 3, 2>(s1, s1));
        f32x4_extract_lane::<0>(s2)
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0f32;
        for i in 0..16 {
            sum += a[i] * b[i];
        }
        sum
    }
}
