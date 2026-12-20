#include "glorp_shim.h"
#include "sparse_graph.h"
#include "amd_order.h"
#include "symbolic_chol.h"
#include <stdlib.h>

static int verify_permutation(int32_t n, const int32_t *P, const int32_t *Pinv) {
    uint8_t *seen = (uint8_t *)calloc((size_t)n, sizeof(uint8_t));
    int ok = 1;
    for (int32_t k = 0; k < n; k++) {
        int32_t v = P[k];
        if (v < 0 || v >= n || seen[v] || Pinv[v] != k) {
            ok = 0;
            break;
        }
        seen[v] = 1;
    }
    free(seen);
    return ok;
}

static uint64_t run_case(const SparseCSC *A, double dense_alpha, int32_t aggressive, uint64_t hash) {
    int32_t n = A->n;
    int32_t *P = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    int32_t *Pinv = (int32_t *)malloc((size_t)n * sizeof(int32_t));
    AmdControl ctrl = { dense_alpha, aggressive };
    AmdStats stats;

    int ok = amd_order_csc(A, &ctrl, P, Pinv, &stats);
    int perm_ok = ok && verify_permutation(n, P, Pinv);

    /* Compare natural ordering fill-in vs AMD ordering fill-in */
    uint64_t nat_flops = 0;
    uint64_t nat_nnz = symbolic_cholesky_count_nnz(A, &nat_flops);

    SparseCSC PAPt = sparse_permute_symmetric(A, Pinv);
    SymbolicChol sym = symbolic_cholesky_analyze(&PAPt);

    /* Fold ordering, fill-in reduction, etree, supernodes, and symbolic L pattern into hash */
    hash = glorp_fnv1a64_u64(hash, (uint64_t)perm_ok);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)sym.verified_ok);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)n);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)A->nnz);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_dense);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_cmpa);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_dmax);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_absorbed);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_aggr_absorbed);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)stats.n_supervars);
    hash = glorp_fnv1a64_u64(hash, stats.est_lnz);
    hash = glorp_fnv1a64_u64(hash, nat_nnz);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)sym.lnz);
    hash = glorp_fnv1a64_u64(hash, sym.chol_flops);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)sym.n_supernodes);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)sym.max_front);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)(sym.lnz <= (int32_t)nat_nnz ? 1 : 0));

    hash = glorp_fnv1a64_bytes(hash, P, (size_t)n * sizeof(int32_t));
    hash = glorp_fnv1a64_bytes(hash, sym.parent, (size_t)n * sizeof(int32_t));
    hash = glorp_fnv1a64_bytes(hash, sym.colcount, (size_t)n * sizeof(int32_t));
    hash = glorp_fnv1a64_bytes(hash, sym.snode_start, (size_t)(sym.n_supernodes + 1) * sizeof(int32_t));
    hash = glorp_fnv1a64_bytes(hash, sym.Li, (size_t)sym.lnz * sizeof(int32_t));

    symbolic_chol_free(&sym);
    sparse_csc_free(&PAPt);
    free(Pinv);
    free(P);
    return hash;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t hash = glorp_fnv1a64_init();

    /* Case 1: 44x44 9-point FEM grid with multi-scale couplings (1936 nodes) */
    SparseCSC fem2d = sparse_gen_fem2d_9pt(44, 44, 0xA1D00001ULL);
    hash = run_case(&fem2d, 10.0, 1, hash);
    sparse_csc_free(&fem2d);

    /* Case 2: 11x11x11 3D structured hexahedral mesh (1331 nodes) */
    SparseCSC mesh3d = sparse_gen_mesh3d(11, 11, 11);
    hash = run_case(&mesh3d, 10.0, 1, hash);
    sparse_csc_free(&mesh3d);

    /* Case 3: Power-grid transmission mesh with dense busbar hubs (1302 nodes) */
    SparseCSC power = sparse_gen_power_grid(36, 6, 0xA1D00003ULL);
    hash = run_case(&power, 4.0, 1, hash);
    sparse_csc_free(&power);

    /* Case 4: Coupled block-FEM saddle-point matrix with 3-DOF supervariables & arrow border (1216 nodes) */
    SparseCSC block_fem = sparse_gen_block_fem_arrow(400, 3, 16, 0xA1D00004ULL);
    hash = run_case(&block_fem, 10.0, 1, hash);
    /* Also run non-aggressive mode on block-FEM to exercise both code paths */
    hash = run_case(&block_fem, 10.0, 0, hash);
    sparse_csc_free(&block_fem);

    return hash;
}
