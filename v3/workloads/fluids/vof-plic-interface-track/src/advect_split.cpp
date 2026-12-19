#include "vof_types.hpp"

static inline double clamp01(double x) {
    return x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x);
}

// Conservative 1D X-sweep with Weymouth-Yue / Puckett geometric PLIC fluxing
static void sweep_x(VofGrid *g, double dt_dx) {
    memset(g->flux_x, 0, sizeof(g->flux_x));

    for (int j = 0; j < N; j++) {
        for (int i = 1; i < N; i++) {
            double u_face = g->u[j * (N + 1) + i];
            double cfl = u_face * dt_dx;
            if (cfl > 0.0) {
                if (cfl > 0.95) cfl = 0.95;
                int donor = j * N + (i - 1);
                double cd = g->c[donor];
                if (cd <= 1.0e-12) {
                    g->flux_x[j * (N + 1) + i] = 0.0;
                } else if (cd >= 1.0 - 1.0e-12) {
                    g->flux_x[j * (N + 1) + i] = cfl;
                } else {
                    const CellPlane &pl = g->planes[donor];
                    g->flux_x[j * (N + 1) + i] = plic_subcell_area(
                        pl.nx, pl.ny, pl.alpha, 1.0 - cfl, 1.0, 0.0, 1.0);
                }
            } else if (cfl < 0.0) {
                double acfl = -cfl;
                if (acfl > 0.95) acfl = 0.95;
                int donor = j * N + i;
                double cd = g->c[donor];
                if (cd <= 1.0e-12) {
                    g->flux_x[j * (N + 1) + i] = 0.0;
                } else if (cd >= 1.0 - 1.0e-12) {
                    g->flux_x[j * (N + 1) + i] = -acfl;
                } else {
                    const CellPlane &pl = g->planes[donor];
                    g->flux_x[j * (N + 1) + i] = -plic_subcell_area(
                        pl.nx, pl.ny, pl.alpha, 0.0, acfl, 0.0, 1.0);
                }
            }
        }
    }

    for (int j = 0; j < N; j++) {
        for (int i = 0; i < N; i++) {
            int idx = j * N + i;
            double f_l = g->flux_x[j * (N + 1) + i];
            double f_r = g->flux_x[j * (N + 1) + (i + 1)];
            double du = (g->u[j * (N + 1) + (i + 1)] - g->u[j * (N + 1) + i]) * dt_dx;
            // Conservative update + dilation source term for split divergence-free stability
            double c_new = g->c[idx] - (f_r - f_l) + g->c_tmp[idx] * du;
            g->c[idx] = clamp01(c_new);
        }
    }
}

static void sweep_y(VofGrid *g, double dt_dy) {
    memset(g->flux_y, 0, sizeof(g->flux_y));

    for (int j = 1; j < N; j++) {
        for (int i = 0; i < N; i++) {
            double v_face = g->v[j * N + i];
            double cfl = v_face * dt_dy;
            if (cfl > 0.0) {
                if (cfl > 0.95) cfl = 0.95;
                int donor = (j - 1) * N + i;
                double cd = g->c[donor];
                if (cd <= 1.0e-12) {
                    g->flux_y[j * N + i] = 0.0;
                } else if (cd >= 1.0 - 1.0e-12) {
                    g->flux_y[j * N + i] = cfl;
                } else {
                    const CellPlane &pl = g->planes[donor];
                    g->flux_y[j * N + i] = plic_subcell_area(
                        pl.nx, pl.ny, pl.alpha, 0.0, 1.0, 1.0 - cfl, 1.0);
                }
            } else if (cfl < 0.0) {
                double acfl = -cfl;
                if (acfl > 0.95) acfl = 0.95;
                int donor = j * N + i;
                double cd = g->c[donor];
                if (cd <= 1.0e-12) {
                    g->flux_y[j * N + i] = 0.0;
                } else if (cd >= 1.0 - 1.0e-12) {
                    g->flux_y[j * N + i] = -acfl;
                } else {
                    const CellPlane &pl = g->planes[donor];
                    g->flux_y[j * N + i] = -plic_subcell_area(
                        pl.nx, pl.ny, pl.alpha, 0.0, 1.0, 0.0, acfl);
                }
            }
        }
    }

    for (int j = 0; j < N; j++) {
        for (int i = 0; i < N; i++) {
            int idx = j * N + i;
            double f_b = g->flux_y[j * N + i];
            double f_t = g->flux_y[(j + 1) * N + i];
            double dv = (g->v[(j + 1) * N + i] - g->v[j * N + i]) * dt_dy;
            double c_new = g->c[idx] - (f_t - f_b) + g->c_tmp[idx] * dv;
            g->c[idx] = clamp01(c_new);
        }
    }
}

void advect_plic_strang(VofGrid *g, double dt, int step) {
    double dt_h = dt * (double)N;
    // Save Weymouth-Yue centered binary mask for split divergence correction
    for (int idx = 0; idx < NCELLS; idx++) {
        g->c_tmp[idx] = (g->c[idx] >= 0.5) ? 1.0 : 0.0;
    }

    if ((step & 1) == 0) {
        reconstruct_plic_elvira(g);
        sweep_x(g, dt_h);
        reconstruct_plic_elvira(g);
        sweep_y(g, dt_h);
    } else {
        reconstruct_plic_elvira(g);
        sweep_y(g, dt_h);
        reconstruct_plic_elvira(g);
        sweep_x(g, dt_h);
    }
}

