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

fn float fabsf(float x) {
    return x < 0.0f ? -x : x;
}

fn float sqrtf_nr(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 12; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn float cosf_poly(float x) {
    /* Range-reduce to [-pi, pi] then 6th-order minimax/Taylor cosine */
    const float TWO_PI = 6.28318530718f;
    const float PI = 3.14159265359f;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    float x2 = x * x;
    return 1.0f - x2 * (0.5f - x2 * (0.041666667f - x2 * 0.001388889f));
}
