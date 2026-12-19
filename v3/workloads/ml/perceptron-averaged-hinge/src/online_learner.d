module online_learner;

import types;

struct EvalMetrics {
    uint correct;
    float mean_margin;
    float mean_hinge;
}

/// Passive-Aggressive PA-II multi-class online step with lazy survival-time Polyak-Ruppert averaging.
void trainPaEpoch(
    LearnerWorkspace* ws,
    size_t epoch_idx,
    float agg_c,
    ref ulong total_steps,
    out float epoch_hinge_loss,
    out uint epoch_updates
) {
    epoch_hinge_loss = 0.0f;
    epoch_updates = 0;
    float inv_2c = 1.0f / (2.0f * agg_c);

    // Deterministic permutation stride per epoch
    size_t stride = (epoch_idx == 0) ? 1 : (epoch_idx == 1 ? 17 : (epoch_idx == 2 ? 31 : 43));

    for (size_t k = 0; k < N_TRAIN; k++) {
        size_t idx = (k * stride + epoch_idx * 7) % N_TRAIN;
        const(float)* x = &ws.train_x[idx * FEAT_DIM];
        uint y = ws.train_y[idx];

        total_steps += 1;

        float y_score = rt_dot_f32(&ws.w_primal[y * FEAT_DIM], x, FEAT_DIM);
        uint best_other = (y == 0) ? 1 : 0;
        float best_other_score = -1e30f;

        for (uint c = 0; c < NUM_CLASSES; c++) {
            if (c == y) continue;
            float s = rt_dot_f32(&ws.w_primal[c * FEAT_DIM], x, FEAT_DIM);
            if (s > best_other_score) {
                best_other_score = s;
                best_other = c;
            }
        }

        float margin = y_score - best_other_score;
        float loss = 1.0f - margin;
        if (loss > 0.0f) {
            epoch_hinge_loss += loss;
            epoch_updates += 1;

            // Flush lazy survival-time accumulators for classes y and best_other before updating primal weights
            ulong surv_y = total_steps - ws.last_step[y];
            if (surv_y > 0) {
                rt_axpy_f32(&ws.w_accum[y * FEAT_DIM], &ws.w_primal[y * FEAT_DIM], cast(float)surv_y, FEAT_DIM);
                ws.last_step[y] = total_steps;
            }
            ulong surv_r = total_steps - ws.last_step[best_other];
            if (surv_r > 0) {
                rt_axpy_f32(&ws.w_accum[best_other * FEAT_DIM], &ws.w_primal[best_other * FEAT_DIM], cast(float)surv_r, FEAT_DIM);
                ws.last_step[best_other] = total_steps;
            }

            float norm2 = rt_dot_f32(x, x, FEAT_DIM);
            float tau = loss / (2.0f * norm2 + inv_2c);

            rt_axpy_f32(&ws.w_primal[y * FEAT_DIM], x, tau, FEAT_DIM);
            rt_axpy_f32(&ws.w_primal[best_other * FEAT_DIM], x, -tau, FEAT_DIM);
        }
    }

    epoch_hinge_loss /= cast(float)N_TRAIN;
}

void finalizePolyakRuppertAvg(LearnerWorkspace* ws, ulong total_steps) {
    float inv_steps = 1.0f / cast(float)(total_steps > 0 ? total_steps : 1);
    for (uint c = 0; c < NUM_CLASSES; c++) {
        ulong rem = total_steps - ws.last_step[c];
        if (rem > 0) {
            rt_axpy_f32(&ws.w_accum[c * FEAT_DIM], &ws.w_primal[c * FEAT_DIM], cast(float)rem, FEAT_DIM);
            ws.last_step[c] = total_steps;
        }
        float* src = &ws.w_accum[c * FEAT_DIM];
        float* dst = &ws.w_avg[c * FEAT_DIM];
        for (size_t d = 0; d < FEAT_DIM; d++) {
            dst[d] = src[d] * inv_steps;
        }
    }
}

EvalMetrics evaluateLinearModel(const(float)* weights, const(float)* x_all, const(uint)* y_all, size_t n) {
    EvalMetrics m;
    m.correct = 0;
    m.mean_margin = 0.0f;
    m.mean_hinge = 0.0f;

    for (size_t i = 0; i < n; i++) {
        const(float)* x = &x_all[i * FEAT_DIM];
        uint y = y_all[i];
        float y_score = 0.0f;
        uint pred = 0;
        float best_score = -1e30f;
        float best_other = -1e30f;

        for (uint c = 0; c < NUM_CLASSES; c++) {
            float s = rt_dot_f32(&weights[c * FEAT_DIM], x, FEAT_DIM);
            if (s > best_score) {
                best_score = s;
                pred = c;
            }
            if (c == y) {
                y_score = s;
            } else if (s > best_other) {
                best_other = s;
            }
        }
        if (pred == y) m.correct += 1;
        float margin = y_score - best_other;
        m.mean_margin += margin;
        if (margin < 1.0f) m.mean_hinge += (1.0f - margin);
    }

    float inv_n = 1.0f / cast(float)n;
    m.mean_margin *= inv_n;
    m.mean_hinge *= inv_n;
    return m;
}
