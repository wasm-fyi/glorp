module pcg_solver;

import math_pure;
import mesh_2d;
import fem_assemble;

@nogc nothrow:

struct PcgResult {
    int iters;
    double rel_res;
    double l2_norm;
    double energy_norm;
}

private void csrMatVec(const CsrSystem* sys, const double* x, double* y) {
    int n = sys.n;
    for (int i = 0; i < n; i++) {
        double sum = 0.0;
        int rs = sys.row_ptr[i];
        int re = sys.row_ptr[i + 1];
        for (int k = rs; k < re; k++) {
            sum += sys.val[k] * x[sys.col_idx[k]];
        }
        y[i] = sum;
    }
}

PcgResult solvePcg(const CsrSystem* sys, double* x, int max_iters) {
    __gshared double[MAX_NODES] r = 0.0;
    __gshared double[MAX_NODES] z = 0.0;
    __gshared double[MAX_NODES] p = 0.0;
    __gshared double[MAX_NODES] Ap = 0.0;

    int n = sys.n;
    double rhs_norm2 = 0.0;
    for (int i = 0; i < n; i++) {
        x[i] = (sys.is_bc[i] != 0) ? sys.bc_val[i] : 0.0;
        rhs_norm2 += sys.rhs[i] * sys.rhs[i];
    }

    csrMatVec(sys, x, Ap.ptr);
    double rz = 0.0;
    double r_norm2 = 0.0;
    for (int i = 0; i < n; i++) {
        r[i] = sys.rhs[i] - Ap[i];
        r_norm2 += r[i] * r[i];
        z[i] = r[i] / sys.diag[i];
        p[i] = z[i];
        rz += r[i] * z[i];
    }

    double tol2 = 1e-20 * (rhs_norm2 > 1.0 ? rhs_norm2 : 1.0);
    int iter = 0;
    for (; iter < max_iters; iter++) {
        if (r_norm2 <= tol2) break;

        csrMatVec(sys, p.ptr, Ap.ptr);
        double pAp = 0.0;
        for (int i = 0; i < n; i++) {
            pAp += p[i] * Ap[i];
        }
        if (absD(pAp) < 1e-30) break;

        double alpha = rz / pAp;
        double rz_next = 0.0;
        r_norm2 = 0.0;
        for (int i = 0; i < n; i++) {
            x[i] += alpha * p[i];
            r[i] -= alpha * Ap[i];
            r_norm2 += r[i] * r[i];
            z[i] = r[i] / sys.diag[i];
            rz_next += r[i] * z[i];
        }

        double beta = rz_next / (absD(rz) > 1e-30 ? rz : 1e-30);
        for (int i = 0; i < n; i++) {
            p[i] = z[i] + beta * p[i];
        }
        rz = rz_next;
    }

    // Compute L2 norm and energy norm x^T K x
    csrMatVec(sys, x, Ap.ptr);
    double l2 = 0.0;
    double en = 0.0;
    for (int i = 0; i < n; i++) {
        l2 += x[i] * x[i];
        en += x[i] * Ap[i];
    }

    PcgResult res;
    res.iters = iter;
    res.rel_res = sqrtD(r_norm2 / (rhs_norm2 > 1e-30 ? rhs_norm2 : 1.0));
    res.l2_norm = sqrtD(l2 / cast(double)n);
    res.energy_norm = sqrtD(absD(en));
    return res;
}
