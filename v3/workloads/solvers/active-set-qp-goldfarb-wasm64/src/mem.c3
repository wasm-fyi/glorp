module mem;

fn void* memcpy(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn void* memmove(void* dst, void* src, usz n) {
    char* d = (char*)dst;
    char* s = (char*)src;
    if (d < s) {
        for (usz i = 0; i < n; i++) {
            d[i] = s[i];
        }
    } else if (d > s) {
        for (usz i = n; i > 0; i--) {
            d[i - 1] = s[i - 1];
        }
    }
    return dst;
}

fn double abs_f64(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double max_f64(double a, double b) @inline {
    return a > b ? a : b;
}

fn double sqrt_f64(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 24; i++) {
        double next = 0.5 * (g + x / g);
        if (abs_f64(next - g) <= 1e-15 * max_f64(1.0, next)) {
            return next;
        }
        g = next;
    }
    return g;
}

fn double hypot_f64(double a, double b) {
    double aa = abs_f64(a);
    double bb = abs_f64(b);
    if (aa < bb) {
        double tmp = aa;
        aa = bb;
        bb = tmp;
    }
    if (aa == 0.0) return 0.0;
    double r = bb / aa;
    return aa * sqrt_f64(1.0 + r * r);
}

fn double simd_dot(double* x, double* y, uint n) {
    double[<2>] acc = { 0.0, 0.0 };
    uint i = 0;
    while (i + 2 <= n) {
        double[<2>] vx = { x[i], x[i + 1] };
        double[<2>] vy = { y[i], y[i + 1] };
        acc += vx * vy;
        i += 2;
    }
    double sum = acc[0] + acc[1];
    if (i < n) {
        sum += x[i] * y[i];
    }
    return sum;
}

fn void simd_axpy(double* y, double alpha, double* x, uint n) {
    double[<2>] va = { alpha, alpha };
    uint i = 0;
    while (i + 2 <= n) {
        double[<2>] vx = { x[i], x[i + 1] };
        double[<2>] vy = { y[i], y[i + 1] };
        double[<2>] res = vy + va * vx;
        y[i] = res[0];
        y[i + 1] = res[1];
        i += 2;
    }
    if (i < n) {
        y[i] += alpha * x[i];
    }
}

fn void simd_givens_apply_cols(double* col_a, double* col_b, double c, double s, uint n) {
    double[<2>] vc = { c, c };
    double[<2>] vs = { s, s };
    uint i = 0;
    while (i + 2 <= n) {
        double[<2>] a = { col_a[i], col_a[i + 1] };
        double[<2>] b = { col_b[i], col_b[i + 1] };
        double[<2>] na = vc * a + vs * b;
        double[<2>] nb = -vs * a + vc * b;
        col_a[i] = na[0];
        col_a[i + 1] = na[1];
        col_b[i] = nb[0];
        col_b[i + 1] = nb[1];
        i += 2;
    }
    if (i < n) {
        double a0 = col_a[i];
        double b0 = col_b[i];
        col_a[i] = c * a0 + s * b0;
        col_b[i] = -s * a0 + c * b0;
    }
}
