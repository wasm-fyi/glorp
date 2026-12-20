module types;

nothrow @nogc:

enum int IMG_W = 64;
enum int IMG_H = 64;
enum int N_PIX = IMG_W * IMG_H; // 4096 pixels

enum ubyte TRIMAP_SURE_BG = 0;
enum ubyte TRIMAP_SURE_FG = 1;
enum ubyte TRIMAP_PROB_BG = 2;
enum ubyte TRIMAP_PROB_FG = 3;

alias Float4 = __vector(float[4]);

struct RGB {
    float r = 0.0f;
    float g = 0.0f;
    float b = 0.0f;
}

struct Rect {
    int x0;
    int y0;
    int x1;
    int y1;
}

struct Scene {
    RGB[N_PIX] pixels;
    ubyte[N_PIX] gtMask; // 1 = foreground, 0 = background
    Rect initBox;
}

struct GrabCutResult {
    ubyte[N_PIX] mask; // 1 = foreground, 0 = background
    double finalFlow = 0.0;
    double gibbsEnergy = 0.0;
    uint fgPixels;
    uint iterationsRun;
    uint iouQ12; // Intersection-over-Union in Q12 (4096 = 1.0)
}

// Deterministic IEEE-754 float math helpers (zero libc dependency, bit-exact across V8 & Wasmtime)

pragma(inline, true)
float fabsF(float x) {
    return x < 0.0f ? -x : x;
}

float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    // Bit-level initial guess + 4 Newton-Raphson iterations -> full 24-bit IEEE-754 accuracy
    uint bits = *cast(uint*)&x;
    bits = (bits >> 1) + 0x1FC00000u;
    float y = *cast(float*)&bits;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

// Accurate deterministic natural log for x > 0
float logF(float x) {
    if (x <= 1.0e-30f) return -69.07755f;
    uint bits = *cast(uint*)&x;
    int e = cast(int)((bits >> 23) & 0xFFu) - 127;
    uint mbits = (bits & 0x007FFFFFu) | 0x3F800000u;
    float m = *cast(float*)&mbits; // m in [1.0, 2.0)
    // Fold m into [sqrt(0.5), sqrt(2)] for fast minimax convergence
    if (m > 1.41421356f) {
        m *= 0.5f;
        e += 1;
    }
    float t = (m - 1.0f) / (m + 1.0f);
    float t2 = t * t;
    // ln(m) = 2 * t * (1 + t^2/3 + t^4/5 + t^6/7 + t^8/9)
    float poly = 1.0f + t2 * (0.33333334f + t2 * (0.20000000f + t2 * (0.14285715f + t2 * 0.11111111f)));
    return 2.0f * t * poly + cast(float)e * 0.69314718f;
}

// Accurate deterministic exp(x) clamped to safe range
float expF(float x) {
    if (x < -80.0f) return 0.0f;
    if (x > 80.0f) return 5.540622e34f;
    // x = k * ln(2) + r, |r| <= ln(2)/2
    enum float INV_LN2 = 1.44269504f;
    enum float LN2 = 0.69314718f;
    float kf = x * INV_LN2;
    int k = cast(int)(kf >= 0.0f ? (kf + 0.5f) : (kf - 0.5f));
    float r = x - cast(float)k * LN2;
    // Degree-6 Taylor polynomial for exp(r)
    float p = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f + r * (0.041666668f + r * (0.008333334f + r * 0.001388889f)))));
    // Multiply by 2^k via IEEE-754 exponent
    int expBits = (k + 127);
    if (expBits <= 0) return 0.0f;
    if (expBits >= 255) return 3.4e38f;
    uint scaleBits = cast(uint)expBits << 23;
    float scale = *cast(float*)&scaleBits;
    return p * scale;
}

pragma(inline, true)
ulong fnv1a64Init() {
    return 14695981039346656037UL;
}

pragma(inline, true)
ulong fnv1a64U64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

ulong fnv1a64Bytes(ulong h, const(ubyte)* ptr, size_t len) {
    for (size_t i = 0; i < len; ++i) {
        h ^= cast(ulong)ptr[i];
        h *= 1099511628211UL;
    }
    return h;
}

pragma(inline, true)
ulong splitMix64(ref ulong state) {
    ulong z = (state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}
