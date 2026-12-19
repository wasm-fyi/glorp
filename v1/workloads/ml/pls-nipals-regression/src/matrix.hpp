#pragma once
#include "glorp_shim.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

namespace pls {

struct Matrix {
    uint32_t rows = 0;
    uint32_t cols = 0;
    double *data = nullptr;

    static Matrix create(uint32_t r, uint32_t c) {
        Matrix m;
        m.rows = r;
        m.cols = c;
        m.data = static_cast<double *>(glorp_calloc(static_cast<size_t>(r) * c, sizeof(double)));
        return m;
    }

    void release() {
        if (data) {
            glorp_free(data);
            data = nullptr;
        }
        rows = cols = 0;
    }

    inline double &operator()(uint32_t r, uint32_t c) { return data[r * cols + c]; }
    inline double operator()(uint32_t r, uint32_t c) const { return data[r * cols + c]; }

    void copy_from(const Matrix &src) {
        size_t n = static_cast<size_t>(rows) * cols;
        for (size_t i = 0; i < n; i++) data[i] = src.data[i];
    }
};

inline double dot(const double *a, const double *b, uint32_t n) {
    double s = 0.0;
    for (uint32_t i = 0; i < n; i++) s += a[i] * b[i];
    return s;
}

inline double norm2(const double *a, uint32_t n) {
    return sqrt(dot(a, a, n));
}

inline void standardize_fit_transform(Matrix &m, double *mean_out, double *std_out) {
    for (uint32_t c = 0; c < m.cols; c++) {
        double sum = 0.0;
        for (uint32_t r = 0; r < m.rows; r++) sum += m(r, c);
        double mu = sum / static_cast<double>(m.rows);
        mean_out[c] = mu;

        double var = 0.0;
        for (uint32_t r = 0; r < m.rows; r++) {
            double d = m(r, c) - mu;
            var += d * d;
        }
        double sd = sqrt(var / static_cast<double>(m.rows > 1 ? m.rows - 1 : 1));
        if (sd < 1e-12) sd = 1.0;
        std_out[c] = sd;

        double inv_sd = 1.0 / sd;
        for (uint32_t r = 0; r < m.rows; r++) {
            m(r, c) = (m(r, c) - mu) * inv_sd;
        }
    }
}

} // namespace pls
