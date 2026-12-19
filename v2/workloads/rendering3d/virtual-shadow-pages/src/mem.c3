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

fn float fabs_f(float x) @inline {
    return x < 0.0f ? -x : x;
}

fn float fmin_f(float a, float b) @inline {
    return a < b ? a : b;
}

fn float fmax_f(float a, float b) @inline {
    return a > b ? a : b;
}

fn int floor_i(float x) @inline {
    int i = (int)x;
    return ((float)i > x) ? (i - 1) : i;
}

fn int clamp_i(int v, int lo, int hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn float clamp_f(float v, float lo, float hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn uint xorshift32(uint* state) @inline {
    uint x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x;
    return x;
}

fn float rand_f01(uint* state) @inline {
    return (float)(xorshift32(state) & 0x00FFFFFF) / 16777216.0f;
}

fn float sin_approx(float x) @inline {
    const float PI = 3.14159265f;
    const float TWO_PI = 6.28318530f;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return x * (1.0f - x2 * (0.16666667f - x2 * (0.00833333f - x2 * 0.00019841f)));
}

fn float cos_approx(float x) @inline {
    return sin_approx(x + 1.57079632f);
}
