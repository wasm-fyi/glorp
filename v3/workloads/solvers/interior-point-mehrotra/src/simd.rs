//! Wasm 3.0 SIMD128 & Relaxed-SIMD numerical kernels for interior-point linear algebra.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Dot product `sum(a[i] * b[i])` accelerated with Wasm 3.0 `f64x2_relaxed_madd`.
#[inline]
pub fn dot_relaxed(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len().min(b.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut acc0 = f64x2_splat(0.0);
        let mut acc1 = f64x2_splat(0.0);
        let mut i = 0;
        let pa = a.as_ptr();
        let pb = b.as_ptr();
        while i + 4 <= n {
            let va0 = v128_load(pa.add(i) as *const v128);
            let vb0 = v128_load(pb.add(i) as *const v128);
            let va1 = v128_load(pa.add(i + 2) as *const v128);
            let vb1 = v128_load(pb.add(i + 2) as *const v128);
            acc0 = f64x2_relaxed_madd(va0, vb0, acc0);
            acc1 = f64x2_relaxed_madd(va1, vb1, acc1);
            i += 4;
        }
        let acc = f64x2_add(acc0, acc1);
        let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        while i < n {
            sum += *pa.add(i) * *pb.add(i);
            i += 1;
        }
        sum
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0;
        for i in 0..n {
            sum += a[i] * b[i];
        }
        sum
    }
}

/// Squared Euclidean norm `sum(v[i]^2)` using `f64x2_relaxed_madd`.
#[inline]
pub fn norm2_relaxed(v: &[f64]) -> f64 {
    dot_relaxed(v, v).sqrt()
}

/// AXPY: `y[i] += alpha * x[i]` using Wasm 3.0 `f64x2_relaxed_madd`.
#[inline]
pub fn axpy_relaxed(alpha: f64, x: &[f64], y: &mut [f64]) {
    let n = x.len().min(y.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let va = f64x2_splat(alpha);
        let px = x.as_ptr();
        let py = y.as_mut_ptr();
        let mut i = 0;
        while i + 2 <= n {
            let vx = v128_load(px.add(i) as *const v128);
            let vy = v128_load(py.add(i) as *const v128);
            let out = f64x2_relaxed_madd(va, vx, vy);
            v128_store(py.add(i) as *mut v128, out);
            i += 2;
        }
        while i < n {
            *py.add(i) += alpha * *px.add(i);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            y[i] += alpha * x[i];
        }
    }
}

/// Computes Gondzio centrality corrector target:
///   `t[i] = clamp((x[i] + ap*dx[i]) * (s[i] + ad*ds[i]), lo, hi) - v[i]`
/// using `f64x2_relaxed_madd`, `f64x2_relaxed_min`, and `f64x2_relaxed_max`.
#[inline]
pub fn gondzio_centrality_target_relaxed(
    x: &[f64],
    dx: &[f64],
    s: &[f64],
    ds: &[f64],
    ap: f64,
    ad: f64,
    lo: f64,
    hi: f64,
    out_t: &mut [f64],
) {
    let n = x.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vap = f64x2_splat(ap);
        let vad = f64x2_splat(ad);
        let vlo = f64x2_splat(lo);
        let vhi = f64x2_splat(hi);
        let mut i = 0;
        while i + 2 <= n {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let vdx = v128_load(dx.as_ptr().add(i) as *const v128);
            let vs = v128_load(s.as_ptr().add(i) as *const v128);
            let vds = v128_load(ds.as_ptr().add(i) as *const v128);

            let xt = f64x2_relaxed_madd(vap, vdx, vx);
            let st = f64x2_relaxed_madd(vad, vds, vs);
            let prod = f64x2_mul(xt, st);
            let clamped = f64x2_relaxed_min(f64x2_relaxed_max(prod, vlo), vhi);
            let diff = f64x2_sub(clamped, prod);
            v128_store(out_t.as_mut_ptr().add(i) as *mut v128, diff);
            i += 2;
        }
        while i < n {
            let v = (x[i] + ap * dx[i]) * (s[i] + ad * ds[i]);
            let c = v.max(lo).min(hi);
            out_t[i] = c - v;
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            let v = (x[i] + ap * dx[i]) * (s[i] + ad * ds[i]);
            let c = v.max(lo).min(hi);
            out_t[i] = c - v;
        }
    }
}

/// Computes maximum feasible step length `alpha <= 1.0` such that `v[i] + alpha * dv[i] >= 0`.
#[inline]
pub fn max_step_relaxed(v: &[f64], dv: &[f64]) -> f64 {
    let n = v.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut vmin = f64x2_splat(1.0);
        let vzero = f64x2_splat(0.0);
        let vone = f64x2_splat(1.0);
        let mut i = 0;
        while i + 2 <= n {
            let vv = v128_load(v.as_ptr().add(i) as *const v128);
            let vdv = v128_load(dv.as_ptr().add(i) as *const v128);
            let neg_mask = f64x2_lt(vdv, vzero);
            // Safe denominator: if dv >= 0 use -1.0 (masked out anyway)
            let safe_dv = v128_bitselect(vdv, f64x2_splat(-1.0), neg_mask);
            let ratio = f64x2_div(f64x2_neg(vv), safe_dv);
            let cand = v128_bitselect(ratio, vone, neg_mask);
            vmin = f64x2_relaxed_min(vmin, cand);
            i += 2;
        }
        let mut alpha = f64x2_extract_lane::<0>(vmin).min(f64x2_extract_lane::<1>(vmin));
        while i < n {
            if dv[i] < 0.0 {
                let r = -v[i] / dv[i];
                if r < alpha {
                    alpha = r;
                }
            }
            i += 1;
        }
        alpha.max(0.0)
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut alpha = 1.0_f64;
        for i in 0..n {
            if dv[i] < 0.0 {
                let r = -v[i] / dv[i];
                if r < alpha {
                    alpha = r;
                }
            }
        }
        alpha.max(0.0)
    }
}

/// Computes `out[i] = -x[i] * s[i] + sigma_mu - dx[i] * ds[i]` using `f64x2_relaxed_nmadd`.
#[inline]
pub fn mehrotra_rhs_relaxed(
    x: &[f64],
    s: &[f64],
    dx_aff: &[f64],
    ds_aff: &[f64],
    sigma_mu: f64,
    out: &mut [f64],
) {
    let n = x.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vsm = f64x2_splat(sigma_mu);
        let mut i = 0;
        while i + 2 <= n {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let vs = v128_load(s.as_ptr().add(i) as *const v128);
            let vdx = v128_load(dx_aff.as_ptr().add(i) as *const v128);
            let vds = v128_load(ds_aff.as_ptr().add(i) as *const v128);
            // vsm - vx*vs - vdx*vds
            let t1 = f64x2_relaxed_nmadd(vx, vs, vsm);
            let t2 = f64x2_relaxed_nmadd(vdx, vds, t1);
            v128_store(out.as_mut_ptr().add(i) as *mut v128, t2);
            i += 2;
        }
        while i < n {
            out[i] = sigma_mu - x[i] * s[i] - dx_aff[i] * ds_aff[i];
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            out[i] = sigma_mu - x[i] * s[i] - dx_aff[i] * ds_aff[i];
        }
    }
}
