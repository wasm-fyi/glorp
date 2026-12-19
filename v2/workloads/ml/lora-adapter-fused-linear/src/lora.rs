use core::arch::wasm32::*;

pub const D_IN: usize = 128;
pub const D_OUT: usize = 128;
pub const MAX_RANK: usize = 16;
pub const NUM_ADAPTERS: usize = 4;
pub const BATCH_SIZE: usize = 32;

pub struct LoraAdapter {
    pub rank: usize,
    pub scale: f32,               // alpha / rank
    pub a_mat: Vec<f32>,          // [rank, D_IN]
    pub b_mat: Vec<f32>,          // [D_OUT, rank]
}

pub struct LoraLinearLayer {
    pub w0: Vec<f32>,             // [D_OUT, D_IN]
    pub bias: [f32; D_OUT],
    pub adapters: Vec<LoraAdapter>,
}

struct SplitMix(u64);

impl SplitMix {
    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    #[inline]
    fn next_unit(&mut self) -> f32 {
        let u = ((self.next_u64() >> 40) as f32) * (1.0 / 16777216.0);
        u * 2.0 - 1.0
    }
}

#[inline]
pub fn hsum_f32x4(v: v128) -> f32 {
    f32x4_extract_lane::<0>(v)
        + f32x4_extract_lane::<1>(v)
        + f32x4_extract_lane::<2>(v)
        + f32x4_extract_lane::<3>(v)
}

#[inline]
pub fn dot_f32x4(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len();
    let mut acc = f32x4_splat(0.0);
    let mut i = 0;
    while i + 4 <= n {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f32x4_add(acc, f32x4_mul(va, vb));
        }
        i += 4;
    }
    let mut sum = hsum_f32x4(acc);
    while i < n {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}

impl LoraLinearLayer {
    pub fn build(seed: u64) -> Self {
        let mut rng = SplitMix(seed);
        let mut w0 = vec![0.0f32; D_OUT * D_IN];
        let base_scale = 1.0 / libm::sqrtf(D_IN as f32);
        for v in w0.iter_mut() {
            *v = rng.next_unit() * base_scale;
        }
        let mut bias = [0.0f32; D_OUT];
        for i in 0..D_OUT {
            bias[i] = 0.05 * rng.next_unit();
        }

        let ranks = [8usize, 12, 16, 8];
        let alphas = [16.0f32, 24.0, 32.0, 12.0];
        let mut adapters = Vec::with_capacity(NUM_ADAPTERS);

        for idx in 0..NUM_ADAPTERS {
            let r = ranks[idx];
            let mut a_mat = vec![0.0f32; r * D_IN];
            let mut b_mat = vec![0.0f32; D_OUT * r];
            let a_scale = 1.0 / libm::sqrtf(D_IN as f32);
            let b_scale = 0.45 / libm::sqrtf(r as f32);
            for v in a_mat.iter_mut() {
                *v = rng.next_unit() * a_scale;
            }
            for v in b_mat.iter_mut() {
                *v = rng.next_unit() * b_scale;
            }
            adapters.push(LoraAdapter {
                rank: r,
                scale: alphas[idx] / (r as f32),
                a_mat,
                b_mat,
            });
        }

        Self { w0, bias, adapters }
    }

    /// Evaluates batched base projection plus dynamic per-request LoRA delta.
    pub fn forward_batched(
        &self,
        inputs: &[f32],        // [BATCH_SIZE, D_IN]
        adapter_ids: &[usize], // [BATCH_SIZE]
        outputs: &mut [f32],   // [BATCH_SIZE, D_OUT]
    ) {
        let mut h_buf = [0.0f32; MAX_RANK];

        for b in 0..BATCH_SIZE {
            let x = &inputs[b * D_IN..(b + 1) * D_IN];
            let y = &mut outputs[b * D_OUT..(b + 1) * D_OUT];

            // 1. Base projection Y = W0 * x + bias
            for r in 0..D_OUT {
                let row = &self.w0[r * D_IN..(r + 1) * D_IN];
                y[r] = dot_f32x4(row, x) + self.bias[r];
            }

            // 2. Dynamic per-request LoRA low-rank delta: h = A * x; y += scale * (B * h)
            let aid = adapter_ids[b];
            if aid < self.adapters.len() {
                let ad = &self.adapters[aid];
                let rank = ad.rank;
                for k in 0..rank {
                    let a_row = &ad.a_mat[k * D_IN..(k + 1) * D_IN];
                    h_buf[k] = dot_f32x4(a_row, x);
                }

                // Accumulate y += scale * B * h
                let h_slice = &h_buf[..rank];
                for r in 0..D_OUT {
                    let b_row = &ad.b_mat[r * rank..(r + 1) * rank];
                    y[r] += ad.scale * dot_f32x4(b_row, h_slice);
                }
            }
        }
    }

