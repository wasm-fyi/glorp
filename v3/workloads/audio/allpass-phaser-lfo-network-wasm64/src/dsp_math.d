module dsp_math;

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
enum double LN2 = 0.69314718055994530942;

double dsp_fabs(double x) {
    return x < 0.0 ? -x : x;
}

float dsp_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

float dsp_clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double dsp_reduce_pi(double x) {
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

double dsp_sin(double x) {
    x = dsp_reduce_pi(x);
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

double dsp_cos(double x) {
    return dsp_sin(x + HALF_PI);
}

double dsp_tan(double x) {
    double c = dsp_cos(x);
    if (dsp_fabs(c) < 1e-12) c = (c < 0.0) ? -1e-12 : 1e-12;
    return dsp_sin(x) / c;
}

double dsp_exp(double x) {
    if (x > 40.0) x = 40.0;
    if (x < -40.0) return 0.0;
    int k = cast(int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 12; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0; k--; }
    while (k < 0) { sum *= 0.5; k++; }
    return sum;
}

float dsp_tanhf(float x) {
    if (x > 4.5f) return 1.0f;
    if (x < -4.5f) return -1.0f;
    float x2 = x * x;
    float num = x * (135135.0f + x2 * (17325.0f + x2 * (378.0f + x2)));
    float den = 135135.0f + x2 * (62370.0f + x2 * (3150.0f + 28.0f * x2));
    return num / den;
}

float dsp_sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 8; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}
