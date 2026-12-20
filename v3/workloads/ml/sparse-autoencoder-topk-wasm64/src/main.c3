module main;

import mem;
import sae;
import topk;

sae::SaeModel g_model;
sae::SaeBatchBuffers g_buf;
float[64 * sae::D_MODEL] g_true_dict;

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_f32(ulong h, float x) {
    float c = x;
    if (c > 128.0f) c = 128.0f;
    if (c < -128.0f) c = -128.0f;
    int q = (int)(c * 65536.0f + (c >= 0.0f ? 0.5f : -0.5f));
    return fnv1a64_u32(h, (uint)q);
}

fn void synthesize_residual_stream(ulong* rng) {
    /* Build 64 unit-norm ground-truth monosemantic directions in R^D_MODEL */
    for (uint f = 0; f < 64; f++) {
        uint row = f * sae::D_MODEL;
        float sq = 0.0f;
        for (uint d = 0; d < sae::D_MODEL; d++) {
            float v = sae::next_signed_f32(rng);
            g_true_dict[row + d] = v;
            sq += v * v;
        }
        float inv = 1.0f / mem::sqrtf_nr(sq);
        for (uint d = 0; d < sae::D_MODEL; d++) {
            g_true_dict[row + d] *= inv;
        }
    }

    /* Synthesize BATCH_SIZE activations as sparse linear combinations of 6 ground-truth features */
    for (uint b = 0; b < sae::BATCH_SIZE; b++) {
        uint x_off = b * sae::D_MODEL;
        for (uint d = 0; d < sae::D_MODEL; d++) {
            g_buf.x_batch[x_off + d] = 0.01f * sae::next_signed_f32(rng);
        }
        for (uint k = 0; k < 6; k++) {
            uint fid = (uint)(sae::splitmix64(rng) % 64UL);
            float coeff = 0.6f + 1.2f * (float)(sae::splitmix64(rng) & 0xFFFFUL) / 65536.0f;
            uint row = fid * sae::D_MODEL;
            for (uint d = 0; d < sae::D_MODEL; d++) {
                g_buf.x_batch[x_off + d] += coeff * g_true_dict[row + d];
            }
        }
    }
}

fn bool verify_decoder_unit_norms() {
    for (uint f = 0; f < sae::N_FEATURES; f++) {
        uint row = f * sae::D_MODEL;
        float sq = 0.0f;
        for (uint d = 0; d < sae::D_MODEL; d++) {
            float v = g_model.w_dec[row + d];
            sq += v * v;
        }
        if (mem::fabsf(sq - 1.0f) > 1e-3f) return false;
    }
    return true;
}

fn ulong benchmark() @export("benchmark") {
    ulong rng = 0xA341316C00D87E51UL;
    synthesize_residual_stream(&rng);
    sae::init_model(&g_model, &rng);

    if (!verify_decoder_unit_norms()) return 0xDEAD0001UL;

    float fvu0 = 1.0f;
    uint max_l0 = 0;
    float mse0 = sae::forward_and_step(&g_model, &g_buf, 0.0f, false, &fvu0, &max_l0);
    if (max_l0 == 0 || max_l0 > sae::TOP_K) return 0xDEAD0002UL;

    /* Run 6 Top-K SAE dictionary optimization steps */
    float mse_final = mse0;
    float fvu_final = fvu0;
    for (uint step = 0; step < 6; step++) {
        mse_final = sae::forward_and_step(&g_model, &g_buf, 0.35f, true, &fvu_final, &max_l0);
        if (max_l0 > sae::TOP_K) return 0xDEAD0003UL;
    }

    if (!verify_decoder_unit_norms()) return 0xDEAD0004UL;
    if (!(mse_final < mse0)) return 0xDEAD0005UL;

    /* Final evaluation pass */
    mse_final = sae::forward_and_step(&g_model, &g_buf, 0.0f, false, &fvu_final, &max_l0);

    ulong h = 14695981039346656037UL;
    h = fnv1a64_f32(h, mse0);
    h = fnv1a64_f32(h, mse_final);
    h = fnv1a64_f32(h, fvu_final);
    h = fnv1a64_u32(h, max_l0);

    for (uint b = 0; b < sae::BATCH_SIZE; b++) {
        uint k_act = g_buf.active_len[b];
        h = fnv1a64_u32(h, k_act);
        for (uint j = 0; j < k_act; j++) {
            topk::TopKEntry e = g_buf.active[b * sae::TOP_K + j];
            h = fnv1a64_u32(h, e.idx);
            h = fnv1a64_f32(h, e.val);
        }
        for (uint d = 0; d < 16; d++) {
            h = fnv1a64_f32(h, g_buf.x_hat[b * sae::D_MODEL + d]);
        }
    }

    return h;
}
