module math3d;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;

double m_fabs(double x) {
    return x < 0.0 ? -x : x;
}

double m_clamp(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double m_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x;
    int shift = 0;
    while (g >= 4.0) { g *= 0.25; shift++; }
    while (g < 0.25) { g *= 4.0; shift--; }
    double r = 0.5 * (1.0 + g);
    for (int i = 0; i < 8; i++) {
        r = 0.5 * (r + g / r);
    }
    while (shift > 0) { r *= 2.0; shift--; }
    while (shift < 0) { r *= 0.5; shift++; }
    return r;
}

private double reduce_pi(double x) {
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

double m_sin(double x) {
    x = reduce_pi(x);
    if (x > HALF_PI) x = PI - x;
    else if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 9; k++) {
        term *= -x2 / cast(double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

double m_cos(double x) {
    return m_sin(x + HALF_PI);
}

double m_tan(double x) {
    double c = m_cos(x);
    if (m_fabs(c) < 1e-12) c = (c < 0.0) ? -1e-12 : 1e-12;
    return m_sin(x) / c;
}

double m_atan2(double y, double x) {
    if (x == 0.0 && y == 0.0) return 0.0;
    double ax = m_fabs(x);
    double ay = m_fabs(y);
    double mn = ax < ay ? ax : ay;
    double mx = ax > ay ? ax : ay;
    double a = mn / mx;
    double s = a * a;
    // 7th-order minimax polynomial for atan(a) on [0, 1]
    double r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a;
    if (ay > ax) r = HALF_PI - r;
    if (x < 0.0) r = PI - r;
    if (y < 0.0) r = -r;
    return r;
}

struct Vec3 {
    double x;
    double y;
    double z;
}

Vec3 v3_make(double x, double y, double z) {
    Vec3 v;
    v.x = x; v.y = y; v.z = z;
    return v;
}

Vec3 v3_add(Vec3 a, Vec3 b) {
    return v3_make(a.x + b.x, a.y + b.y, a.z + b.z);
}

Vec3 v3_sub(Vec3 a, Vec3 b) {
    return v3_make(a.x - b.x, a.y - b.y, a.z - b.z);
}

Vec3 v3_scale(Vec3 a, double s) {
    return v3_make(a.x * s, a.y * s, a.z * s);
}

double v3_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3_make(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

double v3_len2(Vec3 a) {
    return v3_dot(a, a);
}

double v3_len(Vec3 a) {
    return m_sqrt(v3_len2(a));
}

double v3_dist(Vec3 a, Vec3 b) {
    return v3_len(v3_sub(a, b));
}

Vec3 v3_norm(Vec3 a, Vec3 fallback) {
    double l = v3_len(a);
    if (l < 1e-12) return fallback;
    double inv = 1.0 / l;
    return v3_scale(a, inv);
}

// Build an orthonormal basis (u, v) spanning the plane perpendicular to unit vector n.
void build_ortho_basis(Vec3 n, Vec3* u_out, Vec3* v_out) {
    Vec3 up = (m_fabs(n.y) < 0.9) ? v3_make(0.0, 1.0, 0.0) : v3_make(1.0, 0.0, 0.0);
    Vec3 u = v3_norm(v3_cross(up, n), v3_make(1.0, 0.0, 0.0));
    Vec3 v = v3_cross(n, u);
    *u_out = u;
    *v_out = v;
}
