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

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double LN2 = 0.69314718055994530942;

double detSin(double x) pure @safe {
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
    return detSin(x + HALF_PI);
}

double detAtan(double x) pure @safe {
    bool neg = false;
    if (x < 0.0) { neg = true; x = -x; }
    bool recip = false;
    if (x > 1.0) { recip = true; x = 1.0 / x; }
    bool shifted = false;
    enum double TAN_PI_12 = 0.26794919243112270647; // 2 - sqrt(3)
    enum double SQRT3 = 1.73205080756887729353;
    enum double PI_6 = 0.52359877559829887308;
    if (x > TAN_PI_12) {
        shifted = true;
        x = (SQRT3 * x - 1.0) / (SQRT3 + x);
    }
    double x2 = x * x;
    double res = x * (1.0 + x2 * (-1.0 / 3.0 + x2 * (1.0 / 5.0 + x2 * (-1.0 / 7.0 + x2 * (1.0 / 9.0 - x2 / 11.0)))));
    if (shifted) res += PI_6;
    if (recip) res = HALF_PI - res;
    return neg ? -res : res;
}

double detAtan2(double y, double x) pure @safe {
    if (x > 0.0) return detAtan(y / x);
    if (x < 0.0) return (y >= 0.0) ? (detAtan(y / x) + PI) : (detAtan(y / x) - PI);
    if (y > 0.0) return HALF_PI;
    if (y < 0.0) return -HALF_PI;
    return 0.0;
}

double detExp(double x) pure @safe {
    if (x > 700.0) x = 700.0;
    if (x < -700.0) return 0.0;
    int k = cast(int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 18; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0; k--; }
    while (k < 0) { sum *= 0.5; k++; }
    return sum;
}

double detLog(double x) pure @safe {
    if (x <= 0.0) return -1e300;
    int exp2 = 0;
    while (x >= 1.4142135623730950488) { x *= 0.5; exp2++; }
    while (x < 0.7071067811865475244) { x *= 2.0; exp2--; }
    double u = (x - 1.0) / (x + 1.0);
    double u2 = u * u;
    double s = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 / 11.0)))));
    return 2.0 * s + cast(double)exp2 * LN2;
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
    long q = cast(long)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = fnv1aMixU64(h, cast(ulong)q);
    if (x == 0.0) return fnv1aMixU64(h, 0UL);
    union U { double d; ulong u; }
    U u;
    u.d = x;
    return fnv1aMixU64(h, u.u);
}