    /// Hot-swap merge or unmerge adapter weight delta: W += sign * scale * (B @ A)
    pub fn apply_adapter_merge(&mut self, adapter_id: usize, sign: f32) {
        let ad = &self.adapters[adapter_id];
        let rank = ad.rank;
        let alpha = sign * ad.scale;

        for r in 0..D_OUT {
            let w_row = &mut self.w0[r * D_IN..(r + 1) * D_IN];
            for k in 0..rank {
                let coeff = alpha * ad.b_mat[r * rank + k];
                let vc = f32x4_splat(coeff);
                let a_row = &ad.a_mat[k * D_IN..(k + 1) * D_IN];
                let mut c = 0;
                while c < D_IN {
                    unsafe {
                        let vw = v128_load(w_row.as_ptr().add(c) as *const v128);
                        let va = v128_load(a_row.as_ptr().add(c) as *const v128);
                        v128_store(
                            w_row.as_mut_ptr().add(c) as *mut v128,
                            f32x4_add(vw, f32x4_mul(vc, va)),
                        );
                    }
                    c += 4;
                }
            }
        }
    }

    /// Base-only evaluation (used after adapter merge).
    pub fn forward_base_only(&self, x: &[f32], y: &mut [f32]) {
        for r in 0..D_OUT {
            let row = &self.w0[r * D_IN..(r + 1) * D_IN];
            y[r] = dot_f32x4(row, x) + self.bias[r];
        }
    }
}

/// Apply SiLU activation + RMSNorm across a batch of vectors.
pub fn post_silu_rmsnorm(outputs: &mut [f32], batch: usize) {
    for b in 0..batch {
        let y = &mut outputs[b * D_OUT..(b + 1) * D_OUT];
        let mut sq_sum = f32x4_splat(0.0);
        for i in 0..D_OUT {
            let v = y[i];
            let sig = if v >= 0.0 {
                1.0 / (1.0 + libm::expf(-v))
            } else {
                let e = libm::expf(v);
                e / (1.0 + e)
            };
            y[i] = v * sig;
        }
        let mut c = 0;
        while c < D_OUT {
            unsafe {
                let vy = v128_load(y.as_ptr().add(c) as *const v128);
                sq_sum = f32x4_add(sq_sum, f32x4_mul(vy, vy));
            }
            c += 4;
        }
        let inv_rms = 1.0 / libm::sqrtf(hsum_f32x4(sq_sum) / (D_OUT as f32) + 1e-5);
        let vinv = f32x4_splat(inv_rms);
        c = 0;
        while c < D_OUT {
            unsafe {
                let vy = v128_load(y.as_ptr().add(c) as *const v128);
                v128_store(y.as_mut_ptr().add(c) as *mut v128, f32x4_mul(vy, vinv));
            }
            c += 4;
        }
    }
}

pub fn quantize_i32_bytes(vals: &[f32], scale: f32, out_bytes: &mut [u8]) {
    let vscale = f32x4_splat(scale);
    let vmin = f32x4_splat(-1_000_000_000.0);
    let vmax = f32x4_splat(1_000_000_000.0);
    let mut i = 0;
    while i < vals.len() {
        unsafe {
            let v = v128_load(vals.as_ptr().add(i) as *const v128);
            let s = f32x4_min(f32x4_max(f32x4_mul(v, vscale), vmin), vmax);
            let qi = i32x4_trunc_sat_f32x4(s);
            v128_store(out_bytes.as_mut_ptr().add(i * 4) as *mut v128, qi);
        }
        i += 4;
    }
}
