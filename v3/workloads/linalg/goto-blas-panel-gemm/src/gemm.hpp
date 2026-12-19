#ifndef GOTOBLAS_GEMM_HPP
#define GOTOBLAS_GEMM_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp_blas {

// Cache-blocking & register-blocking parameters (GotoBLAS / BLIS style)
inline constexpr size_t MC = 64;
inline constexpr size_t KC = 64;
inline constexpr size_t NC = 64;
inline constexpr size_t MR = 4;
inline constexpr size_t NR = 4;

void pack_panel_a_f64(size_t m, size_t k, const double *A, size_t lda, double *pack_a);
void pack_panel_b_f64(size_t k, size_t n, const double *B, size_t ldb, double *pack_b);

void pack_panel_a_f32(size_t m, size_t k, const float *A, size_t lda, float *pack_a);
void pack_panel_b_f32(size_t k, size_t n, const float *B, size_t ldb, float *pack_b);

void microkernel_4x4_f64_relaxed(
    size_t kc,
    double alpha,
    const double *__restrict__ a_panel,
    const double *__restrict__ b_panel,
    double *__restrict__ C,
    size_t ldc,
    size_t mr_eff,
    size_t nr_eff
);

void microkernel_4x4_f32_relaxed(
    size_t kc,
    float alpha,
    const float *__restrict__ a_panel,
    const float *__restrict__ b_panel,
    float *__restrict__ C,
    size_t ldc,
    size_t mr_eff,
    size_t nr_eff
);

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
);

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
);

} // namespace glorp_blas

#endif // GOTOBLAS_GEMM_HPP
