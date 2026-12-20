module arc;

import conic;

extern(C) @nogc nothrow:

enum double PI = 3.14159265358979323846;

// Deterministic sin/cos using range reduction + 9th-order Taylor series (zero libm imports)
double sin_d(double x) {
    double two_pi = 2.0 * PI;
    double k = cast(long)(x / two_pi);
    x -= k * two_pi;
    if (x > PI) x -= two_pi;
    if (x < -PI) x += two_pi;

    double sign = 1.0;
    if (x < 0.0) {
        x = -x;
        sign = -1.0;
    }
    if (x > 0.5 * PI) {
        x = PI - x;
    }
    double x2 = x * x;
    double s = x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 * (1.0 / 362880.0 - x2 * (1.0 / 39916800.0 - x2 / 6227020800.0))))));
    return sign * s;
}

double cos_d(double x) {
    return sin_d(x + 0.5 * PI);
}

// Convert rotated elliptical arc (center, rx, ry, rot, theta1, dtheta) into up to 4 exact rational conics
uint elliptical_arc_to_conics(
    double cx, double cy,
    double rx, double ry,
    double rot_rad,
    double theta1, double dtheta,
    Conic* out_conics
) {
    double abs_dt = fabs_d(dtheta);
    uint n_segs = 1;
    if (abs_dt > 0.5 * PI) {
        n_segs = cast(uint)(abs_dt / (0.5 * PI)) + 1;
        if (n_segs > 4) n_segs = 4;
    }

    double step = dtheta / cast(double)n_segs;
    double half = 0.5 * step;
    double w = cos_d(half);
    double inv_cos_half = 1.0 / w;
    double cos_r = cos_d(rot_rad);
    double sin_r = sin_d(rot_rad);

    for (uint i = 0; i < n_segs; i++) {
        double a0 = theta1 + cast(double)i * step;
        double a2 = a0 + step;
        double am = 0.5 * (a0 + a2);

        double u0x = rx * cos_d(a0);
        double u0y = ry * sin_d(a0);
        double u2x = rx * cos_d(a2);
        double u2y = ry * sin_d(a2);
        double u1x = rx * cos_d(am) * inv_cos_half;
        double u1y = ry * sin_d(am) * inv_cos_half;

        Vec2 p0 = Vec2(cx + cos_r * u0x - sin_r * u0y, cy + sin_r * u0x + cos_r * u0y);
        Vec2 p1 = Vec2(cx + cos_r * u1x - sin_r * u1y, cy + sin_r * u1x + cos_r * u1y);
        Vec2 p2 = Vec2(cx + cos_r * u2x - sin_r * u2y, cy + sin_r * u2x + cos_r * u2y);

        out_conics[i] = Conic(p0, p1, p2, w);
    }
    return n_segs;
}
