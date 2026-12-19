module math_d;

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

double abs_d(double x) {
    return x < 0.0 ? -x : x;
}

double min_d(double a, double b) {
    return a < b ? a : b;
}

double max_d(double a, double b) {
    return a > b ? a : b;
}

double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 24; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

double exp_d(double x) {
    if (x > 700.0) x = 700.0;
    if (x < -700.0) return 0.0;
    enum double LN2 = 0.693147180559945309417;
    enum double INV_LN2 = 1.44269504088896340736;

    double kf = x * INV_LN2;
    int k = cast(int)(kf >= 0.0 ? kf + 0.5 : kf - 0.5);
    double r = x - cast(double)k * LN2;

    /* Degree-9 Taylor polynomial for exp(r), |r| <= ln(2)/2 */
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
        r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 + r * (1.0 / 40320.0))))))));

    if (k > 0) {
        for (int i = 0; i < k; i++) p *= 2.0;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) p *= 0.5;
    }
    return p;
}

double ln_d(double x) {
    if (x <= 0.0) return -1e30;
    enum double LN2 = 0.693147180559945309417;
    enum double SQRT2 = 1.41421356237309504880;
    enum double INV_SQRT2 = 0.70710678118654752440;

    int k = 0;
    double m = x;
    while (m > SQRT2) {
        m *= 0.5;
        k++;
    }
    while (m < INV_SQRT2) {
        m *= 2.0;
        k--;
    }

    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = u;
    for (int n = 3; n <= 17; n += 2) {
        term *= u2;
        sum += term / cast(double)n;
    }
    return 2.0 * sum + cast(double)k * LN2;
}

double pow_d(double base, double ex) {
    if (base <= 0.0) return 0.0;
    return exp_d(ex * ln_d(base));
}
