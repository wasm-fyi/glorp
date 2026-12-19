module mem;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) d[i] = c;
    return dst;
}

fn double abs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double min_d(double a, double b) @inline {
    return a < b ? a : b;
}

fn double max_d(double a, double b) @inline {
    return a > b ? a : b;
}

fn double clamp_d(double x, double lo, double hi) @inline {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}
