#include "polar.h"
#include "glorp_shim.h"
#include "math.h"
#include "string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

/* Build a nonsingular test matrix A = Q_L * D * Q_R^T with prescribed singular value spread */
static void generate_test_matrix(int32_t n, double cond_log10, uint64_t seed, double *A) {
    double *L = (double *)glorp_malloc((size_t)n * n * sizeof(double));
    double *R = (double *)glorp_malloc((size_t)n * n * sizeof(double));
    double *tmp = (double *)glorp_malloc((size_t)n * n * sizeof(double));

    /* Deterministic DCT-like orthogonal basis perturbed by Householder reflections */
    double pi_over_n = 3.14159265358979323846 / (double)n;
    for (int32_t i = 0; i < n; i++) {
        double scale = (i == 0) ? sqrt(1.0 / (double)n) : sqrt(2.0 / (double)n);
        for (int32_t j = 0; j < n; j++) {
            L[(size_t)i * n + j] = scale * cos(pi_over_n * ((double)j + 0.5) * (double)i);
            R[(size_t)j * n + i] = scale * cos(pi_over_n * ((double)j + 0.5) * (double)i);
        }
    }

    /* Apply two random Householder reflections to mix L and R */
    uint64_t rng = seed;
    double *v = (double *)glorp_malloc((size_t)n * sizeof(double));
    for (int32_t h = 0; h < 2; h++) {
        double norm2 = 0.0;
        for (int32_t i = 0; i < n; i++) {
            uint64_t r = glorp_splitmix64(&rng);
            v[i] = ((double)(int64_t)(r >> 11) / (double)(1ULL << 52)) - 1.0;
            norm2 += v[i] * v[i];
        }
        double inv_n2 = 2.0 / norm2;
        double *M = (h == 0) ? L : R;
        for (int32_t j = 0; j < n; j++) {
            double dot = 0.0;
            for (int32_t i = 0; i < n; i++) dot += v[i] * M[(size_t)i * n + j];
            double s = inv_n2 * dot;
            for (int32_t i = 0; i < n; i++) M[(size_t)i * n + j] -= s * v[i];
        }
    }

    /* tmp = L * diag(sigma) */
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = 0; j < n; j++) {
            double t = (double)j / (double)(n - 1);
            double sigma = pow(10.0, -cond_log10 * t);
            tmp[(size_t)i * n + j] = L[(size_t)i * n + j] * sigma;
        }
    }
    /* A = tmp * R^T */
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = 0; j < n; j++) {
            double acc = 0.0;
            for (int32_t k = 0; k < n; k++) {
                acc += tmp[(size_t)i * n + k] * R[(size_t)j * n + k];
            }
            A[(size_t)i * n + j] = acc;
        }
    }

    glorp_free(v);
    glorp_free(tmp);
    glorp_free(R);
    glorp_free(L);
}

