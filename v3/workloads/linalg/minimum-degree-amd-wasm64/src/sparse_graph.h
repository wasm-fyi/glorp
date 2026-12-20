#ifndef GLORP_SPARSE_GRAPH_H
#define GLORP_SPARSE_GRAPH_H

#include <stdint.h>
#include <stddef.h>

/*
 * Symmetric Compressed Sparse Column (CSC) pattern matrix.
 * Column j contains strictly sorted row indices in Ap[j] .. Ap[j+1]-1.
 */
typedef struct {
    int32_t n;
    int32_t nnz;
    int32_t *Ap; /* length n + 1 */
    int32_t *Ai; /* length nnz */
} SparseCSC;

void sparse_csc_free(SparseCSC *A);

/* Build symmetric pattern (A + A^T) with diagonals stripped and sorted columns. */
SparseCSC sparse_symmetrize_pattern(const SparseCSC *A);

/* Symmetrically permute pattern B = P * A * P^T (full symmetric, sorted columns). */
SparseCSC sparse_permute_symmetric(const SparseCSC *A, const int32_t *Pinv);

/* Procedural realistic sparse matrix generators (deterministic, zero external input). */

/* 1. 2D 9-point FEM stencil on nx x ny grid with periodic/anisotropic bridge couplings. */
SparseCSC sparse_gen_fem2d_9pt(int32_t nx, int32_t ny, uint64_t seed);

/* 2. 3D 7-point + edge-diagonal structured mesh on nx x ny x nz grid. */
SparseCSC sparse_gen_mesh3d(int32_t nx, int32_t ny, int32_t nz);

/* 3. Power-grid / circuit sparse network: planar mesh + long-range feeders + dense busbars. */
SparseCSC sparse_gen_power_grid(int32_t grid_n, int32_t n_hubs, uint64_t seed);

/* 4. Coupled block-FEM saddle-point matrix with supervariable DOF blocks & arrow borders. */
SparseCSC sparse_gen_block_fem_arrow(int32_t n_blocks, int32_t block_dof, int32_t n_border, uint64_t seed);

#endif /* GLORP_SPARSE_GRAPH_H */
