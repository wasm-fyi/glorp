#include "nurbs.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

static uint64_t quant_f64(double v) {
    double s = v * 1000000.0;
    int64_t q = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    return (uint64_t)q;
}

static inline Vec4 make_homo(double x, double y, double z, double w) {
    return (Vec4){ w * x, w * y, w * z, w };
}

/* KAT 1 & 2: Exact rational NURBS quarter-cylinder (radius R=2.5) + finite-difference derivative check */
static bool verify_rational_nurbs_kat(void) {
    const double R = 2.5;
    const double w1 = 0.70710678118654752440; /* cos(pi/4) */

    double U[6] = { 0.0, 0.0, 0.0, 1.0, 1.0, 1.0 };
    double V[4] = { 0.0, 0.0, 1.0, 1.0 };
    Vec4 ctrl[3 * 2] = {
        make_homo(R, 0.0, 0.0, 1.0), make_homo(R, 0.0, 4.0, 1.0),
        make_homo(R, R,   0.0, w1),  make_homo(R, R,   4.0, w1),
        make_homo(0.0, R, 0.0, 1.0), make_homo(0.0, R, 4.0, 1.0)
    };
    NurbsSurface cyl = { 2, 1, 2, 1, U, V, ctrl };

    for (int iu = 0; iu <= 8; iu++) {
        double u = (double)iu / 8.0;
        double v = 0.37;
        SurfaceSample s = nurbs_eval_surface_d2(&cyl, u, v);
        double rad = sqrt(s.S.x * s.S.x + s.S.y * s.S.y);
        if (fabs(rad - R) > 1e-11 || fabs(s.S.z - 4.0 * v) > 1e-11) {
            return false;
        }
        /* Cylinder has zero Gaussian curvature K == 0 and constant |H| = 1/(2R) */
        if (fabs(s.gaussian_k) > 1e-10 || fabs(fabs(s.mean_h) - 1.0 / (2.0 * R)) > 1e-10) {
            return false;
        }
        /* Finite-difference partial derivative verification on interior u */
        if (iu > 0 && iu < 8) {
            double h = 1e-6;
            SurfaceSample sp = nurbs_eval_surface_d2(&cyl, u + h, v);
            SurfaceSample sm = nurbs_eval_surface_d2(&cyl, u - h, v);
            double fd_x = (sp.S.x - sm.S.x) / (2.0 * h);
            double fd_y = (sp.S.y - sm.S.y) / (2.0 * h);
            if (fabs(fd_x - s.Su.x) > 1e-6 || fabs(fd_y - s.Su.y) > 1e-6) {
                return false;
            }
        }
    }
    return true;
}

/* Build an exact rational NURBS elliptical trim curve in (u,v) parameter space */
static void eval_trim_circle(double cu, double cv, double ru, double rv, Vec2 *out_poly, int n_seg) {
    const double w = 0.70710678118654752440;
    double K[12] = { 0, 0, 0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1, 1, 1 };
    Vec4 P[9] = {
        make_homo(cu + ru, cv,      0.0, 1.0),
        make_homo(cu + ru, cv + rv, 0.0, w),
        make_homo(cu,      cv + rv, 0.0, 1.0),
        make_homo(cu - ru, cv + rv, 0.0, w),
        make_homo(cu - ru, cv,      0.0, 1.0),
        make_homo(cu - ru, cv - rv, 0.0, w),
        make_homo(cu,      cv - rv, 0.0, 1.0),
        make_homo(cu + ru, cv - rv, 0.0, w),
        make_homo(cu + ru, cv,      0.0, 1.0)
    };
    NurbsCurve2D loop = { 2, 8, K, P };
    for (int i = 0; i < n_seg; i++) {
        double t = (double)i / (double)n_seg;
        out_poly[i] = nurbs_eval_curve2d(&loop, t);
    }
}

static uint64_t hash_sample(uint64_t acc, const SurfaceSample *s) {
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->S.x));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->S.y));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->S.z));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->Su.x));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->Sv.y));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->normal.z));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->gaussian_k));
    acc = glorp_fnv1a64_u64(acc, quant_f64(s->mean_h));
    return acc;
}

