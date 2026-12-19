#include "vof_types.hpp"

static inline double clamp01(double x) {
    return x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x);
}

static inline double fabsd(double x) { return x < 0.0 ? -x : x; }

// Exact Scardovelli-Zaleski (2000) 2D area inside [0,1]^2 below line m1*x + m2*y = alpha
// Assumes m1 >= 0, m2 > 0, m1 + m2 = 1.0 (or general positive m1, m2)
static double area_below_line_canonical(double m1, double m2, double alpha) {
    if (alpha <= 0.0) return 0.0;
    if (alpha >= m1 + m2) return 1.0;
    if (m1 <= 1.0e-13) {
        return clamp01(alpha / m2);
    }
    if (alpha < m1) {
        return (alpha * alpha) / (2.0 * m1 * m2);
    }
    if (alpha <= m2) {
        return (alpha - 0.5 * m1) / m2;
    }
    double rem = m1 + m2 - alpha;
    return 1.0 - (rem * rem) / (2.0 * m1 * m2);
}

// Inverse: find alpha such that area_below_line_canonical(m1, m2, alpha) == vol in (0, 1)
static double solve_alpha_canonical(double m1, double m2, double vol) {
    if (vol <= 0.0) return 0.0;
    if (vol >= 1.0) return m1 + m2;
    if (m1 <= 1.0e-13) return vol * m2;
    double v1 = m1 / (2.0 * m2);
    if (vol < v1) {
        return sqrt(2.0 * m1 * m2 * vol);
    }
    double v2 = 1.0 - v1;
    if (vol <= v2) {
        return m2 * vol + 0.5 * m1;
    }
    return m1 + m2 - sqrt(2.0 * m1 * m2 * (1.0 - vol));
}

// Exact clipped area of line nx*x + ny*y <= alpha intersected with sub-rectangle [x0,x1] x [y0,y1] in [0,1]^2
double plic_subcell_area(double nx, double ny, double alpha, double x0, double x1, double y0, double y1) {
    double dx = x1 - x0;
    double dy = y1 - y0;
    if (dx <= 1.0e-14 || dy <= 1.0e-14) return 0.0;

    // Map sub-rectangle to [0,1]^2: x = x0 + dx * u, y = y0 + dy * v
    double ax = nx * dx;
    double ay = ny * dy;
    double rhs = alpha - nx * x0 - ny * y0;

    // Reflect negative normal components so m1, m2 >= 0
    if (ax < 0.0) {
        rhs -= ax;
        ax = -ax;
    }
    if (ay < 0.0) {
        rhs -= ay;
        ay = -ay;
    }
    if (ax + ay <= 1.0e-15) {
        return (rhs >= 0.0) ? dx * dy : 0.0;
    }
    double frac;
    if (ax <= ay) {
        frac = area_below_line_canonical(ax, ay, rhs);
    } else {
        frac = area_below_line_canonical(ay, ax, rhs);
    }
    return frac * dx * dy;
}

static void solve_plane_for_cell(double nx, double ny, double vol, CellPlane *out) {
    double len = sqrt(nx * nx + ny * ny);
    if (len < 1.0e-14) {
        out->nx = 1.0;
        out->ny = 0.0;
        out->alpha = vol;
        return;
    }
    double ux = nx / len;
    double uy = ny / len;

    // Solve in reflected positive octant, then transform intercept back to [0,1]^2
    double ax = fabsd(ux);
    double ay = fabsd(uy);
    double alpha_pos = (ax <= ay)
        ? solve_alpha_canonical(ax, ay, vol)
        : solve_alpha_canonical(ay, ax, vol);

    double alpha = alpha_pos;
    if (ux < 0.0) alpha += ux; // ux * (1 - x) = -ux*x + ux
    if (uy < 0.0) alpha += uy;
    out->nx = ux;
    out->ny = uy;
    out->alpha = alpha;
}

static double evaluate_elvira_error(const VofGrid *g, int i, int j, const CellPlane &cand) {
    // Evaluate volume fraction discrepancy across 3x3 neighborhood using relaxed-SIMD accumulation
    double err_sq = 0.0;
    for (int dj = -1; dj <= 1; dj++) {
        int jj = j + dj;
        if (jj < 0) jj = 0;
        if (jj >= N) jj = N - 1;
        for (int di = -1; di <= 1; di++) {
            int ii = i + di;
            if (ii < 0) ii = 0;
            if (ii >= N) ii = N - 1;
            double pred = plic_subcell_area(
                cand.nx, cand.ny, cand.alpha,
                (double)di, (double)(di + 1),
                (double)dj, (double)(dj + 1));
            double diff = pred - g->c[jj * N + ii];
            // Relaxed-SIMD FMA for 2-wide error accumulation
            v128_t vd = wasm_f64x2_make(diff, 0.0);
            v128_t vacc = wasm_f64x2_make(err_sq, 0.0);
            vacc = wasm_f64x2_relaxed_madd(vd, vd, vacc);
            err_sq = wasm_f64x2_extract_lane(vacc, 0);
        }
    }
    return err_sq;
}

