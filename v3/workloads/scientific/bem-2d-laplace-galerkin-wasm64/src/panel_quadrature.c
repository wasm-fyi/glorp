#include "bem2d.h"
#include <math.h>
#include <wasm_simd128.h>

#define INV_2PI (0.15915494309189533577)

// 6-point Gauss-Legendre quadrature on [-1, 1]
static const double GL6_X[6] = {
    -0.9324695142031521,
    -0.6612093864662645,
    -0.2386191860831969,
     0.2386191860831969,
     0.6612093864662645,
     0.9324695142031521
};

static const double GL6_W[6] = {
    0.1713244923791704,
    0.3607615730481386,
    0.4679139345726910,
    0.4679139345726910,
    0.3607615730481386,
    0.1713244923791704
};

// Analytical integration of 2D Laplace single-layer G and double-layer H kernels
// over straight constant panel [p.x0, p.y0] -> [p.x1, p.y1] from source point (sx, sy).
static inline void eval_panel_pair_analytical(double sx, double sy, const Panel2D *p, double *g_out, double *h_out) {
    // Project source onto local panel frame: tangent t = (tx, ty), outward normal n = (nx, ny)
    double tx = (p->x1 - p->x0) / p->len;
    double ty = (p->y1 - p->y0) / p->len;
    double dx0 = p->x0 - sx;
    double dy0 = p->y0 - sy;
    double dx1 = p->x1 - sx;
    double dy1 = p->y1 - sy;

    double a = dx0 * tx + dy0 * ty;
    double b = dx1 * tx + dy1 * ty;
    double d = dx0 * p->nx + dy0 * p->ny; // signed perpendicular distance along panel normal

    double r0_sq = a * a + d * d;
    double r1_sq = b * b + d * d;

    // Analytical integral of ln(r) over s in [a, b]:
    // I_ln = [ s * ln(s^2 + d^2)/2 - s + d * atan(s/d) ]_a^b
    double term_b = 0.5 * b * log(r1_sq + 1e-30) - b;
    double term_a = 0.5 * a * log(r0_sq + 1e-30) - a;
    double dtheta = 0.0;
    if (fabs(d) > 1e-12) {
        dtheta = atan2(b, d) - atan2(a, d);
    }
    double int_ln_r = (term_b - term_a) + d * dtheta;

    *g_out = -INV_2PI * int_ln_r;
    *h_out = -INV_2PI * dtheta;
}

// High-order SIMD128 6-point Gauss-Legendre integration for well-separated panels
static inline void eval_panel_pair_gl6_simd(double sx, double sy, const Panel2D *p, double *g_out, double *h_out) {
    double cx = p->mx;
    double cy = p->my;
    double hx = 0.5 * (p->x1 - p->x0);
    double hy = 0.5 * (p->y1 - p->y0);
    double half_len = 0.5 * p->len;

    v128_t vsx = wasm_f64x2_splat(sx);
    v128_t vsy = wasm_f64x2_splat(sy);
    v128_t vcx = wasm_f64x2_splat(cx);
    v128_t vcy = wasm_f64x2_splat(cy);
    v128_t vhx = wasm_f64x2_splat(hx);
    v128_t vhy = wasm_f64x2_splat(hy);
    v128_t vnx = wasm_f64x2_splat(p->nx);
    v128_t vny = wasm_f64x2_splat(p->ny);

    double g_sum = 0.0;
    double h_sum = 0.0;

    for (int k = 0; k < 6; k += 2) {
        v128_t vxi = wasm_v128_load(&GL6_X[k]);
        v128_t vw  = wasm_v128_load(&GL6_W[k]);

        v128_t rx = wasm_f64x2_sub(wasm_f64x2_add(vcx, wasm_f64x2_mul(vhx, vxi)), vsx);
        v128_t ry = wasm_f64x2_sub(wasm_f64x2_add(vcy, wasm_f64x2_mul(vhy, vxi)), vsy);

        v128_t r2 = wasm_f64x2_add(wasm_f64x2_mul(rx, rx), wasm_f64x2_mul(ry, ry));
        v128_t rdotn = wasm_f64x2_add(wasm_f64x2_mul(rx, vnx), wasm_f64x2_mul(ry, vny));

        double r2_0 = wasm_f64x2_extract_lane(r2, 0);
        double r2_1 = wasm_f64x2_extract_lane(r2, 1);
        double w0 = wasm_f64x2_extract_lane(vw, 0);
        double w1 = wasm_f64x2_extract_lane(vw, 1);
        double dn0 = wasm_f64x2_extract_lane(rdotn, 0);
        double dn1 = wasm_f64x2_extract_lane(rdotn, 1);

        g_sum += w0 * (-0.5 * log(r2_0)) + w1 * (-0.5 * log(r2_1));
        h_sum += w0 * (-dn0 / r2_0) + w1 * (-dn1 / r2_1);
    }

    *g_out = INV_2PI * half_len * g_sum;
    *h_out = INV_2PI * half_len * h_sum;
}

