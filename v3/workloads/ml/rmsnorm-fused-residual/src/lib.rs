mod rmsnorm;

use core::arch::wasm32::*;
use rmsnorm::{
    fused_residual_rmsnorm_row, rmsnorm_backward_row, unfused_residual_rmsnorm_row, SplitMix64,
};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quantize_f32(v: f32, scale: f32) -> i32 {
    if !v.is_finite() {
        return 0;
    }
    let s = (v as f64) * (scale as f64);
    let clamped = s.clamp(-2_000_000_000.0, 2_000_000_000.0);
    if clamped >= 0.0 {
        (clamped + 0.5) as i32
    } else {
        (clamped - 0.5) as i32
    }
}

/// Applies a lightweight gated MLP-like delta transformation to simulate
/// transformer sublayer output before the next fused residual+RMSNorm block.
fn synthesize_sublayer_delta(normed: &[f32], weights: &[f32], delta: &mut [f32], layer: usize) {
    let d = normed.len();
    let v_gate_bias = f32x4_splat(0.0625 * ((layer as f32) + 1.0));
    let mut i = 0usize;
    while i + 4 <= d {
        unsafe {
            let vn = v128_load(normed.as_ptr().add(i) as *const v128);
            let vw = v128_load(weights.as_ptr().add(i) as *const v128);
            let v_shift = v128_load(
                normed.as_ptr().add((i + 4) % d) as *const v128,
            );
            // Relaxed FMA linear mix + non-linear SiLU-like gating
            let lin = f32x4_relaxed_madd(vn, vw, f32x4_mul(v_shift, v_gate_bias));
            let abs_lin = f32x4_abs(lin);
            let denom = f32x4_add(f32x4_splat(1.0), abs_lin);
            let sig = f32x4_div(f32x4_add(f32x4_splat(1.0), f32x4_div(lin, denom)), f32x4_splat(2.0));
            let out = f32x4_mul(lin, sig);
            v128_store(delta.as_mut_ptr().add(i) as *mut v128, out);
        }
        i += 4;
    }
}

fn run_block_pipeline(seq_len: usize, hidden_dim: usize, num_layers: usize, seed: u64) -> u64 {
    let mut rng = SplitMix64::new(seed);
    let total = seq_len * hidden_dim;
    let eps = 1e-6f32;

    let mut residual = vec![0.0f32; total];
    let mut x = vec![0.0f32; total];
    let mut normed = vec![0.0f32; total];
    let mut gamma = vec![0.0f32; num_layers * hidden_dim];
    let mut proj_w = vec![0.0f32; num_layers * hidden_dim];
    let mut inv_rms_cache = vec![0.0f32; seq_len];

    for v in residual.iter_mut() {
        *v = rng.next_f32(-1.5, 1.5);
    }
    for v in x.iter_mut() {
        *v = rng.next_f32(-0.75, 0.75);
    }
    for g in gamma.iter_mut() {
        *g = rng.next_f32(0.85, 1.25);
    }
    for w in proj_w.iter_mut() {
        *w = rng.next_f32(-0.45, 0.45);
    }

    // Compare fused vs unfused on row 0 before multi-layer loop
    let mut ref_res = residual[..hidden_dim].to_vec();
    let mut ref_out = vec![0.0f32; hidden_dim];
    let ref_inv = unfused_residual_rmsnorm_row(
        &x[..hidden_dim],
        &mut ref_res,
        &gamma[..hidden_dim],
        &mut ref_out,
        eps,
    );

    let mut max_parity_err = 0.0f32;
    let mut min_act = f32::INFINITY;
    let mut max_act = f32::NEG_INFINITY;

    for layer in 0..num_layers {
        let g_slice = &gamma[layer * hidden_dim..(layer + 1) * hidden_dim];
        let w_slice = &proj_w[layer * hidden_dim..(layer + 1) * hidden_dim];

        for tok in 0..seq_len {
            let off = tok * hidden_dim;
            let (inv_rms, rmin, rmax) = fused_residual_rmsnorm_row(
                &x[off..off + hidden_dim],
                &mut residual[off..off + hidden_dim],
                g_slice,
                &mut normed[off..off + hidden_dim],
                eps,
            );
            inv_rms_cache[tok] = inv_rms;
            if rmin < min_act {
                min_act = rmin;
            }
            if rmax > max_act {
                max_act = rmax;
            }

            if layer == 0 && tok == 0 {
                let err_inv = (inv_rms - ref_inv).abs();
                if err_inv > max_parity_err {
                    max_parity_err = err_inv;
                }
                for k in 0..hidden_dim {
                    let e = (normed[k] - ref_out[k]).abs();
                    if e > max_parity_err {
                        max_parity_err = e;
                    }
                }
            }

            synthesize_sublayer_delta(
                &normed[off..off + hidden_dim],
                w_slice,
                &mut x[off..off + hidden_dim],
                layer,
            );
        }
    }

    // Backward pass check on final layer activations
    let mut dx = vec![0.0f32; hidden_dim];
    let mut dgamma = vec![0.0f32; hidden_dim];
    let last_gamma = &gamma[(num_layers - 1) * hidden_dim..num_layers * hidden_dim];
    for tok in 0..seq_len {
        let off = tok * hidden_dim;
        rmsnorm_backward_row(
            &residual[off..off + hidden_dim],
            last_gamma,
            &x[off..off + hidden_dim],
            inv_rms_cache[tok],
            &mut dx,
            &mut dgamma,
        );
    }

    // Quantize telemetry + sampled tensors for bit-exact cross-engine hashing
    let mut q_words = Vec::with_capacity(seq_len * 4 + hidden_dim * 2 + 8);
    q_words.push(quantize_f32(max_parity_err, 1_000_000.0));
    q_words.push(quantize_f32(min_act, 10_000.0));
    q_words.push(quantize_f32(max_act, 10_000.0));
    for &inv in &inv_rms_cache {
        q_words.push(quantize_f32(inv, 100_000.0));
    }
    for i in (0..total).step_by(17) {
        q_words.push(quantize_f32(normed[i], 10_000.0));
        q_words.push(quantize_f32(residual[i], 10_000.0));
    }
    for i in 0..hidden_dim {
        q_words.push(quantize_f32(dx[i], 10_000.0));
        q_words.push(quantize_f32(dgamma[i], 10_000.0));
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(
            q_words.as_ptr() as *const u8,
            q_words.len() * core::mem::size_of::<i32>(),
        )
    };
    xxh64(bytes, seed)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let h0 = run_block_pipeline(32, 256, 8, 0x524D_534E_0000_0001);
    let h1 = run_block_pipeline(16, 512, 6, 0x524D_534E_0000_0002);
    h0 ^ h1.rotate_left(29)
}
