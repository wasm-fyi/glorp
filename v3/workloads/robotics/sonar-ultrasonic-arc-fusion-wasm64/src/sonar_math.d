module sonar_math;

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

double s_fabs(double x) {
    return x < 0.0 ? -x : x;
}

float s_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

float s_clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double s_wrap_angle(double a) {
    long k = cast(long)(a / TWO_PI);
    a -= cast(double)k * TWO_PI;
    while (a > PI) a -= TWO_PI;
    while (a < -PI) a += TWO_PI;
    return a;
}

double s_sin(double x) {
    x = s_wrap_angle(x);
    if (x > HALF_PI) x = PI - x;
    else if (x < -HALF_PI) x = -PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 8; k++) {
        term *= -x2 / cast(double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

double s_cos(double x) {
    return s_sin(x + HALF_PI);
}

double s_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = (x >= 1.0) ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double s_atan_unit(double z) {
    // High-accuracy minimax/rational approx for |z| <= 1
    double z2 = z * z;
    return z * (0.99997726 - z2 * (0.33262347 - z2 * (0.19354346 - z2 * (0.11643287 - z2 * (0.05265332 - 0.01172120 * z2)))));
}

double s_atan2(double y, double x) {
    if (x == 0.0 && y == 0.0) return 0.0;
    double ax = s_fabs(x);
    double ay = s_fabs(y);
    double a;
    if (ax >= ay) {
        a = s_atan_unit(ay / ax);
    } else {
        a = HALF_PI - s_atan_unit(ax / ay);
    }
    if (x < 0.0) a = PI - a;
    if (y < 0.0) a = -a;
    return a;
}
