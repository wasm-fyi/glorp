#include "kfac.hpp"
#include <math.h>

namespace kfac {

void KfacOptimizer::init(const MlpNetwork& net, double learning_rate, double mom, double damp, double decay, double clip) {
    num_layers = net.num_layers;
    lr = learning_rate;
    momentum = mom;
    damping = damp;
    ema_decay = decay;
    kl_clip = clip;
    step_count = 0;
    last_kl_scale = 1.0;

    for (size_t l = 0; l < num_layers; l++) {
        const MlpLayer& ml = net.layers[l];
        KfacLayerState& kl = layers[l];
        const size_t a_dim = ml.in_dim + 1;
        const size_t g_dim = ml.out_dim;

        kl.A_cov.resize(a_dim, a_dim);
        kl.G_cov.resize(g_dim, g_dim);
        kl.A_inv.resize(a_dim, a_dim);
        kl.G_inv.resize(g_dim, g_dim);
        kl.A_work.resize(a_dim, a_dim);
        kl.G_work.resize(g_dim, g_dim);
        kl.temp_GA.resize(g_dim, a_dim);
        kl.precond.resize(g_dim, a_dim);
        kl.vel.resize(g_dim, a_dim);

        kl.A_cov.set_identity();
        kl.G_cov.set_identity();
        kl.A_inv.set_identity();
        kl.G_inv.set_identity();
    }
}

void KfacOptimizer::step(MlpNetwork& net, bool recompute_inverses) {
    const double inv_B = 1.0 / static_cast<double>(net.batch_size);
    const double alpha = (step_count == 0) ? 1.0 : (1.0 - ema_decay);
    const double beta = (step_count == 0) ? 0.0 : ema_decay;

    for (size_t l = 0; l < num_layers; l++) {
        const MlpLayer& ml = net.layers[l];
        KfacLayerState& kl = layers[l];

        // 1. Update Kronecker factors A_l = EMA(a_aug^T * a_aug / B) and G_l = EMA(g_fish^T * g_fish / B)
        gemm_tn(ml.a_aug, ml.a_aug, kl.A_cov, alpha * inv_B, beta);
        gemm_tn(ml.g_fish, ml.g_fish, kl.G_cov, alpha * inv_B, beta);

        // 2. Factored Tikhonov damping & Cholesky inversion:
        //    pi_l = sqrt( (tr(A_l) / dim(A_l)) / (tr(G_l) / dim(G_l)) )
        if (recompute_inverses) {
            double mean_tr_a = matrix_trace(kl.A_cov) / static_cast<double>(kl.A_cov.rows);
            double mean_tr_g = matrix_trace(kl.G_cov) / static_cast<double>(kl.G_cov.rows);
            double pi = 1.0;
            if (mean_tr_a > 1e-12 && mean_tr_g > 1e-12) {
                pi = sqrt(mean_tr_a / mean_tr_g);
                if (pi < 0.1) pi = 0.1;
                if (pi > 10.0) pi = 10.0;
            }
            double damp_sqrt = sqrt(damping);
            double damp_a = damp_sqrt * pi;
            double damp_g = damp_sqrt / pi;

            invert_spd_damped(kl.A_cov, damp_a, kl.A_work, kl.A_inv);
            invert_spd_damped(kl.G_cov, damp_g, kl.G_work, kl.G_inv);
        }

        // 3. Natural gradient preconditioning: V_l = G_l^{-1} * grad_W * A_l^{-1}
        gemm_nn(kl.G_inv, ml.grad_W, kl.temp_GA, 1.0, 0.0);
        gemm_nn(kl.temp_GA, kl.A_inv, kl.precond, 1.0, 0.0);
    }

    // 4. Global KL trust-region clipping:
    //    vg_sum = sum_l <grad_W_l, V_l>, scale by min(1, sqrt(kl_clip / (lr^2 * vg_sum)))
    double vg_sum = 0.0;
    for (size_t l = 0; l < num_layers; l++) {
        vg_sum += matrix_dot(net.layers[l].grad_W, layers[l].precond);
    }
    double scale = 1.0;
    if (vg_sum > 1e-14) {
        double denom = lr * lr * vg_sum;
        if (denom > kl_clip) {
            scale = sqrt(kl_clip / denom);
        }
    }
    last_kl_scale = scale;

    // 5. Momentum & weight update: W_l -= vel_l
    for (size_t l = 0; l < num_layers; l++) {
        MlpLayer& ml = net.layers[l];
        KfacLayerState& kl = layers[l];
        const size_t n = ml.W.rows * ml.W.cols;
        for (size_t i = 0; i < n; i++) {
            double v = momentum * kl.vel.data[i] + (lr * scale) * kl.precond.data[i];
            kl.vel.data[i] = v;
            ml.W.data[i] -= v;
        }
    }

    step_count++;
}

} // namespace kfac
