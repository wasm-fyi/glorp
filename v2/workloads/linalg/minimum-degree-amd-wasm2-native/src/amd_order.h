#ifndef GLORP_AMD_ORDER_H
#define GLORP_AMD_ORDER_H

#include "sparse_graph.h"
#include <stdint.h>

typedef struct {
    double dense_alpha;       /* SuiteSparse default: 10.0 */
    int32_t aggressive;       /* 1 = enable aggressive absorption */
} AmdControl;

typedef struct {
    int32_t n;
    int32_t n_dense;
    int32_t n_cmpa;           /* garbage collection compactions */
    int32_t n_dmax;           /* maximum degree encountered */
    int32_t n_absorbed;       /* regular element absorptions */
    int32_t n_aggr_absorbed;  /* aggressive element absorptions */
    int32_t n_supervars;      /* absorbed non-principal supervariables */
    int32_t iw_peak;          /* peak workspace usage */
    uint64_t est_lnz;         /* estimated nonzeros in strict lower L */
    uint64_t est_chol_flops;  /* estimated Cholesky multiply-add ops */
} AmdStats;

/*
 * Computes fill-reducing permutation P[0..n-1] and inverse Pinv[0..n-1]
 * using the Amestoy-Davis-Duff Approximate Minimum Degree (AMD) algorithm
 * with quotient-graph element absorption, aggressive absorption, supervariable
 * mass elimination, dense-row delay, and assembly-tree postordering.
 *
 * Returns 1 on success, 0 on error.
 */
int amd_order_csc(
    const SparseCSC *A,
    const AmdControl *ctrl,
    int32_t *P,
    int32_t *Pinv,
    AmdStats *stats
);

#endif /* GLORP_AMD_ORDER_H */
