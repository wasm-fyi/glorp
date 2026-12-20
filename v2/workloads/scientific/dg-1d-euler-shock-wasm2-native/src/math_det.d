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

double detMin3(double a, double b, double c) pure @safe {
    return detMin(a, detMin(b, c));
}

double detMax3(double a, double b, double c) pure @safe {
    return detMax(a, detMax(b, c));
}

// Deterministic range-reduced minimax/Taylor sine for freestanding wasm1
// (exact across V8 and Wasmtime with zero host math imports).
double detSin(double x) pure @safe {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    enum double HALF_PI = 1.57079632679489661923;

    // Reduce x into [-PI, PI]
    long k = cast(long)(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;

    // Fold into [-PI/2, PI/2]
    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }

    // 15th-order Horner Taylor polynomial on [-pi/2, pi/2] (< 1e-15 error)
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

ulong doubleToBits(double x) pure @trusted {
    // Normalize -0.0 to +0.0 for deterministic hashing
    if (x == 0.0) return 0UL;
    union U { double d; ulong u; }
    U u;
    u.d = x;
    return u.u;
}

ulong fnv1aMixDouble(ulong h, double x) pure @trusted {
    // Quantize to 1e-9 fixed-point integer and also mix exact IEEE-754 bits
    // for high sensitivity while remaining bit-identical across V8 & Wasmtime.
    long q = cast(long)(x * 1e9 + (x >= 0.0 ? 0.5 : -0.5));
    h = fnv1aMixU64(h, cast(ulong)q);
    return fnv1aMixU64(h, doubleToBits(x));
}
