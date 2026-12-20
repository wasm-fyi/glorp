module tensor;

import math_mvp;
import mem;

// C[M, N] = A[M, K] * B[N, K]^T
fn void matmul_nt(double* a, double* b, double* c, uint m, uint k, uint n) {
    for (uint i = 0; i < m; i++) {
        double* a_row = a + i * k;
        double* c_row = c + i * n;
        for (uint j = 0; j < n; j++) {
            double* b_row = b + j * k;
            double acc = 0.0;
            for (uint p = 0; p < k; p++) {
                acc += a_row[p] * b_row[p];
            }
            c_row[j] = acc;
        }
    }
}

// Pre-RMSNorm over T tokens of dimension D
fn void rmsnorm_batch(double* x_in, double* gamma, double* x_out, uint num_tokens, uint d_model) {
    const double EPS = 1.0e-6;
    for (uint t = 0; t < num_tokens; t++) {
        double* src = x_in + t * d_model;
        double* dst = x_out + t * d_model;
        double mean_sq = 0.0;
        for (uint d = 0; d < d_model; d++) {
            mean_sq += src[d] * src[d];
        }
        mean_sq /= (double)d_model;
        double inv_rms = 1.0 / math_mvp::sqrt_f64(mean_sq + EPS);
        for (uint d = 0; d < d_model; d++) {
            dst[d] = src[d] * inv_rms * gamma[d];
        }
    }
}

fn void init_scaled_weights(double* w, uint count, double scale, ulong* rng) {
    for (uint i = 0; i < count; i++) {
        w[i] = mem::rand_signed(rng) * scale;
    }
}
