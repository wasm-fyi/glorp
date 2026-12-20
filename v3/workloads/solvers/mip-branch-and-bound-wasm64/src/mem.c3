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

fn double floor_f64(double x) @inline {
    long i = (long)x;
    if ((double)i > x) i--;
    return (double)i;
}

fn double ceil_f64(double x) @inline {
    long i = (long)x;
    if ((double)i < x) i++;
    return (double)i;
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

// Vectorizable SIMD128 dot product over contiguous f64 arrays
fn double dot_f64(double* a, double* b, int n) {
    double s0 = 0.0;
    double s1 = 0.0;
    int i = 0;
    for (; i + 1 < n; i += 2) {
        s0 += a[i] * b[i];
        s1 += a[i + 1] * b[i + 1];
    }
    if (i < n) s0 += a[i] * b[i];
    return s0 + s1;
}

// Vectorizable SIMD128 row elimination: dst[i] -= scale * src[i]
fn void axpy_neg_f64(double* dst, double* src, double scale, int n) {
    for (int i = 0; i < n; i++) {
        dst[i] -= scale * src[i];
    }
}

// Vectorizable SIMD128 row scaling: dst[i] *= inv_piv
fn void scale_f64(double* dst, double inv_piv, int n) {
    for (int i = 0; i < n; i++) {
        dst[i] *= inv_piv;
    }
}
