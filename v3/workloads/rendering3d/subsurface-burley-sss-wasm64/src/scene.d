module scene;

import core.simd;

@nogc nothrow:

enum size_t IMG_W = 128;
enum size_t IMG_H = 96;
enum size_t PIXELS = IMG_W * IMG_H;

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 make4(float x, float y, float z, float w) {
    float4 r = [0.0f, 0.0f, 0.0f, 0.0f];
    r[0] = x;
    r[1] = y;
    r[2] = z;
    r[3] = w;
    return r;
}

pragma(inline, true)
float absF(float x) {
    return x < 0.0f ? -x : x;
}

pragma(inline, true)
float clampF(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

pragma(inline, true)
float sqrtF(float x) {
    if (x <= 0.0f) return 0.0f;
    uint i = *cast(uint*)(&x);
    uint j = (i >> 1) + 0x1FC00000u;
    float y = *cast(float*)(&j);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

pragma(inline, true)
float expF(float x_in) {
    float x = clampF(x_in, -80.0f, 80.0f);
    enum float LN2 = 0.6931471805599453f;
    int k = cast(int)(x / LN2 + (x >= 0.0f ? 0.5f : -0.5f));
    float r = x - cast(float)k * LN2;
    float term = 1.0f;
    float sum = 1.0f;
    for (int i = 1; i <= 10; ++i) {
        term *= r / cast(float)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0f; --k; }
    while (k < 0) { sum *= 0.5f; ++k; }
    return sum;
}

pragma(inline, true)
float4 exp4(float4 v) {
    return make4(expF(v[0]), expF(v[1]), expF(v[2]), expF(v[3]));
}

struct SSSBuffer {
    float4[PIXELS] irrad;      // Diffuse irradiance to scatter (RGB + valid mask)
    float4[PIXELS] specular;   // Non-scattered direct specular + ambient
    float4[PIXELS] albedo;     // Surface albedo
    float4[PIXELS] mfp;        // Per-channel mean free path d = (dR, dG, dB, sssStrength)
    float[PIXELS]  depth;      // View-space depth z_eye
}

pragma(inline, true)
float dot3(float4 a, float4 b) {
    float4 p = a * b;
    return p[0] + p[1] + p[2];
}

pragma(inline, true)
float4 norm3(float4 v) {
    float l2 = dot3(v, v);
    if (l2 <= 1e-18f) return make4(0.0f, 1.0f, 0.0f, 0.0f);
    float inv = 1.0f / sqrtF(l2);
    return make4(v[0] * inv, v[1] * inv, v[2] * inv, 0.0f);
}

void synthesizeSubsurfaceScene(SSSBuffer* buf) {
    float4 camPos = [0.0f, 0.15f, 2.8f, 0.0f];
    float4 lightDir = norm3([0.72f, 0.55f, 0.42f, 0.0f]);
    float4 lightCol = [2.85f, 2.65f, 2.45f, 0.0f];

    // 1. Warm skin-tone translucent sphere (left-center)
    // 2. Backlit jade/wax translucent sphere (right-center)
    // 3. Foreground dark metallic occluder bar (tests depth guard!)
    float4 c0 = [-0.62f, 0.12f, 0.0f, 0.0f]; float r0 = 0.68f;
    float4 c1 = [ 0.72f, 0.10f,-0.2f, 0.0f]; float r1 = 0.64f;

    for (size_t y = 0; y < IMG_H; ++y) {
        float ny = (1.0f - 2.0f * (cast(float)y + 0.5f) / cast(float)IMG_H) * 0.55f;
        for (size_t x = 0; x < IMG_W; ++x) {
            float nx = (2.0f * (cast(float)x + 0.5f) / cast(float)IMG_W - 1.0f) * 0.74f;
            float4 rd = norm3(make4(nx, ny - 0.04f, -1.0f, 0.0f));

            float bestT = 1e9f;
            int hitObj = -1;
            float4 hitN = [0.0f, 0.0f, 1.0f, 0.0f];

            // Intersect sphere 0 (Warm Skin)
            {
                float4 oc = camPos - c0;
                float b = dot3(oc, rd);
                float c = dot3(oc, oc) - r0 * r0;
                float disc = b * b - c;
                if (disc > 0.0f) {
                    float t = -b - sqrtF(disc);
                    if (t > 0.1f && t < bestT) {
                        bestT = t;
                        hitObj = 0;
                        hitN = norm3(camPos + rd * splat4(t) - c0);
                    }
                }
            }
            // Intersect sphere 1 (Jade Wax)
            {
                float4 oc = camPos - c1;
                float b = dot3(oc, rd);
                float c = dot3(oc, oc) - r1 * r1;
                float disc = b * b - c;
                if (disc > 0.0f) {
                    float t = -b - sqrtF(disc);
                    if (t > 0.1f && t < bestT) {
                        bestT = t;
                        hitObj = 1;
                        hitN = norm3(camPos + rd * splat4(t) - c1);
                    }
                }
            }
            // Intersect foreground dark occluder bar at z = +1.15 (blocks left/center edge)
            if (rd[2] < -1e-4f) {
                float tb = (1.15f - camPos[2]) / rd[2];
                if (tb > 0.1f && tb < bestT) {
                    float4 pb = camPos + rd * splat4(tb);
                    if (pb[0] > -0.35f && pb[0] < -0.14f && pb[1] > -0.65f && pb[1] < 0.75f) {
                        bestT = tb;
                        hitObj = 2;
                        hitN = [0.0f, 0.0f, 1.0f, 0.0f];
                    }
                }
            }
            // Floor plane y = -0.62
            if (rd[1] < -1e-4f) {
                float tf = (-0.62f - camPos[1]) / rd[1];
                if (tf > 0.1f && tf < bestT) {
                    bestT = tf;
                    hitObj = 3;
                    hitN = [0.0f, 1.0f, 0.0f, 0.0f];
                }
            }

            size_t idx = y * IMG_W + x;
            if (hitObj == 0 || hitObj == 1) {
                float ndotl = clampF(dot3(hitN, lightDir), 0.0f, 1.0f);
                float4 hvec = norm3(lightDir - rd);
                float ndoth = clampF(dot3(hitN, hvec), 0.0f, 1.0f);
                float spec = ndoth * ndoth;
                spec = spec * spec;
                spec = spec * spec;
                spec = spec * spec * 0.25f;

                float4 alb = (hitObj == 0)
                    ? [0.88f, 0.62f, 0.50f, 1.0f]
                    : [0.30f, 0.80f, 0.56f, 1.0f];
                // Christensen-Burley mean free path (Red deeper in skin; Green deeper in jade)
                float4 mfp = (hitObj == 0)
                    ? [3.67f, 1.37f, 0.68f, 1.0f]
                    : [0.85f, 2.90f, 1.45f, 1.0f];

                buf.irrad[idx] = lightCol * splat4(ndotl);
                buf.specular[idx] = make4(spec, spec, spec, 0.0f) + alb * splat4(0.06f);
                buf.albedo[idx] = alb;
                buf.mfp[idx] = mfp;
                buf.depth[idx] = bestT;
            } else if (hitObj == 2) {
                // Dark foreground bar (zero SSS, tests bilateral depth isolation!)
                buf.irrad[idx] = [0.04f, 0.04f, 0.05f, 0.0f];
                buf.specular[idx] = [0.02f, 0.02f, 0.03f, 0.0f];
                buf.albedo[idx] = [0.15f, 0.16f, 0.18f, 1.0f];
                buf.mfp[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
                buf.depth[idx] = bestT;
            } else if (hitObj == 3) {
                float ndotl = clampF(dot3(hitN, lightDir), 0.0f, 1.0f);
                buf.irrad[idx] = lightCol * splat4(ndotl * 0.35f);
                buf.specular[idx] = [0.05f, 0.06f, 0.08f, 0.0f];
                buf.albedo[idx] = [0.28f, 0.30f, 0.34f, 1.0f];
                buf.mfp[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
                buf.depth[idx] = bestT;
            } else {
                buf.irrad[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
                buf.specular[idx] = [0.07f, 0.09f, 0.14f, 0.0f];
                buf.albedo[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
                buf.mfp[idx] = [0.0f, 0.0f, 0.0f, 0.0f];
                buf.depth[idx] = 50.0f;
            }
        }
    }
}
