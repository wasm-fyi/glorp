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

fn double m_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? 0.5 * x : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double m_cbrt(double x) {
    if (x == 0.0) return 0.0;
    double ax = m_fabs(x);
    double g = ax > 1.0 ? ax * 0.3 : 0.5;
    for (int i = 0; i < 18; i++) {
        g = (2.0 * g + ax / (g * g)) / 3.0;
    }
    return x < 0.0 ? -g : g;
}
