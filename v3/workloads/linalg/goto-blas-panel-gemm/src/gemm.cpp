#include "gemm.hpp"
#include "glorp_shim.h"

namespace glorp_blas {

void gotoblas_dgemm(
    size_t M,
    size_t N,
    size_t K,
    double alpha,
    const double *A,
    size_t lda,
    const double *B,
    size_t ldb,
    double beta,
    double *C,
    size_t ldc
) {
    for (size_t i = 0; i < M; i++) {
        for (size_t j = 0; j < N; j++) {
            C[i * ldc + j] = (beta == 0.0) ? 0.0 : (beta * C[i * ldc + j]);
        }
    }

    double *pack_a = (double *)glorp_malloc((MC + MR) * KC * sizeof(double));
    double *pack_b = (double *)glorp_malloc(KC * (NC + NR) * sizeof(double));

    for (size_t jc = 0; jc < N; jc += NC) {
        const size_t nc = (jc + NC <= N) ? NC : (N - jc);
        for (size_t pc = 0; pc < K; pc += KC) {
            const size_t kc = (pc + KC <= K) ? KC : (K - pc);
            pack_panel_b_f64(kc, nc, B + pc * ldb + jc, ldb, pack_b);

            for (size_t ic = 0; ic < M; ic += MC) {
                const size_t mc = (ic + MC <= M) ? MC : (M - ic);
                pack_panel_a_f64(mc, kc, A + ic * lda + pc, lda, pack_a);

                for (size_t jr = 0; jr < nc; jr += NR) {
                    const size_t nr_eff = (jr + NR <= nc) ? NR : (nc - jr);
                    const double *bp = pack_b + (jr / NR) * (kc * NR);
                    for (size_t ir = 0; ir < mc; ir += MR) {
                        const size_t mr_eff = (ir + MR <= mc) ? MR : (mc - ir);
                        const double *ap = pack_a + (ir / MR) * (kc * MR);
                        microkernel_4x4_f64_relaxed(
                            kc, alpha, ap, bp,
                            C + (ic + ir) * ldc + (jc + jr),
                            ldc, mr_eff, nr_eff
                        );
                    }
                }
            }
        }
    }

    glorp_free(pack_b);
    glorp_free(pack_a);
}

void gotoblas_sgemm(
    size_t M,
    size_t N,
    size_t K,
    float alpha,
    const float *A,
    size_t lda,
    const float *B,
    size_t ldb,
    float beta,
    float *C,
    size_t ldc
) {
    for (size_t i = 0; i < M; i++) {
        for (size_t j = 0; j < N; j++) {
            C[i * ldc + j] = (beta == 0.0f) ? 0.0f : (beta * C[i * ldc + j]);
        }
    }

    float *pack_a = (float *)glorp_malloc((MC + MR) * KC * sizeof(float));
    float *pack_b = (float *)glorp_malloc(KC * (NC + NR) * sizeof(float));

    for (size_t jc = 0; jc < N; jc += NC) {
        const size_t nc = (jc + NC <= N) ? NC : (N - jc);
        for (size_t pc = 0; pc < K; pc += KC) {
            const size_t kc = (pc + KC <= K) ? KC : (K - pc);
            pack_panel_b_f32(kc, nc, B + pc * ldb + jc, ldb, pack_b);

            for (size_t ic = 0; ic < M; ic += MC) {
                const size_t mc = (ic + MC <= M) ? MC : (M - ic);
                pack_panel_a_f32(mc, kc, A + ic * lda + pc, lda, pack_a);

                for (size_t jr = 0; jr < nc; jr += NR) {
                    const size_t nr_eff = (jr + NR <= nc) ? NR : (nc - jr);
                    const float *bp = pack_b + (jr / NR) * (kc * NR);
                    for (size_t ir = 0; ir < mc; ir += MR) {
                        const size_t mr_eff = (ir + MR <= mc) ? MR : (mc - ir);
                        const float *ap = pack_a + (ir / MR) * (kc * MR);
                        microkernel_4x4_f32_relaxed(
                            kc, alpha, ap, bp,
                            C + (ic + ir) * ldc + (jc + jr),
                            ldc, mr_eff, nr_eff
                        );
                    }
                }
            }
        }
    }

    glorp_free(pack_b);
    glorp_free(pack_a);
}

} // namespace glorp_blas
