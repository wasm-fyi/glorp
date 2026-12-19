#include "simplex_curl.h"
#include <math.h>
#include <stdint.h>

/* 12 edge midpoint gradients of a cube + 4 extra for modulo-16 indexing */
static const double GRAD3[16][3] = {
    { 1.0,  1.0,  0.0}, {-1.0,  1.0,  0.0}, { 1.0, -1.0,  0.0}, {-1.0, -1.0,  0.0},
    { 1.0,  0.0,  1.0}, {-1.0,  0.0,  1.0}, { 1.0,  0.0, -1.0}, {-1.0,  0.0, -1.0},
    { 0.0,  1.0,  1.0}, { 0.0, -1.0,  1.0}, { 0.0,  1.0, -1.0}, { 0.0, -1.0, -1.0},
    { 1.0,  1.0,  0.0}, {-1.0,  1.0,  0.0}, { 0.0, -1.0,  1.0}, { 0.0, -1.0, -1.0}
};

static inline uint32_t hash_lattice3(int32_t ix, int32_t iy, int32_t iz) {
    uint32_t h = (uint32_t)ix * 374761393u + (uint32_t)iy * 668265263u + (uint32_t)iz * 2147483647u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

static inline void add_corner_contrib(
    double dx, double dy, double dz,
    int32_t ix, int32_t iy, int32_t iz,
    double *val_acc, Vec3d *grad_acc
) {
    double t = 0.6 - dx * dx - dy * dy - dz * dz;
    if (t <= 0.0) return;

    uint32_t gidx = hash_lattice3(ix, iy, iz) & 15u;
    double gx = GRAD3[gidx][0];
    double gy = GRAD3[gidx][1];
    double gz = GRAD3[gidx][2];

    double t2 = t * t;
    double t3 = t2 * t;
    double t4 = t2 * t2;
    double gdot = gx * dx + gy * dy + gz * dz;

    *val_acc += t4 * gdot;

    /* d/dx [ t^4 * (g . d) ] = t^4 * gx - 8 * t^3 * (g . d) * dx */
    double coeff = -8.0 * t3 * gdot;
    grad_acc->x += t4 * gx + coeff * dx;
    grad_acc->y += t4 * gy + coeff * dy;
    grad_acc->z += t4 * gz + coeff * dz;
}

double simplex3d_grad(double x, double y, double z, Vec3d *out_grad) {
    const double F3 = 1.0 / 3.0;
    const double G3 = 1.0 / 6.0;

    double s = (x + y + z) * F3;
    int32_t i = (int32_t)floor(x + s);
    int32_t j = (int32_t)floor(y + s);
    int32_t k = (int32_t)floor(z + s);

    double t = (double)(i + j + k) * G3;
    double x0 = x - ((double)i - t);
    double y0 = y - ((double)j - t);
    double z0 = z - ((double)k - t);

    int32_t i1, j1, k1;
    int32_t i2, j2, k2;
    if (x0 >= y0) {
        if (y0 >= z0)      { i1 = 1; j1 = 0; k1 = 0; i2 = 1; j2 = 1; k2 = 0; }
        else if (x0 >= z0) { i1 = 1; j1 = 0; k1 = 0; i2 = 1; j2 = 0; k2 = 1; }
        else               { i1 = 0; j1 = 0; k1 = 1; i2 = 1; j2 = 0; k2 = 1; }
    } else {
        if (y0 < z0)       { i1 = 0; j1 = 0; k1 = 1; i2 = 0; j2 = 1; k2 = 1; }
        else if (x0 < z0)  { i1 = 0; j1 = 1; k1 = 0; i2 = 0; j2 = 1; k2 = 1; }
        else               { i1 = 0; j1 = 1; k1 = 0; i2 = 1; j2 = 1; k2 = 0; }
    }

    double x1 = x0 - (double)i1 + G3;
    double y1 = y0 - (double)j1 + G3;
    double z1 = z0 - (double)k1 + G3;
    double x2 = x0 - (double)i2 + 2.0 * G3;
    double y2 = y0 - (double)j2 + 2.0 * G3;
    double z2 = z0 - (double)k2 + 2.0 * G3;
    double x3 = x0 - 1.0 + 3.0 * G3;
    double y3 = y0 - 1.0 + 3.0 * G3;
    double z3 = z0 - 1.0 + 3.0 * G3;

    double val = 0.0;
    Vec3d grad = {0.0, 0.0, 0.0};

    add_corner_contrib(x0, y0, z0, i, j, k, &val, &grad);
    add_corner_contrib(x1, y1, z1, i + i1, j + j1, k + k1, &val, &grad);
    add_corner_contrib(x2, y2, z2, i + i2, j + j2, k + k2, &val, &grad);
    add_corner_contrib(x3, y3, z3, i + 1, j + 1, k + 1, &val, &grad);

    const double SCALE = 32.0;
    out_grad->x = grad.x * SCALE;
    out_grad->y = grad.y * SCALE;
    out_grad->z = grad.z * SCALE;
    return val * SCALE;
}

/* Evaluates 2-octave fBm vector potential Psi and its spatial Jacobian d(Psi_i)/d(x_j) */
static void sample_potential_and_grad(
    double x, double y, double z, double t,
    double ox, double oy, double oz,
    double *out_val, Vec3d *out_grad
) {
    /* Octave 1: large-scale thermal eddy */
    const double f1 = 0.42;
    Vec3d g1 = {0.0, 0.0, 0.0};
    double v1 = simplex3d_grad(
        (x + ox) * f1 + 0.12 * t,
        (y + oy) * f1 - 0.08 * t,
        (z + oz) * f1 + 0.05 * t,
        &g1
    );

    /* Octave 2: fine turbulent filament swirl */
    const double f2 = 1.05;
    const double a2 = 0.45;
    Vec3d g2 = {0.0, 0.0, 0.0};
    double v2 = simplex3d_grad(
        (x + ox + 17.3) * f2 - 0.19 * t,
        (y + oy - 11.7) * f2 + 0.14 * t,
        (z + oz + 23.1) * f2 - 0.11 * t,
        &g2
    );

    *out_val = v1 + a2 * v2;
    out_grad->x = f1 * g1.x + a2 * f2 * g2.x;
    out_grad->y = f1 * g1.y + a2 * f2 * g2.y;
    out_grad->z = f1 * g1.z + a2 * f2 * g2.z;
}

Vec3d curl_noise_velocity(double x, double y, double z, double t) {
    double psi_x, psi_y, psi_z;
    Vec3d gx, gy, gz;

    sample_potential_and_grad(x, y, z, t,  13.7, -29.4,  41.2, &psi_x, &gx);
    sample_potential_and_grad(x, y, z, t, -53.1,  19.8, -17.6, &psi_y, &gy);
    sample_potential_and_grad(x, y, z, t,  31.9,  61.3, -47.5, &psi_z, &gz);

    /* Modulate potential smoothly around a spherical obstacle at (0, 2.2, 0), R = 0.85
       so Psi' = ramp(d) * Psi -> u = nabla x (ramp * Psi) remains strictly divergence-free! */
    const double sx = x - 0.0;
    const double sy = y - 2.2;
    const double sz = z - 0.0;
    const double r_obs = 0.85;
    const double d_band = 0.75;
    double dist = sqrt(sx * sx + sy * sy + sz * sz);

    double ramp = 1.0;
    Vec3d grad_ramp = {0.0, 0.0, 0.0};
    if (dist < r_obs + d_band) {
        double d = dist - r_obs;
        if (d <= 0.0) {
            ramp = 0.0;
        } else {
            double u = d / d_band;
            /* Cubic smoothstep ramp(u) = 3u^2 - 2u^3, d/du = 6u(1-u) */
            ramp = u * u * (3.0 - 2.0 * u);
            double dramp_ddist = (6.0 * u * (1.0 - u)) / d_band;
            double inv_dist = 1.0 / (dist > 1e-12 ? dist : 1e-12);
            grad_ramp.x = dramp_ddist * sx * inv_dist;
            grad_ramp.y = dramp_ddist * sy * inv_dist;
            grad_ramp.z = dramp_ddist * sz * inv_dist;
        }
    }

    /* Product rule for nabla(ramp * Psi_i) = ramp * nabla(Psi_i) + Psi_i * nabla(ramp) */
    double dPz_dy = ramp * gz.y + psi_z * grad_ramp.y;
    double dPy_dz = ramp * gy.z + psi_y * grad_ramp.z;
    double dPx_dz = ramp * gx.z + psi_x * grad_ramp.z;
    double dPz_dx = ramp * gz.x + psi_z * grad_ramp.x;
    double dPy_dx = ramp * gy.x + psi_y * grad_ramp.x;
    double dPx_dy = ramp * gx.y + psi_x * grad_ramp.y;

    Vec3d vel;
    vel.x = (dPz_dy - dPy_dz) * 1.45;
    vel.y = (dPx_dz - dPz_dx) * 1.45;
    vel.z = (dPy_dx - dPx_dy) * 1.45;
    return vel;
}
