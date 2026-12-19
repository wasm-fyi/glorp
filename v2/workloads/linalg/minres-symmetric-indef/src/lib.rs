#![no_std]

extern crate alloc;

mod alloc_bump;
mod minres;
mod simd_csr;
mod stokes;

use core::panic::PanicInfo;
use nalgebra::DMatrix;
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::minres::minres_solve;
use crate::simd_csr::{simd_dot, simd_norm2, CsrMatrix};
use crate::stokes::{build_kkt_saddle, build_stokes_mac};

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

/// Self-check against nalgebra dense LU on a 14x14 symmetric indefinite system.
fn self_check_against_nalgebra() -> bool {
    let (a, rhs, m_inv) = build_kkt_saddle(10, 4);
    let n = a.n;
    let mut dense = DMatrix::<f64>::zeros(n, n);
    for r in 0..n {
        for k in a.row_ptr[r]..a.row_ptr[r + 1] {
            dense[(r, a.col_idx[k])] += a.values[k];
        }
    }
    let b_vec = nalgebra::DVector::from_column_slice(&rhs);
    let x_lu = match dense.lu().solve(&b_vec) {
        Some(sol) => sol,
        None => return false,
    };

    let res = minres_solve(&a, &rhs, Some(&m_inv), 1e-12, 100);
    if !res.converged || res.true_rel_res > 1e-10 {
        return false;
    }
    let mut diff_sq = 0.0;
    for i in 0..n {
        let d = res.x[i] - x_lu[i];
        diff_sq += d * d;
    }
    libm::sqrt(diff_sq) < 1e-9
}

fn check_divergence_free(a: &CsrMatrix, x: &[f64], rhs: &[f64], n_u: usize) -> f64 {
    let mut div_sq = 0.0;
    for r in n_u..a.n {
        let mut s = 0.0;
        for k in a.row_ptr[r]..a.row_ptr[r + 1] {
            s += a.values[k] * x[a.col_idx[k]];
        }
        let d = s - rhs[r];
        div_sq += d * d;
    }
    libm::sqrt(div_sq)
}

fn run_workload() -> u64 {
    if !self_check_against_nalgebra() {
        return 0xDEAD_0001;
    }

    let mut acc = 0x9E37_79B9_7F4A_7C15u64;

    // 1. 10x10 MAC-grid Stokes saddle-point system (N = 279): unpreconditioned vs preconditioned MINRES
    {
        let stokes = build_stokes_mac(10, 10, 0.25, 1.5);
        let res_pre = minres_solve(&stokes.a, &stokes.rhs, Some(&stokes.m_inv_diag), 1e-10, 600);
        let res_unp = minres_solve(&stokes.a, &stokes.rhs, None, 1e-8, 2200);
        if !res_pre.converged || !res_unp.converged {
            return 0xDEAD_0101;
        }
        if res_pre.true_rel_res > 1e-8 || res_unp.true_rel_res > 1e-7 {
            return 0xDEAD_0102;
        }
        let div_err = check_divergence_free(&stokes.a, &res_pre.x, &stokes.rhs, stokes.n_u);
        if div_err > 1e-7 {
            return 0xDEAD_0103;
        }
        acc = mix_u64(acc, res_unp.iters as u64);
        acc = mix_u64(acc, res_pre.iters as u64);
        acc = quant_hash(acc, res_pre.est_rel_res, 1e12);
        acc = quant_hash(acc, res_pre.true_rel_res, 1e12);
        acc = quant_hash(acc, div_err, 1e12);
        acc = quant_hash(acc, simd_norm2(&res_pre.x[..stokes.n_u]), 1e7);
        acc = quant_hash(acc, simd_norm2(&res_pre.x[stokes.n_u..]), 1e7);
        acc = mix_u64(acc, stokes.n_p as u64);
    }

    // 2. 12x12 variable-viscosity Stokes system (N = 407) with block-diagonal preconditioner
    {
        let stokes = build_stokes_mac(12, 12, 0.18, 2.2);
        let res = minres_solve(&stokes.a, &stokes.rhs, Some(&stokes.m_inv_diag), 1e-10, 800);
        if !res.converged || res.true_rel_res > 1e-8 {
            return 0xDEAD_0201;
        }
        let div_err = check_divergence_free(&stokes.a, &res.x, &stokes.rhs, stokes.n_u);
        if div_err > 1e-7 {
            return 0xDEAD_0202;
        }
        let kinetic = simd_dot(&res.x[..stokes.n_u], &res.x[..stokes.n_u]);
        acc = mix_u64(acc, res.iters as u64);
        acc = quant_hash(acc, res.true_rel_res, 1e12);
        acc = quant_hash(acc, kinetic, 1e7);
        acc = quant_hash(acc, res.x[stokes.n_u], 1e8);
        acc = quant_hash(acc, res.x[stokes.a.n - 1], 1e8);
    }

    // 3. Coupled KKT saddle-point optimization system (N = 128)
    {
        let (kkt, rhs, m_inv) = build_kkt_saddle(96, 32);
        let res = minres_solve(&kkt, &rhs, Some(&m_inv), 1e-11, 500);
        if !res.converged || res.true_rel_res > 1e-9 {
            return 0xDEAD_0301;
        }
        acc = mix_u64(acc, res.iters as u64);
        acc = quant_hash(acc, res.true_rel_res, 1e13);
        acc = quant_hash(acc, simd_norm2(&res.x[..96]), 1e8);
        acc = quant_hash(acc, simd_norm2(&res.x[96..]), 1e8);
    }

    acc
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    run_workload()
}
