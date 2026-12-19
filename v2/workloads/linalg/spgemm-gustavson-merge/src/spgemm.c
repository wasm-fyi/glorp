#include "spgemm.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static void sort_row_pairs(int32_t *cols, double *vals, int32_t lo, int32_t hi) {
    if (lo >= hi) return;
    if (hi - lo < 20) {
        for (int32_t i = lo + 1; i <= hi; i++) {
            int32_t kc = cols[i];
            double  kv = vals[i];
            int32_t j = i - 1;
            while (j >= lo && cols[j] > kc) {
                cols[j + 1] = cols[j];
                vals[j + 1] = vals[j];
                j--;
            }
            cols[j + 1] = kc;
            vals[j + 1] = kv;
        }
        return;
    }
    int32_t pivot = cols[lo + ((hi - lo) >> 1)];
    int32_t i = lo, j = hi;
    while (i <= j) {
        while (cols[i] < pivot) i++;
        while (cols[j] > pivot) j--;
        if (i <= j) {
            int32_t tc = cols[i]; cols[i] = cols[j]; cols[j] = tc;
            double  tv = vals[i]; vals[i] = vals[j]; vals[j] = tv;
            i++;
            j--;
        }
    }
    if (lo < j) sort_row_pairs(cols, vals, lo, j);
    if (i < hi) sort_row_pairs(cols, vals, i, hi);
}

static void fill_i32_simd(int32_t *dst, int32_t val, int32_t n) {
    v128_t vv = wasm_i32x4_splat(val);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(&dst[i], vv);
    }
    for (; i < n; i++) {
        dst[i] = val;
    }
}

CsrMat spgemm_gustavson(const CsrMat *a, const CsrMat *b) {
    CsrMat c;
    c.nrows = a->nrows;
    c.ncols = b->ncols;
    c.row_ptr = (int32_t *)glorp_calloc((size_t)(c.nrows + 1), sizeof(int32_t));

    int32_t *marker = (int32_t *)glorp_malloc((size_t)c.ncols * sizeof(int32_t));
    double  *spa    = (double *)glorp_malloc((size_t)c.ncols * sizeof(double));

    /* Pass 1: Symbolic row nonzeros count via SPA marker array */
    fill_i32_simd(marker, -1, c.ncols);
    for (int32_t i = 0; i < a->nrows; i++) {
        int32_t row_nnz = 0;
        for (int32_t pa = a->row_ptr[i]; pa < a->row_ptr[i + 1]; pa++) {
            int32_t j = a->col_idx[pa];
            for (int32_t pb = b->row_ptr[j]; pb < b->row_ptr[j + 1]; pb++) {
                int32_t col = b->col_idx[pb];
                if (marker[col] != i) {
                    marker[col] = i;
                    row_nnz++;
                }
            }
        }
        c.row_ptr[i + 1] = row_nnz;
    }

    for (int32_t i = 0; i < c.nrows; i++) {
        c.row_ptr[i + 1] += c.row_ptr[i];
    }

    c.nnz = c.row_ptr[c.nrows];
    c.col_idx = (int32_t *)glorp_malloc((size_t)(c.nnz > 0 ? c.nnz : 1) * sizeof(int32_t));
    c.values  = (double *)glorp_malloc((size_t)(c.nnz > 0 ? c.nnz : 1) * sizeof(double));

    /* Pass 2: Numeric SPA merging and sorted row emission */
    fill_i32_simd(marker, -1, c.ncols);
    for (int32_t i = 0; i < a->nrows; i++) {
        int32_t row_start = c.row_ptr[i];
        int32_t write_pos = row_start;
        for (int32_t pa = a->row_ptr[i]; pa < a->row_ptr[i + 1]; pa++) {
            int32_t j = a->col_idx[pa];
            double  a_ij = a->values[pa];
            for (int32_t pb = b->row_ptr[j]; pb < b->row_ptr[j + 1]; pb++) {
                int32_t col = b->col_idx[pb];
                double  prod = a_ij * b->values[pb];
                if (marker[col] != i) {
                    marker[col] = i;
                    spa[col] = prod;
                    c.col_idx[write_pos++] = col;
                } else {
                    spa[col] += prod;
                }
            }
        }
        for (int32_t p = row_start; p < write_pos; p++) {
            c.values[p] = spa[c.col_idx[p]];
        }
        if (write_pos - row_start > 1) {
            sort_row_pairs(c.col_idx, c.values, row_start, write_pos - 1);
        }
    }

    return c;
}
