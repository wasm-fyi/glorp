#include "darcy.h"
#include "glorp_shim.h"
#include <math.h>

static double compute_x_section_flux(const DarcyGrid *g, int x_face) {
    double q = 0.0;
    int nx = g->nx;
    int nz = g->nz;
    for (int z = 0; z < nz; z++) {
        int idx = z * nx + x_face;
        double t = g->tx[idx];
        if (t > 0.0) {
            q += t * (g->head[idx] - g->head[idx + 1]);
        }
    }
    return q;
}

static void rb_sor_sweep(DarcyGrid *g, double omega, int iters, double tol,
                         int *out_iters, double *out_res) {
    int nx = g->nx;
    int nz = g->nz;
    double max_r = 0.0;
    int it = 0;

    for (; it < iters; it++) {
        for (int color = 0; color < 2; color++) {
            for (int z = 0; z < nz; z++) {
                int x_start = (z + color) & 1;
                for (int x = x_start; x < nx; x += 2) {
                    int idx = z * nx + x;
                    if (g->fixed[idx] || g->perm[idx] <= 0.0) continue;

                    double sum_t = 0.0;
                    double sum_th = 0.0;
                    if (x > 0) {
                        double t = g->tx[idx - 1];
                        sum_t += t;
                        sum_th += t * g->head[idx - 1];
                    }
                    if (x + 1 < nx) {
                        double t = g->tx[idx];
                        sum_t += t;
                        sum_th += t * g->head[idx + 1];
                    }
                    if (z > 0) {
                        double t = g->tz[idx - nx];
                        sum_t += t;
                        sum_th += t * g->head[idx - nx];
                    }
                    if (z + 1 < nz) {
                        double t = g->tz[idx];
                        sum_t += t;
                        sum_th += t * g->head[idx + nx];
                    }

                    if (sum_t > 0.0) {
                        double h_gs = sum_th / sum_t;
                        g->head[idx] += omega * (h_gs - g->head[idx]);
                    }
                }
            }
        }

        if ((it & 31) == 31 || it == iters - 1) {
            max_r = 0.0;
            for (int z = 0; z < nz; z++) {
                for (int x = 1; x < nx - 1; x++) {
                    int idx = z * nx + x;
                    if (g->fixed[idx] || g->perm[idx] <= 0.0) continue;

                    double flux = 0.0;
                    double sum_t = 0.0;
                    double t_w = g->tx[idx - 1];
                    double t_e = g->tx[idx];
                    flux += t_w * (g->head[idx - 1] - g->head[idx]);
                    flux += t_e * (g->head[idx + 1] - g->head[idx]);
                    sum_t += t_w + t_e;

                    if (z > 0) {
                        double t_s = g->tz[idx - nx];
                        flux += t_s * (g->head[idx - nx] - g->head[idx]);
                        sum_t += t_s;
                    }
                    if (z + 1 < nz) {
                        double t_n = g->tz[idx];
                        flux += t_n * (g->head[idx + nx] - g->head[idx]);
                        sum_t += t_n;
                    }
                    if (sum_t > 0.0) {
                        double r = fabs(flux) / sum_t;
                        if (r > max_r) max_r = r;
                    }
                }
            }
            if (max_r < tol) {
                it++;
                break;
            }
        }
    }

    if (out_iters) *out_iters = it;
    if (out_res) *out_res = max_r;
}

