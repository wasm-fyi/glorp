use core::arch::wasm32::*;
use crate::conv_transpose::{conv2d_nchw, leaky_relu_inplace, Tensor3D};

/// Precomputed 1D bilinear interpolation indices and fractional weights.
struct BilinearMap {
    idx0: Vec<usize>,
    idx1: Vec<usize>,
    frac: Vec<f32>,
}

fn build_bilinear_map(in_len: usize, out_len: usize, align_corners: bool) -> BilinearMap {
    let mut idx0 = Vec::with_capacity(out_len);
    let mut idx1 = Vec::with_capacity(out_len);
    let mut frac = Vec::with_capacity(out_len);

    for o in 0..out_len {
        let src = if align_corners {
            if out_len <= 1 {
                0.0f32
            } else {
                (o as f32) * ((in_len - 1) as f32) / ((out_len - 1) as f32)
            }
        } else {
            let scale = (in_len as f32) / (out_len as f32);
            ((o as f32) + 0.5) * scale - 0.5
        };

        let clamped = src.clamp(0.0, (in_len - 1) as f32);
        let i0 = clamped as usize;
        let i1 = (i0 + 1).min(in_len - 1);
        let f = clamped - (i0 as f32);
        idx0.push(i0);
        idx1.push(i1);
        frac.push(f);
    }

    BilinearMap { idx0, idx1, frac }
}

/// Bilinear 2D upsampling supporting both `align_corners = false` (half-pixel center)
/// and `align_corners = true`, vectorized across 4 output columns with relaxed FMA.
pub fn bilinear_upsample_2d(
    input: &Tensor3D,
    out_h: usize,
    out_w: usize,
    align_corners: bool,
) -> Tensor3D {
    let y_map = build_bilinear_map(input.h, out_h, align_corners);
    let x_map = build_bilinear_map(input.w, out_w, align_corners);
    let mut out = Tensor3D::zeros(input.c, out_h, out_w);

    for c in 0..input.c {
        let src = input.plane(c);
        let dst = out.plane_mut(c);

        for oy in 0..out_h {
            let y0 = y_map.idx0[oy];
            let y1 = y_map.idx1[oy];
            let wy1 = y_map.frac[oy];
            let wy0 = 1.0 - wy1;
            let v_wy0 = f32x4_splat(wy0);
            let v_wy1 = f32x4_splat(wy1);

            let row0 = &src[y0 * input.w..(y0 + 1) * input.w];
            let row1 = &src[y1 * input.w..(y1 + 1) * input.w];
            let out_row = &mut dst[oy * out_w..(oy + 1) * out_w];

            let mut ox = 0usize;
            while ox + 4 <= out_w {
                let x0a = x_map.idx0[ox];
                let x0b = x_map.idx0[ox + 1];
                let x0c = x_map.idx0[ox + 2];
                let x0d = x_map.idx0[ox + 3];

                let x1a = x_map.idx1[ox];
                let x1b = x_map.idx1[ox + 1];
                let x1c = x_map.idx1[ox + 2];
                let x1d = x_map.idx1[ox + 3];

                let v_wx1 = f32x4(
                    x_map.frac[ox],
                    x_map.frac[ox + 1],
                    x_map.frac[ox + 2],
                    x_map.frac[ox + 3],
                );
                let v_wx0 = f32x4_sub(f32x4_splat(1.0), v_wx1);

                let v_p00 = f32x4(row0[x0a], row0[x0b], row0[x0c], row0[x0d]);
                let v_p01 = f32x4(row0[x1a], row0[x1b], row0[x1c], row0[x1d]);
                let v_p10 = f32x4(row1[x0a], row1[x0b], row1[x0c], row1[x0d]);
                let v_p11 = f32x4(row1[x1a], row1[x1b], row1[x1c], row1[x1d]);

                let top = f32x4_relaxed_madd(v_p01, v_wx1, f32x4_mul(v_p00, v_wx0));
                let bot = f32x4_relaxed_madd(v_p11, v_wx1, f32x4_mul(v_p10, v_wx0));
                let val = f32x4_relaxed_madd(bot, v_wy1, f32x4_mul(top, v_wy0));

                unsafe {
                    v128_store(out_row.as_mut_ptr().add(ox) as *mut v128, val);
                }
                ox += 4;
            }

            while ox < out_w {
                let x0 = x_map.idx0[ox];
                let x1 = x_map.idx1[ox];
                let wx1 = x_map.frac[ox];
                let wx0 = 1.0 - wx1;
                let top = row0[x0] * wx0 + row0[x1] * wx1;
                let bot = row1[x0] * wx0 + row1[x1] * wx1;
                out_row[ox] = top * wy0 + bot * wy1;
                ox += 1;
            }
        }
    }

    out
}

/// Checkerboard-free resize-convolution upsampling block:
/// bilinear 2x upsample (`align_corners=false`) followed by 3x3 padded conv + LeakyReLU.
pub fn resize_conv_upsample_block(
    input: &Tensor3D,
    conv_weights: &[f32],
    c_out: usize,
    align_corners: bool,
) -> Tensor3D {
    let up = bilinear_upsample_2d(input, input.h * 2, input.w * 2, align_corners);
    let mut out = conv2d_nchw(&up, conv_weights, c_out, 3, 3, 1, 1);
    leaky_relu_inplace(&mut out.data, 0.125);
    out
}

/// Measures spatial checkerboard artifact intensity:
/// Ratio of alternating high-frequency second-difference energy to smooth first-difference energy.
pub fn checkerboard_artifact_metric(t: &Tensor3D) -> (f32, f32) {
    let mut tv_energy = 0.0f32;
    let mut checker_energy = 0.0f32;
    let mut count = 0usize;

    for c in 0..t.c {
        let p = t.plane(c);
        for y in 1..t.h - 1 {
            for x in 1..t.w - 1 {
                let center = p[y * t.w + x];
                let right = p[y * t.w + (x + 1)];
                let down = p[(y + 1) * t.w + x];
                let diag = p[(y + 1) * t.w + (x + 1)];
                tv_energy += (right - center).abs() + (down - center).abs();
                // 2D Haar checkerboard response: (+center - right - down + diag)
                let chk = center - right - down + diag;
                checker_energy += chk * chk;
                count += 1;
            }
        }
    }

    let denom = (count as f32).max(1.0);
    (tv_energy / denom, checker_energy / denom)
}
