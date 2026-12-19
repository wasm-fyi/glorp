#ifndef FALCON_FFT_SIMD_HPP
#define FALCON_FFT_SIMD_HPP

#include <stddef.h>
#include <stdint.h>

namespace falcon {

// Initialize deterministic IEEE-754 bit-reversed 1024th roots of unity table
void fft_init_tables();

// Forward & inverse negacyclic complex FFT over R[x]/(x^n + 1), n = 2^logn.
// Split representation: f[0..n/2-1] holds real parts, f[n/2..n-1] holds imag parts.
// Accelerated with Wasm 3.0 relaxed-simd f64x2.relaxed_madd / f64x2.relaxed_nmadd.
void fft(double *f, int logn);
void ifft(double *f, int logn);

// Pointwise arithmetic in FFT representation
void poly_add(double *a, const double *b, int logn);
void poly_sub(double *a, const double *b, int logn);
void poly_neg(double *a, int logn);
void poly_adj_fft(double *a, int logn);
void poly_mul_fft(double *a, const double *b, int logn);
void poly_muladj_fft(double *a, const double *b, int logn);
void poly_mulselfadj_fft(double *a, int logn);
void poly_mulconst(double *a, double x, int logn);
void poly_div_autoadj_fft(double *a, const double *b, int logn);
void poly_invnorm2_fft(double *d, const double *a, const double *b, int logn);
void poly_add_muladj_fft(double *d, const double *F, const double *G,
                         const double *f, const double *g, int logn);

// Split / Merge operators for Falcon's recursive tower Q[x]/(x^n+1) <-> Q[x]/(x^(n/2)+1)^2
void poly_split_fft(double *f0, double *f1, const double *f, int logn);
void poly_merge_fft(double *f, const double *f0, const double *f1, int logn);

// Deterministic sqrt and rounding helpers (zero libm ambiguity)
double falcon_sqrt(double x);
int64_t falcon_rint(double x);

} // namespace falcon

#endif // FALCON_FFT_SIMD_HPP
