module gru_cell;

import types;

extern (C) {
    float rt_sigmoidf(float x);
    float rt_tanhf(float x);
    void rt_matvec_bias(const(float)* mat, const(float)* vec, const(float)* bias,
                        float* out_vec, size_t rows, size_t cols);
    void rt_matvec_add(const(float)* mat, const(float)* vec,
                       float* inout_vec, size_t rows, size_t cols);
}

void initDirWeights(ref GruDirWeights w, size_t in_dim, ulong seed) {
    w.in_dim = in_dim;
    ulong rng = seed;
    float in_scale = 0.22f;
    float rec_scale = 0.16f;

    float nextRand(float s) {
        rng += 0x9E3779B97F4A7C15UL;
        ulong z = rng;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
        z ^= (z >> 31);
        float u = cast(float)(z & 0xFFFFUL) / 65535.0f;
        return (u * 2.0f - 1.0f) * s;
    }

    for (size_t r = 0; r < HIDDEN_DIM; r++) {
        for (size_t c = 0; c < in_dim; c++) {
            size_t idx = r * in_dim + c;
            w.w_z[idx] = nextRand(in_scale);
            w.w_r[idx] = nextRand(in_scale);
            w.w_h[idx] = nextRand(in_scale);
        }
        for (size_t c = 0; c < HIDDEN_DIM; c++) {
            size_t idx = r * HIDDEN_DIM + c;
            float diag = (r == c) ? 0.18f : 0.0f;
            w.u_z[idx] = nextRand(rec_scale) + diag;
            w.u_r[idx] = nextRand(rec_scale) + diag;
            w.u_h[idx] = nextRand(rec_scale) - 0.5f * diag;
        }
        w.b_z[r] = nextRand(0.1f) - 0.25f;
        w.b_r[r] = nextRand(0.1f) + 0.15f;
        w.b_h[r] = nextRand(0.08f);
    }
}

void gruStep(ref const(GruDirWeights) w, const(float)* x_t, ref GruWorkspace ws) {
    // z_t = sigmoid(W_z x_t + U_z h_{t-1} + b_z)
    rt_matvec_bias(w.w_z.ptr, x_t, w.b_z.ptr, ws.z_gate.ptr, HIDDEN_DIM, w.in_dim);
    rt_matvec_add(w.u_z.ptr, ws.h_cur.ptr, ws.z_gate.ptr, HIDDEN_DIM, HIDDEN_DIM);

    // r_t = sigmoid(W_r x_t + U_r h_{t-1} + b_r)
    rt_matvec_bias(w.w_r.ptr, x_t, w.b_r.ptr, ws.r_gate.ptr, HIDDEN_DIM, w.in_dim);
    rt_matvec_add(w.u_r.ptr, ws.h_cur.ptr, ws.r_gate.ptr, HIDDEN_DIM, HIDDEN_DIM);

    for (size_t i = 0; i < HIDDEN_DIM; i++) {
        float z = rt_sigmoidf(ws.z_gate[i]);
        float r = rt_sigmoidf(ws.r_gate[i]);
        ws.z_gate[i] = z;
        ws.r_gate[i] = r;
        ws.r_h_tmp[i] = r * ws.h_cur[i];
    }

    // h~_t = tanh(W_h x_t + U_h (r_t * h_{t-1}) + b_h)
    rt_matvec_bias(w.w_h.ptr, x_t, w.b_h.ptr, ws.h_cand.ptr, HIDDEN_DIM, w.in_dim);
    rt_matvec_add(w.u_h.ptr, ws.r_h_tmp.ptr, ws.h_cand.ptr, HIDDEN_DIM, HIDDEN_DIM);

    for (size_t i = 0; i < HIDDEN_DIM; i++) {
        float z = ws.z_gate[i];
        float cand = rt_tanhf(ws.h_cand[i]);
        ws.h_cur[i] = (1.0f - z) * ws.h_cur[i] + z * cand;
    }
}
