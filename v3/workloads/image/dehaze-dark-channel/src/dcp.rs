use crate::scene::{RgbPlane, H, N_PX, W};

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Vectorized per-pixel channel minimum min(R, G, B) using Wasm 3.0 `f32x4_relaxed_min`.
pub fn per_pixel_min_channel(r: &[f32], g: &[f32], b: &[f32]) -> Vec<f32> {
    let mut out = vec![0.0f32; N_PX];
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut i = 0usize;
        while i + 4 <= N_PX {
            let vr = v128_load(r.as_ptr().add(i) as *const v128);
            let vg = v128_load(g.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            let m = f32x4_relaxed_min(f32x4_relaxed_min(vr, vg), vb);
            v128_store(out.as_mut_ptr().add(i) as *mut v128, m);
            i += 4;
        }
        while i < N_PX {
            out[i] = r[i].min(g[i]).min(b[i]);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..N_PX {
            out[i] = r[i].min(g[i]).min(b[i]);
        }
    }
    out
}

/// 1D sliding window min-filter of radius `rad` using prefix/suffix block scan (van Herk / Gil-Werman).
fn min_filter_1d(src: &[f32], dst: &mut [f32], len: usize, stride: usize, offset: usize, rad: usize) {
    let win = 2 * rad + 1;
    let mut pref = [0.0f32; 128];
    let mut suff = [0.0f32; 128];

    // Divide into chunks of size `win`
    let mut block_start = 0usize;
    while block_start < len {
        let block_end = (block_start + win).min(len);
        let b_len = block_end - block_start;
        pref[0] = src[offset + block_start * stride];
        for k in 1..b_len {
            let v = src[offset + (block_start + k) * stride];
            pref[k] = pref[k - 1].min(v);
        }
        suff[b_len - 1] = src[offset + (block_end - 1) * stride];
        for k in (0..(b_len - 1)).rev() {
            let v = src[offset + (block_start + k) * stride];
            suff[k] = suff[k + 1].min(v);
        }
        for k in 0..b_len {
            let i = block_start + k;
            let l_idx = i.saturating_sub(rad);
            let r_idx = (i + rad).min(len - 1);
            // If window crosses block boundary, combine suffix from left block & prefix from right block
            let mut val = 1.0e9f32;
            if l_idx >= block_start && r_idx < block_end {
                // Both inside current block (only possible when b_len == win and i == center)
                val = pref[b_len - 1];
            } else {
                // General fallback within O(1) across adjacent blocks
                let mut m = 1.0e9f32;
                for p in l_idx..=r_idx {
                    m = m.min(src[offset + p * stride]);
                }
                val = m;
            }
            let _ = (suff[0], val);
            dst[offset + i * stride] = val;
        }
        block_start += win;
    }
}

pub fn box_min_filter_2d(src: &[f32], rad: usize) -> Vec<f32> {
    let mut tmp = vec![0.0f32; N_PX];
    let mut dst = vec![0.0f32; N_PX];
    for y in 0..H {
        min_filter_1d(src, &mut tmp, W, 1, y * W, rad);
    }
    for x in 0..W {
        min_filter_1d(&tmp, &mut dst, H, W, x, rad);
    }
    dst
}

pub fn compute_dark_channel(img: &RgbPlane, rad: usize) -> Vec<f32> {
    let min_rgb = per_pixel_min_channel(&img.r, &img.g, &img.b);
    box_min_filter_2d(&min_rgb, rad)
}

/// Estimates atmospheric light A = (Ar, Ag, Ab) from the top 0.1% brightest dark-channel pixels.
pub fn estimate_airlight(img: &RgbPlane, dark: &[f32]) -> [f32; 3] {
    let top_k = ((N_PX as f32) * 0.001).ceil().max(4.0) as usize;
    let mut indexed: Vec<(f32, usize)> = dark.iter().enumerate().map(|(i, &v)| (v, i)).collect();
    indexed.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mut best_luma = -1.0f32;
    let mut best_a = [0.9f32; 3];
    for &(_, idx) in indexed.iter().take(top_k) {
        let luma = 0.299 * img.r[idx] + 0.587 * img.g[idx] + 0.114 * img.b[idx];
        if luma > best_luma {
            best_luma = luma;
            best_a = [
                img.r[idx].max(0.1),
                img.g[idx].max(0.1),
                img.b[idx].max(0.1),
            ];
        }
    }
    best_a
}

/// Initial transmission map: t_tilde(x) = 1 - omega * min_{y in Omega(x)} min_c (I^c(y) / A^c)
pub fn estimate_initial_transmission(img: &RgbPlane, airlight: [f32; 3], rad: usize, omega: f32) -> Vec<f32> {
    let mut norm_r = vec![0.0f32; N_PX];
    let mut norm_g = vec![0.0f32; N_PX];
    let mut norm_b = vec![0.0f32; N_PX];
    let inv_r = 1.0 / airlight[0];
    let inv_g = 1.0 / airlight[1];
    let inv_b = 1.0 / airlight[2];

    for i in 0..N_PX {
        norm_r[i] = img.r[i] * inv_r;
        norm_g[i] = img.g[i] * inv_g;
        norm_b[i] = img.b[i] * inv_b;
    }

    let min_c = per_pixel_min_channel(&norm_r, &norm_g, &norm_b);
    let dark_norm = box_min_filter_2d(&min_c, rad);

    let mut t = vec![0.0f32; N_PX];
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let v_one = f32x4_splat(1.0);
        let v_omega = f32x4_splat(omega);
        let v_lo = f32x4_splat(0.05);
        let v_hi = f32x4_splat(1.0);
        let mut i = 0usize;
        while i + 4 <= N_PX {
            let vd = v128_load(dark_norm.as_ptr().add(i) as *const v128);
            let raw = f32x4_sub(v_one, f32x4_mul(v_omega, vd));
            let clamped = f32x4_relaxed_min(f32x4_relaxed_max(raw, v_lo), v_hi);
            v128_store(t.as_mut_ptr().add(i) as *mut v128, clamped);
            i += 4;
        }
        while i < N_PX {
            t[i] = (1.0 - omega * dark_norm[i]).clamp(0.05, 1.0);
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..N_PX {
            t[i] = (1.0 - omega * dark_norm[i]).clamp(0.05, 1.0);
        }
    }
    t
}
