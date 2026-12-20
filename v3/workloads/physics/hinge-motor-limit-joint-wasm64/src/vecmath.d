module vecmath;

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

double m_fabs(double x) { return x < 0.0 ? -x : x; }
double m_clamp(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double m_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double m_reduce_pi(double x) {
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

double m_sin(double x) {
    x = m_reduce_pi(x);
    if (x > HALF_PI) x = PI - x;
    else if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 10; k++) {
        term *= -x2 / cast(double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

double m_cos(double x) {
    return m_sin(x + HALF_PI);
}

double m_atan_unit(double z) {
    // 7th-order minimax/Padé approximation on |z| <= 1
    double z2 = z * z;
    double num = z * (1.0 + 0.372003 * z2 + 0.017605 * z2 * z2);
    double den = 1.0 + 0.705336 * z2 + 0.104556 * z2 * z2;
    return num / den;
}

double m_atan2(double y, double x) {
    if (m_fabs(x) < 1e-18 && m_fabs(y) < 1e-18) return 0.0;
    double ax = m_fabs(x);
    double ay = m_fabs(y);
    double a;
    if (ax >= ay) {
        a = m_atan_unit(ay / ax);
    } else {
        a = HALF_PI - m_atan_unit(ax / ay);
    }
    if (x < 0.0) a = PI - a;
    if (y < 0.0) a = -a;
    return a;
}

struct Vec3 {
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;
}

Vec3 v_add(Vec3 a, Vec3 b) { return Vec3(a.x + b.x, a.y + b.y, a.z + b.z); }
Vec3 v_sub(Vec3 a, Vec3 b) { return Vec3(a.x - b.x, a.y - b.y, a.z - b.z); }
Vec3 v_scale(Vec3 a, double s) { return Vec3(a.x * s, a.y * s, a.z * s); }
double v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

Vec3 v_cross(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

double v_norm_sq(Vec3 a) { return a.x * a.x + a.y * a.y + a.z * a.z; }
double v_norm(Vec3 a) { return m_sqrt(v_norm_sq(a)); }

Vec3 v_unit(Vec3 a) {
    double n = v_norm(a);
    if (n < 1e-15) return Vec3(0.0, 1.0, 0.0);
    return v_scale(a, 1.0 / n);
}

struct Quat {
    double x = 0.0;
    double y = 0.0;
    double z = 0.0;
    double w = 1.0;
}

Quat q_norm(Quat q) {
    double l = m_sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (l < 1e-15) return Quat(0.0, 0.0, 0.0, 1.0);
    double inv = 1.0 / l;
    return Quat(q.x * inv, q.y * inv, q.z * inv, q.w * inv);
}

Vec3 q_rot(Quat q, Vec3 v) {
    Vec3 u = Vec3(q.x, q.y, q.z);
    Vec3 t = v_scale(v_cross(u, v), 2.0);
    return v_add(v, v_add(v_scale(t, q.w), v_cross(u, t)));
}

Quat q_integrate(Quat q, Vec3 omega, double dt) {
    double ang = v_norm(omega) * dt;
    if (ang < 1e-14) return q;
    double half = 0.5 * ang;
    double s = m_sin(half) / ang * dt;
    double c = m_cos(half);
    Quat dq = Quat(omega.x * s, omega.y * s, omega.z * s, c);
    // dq * q
    Quat res = Quat(
        dq.w * q.x + dq.x * q.w + dq.y * q.z - dq.z * q.y,
        dq.w * q.y - dq.x * q.z + dq.y * q.w + dq.z * q.x,
        dq.w * q.z + dq.x * q.y - dq.y * q.x + dq.z * q.w,
        dq.w * q.w - dq.x * q.x - dq.y * q.y - dq.z * q.z
    );
    return q_norm(res);
}

struct Mat3 {
    double[9] m;
}

Mat3 mat3_from_quat(Quat q) {
    double xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z;
    double xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z;
    double wx = q.w * q.x, wy = q.w * q.y, wz = q.w * q.z;
    Mat3 r;
    r.m[0] = 1.0 - 2.0 * (yy + zz); r.m[1] = 2.0 * (xy - wz);       r.m[2] = 2.0 * (xz + wy);
    r.m[3] = 2.0 * (xy + wz);       r.m[4] = 1.0 - 2.0 * (xx + zz); r.m[5] = 2.0 * (yz - wx);
    r.m[6] = 2.0 * (xz - wy);       r.m[7] = 2.0 * (yz + wx);       r.m[8] = 1.0 - 2.0 * (xx + yy);
    return r;
}

Vec3 mat3_mul_vec(ref const Mat3 A, Vec3 v) {
    return Vec3(
        A.m[0] * v.x + A.m[1] * v.y + A.m[2] * v.z,
        A.m[3] * v.x + A.m[4] * v.y + A.m[5] * v.z,
        A.m[6] * v.x + A.m[7] * v.y + A.m[8] * v.z
    );
}
