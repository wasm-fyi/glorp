#ifndef CAUCHY_GKO_HPP
#define CAUCHY_GKO_HPP

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

namespace glorp_cauchy {

template <typename T>
struct Array {
    T *ptr = nullptr;
    size_t len = 0;

    Array() = default;
    explicit Array(size_t n) { alloc(n); }
    ~Array() { reset(); }

    Array(const Array &) = delete;
    Array &operator=(const Array &) = delete;
    Array(Array &&o) noexcept : ptr(o.ptr), len(o.len) {
        o.ptr = nullptr;
        o.len = 0;
    }
    Array &operator=(Array &&o) noexcept {
        if (this != &o) {
            reset();
            ptr = o.ptr;
            len = o.len;
            o.ptr = nullptr;
            o.len = 0;
        }
        return *this;
    }

    void reset() {
        if (ptr) {
            glorp_free(ptr);
            ptr = nullptr;
        }
        len = 0;
    }
    void alloc(size_t n) {
        reset();
        if (n > 0) {
            ptr = static_cast<T *>(glorp_calloc(n, sizeof(T)));
            len = n;
        }
    }
    T &operator[](size_t i) { return ptr[i]; }
    const T &operator[](size_t i) const { return ptr[i]; }
    T *data() { return ptr; }
    const T *data() const { return ptr; }
};

// Cauchy-like matrix satisfying D_x C - C D_y = G * B^T
// C_ij = (sum_{r=0..alpha-1} G[r*n + i] * B[r*n + j]) / (x[i] - y[j])
struct CauchySystem {
    int32_t n = 0;
    int32_t alpha = 0;
    Array<double> x;
    Array<double> y;
    Array<double> G; // alpha x n (row r is length n)
    Array<double> B; // alpha x n (row r is length n)
};

struct CauchyLU {
    int32_t n = 0;
    Array<int32_t> perm;
    Array<double> L; // n x n row-major (unit lower triangular)
    Array<double> U; // n x n row-major (upper triangular)
    double pivot_growth = 1.0;
    bool ok = false;
};

void build_interleaved_cauchy(CauchySystem &sys, int32_t n);
void build_displacement_cauchy_like(CauchySystem &sys, int32_t n, int32_t alpha);
void gko_factor_lu(const CauchySystem &sys, CauchyLU &lu);
void gko_solve(const CauchyLU &lu, const double *b, double *z);
double verify_cauchy_residual(const CauchySystem &sys, const double *z, const double *b);

} // namespace glorp_cauchy

#endif // CAUCHY_GKO_HPP
