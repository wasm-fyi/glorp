#include "rrqr.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static void heap_swap_pos(ColNormHeap *h, int32_t pos_a, int32_t pos_b) {
    int32_t ca = h->heap_to_col[pos_a];
    int32_t cb = h->heap_to_col[pos_b];
    h->heap_to_col[pos_a] = cb;
    h->heap_to_col[pos_b] = ca;
    h->col_to_heap[cb] = pos_a;
    h->col_to_heap[ca] = pos_b;
}

static void sift_up(ColNormHeap *h, int32_t pos) {
    while (pos > 0) {
        int32_t parent = (pos - 1) >> 1;
        int32_t cp = h->heap_to_col[parent];
        int32_t cc = h->heap_to_col[pos];
        if (h->norms_sq[cc] > h->norms_sq[cp]) {
            heap_swap_pos(h, pos, parent);
            pos = parent;
        } else {
            break;
        }
    }
}

static void sift_down(ColNormHeap *h, int32_t pos) {
    while (true) {
        int32_t left = (pos << 1) + 1;
        if (left >= h->size) break;
        int32_t best = left;
        int32_t right = left + 1;
        if (right < h->size) {
            if (h->norms_sq[h->heap_to_col[right]] > h->norms_sq[h->heap_to_col[left]]) {
                best = right;
            }
        }
        if (h->norms_sq[h->heap_to_col[best]] > h->norms_sq[h->heap_to_col[pos]]) {
            heap_swap_pos(h, pos, best);
            pos = best;
        } else {
            break;
        }
    }
}

ColNormHeap *col_heap_create(int32_t n, const double *A_colmajor, int32_t m) {
    ColNormHeap *h = (ColNormHeap *)glorp_malloc(sizeof(ColNormHeap));
    h->n = n;
    h->size = n;
    h->norms_sq = (double *)glorp_malloc((size_t)n * sizeof(double));
    h->orig_norms_sq = (double *)glorp_malloc((size_t)n * sizeof(double));
    h->heap_to_col = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    h->col_to_heap = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    for (int32_t j = 0; j < n; j++) {
        const double *col = A_colmajor + (size_t)j * (size_t)m;
        v128_t acc = wasm_f64x2_splat(0.0);
        int32_t i = 0;
        for (; i + 2 <= m; i += 2) {
            v128_t vc = wasm_v128_load(col + i);
            acc = wasm_f64x2_relaxed_madd(vc, vc, acc);
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; i < m; i++) sum += col[i] * col[i];
        h->norms_sq[j] = sum;
        h->orig_norms_sq[j] = sum;
        h->heap_to_col[j] = j;
        h->col_to_heap[j] = j;
    }

    for (int32_t pos = (n >> 1) - 1; pos >= 0; pos--) {
        sift_down(h, pos);
    }
    return h;
}

void col_heap_swap_cols(ColNormHeap *h, int32_t col_a, int32_t col_b) {
    if (col_a == col_b) return;
    double ta = h->norms_sq[col_a];
    h->norms_sq[col_a] = h->norms_sq[col_b];
    h->norms_sq[col_b] = ta;

    double oa = h->orig_norms_sq[col_a];
    h->orig_norms_sq[col_a] = h->orig_norms_sq[col_b];
    h->orig_norms_sq[col_b] = oa;

    int32_t pos_a = h->col_to_heap[col_a];
    int32_t pos_b = h->col_to_heap[col_b];
    h->heap_to_col[pos_a] = col_b;
    h->heap_to_col[pos_b] = col_a;
    h->col_to_heap[col_a] = pos_b;
    h->col_to_heap[col_b] = pos_a;
}

void col_heap_remove_col(ColNormHeap *h, int32_t col) {
    int32_t pos = h->col_to_heap[col];
    int32_t last = h->size - 1;
    if (pos != last) {
        heap_swap_pos(h, pos, last);
    }
    h->size = last;
    if (pos < h->size) {
        sift_up(h, pos);
        sift_down(h, pos);
    }
}

void col_heap_update_norm(ColNormHeap *h, int32_t col, double new_norm_sq) {
    double old = h->norms_sq[col];
    h->norms_sq[col] = new_norm_sq;
    int32_t pos = h->col_to_heap[col];
    if (new_norm_sq > old) sift_up(h, pos);
    else sift_down(h, pos);
}

int32_t col_heap_top_col(const ColNormHeap *h) {
    return h->heap_to_col[0];
}

double col_heap_top_norm_sq(const ColNormHeap *h) {
    return h->norms_sq[h->heap_to_col[0]];
}
