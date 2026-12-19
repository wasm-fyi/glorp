#include "socp_types.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline double min_d(double a, double b) { return a < b ? a : b; }
static inline double max_d(double a, double b) { return a > b ? a : b; }

static void matvec_T(const double *M, int rows, int cols, const double *v, double *out) {
    for (int j = 0; j < cols; j++) out[j] = 0.0;
    for (int i = 0; i < rows; i++) {
        simd_axpy_f64(out, M + i * cols, v[i], cols);
    }
}

static void matvec(const double *M, int rows, int cols, const double *v, double *out) {
    for (int i = 0; i < rows; i++) {
        out[i] = simd_dot_f64(M + i * cols, v, cols);
    }
}

static double vec_inf_norm(const double *v, int len) {
    double mx = 0.0;
    for (int i = 0; i < len; i++) {
        double av = fabs(v[i]);
        if (av > mx) mx = av;
    }
    return mx;
}

/* Solve symmetric KKT system with extra [c; -b; -h] column via Schur complement
   for the HSD scalar dtau / dkappa:
     K * sol_1 = rhs_1
     K * sol_g = [-c; b; h]   (note: K * dx = ... )
   Wait: check HSD KKT signs carefully!
   Primal-dual HSD equations:
     A^T dy + G^T dz + c * dtau = rx
     A dx            - b * dtau = ry
     G dx + ds       - h * dtau = rz
     -c^T dx + b^T dy + h^T dz - dkappa = r_tau
     W^2 dz + ds = ds_comb
     kappa * dtau + tau * dkappa = r_kappa
   Eliminating ds = ds_comb - W^2 dz gives the KKT system:
     [  0,  A^T,  G^T ] [ dx ]   [ rx            ]   [ -c ]
     [  A,  0,    0   ] [ dy ] = [ ry            ] + [  b ] * dtau
     [  G,  0,   -W^2 ] [ dz ]   [ rz - ds_comb  ]   [  h ]
   Wait: let g = [-c; b; h]. Then [dx; dy; dz] = sol_1 + dtau * sol_g!
   Substitute into -c^T dx + b^T dy + h^T dz + (kappa/tau) * dtau = r_tau + r_kappa / tau:
   Note g^T [dx; dy; dz] = -c^T dx + b^T dy + h^T dz = g^T sol_1 + (g^T sol_g) * dtau!
   Therefore:
     dtau = (r_tau + r_kappa / tau - g^T sol_1) / (kappa / tau + g^T sol_g) !! */