/* Tail-recursive scaled Newton -> Newton-Schulz polar iteration */
__attribute__((noinline))
static int32_t polar_iterate_tail(PolarWorkspace *ws, int32_t iter, int32_t max_iters, int32_t ns_mode) {
    if (iter >= max_iters) return iter;
    int32_t n = ws->n;
    size_t nn = (size_t)n * (size_t)n;

    if (!ns_mode) {
        if (mat_invert_transpose(n, ws->X, ws->X_invT, ws->LU, ws->piv) != 0) {
            return iter;
        }
        double n1 = 0.0, ninf = 0.0, i1 = 0.0, iinf = 0.0;
        mat_norms_1_inf(n, ws->X, &n1, &ninf);
        mat_norms_1_inf(n, ws->X_invT, &i1, &iinf);
        double gamma = sqrt(sqrt((i1 * iinf) / (n1 * ninf + 1e-30)));
        double a = 0.5 * gamma;
        double b = 0.5 / gamma;

        v128_t va = wasm_f64x2_splat(a);
        v128_t vb = wasm_f64x2_splat(b);
        size_t idx = 0;
        for (; idx + 2 <= nn; idx += 2) {
            v128_t vx = wasm_v128_load(ws->X + idx);
            v128_t vi = wasm_v128_load(ws->X_invT + idx);
            v128_t vnext = wasm_f64x2_relaxed_madd(va, vx, wasm_f64x2_mul(vb, vi));
            wasm_v128_store(ws->T + idx, vnext);
        }
        for (; idx < nn; idx++) {
            ws->T[idx] = a * ws->X[idx] + b * ws->X_invT[idx];
        }
    } else {
        /* Newton-Schulz quadratic step: X_{k+1} = 0.5 * X_k * (3I - X_k^T X_k) */
        mat_mul_tn(n, ws->X, ws->X, ws->G);
        for (int32_t i = 0; i < n; i++) {
            for (int32_t j = 0; j < n; j++) {
                double val = -0.5 * ws->G[(size_t)i * n + j];
                if (i == j) val += 1.5;
                ws->G[(size_t)i * n + j] = val;
            }
        }
        mat_mul(n, ws->X, ws->G, ws->T);
    }

    double diff = mat_frob_diff(n, ws->T, ws->X);
    double xnorm = mat_frob_norm(n, ws->T);
    double rel_diff = diff / (xnorm + 1e-30);
    ws->frob_hist[ws->hist_len++] = rel_diff;

    memcpy(ws->X, ws->T, nn * sizeof(double));
    if (rel_diff < 1e-12) {
        return iter + 1;
    }
    int32_t next_ns = ns_mode || (rel_diff < 2e-2);

    __attribute__((musttail))
    return polar_iterate_tail(ws, iter + 1, max_iters, next_ns);
}

static uint64_t run_polar_case(int32_t n, double cond_log10, uint64_t seed) {
    size_t nn = (size_t)n * (size_t)n;
    double *A = (double *)glorp_malloc(nn * sizeof(double));
    double *H = (double *)glorp_malloc(nn * sizeof(double));
    double *UH = (double *)glorp_malloc(nn * sizeof(double));
    generate_test_matrix(n, cond_log10, seed, A);

    int32_t max_iters = 24;
    PolarWorkspace *ws = polar_workspace_create(n, max_iters);
    memcpy(ws->X, A, nn * sizeof(double));

    int32_t iters = polar_iterate_tail(ws, 0, max_iters, 0);

    /* Symmetric PSD polar factor: H = 0.5 * (U^T A + A^T U) */
    mat_mul_tn(n, ws->X, A, H);
    mat_symmetrize(n, H);

    /* Verify reconstruction error ||A - U*H||_F and orthogonality ||U^T U - I||_F */
    mat_mul(n, ws->X, H, UH);
    double recon_err = mat_frob_diff(n, A, UH) / (mat_frob_norm(n, A) + 1e-30);

    mat_mul_tn(n, ws->X, ws->X, ws->G);
    for (int32_t i = 0; i < n; i++) ws->G[(size_t)i * n + i] -= 1.0;
    double ortho_err = mat_frob_norm(n, ws->G);

    size_t qlen = nn * 2u + 4u;
    uint64_t *qbuf = (uint64_t *)glorp_malloc(qlen * sizeof(uint64_t));
    for (size_t i = 0; i < nn; i++) {
        qbuf[i] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(ws->X[i] * 1e6);
        qbuf[nn + i] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(H[i] * 1e6);
    }
    qbuf[nn * 2u] = (uint64_t)(uint32_t)iters;
    qbuf[nn * 2u + 1u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(recon_err * 1e9);
    qbuf[nn * 2u + 2u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(ortho_err * 1e9);
    qbuf[nn * 2u + 3u] = (uint64_t)(int64_t)__builtin_wasm_trunc_saturate_s_i32_f64(ws->frob_hist[ws->hist_len - 1] * 1e9);

    return XXH64(qbuf, qlen * sizeof(uint64_t), seed ^ (uint64_t)(uint32_t)n);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h1 = run_polar_case(32, 2.5, 0x123456789abcdef0ULL);
    uint64_t h2 = run_polar_case(40, 4.0, 0x0fedcba987654321ULL);
    uint64_t h3 = run_polar_case(24, 6.0, 0x55aa55aa33cc33ccULL);
    uint64_t out[3] = { h1, h2, h3 };
    return XXH64(out, sizeof(out), 0xcafebabe1337ULL);
}
