#include "mlp.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace kfac {

static inline double xavier_uniform(uint64_t* state, size_t fan_in, size_t fan_out) {
    uint64_t r = glorp_splitmix64(state);
    double u = static_cast<double>(r >> 11) * (1.0 / 9007199254740992.0); // [0, 1)
    double limit = sqrt(6.0 / static_cast<double>(fan_in + fan_out));
    return (2.0 * u - 1.0) * limit;
}

static inline double tanh_approx(double x) {
    if (x > 18.0) return 1.0;
    if (x < -18.0) return -1.0;
    double e2 = exp(2.0 * x);
    return (e2 - 1.0) / (e2 + 1.0);
}

void MlpNetwork::init(const size_t* dims, size_t n_layers, size_t batch_sz, uint64_t seed) {
    num_layers = n_layers;
    batch_size = batch_sz;
    uint64_t rng = seed;

    for (size_t l = 0; l < n_layers; l++) {
        MlpLayer& layer = layers[l];
        layer.in_dim = dims[l];
        layer.out_dim = dims[l + 1];
        layer.is_output = (l + 1 == n_layers);

        layer.W.resize(layer.out_dim, layer.in_dim + 1);
        layer.grad_W.resize(layer.out_dim, layer.in_dim + 1);
        layer.a_aug.resize(batch_sz, layer.in_dim + 1);
        layer.pre_act.resize(batch_sz, layer.out_dim);
        layer.g_pre.resize(batch_sz, layer.out_dim);
        layer.g_fish.resize(batch_sz, layer.out_dim);

        for (size_t r = 0; r < layer.out_dim; r++) {
            for (size_t c = 0; c < layer.in_dim; c++) {
                layer.W(r, c) = xavier_uniform(&rng, layer.in_dim, layer.out_dim);
            }
            layer.W(r, layer.in_dim) = 0.0; // bias initialized to 0
        }
    }
    probs.resize(batch_sz, dims[n_layers]);
}

double MlpNetwork::forward_and_loss(const Matrix& X, const int* labels, double weight_decay) {
    const size_t B = batch_size;

    // Layer 0 input augmented with 1.0 bias column
    for (size_t b = 0; b < B; b++) {
        for (size_t j = 0; j < layers[0].in_dim; j++) {
            layers[0].a_aug(b, j) = X(b, j);
        }
        layers[0].a_aug(b, layers[0].in_dim) = 1.0;
    }

    for (size_t l = 0; l < num_layers; l++) {
        MlpLayer& cur = layers[l];
        // pre_act = a_aug * W^T
        gemm_nt(cur.a_aug, cur.W, cur.pre_act, 1.0, 0.0);

        if (!cur.is_output) {
            MlpLayer& next = layers[l + 1];
            for (size_t b = 0; b < B; b++) {
                for (size_t j = 0; j < cur.out_dim; j++) {
                    next.a_aug(b, j) = tanh_approx(cur.pre_act(b, j));
                }
                next.a_aug(b, cur.out_dim) = 1.0;
            }
        }
    }

    // Softmax & cross-entropy loss
    const MlpLayer& out = layers[num_layers - 1];
    const size_t C = out.out_dim;
    double ce_loss = 0.0;
    for (size_t b = 0; b < B; b++) {
        double max_v = out.pre_act(b, 0);
        for (size_t c = 1; c < C; c++) {
            if (out.pre_act(b, c) > max_v) max_v = out.pre_act(b, c);
        }
        double sum_exp = 0.0;
        for (size_t c = 0; c < C; c++) {
            double e = exp(out.pre_act(b, c) - max_v);
            probs(b, c) = e;
            sum_exp += e;
        }
        double inv_sum = 1.0 / sum_exp;
        for (size_t c = 0; c < C; c++) {
            probs(b, c) *= inv_sum;
        }
        int y = labels[b];
        double p = probs(b, static_cast<size_t>(y));
        ce_loss -= log(p > 1e-12 ? p : 1e-12);
    }
    ce_loss /= static_cast<double>(B);

    double l2 = 0.0;
    for (size_t l = 0; l < num_layers; l++) {
        l2 += matrix_norm_sq(layers[l].W);
    }
    return ce_loss + 0.5 * weight_decay * l2;
}

