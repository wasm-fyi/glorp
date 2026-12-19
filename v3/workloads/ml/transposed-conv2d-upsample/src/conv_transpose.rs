use core::arch::wasm32::*;

/// NCHW Tensor descriptor for 2D decoder maps (batch = 1).
pub struct Tensor3D {
    pub c: usize,
    pub h: usize,
    pub w: usize,
    pub data: Vec<f32>,
}

impl Tensor3D {
    pub fn zeros(c: usize, h: usize, w: usize) -> Self {
        Self {
            c,
            h,
            w,
            data: vec![0.0f32; c * h * w],
        }
    }

    #[inline]
    pub fn plane(&self, ch: usize) -> &[f32] {
        let hw = self.h * self.w;
        &self.data[ch * hw..(ch + 1) * hw]
    }

    #[inline]
    pub fn plane_mut(&mut self, ch: usize) -> &mut [f32] {
        let hw = self.h * self.w;
        &mut self.data[ch * hw..(ch + 1) * hw]
    }
}

/// Applies LeakyReLU in-place using Wasm 3.0 relaxed SIMD (`i32x4_relaxed_laneselect`).
pub fn leaky_relu_inplace(data: &mut [f32], negative_slope: f32) {
    let n = data.len();
    let v_zero = f32x4_splat(0.0);
    let v_slope = f32x4_splat(negative_slope);
    let mut i = 0usize;
    while i + 4 <= n {
        unsafe {
            let x = v128_load(data.as_ptr().add(i) as *const v128);
            let neg = f32x4_mul(x, v_slope);
            let mask = f32x4_ge(x, v_zero);
            let res = i32x4_relaxed_laneselect(x, neg, mask);
            v128_store(data.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 4;
    }
    while i < n {
        if data[i] < 0.0 {
            data[i] *= negative_slope;
        }
        i += 1;
    }
}

/// Strided 2D Transposed Convolution (fractionally strided / zero-interleaved scatter-gather).
/// Weight layout: `[c_in, c_out, k_h, k_w]`.
/// Output shape:
///   `out_h = (in_h - 1) * stride + k_h - 2 * pad + out_pad`
///   `out_w = (in_w - 1) * stride + k_w - 2 * pad + out_pad`
pub fn conv_transpose2d_nchw(
    input: &Tensor3D,
    weights: &[f32],
    bias: Option<&[f32]>,
    c_out: usize,
    k_h: usize,
    k_w: usize,
    stride: usize,
    pad: usize,
    out_pad: usize,
) -> Tensor3D {
    let out_h = (input.h - 1) * stride + k_h + out_pad - 2 * pad;
    let out_w = (input.w - 1) * stride + k_w + out_pad - 2 * pad;
    let mut out = Tensor3D::zeros(c_out, out_h, out_w);

    if let Some(b) = bias {
        for oc in 0..c_out {
            out.plane_mut(oc).fill(b[oc]);
        }
    }

    // Gather over input coordinates modulated by stride:
    // For each input pixel (iy, ix), scatter to valid output positions
    // oy = iy * stride + ky - pad, ox = ix * stride + kx - pad
    // Vectorize across input width `ix` when `stride == 2` or general scalar/SIMD inner accumulation.
    for oc in 0..c_out {
        let out_plane = out.plane_mut(oc);
        for ic in 0..input.c {
            let in_plane = input.plane(ic);
            let w_base = (ic * c_out + oc) * (k_h * k_w);

            for ky in 0..k_h {
                for kx in 0..k_w {
                    let w_val = weights[w_base + ky * k_w + kx];
                    let v_w = f32x4_splat(w_val);

                    for iy in 0..input.h {
                        let oy_signed = (iy * stride + ky) as isize - (pad as isize);
                        if oy_signed < 0 || oy_signed >= out_h as isize {
                            continue;
                        }
                        let oy = oy_signed as usize;
                        let in_row = &in_plane[iy * input.w..(iy + 1) * input.w];
                        let out_row = &mut out_plane[oy * out_w..(oy + 1) * out_w];

                        if stride == 1 {
                            let ox0 = kx as isize - pad as isize;
                            let start_ix = if ox0 < 0 { (-ox0) as usize } else { 0 };
                            let end_ix = input.w.min((out_w as isize - ox0).max(0) as usize);
                            let mut ix = start_ix;
                            while ix + 4 <= end_ix {
                                let ox = (ix as isize + ox0) as usize;
                                unsafe {
                                    let vx = v128_load(in_row.as_ptr().add(ix) as *const v128);
                                    let vo = v128_load(out_row.as_ptr().add(ox) as *const v128);
                                    let acc = f32x4_relaxed_madd(vx, v_w, vo);
                                    v128_store(out_row.as_mut_ptr().add(ox) as *mut v128, acc);
                                }
                                ix += 4;
                            }
                            while ix < end_ix {
                                let ox = (ix as isize + ox0) as usize;
                                out_row[ox] += in_row[ix] * w_val;
                                ix += 1;
                            }
                        } else {
                            // General strided scatter with 4x unrolled relaxed FMA
                            let mut ix = 0usize;
                            while ix + 4 <= input.w {
                                let ox0 = (ix * stride + kx) as isize - (pad as isize);
                                let ox1 = ox0 + stride as isize;
                                let ox2 = ox1 + stride as isize;
                                let ox3 = ox2 + stride as isize;
                                if ox0 >= 0 && ox3 < out_w as isize {
                                    let u0 = ox0 as usize;
                                    let u1 = ox1 as usize;
                                    let u2 = ox2 as usize;
                                    let u3 = ox3 as usize;
                                    unsafe {
                                        let vx = v128_load(in_row.as_ptr().add(ix) as *const v128);
                                        let vo = f32x4(
                                            out_row[u0],
                                            out_row[u1],
                                            out_row[u2],
                                            out_row[u3],
                                        );
                                        let acc = f32x4_relaxed_madd(vx, v_w, vo);
                                        out_row[u0] = f32x4_extract_lane::<0>(acc);
                                        out_row[u1] = f32x4_extract_lane::<1>(acc);
                                        out_row[u2] = f32x4_extract_lane::<2>(acc);
                                        out_row[u3] = f32x4_extract_lane::<3>(acc);
                                    }
                                    ix += 4;
                                    continue;
                                }
                                for s in 0..4 {
                                    let oxs = ((ix + s) * stride + kx) as isize - (pad as isize);
                                    if oxs >= 0 && oxs < out_w as isize {
                                        out_row[oxs as usize] += in_row[ix + s] * w_val;
                                    }
                                }
                                ix += 4;
                            }
                            while ix < input.w {
                                let oxs = (ix * stride + kx) as isize - (pad as isize);
                                if oxs >= 0 && oxs < out_w as isize {
                                    out_row[oxs as usize] += in_row[ix] * w_val;
                                }
                                ix += 1;
                            }
                        }
                    }
                }
            }
        }
    }

    out
}

/// Forward strided 2D convolution matching `conv_transpose2d_nchw` as linear adjoint.
/// Weight layout: `[c_out_fwd, c_in_fwd, k_h, k_w]` == `[c_in, c_out, k_h, k_w]`.
pub fn conv2d_nchw(
    input: &Tensor3D,
    weights: &[f32],
    c_out: usize,
    k_h: usize,
    k_w: usize,
    stride: usize,
    pad: usize,
) -> Tensor3D {
    let out_h = (input.h + 2 * pad - k_h) / stride + 1;
    let out_w = (input.w + 2 * pad - k_w) / stride + 1;
    let mut out = Tensor3D::zeros(c_out, out_h, out_w);

    for oc in 0..c_out {
        let out_plane = out.plane_mut(oc);
        for ic in 0..input.c {
            let in_plane = input.plane(ic);
            let w_base = (oc * input.c + ic) * (k_h * k_w);
            for oy in 0..out_h {
                for ox in 0..out_w {
                    let mut sum = 0.0f32;
                    for ky in 0..k_h {
                        let iy_s = (oy * stride + ky) as isize - (pad as isize);
                        if iy_s < 0 || iy_s >= input.h as isize {
                            continue;
                        }
                        let iy = iy_s as usize;
                        for kx in 0..k_w {
                            let ix_s = (ox * stride + kx) as isize - (pad as isize);
                            if ix_s >= 0 && ix_s < input.w as isize {
                                sum += in_plane[iy * input.w + ix_s as usize]
                                    * weights[w_base + ky * k_w + kx];
                            }
                        }
                    }
                    out_plane[oy * out_w + ox] += sum;
                }
            }
        }
    }
    out
}

/// Computes inner product `<a, b>` using relaxed FMA reduction.
pub fn inner_product(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len().min(b.len());
    let mut v_acc = f32x4_splat(0.0);
    let mut i = 0usize;
    while i + 4 <= n {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            v_acc = f32x4_relaxed_madd(va, vb, v_acc);
        }
        i += 4;
    }
    let mut sum = f32x4_extract_lane::<0>(v_acc)
        + f32x4_extract_lane::<1>(v_acc)
        + f32x4_extract_lane::<2>(v_acc)
        + f32x4_extract_lane::<3>(v_acc);
    while i < n {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}
