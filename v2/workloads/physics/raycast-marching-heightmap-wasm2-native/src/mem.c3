module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn double m_fabs(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn float m_fabsf(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn float m_minf(float a, float b) @inline {
    return a < b ? a : b;
}

fn float m_maxf(float a, float b) @inline {
    return a > b ? a : b;
}

fn float m_floorf(float x) @inline {
    int i = (int)x;
    return (float)i > x ? (float)(i - 1) : (float)i;
}

fn double m_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? 0.5 * x : 1.0;
    for (int i = 0; i < 14; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double m_sin(double x) {
    const double PI = 3.14159265358979323846;
    const double TWO_PI = 6.28318530717958647692;
    const double HALF_PI = 1.57079632679489661923;
    long k = (long)(x / TWO_PI);
    double r = x - (double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    if (r > HALF_PI) { r = PI - r; }
    else if (r < -HALF_PI) { r = -PI - r; }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int n = 1; n <= 9; n++) {
        term *= -r2 / (double)((2 * n) * (2 * n + 1));
        sum += term;
    }
    return sum;
}

fn double m_cos(double x) {
    return m_sin(x + 1.57079632679489661923);
}
