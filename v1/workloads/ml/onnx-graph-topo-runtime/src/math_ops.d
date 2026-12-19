module math_ops;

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

float ml_fabsf(float x) {
    return x < 0.0f ? -x : x;
}

float ml_sqrtf(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

float ml_expf(float x) {
    if (x > 20.0f) x = 20.0f;
    if (x < -20.0f) return 0.0f;
    enum float LN2 = 0.69314718056f;
    int k = cast(int)(x / LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    float r = x - cast(float)k * LN2;
    float term = 1.0f;
    float sum = 1.0f;
    for (int i = 1; i <= 10; i++) {
        term *= r / cast(float)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0f; k--; }
    while (k < 0) { sum *= 0.5f; k++; }
    return sum;
}

float ml_sigmoidf(float x) {
    if (x >= 0.0f) {
        float z = ml_expf(-x);
        return 1.0f / (1.0f + z);
    }
    float z = ml_expf(x);
    return z / (1.0f + z);
}

float ml_siluf(float x) {
    return x * ml_sigmoidf(x);
}

ulong splitmix64(ulong* state) {
    ulong z = *state + 0x9E3779B97F4A7C15UL;
    *state = z;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

float next_signed_f32(ulong* state, float scale) {
    ulong r = splitmix64(state);
    return ((cast(float)(r & 0xFFFFFFUL) / 16777216.0f) - 0.5f) * 2.0f * scale;
}

ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1a64_f32(ulong h, float x) {
    float c = x;
    if (c > 128.0f) c = 128.0f;
    if (c < -128.0f) c = -128.0f;
    int q = cast(int)(c * 1048576.0f + (c >= 0.0f ? 0.5f : -0.5f));
    return fnv1a64_u32(h, cast(uint)q);
}
