module types;

nothrow @nogc:

enum int IMG_W = 128;
enum int IMG_H = 128;
enum int N_PIX = IMG_W * IMG_H; // 16384 pixels
enum int NUM_EXP = 3;
enum int NUM_LEVELS = 5; // 128x128, 64x64, 32x32, 16x16, 8x8

alias Float4 = __vector(float[4]);
alias Int4 = __vector(int[4]);

struct FusionParams {
    float wc;
    float ws;
    float we;
    float sigma;
}

pragma(inline, true)
float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

pragma(inline, true)
float clampF(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

pragma(inline, true)
int clampI(int x, int lo, int hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    uint bits = *cast(uint*)&x;
    bits = (bits >> 1) + 0x1FC00000u;
    float y = *cast(float*)&bits;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

float expF(float x) {
    if (x < -80.0f) return 0.0f;
    if (x > 80.0f) x = 80.0f;
    // x = k * ln(2) + r, |r| <= ln(2)/2
    enum float INV_LN2 = 1.4426950408889634f;
    enum float LN2_HI = 0.693145751953125f;
    enum float LN2_LO = 1.428606765330187e-6f;
    int k = cast(int)(x >= 0.0f ? (x * INV_LN2 + 0.5f) : (x * INV_LN2 - 0.5f));
    float kf = cast(float)k;
    float r = (x - kf * LN2_HI) - kf * LN2_LO;
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.04166667f + r * 0.00833333f))));
    int expBits = (k + 127) << 23;
    float pow2k = *cast(float*)&expBits;
    return p * pow2k;
}

float logF(float x) {
    if (x <= 1.0e-30f) return -69.07755f;
    uint bits = *cast(uint*)&x;
    int e = cast(int)((bits >> 23) & 0xFFu) - 127;
    uint mbits = (bits & 0x007FFFFFu) | 0x3F800000u;
    float m = *cast(float*)&mbits;
    if (m > 1.41421356f) {
        m *= 0.5f;
        e += 1;
    }
    float t = (m - 1.0f) / (m + 1.0f);
    float t2 = t * t;
    float poly = 1.0f + t2 * (0.33333334f + t2 * (0.20000000f + t2 * (0.14285715f + t2 * 0.11111111f)));
    return 2.0f * t * poly + cast(float)e * 0.69314718f;
}

float powF(float base, float exponent) {
    if (base <= 0.0f) return 0.0f;
    if (exponent == 1.0f) return base;
    return expF(exponent * logF(base));
}

pragma(inline, true)
Float4 splat4(float v) {
    Float4 r = v;
    return r;
}

pragma(inline, true)
Float4 makeFloat4(float a, float b, float c, float d) {
    Float4 r = void;
    r[0] = a;
    r[1] = b;
    r[2] = c;
    r[3] = d;
    return r;
}

pragma(inline, true)
Float4 clamp4(Float4 v, float lo, float hi) {
    Float4 vlo = splat4(lo);
    Float4 vhi = splat4(hi);
    // Elementwise deterministic clamp
    Float4 res;
    static foreach (i; 0 .. 4) {
        res[i] = v[i] < lo ? lo : (v[i] > hi ? hi : v[i]);
    }
    return res;
}

ulong fnv1a64Init() {
    return 14695981039346656037UL;
}

ulong fnv1a64U64(ulong h, ulong v) {
    foreach (s; 0 .. 8) {
        h ^= (v >> (s * 8)) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

ulong fnv1a64Bytes(ulong h, const(ubyte)* data, size_t len) {
    foreach (i; 0 .. len) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}
