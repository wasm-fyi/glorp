#include "tensor.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

Tensor tensor_alloc(size_t ndim, const size_t *dims) {
    Tensor t;
    t.ndim = ndim;
    size_t numel = 1;
    for (size_t i = 0; i < TENSOR_MAX_DIMS; i++) {
        if (i < ndim) {
            t.dims[i] = dims[i];
            numel *= dims[i];
        } else {
            t.dims[i] = 1;
        }
    }
    t.numel = numel;
    t.data = (double *)glorp_calloc(numel, sizeof(double));
    return t;
}

Tensor tensor_clone(const Tensor *src) {
    Tensor t = tensor_alloc(src->ndim, src->dims);
    memcpy(t.data, src->data, src->numel * sizeof(double));
    return t;
}

void tensor_unfold_mode(const Tensor *t, size_t mode, double *mat_out, size_t *rows_out, size_t *cols_out) {
    size_t outer = 1, inner = 1;
    for (size_t k = 0; k < mode; k++) outer *= t->dims[k];
    for (size_t k = mode + 1; k < t->ndim; k++) inner *= t->dims[k];
    size_t dim_n = t->dims[mode];
    size_t cols = outer * inner;

    for (size_t o = 0; o < outer; o++) {
        for (size_t r = 0; r < dim_n; r++) {
            const double *src = t->data + (o * dim_n + r) * inner;
            double *dst = mat_out + r * cols + o * inner;
            memcpy(dst, src, inner * sizeof(double));
        }
    }
    *rows_out = dim_n;
    *cols_out = cols;
}

Tensor tensor_ttm(const Tensor *x, size_t mode, const double *mat, size_t new_dim) {
    size_t out_dims[TENSOR_MAX_DIMS];
    for (size_t i = 0; i < x->ndim; i++) out_dims[i] = x->dims[i];
    out_dims[mode] = new_dim;
    Tensor y = tensor_alloc(x->ndim, out_dims);

    size_t outer = 1, inner = 1;
    for (size_t k = 0; k < mode; k++) outer *= x->dims[k];
    for (size_t k = mode + 1; k < x->ndim; k++) inner *= x->dims[k];
    size_t old_dim = x->dims[mode];

    for (size_t o = 0; o < outer; o++) {
        const double *x_blk = x->data + o * old_dim * inner;
        double *y_blk = y.data + o * new_dim * inner;
        for (size_t j = 0; j < new_dim; j++) {
            const double *mrow = mat + j * old_dim;
            double *yrow = y_blk + j * inner;
            for (size_t r = 0; r < old_dim; r++) {
                double mjr = mrow[r];
                const double *xrow = x_blk + r * inner;
                for (size_t in = 0; in < inner; in++) {
                    yrow[in] += mjr * xrow[in];
                }
            }
        }
    }
    return y;
}

double tensor_frob_norm(const Tensor *t) {
    double sum = 0.0;
    for (size_t i = 0; i < t->numel; i++) {
        sum += t->data[i] * t->data[i];
    }
    return sqrt(sum);
}

double tensor_diff_sq(const Tensor *a, const Tensor *b) {
    double sum = 0.0;
    for (size_t i = 0; i < a->numel; i++) {
        double d = a->data[i] - b->data[i];
        sum += d * d;
    }
    return sum;
}
