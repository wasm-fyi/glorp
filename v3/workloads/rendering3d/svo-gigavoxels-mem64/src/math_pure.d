module math_pure;

@nogc nothrow:

enum float PI = 3.14159265358979323846f;

struct Vec3 {
    float x, y, z;
}

pure Vec3 vec3(float x, float y, float z) {
    return Vec3(x, y, z);
}

pure Vec3 vAdd(Vec3 a, Vec3 b) {
    return Vec3(a.x + b.x, a.y + b.y, a.z + b.z);
}

pure Vec3 vSub(Vec3 a, Vec3 b) {
    return Vec3(a.x - b.x, a.y - b.y, a.z - b.z);
}

pure Vec3 vScale(Vec3 a, float s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

pure float vDot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

pure float absF(float x) {
    return x < 0.0f ? -x : x;
}

pure float minF(float a, float b) {
    return a < b ? a : b;
}

pure float maxF(float a, float b) {
    return a > b ? a : b;
}

pure float clampF(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

pure float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

pure Vec3 vNorm(Vec3 a) {
    float l = sqrtF(vDot(a, a));
    if (l <= 1e-12f) return Vec3(0.0f, 1.0f, 0.0f);
    float inv = 1.0f / l;
    return Vec3(a.x * inv, a.y * inv, a.z * inv);
}

pure Vec3 vCross(Vec3 a, Vec3 b) {
    return Vec3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

pure float sinF(float x) {
    const float twoPi = 2.0f * PI;
    int k = cast(int)(x / twoPi);
    x -= cast(float)k * twoPi;
    if (x > PI) x -= twoPi;
    if (x < -PI) x += twoPi;
    if (x > 0.5f * PI) x = PI - x;
    else if (x < -0.5f * PI) x = -PI - x;
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.16666667f + x2 * (0.00833333f - 0.00019841f * x2)));
}

pure float cosF(float x) {
    return sinF(x + 0.5f * PI);
}

pure uint popcnt8(uint m) {
    uint c = 0;
    uint x = m & 0xFFu;
    while (x != 0) {
        c += x & 1u;
        x >>= 1;
    }
    return c;
}

pure ulong splitMix64(ulong x) {
    x += 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}
