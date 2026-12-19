#include "spice.h"
#include <math.h>
#include <string.h>

static int newton_loop(
    const Circuit *ckt,
    double gmin,
    int max_iters,
    double *x,
    double *prev_vd,
    double *prev_vgs,
    double *prev_vds,
    double *kcl_res_out,
    uint32_t *rmask_out,
    int *iters_used
) {
    static CsrMna mna;
    double x_next[MAX_MNA_DIM];
    double x_try[MAX_MNA_DIM];

    const double reltol = 1e-4;
    const double vntol = 1e-6;
    const double abstol = 1e-10;

    for (int iter = 0; iter < max_iters; iter++) {
        (*iters_used)++;
        double lin_res = 0.0;
        stamp_circuit_linearized(ckt, x, prev_vd, prev_vgs, prev_vds,
                                 gmin, 1, &mna, rmask_out, NULL);

        if (!csr_solve_lu(&mna, x_next, &lin_res)) {
            return 0;
        }

        /* Compute max node delta and apply damped update if step is very large */
        double max_dv = 0.0;
        for (int i = 0; i < ckt->num_nodes; i++) {
            double dv = fabs(x_next[i] - x[i]);
            if (dv > max_dv) max_dv = dv;
        }
        double alpha = 1.0;
        if (max_dv > 0.75) {
            alpha = 0.75 / max_dv;
        }
        for (int i = 0; i < ckt->dim; i++) {
            x_try[i] = x[i] + alpha * (x_next[i] - x[i]);
        }

        /* Evaluate KCL residual at x_try without voltage limiting */
        stamp_circuit_linearized(ckt, x_try, prev_vd, prev_vgs, prev_vds,
                                 gmin, 0, &mna, rmask_out, NULL);
        double kcl_res = 0.0;
        for (int r = 0; r < ckt->dim; r++) {
            double ax = 0.0;
            for (int idx = mna.row_ptr[r]; idx < mna.row_ptr[r + 1]; idx++) {
                ax += mna.vals[idx] * x_try[mna.col_idx[idx]];
            }
            double e = fabs(ax - mna.rhs[r]);
            if (e > kcl_res) kcl_res = e;
        }

        for (int i = 0; i < ckt->dim; i++) {
            x[i] = x_try[i];
        }
        *kcl_res_out = kcl_res;

        int all_ok = 1;
        for (int i = 0; i < ckt->num_nodes; i++) {
            double ax = fabs(x[i]);
            double axn = fabs(x_next[i]);
            double tol = vntol + reltol * (ax > axn ? ax : axn);
            if (fabs(x_next[i] - x[i]) > tol && max_dv > tol) {
                all_ok = 0;
                break;
            }
        }
        if (all_ok && kcl_res < abstol * 100.0 && alpha == 1.0) {
            return 1;
        }
        if (kcl_res < 1e-11 && max_dv < 1e-7 && alpha == 1.0) {
            return 1;
        }
    }
    return 0;
}

DcSolveResult solve_dc_operating_point(const Circuit *ckt, const double *x_init) {
    DcSolveResult res;
    memset(&res, 0, sizeof(res));
    if (x_init) {
        for (int i = 0; i < ckt->dim; i++) res.x[i] = x_init[i];
    }

    int iters = 0;
    double kcl_res = 1.0;
    uint32_t rmask = 0;

    /* Direct damped Newton-Raphson at nominal Gmin = 1e-12 */
    int ok = newton_loop(ckt, 1e-12, 80, res.x,
                         res.prev_diode_vd, res.prev_mos_vgs, res.prev_mos_vds,
                         &kcl_res, &rmask, &iters);

    /* Gmin-stepping homotopy fallback if direct Newton struggled */
    if (!ok) {
        double g_steps[5] = { 1e-3, 1e-5, 1e-7, 1e-9, 1e-12 };
        for (int g = 0; g < 5; g++) {
            ok = newton_loop(ckt, g_steps[g], 50, res.x,
                             res.prev_diode_vd, res.prev_mos_vgs, res.prev_mos_vds,
                             &kcl_res, &rmask, &iters);
        }
    }

    res.converged = ok;
    res.total_iters = iters;
    res.max_kcl_res = kcl_res;
    res.region_mask = rmask;
    return res;
}