void bem_assemble_matrices(BemSystem *sys) {
    int n = sys->n;
    const Panel2D *panels = sys->panels;

    for (int i = 0; i < n; i++) {
        double sx = panels[i].mx;
        double sy = panels[i].my;
        for (int j = 0; j < n; j++) {
            double g_val = 0.0;
            double h_val = 0.0;
            if (i == j) {
                // Analytical Cauchy principal value / weakly singular log-kernel integral
                double L = panels[j].len;
                g_val = -(L / (2.0 * M_PI)) * (log(0.5 * L) - 1.0);
                h_val = 0.5; // jump term c(x_i) = 1/2 included on diagonal
            } else {
                double dx = panels[j].mx - sx;
                double dy = panels[j].my - sy;
                double dist2 = dx * dx + dy * dy;
                double thresh = 3.0 * panels[j].len;
                if (dist2 < thresh * thresh) {
                    eval_panel_pair_analytical(sx, sy, &panels[j], &g_val, &h_val);
                } else {
                    eval_panel_pair_gl6_simd(sx, sy, &panels[j], &g_val, &h_val);
                }
            }
            sys->G[i * n + j] = g_val;
            sys->H[i * n + j] = h_val;
        }
    }
}

void bem_apply_bcs_and_build_system(BemSystem *sys) {
    int n = sys->n;
    for (int i = 0; i < n; i++) {
        double rhs = 0.0;
        for (int j = 0; j < n; j++) {
            double hij = sys->H[i * n + j];
            double gij = sys->G[i * n + j];
            if (sys->panels[j].bc_type == BC_DIRICHLET) {
                // u_j known -> unknown is q_j on LHS with -G_ij; move H_ij * u_j to RHS
                sys->A[i * n + j] = -gij;
                rhs -= hij * sys->panels[j].bc_val;
            } else {
                // q_j known -> unknown is u_j on LHS with +H_ij; move G_ij * q_j to RHS
                sys->A[i * n + j] = hij;
                rhs += gij * sys->panels[j].bc_val;
            }
        }
        sys->b[i] = rhs;
    }
}

void bem_recover_boundary_values(BemSystem *sys) {
    int n = sys->n;
    for (int j = 0; j < n; j++) {
        if (sys->panels[j].bc_type == BC_DIRICHLET) {
            sys->u_bnd[j] = sys->panels[j].bc_val;
            sys->q_bnd[j] = sys->x_sol[j];
        } else {
            sys->u_bnd[j] = sys->x_sol[j];
            sys->q_bnd[j] = sys->panels[j].bc_val;
        }
    }
}

double bem_eval_interior(const BemSystem *sys, double px, double py) {
    double u = 0.0;
    for (int j = 0; j < sys->n; j++) {
        double g_val = 0.0, h_val = 0.0;
        eval_panel_pair_analytical(px, py, &sys->panels[j], &g_val, &h_val);
        u += g_val * sys->q_bnd[j] - h_val * sys->u_bnd[j];
    }
    return u;
}
