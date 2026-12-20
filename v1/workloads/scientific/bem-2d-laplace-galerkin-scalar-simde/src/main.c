#include "bem2d.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline double exact_harmonic_u(double x, double y) {
    return (x * x - y * y) + 0.5 * x * y + 1.2 * x - 0.7 * y + 3.0;
}

static inline void exact_harmonic_grad(double x, double y, double *gx, double *gy) {
    *gx = 2.0 * x + 0.5 * y + 1.2;
    *gy = -2.0 * y + 0.5 * x - 0.7;
}

static inline uint64_t mix_quant(uint64_t h, double v, double scale) {
    double s = v * scale;
    if (s > 2e9) s = 2e9;
    if (s < -2e9) s = -2e9;
    int32_t q = (int32_t)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)q);
}

static void build_ellipse_panels(Panel2D *panels, int n, double rx, double ry, bool mixed_bcs) {
    for (int i = 0; i < n; i++) {
        double t0 = (2.0 * M_PI * (double)i) / (double)n;
        double t1 = (2.0 * M_PI * (double)(i + 1)) / (double)n;
        double x0 = rx * cos(t0);
        double y0 = ry * sin(t0);
        double x1 = rx * cos(t1);
        double y1 = ry * sin(t1);
        double dx = x1 - x0;
        double dy = y1 - y0;
        double len = sqrt(dx * dx + dy * dy);
        // CCW traversal: outward normal is (dy, -dx) / len
        panels[i].x0 = x0;
        panels[i].y0 = y0;
        panels[i].x1 = x1;
        panels[i].y1 = y1;
        panels[i].mx = 0.5 * (x0 + x1);
        panels[i].my = 0.5 * (y0 + y1);
        panels[i].nx = dy / len;
        panels[i].ny = -dx / len;
        panels[i].len = len;

        if (mixed_bcs && (i % 3 == 1)) {
            double gx, gy;
            exact_harmonic_grad(panels[i].mx, panels[i].my, &gx, &gy);
            panels[i].bc_type = BC_NEUMANN;
            panels[i].bc_val = gx * panels[i].nx + gy * panels[i].ny;
        } else {
            panels[i].bc_type = BC_DIRICHLET;
            panels[i].bc_val = exact_harmonic_u(panels[i].mx, panels[i].my);
        }
    }
}

static void build_flower_panels(Panel2D *panels, int n) {
    for (int i = 0; i < n; i++) {
        double t0 = (2.0 * M_PI * (double)i) / (double)n;
        double t1 = (2.0 * M_PI * (double)(i + 1)) / (double)n;
        double r0 = 2.0 + 0.35 * cos(4.0 * t0);
        double r1 = 2.0 + 0.35 * cos(4.0 * t1);
        double x0 = r0 * cos(t0);
        double y0 = r0 * sin(t0);
        double x1 = r1 * cos(t1);
        double y1 = r1 * sin(t1);
        double dx = x1 - x0;
        double dy = y1 - y0;
        double len = sqrt(dx * dx + dy * dy);
        panels[i].x0 = x0;
        panels[i].y0 = y0;
        panels[i].x1 = x1;
        panels[i].y1 = y1;
        panels[i].mx = 0.5 * (x0 + x1);
        panels[i].my = 0.5 * (y0 + y1);
        panels[i].nx = dy / len;
        panels[i].ny = -dx / len;
        panels[i].len = len;

        // Mixed BVP: top half Dirichlet thermal wave, bottom half insulated/flux Neumann
        if (panels[i].my >= 0.0) {
            panels[i].bc_type = BC_DIRICHLET;
            panels[i].bc_val = 2.0 + cos(panels[i].mx) * 0.8 + 0.3 * panels[i].my;
        } else {
            panels[i].bc_type = BC_NEUMANN;
            panels[i].bc_val = 0.4 * sin(2.0 * panels[i].mx);
        }
    }
}

