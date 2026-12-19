module math_pure;

alias Double4 = double[<4>];
alias Double2 = double[<2>];

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const double LN2 = 0.69314718055994530942;

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double max_f64(double a, double b) @inline {
    return a > b ? a : b;
}

fn double min_f64(double a, double b) @inline {
    return a < b ? a : b;
}

fn long round_i64(double v) @inline {
    return v >= 0.0 ? (long)(v + 0.5) : (long)(v - 0.5);
}

fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        double next = 0.5 * (g + x / g);
        if (abs_f64(next - g) <= 1e-15 * next) {
            return next;
        }
        g = next;
    }
    return g;
}

fn double exp_f64(double x_in) {
    if (x_in < -700.0) return 0.0;
    if (x_in > 700.0) return 1e300;
    long k = round_i64(x_in / LN2);
    double r = x_in - (double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 16; i++) {
        term = term * r / (double)i;
        sum += term;
    }
    double pow2 = 1.0;
    if (k > 0) {
        for (long i = 0; i < k; i++) pow2 *= 2.0;
    } else if (k < 0) {
        for (long i = 0; i < -k; i++) pow2 *= 0.5;
    }
    return sum * pow2;
}

fn double ln_f64(double x) {
    if (x <= 0.0) return -1e300;
    int k = 0;
    double v = x;
    while (v >= 1.5) { v *= 0.5; k++; }
    while (v < 0.75) { v *= 2.0; k--; }
    double u = v - 1.0;
    double y = u / (2.0 + u);
    double y2 = y * y;
    double term = y;
    double sum = y;
    for (int i = 1; i <= 12; i++) {
        term *= y2;
        sum += term / (double)(2 * i + 1);
    }
    return 2.0 * sum + (double)k * LN2;
}

// Compute x^p for x >= 0 (supports fractional Hill exponents like 9.65)
fn double pow_pos(double x, double p) {
    if (x <= 0.0) return 0.0;
    return exp_f64(p * ln_f64(x));
}

fn double sin_f64(double x) {
    long k = round_i64(x / TWO_PI);
    x -= (double)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > HALF_PI) x = PI - x;
    if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 8; i++) {
        term = -term * x2 / (double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

fn double cos_f64(double x) {
    return sin_f64(x + HALF_PI);
}

// SIMD128 f64x4 Hermite cubic interpolation on [t0, t1]
fn Double4 hermite_eval_simd(Double4 y0, Double4 f0, Double4 y1, Double4 f1, double t0, double t1, double t) @noinline {
    double h = t1 - t0;
    double s = (t - t0) / h;
    double s2 = s * s;
    double s3 = s2 * s;
    double h00 = 2.0 * s3 - 3.0 * s2 + 1.0;
    double h10 = (s3 - 2.0 * s2 + s) * h;
    double h01 = -2.0 * s3 + 3.0 * s2;
    double h11 = (s3 - s2) * h;

    Double4 v_h00 = { h00, h00, h00, h00 };
    Double4 v_h10 = { h10, h10, h10, h10 };
    Double4 v_h01 = { h01, h01, h01, h01 };
    Double4 v_h11 = { h11, h11, h11, h11 };
    return v_h00 * y0 + v_h10 * f0 + v_h01 * y1 + v_h11 * f1;
}
