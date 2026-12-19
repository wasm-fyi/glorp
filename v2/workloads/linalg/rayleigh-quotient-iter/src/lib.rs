#![no_std]

extern crate alloc;

mod alloc_bump;
mod rqi;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use nalgebra::{DMatrix, SymmetricEigen};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::rqi::{rayleigh_quotient_iterate, simd_dot};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn mix_u64(h: u64, v: u64) -> u64 {
    let mut buf = [0u8; 16];
    buf[0..8].copy_from_slice(&h.to_le_bytes());
    buf[8..16].copy_from_slice(&v.to_le_bytes());
    xxh3_64(&buf)
}

#[inline]
fn quant_hash(h: u64, val: f64, scale: f64) -> u64 {
    let clean = if val == 0.0 { 0.0 } else { val };
    let scaled = (clean * scale).clamp(-9.0e15, 9.0e15);
    let q = libm::round(scaled) as i64;
    mix_u64(h, q as u64)
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

fn build_symmetric_dense(n: usize, seed: u64) -> DMatrix<f64> {
    let mut rng = seed;
    let mut m = DMatrix::<f64>::zeros(n, n);
    for i in 0..n {
        for j in i..n {
            let u = ((splitmix64(&mut rng) >> 11) as f64) * (1.0 / 9007199254740992.0) - 0.5;
            let v = if i == j {
                (i as f64) * 0.45 + 1.5 + 0.3 * u
            } else {
                u / (1.0 + 0.35 * ((j - i) as f64))
            };
            m[(i, j)] = v;
            m[(j, i)] = v;
        }
    }
    m
}

fn run_matrix_suite(n: usize, seed: u64, probe_count: usize, mut acc: u64) -> u64 {
    let mat = build_symmetric_dense(n, seed);
    let eig = SymmetricEigen::new(mat.clone());

    // Convert to row-major slice for SIMD matvec and shifted LU
    let mut a_row = vec![0.0; n * n];
    for i in 0..n {
        for j in 0..n {
            a_row[i * n + j] = mat[(i, j)];
        }
    }

    let mut rng = seed ^ 0xA5A5_5A5A_1234_5678;
    let mut converged_vecs: Vec<Vec<f64>> = Vec::with_capacity(probe_count);

    for p in 0..probe_count {
        let target_idx = (p * n) / probe_count;
        let mut x0 = vec![0.0; n];
        for i in 0..n {
            let u = ((splitmix64(&mut rng) >> 11) as f64) * (1.0 / 9007199254740992.0) - 0.5;
            x0[i] = eig.eigenvectors[(i, target_idx)] + 0.12 * u;
        }

        let res = rayleigh_quotient_iterate(&a_row, n, &x0, 1e-13, 12);
        if res.residual > 1e-11 || res.iters > 10 {
            return 0xDEAD_0100;
        }

        // Verify Rayleigh quotient matches exact nalgebra eigenvalue
        let mut min_eig_err = f64::MAX;
        for &ev in eig.eigenvalues.iter() {
            let d = libm::fabs(res.lambda - ev);
            if d < min_eig_err {
                min_eig_err = d;
            }
        }
        if min_eig_err > 1e-10 {
            return 0xDEAD_0200;
        }

        // Check orthogonality against previously found distinct eigenvectors
        for prev in &converged_vecs {
            let dot = libm::fabs(simd_dot(prev, &res.x));
            if dot > 1e-9 && dot < 0.999999 {
                return 0xDEAD_0300;
            }
        }
        converged_vecs.push(res.x);

        acc = mix_u64(acc, res.iters as u64);
        acc = quant_hash(acc, res.lambda, 1e9);
        acc = quant_hash(acc, res.residual, 1e14);
        acc = quant_hash(acc, res.init_residual, 1e8);
    }

    acc
}

fn run_workload() -> u64 {
    let mut acc = 0x1469_5981_0393_4665u64;

    // 1. 24x24 symmetric dense matrix, 8 eigenpairs via cubic RQI + nalgebra verification
    acc = run_matrix_suite(24, 0x525149_0000_0001, 8, acc);
    if acc == 0xDEAD_0100 || acc == 0xDEAD_0200 || acc == 0xDEAD_0300 {
        return acc;
    }

    // 2. 32x32 symmetric dense matrix, 10 eigenpairs via cubic RQI
    acc = run_matrix_suite(32, 0x525149_0000_0002, 10, acc);
    acc
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    run_workload()
}
