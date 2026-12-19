module math_util;

extern(C) @nogc nothrow:

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

public:

double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

double ln_d(double x) {
    if (x <= 0.0) return -1e300;
    enum double LN2 = 0.69314718055994530941723212145818;
    enum double SQRT2 = 1.4142135623730950488016887242097;
    int k = 0;
    while (x >= SQRT2) {
        x *= 0.5;
        k += 1;
    }
    while (x < 0.5 * SQRT2) {
        x *= 2.0;
        k -= 1;
    }
    // Now x in [sqrt(2)/2, sqrt(2)], u = (x - 1) / (x + 1)
    double u = (x - 1.0) / (x + 1.0);
    double u2 = u * u;
    double sum = 0.0;
    double term = u;
    for (int n = 1; n <= 19; n += 2) {
        sum += term / cast(double)n;
        term *= u2;
    }
    return 2.0 * sum + cast(double)k * LN2;
}

double exp_d(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;
    enum double LN2 = 0.69314718055994530941723212145818;
    enum double INV_LN2 = 1.4426950408889634073599246810019;
    int k = cast(int)(x * INV_LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int n = 1; n <= 16; n++) {
        term *= r / cast(double)n;
        sum += term;
    }
    if (k > 0) {
        for (int i = 0; i < k; i++) sum *= 2.0;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) sum *= 0.5;
    }
    return sum;
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnv1a64_bytes(ulong h, const(ubyte)* data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 0x100000001b3UL;
    }
    return h;
}

ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

ulong fnv1a64_f64_quant(ulong h, double v, double scale) {
    long q = cast(long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a64_u64(h, cast(ulong)q);
}
