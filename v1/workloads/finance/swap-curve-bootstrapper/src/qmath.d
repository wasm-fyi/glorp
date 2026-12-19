module qmath;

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

enum double LN2 = 0.693147180559945309417232121458;
enum double INV_LN2 = 1.442695040888963407359924681002;

double q_fabs(double x) {
    return x < 0.0 ? -x : x;
}

double q_min(double a, double b) {
    return a < b ? a : b;
}

double q_max(double a, double b) {
    return a > b ? a : b;
}

double q_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double y = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 24; i++) {
        double next = 0.5 * (y + x / y);
        if (q_fabs(next - y) <= 1e-16 * y) break;
        y = next;
    }
    return y;
}

double q_exp(double x) {
    if (x > 50.0) x = 50.0;
    if (x < -50.0) return 0.0;
    double kd = x * INV_LN2;
    int k = cast(int)(kd >= 0.0 ? kd + 0.5 : kd - 0.5);
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 16; i++) {
        term *= r / cast(double)i;
        sum += term;
        if (q_fabs(term) < 1e-17) break;
    }
    if (k > 0) {
        for (int i = 0; i < k; i++) sum *= 2.0;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) sum *= 0.5;
    }
    return sum;
}

double q_log(double x) {
    if (x <= 0.0) return -1e9;
    int k = 0;
    double m = x;
    while (m >= 1.4142135623730950488) {
        m *= 0.5;
        k++;
    }
    while (m < 0.7071067811865475244) {
        m *= 2.0;
        k--;
    }
    // atanh series: ln(m) = 2 * (u + u^3/3 + u^5/5 + ...), u = (m-1)/(m+1)
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = u;
    for (int i = 1; i <= 12; i++) {
        term *= u2;
        sum += term / cast(double)(2 * i + 1);
    }
    return 2.0 * sum + cast(double)k * LN2;
}

enum size_t MAX_LIN_DIM = 32;

/// Solves A * x = b in-place for m <= MAX_LIN_DIM via Gaussian elimination with partial pivoting.
bool solve_linear(size_t m, double* A_in, const(double)* b_in, double* x_out) {
    if (m == 0 || m > MAX_LIN_DIM) return false;
    double[MAX_LIN_DIM * MAX_LIN_DIM] A;
    double[MAX_LIN_DIM] b;
    for (size_t i = 0; i < m; i++) {
        b[i] = b_in[i];
        for (size_t j = 0; j < m; j++) {
            A[i * m + j] = A_in[i * m + j];
        }
    }

    for (size_t col = 0; col < m; col++) {
        size_t piv = col;
        double maxv = q_fabs(A[col * m + col]);
        for (size_t row = col + 1; row < m; row++) {
            double v = q_fabs(A[row * m + col]);
            if (v > maxv) {
                maxv = v;
                piv = row;
            }
        }
        if (maxv < 1e-15) return false;
        if (piv != col) {
            for (size_t j = col; j < m; j++) {
                double tmp = A[col * m + j];
                A[col * m + j] = A[piv * m + j];
                A[piv * m + j] = tmp;
            }
            double tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }
        double inv_p = 1.0 / A[col * m + col];
        for (size_t row = col + 1; row < m; row++) {
            double f = A[row * m + col] * inv_p;
            if (f == 0.0) continue;
            A[row * m + col] = 0.0;
            for (size_t j = col + 1; j < m; j++) {
                A[row * m + j] -= f * A[col * m + j];
            }
            b[row] -= f * b[col];
        }
    }

    for (size_t ii = m; ii > 0; ii--) {
        size_t i = ii - 1;
        double sum = b[i];
        for (size_t j = i + 1; j < m; j++) {
            sum -= A[i * m + j] * x_out[j];
        }
        x_out[i] = sum / A[i * m + i];
    }
    return true;
}
