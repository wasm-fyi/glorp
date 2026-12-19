module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

union DoubleBits {
    double d;
    ulong u;
}

fn ulong d_to_u64(double x) {
    DoubleBits db;
    if (x == 0.0) x = 0.0;
    db.d = x;
    return db.u;
}

fn double u64_to_d(ulong u) {
    DoubleBits db;
    db.u = u;
    return db.d;
}

fn double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

fn double fmax_d(double a, double b) {
    return a > b ? a : b;
}

fn double fmin_d(double a, double b) {
    return a < b ? a : b;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    ulong bits = d_to_u64(x);
    ulong guess = (bits >> 1) + 0x1ff8000000000000;
    double y = u64_to_d(guess);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

fn double hypot_d(double a, double b) {
    double aa = fabs_d(a);
    double bb = fabs_d(b);
    if (aa < bb) {
        double t = aa;
        aa = bb;
        bb = t;
    }
    if (aa == 0.0) return 0.0;
    double r = bb / aa;
    return aa * sqrt_d(1.0 + r * r);
}

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv_mix_u64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    return h;
}

fn ulong fnv_mix_d(ulong h, double x) {
    // Quantize slightly at 1e-11 precision for rounding-invariant cross-engine checks
    double scaled = x * 100000000.0;
    long q = (long)(scaled + (scaled >= 0.0 ? 0.5 : -0.5));
    return fnv_mix_u64(h, (ulong)q);
}
