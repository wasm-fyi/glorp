module sae;

import mem;
import topk;

const uint D_MODEL = 96;
const uint N_FEATURES = 768;
const uint TOP_K = 24;
const uint BATCH_SIZE = 48;

struct SaeModel {
    float[N_FEATURES * D_MODEL] w_enc;
    float[N_FEATURES * D_MODEL] w_dec; /* row f is unit-norm decoder atom f */
    float[N_FEATURES] b_enc;
    float[D_MODEL] b_dec;

    /* Gradient accumulators */
    float[N_FEATURES * D_MODEL] g_w_enc;
    float[N_FEATURES * D_MODEL] g_w_dec;
    float[N_FEATURES] g_b_enc;
    float[D_MODEL] g_b_dec;
    uint[N_FEATURES] fire_counts;
}

struct SaeBatchBuffers {
    float[BATCH_SIZE * D_MODEL] x_batch;
    float[BATCH_SIZE * D_MODEL] x_hat;
    float[N_FEATURES] pre_acts;
    float[D_MODEL] x_centered;
    float[D_MODEL] err;
    float[D_MODEL] grad_centered;
    topk::TopKEntry[BATCH_SIZE * TOP_K] active;
    uint[BATCH_SIZE] active_len;
}

fn ulong splitmix64(ulong* state) {
    ulong z = *state + 0x9E3779B97F4A7C15UL;
    *state = z;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

fn float next_signed_f32(ulong* rng) {
    ulong r = splitmix64(rng);
    return ((float)(r & 0xFFFFFFUL) / 16777216.0f) - 0.5f;
}

fn void normalize_decoder_atoms(SaeModel* m) {
    for (uint f = 0; f < N_FEATURES; f++) {
        uint row = f * D_MODEL;
        float sq = 0.0f;
        for (uint d = 0; d < D_MODEL; d++) {
            float v = m.w_dec[row + d];
            sq += v * v;
        }
        float norm = mem::sqrtf_nr(sq);
        float inv = norm > 1e-8f ? (1.0f / norm) : 1.0f;
        for (uint d = 0; d < D_MODEL; d++) {
            m.w_dec[row + d] *= inv;
        }
    }
}

fn void init_model(SaeModel* m, ulong* rng) {
    for (uint d = 0; d < D_MODEL; d++) {
        m.b_dec[d] = 0.0f;
    }
    for (uint f = 0; f < N_FEATURES; f++) {
        m.b_enc[f] = -0.02f;
        m.fire_counts[f] = 0;
        uint row = f * D_MODEL;
        for (uint d = 0; d < D_MODEL; d++) {
            m.w_dec[row + d] = next_signed_f32(rng);
        }
    }
    normalize_decoder_atoms(m);
    /* Tied initialization: W_enc = W_dec */
    for (uint i = 0; i < N_FEATURES * D_MODEL; i++) {
        m.w_enc[i] = m.w_dec[i];
    }
}

fn float forward_and_step(SaeModel* m, SaeBatchBuffers* buf, float lr, bool apply_update,
                          float* out_fvu, uint* out_max_l0) {
    if (apply_update) {
        for (uint i = 0; i < N_FEATURES * D_MODEL; i++) {
            m.g_w_enc[i] = 0.0f;
            m.g_w_dec[i] = 0.0f;
        }
        for (uint f = 0; f < N_FEATURES; f++) {
            m.g_b_enc[f] = 0.0f;
            m.fire_counts[f] = 0;
        }
        for (uint d = 0; d < D_MODEL; d++) {
            m.g_b_dec[d] = 0.0f;
        }
    }

    float total_mse = 0.0f;
    float total_var = 0.0f;
    uint max_l0 = 0;
    float inv_batch_dim = 1.0f / (float)(BATCH_SIZE * D_MODEL);

    for (uint b = 0; b < BATCH_SIZE; b++) {
        uint x_off = b * D_MODEL;
        for (uint d = 0; d < D_MODEL; d++) {
            float xv = buf.x_batch[x_off + d];
            buf.x_centered[d] = xv - m.b_dec[d];
            total_var += xv * xv;
        }

        /* Encoder pre-activation: z_pre = W_enc @ x_centered + b_enc */
        for (uint f = 0; f < N_FEATURES; f++) {
            uint row = f * D_MODEL;
            float acc = m.b_enc[f];
            for (uint d = 0; d < D_MODEL; d++) {
                acc += m.w_enc[row + d] * buf.x_centered[d];
            }
            buf.pre_acts[f] = acc;
        }

        /* Top-K sparse activation selection */
        topk::TopKEntry* act_ptr = &buf.active[b * TOP_K];
        uint k_act = topk::select_topk_relu(&buf.pre_acts[0], N_FEATURES, TOP_K, act_ptr);
        buf.active_len[b] = k_act;
        if (k_act > max_l0) max_l0 = k_act;

        /* Sparse decoder reconstruction: x_hat = b_dec + sum_{j in topk} z_j * W_dec[idx_j] */
        for (uint d = 0; d < D_MODEL; d++) {
            buf.x_hat[x_off + d] = m.b_dec[d];
        }
        for (uint j = 0; j < k_act; j++) {
            uint fid = act_ptr[j].idx;
            float zval = act_ptr[j].val;
            m.fire_counts[fid] += 1;
            uint row = fid * D_MODEL;
            for (uint d = 0; d < D_MODEL; d++) {
                buf.x_hat[x_off + d] += zval * m.w_dec[row + d];
            }
        }

        /* MSE loss and analytical gradients */
        float sample_sq = 0.0f;
        for (uint d = 0; d < D_MODEL; d++) {
            float e = buf.x_hat[x_off + d] - buf.x_batch[x_off + d];
            buf.err[d] = e;
            sample_sq += e * e;
            if (apply_update) {
                m.g_b_dec[d] += 2.0f * e * inv_batch_dim;
            }
        }
        total_mse += sample_sq;

        if (apply_update) {
            for (uint j = 0; j < k_act; j++) {
                uint fid = act_ptr[j].idx;
                float zval = act_ptr[j].val;
                uint row = fid * D_MODEL;

                float dz = 0.0f;
                for (uint d = 0; d < D_MODEL; d++) {
                    float ge = 2.0f * buf.err[d] * inv_batch_dim;
                    m.g_w_dec[row + d] += zval * ge;
                    dz += ge * m.w_dec[row + d];
                }

                m.g_b_enc[fid] += dz;
                for (uint d = 0; d < D_MODEL; d++) {
                    m.g_w_enc[row + d] += dz * buf.x_centered[d];
                }
            }
        }
    }

    if (apply_update) {
        /* Orthogonalize decoder gradients against unit-norm decoder atoms */
        for (uint f = 0; f < N_FEATURES; f++) {
            if (m.fire_counts[f] == 0) continue;
            uint row = f * D_MODEL;
            float proj = 0.0f;
            for (uint d = 0; d < D_MODEL; d++) {
                proj += m.g_w_dec[row + d] * m.w_dec[row + d];
            }
            for (uint d = 0; d < D_MODEL; d++) {
                m.g_w_dec[row + d] -= proj * m.w_dec[row + d];
                m.w_dec[row + d] -= lr * m.g_w_dec[row + d];
                m.w_enc[row + d] -= lr * m.g_w_enc[row + d];
            }
            m.b_enc[f] -= lr * m.g_b_enc[f];
        }
        for (uint d = 0; d < D_MODEL; d++) {
            m.b_dec[d] -= lr * m.g_b_dec[d];
        }
        normalize_decoder_atoms(m);
    }

    *out_fvu = total_var > 1e-8f ? (total_mse / total_var) : 1.0f;
    *out_max_l0 = max_l0;
    return total_mse * inv_batch_dim;
}
