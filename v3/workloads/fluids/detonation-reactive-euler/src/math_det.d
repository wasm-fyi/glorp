module math_det;

nothrow @nogc:

pragma(inline, true)
float fabsf_det(float x) {
    return x < 0.0f ? -x : x;
}

pragma(inline, true)
float fminf_det(float a, float b) {
    return a < b ? a : b;
}

pragma(inline, true)
float fmaxf_det(float a, float b) {
    return a > b ? a : b;
}

float sqrtf_det(float x) {
    if (x <= 0.0f) return 0.0f;
    union FI { float f; uint u; }
    FI fi;
    fi.f = x;
    // IEEE-754 initial approximation + 3 Newton-Raphson iterations
    fi.u = (fi.u >> 1) + 0x1FC00000u;
    float y = fi.f;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

// Bit-exact deterministic expf(x) clamped to [-40, 40]
float expf_det(float x) {
    if (x < -40.0f) return 0.0f;
    if (x > 40.0f) x = 40.0f;
    const float inv_ln2 = 1.4426950408889634f;
    const float ln2 = 0.6931471805599453f;
    float kf = x * inv_ln2;
    int k = cast(int)(kf >= 0.0f ? (kf + 0.5f) : (kf - 0.5f));
    float r = x - cast(float)k * ln2;
    float r2 = r * r;
    float poly = 1.0f + r + r2 * (0.5f + r * (0.16666667f + r * (0.041666668f + r * 0.008333334f)));
    union FI { float f; uint u; }
    FI scale;
    int exp_bits = k + 127;
    if (exp_bits <= 0) return 0.0f;
    if (exp_bits >= 255) exp_bits = 254;
    scale.u = cast(uint)exp_bits << 23;
    return poly * scale.f;
}

float sinf_det(float x) {
    const float two_pi = 6.283185307179586f;
    const float pi = 3.141592653589793f;
    const float half_pi = 1.5707963267948966f;
    float kf = x * 0.15915494309189535f;
    int k = cast(int)(kf >= 0.0f ? (kf + 0.5f) : (kf - 0.5f));
    float y = x - cast(float)k * two_pi;
    if (y > half_pi) y = pi - y;
    else if (y < -half_pi) y = -pi - y;
    float y2 = y * y;
    return y * (1.0f + y2 * (-0.16666667f + y2 * (0.008333334f - y2 * 0.0001984127f)));
}

float cosf_det(float x) {
    return sinf_det(x + 1.5707963267948966f);
}