static void init_circle_vof(VofGrid *g, double cx, double cy, double r) {
    const int SUB = 8;
    const double inv_sub = 1.0 / (double)SUB;
    const double inv_area = 1.0 / (double)(SUB * SUB);
    const double h = 1.0 / (double)N;
    const double r2 = r * r;

    for (int j = 0; j < N; j++) {
        for (int i = 0; i < N; i++) {
            int inside = 0;
            for (int sy = 0; sy < SUB; sy++) {
                double y = ((double)j + ((double)sy + 0.5) * inv_sub) * h;
                double dy = y - cy;
                for (int sx = 0; sx < SUB; sx++) {
                    double x = ((double)i + ((double)sx + 0.5) * inv_sub) * h;
                    double dx = x - cx;
                    if (dx * dx + dy * dy <= r2) inside++;
                }
            }
            double val = (double)inside * inv_area;
            g->c[j * N + i] = val;
            g->c_init[j * N + i] = val;
        }
    }
}

static void init_zalesak_disk_vof(VofGrid *g, double cx, double cy, double r, double slot_w, double slot_top) {
    const int SUB = 8;
    const double inv_sub = 1.0 / (double)SUB;
    const double inv_area = 1.0 / (double)(SUB * SUB);
    const double h = 1.0 / (double)N;
    const double r2 = r * r;
    const double half_w = 0.5 * slot_w;

    for (int j = 0; j < N; j++) {
        for (int i = 0; i < N; i++) {
            int inside = 0;
            for (int sy = 0; sy < SUB; sy++) {
                double y = ((double)j + ((double)sy + 0.5) * inv_sub) * h;
                double dy = y - cy;
                for (int sx = 0; sx < SUB; sx++) {
                    double x = ((double)i + ((double)sx + 0.5) * inv_sub) * h;
                    double dx = x - cx;
                    bool in_disk = (dx * dx + dy * dy <= r2);
                    bool in_slot = (fabs(dx) <= half_w) && (y <= slot_top);
                    if (in_disk && !in_slot) inside++;
                }
            }
            double val = (double)inside * inv_area;
            g->c[j * N + i] = val;
            g->c_init[j * N + i] = val;
        }
    }
}

static void compute_diagnostics(const VofGrid *g, VofDiagnostics *diag) {
    double m0 = 0.0, m1 = 0.0, l1 = 0.0;
    double cmin = 1.0, cmax = 0.0;
    for (int idx = 0; idx < NCELLS; idx++) {
        m0 += g->c_init[idx];
        m1 += g->c[idx];
        l1 += fabs(g->c[idx] - g->c_init[idx]);
        if (g->c[idx] < cmin) cmin = g->c[idx];
        if (g->c[idx] > cmax) cmax = g->c[idx];
    }
    double h2 = 1.0 / (double)(N * N);
    diag->initial_mass = m0 * h2;
    diag->final_mass = m1 * h2;
    diag->mass_rel_err = (m0 > 0.0) ? fabs(m1 - m0) / m0 : 0.0;
    diag->l1_shape_err = l1 * h2;
    diag->min_c = cmin;
    diag->max_c = cmax;
}

void run_rider_kothe_vortex(VofGrid *g, VofDiagnostics *diag) {
    memset(g, 0, sizeof(VofGrid));
    init_circle_vof(g, 0.5, 0.75, 0.15);

    const double T = 1.6;
    const int steps = 48;
    const double dt = T / (double)steps;
    const double h = 1.0 / (double)N;
    const double PI = 3.14159265358979323846;

    for (int s = 0; s < steps; s++) {
        double t_mid = ((double)s + 0.5) * dt;
        double temporal = cos(PI * t_mid / T);
        // Velocity from streamfunction psi = (1/pi)*sin^2(pi*x)*sin^2(pi*y)*cos(pi*t/T)
        for (int j = 0; j < N; j++) {
            double y = ((double)j + 0.5) * h;
            double sy = sin(PI * y);
            double cy = cos(PI * y);
            for (int i = 0; i <= N; i++) {
                double x = (double)i * h;
                double sx = sin(PI * x);
                g->u[j * (N + 1) + i] = -2.0 * sx * sx * sy * cy * temporal;
            }
        }
        for (int j = 0; j <= N; j++) {
            double y = (double)j * h;
            double sy = sin(PI * y);
            for (int i = 0; i < N; i++) {
                double x = ((double)i + 0.5) * h;
                double sx = sin(PI * x);
                double cx = cos(PI * x);
                g->v[j * N + i] = 2.0 * sx * cx * sy * sy * temporal;
            }
        }
        advect_plic_strang(g, dt, s);
    }
    reconstruct_plic_elvira(g);
    compute_diagnostics(g, diag);
}

void run_zalesak_disk(VofGrid *g, VofDiagnostics *diag) {
    memset(g, 0, sizeof(VofGrid));
    init_zalesak_disk_vof(g, 0.5, 0.72, 0.16, 0.055, 0.78);

    const double h = 1.0 / (double)N;
    const double omega = 2.0 * 3.14159265358979323846;
    const int steps = 40;
    const double dt = 1.0 / (double)steps; // 1 full revolution

    for (int j = 0; j < N; j++) {
        double y = ((double)j + 0.5) * h - 0.5;
        for (int i = 0; i <= N; i++) {
            g->u[j * (N + 1) + i] = -omega * y;
        }
    }
    for (int j = 0; j <= N; j++) {
        for (int i = 0; i < N; i++) {
            double x = ((double)i + 0.5) * h - 0.5;
            g->v[j * N + i] = omega * x;
        }
    }

    for (int s = 0; s < steps; s++) {
        advect_plic_strang(g, dt, s);
    }
    reconstruct_plic_elvira(g);
    compute_diagnostics(g, diag);
}
