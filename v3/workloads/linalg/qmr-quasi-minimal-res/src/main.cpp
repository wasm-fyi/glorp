#include "qmr.hpp"
#include "glorp_shim.h"
#include "math.h"
#include "blake3.h"

static void build_rhs(int32_t n, uint64_t seed, int32_t is_complex, Cplx *b) {
    uint64_t rng = seed;
    for (int32_t i = 0; i < n; i++) {
        double r = ((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0;
        double im = is_complex
            ? (((double)(int64_t)(glorp_splitmix64(&rng) >> 12) / (double)(1ULL << 51)) - 1.0)
            : 0.0;
        b[i] = {r + 0.5 * sin((double)(i + 1) * 0.11), im};
    }
}

static void digest_qmr_result(blake3_hasher *h, const CsrCplx &A, const QmrResult &res) {
    int32_t n = A.n;
    uint64_t meta[3] = {
        (uint64_t)(uint32_t)res.iters,
        (uint64_t)(uint32_t)res.lookahead_count,
        res.givens_digest
    };
    blake3_hasher_update(h, meta, sizeof(meta));

    uint64_t qres = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(res.rel_residual * 1e9);
    blake3_hasher_update(h, &qres, sizeof(qres));

    uint64_t *qvec = (uint64_t *)glorp_malloc((size_t)n * 2u * sizeof(uint64_t));
    for (int32_t i = 0; i < n; i++) {
        qvec[(size_t)i * 2u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(res.x[i].re * 1e6);
        qvec[(size_t)i * 2u + 1u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(res.x[i].im * 1e6);
    }
    blake3_hasher_update(h, qvec, (size_t)n * 2u * sizeof(uint64_t));
    glorp_free(qvec);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    qmr_aux_reset();

    blake3_hasher hasher;
    blake3_hasher_init(&hasher);

    /* Case 1: Real nonsymmetric 24x24 convection-diffusion system (N=576) */
    {
        CsrCplx A = build_convection_diffusion_csr(24, 24, 22.0);
        CsrCplx AT = build_transpose_csr(A);
        Cplx *b = (Cplx *)glorp_malloc((size_t)A.n * sizeof(Cplx));
        build_rhs(A.n, 0x243f6a8885a308d3ULL, 0, b);
        QmrResult res = solve_qmr_lookahead(A, AT, b, 180, 1e-9, 0u);
        digest_qmr_result(&hasher, A, res);
    }

    /* Case 2: Complex nonsymmetric 16x16 damped Helmholtz system (N=256) */
    {
        CsrCplx A = build_complex_helmholtz_csr(16, 16, 11.5, 0.35);
        CsrCplx AT = build_transpose_csr(A);
        Cplx *b = (Cplx *)glorp_malloc((size_t)A.n * sizeof(Cplx));
        build_rhs(A.n, 0x13198a2e03707344ULL, 1, b);
        QmrResult res = solve_qmr_lookahead(A, AT, b, 160, 1e-9, 32768u);
        digest_qmr_result(&hasher, A, res);
    }

    /* Case 3: Skew-coupled look-ahead breakdown stress system (N=192) */
    {
        CsrCplx A = build_lookahead_stress_csr(192);
        CsrCplx AT = build_transpose_csr(A);
        Cplx *b = (Cplx *)glorp_malloc((size_t)A.n * sizeof(Cplx));
        build_rhs(A.n, 0xa4093822299f31d0ULL, 1, b);
        QmrResult res = solve_qmr_lookahead(A, AT, b, 160, 1e-9, 65536u);
        digest_qmr_result(&hasher, A, res);
    }

    uint8_t digest[BLAKE3_OUT_LEN];
    blake3_hasher_finalize(&hasher, digest, BLAKE3_OUT_LEN);

    uint64_t out = 0;
    for (int i = 0; i < 8; i++) {
        out |= ((uint64_t)digest[i]) << (i * 8);
    }
    return out;
}
