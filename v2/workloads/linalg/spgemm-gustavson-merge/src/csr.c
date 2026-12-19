#include "csr.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void sort_triplets(Triplet *arr, int32_t lo, int32_t hi) {
    if (lo >= hi) return;
    if (hi - lo < 24) {
        for (int32_t i = lo + 1; i <= hi; i++) {
            Triplet key = arr[i];
            int32_t j = i - 1;
            while (j >= lo && (arr[j].r > key.r || (arr[j].r == key.r && arr[j].c > key.c))) {
                arr[j + 1] = arr[j];
                j--;
            }
            arr[j + 1] = key;
        }
        return;
    }
    Triplet pivot = arr[lo + ((hi - lo) >> 1)];
    int32_t i = lo, j = hi;
    while (i <= j) {
        while (arr[i].r < pivot.r || (arr[i].r == pivot.r && arr[i].c < pivot.c)) i++;
        while (arr[j].r > pivot.r || (arr[j].r == pivot.r && arr[j].c > pivot.c)) j--;
        if (i <= j) {
            Triplet tmp = arr[i];
            arr[i] = arr[j];
            arr[j] = tmp;
            i++;
            j--;
        }
    }
    if (lo < j) sort_triplets(arr, lo, j);
    if (i < hi) sort_triplets(arr, i, hi);
}

CsrMat csr_from_triplets(int32_t nrows, int32_t ncols, Triplet *tris, int32_t count) {
    CsrMat m;
    m.nrows = nrows;
    m.ncols = ncols;
    m.row_ptr = (int32_t *)glorp_calloc((size_t)(nrows + 1), sizeof(int32_t));

    if (count == 0) {
        m.nnz = 0;
        m.col_idx = NULL;
        m.values = NULL;
        return m;
    }

    sort_triplets(tris, 0, count - 1);

    /* Deduplicate and sum matching (r, c) pairs in place */
    int32_t write = 0;
    int32_t idx = 0;
    while (idx < count) {
        int32_t r = tris[idx].r;
        int32_t c = tris[idx].c;
        double sum = tris[idx].v;
        idx++;
        while (idx < count && tris[idx].r == r && tris[idx].c == c) {
            sum += tris[idx].v;
            idx++;
        }
        if (fabs(sum) > 1e-15) {
            tris[write].r = r;
            tris[write].c = c;
            tris[write].v = sum;
            write++;
            m.row_ptr[r + 1]++;
        }
    }

    for (int32_t r = 0; r < nrows; r++) {
        m.row_ptr[r + 1] += m.row_ptr[r];
    }

    m.nnz = write;
    m.col_idx = (int32_t *)glorp_malloc((size_t)write * sizeof(int32_t));
    m.values  = (double *)glorp_malloc((size_t)write * sizeof(double));
    for (int32_t i = 0; i < write; i++) {
        m.col_idx[i] = tris[i].c;
        m.values[i]  = tris[i].v;
    }
    return m;
}

CsrMat csr_transpose(const CsrMat *a) {
    CsrMat t;
    t.nrows = a->ncols;
    t.ncols = a->nrows;
    t.nnz   = a->nnz;
    t.row_ptr = (int32_t *)glorp_calloc((size_t)(t.nrows + 1), sizeof(int32_t));
    t.col_idx = (int32_t *)glorp_malloc((size_t)t.nnz * sizeof(int32_t));
    t.values  = (double *)glorp_malloc((size_t)t.nnz * sizeof(double));

    for (int32_t i = 0; i < a->nnz; i++) {
        t.row_ptr[a->col_idx[i] + 1]++;
    }
    for (int32_t r = 0; r < t.nrows; r++) {
        t.row_ptr[r + 1] += t.row_ptr[r];
    }

    int32_t *cursor = (int32_t *)glorp_malloc((size_t)t.nrows * sizeof(int32_t));
    memcpy(cursor, t.row_ptr, (size_t)t.nrows * sizeof(int32_t));

    for (int32_t r = 0; r < a->nrows; r++) {
        for (int32_t p = a->row_ptr[r]; p < a->row_ptr[r + 1]; p++) {
            int32_t c = a->col_idx[p];
            int32_t dst = cursor[c]++;
            t.col_idx[dst] = r;
            t.values[dst]  = a->values[p];
        }
    }
    return t;
}

void csr_spmv_simd(const CsrMat *a, const double *x, double *y) {
    for (int32_t r = 0; r < a->nrows; r++) {
        int32_t s = a->row_ptr[r];
        int32_t e = a->row_ptr[r + 1];
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t p = s;
        for (; p + 2 <= e; p += 2) {
            v128_t va = wasm_v128_load(&a->values[p]);
            v128_t vx = wasm_f64x2_make(x[a->col_idx[p]], x[a->col_idx[p + 1]]);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vx));
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; p < e; p++) {
            sum += a->values[p] * x[a->col_idx[p]];
        }
        y[r] = sum;
    }
}

