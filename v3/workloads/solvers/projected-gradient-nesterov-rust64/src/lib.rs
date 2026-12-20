#![no_std]

extern crate alloc;

mod alloc_bump;
mod fista;
mod prox;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{cos, fabs, sin};
use nalgebra::{DMatrix, DVector};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::fista::solve_fista;
use crate::prox::{project_simplex, ProxOp};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct DigestWriter {
    buf: Vec<u8>,
}

impl DigestWriter {
    fn new() -> Self {
        Self { buf: Vec::with_capacity(4096) }
    }
    fn push_u64(&mut self, v: u64) {
        self.buf.extend_from_slice(&v.to_le_bytes());
    }
    fn push_f64(&mut self, x: f64, scale: f64) {
        self.push_u64((x * scale) as i64 as u64);
    }
}

fn verify_kats(dw: &mut DigestWriter) -> bool {
    // 1. Exact orthogonal Lasso (A = I): x* = soft_threshold(b, lambda)
    let a1 = DMatrix::identity(8, 8);
    let b1 = DVector::from_vec(alloc::vec![2.5, -1.2, 0.3, -0.45, 3.1, -2.0, 0.1, 1.8]);
    let x0 = DVector::zeros(8);
    let lam = 0.5;
    let r1 = solve_fista(&a1, &b1, &x0, ProxOp::L1 { lambda: lam }, 120, 1e-11, true);
    for i in 0..8 {
        let bi = b1[i];
        let expected = if fabs(bi) <= lam {
            0.0
        } else if bi > 0.0 {
            bi - lam
        } else {
            bi + lam
        };
        if fabs(r1.x[i] - expected) > 1e-7 {
            return false;
        }
    }
    dw.push_f64(r1.objective, 1e8);

    // 2. Simplex projection invariants: sum(x) == 1, x >= 0
    let v = DVector::from_vec(alloc::vec![0.8, -0.3, 1.4, 0.2, 0.55, -0.1]);
    let p = project_simplex(&v, 1.0);
    let sum_p: f64 = p.iter().sum();
    if fabs(sum_p - 1.0) > 1e-11 || p.iter().any(|&xi| xi < -1e-12) {
        return false;
    }
    dw.push_f64(p[2], 1e8);

    // 3. Adaptive restart FISTA achieves lower/equal objective than standard non-restarted FISTA
    // on an ill-conditioned diagonal system
    let mut a_ill = DMatrix::zeros(16, 16);
    let mut b_ill = DVector::zeros(16);
    for i in 0..16 {
        a_ill[(i, i)] = 1.0 + 0.4 * (i as f64);
        b_ill[i] = ((i as f64) - 7.5) * 0.5;
    }
    let x_init = DVector::zeros(16);
    let res_no_rst = solve_fista(&a_ill, &b_ill, &x_init, ProxOp::Box { lo: -1.5, hi: 1.5 }, 120, 1e-12, false);
    let res_rst = solve_fista(&a_ill, &b_ill, &x_init, ProxOp::Box { lo: -1.5, hi: 1.5 }, 120, 1e-12, true);
    if res_rst.objective > res_no_rst.objective + 1e-8 {
        return false;
    }
    dw.push_f64(res_rst.objective, 1e8);
    true
}

fn build_system(rows: usize, cols: usize, seed: u64) -> (DMatrix<f64>, DVector<f64>) {
    let mut a = DMatrix::zeros(rows, cols);
    let mut x_true = DVector::zeros(cols);

    for r in 0..rows {
        for c in 0..cols {
            let phase = ((r * 13 + c * 29) as f64) * 0.17 + (seed as f64) * 0.01;
            a[(r, c)] = (sin(phase) + 0.4 * cos(phase * 1.7)) / libm::sqrt(rows as f64);
        }
    }
    for c in 0..cols {
        if (c * 7 + (seed as usize)) % 5 == 0 {
            x_true[c] = if (c & 1) == 0 { 1.5 } else { -1.1 };
        }
    }
    let mut b = &a * &x_true;
    for r in 0..rows {
        b[r] += 0.04 * sin(((r * 19) as f64) * 0.31 + (seed as f64));
    }
    (a, b)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut dw = DigestWriter::new();
    if !verify_kats(&mut dw) {
        return 0xDEAD0001;
    }

    // 1. Sparse L1 recovery (Lasso) across 3 sizes
    for &(rows, cols, lam, seed) in &[
        (24usize, 36usize, 0.08, 11u64),
        (28, 42, 0.10, 23),
        (32, 48, 0.12, 37),
    ] {
        let (a, b) = build_system(rows, cols, seed);
        let x0 = DVector::zeros(cols);
        let res = solve_fista(&a, &b, &x0, ProxOp::L1 { lambda: lam }, 160, 1e-7, true);
        dw.push_u64(res.iters as u64);
        dw.push_u64(res.restarts as u64);
        dw.push_u64(res.nnz as u64);
        dw.push_f64(res.objective, 1e7);
        dw.push_f64(res.data_residual, 1e7);
        for &xi in res.x.iter() {
            dw.push_f64(xi, 1e6);
        }
    }

    // 2. Probability simplex constrained recovery
    for &(rows, cols, radius, seed) in &[
        (28usize, 20usize, 1.0, 51u64),
        (32, 24, 2.5, 67),
    ] {
        let (a, mut b) = build_system(rows, cols, seed);
        let mut x_s = DVector::zeros(cols);
        for c in 0..cols {
            x_s[c] = if c % 4 == 0 { radius * 0.2 } else { 0.0 };
        }
        let s_sum: f64 = x_s.iter().sum();
        if s_sum > 0.0 {
            x_s *= radius / s_sum;
            b = &a * &x_s;
        }
        let x0 = DVector::from_element(cols, radius / (cols as f64));
        let res = solve_fista(&a, &b, &x0, ProxOp::Simplex { radius }, 160, 1e-7, true);
        let sum_check: f64 = res.x.iter().sum();
        if fabs(sum_check - radius) > 1e-9 || res.x.iter().any(|&v| v < -1e-10) {
            return 0xDEAD0002;
        }
        dw.push_u64(res.iters as u64);
        dw.push_u64(res.restarts as u64);
        dw.push_f64(res.objective, 1e7);
        for &xi in res.x.iter() {
            dw.push_f64(xi, 1e6);
        }
    }

    // 3. Elastic-Net & Box-constrained deconvolution
    {
        let (a, b) = build_system(30, 30, 89);
        let x0 = DVector::zeros(30);
        let r_en = solve_fista(
            &a,
            &b,
            &x0,
            ProxOp::ElasticNet { lambda1: 0.06, lambda2: 0.05 },
            150,
            1e-7,
            true,
        );
        dw.push_u64(r_en.iters as u64);
        dw.push_f64(r_en.objective, 1e7);

        let r_box = solve_fista(&a, &b, &x0, ProxOp::Box { lo: -0.6, hi: 0.8 }, 150, 1e-7, true);
        if r_box.x.iter().any(|&v| v < -0.6 - 1e-9 || v > 0.8 + 1e-9) {
            return 0xDEAD0003;
        }
        dw.push_u64(r_box.iters as u64);
        dw.push_f64(r_box.objective, 1e7);
    }

    xxh3_64(&dw.buf)
}
