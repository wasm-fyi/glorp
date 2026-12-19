mod rwkv;
mod simd_ops;
mod weights;

use rwkv::{forward_token, RwkvState, ScratchBufs};
use simd_ops::quantize_to_i32_bytes;
use weights::{build_model, D_MODEL, N_LAYERS, SEQ_LEN, VOCAB_SIZE};
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let model = build_model(0x52574B56_574B5631);
    let mut state = RwkvState::new();
    let mut buf = ScratchBufs::new();

    // Deterministic prompt sequence (32 tokens) followed by greedy/top-k autoregressive rollout (32 tokens)
    let mut tokens = [0usize; SEQ_LEN];
    for t in 0..32 {
        tokens[t] = (t * 37 + 13) % VOCAB_SIZE;
    }

    let mut hash_buf = [0u8; VOCAB_SIZE * 4];
    let mut acc_hash: u64 = 14695981039346656037;

    let mut snapshot_state: Option<RwkvState> = None;

    for t in 0..SEQ_LEN {
        let tok = if t < 32 {
            tokens[t]
        } else {
            // Greedy argmax from previous step logits
            let mut best_i = 0usize;
            let mut best_v = buf.logits[0];
            for v in 1..VOCAB_SIZE {
                if buf.logits[v] > best_v {
                    best_v = buf.logits[v];
                    best_i = v;
                }
            }
            tokens[t] = best_i;
            best_i
        };

        forward_token(&model, &mut state, &mut buf, tok);

        if t == 31 {
            snapshot_state = Some(state.clone());
        }

        if (t & 7) == 7 || t == SEQ_LEN - 1 {
            quantize_to_i32_bytes(&buf.logits, 10000.0, &mut hash_buf);
            acc_hash ^= xxh3_64(&hash_buf);
            acc_hash = acc_hash.wrapping_mul(1099511628211);
        }
    }

    // Verify O(1) state continuation matches from mid-sequence checkpoint
    let mut resumed = snapshot_state.unwrap();
    let mut resumed_buf = ScratchBufs::new();
    for t in 32..SEQ_LEN {
        forward_token(&model, &mut resumed, &mut resumed_buf, tokens[t]);
    }
    let mut max_diff = 0.0f32;
    for v in 0..VOCAB_SIZE {
        let d = libm::fabsf(buf.logits[v] - resumed_buf.logits[v]);
        if d > max_diff {
            max_diff = d;
        }
    }
    if max_diff > 1e-5 {
        return 0xDEAD0001;
    }

    // Hash final WKV recurrent state vectors (aa, bb, pp) across all layers
    let mut state_bytes = [0u8; D_MODEL * 4];
    for l in 0..N_LAYERS {
        quantize_to_i32_bytes(&state.layers[l].aa, 10000.0, &mut state_bytes);
        acc_hash ^= xxh3_64(&state_bytes);
        acc_hash = acc_hash.wrapping_mul(1099511628211);

        quantize_to_i32_bytes(&state.layers[l].bb, 10000.0, &mut state_bytes);
        acc_hash ^= xxh3_64(&state_bytes);
        acc_hash = acc_hash.wrapping_mul(1099511628211);

        quantize_to_i32_bytes(&state.layers[l].pp, 10000.0, &mut state_bytes);
        acc_hash ^= xxh3_64(&state_bytes);
        acc_hash = acc_hash.wrapping_mul(1099511628211);
    }

    acc_hash
}
