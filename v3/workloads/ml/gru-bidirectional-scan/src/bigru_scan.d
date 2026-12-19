module bigru_scan;

import types;
import gru_cell;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    void* memcpy(void* dst, const(void)* src, size_t n);
    float rt_expf(float x);
}

void runBiGruLayer(ref const(GruDirWeights) w_fwd, ref const(GruDirWeights) w_bwd,
                   const(float)* seq_in, float* seq_out, size_t in_stride,
                   ref GruWorkspace ws) {
    // Forward temporal scan: t = 0 .. SEQ_LEN - 1
    memset(ws.h_cur.ptr, 0, HIDDEN_DIM * float.sizeof);
    for (size_t t = 0; t < SEQ_LEN; t++) {
        gruStep(w_fwd, &seq_in[t * in_stride], ws);
        memcpy(&ws.fwd_states[t * HIDDEN_DIM], ws.h_cur.ptr, HIDDEN_DIM * float.sizeof);
    }

    // Backward temporal scan: t = SEQ_LEN - 1 .. 0
    memset(ws.h_cur.ptr, 0, HIDDEN_DIM * float.sizeof);
    for (size_t step = 0; step < SEQ_LEN; step++) {
        size_t t = SEQ_LEN - 1 - step;
        gruStep(w_bwd, &seq_in[t * in_stride], ws);
        memcpy(&ws.bwd_states[t * HIDDEN_DIM], ws.h_cur.ptr, HIDDEN_DIM * float.sizeof);
    }

    // Concatenate [h_fwd_t ; h_bwd_t] -> seq_out[t, 0..BI_DIM)
    for (size_t t = 0; t < SEQ_LEN; t++) {
        float* dst = &seq_out[t * BI_DIM];
        memcpy(dst, &ws.fwd_states[t * HIDDEN_DIM], HIDDEN_DIM * float.sizeof);
        memcpy(dst + HIDDEN_DIM, &ws.bwd_states[t * HIDDEN_DIM], HIDDEN_DIM * float.sizeof);
    }
}

void attentionPoolSequence(const(float)* seq_bi, float* pooled_out) {
    float[SEQ_LEN] scores;
    float max_s = -1e30f;

    for (size_t t = 0; t < SEQ_LEN; t++) {
        const(float)* row = &seq_bi[t * BI_DIM];
        float dot = 0.0f;
        for (size_t d = 0; d < BI_DIM; d++) {
            float key_w = (cast(int)((d % 7) - 3)) * 0.12f;
            dot += row[d] * key_w;
        }
        scores[t] = dot;
        if (dot > max_s) max_s = dot;
    }

    float sum_w = 0.0f;
    for (size_t t = 0; t < SEQ_LEN; t++) {
        scores[t] = rt_expf(scores[t] - max_s);
        sum_w += scores[t];
    }
    float inv_w = (sum_w > 1e-12f) ? (1.0f / sum_w) : 0.0f;

    memset(pooled_out, 0, BI_DIM * float.sizeof);
    for (size_t t = 0; t < SEQ_LEN; t++) {
        float alpha = scores[t] * inv_w;
        const(float)* row = &seq_bi[t * BI_DIM];
        for (size_t d = 0; d < BI_DIM; d++) {
            pooled_out[d] += alpha * row[d];
        }
    }
}
