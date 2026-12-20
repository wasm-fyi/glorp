#![no_std]

extern crate alloc;

mod alloc_bump;
mod hessenberg_tri;
mod qep;
mod qz;
mod validate;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use num_complex::Complex64;
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::hessenberg_tri::reduce_hessenberg_triangular;
use crate::qep::{
    build_companion_pencil, build_damped_chain_qep, build_singular_mass_qep, build_truss_frame_qep,
    QuadraticEigenProblem,
};
use crate::qz::solve_qz;
use crate::validate::verify_qep_qz;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn mix_u64(h: u64, v: u64) -> u64 {
    let mut buf = [0u8; 16];
    buf[0..8].copy_from_slice(&h.to_le_bytes());
    buf[8..16].copy_from_slice(&v.to_le_bytes());
    xxh3_64(&buf)
}

#[inline]
fn quantize_hash(h: u64, val: f64, scale: f64) -> u64 {
    let clean = if val == 0.0 { 0.0 } else { val };
    let scaled = (clean * scale).clamp(-9.0e15, 9.0e15);
    let q = libm::round(scaled) as i64;
    mix_u64(h, q as u64)
}

fn solve_and_hash_qep(qep: &QuadraticEigenProblem, acc: u64) -> u64 {
    let pencil = build_companion_pencil(qep);
    let ht = reduce_hessenberg_triangular(&pencil.a, &pencil.b);
    let qz_res = solve_qz(ht);

    let mut lambdas = Vec::<Complex64>::new();
    let ver = verify_qep_qz(qep, &pencil, &qz_res, &mut lambdas);

    if ver.schur_err_a > 1.0e-10
        || ver.schur_err_b > 1.0e-10
        || ver.ortho_err_q > 1.0e-10
        || ver.ortho_err_z > 1.0e-10
        || ver.max_qep_residual > 1.0e-9
    {
        return 0xDEAD_5000_0000_0001;
    }

    // Sort eigenvalues deterministically by (re, |im|, im) before hashing
    lambdas.sort_by(|a, b| {
        a.re.total_cmp(&b.re)
            .then_with(|| libm::fabs(a.im).total_cmp(&libm::fabs(b.im)))
            .then_with(|| a.im.total_cmp(&b.im))
    });

    let mut h = mix_u64(acc, qz_res.total_iters as u64);
    h = mix_u64(h, ver.finite_count as u64);
    h = mix_u64(h, ver.infinite_count as u64);
    h = quantize_hash(h, ver.schur_err_a, 1.0e13);
    h = quantize_hash(h, ver.schur_err_b, 1.0e13);
    h = quantize_hash(h, ver.max_qep_residual, 1.0e12);
    h = quantize_hash(h, ver.max_real_part, 1.0e6);

    for lam in &lambdas {
        h = quantize_hash(h, lam.re, 1.0e6);
        h = quantize_hash(h, lam.im, 1.0e6);
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut acc: u64 = 0x5145_505F_515A_3233;

    // Case 1: 10-DOF non-proportionally damped + gyroscopic chain (20x20 companion pencil)
    let qep1 = build_damped_chain_qep(10, 0x1010_2020_3030_4040);
    acc = solve_and_hash_qep(&qep1, acc);
    if (acc >> 32) == 0xDEAD_5000 {
        return acc;
    }

    // Case 2: 14-DOF structural truss frame QEP (28x28 companion pencil)
    let qep2 = build_truss_frame_qep(14, 0xA1B2_C3D4_E5F6_0708);
    acc = solve_and_hash_qep(&qep2, acc);
    if (acc >> 32) == 0xDEAD_5000 {
        return acc;
    }

    // Case 3: 8-DOF singular-mass QEP with static condensation DOFs (16x16 pencil, 2 infinite eigenvalues)
    let qep3 = build_singular_mass_qep(8, 0x55AA_66BB_77CC_88DD);
    acc = solve_and_hash_qep(&qep3, acc);
    if (acc >> 32) == 0xDEAD_5000 {
        return acc;
    }

    acc
}
