module math;

const double PI = 3.14159265358979323846;
const double HALF_PI = 1.57079632679489661923;
const double INV_HALF_PI = 0.63661977236758134308;

struct Vec3 {
    double x;
    double y;
    double z;
}

struct Mat3 {
    double[9] m; // row-major
}

fn void* memcpy(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) { d[i] = s[i]; }
    return dst;
}

fn void* memset(void* dst, int val, usz n) {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) { d[i] = c; }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) { d[i] = s[i]; }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) { d[i - 1] = s[i - 1]; }
    }
    return dst;
}

fn double fabs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double clamp_d(double x, double lo, double hi) @inline {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double m = x;
    double scale = 1.0;
    while (m >= 4.0) { m *= 0.25; scale *= 2.0; }
    while (m < 0.25) { m *= 4.0; scale *= 0.5; }
    double y = 0.5 * (m + 1.0);
    for (int i = 0; i < 6; i++) { y = 0.5 * (y + m / y); }
    return y * scale;
}

fn void sincos_d(double x, double* out_s, double* out_c) {
    double kf = x * INV_HALF_PI;
    int k = (kf >= 0.0) ? (int)(kf + 0.5) : (int)(kf - 0.5);
    double r = x - (double)k * HALF_PI;
    double r2 = r * r;
    double s = r * (1.0 - r2 * (0.16666666666666666 - r2 * (0.008333333333333333 - r2 * (0.0001984126984126984 - r2 * 2.755731922398589e-6))));
    double c = 1.0 - r2 * (0.5 - r2 * (0.041666666666666664 - r2 * (0.001388888888888889 - r2 * 2.48015873015873e-5)));

    int q = k & 3;
    if (q == 0) { *out_s = s; *out_c = c; }
    else if (q == 1) { *out_s = c; *out_c = -s; }
    else if (q == 2) { *out_s = -s; *out_c = -c; }
    else { *out_s = -c; *out_c = s; }
}

fn Vec3 v3_add(Vec3 a, Vec3 b) @inline {
    return { a.x + b.x, a.y + b.y, a.z + b.z };
}

fn Vec3 v3_sub(Vec3 a, Vec3 b) @inline {
    return { a.x - b.x, a.y - b.y, a.z - b.z };
}

fn Vec3 v3_scale(Vec3 a, double s) @inline {
    return { a.x * s, a.y * s, a.z * s };
}

fn double v3_dot(Vec3 a, Vec3 b) @inline {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

fn Vec3 v3_cross(Vec3 a, Vec3 b) @inline {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x,
    };
}

fn Vec3 m3_mul_v3(Mat3 m, Vec3 v) @inline {
    return {
        m.m[0] * v.x + m.m[1] * v.y + m.m[2] * v.z,
        m.m[3] * v.x + m.m[4] * v.y + m.m[5] * v.z,
        m.m[6] * v.x + m.m[7] * v.y + m.m[8] * v.z,
    };
}

fn Vec3 m3_tmul_v3(Mat3 m, Vec3 v) @inline {
    return {
        m.m[0] * v.x + m.m[3] * v.y + m.m[6] * v.z,
        m.m[1] * v.x + m.m[4] * v.y + m.m[7] * v.z,
        m.m[2] * v.x + m.m[5] * v.y + m.m[8] * v.z,
    };
}

fn Mat3 m3_mul(Mat3 a, Mat3 b) {
    Mat3 out;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            out.m[r * 3 + c] =
                a.m[r * 3 + 0] * b.m[0 * 3 + c] +
                a.m[r * 3 + 1] * b.m[1 * 3 + c] +
                a.m[r * 3 + 2] * b.m[2 * 3 + c];
        }
    }
    return out;
}

fn Mat3 m3_rot_z(double angle) {
    double s, c;
    sincos_d(angle, &s, &c);
    return { { c, -s, 0.0, s, c, 0.0, 0.0, 0.0, 1.0 } };
}

fn Mat3 m3_rot_y(double angle) {
    double s, c;
    sincos_d(angle, &s, &c);
    return { { c, 0.0, s, 0.0, 1.0, 0.0, -s, 0.0, c } };
}

fn Mat3 m3_rot_x(double angle) {
    double s, c;
    sincos_d(angle, &s, &c);
    return { { 1.0, 0.0, 0.0, 0.0, c, -s, 0.0, s, c } };
}
