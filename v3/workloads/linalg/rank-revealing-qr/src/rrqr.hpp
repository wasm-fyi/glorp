#pragma once

#include <stdint.h>

extern "C" {
void rrqr_exn_reset(void);
int32_t rrqr_check_cutoff_exn(int32_t k, double col_norm, double thresh);
int32_t rrqr_needs_recompute(double downdated_sq, double orig_sq);
uint32_t rrqr_cutoff_digest(void);
}

/* Indexed binary max-heap tracking squared column norms for O(log N) pivot selection */
struct ColNormHeap {
    int32_t n;
    int32_t size;
    double *norms_sq;
    double *orig_norms_sq;
    int32_t *heap_to_col;
    int32_t *col_to_heap;
};

ColNormHeap *col_heap_create(int32_t n, const double *A_colmajor, int32_t m);
void col_heap_swap_cols(ColNormHeap *h, int32_t col_a, int32_t col_b);
void col_heap_remove_col(ColNormHeap *h, int32_t col);
void col_heap_update_norm(ColNormHeap *h, int32_t col, double new_norm_sq);
int32_t col_heap_top_col(const ColNormHeap *h);
double col_heap_top_norm_sq(const ColNormHeap *h);
