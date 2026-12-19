use crate::scene::{RgbPlane, H, N_PX, W};

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// O(1)-per-pixel separable box mean filter using edge-clamped integral rows & columns.
fn box_mean_filter(src: &[f32], r: usize) -> Vec<f32> {
    let mut tmp = vec![0.0f32; N_PX];
    let mut dst = vec![0.0f32; N_PX];

    // Horizontal pass
    for y in 0..H {
        let row = &src[y * W..(y + 1) * W];
        for x in 0..W {
            let x0 = x.saturating_sub(r);
            let x1 = (x + r).min(W - 1);
            let mut sum = 0.0f32;
            for k in x0..=x1 {
                sum += row[k];
            }
            tmp[y * W + x] = sum / ((x1 - x0 + 1) as f32);
        }
    }

    // Vertical pass
    for x in 0..W {
        for y in 0..H {
            let y0 = y.saturating_sub(r);
            let y1 = (y + r).min(H - 1);
            let mut sum = 0.0f32;
            for k in y0..=y1 {
                sum += tmp[k * W + x];
            }
            dst[y * W + x] = sum / ((y1 - y0 + 1) as f32);
        }
    }
    dst
}

fn mul_vec(a: &[f32], b: &[f32]) -> Vec<f32> {
    let mut out = vec![0.0f32; N_PX];
    for i in 0..N_PX {
        out[i] = a[i] * b[i];
    }
    out
}

/// Full 3-Channel Color Guided Image Filter (He, Sun, Tang 2013) refining raw transmission map `p`
/// using the RGB hazy image `I` as guidance.
pub fn color_guided_filter(guide: &RgbPlane, p: &[f32], radius: usize, eps: f32) -> Vec<f32> {
    let mean_ir = box_mean_filter(&guide.r, radius);
    let mean_ig = box_mean_filter(&guide.g, radius);
    let mean_ib = box_mean_filter(&guide.b, radius);
    let mean_p = box_mean_filter(p, radius);

    let corr_ip_r = box_mean_filter(&mul_vec(&guide.r, p), radius);
    let corr_ip_g = box_mean_filter(&mul_vec(&guide.g, p), radius);
    let corr_ip_b = box_mean_filter(&mul_vec(&guide.b, p), radius);

    let var_rr = box_mean_filter(&mul_vec(&guide.r, &guide.r), radius);
    let var_rg = box_mean_filter(&mul_vec(&guide.r, &guide.g), radius);
    let var_rb = box_mean_filter(&mul_vec(&guide.r, &guide.b), radius);
    let var_gg = box_mean_filter(&mul_vec(&guide.g, &guide.g), radius);
    let var_gb = box_mean_filter(&mul_vec(&guide.g, &guide.b), radius);
    let var_bb = box_mean_filter(&mul_vec(&guide.b, &guide.b), radius);

    let mut a_r = vec![0.0f32; N_PX];
    let mut a_g = vec![0.0f32; N_PX];
    let mut a_b = vec![0.0f32; N_PX];
    let mut b_coef = vec![0.0f32; N_PX];

    for i in 0..N_PX {
        let mr = mean_ir[i];
        let mg = mean_ig[i];
        let mb = mean_ib[i];
        let mp = mean_p[i];

        // 3x3 covariance Sigma + eps * I
        let s00 = var_rr[i] - mr * mr + eps;
        let s01 = var_rg[i] - mr * mg;
        let s02 = var_rb[i] - mr * mb;
        let s11 = var_gg[i] - mg * mg + eps;
        let s12 = var_gb[i] - mg * mb;
        let s22 = var_bb[i] - mb * mb + eps;

        let cov0 = corr_ip_r[i] - mr * mp;
        let cov1 = corr_ip_g[i] - mg * mp;
        let cov2 = corr_ip_b[i] - mb * mp;

        // Cofactors of 3x3 symmetric matrix
        let c00 = s11 * s22 - s12 * s12;
        let c01 = s02 * s12 - s01 * s22;
        let c02 = s01 * s12 - s02 * s11;
        let c11 = s00 * s22 - s02 * s02;
        let c12 = s02 * s01 - s00 * s12;
        let c22 = s00 * s11 - s01 * s01;

        let det = s00 * c00 + s01 * c01 + s02 * c02;
        let inv_det = if det.abs() > 1.0e-12 { 1.0 / det } else { 0.0 };

        let ar = (c00 * cov0 + c01 * cov1 + c02 * cov2) * inv_det;
        let ag = (c01 * cov0 + c11 * cov1 + c12 * cov2) * inv_det;
        let ab = (c02 * cov0 + c12 * cov1 + c22 * cov2) * inv_det;

        a_r[i] = ar;
        a_g[i] = ag;
        a_b[i] = ab;
        b_coef[i] = mp - (ar * mr + ag * mg + ab * mb);
    }

    let mean_ar = box_mean_filter(&a_r, radius);
    let mean_ag = box_mean_filter(&a_g, radius);
    let mean_ab = box_mean_filter(&a_b, radius);
    let mean_b = box_mean_filter(&b_coef, radius);

    let mut q = vec![0.0f32; N_PX];
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let v_lo = f32x4_splat(0.08);
        let v_hi = f32x4_splat(1.0);
        let mut i = 0usize;
        while i + 4 <= N_PX {
            let qar = v128_load(mean_ar.as_ptr().add(i) as *const v128);
            let qag = v128_load(mean_ag.as_ptr().add(i) as *const v128);
            let qab = v128_load(mean_ab.as_ptr().add(i) as *const v128);
            let qb = v128_load(mean_b.as_ptr().add(i) as *const v128);
            let ir = v128_load(guide.r.as_ptr().add(i) as *const v128);
            let ig = v128_load(guide.g.as_ptr().add(i) as *const v128);
            let ib = v128_load(guide.b.as_ptr().add(i) as *const v128);

            let dot = f32x4_add(
                f32x4_add(f32x4_mul(qar, ir), f32x4_mul(qag, ig)),
                f32x4_add(f32x4_mul(qab, ib), qb),
            );
            let clamped = f32x4_relaxed_min(f32x4_relaxed_max(dot, v_lo), v_hi);
            v128_store(q.as_mut_ptr().add(i) as *mut v128, clamped);
            i += 4;
        }
        while i < N_PX {
            let val = mean_ar[i] * guide.r[i] + mean_ag[i] * guide.g[i] + mean_ab[i] * guide.b[i] + mean_b[i];
            q[i] = val.clamp(0.08, 1.0);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..N_PX {
            let val = mean_ar[i] * guide.r[i] + mean_ag[i] * guide.g[i] + mean_ab[i] * guide.b[i] + mean_b[i];
            q[i] = val.clamp(0.08, 1.0);
        }
    }
    q
}
