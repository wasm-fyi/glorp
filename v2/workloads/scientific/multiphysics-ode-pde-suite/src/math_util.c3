module math_util;

const double PI = 3.1415926535897932384626433832795;
const double TWO_PI = 6.283185307179586476925286766559;
const double HALF_PI = 1.5707963267948966192313216916398;

fn double fabs(double x) {
    return x < 0.0 ? -x : x;
}

union DoubleBits {
    double f;
    ulong u;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    DoubleBits db;
    db.f = x;
    db.u = (db.u >> 1) + 0x1FF8000000000000UL;
    double y = db.f;
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

fn double reduce_pi(double x) {
    double k = (double)(long)(x / TWO_PI);
    x -= k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

fn double sin_d(double x) {
    x = reduce_pi(x);
    if (x > HALF_PI) {
        x = PI - x;
    } else if (x < -HALF_PI) {
        x = -PI - x;
    }
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 10; k++) {
        term *= -x2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

fn ulong splitmix64(ulong* state) {
    *state += 0x9E3779B97F4A7C15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

fn ulong fnv1a_init() {
    return 14695981039346656037UL;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

fn ulong fnv1a_quant(ulong h, double v, double scale) {
    long q = (long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a_u64(h, (ulong)q);
}
