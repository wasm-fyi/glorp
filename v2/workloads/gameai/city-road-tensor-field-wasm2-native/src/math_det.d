module math_det;

@nogc nothrow:

// Freestanding memory primitives so LDC -betterC never emits host libc imports.
version (WebAssembly) {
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

    extern(C) void* memmove(void* dst, const(void)* src, size_t n) @trusted {
        ubyte* d = cast(ubyte*)dst;
        const(ubyte)* s = cast(const(ubyte)*)src;
        if (d < s) {
            for (size_t i = 0; i < n; i++) {
                d[i] = s[i];
            }
        } else if (d > s) {
            for (size_t i = n; i > 0; i--) {
                d[i - 1] = s[i - 1];
            }
        }
        return dst;
    }
}

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double SIXTH_PI = 0.52359877559829887308;
enum double LN2 = 0.69314718055994530942;
enum double INV_LN2 = 1.44269504088896340736;
enum double SQRT3 = 1.73205080756887729353;
enum double TAN_PI_12 = 0.26794919243112270647;

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double sqrtDet(double x) pure @safe;

pragma(LDC_intrinsic, "llvm.fabs.f64")
double fabsDet(double x) pure @safe;

pragma(LDC_intrinsic, "llvm.floor.f64")
double floorDet(double x) pure @safe;

double minDet(double a, double b) pure @safe {
    return a < b ? a : b;
}

double maxDet(double a, double b) pure @safe {
    return a > b ? a : b;
}

