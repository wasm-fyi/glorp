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
const double LN10 = 2.30258509299404568402;
const double INV_LN10 = 0.43429448190325182765;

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
    // Reduce m into [sqrt(0.5), sqrt(2)]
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

fn double log10_d(double x) {
    return ln_d(x) * INV_LN10;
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

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}
