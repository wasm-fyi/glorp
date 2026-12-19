#pragma once

#include "linalg.hpp"
#include <stddef.h>
#include <stdint.h>

namespace kfac {

static constexpr size_t MAX_LAYERS = 4;

struct MlpLayer {
    size_t in_dim = 0;     // excluding bias
    size_t out_dim = 0;
    bool is_output = false;

    // Weight matrix of shape [out_dim x (in_dim + 1)] (bias is last column)
    Matrix W;
    Matrix grad_W;

    // Forward/backward batch caches for batch size B
    Matrix a_aug;   // [B x (in_dim + 1)]
    Matrix pre_act; // [B x out_dim]
    Matrix g_pre;   // [B x out_dim] backprop delta dL/ds
    Matrix g_fish;  // [B x out_dim] sampled Fisher delta dL_sample/ds
};

struct MlpNetwork {
    size_t num_layers = 0;
    size_t batch_size = 0;
    MlpLayer layers[MAX_LAYERS];
    Matrix probs; // [B x num_classes]

    void init(const size_t* dims, size_t n_layers, size_t batch_sz, uint64_t seed);

    // Forward pass on batch X [B x in_dim], returning cross-entropy + L2 loss
    double forward_and_loss(const Matrix& X, const int* labels, double weight_decay);

    // Backward pass for true gradient AND sampled Fisher gradient (using rng_state)
    void backward(const int* labels, double weight_decay, uint64_t* rng_state);

    double eval_accuracy(const Matrix& X, const int* labels);
};

} // namespace kfac