static BemSystem alloc_bem_system(int n) {
    BemSystem sys;
    sys.n = n;
    sys.panels = (Panel2D *)glorp_malloc(sizeof(Panel2D) * (size_t)n);
    sys.G      = (double *)glorp_malloc(sizeof(double) * (size_t)n * (size_t)n);
    sys.H      = (double *)glorp_malloc(sizeof(double) * (size_t)n * (size_t)n);
    sys.A      = (double *)glorp_malloc(sizeof(double) * (size_t)n * (size_t)n);
    sys.b      = (double *)glorp_malloc(sizeof(double) * (size_t)n);
    sys.x_sol  = (double *)glorp_malloc(sizeof(double) * (size_t)n);
    sys.u_bnd  = (double *)glorp_malloc(sizeof(double) * (size_t)n);
    sys.q_bnd  = (double *)glorp_malloc(sizeof(double) * (size_t)n);
    return sys;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    // Problem 1: Mixed Dirichlet/Neumann Laplace BVP on an ellipse (N=128) with exact harmonic verification
    {
        const int N1 = 128;
        BemSystem s1 = alloc_bem_system(N1);
        build_ellipse_panels(s1.panels, N1, 2.2, 1.4, true);
        bem_assemble_matrices(&s1);
        bem_apply_bcs_and_build_system(&s1);
        if (!bem_solve_lu_simd(N1, s1.A, s1.b, s1.x_sol)) return 0xDEAD0001ULL;
        bem_recover_boundary_values(&s1);

        // Verify Green's flux conservation: integral(q ds) == 0
        double flux_sum = 0.0;
        for (int j = 0; j < N1; j++) flux_sum += s1.q_bnd[j] * s1.panels[j].len;
        if (fabs(flux_sum) > 0.05) return 0xDEAD0002ULL;

        // Verify interior potential accuracy against exact analytical harmonic function
        double max_err = 0.0;
        int32_t *q_int = (int32_t *)glorp_malloc(sizeof(int32_t) * 64);
        int idx = 0;
        for (int iy = -2; iy <= 2; iy++) {
            for (int ix = -3; ix <= 3; ix++) {
                double px = 0.45 * (double)ix;
                double py = 0.35 * (double)iy;
                double u_bem = bem_eval_interior(&s1, px, py);
                double u_ex = exact_harmonic_u(px, py);
                double err = fabs(u_bem - u_ex);
                if (err > max_err) max_err = err;
                q_int[idx++] = (int32_t)(u_bem * 100000.0);
                h = mix_quant(h, u_bem, 100000.0);
            }
        }
        if (max_err > 0.03) return 0xDEAD0003ULL;
        h = mix_quant(h, max_err, 1000000.0);
        h ^= XXH64(q_int, sizeof(int32_t) * (size_t)idx, 0xA24BAED4963EE407ULL);
    }

    // Problem 2: Non-convex 4-lobed flower domain (N=144) with mixed thermal/flux BCs
    {
        const int N2 = 144;
        BemSystem s2 = alloc_bem_system(N2);
        build_flower_panels(s2.panels, N2);
        bem_assemble_matrices(&s2);
        bem_apply_bcs_and_build_system(&s2);
        if (!bem_solve_lu_simd(N2, s2.A, s2.b, s2.x_sol)) return 0xDEAD0004ULL;
        bem_recover_boundary_values(&s2);

        double flux_sum = 0.0;
        int32_t *q_bnd_buf = (int32_t *)glorp_malloc(sizeof(int32_t) * (size_t)N2 * 2);
        for (int j = 0; j < N2; j++) {
            flux_sum += s2.q_bnd[j] * s2.panels[j].len;
            q_bnd_buf[2 * j] = (int32_t)(s2.u_bnd[j] * 10000.0);
            q_bnd_buf[2 * j + 1] = (int32_t)(s2.q_bnd[j] * 10000.0);
        }
        if (fabs(flux_sum) > 0.08) return 0xDEAD0005ULL;

        for (int iy = -3; iy <= 3; iy++) {
            for (int ix = -3; ix <= 3; ix++) {
                double px = 0.35 * (double)ix;
                double py = 0.35 * (double)iy;
                double u_bem = bem_eval_interior(&s2, px, py);
                if (isnan(u_bem)) return 0xDEAD0006ULL;
                h = mix_quant(h, u_bem, 100000.0);
            }
        }
        h ^= XXH64(q_bnd_buf, sizeof(int32_t) * (size_t)N2 * 2, 0x1B873593E6546B64ULL);
    }

    return h;
}
