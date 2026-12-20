module math_det;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) @trusted {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) p[i] = b;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) @trusted {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double detSqrt(double x) pure @safe;

pragma(LDC_intrinsic, "llvm.fabs.f64")
double detFabs(double x) pure @safe;

double detSin(double x) pure @safe {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    enum double HALF_PI = 1.57079632679489661923;

    long k = cast(long)(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    if (r > HALF_PI) r = PI - r;
    else if (r < -HALF_PI) r = -PI - r;

    double r2 = r * r;
    double poly = 1.0
        + r2 * (-1.0 / 6.0
        + r2 * ( 1.0 / 120.0
        + r2 * (-1.0 / 5040.0
        + r2 * ( 1.0 / 362880.0
        + r2 * (-1.0 / 39916800.0
        + r2 * ( 1.0 / 6227020800.0
        + r2 * (-1.0 / 1307674368000.0)))))));
    return r * poly;
}

double detCos(double x) pure @safe {
    return detSin(x + 1.57079632679489661923);
}

double detPow(double base, double exp) pure @safe {
    // Simple integer/fractional power via exp/ln not needed if we compute nth roots by Newton
    if (exp == 0.0) return 1.0;
    return base;
}

double detNthRoot(double x, int n) pure @safe {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? 1.5 : 0.8;
    double nf = cast(double)n;
    for (int it = 0; it < 24; it++) {
        double gp = 1.0;
        for (int i = 0; i < n - 1; i++) gp *= g;
        double next = ((nf - 1.0) * g + x / gp) / nf;
        if (detFabs(next - g) <= 1e-13 * g) return next;
        g = next;
    }
    return g;
}

ulong fnv1aInit() pure @safe {
    return 14695981039346656037UL;
}

ulong fnv1aMixU64(ulong h, ulong v) pure @safe {
    enum ulong PRIME = 1099511628211UL;
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xFFUL);
        h *= PRIME;
        v >>= 8;
    }
    return h;
}

ulong fnv1aMixDouble(ulong h, double x) pure @trusted {
    long q = cast(long)(x * 1e7 + (x >= 0.0 ? 0.5 : -0.5));
    h = fnv1aMixU64(h, cast(ulong)q);
    if (x == 0.0) return fnv1aMixU64(h, 0UL);
    union U { double d; ulong u; }
    U u;
    u.d = x;
    return fnv1aMixU64(h, u.u);
}
