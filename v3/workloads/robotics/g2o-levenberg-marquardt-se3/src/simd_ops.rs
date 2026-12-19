use core::arch::wasm32::{f64x2_mul, f64x2_relaxed_madd, f64x2_splat, v128_load, v128_store};

/// Relaxed-SIMD FMA rank-1 symmetric Hessian update: H += w * j * j^T (6x6 row-major)
#[inline]
pub fn relaxed_rank1_6x6(h: &mut [f64; 36], j: &[f64; 6], w: f64) {
    unsafe {
        let j01 = v128_load(j.as_ptr() as *const _);
        let j23 = v128_load(j.as_ptr().add(2) as *const _);
        let j45 = v128_load(j.as_ptr().add(4) as *const _);

        for r in 0..6 {
            let s = f64x2_splat(w * j[r]);
            let base = h.as_mut_ptr().add(r * 6);
            let h01 = v128_load(base as *const _);
            let h23 = v128_load(base.add(2) as *const _);
            let h45 = v128_load(base.add(4) as *const _);

            v128_store(base as *mut _, f64x2_relaxed_madd(s, j01, h01));
            v128_store(base.add(2) as *mut _, f64x2_relaxed_madd(s, j23, h23));
            v128_store(base.add(4) as *mut _, f64x2_relaxed_madd(s, j45, h45));
        }
    }
}

/// Relaxed-SIMD FMA RHS accumulation: g += s * j (length 6)
#[inline]
pub fn relaxed_axpy_6(g: &mut [f64; 6], j: &[f64; 6], s: f64) {
    unsafe {
        let vs = f64x2_splat(s);
        for k in (0..6).step_by(2) {
            let vp = g.as_mut_ptr().add(k);
            let jp = j.as_ptr().add(k);
            let cur = v128_load(vp as *const _);
            let jv = v128_load(jp as *const _);
            v128_store(vp as *mut _, f64x2_relaxed_madd(vs, jv, cur));
        }
    }
}

/// Relaxed-SIMD Schur block outer subtraction: out_6x6 -= A_6x3 * B_6x3^T
/// where A = E_i * C_inv (6x3 row-major) and B = E_k (6x3 row-major)
#[inline]
pub fn relaxed_schur_block_6x6(
    a_6x3: &[[f64; 3]; 6],
    b_6x3: &[[f64; 3]; 6],
    out: &mut [f64; 36],
) {
    unsafe {
        let mut b0 = [0.0f64; 6];
        let mut b1 = [0.0f64; 6];
        let mut b2 = [0.0f64; 6];
        for c in 0..6 {
            b0[c] = b_6x3[c][0];
            b1[c] = b_6x3[c][1];
            b2[c] = b_6x3[c][2];
        }
        let vb0_01 = v128_load(b0.as_ptr() as *const _);
        let vb0_23 = v128_load(b0.as_ptr().add(2) as *const _);
        let vb0_45 = v128_load(b0.as_ptr().add(4) as *const _);

        let vb1_01 = v128_load(b1.as_ptr() as *const _);
        let vb1_23 = v128_load(b1.as_ptr().add(2) as *const _);
        let vb1_45 = v128_load(b1.as_ptr().add(4) as *const _);

        let vb2_01 = v128_load(b2.as_ptr() as *const _);
        let vb2_23 = v128_load(b2.as_ptr().add(2) as *const _);
        let vb2_45 = v128_load(b2.as_ptr().add(4) as *const _);

        for r in 0..6 {
            let a0 = f64x2_splat(a_6x3[r][0]);
            let a1 = f64x2_splat(a_6x3[r][1]);
            let a2 = f64x2_splat(a_6x3[r][2]);

            let p01 = f64x2_relaxed_madd(a2, vb2_01, f64x2_relaxed_madd(a1, vb1_01, f64x2_mul(a0, vb0_01)));
            let p23 = f64x2_relaxed_madd(a2, vb2_23, f64x2_relaxed_madd(a1, vb1_23, f64x2_mul(a0, vb0_23)));
            let p45 = f64x2_relaxed_madd(a2, vb2_45, f64x2_relaxed_madd(a1, vb1_45, f64x2_mul(a0, vb0_45)));

            let base = out.as_mut_ptr().add(r * 6);
            v128_store(base as *mut _, p01);
            v128_store(base.add(2) as *mut _, p23);
            v128_store(base.add(4) as *mut _, p45);
        }
    }
}
