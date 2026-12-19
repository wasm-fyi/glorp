#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// 4-lane SIMD128 f32 exp(x) using range reduction and IEEE-754 exponent scaling
#[inline(always)]
pub unsafe fn exp_f32x4(x_in: v128) -> v128 {
    let x = f32x4_min(f32x4_max(x_in, f32x4_splat(-80.0)), f32x4_splat(80.0));
    let inv_ln2 = f32x4_splat(1.44269504_f32);
    let ln2 = f32x4_splat(0.69314718_f32);

    // k = round_to_nearest_int(x / ln2) via trunc_sat + nearest
    let kf = f32x4_nearest(f32x4_mul(x, inv_ln2));
    let k = i32x4_trunc_sat_f32x4(kf);
    let r = f32x4_sub(x, f32x4_mul(kf, ln2));

    // Degree-5 Taylor polynomial on [-ln2/2, ln2/2]
    let c5 = f32x4_splat(1.0 / 120.0);
    let c4 = f32x4_splat(1.0 / 24.0);
    let c3 = f32x4_splat(1.0 / 6.0);
    let c2 = f32x4_splat(0.5);
    let c1 = f32x4_splat(1.0);

    let mut p = f32x4_add(f32x4_mul(c5, r), c4);
    p = f32x4_add(f32x4_mul(p, r), c3);
    p = f32x4_add(f32x4_mul(p, r), c2);
    p = f32x4_add(f32x4_mul(p, r), c1);
    p = f32x4_add(f32x4_mul(p, r), c1);

    // Scale by 2^k via integer bit-add to IEEE-754 exponent
    let pow2k = i32x4_shl(i32x4_add(k, i32x4_splat(127)), 23);
    f32x4_mul(p, pow2k)
}

/// 4-lane SIMD128 f32 ln(x) for x > 0
#[inline(always)]
pub unsafe fn ln_f32x4(x_in: v128) -> v128 {
    let x = f32x4_max(x_in, f32x4_splat(1e-30));
    let exp_bits = i32x4_sub(u32x4_shr(x, 23), i32x4_splat(127));
    let mant_mask = i32x4_splat(0x007F_FFFF);
    let one_bits = i32x4_splat(0x3F80_0000);
    let mut m = v128_or(v128_and(x, mant_mask), one_bits);
    let mut k = f32x4_convert_i32x4(exp_bits);

    // Normalize m into [sqrt(0.5), sqrt(2)]
    let gt_sqrt2 = f32x4_gt(m, f32x4_splat(1.41421356));
    m = v128_bitselect(f32x4_mul(m, f32x4_splat(0.5)), m, gt_sqrt2);
    k = v128_bitselect(f32x4_add(k, f32x4_splat(1.0)), k, gt_sqrt2);

    let one = f32x4_splat(1.0);
    let y = f32x4_div(f32x4_sub(m, one), f32x4_add(m, one));
    let y2 = f32x4_mul(y, y);

    let mut poly = f32x4_splat(1.0 / 9.0);
    poly = f32x4_add(f32x4_mul(poly, y2), f32x4_splat(1.0 / 7.0));
    poly = f32x4_add(f32x4_mul(poly, y2), f32x4_splat(1.0 / 5.0));
    poly = f32x4_add(f32x4_mul(poly, y2), f32x4_splat(1.0 / 3.0));
    poly = f32x4_add(f32x4_mul(poly, y2), one);

    let lnm = f32x4_mul(f32x4_mul(f32x4_splat(2.0), y), poly);
    f32x4_add(lnm, f32x4_mul(k, f32x4_splat(0.69314718)))
}

/// 4-lane SIMD128 Beasley-Springer-Moro / Acklam inverse normal CDF for p in (0, 1)
#[inline(always)]
pub unsafe fn norm_invcdf_f32x4(p_in: v128) -> v128 {
    let p = f32x4_min(f32x4_max(p_in, f32x4_splat(1e-7)), f32x4_splat(1.0 - 1e-7));
    let half = f32x4_splat(0.5);
    let one = f32x4_splat(1.0);

    // Central region [0.08, 0.92] Moro polynomial
    let y = f32x4_sub(p, half);
    let r = f32x4_mul(y, y);
    let mut num = f32x4_splat(-25.4410605);
    num = f32x4_add(f32x4_mul(num, r), f32x4_splat(41.3911977));
    num = f32x4_add(f32x4_mul(num, r), f32x4_splat(-18.6150006));
    num = f32x4_add(f32x4_mul(num, r), f32x4_splat(2.50662823));
    let mut den = f32x4_splat(3.13082909);
    den = f32x4_add(f32x4_mul(den, r), f32x4_splat(-21.0622410));
    den = f32x4_add(f32x4_mul(den, r), f32x4_splat(23.0833674));
    den = f32x4_add(f32x4_mul(den, r), f32x4_splat(-8.47351093));
    den = f32x4_add(f32x4_mul(den, r), one);
    let z_central = f32x4_div(f32x4_mul(y, num), den);

    // Tail region rational approximation
    let upper = f32x4_gt(p, half);
    let p_tail = v128_bitselect(f32x4_sub(one, p), p, upper);
    let q = f32x4_sqrt(f32x4_mul(f32x4_splat(-2.0), ln_f32x4(p_tail)));

    let mut tnum = f32x4_splat(-0.007784894);
    tnum = f32x4_add(f32x4_mul(tnum, q), f32x4_splat(-0.322396458));
    tnum = f32x4_add(f32x4_mul(tnum, q), f32x4_splat(-2.400758277));
    tnum = f32x4_add(f32x4_mul(tnum, q), f32x4_splat(-2.549732539));
    tnum = f32x4_add(f32x4_mul(tnum, q), f32x4_splat(4.374664141));
    tnum = f32x4_add(f32x4_mul(tnum, q), f32x4_splat(2.938163983));

    let mut tden = f32x4_splat(0.007784696);
    tden = f32x4_add(f32x4_mul(tden, q), f32x4_splat(0.322467129));
    tden = f32x4_add(f32x4_mul(tden, q), f32x4_splat(2.445134137));
    tden = f32x4_add(f32x4_mul(tden, q), f32x4_splat(3.754408662));
    tden = f32x4_add(f32x4_mul(tden, q), one);

    let z_tail_neg = f32x4_div(tnum, tden);
    let z_tail = v128_bitselect(f32x4_neg(z_tail_neg), z_tail_neg, upper);

    let is_central = v128_and(
        f32x4_ge(p, f32x4_splat(0.08)),
        f32x4_le(p, f32x4_splat(0.92)),
    );
    v128_bitselect(z_central, z_tail, is_central)
}

#[inline(always)]
pub unsafe fn hsum_f32x4(v: v128) -> f64 {
    f32x4_extract_lane::<0>(v) as f64
        + f32x4_extract_lane::<1>(v) as f64
        + f32x4_extract_lane::<2>(v) as f64
        + f32x4_extract_lane::<3>(v) as f64
}
