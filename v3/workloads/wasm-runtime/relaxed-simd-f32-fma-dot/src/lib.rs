mod fma_kernel;
mod quant_dot;

use fma_kernel::{exact_fma_project, FMA_OUT_DIM};
use quant_dot::{quant_gemm_i8_i7, requantize_to_i7, BATCH_SIZE, HIDDEN_DIM, IN_DIM};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;
use xxhash_rust::xxh64::xxh64;

fn run_pipeline() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x7369_6D64_F320_0047);

    let mut acts = Box::new([[0i8; IN_DIM]; BATCH_SIZE]);
    let mut weights = Box::new([[0i8; IN_DIM]; HIDDEN_DIM]);
    let mut bias = Box::new([0i32; HIDDEN_DIM]);
    let mut hidden = Box::new([[0i32; HIDDEN_DIM]; BATCH_SIZE]);

    let mut fweights = Box::new([[0.0f32; HIDDEN_DIM]; FMA_OUT_DIM]);
    let mut fbias = Box::new([0.0f32; FMA_OUT_DIM]);
    let mut logits = Box::new([[0i32; FMA_OUT_DIM]; BATCH_SIZE]);

    // Initialize int7 activations strictly in 0..=63
    for b in 0..BATCH_SIZE {
        for k in 0..IN_DIM {
            acts[b][k] = (rng.next_u32() & 0x3F) as i8;
        }
    }

    // Initialize signed i8 weights in -12..=12
    for h in 0..HIDDEN_DIM {
        bias[h] = ((rng.next_u32() % 65) as i32) - 32;
        for k in 0..IN_DIM {
            weights[h][k] = ((rng.next_u32() % 25) as i32 - 12) as i8;
        }
    }

    // Initialize exact-mantissa dyadic float weights: m * 0.25 with m in -8..=8
    for c in 0..FMA_OUT_DIM {
        let bm = (rng.next_u32() % 17) as i32 - 8;
        fbias[c] = (bm as f32) * 0.25;
        for k in 0..HIDDEN_DIM {
            let m = (rng.next_u32() % 17) as i32 - 8;
            fweights[c][k] = (m as f32) * 0.25;
        }
    }

    let mut digest: u64 = 0x9e37_79b9_7f4a_7c15;

    // 4-stage cascaded quantized GEMM -> exact-mantissa FMA -> re-quantize loop
    for pass in 0..4u32 {
        quant_gemm_i8_i7(&acts, &weights, &bias, &mut hidden);
        exact_fma_project(&hidden, &fweights, &fbias, &mut logits);

        // Hash hidden and logit outputs via xxhash-rust (xxh64 + xxh3_64)
        let hidden_bytes = unsafe {
            core::slice::from_raw_parts(
                hidden.as_ptr() as *const u8,
                BATCH_SIZE * HIDDEN_DIM * core::mem::size_of::<i32>(),
            )
        };
        let logit_bytes = unsafe {
            core::slice::from_raw_parts(
                logits.as_ptr() as *const u8,
                BATCH_SIZE * FMA_OUT_DIM * core::mem::size_of::<i32>(),
            )
        };

        let h1 = xxh64(hidden_bytes, digest ^ (pass as u64));
        let h2 = xxh3_64(logit_bytes);
        digest = digest.rotate_left(13) ^ h1 ^ h2.wrapping_mul(0xbf58_476d_1ce4_e5b9);

        // Feed logits back into bias/acts for next pass
        requantize_to_i7(&hidden, &mut acts);
        for h in 0..HIDDEN_DIM {
            let delta = logits[(pass as usize + h) % BATCH_SIZE][h % FMA_OUT_DIM];
            bias[h] = (bias[h].wrapping_add(delta >> 4)).clamp(-128, 128);
        }
    }

    digest
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    run_pipeline()
}
