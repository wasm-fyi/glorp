#include "tdoa.h"
#include <math.h>

static double lorentz4(const double a[4], const double b[4]) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2] - a[3] * b[3];
}

int solve_linear_4x4(double A[4][4], const double b[4], double x[4]) {
    double M[4][5];
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            M[r][c] = A[r][c];
        }
        M[r][4] = b[r];
    }

    for (int col = 0; col < 4; col++) {
        int piv = col;
        double best = fabs(M[col][col]);
        for (int r = col + 1; r < 4; r++) {
            double v = fabs(M[r][col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-14) {
            return 0;
        }
        if (piv != col) {
            for (int c = col; c < 5; c++) {
                double tmp = M[col][c];
                M[col][c] = M[piv][c];
                M[piv][c] = tmp;
            }
        }

        double inv = 1.0 / M[col][col];
        for (int r = col + 1; r < 4; r++) {
            double f = M[r][col] * inv;
            M[r][col] = 0.0;
            for (int c = col + 1; c < 5; c++) {
                M[r][c] -= f * M[col][c];
            }
        }
    }

    for (int r = 3; r >= 0; r--) {
        double sum = M[r][4];
        for (int c = r + 1; c < 4; c++) {
            sum -= M[r][c] * x[c];
        }
        x[r] = sum / M[r][r];
    }
    return 1;
}

static double eval_tdoa_residual_rms(const AnchorTable *table, const double *ranges_m, const double pos[4]) {
    double sum_sq = 0.0;
    for (int i = 0; i < table->count; i++) {
        double dx = pos[0] - table->anchors[i].x;
        double dy = pos[1] - table->anchors[i].y;
        double dz = pos[2] - table->anchors[i].z;
        double dist = sqrt(dx * dx + dy * dy + dz * dz);
        double res = (dist - pos[3]) - ranges_m[i];
        sum_sq += res * res;
    }
    return sqrt(sum_sq / (double)table->count);
}

int bancroft_init_tdoa(const AnchorTable *table, const double *ranges_m, const int idx4[4], TdoaSolution *out) {
    double B[4][4];
    double B2[4][4];
    double rhs_a[4];
    double rhs_1[4];
    double u[4];
    double v[4];

    for (int r = 0; r < 4; r++) {
        int id = idx4[r];
        if (id < 0 || id >= table->count) {
            out->valid = 0;
            return 0;
        }
        const UwbAnchor *anc = &table->anchors[id];
        double ri = ranges_m[id];
        B[r][0] = anc->x;
        B[r][1] = anc->y;
        B[r][2] = anc->z;
        B[r][3] = ri;
        B2[r][0] = anc->x;
        B2[r][1] = anc->y;
        B2[r][2] = anc->z;
        B2[r][3] = ri;
        rhs_a[r] = 0.5 * (anc->x * anc->x + anc->y * anc->y + anc->z * anc->z - ri * ri);
        rhs_1[r] = 0.5;
    }

    if (!solve_linear_4x4(B, rhs_a, u) || !solve_linear_4x4(B2, rhs_1, v)) {
        out->valid = 0;
        return 0;
    }

    /* Solve <u + lam*v, u + lam*v>_L = lam */
    double a = lorentz4(v, v);
    double b = 2.0 * lorentz4(u, v) - 1.0;
    double c = lorentz4(u, u);

    double cand[2][4];
    int n_cand = 0;

    if (fabs(a) < 1e-13) {
        if (fabs(b) > 1e-13) {
            double lam = -c / b;
            for (int k = 0; k < 4; k++) cand[0][k] = u[k] + lam * v[k];
            n_cand = 1;
        }
    } else {
        double disc = b * b - 4.0 * a * c;
        if (disc < 0.0 && disc > -1e-6) disc = 0.0;
        if (disc >= 0.0) {
            double sq = sqrt(disc);
            double lam1 = (-b + sq) / (2.0 * a);
            double lam2 = (-b - sq) / (2.0 * a);
            for (int k = 0; k < 4; k++) {
                cand[0][k] = u[k] + lam1 * v[k];
                cand[1][k] = u[k] + lam2 * v[k];
            }
            n_cand = 2;
        }
    }

    if (n_cand == 0) {
        out->valid = 0;
        return 0;
    }

    int best = 0;
    double best_score = 1e30;
    for (int k = 0; k < n_cand; k++) {
        double rms = eval_tdoa_residual_rms(table, ranges_m, cand[k]);
        /* Prefer physically meaningful positive range offset b > 0 */
        double penalty = (cand[k][3] < 0.0) ? 100.0 : 0.0;
        double score = rms + penalty;
        if (score < best_score) {
            best_score = score;
            best = k;
        }
    }

    out->x = cand[best][0];
    out->y = cand[best][1];
    out->z = cand[best][2];
    out->clock_range_m = cand[best][3];
    out->rms_residual_m = eval_tdoa_residual_rms(table, ranges_m, cand[best]);
    out->iterations = 0;
    out->valid = 1;
    return 1;
}

int gauss_newton_tdoa(const AnchorTable *table, const double *ranges_m, double huber_k, TdoaSolution *state) {
    if (!state || !state->valid || table->count < 4) {
        return 0;
    }

    double p[4] = { state->x, state->y, state->z, state->clock_range_m };
    double lambda = 1e-4;
    int iter = 0;

    for (; iter < 25; iter++) {
        double H[4][4] = { { 0 } };
        double g[4] = { 0 };
        double cost = 0.0;

        for (int i = 0; i < table->count; i++) {
            double dx = p[0] - table->anchors[i].x;
            double dy = p[1] - table->anchors[i].y;
            double dz = p[2] - table->anchors[i].z;
            double dist = sqrt(dx * dx + dy * dy + dz * dz);
            if (dist < 1e-6) dist = 1e-6;

            double r = (dist - p[3]) - ranges_m[i];
            double abs_r = fabs(r);
            double w = 1.0;
            if (huber_k > 0.0 && abs_r > huber_k) {
                w = huber_k / abs_r;
            }
            cost += 0.5 * w * r * r;

            /* 4-column hyperbolic Jacobian row [dx/d, dy/d, dz/d, -1] */
            double j[4] = { dx / dist, dy / dist, dz / dist, -1.0 };
            for (int a = 0; a < 4; a++) {
                g[a] -= w * j[a] * r;
                for (int b = 0; b < 4; b++) {
                    H[a][b] += w * j[a] * j[b];
                }
            }
        }

        for (int a = 0; a < 4; a++) {
            H[a][a] += lambda * (1.0 + H[a][a]);
        }

        double dp[4];
        if (!solve_linear_4x4(H, g, dp)) {
            lambda *= 10.0;
            continue;
        }

        double step_norm = sqrt(dp[0] * dp[0] + dp[1] * dp[1] + dp[2] * dp[2] + dp[3] * dp[3]);
        double p_try[4] = { p[0] + dp[0], p[1] + dp[1], p[2] + dp[2], p[3] + dp[3] };

        double new_cost = 0.0;
        for (int i = 0; i < table->count; i++) {
            double dx = p_try[0] - table->anchors[i].x;
            double dy = p_try[1] - table->anchors[i].y;
            double dz = p_try[2] - table->anchors[i].z;
            double dist = sqrt(dx * dx + dy * dy + dz * dz);
            if (dist < 1e-6) dist = 1e-6;
            double r = (dist - p_try[3]) - ranges_m[i];
            double abs_r = fabs(r);
            double w = (huber_k > 0.0 && abs_r > huber_k) ? (huber_k / abs_r) : 1.0;
            new_cost += 0.5 * w * r * r;
        }

        if (new_cost <= cost + 1e-12) {
            for (int k = 0; k < 4; k++) p[k] = p_try[k];
            lambda *= 0.3;
            if (lambda < 1e-9) lambda = 1e-9;
            if (step_norm < 1e-9) {
                iter++;
                break;
            }
        } else {
            lambda *= 5.0;
            if (lambda > 1e6) break;
        }
    }

    state->x = p[0];
    state->y = p[1];
    state->z = p[2];
    state->clock_range_m = p[3];
    state->rms_residual_m = eval_tdoa_residual_rms(table, ranges_m, p);
    state->iterations = iter;
    return 1;
}
