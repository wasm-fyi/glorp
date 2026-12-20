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

double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 14; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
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

double sin_d(double x) {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    enum double HALF_PI = 1.57079632679489661923;
    long k = cast(long)(x / TWO_PI);
    double r = x - cast(double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    if (r > HALF_PI) r = PI - r;
    else if (r < -HALF_PI) r = -PI - r;
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int n = 1; n <= 9; n++) {
        term *= -r2 / cast(double)((2 * n) * (2 * n + 1));
        sum += term;
    }
    return sum;
}

double cos_d(double x) {
    return sin_d(x + 1.57079632679489661923);
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double next_uniform(ref ulong state) {
    ulong u = splitmix64(state) >> 11;
    return (cast(double)u + 0.5) * (1.0 / 9007199254740992.0);
}

double next_normal(ref ulong state) {
    double u1 = next_uniform(state);
    if (u1 < 1e-12) u1 = 1e-12;
    double u2 = next_uniform(state);
    return sqrt_d(-2.0 * ln_d(u1)) * cos_d(6.28318530717958647692 * u2);
}

ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

ulong fnv1a64_f64_quant(ulong h, double v, double scale) {
    if (v > 1e9) v = 1e9;
    if (v < -1e9) v = -1e9;
    long q = cast(long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a64_u64(h, cast(ulong)q);
}
