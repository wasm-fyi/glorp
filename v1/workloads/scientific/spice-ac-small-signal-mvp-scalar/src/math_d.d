module math_d;

import core.simd;

@nogc nothrow:

enum double PI = 3.1415926535897932384626433832795;
enum double TWO_PI = 6.283185307179586476925286766559;
enum double HALF_PI = 1.5707963267948966192313216916398;
enum double LN2 = 0.69314718055994530941723212145818;
enum double LN10 = 2.3025850929940456840179914546844;

union DoubleBits {
    double f;
    ulong u;
}

pragma(inline, true)
double fabsD(double x) {
    return x < 0.0 ? -x : x;
}

double sqrtD(double x) {
    if (x <= 0.0) return 0.0;
    DoubleBits db;
    db.f = x;
    db.u = (db.u >> 1) + 0x1FF8000000000000UL;
    double y = db.f;
    foreach (_; 0 .. 6) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

double expD(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;
    long k = cast(long)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    double sum = 1.0;
    double term = 1.0;
    for (int n = 1; n <= 14; ++n) {
        term *= r / cast(double)n;
        sum += term;
    }
    if (k == 0) return sum;
    long eb = k + 1023;
    if (eb <= 0) return 0.0;
    if (eb >= 2047) return sum * 1e300;
    DoubleBits sc;
    sc.u = (cast(ulong)eb) << 52;
    return sum * sc.f;
}

double logD(double x) {
    if (x <= 0.0) return -1e30;
    DoubleBits db;
    db.f = x;
    long e = cast(long)((db.u >> 52) & 0x7FFUL) - 1023;
    db.u = (db.u & 0x000FFFFFFFFFFFFFUL) | (1023UL << 52);
    double m = db.f;
    if (m > 1.4142135623730951) {
        m *= 0.5;
        e += 1;
    }
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double sum = 0.0;
    double term = y;
    for (int k = 1; k <= 19; k += 2) {
        sum += term / cast(double)k;
        term *= y2;
    }
    return 2.0 * sum + cast(double)e * LN2;
}

double log10D(double x) {
    return logD(x) / LN10;
}

double pow10D(double x) {
    return expD(x * LN10);
}

double atanD(double x) {
    bool neg = x < 0.0;
    if (neg) x = -x;
    bool inv = x > 1.0;
    if (inv) x = 1.0 / x;
    // Range-reduce further for |x| > 0.26794919 (tan(15 deg))
    bool sub = x > 0.2679491924311227;
    if (sub) {
        enum double SQRT3 = 1.7320508075688772;
        x = (x * SQRT3 - 1.0) / (x + SQRT3);
    }
    double x2 = x * x;
    double sum = x;
    double term = x;
    for (int k = 1; k <= 9; ++k) {
        term *= -x2;
        sum += term / cast(double)(2 * k + 1);
    }
    if (sub) sum += PI / 6.0;
    if (inv) sum = HALF_PI - sum;
    return neg ? -sum : sum;
}

double atan2D(double y, double x) {
    if (x > 0.0) return atanD(y / x);
    if (x < 0.0 && y >= 0.0) return atanD(y / x) + PI;
    if (x < 0.0 && y < 0.0) return atanD(y / x) - PI;
    if (y > 0.0) return HALF_PI;
    if (y < 0.0) return -HALF_PI;
    return 0.0;
}

pragma(inline, true)
double2 cpack(double re, double im) {
    double2 v;
    v[0] = re;
    v[1] = im;
    return v;
}

pragma(inline, true)
double2 cmul(double2 a, double2 b) {
    // (a.re*b.re - a.im*b.im, a.re*b.im + a.im*b.re)
    double ar = a[0];
    double ai = a[1];
    double2 t1 = cpack(ar, ar) * b;
    double2 bsw = cpack(-b[1], b[0]);
    double2 t2 = cpack(ai, ai) * bsw;
    return t1 + t2;
}

pragma(inline, true)
double2 cdiv(double2 a, double2 b) {
    double denom = b[0] * b[0] + b[1] * b[1];
    double inv = 1.0 / denom;
    double re = (a[0] * b[0] + a[1] * b[1]) * inv;
    double im = (a[1] * b[0] - a[0] * b[1]) * inv;
    return cpack(re, im);
}

pragma(inline, true)
double cmag2(double2 a) {
    double2 sq = a * a;
    return sq[0] + sq[1];
}

pragma(inline, true)
ulong fnv1aInit() {
    return 14695981039346656037UL;
}

pragma(inline, true)
ulong fnv1aU64(ulong h, ulong v) {
    foreach (s; 0 .. 8) {
        h ^= (v >> (s * 8)) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1aQuant(ulong h, double v, double scale) {
    double sv = v * scale;
    long q = cast(long)(sv >= 0.0 ? sv + 0.5 : sv - 0.5);
    return fnv1aU64(h, cast(ulong)q);
}
