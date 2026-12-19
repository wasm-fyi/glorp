use core::arch::wasm32::*;
use crate::weights::{Conv2dFolded, LinearLayer};

/// Pointwise 1x1 convolution executed via matrixmultiply::sgemm:
///   W: [out_c x in_c] * X: [in_c x (H*W)] -> Y: [out_c x (H*W)]
/// followed by folded bias addition and optional ReLU using SIMD128 f32x4.
pub fn conv1x1_sgemm(
    layer: &Conv2dFolded,
    input: &[f32],
    h: usize,
    w: usize,
    relu: bool,
    output: &mut [f32],
) {
    let hw = h * w;
    let m = layer.out_c;
    let k = layer.in_c;
    let n = hw;

    unsafe {
        matrixmultiply::sgemm(
            m,
            k,
            n,
            1.0,
            layer.weights.as_ptr(),
            k as isize,
            1,
            input.as_ptr(),
            n as isize,
            1,
            0.0,
            output.as_mut_ptr(),
            n as isize,
            1,
        );
    }

    let zero = f32x4_splat(0.0);
    for oc in 0..m {
        let b = layer.bias[oc];
        let vb = f32x4_splat(b);
        let row = &mut output[oc * hw..(oc + 1) * hw];
        let mut i = 0;
        while i + 4 <= hw {
            unsafe {
                let p = row.as_mut_ptr().add(i) as *mut v128;
                let mut v = f32x4_add(v128_load(p), vb);
                if relu {
                    v = f32x4_max(v, zero);
                }
                v128_store(p, v);
            }
            i += 4;
        }
        while i < hw {
            let mut val = row[i] + b;
            if relu && val < 0.0 {
                val = 0.0;
            }
            row[i] = val;
            i += 1;
        }
    }
}

/// Spatial 3x3 convolution (stride 1 or 2, pad 1) with folded bias and optional ReLU.
/// Uses SIMD128 f32x4 across horizontal output pixels when stride == 1 and w >= 4.
pub fn conv3x3_simd(
    layer: &Conv2dFolded,
    input: &[f32],
    in_h: usize,
    in_w: usize,
    relu: bool,
    output: &mut [f32],
) -> (usize, usize) {
    let stride = layer.stride;
    let pad = layer.pad;
    let out_h = (in_h + 2 * pad - 3) / stride + 1;
    let out_w = (in_w + 2 * pad - 3) / stride + 1;
    let in_hw = in_h * in_w;
    let out_hw = out_h * out_w;
    let k_per_oc = layer.in_c * 9;

    for oc in 0..layer.out_c {
        let bias = layer.bias[oc];
        let w_oc = &layer.weights[oc * k_per_oc..(oc + 1) * k_per_oc];
        let out_plane = &mut output[oc * out_hw..(oc + 1) * out_hw];
        out_plane.fill(bias);

        for ic in 0..layer.in_c {
            let in_plane = &input[ic * in_hw..(ic + 1) * in_hw];
            let w_ic = &w_oc[ic * 9..(ic + 1) * 9];

            for ky in 0..3 {
                for kx in 0..3 {
                    let wt = w_ic[ky * 3 + kx];
                    let vwt = f32x4_splat(wt);

                    for oy in 0..out_h {
                        let iy_signed = (oy * stride + ky) as isize - (pad as isize);
                        if iy_signed < 0 || iy_signed >= (in_h as isize) {
                            continue;
                        }
                        let iy = iy_signed as usize;
                        let in_row = &in_plane[iy * in_w..(iy + 1) * in_w];
                        let out_row = &mut out_plane[oy * out_w..(oy + 1) * out_w];

                        if stride == 1 {
                            // Valid horizontal range in output where ix = ox + kx - pad is in [0, in_w)
                            let ox_start = if kx < pad { pad - kx } else { 0 };
                            let ox_end_raw = in_w + pad - kx;
                            let ox_end = if ox_end_raw < out_w { ox_end_raw } else { out_w };
                            let mut ox = ox_start;
                            while ox + 4 <= ox_end {
                                let ix = ox + kx - pad;
                                unsafe {
                                    let vx = v128_load(in_row.as_ptr().add(ix) as *const v128);
                                    let op = out_row.as_mut_ptr().add(ox) as *mut v128;
                                    let acc = f32x4_add(v128_load(op), f32x4_mul(vx, vwt));
                                    v128_store(op, acc);
                                }
                                ox += 4;
                            }
                            while ox < ox_end {
                                let ix = ox + kx - pad;
                                out_row[ox] += in_row[ix] * wt;
                                ox += 1;
                            }
                        } else {
                            for ox in 0..out_w {
                                let ix_signed = (ox * stride + kx) as isize - (pad as isize);
                                if ix_signed >= 0 && ix_signed < (in_w as isize) {
                                    out_row[ox] += in_row[ix_signed as usize] * wt;
                                }
                            }
                        }
                    }
                }
            }
        }

        if relu {
            let zero = f32x4_splat(0.0);
            let mut i = 0;
            while i + 4 <= out_hw {
                unsafe {
                    let p = out_plane.as_mut_ptr().add(i) as *mut v128;
                    v128_store(p, f32x4_max(v128_load(p), zero));
                }
                i += 4;
            }
            while i < out_hw {
                if out_plane[i] < 0.0 {
                    out_plane[i] = 0.0;
                }
                i += 1;
            }
        }
    }

    (out_h, out_w)
}

