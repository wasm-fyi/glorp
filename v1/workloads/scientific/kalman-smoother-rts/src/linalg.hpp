#ifndef RTS_LINALG_HPP
#define RTS_LINALG_HPP

#include <math.h>
#include <stddef.h>

template <int R, int C>
struct Mat {
    double d[R * C];

    static Mat zero() {
        Mat m;
        for (int i = 0; i < R * C; ++i) m.d[i] = 0.0;
        return m;
    }

    static Mat eye() {
        Mat m = zero();
        int n = R < C ? R : C;
        for (int i = 0; i < n; ++i) m.d[i * C + i] = 1.0;
        return m;
    }

    double &operator()(int r, int c) { return d[r * C + c]; }
    double operator()(int r, int c) const { return d[r * C + c]; }

    Mat operator+(const Mat &o) const {
        Mat out;
        for (int i = 0; i < R * C; ++i) out.d[i] = d[i] + o.d[i];
        return out;
    }

    Mat operator-(const Mat &o) const {
        Mat out;
        for (int i = 0; i < R * C; ++i) out.d[i] = d[i] - o.d[i];
        return out;
    }

    Mat<C, R> transpose() const {
        Mat<C, R> out;
        for (int r = 0; r < R; ++r)
            for (int c = 0; c < C; ++c)
                out(c, r) = (*this)(r, c);
        return out;
    }

    double trace() const {
        double tr = 0.0;
        int n = R < C ? R : C;
        for (int i = 0; i < n; ++i) tr += (*this)(i, i);
        return tr;
    }

    void symmetrize() {
        if constexpr (R == C) {
            for (int r = 0; r < R; ++r) {
                for (int c = r + 1; c < C; ++c) {
                    double v = 0.5 * ((*this)(r, c) + (*this)(c, r));
                    (*this)(r, c) = v;
                    (*this)(c, r) = v;
                }
            }
        }
    }
};

template <int R, int K, int C>
inline Mat<R, C> matmul(const Mat<R, K> &a, const Mat<K, C> &b) {
    Mat<R, C> out;
    for (int r = 0; r < R; ++r) {
        for (int c = 0; c < C; ++c) {
            double s = 0.0;
            for (int k = 0; k < K; ++k) s += a(r, k) * b(k, c);
            out(r, c) = s;
        }
    }
    return out;
}

template <int N>
inline bool cholesky_factor(const Mat<N, N> &a, Mat<N, N> &l_out, double *log_det = nullptr) {
    l_out = Mat<N, N>::zero();
    double ld = 0.0;
    for (int i = 0; i < N; ++i) {
        for (int j = 0; j <= i; ++j) {
            double sum = a(i, j);
            for (int k = 0; k < j; ++k) sum -= l_out(i, k) * l_out(j, k);
            if (i == j) {
                if (sum <= 1e-14) return false;
                double diag = sqrt(sum);
                l_out(i, j) = diag;
                ld += 2.0 * log(diag);
            } else {
                l_out(i, j) = sum / l_out(j, j);
            }
        }
    }
    if (log_det) *log_det = ld;
    return true;
}

/* Solve L * L^T * X = B for X where B is N x M */
template <int N, int M>
inline Mat<N, M> cholesky_solve_mat(const Mat<N, N> &l, const Mat<N, M> &b) {
    Mat<N, M> y;
    for (int c = 0; c < M; ++c) {
        for (int i = 0; i < N; ++i) {
            double s = b(i, c);
            for (int k = 0; k < i; ++k) s -= l(i, k) * y(k, c);
            y(i, c) = s / l(i, i);
        }
    }
    Mat<N, M> x;
    for (int c = 0; c < M; ++c) {
        for (int i = N - 1; i >= 0; --i) {
            double s = y(i, c);
            for (int k = i + 1; k < N; ++k) s -= l(k, i) * x(k, c);
            x(i, c) = s / l(i, i);
        }
    }
    return x;
}

#endif
