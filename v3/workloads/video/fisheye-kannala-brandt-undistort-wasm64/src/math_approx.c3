module math_approx;

const double PI = 3.14159265358979323846;
const double HALF_PI = 1.57079632679489661923;
const double TWO_PI = 6.28318530717958647692;

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt_f64(double x) @inline {
    if (x <= 0.0) { return 0.0; }
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 12; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double sin_f64(double x) {
    // Reduce to [-PI, PI]
    double t = x;
    while (t > PI) { t -= TWO_PI; }
    while (t < -PI) { t += TWO_PI; }
    // Fold to [-HALF_PI, HALF_PI]
    if (t > HALF_PI) { t = PI - t; }
    else if (t < -HALF_PI) { t = -PI - t; }
    double t2 = t * t;
    return t * (1.0 - t2 / 6.0 * (1.0 - t2 / 20.0 * (1.0 - t2 / 42.0 * (1.0 - t2 / 72.0))));
}

fn double cos_f64(double x) @inline {
    return sin_f64(x + HALF_PI);
}

// High-accuracy atan(x) via range reduction + 9th-order polynomial
fn double atan_f64(double x) {
    if (x < 0.0) { return -atan_f64(-x); }
    if (x > 1.0) { return HALF_PI - atan_f64(1.0 / x); }
    if (x > 0.2679491924311227) {
        // tan(pi/12) = 0.267949...
        double y = (x * 1.7320508075688772 - 1.0) / (1.7320508075688772 + x);
        return (PI / 6.0) + atan_f64(y);
    }
    double x2 = x * x;
    return x * (1.0 - x2 * (1.0 / 3.0 - x2 * (1.0 / 5.0 - x2 * (1.0 / 7.0 - x2 / 9.0))));
}

fn double atan2_f64(double y, double x) {
    if (x > 0.0) { return atan_f64(y / x); }
    if (x < 0.0) {
        if (y >= 0.0) { return atan_f64(y / x) + PI; }
        return atan_f64(y / x) - PI;
    }
    if (y > 0.0) { return HALF_PI; }
    if (y < 0.0) { return -HALF_PI; }
    return 0.0;
}

fn int floor_i32(double x) @inline {
    int i = (int)x;
    if ((double)i > x) { i--; }
    return i;
}

fn int round_i32(double x) @inline {
    if (x >= 0.0) { return (int)(x + 0.5); }
    return (int)(x - 0.5);
}