/// 3x3 stride-2 max pooling with padding 1
pub fn maxpool3x3_s2(
    input: &[f32],
    c: usize,
    in_h: usize,
    in_w: usize,
    output: &mut [f32],
) -> (usize, usize) {
    let out_h = (in_h + 2 - 3) / 2 + 1;
    let out_w = (in_w + 2 - 3) / 2 + 1;
    let in_hw = in_h * in_w;
    let out_hw = out_h * out_w;

    for ch in 0..c {
        let src = &input[ch * in_hw..(ch + 1) * in_hw];
        let dst = &mut output[ch * out_hw..(ch + 1) * out_hw];
        for oy in 0..out_h {
            for ox in 0..out_w {
                let mut m = f32::NEG_INFINITY;
                for ky in 0..3 {
                    let iy = (oy * 2 + ky) as isize - 1;
                    if iy < 0 || iy >= in_h as isize {
                        continue;
                    }
                    let row = iy as usize * in_w;
                    for kx in 0..3 {
                        let ix = (ox * 2 + kx) as isize - 1;
                        if ix >= 0 && ix < in_w as isize {
                            let val = src[row + ix as usize];
                            if val > m {
                                m = val;
                            }
                        }
                    }
                }
                dst[oy * out_w + ox] = m;
            }
        }
    }
    (out_h, out_w)
}

/// Fused residual addition + ReLU: dst[i] = max(0, dst[i] + skip[i]) via SIMD128.
pub fn add_relu_simd(dst: &mut [f32], skip: &[f32]) {
    let n = dst.len();
    let zero = f32x4_splat(0.0);
    let mut i = 0;
    while i + 4 <= n {
        unsafe {
            let dp = dst.as_mut_ptr().add(i) as *mut v128;
            let sp = skip.as_ptr().add(i) as *const v128;
            let sum = f32x4_add(v128_load(dp), v128_load(sp));
            v128_store(dp, f32x4_max(sum, zero));
        }
        i += 4;
    }
    while i < n {
        let v = dst[i] + skip[i];
        dst[i] = if v > 0.0 { v } else { 0.0 };
        i += 1;
    }
}

/// Global Average Pooling over spatial HxW per channel using SIMD128.
pub fn global_avg_pool_simd(input: &[f32], c: usize, hw: usize, output: &mut [f32]) {
    let inv = 1.0 / (hw as f32);
    for ch in 0..c {
        let plane = &input[ch * hw..(ch + 1) * hw];
        let mut vacc = f32x4_splat(0.0);
        let mut i = 0;
        while i + 4 <= hw {
            unsafe {
                let v = v128_load(plane.as_ptr().add(i) as *const v128);
                vacc = f32x4_add(vacc, v);
            }
            i += 4;
        }
        let mut sum = f32x4_extract_lane::<0>(vacc)
            + f32x4_extract_lane::<1>(vacc)
            + f32x4_extract_lane::<2>(vacc)
            + f32x4_extract_lane::<3>(vacc);
        while i < hw {
            sum += plane[i];
            i += 1;
        }
        output[ch] = sum * inv;
    }
}

/// Linear classifier head via matrixmultiply::sgemm + numerically stable softmax.
pub fn classifier_head(layer: &LinearLayer, pooled: &[f32], probs: &mut [f32]) {
    let m = layer.out_dim;
    let k = layer.in_dim;
    let mut logits = vec![0.0f32; m];
    unsafe {
        matrixmultiply::sgemm(
            m,
            k,
            1,
            1.0,
            layer.weights.as_ptr(),
            k as isize,
            1,
            pooled.as_ptr(),
            1,
            1,
            0.0,
            logits.as_mut_ptr(),
            1,
            1,
        );
    }

    let mut max_l = f32::NEG_INFINITY;
    for i in 0..m {
        logits[i] += layer.bias[i];
        if logits[i] > max_l {
            max_l = logits[i];
        }
    }

    let mut sum_exp = 0.0f32;
    for i in 0..m {
        let e = libm::expf(logits[i] - max_l);
        probs[i] = e;
        sum_exp += e;
    }
    let inv = 1.0 / sum_exp;
    for i in 0..m {
        probs[i] *= inv;
    }
}

/// Quantize f32 slice using Wasm2 i32x4.trunc_sat_f32x4_s into i32 buffer.
pub fn quantize_simd_i32(src: &[f32], scale: f32, dst: &mut [i32]) {
    let vscale = f32x4_splat(scale);
    let vmin = f32x4_splat(-1_000_000.0);
    let vmax = f32x4_splat(1_000_000.0);
    let mut i = 0;
    while i + 4 <= src.len() {
        unsafe {
            let v = v128_load(src.as_ptr().add(i) as *const v128);
            let scaled = f32x4_min(f32x4_max(f32x4_mul(v, vscale), vmin), vmax);
            let qi = i32x4_trunc_sat_f32x4(scaled);
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, qi);
        }
        i += 4;
    }
    while i < src.len() {
        let s = (src[i] * scale).clamp(-1_000_000.0, 1_000_000.0);
        dst[i] = s as i32;
        i += 1;
    }
}