void MlpNetwork::backward(const int* labels, double weight_decay, uint64_t* rng_state) {
    const size_t B = batch_size;
    const double inv_B = 1.0 / static_cast<double>(B);
    MlpLayer& out = layers[num_layers - 1];
    const size_t C = out.out_dim;

    for (size_t b = 0; b < B; b++) {
        // Sample y_hat ~ categorical(probs[b]) for unbiased Fisher gradient
        uint64_t r = glorp_splitmix64(rng_state);
        double u = static_cast<double>(r >> 11) * (1.0 / 9007199254740992.0);
        double cdf = 0.0;
        size_t y_sample = C - 1;
        for (size_t c = 0; c < C; c++) {
            cdf += probs(b, c);
            if (u <= cdf) {
                y_sample = c;
                break;
            }
        }

        int y_true = labels[b];
        for (size_t c = 0; c < C; c++) {
            double p = probs(b, c);
            out.g_pre(b, c) = p - (static_cast<int>(c) == y_true ? 1.0 : 0.0);
            out.g_fish(b, c) = p - (c == y_sample ? 1.0 : 0.0);
        }
    }

    // Backpropagate both true gradient and sampled Fisher gradient through hidden layers
    for (size_t l = num_layers; l-- > 0;) {
        MlpLayer& cur = layers[l];
        // grad_W = (1/B) * g_pre^T * a_aug + weight_decay * W
        gemm_tn(cur.g_pre, cur.a_aug, cur.grad_W, inv_B, 0.0);
        if (weight_decay > 0.0) {
            size_t n = cur.grad_W.rows * cur.grad_W.cols;
            for (size_t i = 0; i < n; i++) {
                cur.grad_W.data[i] += weight_decay * cur.W.data[i];
            }
        }

        if (l > 0) {
            MlpLayer& prev = layers[l - 1];
            // Propagate dL/da = g_pre * W[:, 0..in_dim) and apply tanh'(s) = 1 - a^2
            for (size_t b = 0; b < B; b++) {
                for (size_t j = 0; j < prev.out_dim; j++) {
                    double a = cur.a_aug(b, j);
                    double d_act = 1.0 - a * a;
                    double acc_true = 0.0;
                    double acc_fish = 0.0;
                    for (size_t r = 0; r < cur.out_dim; r++) {
                        double w = cur.W(r, j);
                        acc_true += cur.g_pre(b, r) * w;
                        acc_fish += cur.g_fish(b, r) * w;
                    }
                    prev.g_pre(b, j) = acc_true * d_act;
                    prev.g_fish(b, j) = acc_fish * d_act;
                }
            }
        }
    }
}

double MlpNetwork::eval_accuracy(const Matrix& X, const int* labels) {
    const size_t B = batch_size;
    for (size_t b = 0; b < B; b++) {
        for (size_t j = 0; j < layers[0].in_dim; j++) {
            layers[0].a_aug(b, j) = X(b, j);
        }
        layers[0].a_aug(b, layers[0].in_dim) = 1.0;
    }

    for (size_t l = 0; l < num_layers; l++) {
        MlpLayer& cur = layers[l];
        gemm_nt(cur.a_aug, cur.W, cur.pre_act, 1.0, 0.0);
        if (!cur.is_output) {
            MlpLayer& next = layers[l + 1];
            for (size_t b = 0; b < B; b++) {
                for (size_t j = 0; j < cur.out_dim; j++) {
                    next.a_aug(b, j) = tanh_approx(cur.pre_act(b, j));
                }
                next.a_aug(b, cur.out_dim) = 1.0;
            }
        }
    }

    const MlpLayer& out = layers[num_layers - 1];
    size_t correct = 0;
    for (size_t b = 0; b < B; b++) {
        size_t best_c = 0;
        double best_v = out.pre_act(b, 0);
        for (size_t c = 1; c < out.out_dim; c++) {
            if (out.pre_act(b, c) > best_v) {
                best_v = out.pre_act(b, c);
                best_c = c;
            }
        }
        if (static_cast<int>(best_c) == labels[b]) correct++;
    }
    return static_cast<double>(correct) / static_cast<double>(B);
}

} // namespace kfac
