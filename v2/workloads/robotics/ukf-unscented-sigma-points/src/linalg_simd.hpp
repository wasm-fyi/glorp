#ifndef GLORP_UKF_LINALG_HPP
#define GLORP_UKF_LINALG_HPP

#include <wasm_simd128.h>
#include <math.h>
#include <stdint.h>
#include <stddef.h>

inline double wrap_angle(double a) {
    while (a > M_PI) a -= 2.0 * M_PI;
    while (a < -M_PI) a += 2.0 * M_PI;
    return a;
}

template <int N>
struct Vec {
    double data[N];

    void zero() {
        for (int i = 0; i < N; i++) data[i] = 0.0;
    }
    double &operator[](int i) { return data[i]; }
    double operator[](int i) const { return data[i]; }
};

template <int R, int C>
struct Mat {
    double data[R * C];

    void zero() {
        for (int i = 0; i < R * C; i++) data[i] = 0.0;
    }
    void set_identity(double scale = 1.0) {
        zero();
        int m = R < C ? R : C;
        for (int i = 0; i < m; i++) data[i * C + i] = scale;
    }
    double &operator()(int r, int c) { return data[r * C + c]; }
    double operator()(int r, int c) const { return data[r * C + c]; }
};

// SIMD128 f64x2 rank-1 symmetric/general outer-product update: A += w * (u * v^T)
template <int R, int C>
inline void add_outer_simd(Mat<R, C> &A, double w, const Vec<R> &u, const Vec<C> &v) {
    v128_t vw = wasm_f64x2_splat(w);
    for (int r = 0; r < R; r++) {
        v128_t vu = wasm_f64x2_mul(vw, wasm_f64x2_splat(u[r]));
        double *row = &A.data[r * C];
        int c = 0;
        for (; c + 1 < C; c += 2) {
            v128_t vv = wasm_v128_load(&v.data[c]);
            v128_t va = wasm_v128_load(&row[c]);
            wasm_v128_store(&row[c], wasm_f64x2_add(va, wasm_f64x2_mul(vu, vv)));
        }
        for (; c < C; c++) {
            row[c] += (w * u[r]) * v[c];
        }
    }
}

// Lower-triangular Cholesky decomposition A = L * L^T with adaptive jitter fallback
template <int N>
inline bool cholesky_decomp(const Mat<N, N> &A, Mat<N, N> &L) {
    double jitter = 0.0;
    for (int attempt = 0; attempt < 5; attempt++) {
        L.zero();
        bool ok = true;
        for (int i = 0; i < N && ok; i++) {
            for (int j = 0; j <= i; j++) {
                double sum = A(i, j);
                if (i == j) sum += jitter;
                int k = 0;
                v128_t acc = wasm_f64x2_splat(0.0);
                for (; k + 1 < j; k += 2) {
                    v128_t li = wasm_v128_load(&L.data[i * N + k]);
                    v128_t lj = wasm_v128_load(&L.data[j * N + k]);
                    acc = wasm_f64x2_add(acc, wasm_f64x2_mul(li, lj));
                }
                sum -= wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
                for (; k < j; k++) {
                    sum -= L(i, k) * L(j, k);
                }
                if (i == j) {
                    if (sum <= 1e-12) {
                        ok = false;
                        break;
                    }
                    L(i, j) = sqrt(sum);
                } else {
                    L(i, j) = sum / L(j, j);
                }
            }
        }
        if (ok) return true;
        jitter = (jitter == 0.0) ? 1e-9 : (jitter * 100.0);
    }
    return false;
}

// Solve S * X^T = P_xz^T -> X = P_xz * S^{-1} using Cholesky L of symmetric SPD S (MxM)
template <int N, int M>
inline bool solve_kalman_gain(const Mat<N, M> &P_xz, const Mat<M, M> &S, Mat<N, M> &K) {
    Mat<M, M> L;
    if (!cholesky_decomp(S, L)) return false;

    for (int row = 0; row < N; row++) {
        double y[M];
        for (int i = 0; i < M; i++) {
            double s = P_xz(row, i);
            for (int k = 0; k < i; k++) s -= L(i, k) * y[k];
            y[i] = s / L(i, i);
        }
        for (int i = M - 1; i >= 0; i--) {
            double s = y[i];
            for (int k = i + 1; k < M; k++) s -= L(k, i) * K(row, k);
            K(row, i) = s / L(i, i);
        }
    }
    return true;
}

#endif // GLORP_UKF_LINALG_HPP