uint32_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_rational_nurbs_kat()) {
        return 0xDEAD0001u;
    }

    uint64_t acc = glorp_fnv1a64_init();

    /* Surface 1: Degree (3, 3) rational multi-span sculpted saddle dome (6x6 control net) */
    double U1[10] = { 0.0, 0.0, 0.0, 0.0, 0.35, 0.70, 1.0, 1.0, 1.0, 1.0 };
    double V1[10] = { 0.0, 0.0, 0.0, 0.0, 0.30, 0.65, 1.0, 1.0, 1.0, 1.0 };
    Vec4 *ctrl1 = (Vec4 *)glorp_malloc(sizeof(Vec4) * 36);
    for (int i = 0; i < 6; i++) {
        double x = -5.0 + 2.0 * (double)i;
        for (int j = 0; j < 6; j++) {
            double y = -5.0 + 2.0 * (double)j;
            double z = 1.8 * sin(x * 0.45) * cos(y * 0.40) + 0.12 * (x * x - y * y);
            double w = 0.75 + 0.45 * cos((double)(i + j) * 0.7);
            ctrl1[i * 6 + j] = make_homo(x, y, z, w);
        }
    }
    NurbsSurface surf1 = { 3, 3, 5, 5, U1, V1, ctrl1 };

    /* Two rational NURBS trim loops in (u,v): outer octagon-circle + inner cutout hole */
    const int N_TRIM = 48;
    Vec2 *outer_trim = (Vec2 *)glorp_malloc(sizeof(Vec2) * N_TRIM);
    Vec2 *hole_trim  = (Vec2 *)glorp_malloc(sizeof(Vec2) * N_TRIM);
    eval_trim_circle(0.50, 0.50, 0.46, 0.46, outer_trim, N_TRIM);
    eval_trim_circle(0.52, 0.48, 0.16, 0.14, hole_trim,  N_TRIM);

    uint32_t active_count = 0;
    const int GRID_U = 22, GRID_V = 22;
    for (int iu = 0; iu <= GRID_U; iu++) {
        double u = (double)iu / (double)GRID_U;
        for (int iv = 0; iv <= GRID_V; iv++) {
            double v = (double)iv / (double)GRID_V;
            bool in_outer = point_in_poly_2d(u, v, outer_trim, N_TRIM);
            bool in_hole  = point_in_poly_2d(u, v, hole_trim, N_TRIM);
            if (in_outer && !in_hole) {
                active_count++;
                SurfaceSample s = nurbs_eval_surface_d2(&surf1, u, v);
                acc = hash_sample(acc, &s);
            }
        }
    }
    acc = glorp_fnv1a64_u64(acc, active_count);

    /* Surface 2: Degree (2, 3) rational NURBS swept arch torus segment (5x5 control net) */
    double U2[8] = { 0.0, 0.0, 0.0, 0.5, 0.5, 1.0, 1.0, 1.0 };
    double V2[9] = { 0.0, 0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0, 1.0 };
    Vec4 *ctrl2 = (Vec4 *)glorp_malloc(sizeof(Vec4) * 25);
    const double W2 = 0.70710678118654752440;
    double u_w[5] = { 1.0, W2, 1.0, W2, 1.0 };
    double ux[5]  = { 3.0, 3.0, 0.0, -3.0, -3.0 };
    double uy[5]  = { 0.0, 3.0, 3.0, 3.0, 0.0 };
    for (int i = 0; i < 5; i++) {
        for (int j = 0; j < 5; j++) {
            double s = (double)j / 4.0;
            double scale = 1.0 + 0.35 * sin(s * M_PI);
            double z = 6.0 * s + 0.4 * cos((double)i * 0.8);
            double w = u_w[i] * (0.85 + 0.25 * (double)(j % 3));
            ctrl2[i * 5 + j] = make_homo(ux[i] * scale, uy[i] * scale, z, w);
        }
    }
    NurbsSurface surf2 = { 2, 3, 4, 4, U2, V2, ctrl2 };
    for (int iu = 0; iu <= 16; iu++) {
        double u = (double)iu / 16.0;
        for (int iv = 0; iv <= 16; iv++) {
            double v = (double)iv / 16.0;
            SurfaceSample s = nurbs_eval_surface_d2(&surf2, u, v);
            acc = hash_sample(acc, &s);
        }
    }

    return (uint32_t)(acc ^ (acc >> 32));
}
