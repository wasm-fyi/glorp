module math_trig;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

fn double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

fn double sqrt_d(double x_in) {
    if (x_in <= 0.0) return 0.0;
    double x = x_in;
    double scale = 1.0;
    while (x < 0.25) { x *= 4.0; scale *= 0.5; }
    while (x >= 4.0) { x *= 0.25; scale *= 2.0; }
    double g = 0.5 * (1.0 + x);
    for (int i = 0; i < 7; i++) {
        g = 0.5 * (g + x / g);
    }
    return g * scale;
}

fn double mod2pi(double angle) {
    long k = (long)(angle / TWO_PI);
    double r = angle - (double)k * TWO_PI;
    while (r < 0.0) r += TWO_PI;
    while (r >= TWO_PI) r -= TWO_PI;
    if (r < 1e-12 || r > TWO_PI - 1e-12) return 0.0;
    return r;
}

fn double sin_d(double x_in) {
    double x = x_in;
    long k = (long)(x / TWO_PI);
    x -= (double)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 * (1.0 / 362880.0 - x2 * (1.0 / 39916800.0 - x2 * (1.0 / 6227020800.0 - x2 / 1307674368000.0)))))));
}

fn double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

fn double atan_unit(double z) {
    // High-accuracy atan(z) for z in [0, 1] via segment centers at tan(pi/12), tan(pi/6), tan(pi/4)
    double base = 0.0;
    double c = 0.0;
    if (z > 0.66) {
        base = 0.78539816339744830962; // pi/4
        c = 1.0;
    } else if (z > 0.39) {
        base = 0.52359877559829887308; // pi/6
        c = 0.57735026918962576451;
    } else if (z > 0.13) {
        base = 0.26179938779914943654; // pi/12
        c = 0.26794919243112270647;
    }
    double u = (c == 0.0) ? z : (z - c) / (1.0 + c * z);
    double u2 = u * u;
    double poly = u * (1.0 - u2 * (1.0 / 3.0 - u2 * (1.0 / 5.0 - u2 * (1.0 / 7.0 - u2 / 9.0))));
    return base + poly;
}

fn double atan2_d(double y, double x) {
    if (fabs_d(x) < 1e-12 && fabs_d(y) < 1e-12) return 0.0;
    double ax = fabs_d(x);
    double ay = fabs_d(y);
    double a;
    if (ax >= ay) {
        a = atan_unit(ay / ax);
    } else {
        a = HALF_PI - atan_unit(ax / ay);
    }
    if (x < 0.0) a = PI - a;
    if (y < 0.0) a = -a;
    return a;
}

fn double acos_d(double x) {
    if (x >= 1.0) return 0.0;
    if (x <= -1.0) return PI;
    return atan2_d(sqrt_d(1.0 - x * x), x);
}