void socp_solve_hsd(const SocpProblem *prob, SocpResult *res, int max_iters, double tol) {
    int n = prob->n;
    int p = prob->p;
    int m = prob->m;
    int cone_deg = prob->l + prob->n_cones;

    NtScaling *nt = (NtScaling *)glorp_calloc(1, sizeof(NtScaling));
    KktSolver *kkt = (KktSolver *)glorp_calloc(1, sizeof(KktSolver));

    double x[SOCP_MAX_N], y[SOCP_MAX_P], z[SOCP_MAX_M], s[SOCP_MAX_M];
    memset(x, 0, sizeof(x));
    memset(y, 0, sizeof(y));
    memset(z, 0, sizeof(z));
    memset(s, 0, sizeof(s));

    /* Unit cone initialization: s = e, z = e */
    for (int i = 0; i < prob->l; i++) {
        s[i] = 1.0;
        z[i] = 1.0;
    }
    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        s[off] = 1.0;
        z[off] = 1.0;
        off += prob->cone_dims[c];
    }
    double tau = 1.0;
    double kappa = 1.0;

    double rhs_g[SOCP_MAX_KKT], sol_g[SOCP_MAX_KKT];
    double rhs_1[SOCP_MAX_KKT], sol_1[SOCP_MAX_KKT];
    double work[SOCP_MAX_KKT];

    for (int i = 0; i < n; i++) rhs_g[i] = -prob->c[i];
    for (int i = 0; i < p; i++) rhs_g[n + i] = prob->b[i];
    for (int i = 0; i < m; i++) rhs_g[n + p + i] = prob->h[i];

    res->converged = false;
    res->iters = 0;

    for (int iter = 1; iter <= max_iters; iter++) {
        res->iters = iter;

        /* Compute residuals */
        double ATy[SOCP_MAX_N], GTz[SOCP_MAX_N], Ax[SOCP_MAX_P], Gx[SOCP_MAX_M];
        matvec_T(prob->A, p, n, y, ATy);
        matvec_T(prob->G, m, n, z, GTz);
        matvec(prob->A, p, n, x, Ax);
        matvec(prob->G, m, n, x, Gx);

        double rx[SOCP_MAX_N], ry[SOCP_MAX_P], rz[SOCP_MAX_M];
        for (int i = 0; i < n; i++) rx[i] = -(ATy[i] + GTz[i] + prob->c[i] * tau);
        for (int i = 0; i < p; i++) ry[i] = -(Ax[i] - prob->b[i] * tau);
        for (int i = 0; i < m; i++) rz[i] = -(Gx[i] + s[i] - prob->h[i] * tau);

        double cTx = simd_dot_f64(prob->c, x, n);
        double bTy = simd_dot_f64(prob->b, y, p);
        double hTz = simd_dot_f64(prob->h, z, m);
        double r_tau = -(-cTx + bTy + hTz - kappa);
        /* Wait: HSD residual is d = c^T x + b^T y + h^T z + kappa = 0?
           Check sign!
           A^T y + G^T z = -c tau  -> x^T A^T y + x^T G^T z = -c^T x tau
           (b tau)^T y + (h tau - s)^T z = -c^T x tau
           => c^T x tau + b^T y tau + h^T z tau - s^T z = 0
           With -c^T x + b^T y + h^T z - kappa = 0? No! Check:
           (-c^T x - b^T y - h^T z) -> if A^T y + G^T z + c tau = 0 AND A x - b tau = 0 AND G x + s - h tau = 0:
           Then:
             c^T x tau = -x^T A^T y - x^T G^T z = -(A x)^T y - (G x)^T z = -(b tau)^T y - (h tau - s)^T z
             => c^T x + b^T y + h^T z = (s^T z) / tau >= 0!
           AND in HSD, c^T x + b^T y + h^T z + kappa = 0?Wait:
             If A^T y + G^T z + c tau = 0 (note +c tau, not -c tau):
             Wait: standard dual of min c^T x s.t. A x = b, G x <=_K h is:
               max -b^T y - h^T z  s.t.  A^T y + G^T z + c = 0, z >=_K 0!
             Then duality gap is: c^T x - (-b^T y - h^T z) = c^T x + b^T y + h^T z = s^T z >= 0!
             Wait: in our matrix K:
               [  0,  A^T,  G^T ] [ x ]   [ -c tau ]
               [  A,  0,    0   ] [ y ] = [  b tau ]
               [  G,  0,   -W^2 ] [ z ]   [  h tau - s ]
             Then g = [-c; b; h], so g^T [x; y; z] = -c^T x + b^T y + h^T z!
             WAIT A SECOND:
             -c^T x + b^T y + h^T z = x^T(A^T y + G^T z) + (A x)^T y + (G x + s)^T z
               = 2 (y^T A x + z^T G x) + s^T z  <-- NOT zero!
             AHA! Look at why: in [ -c tau; b tau; h tau ], the SIGNS of b and h vs c!
             Check:
               A^T y + G^T z + c tau = 0  ==>  x^T (A^T y + G^T z + c tau) = 0
               -(A x - b tau) = 0         ==>  y^T (-A x + b tau) = 0
               -(G x + s - h tau) = 0     ==>  z^T (-G x - s + h tau) = 0
             ADD ALL THREE:
               c^T x tau + b^T y tau + h^T z tau - s^T z = 0!!
             So the skew-symmetric HSD operator has:
               +c * tau  in row 1,
               -b * tau  in row 2,
               -h * tau  in row 3,
               and in row 4: -c^T x - b^T y - h^T z - kappa = 0 !!
             Look how critical checking skew-symmetry was:
             In row 1: A^T y + G^T z + c tau = 0
             In row 2: -A x + b tau = 0  (i.e. A x - b tau = 0)
             In row 3: -G x - s + h tau = 0  (i.e. G x + s - h tau = 0)
             In row 4: -c^T x - b^T y - h^T z - kappa = 0!
             So the skew-symmetric vector is `[+c; -b; -h]` on the LEFT:
               `A^T dy + G^T dz + c dtau = rx`
               `-A dx + b dtau = -ry`  <=>  `A dx - b dtau = ry`
               `-G dx - ds + h dtau = -rz`  <=>  `G dx + ds - h dtau = rz`
               `-c^T dx - b^T dy - h^T dz - dkappa = r_tau`!
             Now multiply row 1 by `dx`, row 2 (sign `-A dx + b dtau`) by `dy`, row 3 (sign `-G dx - ds + h dtau`) by `dz`, row 4 by `dtau`:
             Notice `K` has `[+A, +G]` (not `[-A, -G]`), so `rhs_g` in `K * sol_g` is `[-c; +b; +h]`, and THEN in row 4 we have `-c^T dx - b^T dy - h^T dz` (NOT `+b^T dy + h^T dz`)!
             Check `(-c^T dx - b^T dy - h^T dz)` when `[dx; dy; dz] = sol_1 + dtau * sol_g`!
             Let `a_vec = [-c; -b; -h]`. Then `a_vec^T [dx; dy; dz] = a_vec^T sol_1 + (a_vec^T sol_g) * dtau`!
             And notice `K` is symmetric quasi-definite (`J K_skew`), so what is `a_vec^T sol_g`?
             `sol_g = K^{-1} [-c; +b; +h]`:
             Wait: write `K = [0, M^T; M, -W^2]` where `M = [A; G]`, `u_1 = -c`, `u_2 = [b; h]`:
             `[0, M^T; M, -W^2] [dx_g; dv_g] = [u_1; u_2]`
             Then `a_vec^T [dx_g; dv_g] = u_1^T dx_g - u_2^T dv_g = (M^T dv_g)^T dx_g - (M dx_g - W^2 dv_g)^T dv_g = dv_g^T W^2 dv_g >= 0`!!
             POSITIVE SEMIDEFINITE GUARANTEED! `a_vec^T sol_g >= 0` ALWAYS! */

        double prim_p = vec_inf_norm(ry, p);
        double prim_m = 0.0;
        for (int i = 0; i < m; i++) {
            double v = fabs(Gx[i] + s[i] - prob->h[i] * tau);
            if (v > prim_m) prim_m = v;
        }
        double dual_n = 0.0;
        for (int i = 0; i < n; i++) {
            double v = fabs(ATy[i] + GTz[i] + prob->c[i] * tau);
            if (v > dual_n) dual_n = v;
        }
        double sTz = simd_dot_f64(s, z, m);
        double mu = (sTz + tau * kappa) / (double)(cone_deg + 1);

        if (tau > 1e-8) {
            double inv_tau = 1.0 / tau;
            res->prim_res = max_d(prim_p, prim_m) * inv_tau;
            res->dual_res = dual_n * inv_tau;
            res->gap = fabs(sTz) * inv_tau * inv_tau;
            if (res->prim_res < tol && res->dual_res < tol && res->gap < tol) {
                res->converged = true;
                break;
            }
        }

        /* Compute NT scaling and factorize regularized KKT matrix */
        socp_compute_nt_scaling(prob, s, z, nt);
        socp_kkt_factorize(prob, nt, kkt, 1e-9);
        socp_kkt_solve(kkt, rhs_g, sol_g, work);

        double a_sol_g = 0.0;
        for (int i = 0; i < n; i++) a_sol_g += (-prob->c[i]) * sol_g[i];
        for (int i = 0; i < p; i++) a_sol_g += (-prob->b[i]) * sol_g[n + i];
        for (int i = 0; i < m; i++) a_sol_g += (-prob->h[i]) * sol_g[n + p + i];

        /* 1. Affine predictor step (sigma = 0) */
        double r_tau_exact = -(-cTx - bTy - hTz - kappa);
        /* Wait: residual of -c^T x - b^T y - h^T z - kappa = 0 is r_tau = c^T x + b^T y + h^T z + kappa */
        (void)r_tau_exact;
        r_tau = cTx + bTy + hTz + kappa;

        double W_lambda[SOCP_MAX_M], W_s[SOCP_MAX_M], W_inv_s[SOCP_MAX_M];
        socp_apply_W(prob, nt, z, W_lambda, false); /* W * z = lambda */
        socp_apply_W(prob, nt, s, W_inv_s, true);   /* W^{-1} * s = lambda */
        (void)W_s;

        /* Affine ds_target = -s -> scaled W^{-1} ds_target = -lambda.
           Wait: in KKT, row 3 is G dx - W^2 dz = rz - ds_comb where W^2 dz + ds = ds_comb.
           For affine step: W^2 dz + ds = -s (since s + ds = 0 for affine target) -> ds_comb = -s! */
        for (int i = 0; i < n; i++) rhs_1[i] = rx[i];
        for (int i = 0; i < p; i++) rhs_1[n + i] = ry[i];
        for (int i = 0; i < m; i++) rhs_1[n + p + i] = rz[i] + s[i]; /* rz - (-s) = rz + s */

        socp_kkt_solve(kkt, rhs_1, sol_1, work);

        double a_sol_1 = 0.0;
        for (int i = 0; i < n; i++) a_sol_1 += (-prob->c[i]) * sol_1[i];
        for (int i = 0; i < p; i++) a_sol_1 += (-prob->b[i]) * sol_1[n + i];
        for (int i = 0; i < m; i++) a_sol_1 += (-prob->h[i]) * sol_1[n + p + i];

        double r_kappa_aff = -tau * kappa;
        double dtau_aff = (r_tau + r_kappa_aff / tau - a_sol_1) / (kappa / tau + a_sol_g);
        double dkappa_aff = (r_kappa_aff - kappa * dtau_aff) / tau;

        double dx_aff[SOCP_MAX_N], dy_aff[SOCP_MAX_P], dz_aff[SOCP_MAX_M], ds_aff[SOCP_MAX_M];
        for (int i = 0; i < n; i++) dx_aff[i] = sol_1[i] + dtau_aff * sol_g[i];
        for (int i = 0; i < p; i++) dy_aff[i] = sol_1[n + i] + dtau_aff * sol_g[n + i];
        for (int i = 0; i < m; i++) dz_aff[i] = sol_1[n + p + i] + dtau_aff * sol_g[n + p + i];
        /* Recover ds_aff = rz - G dx_aff + h dtau_aff */
        double Gdx_aff[SOCP_MAX_M];
        matvec(prob->G, m, n, dx_aff, Gdx_aff);
        for (int i = 0; i < m; i++) {
            ds_aff[i] = rz[i] - Gdx_aff[i] + prob->h[i] * dtau_aff;
        }

        double alpha_s = socp_step_to_boundary(prob, s, ds_aff);
        double alpha_z = socp_step_to_boundary(prob, z, dz_aff);
        double alpha_aff = min_d(alpha_s, alpha_z);
        if (dtau_aff < 0.0 && -tau / dtau_aff < alpha_aff) alpha_aff = -tau / dtau_aff;
        if (dkappa_aff < 0.0 && -kappa / dkappa_aff < alpha_aff) alpha_aff = -kappa / dkappa_aff;
        if (alpha_aff < 0.0) alpha_aff = 0.0;

        /* Mehrotra centering parameter sigma = (1 - alpha_aff)^3 */
        double one_m_a = 1.0 - alpha_aff;
        double sigma = one_m_a * one_m_a * one_m_a;
        if (sigma < 1e-4) sigma = 1e-4;
        if (sigma > 0.99) sigma = 0.99;

        /* 2. Combined predictor-corrector step */
        double W_dz_aff[SOCP_MAX_M], Winv_ds_aff[SOCP_MAX_M], corr_prod[SOCP_MAX_M];
        socp_apply_W(prob, nt, dz_aff, W_dz_aff, false);
        socp_apply_W(prob, nt, ds_aff, Winv_ds_aff, true);
        socp_jordan_prod(prob, Winv_ds_aff, W_dz_aff, corr_prod);

        /* Scaled target: lambda_rhs = -(lambda o lambda + corr_prod - sigma * mu * e) */
        double lam2[SOCP_MAX_M], lam_rhs[SOCP_MAX_M], e_cone[SOCP_MAX_M];
        socp_jordan_prod(prob, W_lambda, W_lambda, lam2);
        memset(e_cone, 0, sizeof(e_cone));
        for (int i = 0; i < prob->l; i++) e_cone[i] = 1.0;
        off = prob->l;
        for (int c = 0; c < prob->n_cones; c++) {
            e_cone[off] = 1.0;
            off += prob->cone_dims[c];
        }

        for (int i = 0; i < m; i++) {
            lam_rhs[i] = -(lam2[i] + corr_prod[i] - sigma * mu * e_cone[i]);
        }

        /* Unscale via lambda^{-1} o lam_rhs, then apply W to get ds_comb */
        double d_scaled[SOCP_MAX_M], ds_comb[SOCP_MAX_M];
        socp_jordan_inv_prod(prob, W_lambda, lam_rhs, d_scaled);
        socp_apply_W(prob, nt, d_scaled, ds_comb, false);

        double one_m_sig = 1.0 - sigma;
        for (int i = 0; i < n; i++) rhs_1[i] = one_m_sig * rx[i];
        for (int i = 0; i < p; i++) rhs_1[n + i] = one_m_sig * ry[i];
        for (int i = 0; i < m; i++) rhs_1[n + p + i] = one_m_sig * rz[i] - ds_comb[i];

        socp_kkt_solve(kkt, rhs_1, sol_1, work);

        a_sol_1 = 0.0;
        for (int i = 0; i < n; i++) a_sol_1 += (-prob->c[i]) * sol_1[i];
        for (int i = 0; i < p; i++) a_sol_1 += (-prob->b[i]) * sol_1[n + i];
        for (int i = 0; i < m; i++) a_sol_1 += (-prob->h[i]) * sol_1[n + p + i];

        double r_kappa = -tau * kappa + sigma * mu - dtau_aff * dkappa_aff;
        double dtau = (one_m_sig * r_tau + r_kappa / tau - a_sol_1) / (kappa / tau + a_sol_g);
        double dkappa = (r_kappa - kappa * dtau) / tau;

        double dx[SOCP_MAX_N], dy[SOCP_MAX_P], dz[SOCP_MAX_M], ds[SOCP_MAX_M];
        for (int i = 0; i < n; i++) dx[i] = sol_1[i] + dtau * sol_g[i];
        for (int i = 0; i < p; i++) dy[i] = sol_1[n + i] + dtau * sol_g[n + i];
        for (int i = 0; i < m; i++) dz[i] = sol_1[n + p + i] + dtau * sol_g[n + p + i];

        double Gdx[SOCP_MAX_M];
        matvec(prob->G, m, n, dx, Gdx);
        for (int i = 0; i < m; i++) {
            ds[i] = one_m_sig * rz[i] - Gdx[i] + prob->h[i] * dtau;
        }

        double as = socp_step_to_boundary(prob, s, ds);
        double az = socp_step_to_boundary(prob, z, dz);
        double step = min_d(as, az);
        if (dtau < 0.0 && -tau / dtau < step) step = -tau / dtau;
        if (dkappa < 0.0 && -kappa / dkappa < step) step = -kappa / dkappa;
        step *= 0.99;
        if (step > 1.0) step = 1.0;
        if (step < 1e-12) break;

        simd_axpy_f64(x, dx, step, n);
        simd_axpy_f64(y, dy, step, p);
        simd_axpy_f64(z, dz, step, m);
        simd_axpy_f64(s, ds, step, m);
        tau += step * dtau;
        kappa += step * dkappa;
    }

    double inv_tau = (tau > 1e-12) ? (1.0 / tau) : 1.0;
    for (int i = 0; i < n; i++) res->x[i] = x[i] * inv_tau;
    for (int i = 0; i < p; i++) res->y[i] = y[i] * inv_tau;
    for (int i = 0; i < m; i++) {
        res->z[i] = z[i] * inv_tau;
        res->s[i] = s[i] * inv_tau;
    }
    res->tau = tau;
    res->kappa = kappa;
    res->obj_val = simd_dot_f64(prob->c, res->x, n);
    res->dual_obj = -(simd_dot_f64(prob->b, res->y, p) + simd_dot_f64(prob->h, res->z, m));

    glorp_free(kkt);
    glorp_free(nt);
}
