#ifndef NYSTROM_MATRIX_HPP
#define NYSTROM_MATRIX_HPP

#include "glorp_shim.h"
#include <math.h>
#include <stddef.h>
#include <stdint.h>

namespace nystrom {

struct DenseMatrix {
    size_t rows = 0;
    size_t cols = 0;
    double* data = nullptr;

    DenseMatrix() = default;
    DenseMatrix(size_t r, size_t c)
        : rows(r), cols(c), data(static_cast<double*>(glorp_calloc(r * c, sizeof(double)))) {}

    DenseMatrix(const DenseMatrix& other)
        : rows(other.rows), cols(other.cols), data(static_cast<double*>(glorp_malloc(other.rows * other.cols * sizeof(double)))) {
        for (size_t i = 0; i < rows * cols; ++i) data[i] = other.data[i];
    }

    DenseMatrix(DenseMatrix&& other) noexcept : rows(other.rows), cols(other.cols), data(other.data) {
        other.rows = 0;
        other.cols = 0;
        other.data = nullptr;
    }

    DenseMatrix& operator=(const DenseMatrix& other) {
        if (this == &other) return *this;
        glorp_free(data);
        rows = other.rows;
        cols = other.cols;
        data = static_cast<double*>(glorp_malloc(rows * cols * sizeof(double)));
        for (size_t i = 0; i < rows * cols; ++i) data[i] = other.data[i];
        return *this;
    }

    DenseMatrix& operator=(DenseMatrix&& other) noexcept {
        if (this == &other) return *this;
        glorp_free(data);
        rows = other.rows;
        cols = other.cols;
        data = other.data;
        other.rows = 0;
        other.cols = 0;
        other.data = nullptr;
        return *this;
    }

    ~DenseMatrix() { glorp_free(data); }

    inline double& operator()(size_t r, size_t c) { return data[r * cols + c]; }
    inline double operator()(size_t r, size_t c) const { return data[r * cols + c]; }

    double frob_norm() const {
        double s = 0.0;
        for (size_t i = 0; i < rows * cols; ++i) s += data[i] * data[i];
        return sqrt(s);
    }

    double trace() const {
        size_t d = rows < cols ? rows : cols;
        double t = 0.0;
        for (size_t i = 0; i < d; ++i) t += (*this)(i, i);
        return t;
    }
};

struct IndexVec {
    size_t len = 0;
    size_t* data = nullptr;

    IndexVec() = default;
    explicit IndexVec(size_t n) : len(n), data(static_cast<size_t*>(glorp_calloc(n, sizeof(size_t)))) {}
    ~IndexVec() { glorp_free(data); }
    IndexVec(const IndexVec&) = delete;
    IndexVec& operator=(const IndexVec&) = delete;
    IndexVec(IndexVec&& o) noexcept : len(o.len), data(o.data) { o.len = 0; o.data = nullptr; }
    IndexVec& operator=(IndexVec&& o) noexcept {
        if (this != &o) { glorp_free(data); len = o.len; data = o.data; o.len = 0; o.data = nullptr; }
        return *this;
    }
    inline size_t& operator[](size_t i) { return data[i]; }
    inline size_t operator[](size_t i) const { return data[i]; }
};

struct DoubleVec {
    size_t len = 0;
    double* data = nullptr;

    DoubleVec() = default;
    explicit DoubleVec(size_t n) : len(n), data(static_cast<double*>(glorp_calloc(n, sizeof(double)))) {}
    ~DoubleVec() { glorp_free(data); }
    DoubleVec(const DoubleVec&) = delete;
    DoubleVec& operator=(const DoubleVec&) = delete;
    DoubleVec(DoubleVec&& o) noexcept : len(o.len), data(o.data) { o.len = 0; o.data = nullptr; }
    DoubleVec& operator=(DoubleVec&& o) noexcept {
        if (this != &o) { glorp_free(data); len = o.len; data = o.data; o.len = 0; o.data = nullptr; }
        return *this;
    }
    inline double& operator[](size_t i) { return data[i]; }
    inline double operator[](size_t i) const { return data[i]; }
};

} // namespace nystrom

#endif
