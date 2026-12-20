module math_det;

extern(C) @nogc nothrow:

void* memset(void* dst, int val, size_t count) {
    ubyte* d = cast(ubyte*)dst;
    ubyte b = cast(ubyte)val;
    for (size_t i = 0; i < count; i++) {
        d[i] = b;
    }
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t count) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < count; i++) {
        d[i] = s[i];
    }
    return dst;
}

immutable double PI = 3.14159265358979323846;
immutable double TWO_PI = 6.28318530717958647692;
immutable double HALF_PI = 1.57079632679489661923;

double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

double fsqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 14; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double sin_d(double x) {
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    if (x < 0.0) x += TWO_PI;
    if (x > PI) x -= TWO_PI;
    int sign = 1;
    if (x < 0.0) {
        x = -x;
        sign = -1;
    }
    if (x > HALF_PI) {
        x = PI - x;
    }
    double x2 = x * x;
    double poly = 1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 * (1.0 / 362880.0 - x2 / 39916800.0))));
    return cast(double)sign * x * poly;
}

double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

struct Vec2 {
    double x = 0.0;
    double y = 0.0;

    @nogc nothrow:
    Vec2 add(Vec2 o) const { return Vec2(x + o.x, y + o.y); }
    Vec2 sub(Vec2 o) const { return Vec2(x - o.x, y - o.y); }
    Vec2 mul(double s) const { return Vec2(x * s, y * s); }
    double dot(Vec2 o) const { return x * o.x + y * o.y; }
    double cross(Vec2 o) const { return x * o.y - y * o.x; }
    double lenSq() const { return x * x + y * y; }
    double len() const { return fsqrt_d(x * x + y * y); }

    Vec2 rotate(double c, double s) const {
        return Vec2(x * c - y * s, x * s + y * c);
    }

    Vec2 clamped(double maxLen) const {
        double l2 = lenSq();
        if (l2 <= maxLen * maxLen || l2 < 1e-18) return this;
        double s = maxLen / fsqrt_d(l2);
        return Vec2(x * s, y * s);
    }
}

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}