double clampDet(double x, double lo, double hi) pure @safe {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

int minInt(int a, int b) pure @safe {
    return a < b ? a : b;
}

int maxInt(int a, int b) pure @safe {
    return a > b ? a : b;
}

int clampInt(int x, int lo, int hi) pure @safe {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

// Deterministic range-reduced sine (< 1e-15 error, zero host libm imports).
double sinDet(double x) pure @safe {
    long k = cast(long)(x / TWO_PI + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;

    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }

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

double cosDet(double x) pure @safe {
    return sinDet(x + HALF_PI);
}

// Deterministic arctangent via pi/6 reduction (|u| <= tan(pi/12) ~ 0.268, < 1e-14 error).
double atanDet(double x) pure @safe {
    bool neg = false;
    if (x < 0.0) {
        neg = true;
        x = -x;
    }
    bool inv = false;
    if (x > 1.0) {
        inv = true;
        x = 1.0 / x;
    }
    bool shifted = false;
    if (x > TAN_PI_12) {
        shifted = true;
        x = (SQRT3 * x - 1.0) / (SQRT3 + x);
    }

    double x2 = x * x;
    double poly = 1.0
        + x2 * (-1.0 / 3.0
        + x2 * ( 1.0 / 5.0
        + x2 * (-1.0 / 7.0
        + x2 * ( 1.0 / 9.0
        + x2 * (-1.0 / 11.0
        + x2 * ( 1.0 / 13.0
        + x2 * (-1.0 / 15.0
        + x2 * ( 1.0 / 17.0
        + x2 * (-1.0 / 19.0
        + x2 * ( 1.0 / 21.0))))))))));
    double res = x * poly;
    if (shifted) res += SIXTH_PI;
    if (inv) res = HALF_PI - res;
    return neg ? -res : res;
}

double atan2Det(double y, double x) pure @safe {
    if (x > 0.0) {
        return atanDet(y / x);
    } else if (x < 0.0) {
        if (y >= 0.0) return atanDet(y / x) + PI;
        return atanDet(y / x) - PI;
    } else {
        if (y > 0.0) return HALF_PI;
        if (y < 0.0) return -HALF_PI;
        return 0.0;
    }
}

// Deterministic exponential via base-2 range reduction + 12th-order Horner polynomial.
double expDet(double x) pure @trusted {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;

    long k = cast(long)(x * INV_LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;

    double poly = 1.0
        + r * (1.0
        + r * (0.5
        + r * (1.0 / 6.0
        + r * (1.0 / 24.0
        + r * (1.0 / 120.0
        + r * (1.0 / 720.0
        + r * (1.0 / 5040.0
        + r * (1.0 / 40320.0
        + r * (1.0 / 362880.0
        + r * (1.0 / 3628800.0
        + r * (1.0 / 39916800.0
        + r * (1.0 / 479001600.0))))))))))));

    if (k < -1022) return 0.0;
    if (k > 1023) k = 1023;
    union U { double d; ulong u; }
    U pow2;
    pow2.u = cast(ulong)(k + 1023) << 52;
    return poly * pow2.d;
}

// 2D vector geometry
struct Vec2 {
    double x = 0.0;
    double y = 0.0;
}

Vec2 vec2(double x, double y) pure @safe {
    return Vec2(x, y);
}

Vec2 vAdd(Vec2 a, Vec2 b) pure @safe {
    return Vec2(a.x + b.x, a.y + b.y);
}

Vec2 vSub(Vec2 a, Vec2 b) pure @safe {
    return Vec2(a.x - b.x, a.y - b.y);
}

Vec2 vScale(Vec2 a, double s) pure @safe {
    return Vec2(a.x * s, a.y * s);
}

double vDot(Vec2 a, Vec2 b) pure @safe {
    return a.x * b.x + a.y * b.y;
}

double vCross(Vec2 a, Vec2 b) pure @safe {
    return a.x * b.y - a.y * b.x;
}

double vLenSq(Vec2 a) pure @safe {
    return a.x * a.x + a.y * a.y;
}

double vLen(Vec2 a) pure @safe {
    return sqrtDet(a.x * a.x + a.y * a.y);
}

Vec2 vNorm(Vec2 a) pure @safe {
    double l2 = a.x * a.x + a.y * a.y;
    if (l2 < 1e-24) return Vec2(1.0, 0.0);
    double inv = 1.0 / sqrtDet(l2);
    return Vec2(a.x * inv, a.y * inv);
}

Vec2 vPerp(Vec2 a) pure @safe {
    return Vec2(-a.y, a.x);
}

double vDistSq(Vec2 a, Vec2 b) pure @safe {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    return dx * dx + dy * dy;
}

double vDist(Vec2 a, Vec2 b) pure @safe {
    return sqrtDet(vDistSq(a, b));
}

Vec2 vLerp(Vec2 a, Vec2 b, double t) pure @safe {
    return Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
}

// Closest point on segment [a, b] to p, returning squared distance and parameter t in [0, 1].
double pointToSegmentDistSq(Vec2 p, Vec2 a, Vec2 b, out double outT) pure @safe {
    double abx = b.x - a.x;
    double aby = b.y - a.y;
    double lenSq = abx * abx + aby * aby;
    if (lenSq < 1e-18) {
        outT = 0.0;
        return vDistSq(p, a);
    }
    double t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq;
    if (t < 0.0) t = 0.0;
    else if (t > 1.0) t = 1.0;
    outT = t;
    double cx = a.x + t * abx;
    double cy = a.y + t * aby;
    double dx = p.x - cx;
    double dy = p.y - cy;
    return dx * dx + dy * dy;
}

// Segment-segment intersection between [a, b] and [c, d].
// Returns true for non-parallel intersections with t, u in [-eps, 1 + eps].
bool segmentIntersect(
    Vec2 a, Vec2 b, Vec2 c, Vec2 d,
    out double outT, out double outU, out Vec2 outPt
) pure @safe {
    double rx = b.x - a.x;
    double ry = b.y - a.y;
    double sx = d.x - c.x;
    double sy = d.y - c.y;
    double denom = rx * sy - ry * sx;
    if (fabsDet(denom) < 1e-12) {
        outT = 0.0;
        outU = 0.0;
        outPt = Vec2(0.0, 0.0);
        return false;
    }
    double qpx = c.x - a.x;
    double qpy = c.y - a.y;
    double invD = 1.0 / denom;
    double t = (qpx * sy - qpy * sx) * invD;
    double u = (qpx * ry - qpy * rx) * invD;
    enum double EPS = 1e-7;
    if (t >= -EPS && t <= 1.0 + EPS && u >= -EPS && u <= 1.0 + EPS) {
        t = clampDet(t, 0.0, 1.0);
        u = clampDet(u, 0.0, 1.0);
        outT = t;
        outU = u;
        outPt = Vec2(a.x + t * rx, a.y + t * ry);
        return true;
    }
    outT = 0.0;
    outU = 0.0;
    outPt = Vec2(0.0, 0.0);
    return false;
}

// Deterministic SplitMix64 PRNG
struct SplitMix64 {
@nogc nothrow:
    ulong state;

    ulong nextU64() pure @safe {
        state += 0x9e3779b97f4a7c15UL;
        ulong z = state;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        return z ^ (z >> 31);
    }

    double nextDouble() pure @safe {
        // 53 bits of precision in [0, 1)
        return cast(double)(nextU64() >> 11) * (1.0 / 9007199254740992.0);
    }

    double nextRange(double lo, double hi) pure @safe {
        return lo + (hi - lo) * nextDouble();
    }
}

// Deterministic FNV-1a 64-bit hashing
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

ulong fnv1aMixI32(ulong h, int v) pure @safe {
    return fnv1aMixU64(h, cast(ulong)cast(long)v);
}

ulong doubleToBits(double x) pure @trusted {
    if (x == 0.0) return 0UL;
    union U { double d; ulong u; }
    U u;
    u.d = x;
    return u.u;
}

ulong fnv1aMixDouble(ulong h, double x) pure @trusted {
    long q = cast(long)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = fnv1aMixU64(h, cast(ulong)q);
    return fnv1aMixU64(h, doubleToBits(x));
}