double vec_l2_diff_simd(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t d  = wasm_f64x2_sub(va, vb);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(d, d));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        double d = a[i] - b[i];
        sum += d * d;
    }
    return sqrt(sum);
}

double vec_norm2_simd(const double *a, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(&a[i]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, va));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += a[i] * a[i];
    }
    return sqrt(sum);
}

static inline double rng_f64(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng);
    return ((double)(z >> 11)) * (1.0 / (double)(1ULL << 53));
}

CsrMat gen_fem_9pt_2d(int32_t nx, int32_t ny, uint64_t seed) {
    int32_t n = nx * ny;
    int32_t max_tris = n * 9;
    Triplet *tris = (Triplet *)glorp_malloc((size_t)max_tris * sizeof(Triplet));
    int32_t k = 0;
    uint64_t rng = seed;

    for (int32_t iy = 0; iy < ny; iy++) {
        for (int32_t ix = 0; ix < nx; ix++) {
            int32_t r = iy * nx + ix;
            double diag = 0.0;
            for (int32_t dy = -1; dy <= 1; dy++) {
                int32_t py = iy + dy;
                if (py < 0 || py >= ny) continue;
                for (int32_t dx = -1; dx <= 1; dx++) {
                    int32_t px = ix + dx;
                    if (px < 0 || px >= nx) continue;
                    if (dx == 0 && dy == 0) continue;
                    double w = (dx != 0 && dy != 0) ? -0.18 : -0.65;
                    w *= (0.85 + 0.30 * rng_f64(&rng));
                    tris[k++] = (Triplet){ r, py * nx + px, w };
                    diag -= w;
                }
            }
            tris[k++] = (Triplet){ r, r, diag + 0.42 };
        }
    }
    return csr_from_triplets(n, n, tris, k);
}

CsrMat gen_powerlaw_graph(int32_t nrows, int32_t ncols, int32_t avg_deg, uint64_t seed) {
    int32_t max_tris = nrows * (avg_deg + 4);
    Triplet *tris = (Triplet *)glorp_malloc((size_t)max_tris * sizeof(Triplet));
    int32_t k = 0;
    uint64_t rng = seed;

    for (int32_t r = 0; r < nrows; r++) {
        /* Skewed hub structure: heavy concentration in early columns + uniform tail */
        int32_t deg = ((r & 7) == 0) ? (avg_deg + 3) : avg_deg;
        for (int32_t t = 0; t < deg; t++) {
            uint64_t u = glorp_splitmix64(&rng);
            int32_t col;
            if ((u & 3) == 0) {
                /* Power-law-like hub bias */
                double f = rng_f64(&rng);
                col = (int32_t)(f * f * (double)ncols);
            } else {
                col = (int32_t)(u % (uint64_t)ncols);
            }
            if (col >= ncols) col = ncols - 1;
            double v = (rng_f64(&rng) - 0.35) * 1.4;
            if (fabs(v) < 0.08) v = (v >= 0.0) ? 0.15 : -0.15;
            tris[k++] = (Triplet){ r, col, v };
        }
        tris[k++] = (Triplet){ r, r % ncols, 1.25 + 0.25 * rng_f64(&rng) };
    }
    return csr_from_triplets(nrows, ncols, tris, k);
}

CsrMat gen_banded_skew(int32_t nrows, int32_t ncols, int32_t bw, uint64_t seed) {
    int32_t max_tris = nrows * (2 * bw + 3);
    Triplet *tris = (Triplet *)glorp_malloc((size_t)max_tris * sizeof(Triplet));
    int32_t k = 0;
    uint64_t rng = seed;

    for (int32_t r = 0; r < nrows; r++) {
        int32_t center = (int32_t)(((int64_t)r * (int64_t)ncols) / (int64_t)nrows);
        for (int32_t d = -bw; d <= bw; d++) {
            int32_t c = center + d;
            if (c >= 0 && c < ncols) {
                double v = (d == 0) ? (2.1 + 0.3 * rng_f64(&rng))
                                    : ((rng_f64(&rng) - 0.45) / (1.0 + fabs((double)d)));
                tris[k++] = (Triplet){ r, c, v };
            }
        }
        /* Two deterministic far-field couplings */
        int32_t c1 = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)ncols);
        int32_t c2 = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)ncols);
        tris[k++] = (Triplet){ r, c1, 0.33 * (rng_f64(&rng) - 0.5) };
        tris[k++] = (Triplet){ r, c2, 0.29 * (rng_f64(&rng) - 0.5) };
    }
    return csr_from_triplets(nrows, ncols, tris, k);
}
