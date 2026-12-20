#ifndef GLORP_SCHUR_MATRIX_HPP
#define GLORP_SCHUR_MATRIX_HPP

#include "glorp_shim.h"
#include <stdint.h>
#include <stddef.h>
#include <math.h>

namespace schur {

inline constexpr double kEps = 2.2204460492503131e-16; /* 2^-52 */
inline constexpr double kSafeMin = 2.2250738585072014e-308;

inline double dabs(double x) { return x < 0.0 ? -x : x; }
inline double dmax(double a, double b) { return a > b ? a : b; }
inline double dmin(double a, double b) { return a < b ? a : b; }
inline double dsign(double a, double b) { return b >= 0.0 ? dabs(a) : -dabs(a); }

inline double hypot_safe(double a, double b) {
    double aa = dabs(a);
    double bb = dabs(b);
    if (aa < bb) {
        double t = aa; aa = bb; bb = t;
    }
    if (aa == 0.0) return 0.0;
    double r = bb / aa;
    return aa * sqrt(1.0 + r * r);
}

inline void givens_rot(double f, double g, double& cs, double& sn, double& r) {
    if (g == 0.0) {
        cs = 1.0;
        sn = 0.0;
        r = f;
    } else if (f == 0.0) {
        cs = 0.0;
        sn = (g >= 0.0) ? 1.0 : -1.0;
        r = dabs(g);
    } else {
        double rr = hypot_safe(f, g);
        if (f < 0.0) rr = -rr;
        cs = f / rr;
        sn = g / rr;
        r = rr;
    }
}

struct DenseMatrix {
    int n = 0;
    double* data = nullptr;

    DenseMatrix() = default;
    explicit DenseMatrix(int dim) : n(dim) {
        data = static_cast<double*>(glorp_calloc(static_cast<size_t>(dim) * static_cast<size_t>(dim), sizeof(double)));
    }
    ~DenseMatrix() {
        if (data) glorp_free(data);
    }
    DenseMatrix(const DenseMatrix& o) : n(o.n) {
        size_t cnt = static_cast<size_t>(n) * static_cast<size_t>(n);
        data = static_cast<double*>(glorp_malloc(cnt * sizeof(double)));
        for (size_t i = 0; i < cnt; ++i) data[i] = o.data[i];
    }
    DenseMatrix& operator=(const DenseMatrix& o) {
        if (this == &o) return *this;
        if (data) glorp_free(data);
        n = o.n;
        size_t cnt = static_cast<size_t>(n) * static_cast<size_t>(n);
        data = static_cast<double*>(glorp_malloc(cnt * sizeof(double)));
        for (size_t i = 0; i < cnt; ++i) data[i] = o.data[i];
        return *this;
    }
    DenseMatrix(DenseMatrix&& o) noexcept : n(o.n), data(o.data) {
        o.n = 0;
        o.data = nullptr;
    }
    DenseMatrix& operator=(DenseMatrix&& o) noexcept {
        if (this == &o) return *this;
        if (data) glorp_free(data);
        n = o.n;
        data = o.data;
        o.n = 0;
        o.data = nullptr;
        return *this;
    }

    inline double& operator()(int r, int c) { return data[r * n + c]; }
    inline double operator()(int r, int c) const { return data[r * n + c]; }

    static DenseMatrix identity(int dim) {
        DenseMatrix I(dim);
        for (int i = 0; i < dim; ++i) I(i, i) = 1.0;
        return I;
    }

    double frob_norm() const {
        double scale = 0.0;
        double ssq = 1.0;
        size_t cnt = static_cast<size_t>(n) * static_cast<size_t>(n);
        for (size_t i = 0; i < cnt; ++i) {
            double v = dabs(data[i]);
            if (v != 0.0) {
                if (scale < v) {
                    double r = scale / v;
                    ssq = 1.0 + ssq * r * r;
                    scale = v;
                } else {
                    double r = v / scale;
                    ssq += r * r;
                }
            }
        }
        return scale * sqrt(ssq);
    }

    double trace() const {
        double s = 0.0;
        for (int i = 0; i < n; ++i) s += (*this)(i, i);
        return s;
    }
};

inline DenseMatrix matmul(const DenseMatrix& A, const DenseMatrix& B) {
    int n = A.n;
    DenseMatrix C(n);
    for (int i = 0; i < n; ++i) {
        for (int k = 0; k < n; ++k) {
            double aik = A(i, k);
            if (aik == 0.0) continue;
            const double* brow = B.data + k * n;
            double* crow = C.data + i * n;
            for (int j = 0; j < n; ++j) {
                crow[j] += aik * brow[j];
            }
        }
    }
    return C;
}

inline DenseMatrix matmul_a_bt(const DenseMatrix& A, const DenseMatrix& B) {
    int n = A.n;
    DenseMatrix C(n);
    for (int i = 0; i < n; ++i) {
        const double* arow = A.data + i * n;
        for (int j = 0; j < n; ++j) {
            const double* brow = B.data + j * n;
            double sum = 0.0;
            for (int k = 0; k < n; ++k) sum += arow[k] * brow[k];
            C(i, j) = sum;
        }
    }
    return C;
}

inline DenseMatrix matmul_at_b(const DenseMatrix& A, const DenseMatrix& B) {
    int n = A.n;
    DenseMatrix C(n);
    for (int k = 0; k < n; ++k) {
        const double* arow = A.data + k * n;
        const double* brow = B.data + k * n;
        for (int i = 0; i < n; ++i) {
            double aki = arow[i];
            if (aki == 0.0) continue;
            double* crow = C.data + i * n;
            for (int j = 0; j < n; ++j) {
                crow[j] += aki * brow[j];
            }
        }
    }
    return C;
}

/* Compute ||A - Z * T * Z^T||_F / max(||A||_F, eps) */
inline double schur_residual(const DenseMatrix& A, const DenseMatrix& Z, const DenseMatrix& T) {
    DenseMatrix ZT = matmul(Z, T);
    DenseMatrix rec = matmul_a_bt(ZT, Z);
    int n = A.n;
    double err2 = 0.0;
    for (int i = 0; i < n * n; ++i) {
        double d = A.data[i] - rec.data[i];
        err2 += d * d;
    }
    double na = A.frob_norm();
    return sqrt(err2) / dmax(na, kEps);
}

/* Compute ||Z^T * Z - I||_F */
inline double orthogonality_residual(const DenseMatrix& Z) {
    DenseMatrix G = matmul_at_b(Z, Z);
    int n = Z.n;
    double err2 = 0.0;
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < n; ++j) {
            double d = G(i, j) - (i == j ? 1.0 : 0.0);
            err2 += d * d;
        }
    }
    return sqrt(err2);
}

/* Canonicalize -0.0 to +0.0 and hash IEEE-754 double bits */
inline uint64_t hash_f64_canonical(uint64_t h, double v) {
    if (v == 0.0) v = 0.0; /* eliminates -0.0 */
    union { double d; uint64_t u; } conv;
    conv.d = v;
    return glorp_fnv1a64_u64(h, conv.u);
}

/* Hash rounded/quantized f64 for tolerance-robust invariant verification */
inline uint64_t hash_f64_quant(uint64_t h, double v, double scale) {
    double q = floor(v * scale + 0.5);
    int64_t qi = static_cast<int64_t>(q);
    return glorp_fnv1a64_u64(h, static_cast<uint64_t>(qi));
}

} /* namespace schur */

#endif /* GLORP_SCHUR_MATRIX_HPP */
