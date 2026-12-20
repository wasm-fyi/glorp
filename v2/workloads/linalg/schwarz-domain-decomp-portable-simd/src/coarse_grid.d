module coarse_grid;

import types;
import local_lu;

/* Build Nicolaides smoothed piecewise-constant / tent coarse prolongation P (n_fine x num_doms),
   Galerkin coarse operator A_c = P^T A P, and pre-factor A_c via LU. */
CoarseGrid buildCoarseGrid(const ref CsrMatrix A, const SubdomainBlock* doms, int num_doms) {
    CoarseGrid cg;
    int nf = A.n;
    int nc = num_doms;
    cg.n_fine = nf;
    cg.n_coarse = nc;
    cg.P = cast(double*)glorp_calloc(cast(size_t)(nf * nc), double.sizeof);
    cg.lu_c = cast(double*)glorp_calloc(cast(size_t)(nc * nc), double.sizeof);
    cg.piv_c = cast(int*)glorp_malloc(cast(size_t)nc * int.sizeof);
    cg.r_c = cast(double*)glorp_malloc(cast(size_t)nc * double.sizeof);
    cg.e_c = cast(double*)glorp_malloc(cast(size_t)nc * double.sizeof);

    /* Smoothed partition-of-unity basis: start with overlapping indicator, normalize per fine node */
    double* row_sum = cast(double*)glorp_calloc(cast(size_t)nf, double.sizeof);
    for (int d = 0; d < nc; d++) {
        for (int li = 0; li < doms[d].local_n; li++) {
            int gi = doms[d].global_nodes[li];
            double w = (doms[d].ras_weights[li] > 0.0) ? 1.0 : 0.35;
            cg.P[cast(size_t)d * nf + gi] = w;
            row_sum[gi] += w;
        }
    }
    for (int d = 0; d < nc; d++) {
        double* pcol = cg.P + cast(size_t)d * nf;
        for (int i = 0; i < nf; i++) {
            if (row_sum[i] > 0.0) pcol[i] /= row_sum[i];
        }
    }
    glorp_free(row_sum);

    /* Compute A_c = P^T * A * P */
    double* Ap = cast(double*)glorp_malloc(cast(size_t)nf * double.sizeof);
    for (int j = 0; j < nc; j++) {
        const double* pj = cg.P + cast(size_t)j * nf;
        csrmv(A, pj, Ap);
        for (int i = 0; i < nc; i++) {
            const double* pi = cg.P + cast(size_t)i * nf;
            double dot = 0.0;
            for (int r = 0; r < nf; r++) dot += pi[r] * Ap[r];
            cg.lu_c[cast(size_t)i * nc + j] = dot;
        }
    }
    glorp_free(Ap);

    denseLuFactor(nc, cg.lu_c, cg.piv_c);
    return cg;
}

void applyCoarseCorrection(const ref CsrMatrix A, ref CoarseGrid cg,
                           const double* f, double* u, double* res_buf) {
    int nf = A.n;
    int nc = cg.n_coarse;

    /* res = f - A u */
    csrmv(A, u, res_buf);
    for (int i = 0; i < nf; i++) res_buf[i] = f[i] - res_buf[i];

    /* r_c = P^T res */
    for (int d = 0; d < nc; d++) {
        const double* pd = cg.P + cast(size_t)d * nf;
        double s = 0.0;
        for (int i = 0; i < nf; i++) s += pd[i] * res_buf[i];
        cg.r_c[d] = s;
    }

    /* e_c = A_c^{-1} r_c */
    denseLuSolve(nc, cg.lu_c, cg.piv_c, cg.r_c, cg.e_c);

    /* u += P e_c */
    for (int d = 0; d < nc; d++) {
        const double* pd = cg.P + cast(size_t)d * nf;
        double ec = cg.e_c[d];
        for (int i = 0; i < nf; i++) u[i] += ec * pd[i];
    }
}
