#include "socp_types.h"
#include <math.h>

static inline double soc_norm1(const double *u, int k) {
    if (k <= 1) return 0.0;
    return sqrt(simd_dot_f64(u + 1, u + 1, k - 1));
}

static inline double soc_det_sqrt(const double *u, int k) {
    double n1 = soc_norm1(u, k);
    double d = (u[0] - n1) * (u[0] + n1);
    return d > 1e-30 ? sqrt(d) : 1e-15;
}

void socp_jordan_prod(const SocpProblem *prob, const double *u, const double *v, double *out) {
    int l = prob->l;
    for (int i = 0; i < l; i++) {
        out[i] = u[i] * v[i];
    }
    int off = l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *uc = u + off;
        const double *vc = v + off;
        double *oc = out + off;
        oc[0] = simd_dot_f64(uc, vc, k);
        double u0 = uc[0];
        double v0 = vc[0];
        for (int i = 1; i < k; i++) {
            oc[i] = u0 * vc[i] + v0 * uc[i];
        }
        off += k;
    }
}

/* Compute u^{-1} o v across product cone */
void socp_jordan_inv_prod(const SocpProblem *prob, const double *u, const double *v, double *out) {
    int l = prob->l;
    for (int i = 0; i < l; i++) {
        double ui = fabs(u[i]) > 1e-15 ? u[i] : 1e-15;
        out[i] = v[i] / ui;
    }
    int off = l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *uc = u + off;
        const double *vc = v + off;
        double *oc = out + off;

        double u0 = uc[0];
        double n1_sq = simd_dot_f64(uc + 1, uc + 1, k - 1);
        double det = u0 * u0 - n1_sq;
        if (det < 1e-24) det = 1e-24;
        double v0 = vc[0];
        double u1v1 = simd_dot_f64(uc + 1, vc + 1, k - 1);

        oc[0] = (u0 * v0 - u1v1) / det;
        double coeff = (u1v1 / det - v0 / u0);
        /* Wait: exact (u^{-1} o v)_1 = (det * v_1 - (u0*v0 - u1^T v1)? Check:
           In Q_k, L(u)^{-1} v:
           L(u) = [ u0, u1^T; u1, u0 I ]
           (L(u)^{-1} v)_0 = (u0 * v0 - u1^T v1) / det
           (L(u)^{-1} v)_1 = (v_1 - (L(u)^{-1} v)_0 * u_1) / u0
           Check: u0 * res_1 + res_0 * u_1 = v_1! Exact and avoids cancellation! */
        (void)coeff;
        double inv_u0 = 1.0 / (fabs(u0) > 1e-15 ? u0 : 1e-15);
        double r0 = oc[0];
        for (int i = 1; i < k; i++) {
            oc[i] = (vc[i] - r0 * uc[i]) * inv_u0;
        }
        off += k;
    }
}

/* Exact ECOS-style step to cone boundary: max alpha in [0, 1] s.t. u + alpha * du in K */
double socp_step_to_boundary(const SocpProblem *prob, const double *u, const double *du) {
    double alpha = 1.0;

    for (int i = 0; i < prob->l; i++) {
        if (du[i] < 0.0) {
            double cand = -u[i] / du[i];
            if (cand < alpha) alpha = cand;
        }
    }

    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *uc = u + off;
        const double *duc = du + off;

        double u0 = uc[0];
        double du0 = duc[0];
        double u1_sq = simd_dot_f64(uc + 1, uc + 1, k - 1);
        double du1_sq = simd_dot_f64(duc + 1, duc + 1, k - 1);
        double u1_du1 = simd_dot_f64(uc + 1, duc + 1, k - 1);

        /* Spectral eigenvalues of u: lam = u0 +- ||u1||
           Compute rho = L(u)^{-1/2} du or directly solve quadratic:
           (u0 + a * du0)^2 - ||u1 + a * du1||^2 = 0 with u0 + a * du0 >= 0 */
        double A_q = du0 * du0 - du1_sq;
        double B_q = 2.0 * (u0 * du0 - u1_du1);
        double C_q = u0 * u0 - u1_sq;

        if (du0 < 0.0) {
            double a_zero = -u0 / du0;
            if (a_zero < alpha) alpha = a_zero;
        }

        if (C_q > 0.0) {
            double disc = B_q * B_q - 4.0 * A_q * C_q;
            if (disc >= 0.0) {
                double sq = sqrt(disc);
                /* Check roots of A_q a^2 + B_q a + C_q = 0 */
                if (fabs(A_q) > 1e-18) {
                    double r1 = (-B_q - sq) / (2.0 * A_q);
                    double r2 = (-B_q + sq) / (2.0 * A_q);
                    if (r1 > 0.0 && (u0 + r1 * du0) >= -1e-12 && r1 < alpha) alpha = r1;
                    if (r2 > 0.0 && (u0 + r2 * du0) >= -1e-12 && r2 < alpha) alpha = r2;
                } else if (B_q < -1e-18) {
                    double r = -C_q / B_q;
                    if (r > 0.0 && r < alpha) alpha = r;
                }
            }
        }
        off += k;
    }

    if (alpha < 0.0) alpha = 0.0;
    return alpha;
}

