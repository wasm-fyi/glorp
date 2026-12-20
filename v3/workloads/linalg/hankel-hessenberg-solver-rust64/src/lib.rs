#![no_std]

extern crate alloc;

mod alloc_bump;
mod hessenberg;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{cos, fabs, round, sin, sqrt};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::hessenberg::{relative_residual, solve_arnoldi_ls, solve_hessenberg_givens};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn push_quant(buf: &mut Vec<u8>, v: f64, scale: f64) {
    if v.is_nan() || !v.is_finite() {
        buf.extend_from_slice(&0xBADBADBADBADu64.to_le_bytes());
        return;
    }
    let q = round(v * scale) as i64;
    buf.extend_from_slice(&q.to_le_bytes());
}

fn verify_kat(out: &mut Vec<u8>) -> bool {
    // KAT 1: 4x4 upper Hessenberg system with known exact solution x = [1, -2, 3, -4]^T
    let h4 = [
        4.0, 1.0, -0.5, 0.25,
        2.0, 5.0, 1.5, -0.5,
        0.0, -1.5, 6.0, 2.0,
        0.0, 0.0, 2.5, 7.0,
    ];
    let x_true = [1.0, -2.0, 3.0, -4.0];
    let mut b4 = [0.0; 4];
    for i in 0..4 {
        for j in 0..4 {
            b4[i] += h4[i * 4 + j] * x_true[j];
        }
    }
    let x4 = match solve_hessenberg_givens(4, &h4, &b4) {
        Some(x) => x,
        None => return false,
    };
    for i in 0..4 {
        if fabs(x4[i] - x_true[i]) > 1e-12 {
            return false;
        }
        push_quant(out, x4[i], 1e9);
    }

    // KAT 2: 5x4 Arnoldi least-squares min ||beta*e1 - H_bar*y||_2, check normal equations H_bar^T * r = 0
    let m = 4;
    let mut h_bar = vec![0.0; (m + 1) * m];
    for i in 0..(m + 1) {
        for j in 0..m {
            if i <= j + 1 {
                h_bar[i * m + j] = if i == j {
                    3.0 + 0.5 * (i as f64)
                } else if i == j + 1 {
                    0.85
                } else {
                    0.3 * sin((i + 1) as f64 * 0.7 - (j + 1) as f64 * 0.4)
                };
            }
        }
    }
    let beta = 4.5;
    let (y, res_est) = match solve_arnoldi_ls(m, &h_bar, beta) {
        Some(r) => r,
        None => return false,
    };
    let mut r_vec = vec![0.0; m + 1];
    r_vec[0] = beta;
    for i in 0..(m + 1) {
        for j in 0..m {
            r_vec[i] -= h_bar[i * m + j] * y[j];
        }
    }
    let mut r_norm2 = 0.0;
    for &rv in &r_vec {
        r_norm2 += rv * rv;
    }
    if fabs(sqrt(r_norm2) - res_est) > 1e-12 {
        return false;
    }
    // Check H_bar^T * r == 0
    for j in 0..m {
        let mut proj = 0.0;
        for i in 0..(m + 1) {
            proj += h_bar[i * m + j] * r_vec[i];
        }
        if fabs(proj) > 1e-12 {
            return false;
        }
    }
    for &yv in &y {
        push_quant(out, yv, 1e9);
    }
    push_quant(out, res_est, 1e9);
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut out = Vec::with_capacity(4096);

    if !verify_kat(&mut out) {
        return 0xDEAD3001;
    }

    // Solve Hankel-coupled upper Hessenberg Krylov systems for n = 32, 80, 128
    for &n in &[32usize, 80, 128] {
        let mut h = vec![0.0; n * n];
        let mut b = vec![0.0; n];
        for i in 0..n {
            b[i] = sin(0.23 * ((i + 1) as f64)) + 0.5 * cos(0.11 * ((i + 1) as f64));
            for j in 0..n {
                if i > j + 1 {
                    continue;
                }
                if i == j {
                    h[i * n + j] = 4.2 + 0.05 * ((i % 7) as f64);
                } else if i == j + 1 {
                    h[i * n + j] = -1.15 + 0.25 * cos(0.37 * ((i + 1) as f64));
                } else {
                    // Hankel-style anti-diagonal decay on upper triangle
                    let hankel_idx = (i + j) as f64;
                    let dist = (j - i) as f64;
                    h[i * n + j] = cos(0.19 * hankel_idx) / (1.0 + 0.6 * dist * dist);
                }
            }
        }
        let x = match solve_hessenberg_givens(n, &h, &b) {
            Some(v) => v,
            None => return 0xDEAD3002,
        };
        if relative_residual(n, &h, &x, &b) > 1e-11 {
            return 0xDEAD3003;
        }
        for &xi in &x {
            push_quant(&mut out, xi, 1e8);
        }

        // Also solve (n+1) x n Arnoldi least-squares problem
        let mut h_bar = vec![0.0; (n + 1) * n];
        for i in 0..n {
            h_bar[i * n..(i + 1) * n].copy_from_slice(&h[i * n..(i + 1) * n]);
        }
        h_bar[n * n + (n - 1)] = 0.75;
        let (y, res) = match solve_arnoldi_ls(n, &h_bar, 3.0) {
            Some(v) => v,
            None => return 0xDEAD3004,
        };
        push_quant(&mut out, res, 1e8);
        for &yi in y.iter().step_by(4) {
            push_quant(&mut out, yi, 1e8);
        }
    }

    xxh3_64(&out)
}