void reconstruct_plic_elvira(VofGrid *g) {
    for (int j = 0; j < N; j++) {
        int jm = (j > 0) ? j - 1 : 0;
        int jp = (j + 1 < N) ? j + 1 : N - 1;
        for (int i = 0; i < N; i++) {
            int idx = j * N + i;
            double c = g->c[idx];
            if (c <= 1.0e-12) {
                g->planes[idx] = {0.0, 1.0, -1.0};
                continue;
            }
            if (c >= 1.0 - 1.0e-12) {
                g->planes[idx] = {0.0, 1.0, 2.0};
                continue;
            }

            int im = (i > 0) ? i - 1 : 0;
            int ip = (i + 1 < N) ? i + 1 : N - 1;

            // Youngs 3x3 finite-difference normal (pointing outward from fluid)
            double c00 = g->c[jm * N + im], c10 = g->c[jm * N + i], c20 = g->c[jm * N + ip];
            double c01 = g->c[j  * N + im],                         c21 = g->c[j  * N + ip];
            double c02 = g->c[jp * N + im], c12 = g->c[jp * N + i], c22 = g->c[jp * N + ip];

            double dcx = (c20 + 2.0 * c21 + c22) - (c00 + 2.0 * c01 + c02);
            double dcy = (c02 + 2.0 * c12 + c22) - (c00 + 2.0 * c10 + c20);

            // Column sums and row sums for ELVIRA 6-slope candidates
            double col_l = c00 + c01 + c02;
            double col_m = c10 + c + c12;
            double col_r = c20 + c21 + c22;
            double row_b = c00 + c10 + c20;
            double row_m = c01 + c + c21;
            double row_t = c02 + c12 + c22;

            double cand_nx[7] = {
                -dcx,
                -(col_r - col_l) * 0.5,
                -(col_m - col_l),
                -(col_r - col_m),
                -(dcx >= 0.0 ? 1.0 : -1.0) * fabsd(row_b - row_t) * 0.0 + (-dcx),
                -(dcx >= 0.0 ? 1.0 : -1.0),
                -(dcx >= 0.0 ? 1.0 : -1.0),
            };
            double cand_ny[7] = {
                -dcy,
                -(dcy >= 0.0 ? 1.0 : -1.0),
                -(dcy >= 0.0 ? 1.0 : -1.0),
                -(dcy >= 0.0 ? 1.0 : -1.0),
                -(row_t - row_b) * 0.5,
                -(row_m - row_b),
                -(row_t - row_m),
            };
            // Refine vertical/horizontal candidates to match exact ELVIRA slopes
            double sx_c = (col_r - col_l) * 0.5;
            double sx_l = col_m - col_l;
            double sx_r = col_r - col_m;
            double sy_c = (row_t - row_b) * 0.5;
            double sy_b = row_m - row_b;
            double sy_t = row_t - row_m;
            double sgn_x = (dcx > 0.0) ? -1.0 : 1.0;
            double sgn_y = (dcy > 0.0) ? -1.0 : 1.0;
            cand_nx[1] = -sx_c; cand_ny[1] = sgn_y;
            cand_nx[2] = -sx_l; cand_ny[2] = sgn_y;
            cand_nx[3] = -sx_r; cand_ny[3] = sgn_y;
            cand_nx[4] = sgn_x; cand_ny[4] = -sy_c;
            cand_nx[5] = sgn_x; cand_ny[5] = -sy_b;
            cand_nx[6] = sgn_x; cand_ny[6] = -sy_t;

            CellPlane best;
            solve_plane_for_cell(cand_nx[0], cand_ny[0], c, &best);
            double best_err = evaluate_elvira_error(g, i, j, best);

            for (int k = 1; k < 7; k++) {
                CellPlane trial;
                solve_plane_for_cell(cand_nx[k], cand_ny[k], c, &trial);
                double err = evaluate_elvira_error(g, i, j, trial);
                if (err < best_err) {
                    best_err = err;
                    best = trial;
                }
            }
            g->planes[idx] = best;
        }
    }
}
