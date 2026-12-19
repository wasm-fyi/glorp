module math_util;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char v = (char)val;
    for (usz i = 0; i < n; i++) d[i] = v;
    return dst;
}

const double PI = 3.14159265358979323846;
const double LN2 = 0.69314718055994530942;

union DoubleBits {
    double d;
    ulong u;
}

fn ulong d_to_u64(double x) {
    DoubleBits db;
    db.d = x;
    return db.u;
}

fn double u64_to_d(ulong u) {
    DoubleBits db;
    db.u = u;
    return db.d;
}

fn double fabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double fmin_d(double a, double b) {
    return a < b ? a : b;
}

fn double fmax_d(double a, double b) {
    return a > b ? a : b;
}

fn double clamp_d(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    ulong bits = d_to_u64(x);
    ulong guess_bits = (bits >> 1) + 0x1ff8000000000000;
    double y = u64_to_d(guess_bits);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

fn double ln_d(double x) {
    if (x <= 0.0) return -1e30;
    ulong bits = d_to_u64(x);
    long exp_val = (long)((bits >> 52) & 0x7ff) - 1023;
    ulong mant_bits = (bits & 0x000fffffffffffff) | 0x3ff0000000000000;
    double m = u64_to_d(mant_bits);
    if (m > 1.4142135623730951) {
        m *= 0.5;
        exp_val += 1;
    }
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double sum = u;
    double term = u;
    for (int k = 3; k <= 17; k += 2) {
        term *= u2;
        sum += term / (double)k;
    }
    return 2.0 * sum + (double)exp_val * LN2;
}

fn double exp_d(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) return 1e300;
    long k = (long)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN2;
    double er = 1.0;
    double term = 1.0;
    for (int i = 1; i <= 14; i++) {
        term *= r / (double)i;
        er += term;
    }
    long biased = k + 1023;
    if (biased < 1) return 0.0;
    if (biased > 2046) return 1e300;
    double scale = u64_to_d((ulong)biased << 52);
    return er * scale;
}

fn double pow_d(double base, double ex) {
    if (base <= 0.0) return 0.0;
    return exp_d(ex * ln_d(base));
}

fn double sin_d(double x) {
    double twopi = 2.0 * PI;
    long k = (long)(x / twopi + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * twopi;
    if (r > PI) r -= twopi;
    if (r < -PI) r += twopi;
    if (r > 0.5 * PI) r = PI - r;
    if (r < -0.5 * PI) r = -PI - r;
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int i = 1; i <= 7; i++) {
        term *= -r2 / (double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_f64_quant(ulong h, double v, double scale) {
    if (v != v) return fnv1a64_u64(h, 0xBADBADBADBAD);
    long q = (long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a64_u64(h, (ulong)q);
}
