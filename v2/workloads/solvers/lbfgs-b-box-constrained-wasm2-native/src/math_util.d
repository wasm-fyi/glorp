module math_util;

version (WebAssembly) {
    @nogc nothrow:
    extern (C) void* memset(void* dst, int val, size_t n) {
        ubyte* p = cast(ubyte*)dst;
        ubyte b = cast(ubyte)val;
        for (size_t i = 0; i < n; i++) {
            p[i] = b;
        }
        return dst;
    }

    extern (C) void* memcpy(void* dst, const(void)* src, size_t n) {
        ubyte* d = cast(ubyte*)dst;
        const(ubyte)* s = cast(const(ubyte)*)src;
        for (size_t i = 0; i < n; i++) {
            d[i] = s[i];
        }
        return dst;
    }

    extern (C) void* memmove(void* dst, const(void)* src, size_t n) {
        ubyte* d = cast(ubyte*)dst;
        const(ubyte)* s = cast(const(ubyte)*)src;
        if (d < s) {
            for (size_t i = 0; i < n; i++) d[i] = s[i];
        } else if (d > s) {
            for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
        }
        return dst;
    }
}

@nogc nothrow pure:

enum double PI = 3.14159265358979323846;
enum double TWO_PI = 6.28318530717958647692;
enum double HALF_PI = 1.57079632679489661923;
enum double LN2 = 0.69314718055994530942;

double dabs(double x) {
    return x < 0.0 ? -x : x;
}

double dmin(double a, double b) {
    return a < b ? a : b;
}

double dmax(double a, double b) {
    return a > b ? a : b;
}

double dclamp(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

double dsqrt(double x) {
    if (x <= 0.0) return 0.0;
    double y = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

double dexp(double x) {
    if (x > 700.0) return 1e300;
    if (x < -700.0) return 0.0;
    // x = k * ln2 + r, |r| <= ln2/2
    double kd = x / LN2;
    long k = cast(long)(kd >= 0.0 ? kd + 0.5 : kd - 0.5);
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 14; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    if (k > 0) {
        for (long i = 0; i < k; i++) sum *= 2.0;
    } else if (k < 0) {
        for (long i = 0; i < -k; i++) sum *= 0.5;
    }
    return sum;
}

double dsin(double x) {
    // Reduce to [-PI, PI]
    long q = cast(long)(x / TWO_PI);
    double r = x - cast(double)q * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    if (r > HALF_PI) r = PI - r;
    if (r < -HALF_PI) r = -PI - r;
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int k = 1; k <= 9; k++) {
        term *= -r2 / cast(double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

double dcos(double x) {
    return dsin(x + HALF_PI);
}

double dotProd(const double* a, const double* b, int n) {
    double s = 0.0;
    for (int i = 0; i < n; i++) {
        s += a[i] * b[i];
    }
    return s;
}

double norm2Sq(const double* a, int n) {
    return dotProd(a, a, n);
}

// Projected gradient infinity norm: || P(x - g, l, u) - x ||_inf
double projGradInfNorm(const double* x, const double* g, const double* l, const double* u,
                       const ubyte* boundType, int n) {
    double maxNorm = 0.0;
    for (int i = 0; i < n; i++) {
        double p = x[i] - g[i];
        ubyte bt = boundType[i];
        if ((bt == 1 || bt == 2) && p < l[i]) p = l[i];
        if ((bt == 2 || bt == 3) && p > u[i]) p = u[i];
        double diff = dabs(p - x[i]);
        if (diff > maxNorm) maxNorm = diff;
    }
    return maxNorm;
}

// Solve A * x = b in-place on A (size dim x dim, stride MAX_2M) via Gaussian elimination with partial pivoting.
bool solveLinearSystem(double* A, int stride, double* b, int dim) {
    for (int k = 0; k < dim; k++) {
        int piv = k;
        double maxV = dabs(A[k * stride + k]);
        for (int i = k + 1; i < dim; i++) {
            double v = dabs(A[i * stride + k]);
            if (v > maxV) {
                maxV = v;
                piv = i;
            }
        }
        if (maxV < 1e-14) {
            return false;
        }
        if (piv != k) {
            for (int j = k; j < dim; j++) {
                double tmp = A[k * stride + j];
                A[k * stride + j] = A[piv * stride + j];
                A[piv * stride + j] = tmp;
            }
            double tb = b[k];
            b[k] = b[piv];
            b[piv] = tb;
        }
        double invDiag = 1.0 / A[k * stride + k];
        for (int i = k + 1; i < dim; i++) {
            double factor = A[i * stride + k] * invDiag;
            if (factor == 0.0) continue;
            for (int j = k; j < dim; j++) {
                A[i * stride + j] -= factor * A[k * stride + j];
            }
            b[i] -= factor * b[k];
        }
    }
    for (int i = dim - 1; i >= 0; i--) {
        double s = b[i];
        for (int j = i + 1; j < dim; j++) {
            s -= A[i * stride + j] * b[j];
        }
        b[i] = s / A[i * stride + i];
    }
    return true;
}

ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}
