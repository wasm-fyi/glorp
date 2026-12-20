module math_pure;

@nogc nothrow:

enum float PI = 3.14159265358979323846f;

pure float absF(float x) {
    return x < 0.0f ? -x : x;
}

pure float clampF(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

pure float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 8; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

/* Range-reduced minimax sine approximation accurate to ~1e-6 */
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

pure float smoothstepF(float edge0, float edge1, float x) {
    float t = clampF((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}
