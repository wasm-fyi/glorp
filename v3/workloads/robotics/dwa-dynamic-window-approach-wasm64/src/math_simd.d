module math_simd;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

enum float PI = 3.14159265358979323846f;
enum float TWO_PI = 6.28318530717958647692f;
enum float HALF_PI = 1.57079632679489661923f;

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float sqrtf_hw(float x) {
    return x > 0.0f ? llvm_sqrt(x) : 0.0f;
}

pragma(inline, true)
float fabsf_hw(float x) {
    return llvm_fabs(x);
}

float wrapAngle(float a) {
    while (a > PI) a -= TWO_PI;
    while (a < -PI) a += TWO_PI;
    return a;
}

float cosApprox(float x) {
    x = wrapAngle(x);
    float sign = 1.0f;
    if (x > HALF_PI) {
        x = PI - x;
        sign = -1.0f;
    } else if (x < -HALF_PI) {
        x = -PI - x;
        sign = -1.0f;
    }
    float x2 = x * x;
    float c = 1.0f + x2 * (-0.5f + x2 * (0.041666667f + x2 * (-0.0013888889f + x2 * 0.000024801587f)));
    return sign * c;
}

float sinApprox(float x) {
    return cosApprox(x - HALF_PI);
}

/// Vectorized 4-lane sin/cos approximation for SIMD trajectory rollout
float4 cos4(float4 x) {
    float4 res = void;
    foreach (i; 0 .. 4) {
        res[i] = cosApprox(x[i]);
    }
    return res;
}

float4 sin4(float4 x) {
    float4 res = void;
    foreach (i; 0 .. 4) {
        res[i] = sinApprox(x[i]);
    }
    return res;
}

float atan2Approx(float y, float x) {
    if (x == 0.0f && y == 0.0f) return 0.0f;
    float ax = fabsf_hw(x);
    float ay = fabsf_hw(y);
    float mn = ax < ay ? ax : ay;
    float mx = ax > ay ? ax : ay;
    float a = mn / mx;
    float s = a * a;
    float r = ((-0.0464964749f * s + 0.15931422f) * s - 0.327622764f) * s * a + a;
    if (ay > ax) r = HALF_PI - r;
    if (x < 0.0f) r = PI - r;
    if (y < 0.0f) r = -r;
    return r;
}

pragma(inline, true)
float4 min4(float4 a, float4 b) {
    float4 r = void;
    foreach (i; 0 .. 4) {
        r[i] = a[i] < b[i] ? a[i] : b[i];
    }
    return r;
}

pragma(inline, true)
float4 sqrt4(float4 v) {
    float4 r = void;
    foreach (i; 0 .. 4) {
        r[i] = v[i] > 0.0f ? llvm_sqrt(v[i]) : 0.0f;
    }
    return r;
}
