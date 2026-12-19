#ifndef GLORP_SYMBOLIC_CHOL_H
#define GLORP_SYMBOLIC_CHOL_H

#include "sparse_graph.h"
#include <stdint.h>

typedef struct {
    int32_t n;
    int32_t *parent;       /* elimination tree parent[0..n-1] (-1 for roots) */
    int32_t *post;         /* postorder of elimination tree */
    int32_t *colcount;     /* exact column nonzero counts of lower L (including diagonal) */
    int32_t *Lp;           /* CSC column pointers of symbolic lower factor L (length n+1) */
    int32_t *Li;           /* CSC row indices of symbolic lower factor L (strictly sorted per col) */
    int32_t n_supernodes;  /* number of fundamental supernodes detected in L */
    int32_t *snode_start;  /* start column of each supernode (length n_supernodes+1) */
    int32_t lnz;           /* total nonzeros in L (including diagonal) */
    uint64_t chol_flops;   /* exact Cholesky factorization FLOP count */
    int32_t max_front;     /* maximum front/column height */
    int32_t verified_ok;   /* 1 if all structural invariants passed */
} SymbolicChol;

/*
 * Performs complete symbolic Cholesky analysis on symmetric CSC matrix A:
 *  1. Elimination tree via Liu's path-compression algorithm
 *  2. Elimination tree postordering
 *  3. Exact column nonzero counts via Gilbert-Ng-Peyton LCA skeleton algorithm
 *  4. Full symbolic sparse Cholesky factor L pattern (Lp, Li) via row-subtree reach
 *  5. Fundamental supernode amalgamation & structural verification
 */
SymbolicChol symbolic_cholesky_analyze(const SparseCSC *A);

void symbolic_chol_free(SymbolicChol *S);

/* Fast column-count-only evaluation (for comparing natural ordering fill-in vs AMD). */
uint64_t symbolic_cholesky_count_nnz(const SparseCSC *A, uint64_t *out_flops);

#endif /* GLORP_SYMBOLIC_CHOL_H */
