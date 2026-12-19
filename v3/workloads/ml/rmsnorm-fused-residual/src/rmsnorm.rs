use core::arch::wasm32::*;
use libm::sqrtf;

/// Deterministic SplitMix64 PRNG for repeatable weight and activation synthesis.
pub struct SplitMix64 {
    state: u64,
}

impl SplitMix64 {
    pub fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    pub fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    pub fn next_f32(&mut self, low: f32, high: f32) -> f32 {
        let u = ((self.next_u64() >> 40) as f32) * (1.0 / 16_777_216.0);
        low + (high - low) * u
    }
}

/// Fused pre-norm residual addition and RMSNorm on a single hidden vector:
/// 1) `residual[i] = residual[i] + x[i]` and accumulates `sum(h^2)` in one pass.
/// 2) Computes `inv_rms = 1.0 / sqrt(sum_sq / d + eps)`.
/// 3) Scales `out[i] = residual[i] * inv_rms * gamma[i]` using Wasm 3.0 relaxed SIMD.
/// Returns `(inv_rms, min_val, max_val)`.
pub fn fused_residual_rmsnorm_row(
    x: &[f32],
    residual: &mut [f32],
    gamma: &[f32],
    out: &mut [f32],
    eps: f32,
) -> (f32, f32, f32) {
    let d = x.len();
    debug_assert_eq!(residual.len(), d);
    debug_assert_eq!(gamma.len(), d);
    debug_assert_eq!(out.len(), d);

    let mut sum_sq_vec = f32x4_splat(0.0);
    let mut i = 0usize;

    // Pass 1: Fuse residual skip-connection add with sum-of-squares accumulation
    while i + 4 <= d {
        unsafe {
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            let vr = v128_load(residual.as_ptr().add(i) as *const v128);
            let vh = f32x4_add(vx, vr);
            v128_store(residual.as_mut_ptr().add(i) as *mut v128, vh);
            sum_sq_vec = f32x4_relaxed_madd(vh, vh, sum_sq_vec);
        }
        i += 4;
    }

    let mut sum_sq = f32x4_extract_lane::<0>(sum_sq_vec)
        + f32x4_extract_lane::<1>(sum_sq_vec)
        + f32x4_extract_lane::<2>(sum_sq_vec)
        + f32x4_extract_lane::<3>(sum_sq_vec);

    while i < d {
        let h = x[i] + residual[i];
        residual[i] = h;
        sum_sq += h * h;
        i += 1;
    }

    let mean_sq = sum_sq / (d as f32);
    let inv_rms = 1.0 / sqrtf(mean_sq + eps);
    let v_inv = f32x4_splat(inv_rms);
    let mut v_min = f32x4_splat(f32::INFINITY);
    let mut v_max = f32x4_splat(f32::NEG_INFINITY);

    // Pass 2: Normalize using cached reciprocal and scale by learned gamma
    let mut j = 0usize;
    while j + 4 <= d {
        unsafe {
            let vh = v128_load(residual.as_ptr().add(j) as *const v128);
            let vg = v128_load(gamma.as_ptr().add(j) as *const v128);
            let v_scaled = f32x4_mul(f32x4_mul(vh, v_inv), vg);
            v128_store(out.as_mut_ptr().add(j) as *mut v128, v_scaled);
            v_min = f32x4_relaxed_min(v_min, v_scaled);
            v_max = f32x4_relaxed_max(v_max, v_scaled);
        }
        j += 4;
    }

    let mut min_val = f32x4_extract_lane::<0>(v_min)
        .min(f32x4_extract_lane::<1>(v_min))
        .min(f32x4_extract_lane::<2>(v_min))
        .min(f32x4_extract_lane::<3>(v_min));
    let mut max_val = f32x4_extract_lane::<0>(v_max)
        .max(f32x4_extract_lane::<1>(v_max))
        .max(f32x4_extract_lane::<2>(v_max))
        .max(f32x4_extract_lane::<3>(v_max));

    while j < d {
        let y = residual[j] * inv_rms * gamma[j];
        out[j] = y;
        if y < min_val {
            min_val = y;
        }
        if y > max_val {
            max_val = y;
        }
        j += 1;
    }

    (inv_rms, min_val, max_val)
}

