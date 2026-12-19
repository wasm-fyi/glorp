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

fn void* memmove(void* dst, void* src, usz n) @export("memmove") {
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

fn double min_f64(double a, double b) @inline {
    return a < b ? a : b;
}

fn double max_f64(double a, double b) @inline {
    return a > b ? a : b;
}

fn long round_i64(double x) @inline {
    if (x >= 0.0) return (long)(x + 0.5);
    return (long)(x - 0.5);
}

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9E3779B97F4A7C15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

// SIMD128 vector update: u[i] = max(0, u[i] + step * s[i])
fn void simd_subgrad_step(double* u, int* s, double step, int m_pad) {
    double[<2>] vstep = { step, step };
    double[<2>] vzero = { 0.0, 0.0 };
    for (int i = 0; i < m_pad; i += 2) {
        double[<2>] vu = { u[i], u[i + 1] };
        double[<2>] vs = { (double)s[i], (double)s[i + 1] };
        double[<2>] vnext = vu + vstep * vs;
        if (vnext[0] < vzero[0]) vnext[0] = 0.0;
        if (vnext[1] < vzero[1]) vnext[1] = 0.0;
        u[i] = vnext[0];
        u[i + 1] = vnext[1];
    }
}

fn double simd_sum_f64(double* a, int n_pad) {
    double[<2>] acc = { 0.0, 0.0 };
    for (int i = 0; i < n_pad; i += 2) {
        double[<2>] va = { a[i], a[i + 1] };
        acc += va;
    }
    return acc[0] + acc[1];
}

fn int simd_norm2_i32(int* s, int m_pad) {
    int[<4>] acc = { 0, 0, 0, 0 };
    for (int i = 0; i < m_pad; i += 4) {
        int[<4>] vs = { s[i], s[i + 1], s[i + 2], s[i + 3] };
        acc += vs * vs;
    }
    return acc[0] + acc[1] + acc[2] + acc[3];
}
