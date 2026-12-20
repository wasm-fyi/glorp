module dsp_math;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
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

float dsp_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

float dsp_clampf(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

float dsp_sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    float t = x;
    float s = 1.0f;
    while (t > 4.0f) { t *= 0.25f; s *= 2.0f; }
    while (t > 0.0f && t < 0.25f) { t *= 4.0f; s *= 0.5f; }
    g = s * (0.5f + 0.5f * t);
    for (int i = 0; i < 6; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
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

float dsp_sinf(float x) {
    return cast(float)dsp_sin(cast(double)x);
}

float dsp_cosf(float x) {
    return cast(float)dsp_cos(cast(double)x);
}

float dsp_expf(float x) {
    if (x > 30.0f) x = 30.0f;
    if (x < -30.0f) return 0.0f;
    int k = cast(int)(x / cast(float)LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    float r = x - cast(float)k * cast(float)LN2;
    float term = 1.0f;
    float sum = 1.0f;
    for (int i = 1; i <= 10; i++) {
        term *= r / cast(float)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0f; k--; }
    while (k < 0) { sum *= 0.5f; k++; }
    return sum;
}

float dsp_logf(float x) {
    if (x <= 0.0f) return -30.0f;
    float v = x;
    int e = 0;
    while (v >= 2.0f) { v *= 0.5f; e++; }
    while (v < 1.0f) { v *= 2.0f; e--; }
    float u = (v - 1.0f) / (v + 1.0f);
    float u2 = u * u;
    float term = u;
    float sum = u;
    for (int k = 1; k <= 8; k++) {
        term *= u2;
        sum += term / cast(float)(2 * k + 1);
    }
    return 2.0f * sum + cast(float)e * cast(float)LN2;
}

float dsp_tanhf(float x) {
    if (x > 10.0f) return 1.0f;
    if (x < -10.0f) return -1.0f;
    float e2 = dsp_expf(2.0f * x);
    return (e2 - 1.0f) / (e2 + 1.0f);
}

float dsp_sigmoidf(float x) {
    if (x >= 0.0f) {
        float z = dsp_expf(-x);
        return 1.0f / (1.0f + z);
    } else {
        float z = dsp_expf(x);
        return z / (1.0f + z);
    }
}

// 256-point complex FFT (in-place radix-2 DIT)
void fft256(float* re, float* im) {
    enum int N = 256;
    // Bit-reversal permutation
    int j = 0;
    for (int i = 0; i < N; i++) {
        if (i < j) {
            float tr = re[i]; re[i] = re[j]; re[j] = tr;
            float ti = im[i]; im[i] = im[j]; im[j] = ti;
        }
        int m = N >> 1;
        while (m >= 1 && j >= m) {
            j -= m;
            m >>= 1;
        }
        j += m;
    }

    for (int len = 2; len <= N; len <<= 1) {
        int half = len >> 1;
        double angle = -TWO_PI / cast(double)len;
        float wlen_r = cast(float)dsp_cos(angle);
        float wlen_i = cast(float)dsp_sin(angle);
        for (int i = 0; i < N; i += len) {
            float wr = 1.0f;
            float wi = 0.0f;
            for (int k = 0; k < half; k++) {
                int u = i + k;
                int v = u + half;
                float tr = re[v] * wr - im[v] * wi;
                float ti = re[v] * wi + im[v] * wr;
                re[v] = re[u] - tr;
                im[v] = im[u] - ti;
                re[u] += tr;
                im[u] += ti;
                float nwr = wr * wlen_r - wi * wlen_i;
                wi = wr * wlen_i + wi * wlen_r;
                wr = nwr;
            }
        }
    }
}
