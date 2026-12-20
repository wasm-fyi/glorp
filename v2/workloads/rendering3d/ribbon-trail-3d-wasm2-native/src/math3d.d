module math3d;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        d[i] = v;
    }
    return dst;
}

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;

double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double wrap_angle(double a) {
    while (a > PI) a -= TWO_PI;
    while (a < -PI) a += TWO_PI;
    return a;
}

double sin_d(double x) {
    x = wrap_angle(x);
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 7; i++) {
        double d1 = cast(double)(2 * i);
        double d2 = cast(double)(2 * i + 1);
        term = -term * x2 / (d1 * d2);
        sum += term;
    }
    return sum;
}

double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

struct Vec3 {
    double x;
    double y;
    double z;
}

Vec3 v_add(Vec3 a, Vec3 b) {
    return Vec3(a.x + b.x, a.y + b.y, a.z + b.z);
}

Vec3 v_sub(Vec3 a, Vec3 b) {
    return Vec3(a.x - b.x, a.y - b.y, a.z - b.z);
}

Vec3 v_scale(Vec3 a, double s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

double v_dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 v_cross(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

double v_len(Vec3 a) {
    return sqrt_d(v_dot(a, a));
}

Vec3 v_norm(Vec3 a) {
    double l = v_len(a);
    if (l < 1e-12) return Vec3(0.0, 1.0, 0.0);
    return v_scale(a, 1.0 / l);
}

Vec3 catmull_rom_pos(Vec3 p0, Vec3 p1, Vec3 p2, Vec3 p3, double t) {
    double t2 = t * t;
    double t3 = t2 * t;
    Vec3 a = v_scale(p1, 2.0);
    Vec3 b = v_sub(p2, p0);
    Vec3 c = v_add(v_sub(v_scale(p0, 2.0), v_scale(p1, 5.0)), v_sub(v_scale(p2, 4.0), p3));
    Vec3 d = v_add(v_sub(v_scale(p1, 3.0), p0), v_sub(p3, v_scale(p2, 3.0)));
    return v_scale(
        v_add(a, v_add(v_scale(b, t), v_add(v_scale(c, t2), v_scale(d, t3)))),
        0.5
    );
}

Vec3 catmull_rom_tangent(Vec3 p0, Vec3 p1, Vec3 p2, Vec3 p3, double t) {
    double t2 = t * t;
    Vec3 b = v_sub(p2, p0);
    Vec3 c = v_add(v_sub(v_scale(p0, 2.0), v_scale(p1, 5.0)), v_sub(v_scale(p2, 4.0), p3));
    Vec3 d = v_add(v_sub(v_scale(p1, 3.0), p0), v_sub(p3, v_scale(p2, 3.0)));
    Vec3 vel = v_scale(
        v_add(b, v_add(v_scale(c, 2.0 * t), v_scale(d, 3.0 * t2))),
        0.5
    );
    return v_norm(vel);
}

struct Frame {
    Vec3 t;
    Vec3 n;
    Vec3 b;
}

Frame init_bishop_frame(Vec3 tangent, Vec3 up_hint) {
    Vec3 t = v_norm(tangent);
    Vec3 ref_v = fabs_d(v_dot(t, up_hint)) > 0.95 ? Vec3(1.0, 0.0, 0.0) : up_hint;
    Vec3 b = v_norm(v_cross(t, ref_v));
    Vec3 n = v_norm(v_cross(b, t));
    return Frame(t, n, b);
}

// Double-reflection Rotation-Minimizing Frame (Bishop parallel-transport) step
Frame bishop_transport(Vec3 p_prev, Frame f_prev, Vec3 p_cur, Vec3 t_cur) {
    Vec3 t1 = v_norm(t_cur);
    Vec3 v1 = v_sub(p_cur, p_prev);
    double c1 = v_dot(v1, v1);
    if (c1 < 1e-12) {
        Vec3 b = v_norm(v_cross(t1, f_prev.n));
        Vec3 n = v_norm(v_cross(b, t1));
        return Frame(t1, n, b);
    }

    // Reflect f_prev.n and f_prev.t across plane perpendicular to v1
    Vec3 n_l = v_sub(f_prev.n, v_scale(v1, (2.0 / c1) * v_dot(v1, f_prev.n)));
    Vec3 t_l = v_sub(f_prev.t, v_scale(v1, (2.0 / c1) * v_dot(v1, f_prev.t)));

    // Reflect n_l across bisector plane of t_l and t1
    Vec3 v2 = v_sub(t1, t_l);
    double c2 = v_dot(v2, v2);
    Vec3 n1 = c2 < 1e-12
        ? n_l
        : v_sub(n_l, v_scale(v2, (2.0 / c2) * v_dot(v2, n_l)));

    n1 = v_norm(v_sub(n1, v_scale(t1, v_dot(n1, t1))));
    Vec3 b1 = v_norm(v_cross(t1, n1));
    return Frame(t1, n1, b1);
}
