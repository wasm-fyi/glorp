#include "toppra.h"

/*
 * Build all linear 2D half-plane constraints a*u + b*x + c <= 0 at grid point i,
 * including torque bounds, joint acceleration bounds, velocity cap, and
 * reachability transition bounds x_next_lo <= x + 2*ds*u <= x_next_hi.
 */
static int build_half_planes(
    const ToppraProblem *p, int i, double ds,
    double x_next_lo, double x_next_hi, bool use_next,
    HalfPlane2D *hp)
{
    const GridPoint *gp = &p->pts[i];
    int m = 0;

    /* 0 <= x <= x_vel_max */
    hp[m++] = (HalfPlane2D){ 0.0, -1.0,  0.0 };
    hp[m++] = (HalfPlane2D){ 0.0,  1.0, -gp->x_vel_max };

    /* Torque & joint acceleration bounds */
    for (int j = 0; j < TOPP_DOF; j++) {
        double a = gp->a_dyn[j];
        double b = gp->b_dyn[j];
        double c = gp->c_dyn[j];
        double tm = p->tau_max[j];
        hp[m++] = (HalfPlane2D){  a,  b,  c - tm };
        hp[m++] = (HalfPlane2D){ -a, -b, -c - tm };

        double qp = gp->qd[j];
        double qpp = gp->qdd[j];
        double am = p->qdd_max[j];
        hp[m++] = (HalfPlane2D){  qp,  qpp, -am };
        hp[m++] = (HalfPlane2D){ -qp, -qpp, -am };
    }

    if (use_next) {
        double two_ds = 2.0 * ds;
        /* x + 2*ds*u <= x_next_hi */
        hp[m++] = (HalfPlane2D){  two_ds,  1.0, -x_next_hi };
        /* -x - 2*ds*u <= -x_next_lo */
        hp[m++] = (HalfPlane2D){ -two_ds, -1.0,  x_next_lo };
    }
    return m;
}

static bool point_feasible(const HalfPlane2D *hp, int m, double u, double x) {
    for (int k = 0; k < m; k++) {
        if (hp[k].a * u + hp[k].b * x + hp[k].c > 1e-7) return false;
    }
    return true;
}

/* Exact 2D convex polytope projection onto x via pairwise active-constraint intersections */
static bool project_polytope_x_bounds(const HalfPlane2D *hp, int m, double *x_lo_out, double *x_hi_out) {
    double x_min = 1e30;
    double x_max = -1e30;
    bool any = false;

    for (int i = 0; i < m; i++) {
        for (int j = i + 1; j < m; j++) {
            double det = hp[i].a * hp[j].b - hp[j].a * hp[i].b;
            if (fabs(det) < 1e-12) continue;
            double u = (-hp[i].c * hp[j].b + hp[j].c * hp[i].b) / det;
            double x = ( hp[i].a * (-hp[j].c) - hp[j].a * (-hp[i].c)) / det;
            if (point_feasible(hp, m, u, x)) {
                if (x < x_min) x_min = x;
                if (x > x_max) x_max = x;
                any = true;
            }
        }
    }

    if (!any) return false;
    if (x_min < 0.0) x_min = 0.0;
    if (x_max < x_min) x_max = x_min;
    *x_lo_out = x_min;
    *x_hi_out = x_max;
    return true;
}

/* Compute feasible [u_min, u_max] at fixed x_cur */
static bool feasible_u_range(const HalfPlane2D *hp, int m, double x_cur, double *u_lo_out, double *u_hi_out) {
    double u_lo = -1e9;
    double u_hi =  1e9;
    for (int k = 0; k < m; k++) {
        double a = hp[k].a;
        double rhs = -(hp[k].b * x_cur + hp[k].c);
        if (fabs(a) < 1e-11) {
            if (rhs < -1e-7) return false;
        } else if (a > 0.0) {
            double lim = rhs / a;
            if (lim < u_hi) u_hi = lim;
        } else {
            double lim = rhs / a;
            if (lim > u_lo) u_lo = lim;
        }
    }
    if (u_lo > u_hi + 1e-7) return false;
    if (u_lo > u_hi) u_hi = u_lo;
    *u_lo_out = u_lo;
    *u_hi_out = u_hi;
    return true;
}

bool toppra_solve_reachability(ToppraProblem *p) {
    const double ds = 1.0 / (double)TOPP_GRID;
    HalfPlane2D hp[TOPP_MAX_HALF];

    /* 1. Backward pass: compute maximal controllable sets K[i] = [x_lo, x_hi] */
    p->K[TOPP_GRID] = (Interval1D){0.0, 0.0};
    for (int i = TOPP_GRID - 1; i >= 0; i--) {
        int m = build_half_planes(p, i, ds, p->K[i + 1].x_lo, p->K[i + 1].x_hi, true, hp);
        double xlo = 0.0, xhi = 0.0;
        if (!project_polytope_x_bounds(hp, m, &xlo, &xhi)) {
            p->feasible = false;
            return false;
        }
        p->K[i] = (Interval1D){xlo, xhi};
    }

    /* 2. Forward pass: greedily select maximum feasible u_i starting from x_0 = 0 */
    p->x_opt[0] = 0.0;
    double total_t = 0.0;
    double peak_v = 0.0;

    for (int i = 0; i < TOPP_GRID; i++) {
        int m = build_half_planes(p, i, ds, p->K[i + 1].x_lo, p->K[i + 1].x_hi, true, hp);
        double u_lo = 0.0, u_hi = 0.0;
        if (!feasible_u_range(hp, m, p->x_opt[i], &u_lo, &u_hi)) {
            p->feasible = false;
            return false;
        }
        double u_best = u_hi;
        double x_next = p->x_opt[i] + 2.0 * ds * u_best;
        if (x_next < p->K[i + 1].x_lo) x_next = p->K[i + 1].x_lo;
        if (x_next > p->K[i + 1].x_hi) x_next = p->K[i + 1].x_hi;
        if (x_next < 0.0) x_next = 0.0;

        p->u_opt[i] = u_best;
        p->x_opt[i + 1] = x_next;

        double v0 = sqrt(p->x_opt[i]);
        double v1 = sqrt(x_next);
        if (v1 > peak_v) peak_v = v1;
        double vsum = v0 + v1;
        if (vsum > 1e-9) {
            total_t += (2.0 * ds) / vsum;
        }

        topp_mem_store_grid(i, &p->K[i], p->x_opt[i], p->u_opt[i]);
    }
    topp_mem_store_grid(TOPP_GRID, &p->K[TOPP_GRID], p->x_opt[TOPP_GRID], 0.0);

    p->total_time = total_t;
    p->peak_vel = peak_v;
    p->feasible = true;
    return true;
}
