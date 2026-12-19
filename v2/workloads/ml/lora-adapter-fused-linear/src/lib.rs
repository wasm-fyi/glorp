mod lora;

use lora::{
    post_silu_rmsnorm, quantize_i32_bytes, LoraLinearLayer, BATCH_SIZE, D_IN, D_OUT, NUM_ADAPTERS,
};
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut layer = LoraLinearLayer::build(0x4C6F5241_46757365);

    let mut inputs = vec![0.0f32; BATCH_SIZE * D_IN];
    let mut adapter_ids = [0usize; BATCH_SIZE];
    for b in 0..BATCH_SIZE {
        adapter_ids[b] = (b * 3 + 1) % NUM_ADAPTERS;
        for c in 0..D_IN {
            let ph = (b as f32) * 0.21 + (c as f32) * 0.09;
            inputs[b * D_IN + c] = 0.7 * libm::sinf(ph) + 0.3 * libm::cosf(ph * 1.7);
        }
    }

    let mut outputs = vec![0.0f32; BATCH_SIZE * D_OUT];
    layer.forward_batched(&inputs, &adapter_ids, &mut outputs);

    // Hot-swap verify: merge adapter #2 into base weights and verify equivalence on matching requests
    let target_id = 2usize;
    let mut merged_out = [0.0f32; D_OUT];
    layer.apply_adapter_merge(target_id, 1.0);

    let mut max_err = 0.0f32;
    for b in 0..BATCH_SIZE {
        if adapter_ids[b] == target_id {
            layer.forward_base_only(&inputs[b * D_IN..(b + 1) * D_IN], &mut merged_out);
            let dyn_out = &outputs[b * D_OUT..(b + 1) * D_OUT];
            for r in 0..D_OUT {
                let err = libm::fabsf(merged_out[r] - dyn_out[r]);
                if err > max_err {
                    max_err = err;
                }
            }
        }
    }
    // Unmerge adapter #2 to restore original W0
    layer.apply_adapter_merge(target_id, -1.0);

    if max_err > 1e-4 {
        return 0xDEAD0001;
    }

    post_silu_rmsnorm(&mut outputs, BATCH_SIZE);

    let mut qbytes = vec![0u8; BATCH_SIZE * D_OUT * 4];
    quantize_i32_bytes(&outputs, 100_000.0, &mut qbytes);
    let mut h = xxh3_64(&qbytes);

    // Also include unmerged restoration verification checksum on first batch element
    let mut restored_out = [0.0f32; D_OUT];
    layer.forward_base_only(&inputs[0..D_IN], &mut restored_out);
    let mut rbytes = [0u8; D_OUT * 4];
    quantize_i32_bytes(&restored_out, 100_000.0, &mut rbytes);
    h ^= xxh3_64(&rbytes);
    h.wrapping_mul(1099511628211)
}