/* Nested coarse-to-fine solve when dimensions are divisible by 2 */
static void nested_init(DarcyGrid *fine, double omega) {
    if (fine->nx < 16 || fine->nz < 12 || (fine->nx & 1) || (fine->nz & 1)) {
        rb_sor_sweep(fine, omega, 400, 1e-8, NULL, NULL);
        return;
    }

    int cnx = fine->nx / 2;
    int cnz = fine->nz / 2;
    DarcyGrid *coarse = darcy_create(cnx, cnz, fine->dx * 2.0, fine->dz * 2.0,
                                     fine->h_left, fine->h_right);

    for (int cz = 0; cz < cnz; cz++) {
        for (int cx = 0; cx < cnx; cx++) {
            int cidx = cz * cnx + cx;
            double sum_k = 0.0;
            int cnt = 0;
            double sum_h = 0.0;
            uint8_t is_fixed = 0;
            for (int dz = 0; dz < 2; dz++) {
                for (int dx = 0; dx < 2; dx++) {
                    int fx = cx * 2 + dx;
                    int fz = cz * 2 + dz;
                    int fidx = fz * fine->nx + fx;
                    if (fine->perm[fidx] > 0.0) {
                        sum_k += fine->perm[fidx];
                        cnt++;
                    }
                    sum_h += fine->head[fidx];
                    if (fine->fixed[fidx]) is_fixed = 1;
                }
            }
            coarse->perm[cidx] = (cnt > 0) ? (sum_k / (double)cnt) : 0.0;
            coarse->fixed[cidx] = is_fixed;
            if (cx == 0 && coarse->perm[cidx] > 0.0) {
                coarse->head[cidx] = coarse->h_left;
                coarse->fixed[cidx] = 1;
            } else if (cx == cnx - 1 && coarse->perm[cidx] > 0.0) {
                coarse->head[cidx] = coarse->h_right;
                coarse->fixed[cidx] = 1;
            } else {
                coarse->head[cidx] = sum_h * 0.25;
            }
        }
    }
    darcy_build_harmonic_faces(coarse);
    nested_init(coarse, 1.80);
    rb_sor_sweep(coarse, 1.82, 800, 1e-8, NULL, NULL);

    for (int fz = 0; fz < fine->nz; fz++) {
        double czf = ((double)fz + 0.5) * 0.5 - 0.5;
        if (czf < 0.0) czf = 0.0;
        if (czf > (double)(cnz - 1)) czf = (double)(cnz - 1);
        int z0 = (int)czf;
        int z1 = (z0 + 1 < cnz) ? z0 + 1 : z0;
        double sz = czf - (double)z0;

        for (int fx = 0; fx < fine->nx; fx++) {
            int fidx = fz * fine->nx + fx;
            if (fine->fixed[fidx] || fine->perm[fidx] <= 0.0) continue;

            double cxf = ((double)fx + 0.5) * 0.5 - 0.5;
            if (cxf < 0.0) cxf = 0.0;
            if (cxf > (double)(cnx - 1)) cxf = (double)(cnx - 1);
            int x0 = (int)cxf;
            int x1 = (x0 + 1 < cnx) ? x0 + 1 : x0;
            double sx = cxf - (double)x0;

            double h00 = coarse->head[z0 * cnx + x0];
            double h10 = coarse->head[z0 * cnx + x1];
            double h01 = coarse->head[z1 * cnx + x0];
            double h11 = coarse->head[z1 * cnx + x1];
            double h0 = h00 + sx * (h10 - h00);
            double h1 = h01 + sx * (h11 - h01);
            fine->head[fidx] = h0 + sz * (h1 - h0);
        }
    }
}

DarcySolveStats darcy_solve_rb_sor(DarcyGrid *g, double omega, double tol, int max_iters) {
    DarcySolveStats stats = { 0, 0.0, 0.0, 0.0, 0.0, 0.0 };

    nested_init(g, omega);
    rb_sor_sweep(g, omega, max_iters, tol, &stats.iters, &stats.max_residual);

    stats.q_in = compute_x_section_flux(g, 0);
    stats.q_mid = compute_x_section_flux(g, g->nx / 2);
    stats.q_out = compute_x_section_flux(g, g->nx - 2);
    double denom = fabs(stats.q_in) + 1e-18;
    double err1 = fabs(stats.q_in - stats.q_out) / denom;
    double err2 = fabs(stats.q_in - stats.q_mid) / denom;
    stats.flux_rel_err = (err1 > err2) ? err1 : err2;
    return stats;
}
