use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;

/// CSR symmetric sparse matrix.
pub struct CsrMatrix {
    pub n: usize,
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<usize>,
    pub values: Vec<f64>,
}

impl CsrMatrix {
    pub fn from_triplets(n: usize, triplets: &[(usize, usize, f64)]) -> Self {
        let mut rows: Vec<Vec<(usize, f64)>> = vec![Vec::new(); n];
        for &(r, c, v) in triplets {
            if v != 0.0 {
                rows[r].push((c, v));
            }
        }
        let mut row_ptr = Vec::with_capacity(n + 1);
        let mut col_idx = Vec::new();
        let mut values = Vec::new();
        row_ptr.push(0);
        for row in &mut rows {
            row.sort_unstable_by_key(|&(c, _)| c);
            // Coalesce duplicate entries in the same row/col
            let mut merged: Vec<(usize, f64)> = Vec::with_capacity(row.len());
            for &(c, v) in row.iter() {
                if let Some(last) = merged.last_mut() {
                    if last.0 == c {
                        last.1 += v;
                        continue;
                    }
                }
                merged.push((c, v));
            }
            for (c, v) in merged {
                if libm::fabs(v) > 0.0 {
                    col_idx.push(c);
                    values.push(v);
                }
            }
            row_ptr.push(col_idx.len());
        }
        Self {
            n,
            row_ptr,
            col_idx,
            values,
        }
    }

    /// SIMD128 sparse matrix-vector multiply y = A * x.
    pub fn spmv(&self, x: &[f64], y: &mut [f64]) {
        for r in 0..self.n {
            let start = self.row_ptr[r];
            let end = self.row_ptr[r + 1];
            let mut k = start;
            let mut sum = 0.0;
            unsafe {
                let mut acc = f64x2_splat(0.0);
                while k + 1 < end {
                    let v0 = *self.values.get_unchecked(k);
                    let v1 = *self.values.get_unchecked(k + 1);
                    let x0 = *x.get_unchecked(*self.col_idx.get_unchecked(k));
                    let x1 = *x.get_unchecked(*self.col_idx.get_unchecked(k + 1));
                    let vv = f64x2(v0, v1);
                    let vx = f64x2(x0, x1);
                    acc = f64x2_add(acc, f64x2_mul(vv, vx));
                    k += 2;
                }
                sum += f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
            }
            if k < end {
                sum += self.values[k] * x[self.col_idx[k]];
            }
            y[r] = sum;
        }
    }
}

#[inline]
pub fn simd_dot(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len();
    let mut i = 0;
    let mut sum = 0.0;
    unsafe {
        let mut acc = f64x2_splat(0.0);
        while i + 1 < n {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f64x2_add(acc, f64x2_mul(va, vb));
            i += 2;
        }
        sum += f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    }
    if i < n {
        sum += a[i] * b[i];
    }
    sum
}

#[inline]
pub fn simd_norm2(a: &[f64]) -> f64 {
    libm::sqrt(simd_dot(a, a))
}

#[inline]
pub fn simd_axpy(y: &mut [f64], alpha: f64, x: &[f64]) {
    let n = y.len();
    let mut i = 0;
    unsafe {
        let va = f64x2_splat(alpha);
        while i + 1 < n {
            let vy = v128_load(y.as_ptr().add(i) as *const v128);
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let res = f64x2_add(vy, f64x2_mul(va, vx));
            v128_store(y.as_mut_ptr().add(i) as *mut v128, res);
            i += 2;
        }
    }
    if i < n {
        y[i] += alpha * x[i];
    }
}

/// Computes w_new = (z - delta * w1 - eps * w0) * inv_gamma and x += phi * w_new via f64x2 SIMD.
#[inline]
pub fn simd_minres_update(
    x: &mut [f64],
    w_new: &mut [f64],
    z: &[f64],
    w1: &[f64],
    w0: &[f64],
    delta: f64,
    eps: f64,
    inv_gamma: f64,
    phi: f64,
) {
    let n = x.len();
    let mut i = 0;
    unsafe {
        let vd = f64x2_splat(delta);
        let ve = f64x2_splat(eps);
        let vig = f64x2_splat(inv_gamma);
        let vphi = f64x2_splat(phi);
        while i + 1 < n {
            let vz = v128_load(z.as_ptr().add(i) as *const v128);
            let vw1 = v128_load(w1.as_ptr().add(i) as *const v128);
            let vw0 = v128_load(w0.as_ptr().add(i) as *const v128);
            let vx = v128_load(x.as_ptr().add(i) as *const v128);

            let num = f64x2_sub(f64x2_sub(vz, f64x2_mul(vd, vw1)), f64x2_mul(ve, vw0));
            let wn = f64x2_mul(num, vig);
            let nx = f64x2_add(vx, f64x2_mul(vphi, wn));
            v128_store(w_new.as_mut_ptr().add(i) as *mut v128, wn);
            v128_store(x.as_mut_ptr().add(i) as *mut v128, nx);
            i += 2;
        }
    }
    if i < n {
        let wn = (z[i] - delta * w1[i] - eps * w0[i]) * inv_gamma;
        w_new[i] = wn;
        x[i] += phi * wn;
    }
}