/// Unfused 2-pass scalar reference implementation for accuracy verification.
pub fn unfused_residual_rmsnorm_row(
    x: &[f32],
    residual: &mut [f32],
    gamma: &[f32],
    out: &mut [f32],
    eps: f32,
) -> f32 {
    let d = x.len();
    for i in 0..d {
        residual[i] += x[i];
    }
    let mut sum_sq = 0.0f32;
    for i in 0..d {
        let h = residual[i];
        sum_sq += h * h;
    }
    let inv_rms = 1.0 / sqrtf(sum_sq / (d as f32) + eps);
    for i in 0..d {
        out[i] = residual[i] * inv_rms * gamma[i];
    }
    inv_rms
}

/// Computes backward gradients `dx` and accumulates `dgamma` for RMSNorm given
/// post-residual `h`, scale `gamma`, cached `inv_rms`, and upstream `dy`.
pub fn rmsnorm_backward_row(
    h: &[f32],
    gamma: &[f32],
    dy: &[f32],
    inv_rms: f32,
    dx: &mut [f32],
    dgamma: &mut [f32],
) {
    let d = h.len();
    let inv_d = 1.0 / (d as f32);

    // dot_g = sum_i (dy_i * gamma_i * h_i)
    let mut v_dot = f32x4_splat(0.0);
    let mut i = 0usize;
    while i + 4 <= d {
        unsafe {
            let vdy = v128_load(dy.as_ptr().add(i) as *const v128);
            let vg = v128_load(gamma.as_ptr().add(i) as *const v128);
            let vh = v128_load(h.as_ptr().add(i) as *const v128);
            let vdy_g = f32x4_mul(vdy, vg);
            v_dot = f32x4_relaxed_madd(vdy_g, vh, v_dot);
        }
        i += 4;
    }
    let mut dot_g = f32x4_extract_lane::<0>(v_dot)
        + f32x4_extract_lane::<1>(v_dot)
        + f32x4_extract_lane::<2>(v_dot)
        + f32x4_extract_lane::<3>(v_dot);
    while i < d {
        dot_g += dy[i] * gamma[i] * h[i];
        i += 1;
    }

    let coeff = inv_rms * inv_rms * inv_d * dot_g;
    let v_inv = f32x4_splat(inv_rms);
    let v_coeff = f32x4_splat(coeff);

    let mut j = 0usize;
    while j + 4 <= d {
        unsafe {
            let vdy = v128_load(dy.as_ptr().add(j) as *const v128);
            let vg = v128_load(gamma.as_ptr().add(j) as *const v128);
            let vh = v128_load(h.as_ptr().add(j) as *const v128);
            let vdg = v128_load(dgamma.as_ptr().add(j) as *const v128);

            // dgamma += dy * (h * inv_rms)
            let vh_norm = f32x4_mul(vh, v_inv);
            let vdg_new = f32x4_relaxed_madd(vdy, vh_norm, vdg);
            v128_store(dgamma.as_mut_ptr().add(j) as *mut v128, vdg_new);

            // dx = inv_rms * (dy * gamma - h * coeff)
            let term = f32x4_sub(f32x4_mul(vdy, vg), f32x4_mul(vh, v_coeff));
            let vdx = f32x4_mul(v_inv, term);
            v128_store(dx.as_mut_ptr().add(j) as *mut v128, vdx);
        }
        j += 4;
    }

    while j < d {
        dgamma[j] += dy[j] * (h[j] * inv_rms);
        dx[j] = inv_rms * (dy[j] * gamma[j] - h[j] * coeff);
        j += 1;
    }
}
