module schwarz;

import types;
import local_lu;
import coarse_grid;

struct SchwarzSummary {
    int iters;
    double final_rel_res;
    double* u;
    double* res_hist;
}

/* Two-level Restricted Additive Schwarz (RAS) + Coarse-Grid Correction */
SchwarzSummary solveAdditiveSchwarz(const ref CsrMatrix A, SubdomainBlock* doms, int num_doms,
                                    ref CoarseGrid cg, const double* f,
                                    int max_iters, double tol) {
    int n = A.n;
    double* u = cast(double*)glorp_calloc(cast(size_t)n, double.sizeof);
    double* r = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* Au = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* corr = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* res_hist = cast(double*)glorp_malloc(cast(size_t)max_iters * double.sizeof);

    double f_norm = vecNorm2(n, f);
    int iters = 0;
    double rel_res = 1.0;

    for (int it = 0; it < max_iters; it++) {
        iters = it + 1;
        csrmv(A, u, Au);
        for (int i = 0; i < n; i++) r[i] = f[i] - Au[i];
        rel_res = vecNorm2(n, r) / (f_norm + 1e-30);
        res_hist[it] = rel_res;
        if (rel_res < tol) break;

        for (int i = 0; i < n; i++) corr[i] = 0.0;
        for (int d = 0; d < num_doms; d++) {
            SubdomainBlock* blk = &doms[d];
            int ln = blk.local_n;
            for (int li = 0; li < ln; li++) {
                blk.rhs_buf[li] = r[blk.global_nodes[li]];
            }
            denseLuSolve(ln, blk.lu, blk.piv, blk.rhs_buf, blk.sol_buf);
            for (int li = 0; li < ln; li++) {
                corr[blk.global_nodes[li]] += blk.ras_weights[li] * blk.sol_buf[li];
            }
        }
        for (int i = 0; i < n; i++) u[i] += corr[i];

        /* Coarse-grid correction step */
        applyCoarseCorrection(A, cg, f, u, r);
    }

    csrmv(A, u, Au);
    for (int i = 0; i < n; i++) r[i] = f[i] - Au[i];
    rel_res = vecNorm2(n, r) / (f_norm + 1e-30);

    glorp_free(corr);
    glorp_free(Au);
    glorp_free(r);

    SchwarzSummary s;
    s.iters = iters;
    s.final_rel_res = rel_res;
    s.u = u;
    s.res_hist = res_hist;
    return s;
}

/* Two-level Multiplicative Schwarz (4-color Gauss-Seidel subdomain sweeps) + Coarse-Grid Correction */
SchwarzSummary solveMultiplicativeSchwarz(const ref CsrMatrix A, SubdomainBlock* doms, int num_doms,
                                          ref CoarseGrid cg, const double* f,
                                          int max_iters, double tol) {
    int n = A.n;
    double* u = cast(double*)glorp_calloc(cast(size_t)n, double.sizeof);
    double* r = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* Au = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);
    double* res_hist = cast(double*)glorp_malloc(cast(size_t)max_iters * double.sizeof);

    double f_norm = vecNorm2(n, f);
    int iters = 0;
    double rel_res = 1.0;

    for (int it = 0; it < max_iters; it++) {
        iters = it + 1;

        /* Check residual before sweep */
        csrmv(A, u, Au);
        for (int i = 0; i < n; i++) r[i] = f[i] - Au[i];
        rel_res = vecNorm2(n, r) / (f_norm + 1e-30);
        res_hist[it] = rel_res;
        if (rel_res < tol) break;

        /* 4-color multiplicative sweeps: update residual after each color group */
        for (int c = 0; c < 4; c++) {
            csrmv(A, u, Au);
            for (int i = 0; i < n; i++) r[i] = f[i] - Au[i];
            for (int d = 0; d < num_doms; d++) {
                if (doms[d].color != c) continue;
                SubdomainBlock* blk = &doms[d];
                int ln = blk.local_n;
                for (int li = 0; li < ln; li++) {
                    blk.rhs_buf[li] = r[blk.global_nodes[li]];
                }
                denseLuSolve(ln, blk.lu, blk.piv, blk.rhs_buf, blk.sol_buf);
                /* Restricted multiplicative update on core owned nodes */
                for (int li = 0; li < ln; li++) {
                    u[blk.global_nodes[li]] += blk.ras_weights[li] * blk.sol_buf[li];
                }
            }
        }

        /* Symmetric coarse-grid correction */
        applyCoarseCorrection(A, cg, f, u, r);
    }

    csrmv(A, u, Au);
    for (int i = 0; i < n; i++) r[i] = f[i] - Au[i];
    rel_res = vecNorm2(n, r) / (f_norm + 1e-30);

    glorp_free(Au);
    glorp_free(r);

    SchwarzSummary s;
    s.iters = iters;
    s.final_rel_res = rel_res;
    s.u = u;
    s.res_hist = res_hist;
    return s;
}
