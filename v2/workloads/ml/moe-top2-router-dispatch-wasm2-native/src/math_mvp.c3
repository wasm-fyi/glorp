module math_mvp;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const double LN2 = 0.69314718055994530942;

fn double abs_f64(double x) {
    return x < 0.0 ? -x : x;
}

fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double exp_f64(double x) {
    double cx = x;
    if (cx > 45.0) cx = 45.0;
    if (cx < -45.0) return 0.0;
    int k = (int)(cx / LN2 + (cx >= 0.0 ? 0.5 : -0.5));
    double r = cx - (double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 15; i++) {
        term *= r / (double)i;
        sum += term;
    }
    while (k > 0) {
        sum *= 2.0;
        k--;
    }
    while (k < 0) {
        sum *= 0.5;
        k++;
    }
    return sum;
}

fn double log_f64(double x) {
    if (x <= 0.0) return -100.0;
    double m = x;
    int e = 0;
    while (m >= 2.0) {
        m *= 0.5;
        e++;
    }
    while (m < 1.0) {
        m *= 2.0;
        e--;
    }
    // ln(m) via atanh series: y = (m - 1) / (m + 1), ln(m) = 2 * (y + y^3/3 + y^5/5 + ...)
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double term = y;
    double acc = y;
    for (int i = 3; i <= 17; i += 2) {
        term *= y2;
        acc += term / (double)i;
    }
    return 2.0 * acc + (double)e * LN2;
}

fn double sin_f64(double x) {
    long k = (long)(x / TWO_PI);
    double r = x - (double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int i = 1; i <= 9; i++) {
        term *= -r2 / (double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

fn double cos_f64(double x) {
    return sin_f64(x + HALF_PI);
}

fn double silu_f64(double x) {
    if (x < -40.0) return 0.0;
    if (x > 40.0) return x;
    return x / (1.0 + exp_f64(-x));
}
