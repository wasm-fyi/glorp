//! FFI bridge to Wasm 3.0 Memory64 Sliding Clone Archive & Relaxed-SIMD f64 GEMM slab.

use nalgebra::{DMatrix, UnitQuaternion, Vector3};

#[link(wasm_import_module = "msckf64")]
extern "C" {
    fn msckf64_reset();
    fn msckf64_archive_clone(
        qw: f64,
        qx: f64,
        qy: f64,
        qz: f64,
        px: f64,
        py: f64,
        pz: f64,
        t: f64,
    ) -> i32;
    fn msckf64_archive_count() -> i32;
    fn msckf64_read_clone_field(idx: i32, field: i32) -> f64;
    fn msckf64_mat_write(slot: i32, idx: i32, val: f64);
    fn msckf64_mat_read(slot: i32, idx: i32) -> f64;
    fn msckf64_gemm_f64(
        dst_slot: i32,
        a_slot: i32,
        b_slot: i32,
        m: i32,
        k: i32,
        n: i32,
        trans_b: i32,
    );
}

#[inline]
pub fn reset() {
    unsafe { msckf64_reset() }
}

#[inline]
pub fn archive_clone(q: &UnitQuaternion<f64>, p: &Vector3<f64>, t: f64) -> i32 {
    unsafe { msckf64_archive_clone(q.w, q.i, q.j, q.k, p.x, p.y, p.z, t) }
}

#[inline]
pub fn archive_count() -> i32 {
    unsafe { msckf64_archive_count() }
}

#[inline]
pub fn read_clone_pos(idx: i32) -> [f64; 3] {
    unsafe {
        [
            msckf64_read_clone_field(idx, 4),
            msckf64_read_clone_field(idx, 5),
            msckf64_read_clone_field(idx, 6),
        ]
    }
}

fn upload_row_major(slot: i32, mat: &DMatrix<f64>) {
    let rows = mat.nrows();
    let cols = mat.ncols();
    let mut idx = 0i32;
    for r in 0..rows {
        for c in 0..cols {
            unsafe {
                msckf64_mat_write(slot, idx, mat[(r, c)]);
            }
            idx += 1;
        }
    }
}

fn download_row_major(slot: i32, rows: usize, cols: usize) -> DMatrix<f64> {
    let mut out = DMatrix::<f64>::zeros(rows, cols);
    let mut idx = 0i32;
    for r in 0..rows {
        for c in 0..cols {
            out[(r, c)] = unsafe { msckf64_mat_read(slot, idx) };
            idx += 1;
        }
    }
    out
}

/// Compute `A * P * A^T` in Memory64 using Wasm 3.0 Relaxed SIMD `f64x2.relaxed_madd`.
pub fn congruent_apa_t(a: &DMatrix<f64>, p: &DMatrix<f64>) -> DMatrix<f64> {
    let m = a.nrows();
    let k = a.ncols();
    debug_assert_eq!(p.nrows(), k);
    debug_assert_eq!(p.ncols(), k);

    upload_row_major(0, a);
    upload_row_major(1, p);
    unsafe {
        // Slot 2 = A * P (m x k)
        msckf64_gemm_f64(2, 0, 1, m as i32, k as i32, k as i32, 0);
        // Slot 3 = (A * P) * A^T (m x m)
        msckf64_gemm_f64(3, 2, 0, m as i32, k as i32, m as i32, 1);
    }
    download_row_major(3, m, m)
}

/// Compute `A * B` in Memory64 using Relaxed SIMD `f64x2.relaxed_madd`.
pub fn matmul_ab(a: &DMatrix<f64>, b: &DMatrix<f64>) -> DMatrix<f64> {
    let m = a.nrows();
    let k = a.ncols();
    let n = b.ncols();
    debug_assert_eq!(b.nrows(), k);

    upload_row_major(0, a);
    upload_row_major(1, b);
    unsafe {
        msckf64_gemm_f64(2, 0, 1, m as i32, k as i32, n as i32, 0);
    }
    download_row_major(2, m, n)
}
