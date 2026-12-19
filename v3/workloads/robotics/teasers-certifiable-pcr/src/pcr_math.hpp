#ifndef TEASER_PCR_MATH_HPP
#define TEASER_PCR_MATH_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

namespace teaser {

struct Vec3 {
    double x, y, z;
};

struct Mat3 {
    double m[9];
};

static inline Vec3 v_add(const Vec3 &a, const Vec3 &b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v_sub(const Vec3 &a, const Vec3 &b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v_scale(const Vec3 &a, double s) { return {a.x * s, a.y * s, a.z * s}; }
static inline double v_dot(const Vec3 &a, const Vec3 &b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline double v_norm(const Vec3 &a) { return sqrt(v_dot(a, a)); }

static inline Vec3 mat3_mul_vec(const Mat3 &R, const Vec3 &v) {
    return {
        R.m[0] * v.x + R.m[1] * v.y + R.m[2] * v.z,
        R.m[3] * v.x + R.m[4] * v.y + R.m[5] * v.z,
        R.m[6] * v.x + R.m[7] * v.y + R.m[8] * v.z
    };
}

static inline Mat3 rotation_from_axis_angle(Vec3 axis, double angle) {
    double len = v_norm(axis);
    if (len < 1e-12) return {{1,0,0, 0,1,0, 0,0,1}};
    axis = v_scale(axis, 1.0 / len);
    double c = cos(angle);
    double s = sin(angle);
    double t = 1.0 - c;
    double x = axis.x, y = axis.y, z = axis.z;
    return {{
        t * x * x + c,     t * x * y - s * z, t * x * z + s * y,
        t * x * y + s * z, t * y * y + c,     t * y * z - s * x,
        t * x * z - s * y, t * y * z + s * x, t * z * z + c
    }};
}

/* Horn's quaternion method (exact closed-form 4x4 symmetric Jacobi eigensolver) for weighted Wahba/Kabsch SO(3) */
static inline Mat3 solve_weighted_rotation(const Vec3 *src, const Vec3 *dst, const double *w, int32_t n) {
    double wsum = 0.0;
    Vec3 cs{0, 0, 0}, cd{0, 0, 0};
    for (int32_t i = 0; i < n; i++) {
        if (w[i] <= 0.0) continue;
        wsum += w[i];
        cs = v_add(cs, v_scale(src[i], w[i]));
        cd = v_add(cd, v_scale(dst[i], w[i]));
    }
    if (wsum < 1e-12) return {{1,0,0, 0,1,0, 0,0,1}};
    cs = v_scale(cs, 1.0 / wsum);
    cd = v_scale(cd, 1.0 / wsum);

    double Sxx = 0, Sxy = 0, Sxz = 0;
    double Syx = 0, Syy = 0, Syz = 0;
    double Szx = 0, Szy = 0, Szz = 0;

    for (int32_t i = 0; i < n; i++) {
        if (w[i] <= 0.0) continue;
        Vec3 p = v_sub(src[i], cs);
        Vec3 q = v_sub(dst[i], cd);
        double wi = w[i];
        Sxx += wi * p.x * q.x; Sxy += wi * p.x * q.y; Sxz += wi * p.x * q.z;
        Syx += wi * p.y * q.x; Syy += wi * p.y * q.y; Syz += wi * p.y * q.z;
        Szx += wi * p.z * q.x; Szy += wi * p.z * q.y; Szz += wi * p.z * q.z;
    }

    double N[4][4] = {
        {Sxx + Syy + Szz, Syz - Szy,        Szx - Sxz,        Sxy - Syx},
        {Syz - Szy,       Sxx - Syy - Szz,  Sxy + Syx,        Szx + Sxz},
        {Szx - Sxz,       Sxy + Syx,       -Sxx + Syy - Szz,  Syz + Szy},
        {Sxy - Syx,       Szx + Sxz,        Syz + Szy,       -Sxx - Syy + Szz}
    };
    double V[4][4] = {
        {1,0,0,0}, {0,1,0,0}, {0,0,1,0}, {0,0,0,1}
    };

    /* 20 Jacobi sweeps on 4x4 symmetric matrix */
    for (int sweep = 0; sweep < 20; sweep++) {
        for (int p = 0; p < 4; p++) {
            for (int q = p + 1; q < 4; q++) {
                double npq = N[p][q];
                if (fabs(npq) < 1e-15) continue;
                double tau = (N[q][q] - N[p][p]) / (2.0 * npq);
                double t = (tau >= 0.0)
                    ? 1.0 / (tau + sqrt(1.0 + tau * tau))
                    : -1.0 / (-tau + sqrt(1.0 + tau * tau));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                double app = N[p][p], aqq = N[q][q];
                N[p][p] = app - t * npq;
                N[q][q] = aqq + t * npq;
                N[p][q] = N[q][p] = 0.0;

                for (int r = 0; r < 4; r++) {
                    if (r == p || r == q) continue;
                    double nrp = N[r][p], nrq = N[r][q];
                    N[r][p] = N[p][r] = c * nrp - s * nrq;
                    N[r][q] = N[q][r] = s * nrp + c * nrq;
                }
                for (int r = 0; r < 4; r++) {
                    double vrp = V[r][p], vrq = V[r][q];
                    V[r][p] = c * vrp - s * vrq;
                    V[r][q] = s * vrp + c * vrq;
                }
            }
        }
    }

    int best = 0;
    for (int k = 1; k < 4; k++) {
        if (N[k][k] > N[best][best]) best = k;
    }
    double qw = V[0][best], qx = V[1][best], qy = V[2][best], qz = V[3][best];
    return {{
        1.0 - 2.0 * (qy * qy + qz * qz), 2.0 * (qx * qy - qz * qw),       2.0 * (qx * qz + qy * qw),
        2.0 * (qx * qy + qz * qw),       1.0 - 2.0 * (qx * qx + qz * qz), 2.0 * (qy * qz - qx * qw),
        2.0 * (qx * qz - qy * qw),       2.0 * (qy * qz + qx * qw),       1.0 - 2.0 * (qx * qx + qy * qy)
    }};
}

} // namespace teaser

#endif
