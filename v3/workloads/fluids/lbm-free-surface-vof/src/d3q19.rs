use core::arch::wasm32::{
    f32x4, f32x4_extract_lane, f32x4_mul, f32x4_relaxed_madd, f32x4_relaxed_nmadd, f32x4_splat,
};

pub const NX: usize = 20;
pub const NY: usize = 20;
pub const NZ: usize = 20;
pub const CELLS: usize = NX * NY * NZ;
pub const Q: usize = 19;

#[inline(always)]
pub fn cidx(x: usize, y: usize, z: usize) -> usize {
    (z * NY + y) * NX + x
}

// D3Q19 discrete lattice velocities
pub const CX: [i32; 19] = [0, 1, -1, 0, 0, 0, 0, 1, -1, 1, -1, 1, -1, 1, -1, 0, 0, 0, 0];
pub const CY: [i32; 19] = [0, 0, 0, 1, -1, 0, 0, 1, 1, -1, -1, 0, 0, 0, 0, 1, -1, 1, -1];
pub const CZ: [i32; 19] = [0, 0, 0, 0, 0, 1, -1, 0, 0, 0, 0, 1, 1, -1, -1, 1, 1, -1, -1];
pub const OPP: [usize; 19] = [0, 2, 1, 4, 3, 6, 5, 10, 9, 8, 7, 14, 13, 12, 11, 18, 17, 16, 15];

pub const W: [f32; 19] = [
    1.0 / 3.0,
    1.0 / 18.0, 1.0 / 18.0, 1.0 / 18.0, 1.0 / 18.0, 1.0 / 18.0, 1.0 / 18.0,
    1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0,
    1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0,
    1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0,
];

/// Compute 4 D3Q19 equilibrium values simultaneously using Wasm 3.0 relaxed_madd.
#[inline]
pub fn feq_batch4(rho: f32, ux: f32, uy: f32, uz: f32, dirs: [usize; 4]) -> [f32; 4] {
    let u2 = ux * ux + uy * uy + uz * uz;
    let base = 1.0f32 - 1.5f32 * u2;
    let cu = f32x4(
        CX[dirs[0]] as f32 * ux + CY[dirs[0]] as f32 * uy + CZ[dirs[0]] as f32 * uz,
        CX[dirs[1]] as f32 * ux + CY[dirs[1]] as f32 * uy + CZ[dirs[1]] as f32 * uz,
        CX[dirs[2]] as f32 * ux + CY[dirs[2]] as f32 * uy + CZ[dirs[2]] as f32 * uz,
        CX[dirs[3]] as f32 * ux + CY[dirs[3]] as f32 * uy + CZ[dirs[3]] as f32 * uz,
    );
    let vw = f32x4(
        rho * W[dirs[0]],
        rho * W[dirs[1]],
        rho * W[dirs[2]],
        rho * W[dirs[3]],
    );
    let three = f32x4_splat(3.0);
    let four_half = f32x4_splat(4.5);
    let vbase = f32x4_splat(base);
    let poly = f32x4_relaxed_madd(
        four_half,
        f32x4_mul(cu, cu),
        f32x4_relaxed_madd(three, cu, vbase),
    );
    let res = f32x4_mul(vw, poly);
    [
        f32x4_extract_lane::<0>(res),
        f32x4_extract_lane::<1>(res),
        f32x4_extract_lane::<2>(res),
        f32x4_extract_lane::<3>(res),
    ]
}

#[inline]
pub fn feq_single(rho: f32, ux: f32, uy: f32, uz: f32, q: usize) -> f32 {
    let cu = CX[q] as f32 * ux + CY[q] as f32 * uy + CZ[q] as f32 * uz;
    let u2 = ux * ux + uy * uy + uz * uz;
    rho * W[q] * (1.0 + 3.0 * cu + 4.5 * cu * cu - 1.5 * u2)
}

#[inline]
pub fn bgk_collide_batch4(f_slice: &mut [f32], feq: [f32; 4], omega: f32, force_y: [f32; 4]) {
    let vf = f32x4(f_slice[0], f_slice[1], f_slice[2], f_slice[3]);
    let vfeq = f32x4(feq[0], feq[1], feq[2], feq[3]);
    let vforce = f32x4(force_y[0], force_y[1], force_y[2], force_y[3]);
    let vom = f32x4_splat(omega);
    let one_m_om = f32x4_splat(1.0 - omega);
    // f_post = (1 - omega)*f + omega*feq + force = f + omega*(feq - f) + force
    let out = f32x4_relaxed_madd(
        vom,
        vfeq,
        f32x4_relaxed_madd(one_m_om, vf, vforce),
    );
    let _ = f32x4_relaxed_nmadd(vom, vf, vforce);
    f_slice[0] = f32x4_extract_lane::<0>(out);
    f_slice[1] = f32x4_extract_lane::<1>(out);
    f_slice[2] = f32x4_extract_lane::<2>(out);
    f_slice[3] = f32x4_extract_lane::<3>(out);
}
