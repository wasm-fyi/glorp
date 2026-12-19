#include "falcon_tree.hpp"
#include "fft_simd.hpp"
#include <string.h>
#include <wasm_simd128.h>

namespace falcon {

// Compute LDL* decomposition of 2x2 self-adjoint matrix:
//   G = [[g00, g01], [g01*, g11]]
// Outputs:
//   d00 = g00 (unchanged, real/self-adjoint)
//   l10 = g01* / g00
//   d11 = g11 - |g01|^2 / g00  (real/self-adjoint)
static void poly_ldl_fft(
    const double *g00, const double *g01, const double *g11,
    double *l10, double *d11, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        double inv = 1.0 / g00[0];
        l10[0] = g01[0] * inv;
        d11[0] = g11[0] - g01[0] * l10[0];
        return;
    }
    size_t hn = size_t(1) << (logn - 1);
    v128_t zero = wasm_f64x2_splat(0.0);

    if (FALCON_LIKELY(hn >= 2)) {
        for (size_t i = 0; i < hn; i += 2) {
            v128_t g00r = wasm_v128_load(g00 + i);
            v128_t g01r = wasm_v128_load(g01 + i);
            v128_t g01i = wasm_v128_load(g01 + i + hn);
            v128_t g11r = wasm_v128_load(g11 + i);

            // l10 = conj(g01) / g00 = (g01r / g00r) - i * (g01i / g00r)
            v128_t l10r = wasm_f64x2_div(g01r, g00r);
            v128_t l10i = wasm_f64x2_neg(wasm_f64x2_div(g01i, g00r));
            wasm_v128_store(l10 + i,      l10r);
            wasm_v128_store(l10 + i + hn, l10i);

            // d11 = g11 - (g01r*l10r - g01i*l10i) = g11 - (g01r^2 + g01i^2)/g00r
            v128_t mag_div = wasm_f64x2_relaxed_nmadd(g01i, l10i, wasm_f64x2_mul(g01r, l10r));
            v128_t d11r = wasm_f64x2_sub(g11r, mag_div);
            wasm_v128_store(d11 + i,      d11r);
            wasm_v128_store(d11 + i + hn, zero);
        }
    } else {
        double inv = 1.0 / g00[0];
        double lr = g01[0] * inv;
        double li = -g01[1] * inv;
        l10[0] = lr;
        l10[1] = li;
        d11[0] = g11[0] - (g01[0] * lr - g01[1] * li);
        d11[1] = 0.0;
    }
}

// Recursive Fast Fourier Orthogonalization (ffLDL*) building the binary Falcon Tree
static void ffldl_fft_inner(
    double *tree,
    const double *g00, const double *g01, const double *g11,
    int logn, double *tmp) {
    size_t n = size_t(1) << logn;
    if (FALCON_UNLIKELY(logn == 0)) {
        tree[0] = g00[0];
        return;
    }

    size_t hn = n >> 1;
    double *l10 = tree;
    double *d11 = tmp;
    double *d0_l = tmp + n;
    double *d1_l = tmp + n + hn;
    double *next_tmp = tmp + 2 * n;

    // LDL* at current level
    poly_ldl_fft(g00, g01, g11, l10, d11, logn);

    size_t child_sz = ffldl_tree_size(logn - 1);
    double *left_tree = tree + n;
    double *right_tree = left_tree + child_sz;

    // Left child from self-adjoint d00 = g00 -> companion Gram [[d0, d1], [d1*, d0]]
    poly_split_fft(d0_l, d1_l, g00, logn);
    ffldl_fft_inner(left_tree, d0_l, d1_l, d0_l, logn - 1, next_tmp);

    // Right child from self-adjoint d11 -> companion Gram [[d0, d1], [d1*, d0]]
    poly_split_fft(d0_l, d1_l, d11, logn);
    ffldl_fft_inner(right_tree, d0_l, d1_l, d0_l, logn - 1, next_tmp);
}

// Normalize leaves of Falcon LDL* tree: leaf = sigma / sqrt(leaf)
static void ffldl_normalize(double *tree, double sigma, int logn) {
    if (FALCON_UNLIKELY(logn == 0)) {
        tree[0] = sigma / falcon_sqrt(tree[0]);
        return;
    }
    size_t n = size_t(1) << logn;
    size_t child_sz = ffldl_tree_size(logn - 1);
    ffldl_normalize(tree + n, sigma, logn - 1);
    ffldl_normalize(tree + n + child_sz, sigma, logn - 1);
}

void falcon_expand_privkey(SecretKey *sk) {
    fft_init_tables();

    // Basis matrix B = [[g, -f], [G, -F]] in FFT domain
    for (int i = 0; i < N; i++) {
        sk->b00[i] = static_cast<double>(sk->g[i]);
        sk->b01[i] = static_cast<double>(-sk->f[i]);
        sk->b10[i] = static_cast<double>(sk->G[i]);
        sk->b11[i] = static_cast<double>(-sk->F[i]);
    }
    fft(sk->b00, LOGN);
    fft(sk->b01, LOGN);
    fft(sk->b10, LOGN);
    fft(sk->b11, LOGN);

    // Compute Gram matrix G = B * B^*
    //   g00 = b00*b00^* + b01*b01^*
    //   g01 = b00*b10^* + b01*b11^*
    //   g11 = b10*b10^* + b11*b11^*
    double g00[N], g01[N], g11[N], t0[N];

    memcpy(g00, sk->b00, sizeof(g00));
    poly_mulselfadj_fft(g00, LOGN);
    memcpy(t0, sk->b01, sizeof(t0));
    poly_mulselfadj_fft(t0, LOGN);
    poly_add(g00, t0, LOGN);

    memcpy(g01, sk->b00, sizeof(g01));
    poly_muladj_fft(g01, sk->b10, LOGN);
    memcpy(t0, sk->b01, sizeof(t0));
    poly_muladj_fft(t0, sk->b11, LOGN);
    poly_add(g01, t0, LOGN);

    memcpy(g11, sk->b10, sizeof(g11));
    poly_mulselfadj_fft(g11, LOGN);
    memcpy(t0, sk->b11, sizeof(t0));
    poly_mulselfadj_fft(t0, LOGN);
    poly_add(g11, t0, LOGN);

    // Recursive LDL* workspace: sum_{k=0..9} 2 * 2^k < 4 * N
    double tmp[4 * N];
    ffldl_fft_inner(sk->tree, g00, g01, g11, LOGN, tmp);
    ffldl_normalize(sk->tree, SIGMA, LOGN);
}

} // namespace falcon
