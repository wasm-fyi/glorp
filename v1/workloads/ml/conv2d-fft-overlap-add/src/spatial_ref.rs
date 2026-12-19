use alloc::vec;
use alloc::vec::Vec;

pub const KERNEL_K: usize = 11;
pub const KERNEL_AREA: usize = KERNEL_K * KERNEL_K;

/// Generates a multi-channel 11x11 neural filter bank combining oriented Gabor wavelets,
/// Laplacian-of-Gaussian blobs, and smooth directional edge kernels.
pub fn build_filter_bank(in_ch: usize, out_ch: usize, seed: u64) -> (Vec<f32>, Vec<f32>) {
    let mut weights = vec![0.0f32; out_ch * in_ch * KERNEL_AREA];
    let mut bias = vec![0.0f32; out_ch];
    let half = (KERNEL_K / 2) as f64;

    for oc in 0..out_ch {
        bias[oc] = -0.04f32 + 0.025f32 * ((oc as f32) - 1.0);
        for ic in 0..in_ch {
            let idx_pair = oc * in_ch + ic;
            let theta = ((idx_pair as f64) * 0.41 + (seed as f64) * 0.01) * core::f64::consts::PI / 4.0;
            let cos_t = libm::cos(theta);
            let sin_t = libm::sin(theta);
            let sigma = 2.1 + 0.35 * ((idx_pair % 4) as f64);
            let freq = 0.75 + 0.22 * (((oc + ic) % 3) as f64);
            let phase = 0.4 * ((ic as f64) - (oc as f64));
            let mode = idx_pair % 3;

            let base = idx_pair * KERNEL_AREA;
            let mut l1_norm = 0.0f64;

            for ky in 0..KERNEL_K {
                let dy = (ky as f64) - half;
                for kx in 0..KERNEL_K {
                    let dx = (kx as f64) - half;
                    let xr = dx * cos_t + dy * sin_t;
                    let yr = -dx * sin_t + dy * cos_t;
                    let r2 = dx * dx + dy * dy;
                    let s2 = sigma * sigma;
                    let gauss = libm::exp(-r2 / (2.0 * s2));

                    let val = match mode {
                        0 => {
                            // Gabor wavelet
                            gauss * libm::cos(freq * xr + phase)
                        }
                        1 => {
                            // Laplacian-of-Gaussian (Mexican hat)
                            (1.0 - r2 / (2.0 * s2)) * gauss
                        }
                        _ => {
                            // Directional derivative of Gaussian
                            (-xr / s2) * gauss * (1.0 + 0.2 * yr)
                        }
                    };
                    weights[base + ky * KERNEL_K + kx] = val as f32;
                    l1_norm += libm::fabs(val);
                }
            }

            if l1_norm > 1e-6 {
                let scale = (0.35 / l1_norm) as f32;
                for k in 0..KERNEL_AREA {
                    weights[base + k] *= scale;
                }
            }
        }
    }

    (weights, bias)
}

/// Generates a deterministic multi-channel 2D feature map with harmonic textures,
/// edges, and Gaussian-envelope localized blobs.
pub fn build_synthetic_feature_map(ch: usize, h: usize, w: usize, seed: u64) -> Vec<f32> {
    let mut out = vec![0.0f32; ch * h * w];
    for c in 0..ch {
        let cf = c as f64;
        let phase = (seed & 0xff) as f64 * 0.03 + cf * 0.7;
        for y in 0..h {
            let yf = (y as f64) / (h as f64);
            for x in 0..w {
                let xf = (x as f64) / (w as f64);
                let wave = libm::sin(xf * 14.0 + phase) * libm::cos(yf * 11.0 - phase * 0.5);
                let ring_dx = xf - (0.3 + 0.15 * cf);
                let ring_dy = yf - (0.65 - 0.1 * cf);
                let blob = libm::exp(-(ring_dx * ring_dx + ring_dy * ring_dy) * 28.0);
                let checker = if ((x / 5 + y / 5 + c) & 1) == 0 { 0.25 } else { -0.25 };
                out[(c * h + y) * w + x] = (0.65 * wave + 0.85 * blob + checker) as f32;
            }
        }
    }
    out
}

/// Direct spatial full 2D convolution for golden reference verification:
/// out_full has dimensions out_ch x (h + KERNEL_K - 1) x (w + KERNEL_K - 1).
pub fn conv2d_spatial_full(
    input: &[f32],
    weights: &[f32],
    in_ch: usize,
    out_ch: usize,
    h: usize,
    w: usize,
) -> Vec<f32> {
    let out_h = h + KERNEL_K - 1;
    let out_w = w + KERNEL_K - 1;
    let mut out = vec![0.0f32; out_ch * out_h * out_w];

    for oc in 0..out_ch {
        let out_base = oc * out_h * out_w;
        for ic in 0..in_ch {
            let in_base = ic * h * w;
            let k_base = (oc * in_ch + ic) * KERNEL_AREA;
            for oy in 0..out_h {
                for ox in 0..out_w {
                    let mut acc = 0.0f32;
                    for ky in 0..KERNEL_K {
                        if oy < ky || oy - ky >= h {
                            continue;
                        }
                        let iy = oy - ky;
                        for kx in 0..KERNEL_K {
                            if ox < kx || ox - kx >= w {
                                continue;
                            }
                            let ix = ox - kx;
                            acc += input[in_base + iy * w + ix] * weights[k_base + ky * KERNEL_K + kx];
                        }
                    }
                    out[out_base + oy * out_w + ox] += acc;
                }
            }
        }
    }

    out
}