void socp_compute_nt_scaling(const SocpProblem *prob, const double *s, const double *z, NtScaling *nt) {
    for (int i = 0; i < prob->l; i++) {
        double si = s[i] > 1e-15 ? s[i] : 1e-15;
        double zi = z[i] > 1e-15 ? z[i] : 1e-15;
        double d = sqrt(si / zi);
        nt->d_l[i] = d;
        nt->d_l_inv[i] = 1.0 / d;
    }

    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *sc = s + off;
        const double *zc = z + off;
        double *wc = nt->w_bar + off;

        double ds = soc_det_sqrt(sc, k);
        double dz = soc_det_sqrt(zc, k);
        double eta = sqrt(ds / dz);
        nt->eta[c] = eta;
        nt->eta_inv[c] = 1.0 / eta;

        double inv_ds = 1.0 / ds;
        double inv_dz = 1.0 / dz;

        double dot_hat = 0.0;
        for (int i = 0; i < k; i++) {
            dot_hat += (sc[i] * inv_ds) * (zc[i] * inv_dz);
        }
        double gamma_sq = 0.5 * (1.0 + dot_hat);
        if (gamma_sq < 1.0) gamma_sq = 1.0;
        double inv_2g = 0.5 / sqrt(gamma_sq);

        wc[0] = (sc[0] * inv_ds + zc[0] * inv_dz) * inv_2g;
        for (int i = 1; i < k; i++) {
            wc[i] = (sc[i] * inv_ds - zc[i] * inv_dz) * inv_2g;
        }
        off += k;
    }
}

void socp_apply_W(const SocpProblem *prob, const NtScaling *nt, const double *u, double *out, bool inv) {
    for (int i = 0; i < prob->l; i++) {
        out[i] = (inv ? nt->d_l_inv[i] : nt->d_l[i]) * u[i];
    }

    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *wc = nt->w_bar + off;
        const double *uc = u + off;
        double *oc = out + off;

        double a = wc[0];
        double scale = inv ? nt->eta_inv[c] : nt->eta[c];
        double bTu = simd_dot_f64(wc + 1, uc + 1, k - 1);
        double u0_s = inv ? -uc[0] : uc[0];
        double b_coeff = u0_s + bTu / (1.0 + a);

        oc[0] = scale * (a * uc[0] + (inv ? -bTu : bTu));
        for (int i = 1; i < k; i++) {
            oc[i] = scale * (uc[i] + b_coeff * wc[i]);
        }
        off += k;
    }
}

void socp_fill_W2_block(const SocpProblem *prob, const NtScaling *nt, double *K, int stride, int offset, double reg) {
    for (int i = 0; i < prob->l; i++) {
        int r = offset + i;
        K[r * stride + r] = -(nt->d_l[i] * nt->d_l[i] + reg);
    }

    int off = prob->l;
    for (int c = 0; c < prob->n_cones; c++) {
        int k = prob->cone_dims[c];
        const double *wc = nt->w_bar + off;
        double eta2 = nt->eta[c] * nt->eta[c];
        double a = wc[0];

        int r0 = offset + off;
        K[r0 * stride + r0] = -(eta2 * (2.0 * a * a - 1.0) + reg);
        for (int j = 1; j < k; j++) {
            double v = -eta2 * (2.0 * a * wc[j]);
            K[r0 * stride + (r0 + j)] = v;
            K[(r0 + j) * stride + r0] = v;
        }
        for (int i = 1; i < k; i++) {
            for (int j = i; j < k; j++) {
                double v = -eta2 * (2.0 * wc[i] * wc[j] + (i == j ? 1.0 : 0.0)) - (i == j ? reg : 0.0);
                K[(r0 + i) * stride + (r0 + j)] = v;
                K[(r0 + j) * stride + (r0 + i)] = v;
            }
        }
        off += k;
    }
}
