#pragma once

#include "mlp.hpp"

namespace kfac {

struct KfacLayerState {
    Matrix A_cov;   // [(in_dim + 1) x (in_dim + 1)] running EMA of a_aug^T * a_aug / B
    Matrix G_cov;   // [out_dim x out_dim] running EMA of g_fish^T * g_fish / B
    Matrix A_inv;   // damped inverse of A_cov
    Matrix G_inv;   // damped inverse of G_cov
    Matrix A_work;  // Cholesky scratch
    Matrix G_work;  // Cholesky scratch
    Matrix temp_GA; // [out_dim x (in_dim + 1)] scratch for G_inv * grad_W
    Matrix precond; // [out_dim x (in_dim + 1)] G_inv * grad_W * A_inv
    Matrix vel;     // momentum velocity buffer
};

struct KfacOptimizer {
    size_t num_layers = 0;
    KfacLayerState layers[MAX_LAYERS];

    double lr = 0.05;
    double momentum = 0.85;
    double damping = 0.02;
    double ema_decay = 0.90;
    double kl_clip = 0.005;
    size_t step_count = 0;
    double last_kl_scale = 1.0;

    void init(const MlpNetwork& net, double learning_rate, double mom, double damp, double decay, double clip);

    // Update running Kronecker factors A_cov and G_cov, optionally recomputing inverses,
    // precondition grad_W, apply KL trust-region scaling + momentum, and update network weights.
    void step(MlpNetwork& net, bool recompute_inverses);
};

} // namespace kfac
