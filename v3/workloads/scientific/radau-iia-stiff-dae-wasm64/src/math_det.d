module math_det;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) @trusted {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) {
        p[i] = b;
    }
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) @trusted {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double detSqrt(double x) pure @safe;

pragma(LDC_intrinsic, "llvm.fabs.f64")
double detFabs(double x) pure @safe;

double detMin(double a, double b) pure @safe {
    return a < b ? a : b;
}

double detMax(double a, double b) pure @safe {
    return a > b ? a : b;
}

double detExp(double x) pure @trusted {
    enum double LN2 = 0.693147180559945309417;
    enum double INV_LN2 = 1.44269504088896340736;
    if (x > 80.0) return 5.54062238439351e34;
    if (x < -80.0) return 0.0;
    double kf = x * INV_LN2;
    long k = kf >= 0.0 ? cast(long)(kf + 0.5) : cast(long)(kf - 0.5);
    double r = x - cast(double)k * LN2;
    double p = 1.0 / 39916800.0;
    p = p * r + 1.0 / 3628800.0;
    p = p * r + 1.0 / 362880.0;
    p = p * r + 1.0 / 40320.0;
    p = p * r + 1.0 / 5040.0;
    p = p * r + 1.0 / 720.0;
    p = p * r + 1.0 / 120.0;
    p = p * r + 1.0 / 24.0;
    p = p * r + 1.0 / 6.0;
    p = p * r + 0.5;
    p = p * r + 1.0;
    p = p * r + 1.0;
    ulong bits = cast(ulong)(k + 1023) << 52;
    return p * (*cast(double*)&bits);
}

double detLn(double x) pure @trusted {
    enum double LN2 = 0.693147180559945309417;
    if (x <= 0.0) return -80.0;
    ulong bits = *cast(ulong*)&x;
    int e = cast(int)((bits >> 52) & 0x7FFUL) - 1023;
    ulong mBits = (bits & 0x000FFFFFFFFFFFFFUL) | (1023UL << 52);
    double m = *cast(double*)&mBits;
    if (m > 1.4142135623730951) {
        m *= 0.5;
        e++;
    }
    double t = (m - 1.0) / (m + 1.0);
    double t2 = t * t;
    double poly = 1.0 + t2 * (1.0 / 3.0 + t2 * (1.0 / 5.0 + t2 * (1.0 / 7.0
        + t2 * (1.0 / 9.0 + t2 * (1.0 / 11.0 + t2 * (1.0 / 13.0))))));
    return cast(double)e * LN2 + 2.0 * t * poly;
}

double detPow(double base, double ex) pure @trusted {
    if (base <= 0.0) return 0.0;
    return detExp(ex * detLn(base));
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
    double clean = (x == 0.0) ? 0.0 : x;
    ulong bits = *cast(ulong*)&clean;
    return fnv1aMixU64(h, bits);
}
