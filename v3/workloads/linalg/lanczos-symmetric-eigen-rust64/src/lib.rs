#![no_std]

extern crate alloc;

mod alloc_bump;
mod csr;
mod lanczos;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use libm::{cos, fabs, round, sin};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::csr::CsrMatrix;
use crate::lanczos::lanczos_selective_reorth;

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

fn build_1d_laplacian(n: usize) -> CsrMatrix {
    let mut row_ptr = vec![0usize; n + 1];
    let mut col_idx = Vec::with_capacity(3 * n);
    let mut vals = Vec::with_capacity(3 * n);
    for i in 0..n {
        row_ptr[i] = col_idx.len();
        if i > 0 {
            col_idx.push(i - 1);
            vals.push(-1.0);
        }
        col_idx.push(i);
        vals.push(2.0);
        if i + 1 < n {
            col_idx.push(i + 1);
            vals.push(-1.0);
        }
    }
    row_ptr[n] = col_idx.len();
    CsrMatrix { n, row_ptr, col_idx, vals }
}

fn build_2d_laplacian(nx: usize, ny: usize) -> CsrMatrix {
    let n = nx * ny;
    let mut row_ptr = vec![0usize; n + 1];
    let mut col_idx = Vec::with_capacity(5 * n);
    let mut vals = Vec::with_capacity(5 * n);
    for iy in 0..ny {
        for ix in 0..nx {
            let u = iy * nx + ix;
            row_ptr[u] = col_idx.len();
            if iy > 0 {
                col_idx.push(u - nx);
                vals.push(-1.0);
            }
            if ix > 0 {
                col_idx.push(u - 1);
                vals.push(-1.0);
            }
            col_idx.push(u);
            vals.push(4.0);
            if ix + 1 < nx {
                col_idx.push(u + 1);
                vals.push(-1.0);
            }
            if iy + 1 < ny {
                col_idx.push(u + nx);
                vals.push(-1.0);
            }
        }
    }
    row_ptr[n] = col_idx.len();
    CsrMatrix { n, row_ptr, col_idx, vals }
}

fn build_3d_weighted_laplacian(nx: usize, ny: usize, nz: usize) -> CsrMatrix {
    let n = nx * ny * nz;
    let stride_z = nx * ny;
    let mut row_ptr = vec![0usize; n + 1];
    let mut col_idx = Vec::with_capacity(7 * n);
    let mut vals = Vec::with_capacity(7 * n);
    for iz in 0..nz {
        for iy in 0..ny {
            for ix in 0..nx {
                let u = iz * stride_z + iy * nx + ix;
                row_ptr[u] = col_idx.len();
                let mut diag = 0.0;
                if iz > 0 {
                    let w = 0.8 + 0.15 * cos(0.4 * ((u + 1) as f64));
                    col_idx.push(u - stride_z);
                    vals.push(-w);
                    diag += w;
                }
                if iy > 0 {
                    let w = 1.1 + 0.2 * sin(0.3 * ((u + 1) as f64));
                    col_idx.push(u - nx);
                    vals.push(-w);
                    diag += w;
                }
                if ix > 0 {
                    let w = 1.3 + 0.25 * cos(0.2 * ((u + 1) as f64));
                    col_idx.push(u - 1);
                    vals.push(-w);
                    diag += w;
                }
                let diag_pos = vals.len();
                col_idx.push(u);
                vals.push(0.0);
                if ix + 1 < nx {
                    let w = 1.3 + 0.25 * cos(0.2 * ((u + 2) as f64));
                    col_idx.push(u + 1);
                    vals.push(-w);
                    diag += w;
                }
                if iy + 1 < ny {
                    let w = 1.1 + 0.2 * sin(0.3 * ((u + 1 + nx) as f64));
                    col_idx.push(u + nx);
                    vals.push(-w);
                    diag += w;
                }
                if iz + 1 < nz {
                    let w = 0.8 + 0.15 * cos(0.4 * ((u + 1 + stride_z) as f64));
                    col_idx.push(u + stride_z);
                    vals.push(-w);
                    diag += w;
                }
                vals[diag_pos] = diag + 0.05;
            }
        }
    }
    row_ptr[n] = col_idx.len();
    CsrMatrix { n, row_ptr, col_idx, vals }
}

const PI: f64 = 3.14159265358979323846;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut out = Vec::with_capacity(2048);

    // KAT 1: 1D Laplacian (n=48) exact analytical eigenvalues 2 - 2*cos(p*pi/49)
    let a1 = build_1d_laplacian(48);
    let r1 = match lanczos_selective_reorth(&a1, 4, 48, 1e-11) {
        Some(r) => r,
        None => return 0xDEAD8001,
    };
    if r1.max_residual > 1e-9 {
        return 0xDEAD8002;
    }
    for p in 1..=4 {
        let exact_lo = 2.0 - 2.0 * cos(PI * (p as f64) / 49.0);
        let exact_hi = 2.0 - 2.0 * cos(PI * ((49 - p) as f64) / 49.0);
        if fabs(r1.smallest[p - 1] - exact_lo) > 1e-9 || fabs(r1.largest[p - 1] - exact_hi) > 1e-9 {
            return 0xDEAD8003;
        }
        push_quant(&mut out, r1.smallest[p - 1], 1e9);
        push_quant(&mut out, r1.largest[p - 1], 1e9);
    }

    // Case 2: 2D 16x16 Laplacian (N=256), analytical min eigenvalue = 4 - 4*cos(pi/17)
    let a2 = build_2d_laplacian(16, 16);
    let r2 = match lanczos_selective_reorth(&a2, 4, 72, 1e-10) {
        Some(r) => r,
        None => return 0xDEAD8004,
    };
    if r2.max_residual > 1e-8 {
        return 0xDEAD8005;
    }
    let exact_min2d = 4.0 - 4.0 * cos(PI / 17.0);
    if fabs(r2.smallest[0] - exact_min2d) > 1e-8 {
        return 0xDEAD8006;
    }
    out.extend_from_slice(&(r2.steps as u64).to_le_bytes());
    out.extend_from_slice(&(r2.reorth_events as u64).to_le_bytes());
    for &v in &r2.smallest {
        push_quant(&mut out, v, 1e8);
    }
    for &v in &r2.largest {
        push_quant(&mut out, v, 1e8);
    }

    // Case 3: 3D 8x8x8 heterogeneous weighted Laplacian (N=512)
    let a3 = build_3d_weighted_laplacian(8, 8, 8);
    let r3 = match lanczos_selective_reorth(&a3, 4, 120, 1e-10) {
        Some(r) => r,
        None => return 0xDEAD8007,
    };
    if r3.max_residual > 1e-8 {
        return 0xDEAD8008;
    }
    out.extend_from_slice(&(r3.steps as u64).to_le_bytes());
    out.extend_from_slice(&(r3.reorth_events as u64).to_le_bytes());
    for &v in &r3.smallest {
        push_quant(&mut out, v, 1e8);
    }
    for &v in &r3.largest {
        push_quant(&mut out, v, 1e8);
    }

    xxh3_64(&out)
}
