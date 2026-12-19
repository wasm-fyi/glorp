#include "glorp_shim.h"
#include "kfac.hpp"
#include "linalg.hpp"
#include "mlp.hpp"
#include "xxhash.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void* p) noexcept { glorp_free(p); }

namespace {

using namespace kfac;

static bool verify_kat() {
    // 1. Verify Cholesky SPD inverse identity: M_damped * M_damped^{-1} == I
    Matrix M(4, 4);
    double m_vals[16] = {
        4.0, 1.2, -0.5, 0.3,
        1.2, 3.5, 0.8, -0.4,
        -0.5, 0.8, 2.8, 0.6,
        0.3, -0.4, 0.6, 3.1
    };
    for (size_t i = 0; i < 16; i++) M.data[i] = m_vals[i];

    Matrix L(4, 4), M_inv(4, 4), prod(4, 4);
    const double damp = 0.05;
    if (!invert_spd_damped(M, damp, L, M_inv)) return false;

    Matrix M_damped(4, 4);
    for (size_t i = 0; i < 4; i++) {
        for (size_t j = 0; j < 4; j++) {
            M_damped(i, j) = M(i, j) + (i == j ? damp : 0.0);
        }
    }
    gemm_nn(M_damped, M_inv, prod, 1.0, 0.0);
    for (size_t i = 0; i < 4; i++) {
        for (size_t j = 0; j < 4; j++) {
            double expected = (i == j) ? 1.0 : 0.0;
            if (fabs(prod(i, j) - expected) > 1e-10) return false;
        }
    }

    // 2. Verify Kronecker identity: (G (x) A)^{-1} vec(dW) == vec(G^{-1} dW A^{-1})
    //    on G [2x2], A [3x3], dW [2x3]
    Matrix G(2, 2), A(3, 3), dW(2, 3);
    G(0, 0) = 2.5; G(0, 1) = 0.6; G(1, 0) = 0.6; G(1, 1) = 1.8;
    A(0, 0) = 3.0; A(0, 1) = 0.4; A(0, 2) = -0.2;
    A(1, 0) = 0.4; A(1, 1) = 2.2; A(1, 2) = 0.5;
    A(2, 0) = -0.2; A(2, 1) = 0.5; A(2, 2) = 1.9;
    dW(0, 0) = 1.1; dW(0, 1) = -0.7; dW(0, 2) = 0.3;
    dW(1, 0) = -0.5; dW(1, 1) = 1.4; dW(1, 2) = 0.9;

    Matrix LG(2, 2), G_inv(2, 2), LA(3, 3), A_inv(3, 3);
    invert_spd_damped(G, 0.0, LG, G_inv);
    invert_spd_damped(A, 0.0, LA, A_inv);

    Matrix tmp(2, 3), V_fast(2, 3);
    gemm_nn(G_inv, dW, tmp, 1.0, 0.0);
    gemm_nn(tmp, A_inv, V_fast, 1.0, 0.0);

    // Verify directly that G * V_fast * A == dW
    Matrix chk1(2, 3), chk2(2, 3);
    gemm_nn(G, V_fast, chk1, 1.0, 0.0);
    gemm_nn(chk1, A, chk2, 1.0, 0.0);
    for (size_t i = 0; i < 2; i++) {
        for (size_t j = 0; j < 3; j++) {
            if (fabs(chk2(i, j) - dW(i, j)) > 1e-10) return false;
        }
    }

    return true;
}

static inline void hash_f64(XXH64_state_t* st, double v) {
    int64_t q = static_cast<int64_t>(v * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5));
    XXH64_update(st, &q, sizeof(q));
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_kat()) {
        return 0xDEAD0002ULL;
    }

    // Synthetic 8-class non-linear dataset: 256 training samples (4 mini-batches of 64)
    static constexpr size_t NUM_BATCHES = 4;
    static constexpr size_t BATCH_SIZE = 64;
    static constexpr size_t IN_DIM = 16;
    static constexpr size_t NUM_CLASSES = 8;

    Matrix X_batches[NUM_BATCHES];
    int* Y_batches[NUM_BATCHES];
    uint64_t data_rng = 0x4FAC'DA7A'5EED'0001ULL;

    for (size_t bi = 0; bi < NUM_BATCHES; bi++) {
        X_batches[bi].resize(BATCH_SIZE, IN_DIM);
        Y_batches[bi] = static_cast<int*>(glorp_calloc(BATCH_SIZE, sizeof(int)));
        for (size_t s = 0; s < BATCH_SIZE; s++) {
            int cls = static_cast<int>((bi * BATCH_SIZE + s) % NUM_CLASSES);
            Y_batches[bi][s] = cls;
            double angle = static_cast<double>(cls) * (6.283185307179586 / static_cast<double>(NUM_CLASSES));
            for (size_t d = 0; d < IN_DIM; d++) {
                uint64_t r = glorp_splitmix64(&data_rng);
                double noise = (static_cast<double>(r >> 11) * (1.0 / 9007199254740992.0) - 0.5) * 0.45;
                double proto = 0.85 * cos(angle + static_cast<double>(d) * 0.45) +
                               0.35 * sin(angle * 2.0 - static_cast<double>(d) * 0.3);
                X_batches[bi](s, d) = proto + noise;
            }
        }
    }

    const size_t arch[5] = { IN_DIM, 32, 32, 16, NUM_CLASSES };
    MlpNetwork net;
    net.init(arch, 4, BATCH_SIZE, 0x1122334455667788ULL);

    KfacOptimizer opt;
    opt.init(net, 0.08, 0.85, 0.025, 0.90, 0.008);

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0xFAC7'04ED'C0DE'9001ULL);

    uint64_t fisher_rng = 0xF154'E400'CAFE'BABEULL;
    double initial_loss = 0.0;
    double final_loss = 0.0;

    static constexpr size_t NUM_EPOCHS = 6;
    for (size_t epoch = 0; epoch < NUM_EPOCHS; epoch++) {
        for (size_t bi = 0; bi < NUM_BATCHES; bi++) {
            double loss = net.forward_and_loss(X_batches[bi], Y_batches[bi], 1e-4);
            if (epoch == 0 && bi == 0) initial_loss = loss;
            final_loss = loss;

            net.backward(Y_batches[bi], 1e-4, &fisher_rng);
            bool recompute = ((opt.step_count & 1u) == 0u);
            opt.step(net, recompute);

            hash_f64(st, loss);
            hash_f64(st, opt.last_kl_scale);
        }
    }

    // Verify optimization actually made meaningful progress
    if (!(final_loss < initial_loss * 0.75)) {
        XXH64_freeState(st);
        return 0xDEAD0003ULL;
    }

    double acc0 = net.eval_accuracy(X_batches[0], Y_batches[0]);
    hash_f64(st, acc0);

    for (size_t l = 0; l < net.num_layers; l++) {
        hash_f64(st, matrix_trace(opt.layers[l].A_inv));
        hash_f64(st, matrix_trace(opt.layers[l].G_inv));
        const Matrix& W = net.layers[l].W;
        for (size_t i = 0; i < W.rows * W.cols; i++) {
            hash_f64(st, W.data[i]);
        }
    }

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
