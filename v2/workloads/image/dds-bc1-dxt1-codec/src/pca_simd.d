module pca_simd;

import core.simd;

extern(C) @nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f32")
float llvm_sqrtf(float x);

pragma(inline, true)
float4 f4(float x, float y, float z, float w) {
    float4 v = void;
    v.array[0] = x;
    v.array[1] = y;
    v.array[2] = z;
    v.array[3] = w;
    return v;
}

pragma(inline, true)
float4 f4splat(float s) {
    float4 v = s;
    return v;
}

struct BlockEndpoints {
    float4 c0;
    float4 c1;
}

private float clampF(float v, float lo, float hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

private float4 clampColor(float4 c) {
    return f4(
        clampF(c.array[0], 0.0f, 255.0f),
        clampF(c.array[1], 0.0f, 255.0f),
        clampF(c.array[2], 0.0f, 255.0f),
        255.0f
    );
}

ushort packRgb565(float4 c) {
    int r = cast(int)(clampF(c.array[0], 0.0f, 255.0f) * (31.0f / 255.0f) + 0.5f);
    int g = cast(int)(clampF(c.array[1], 0.0f, 255.0f) * (63.0f / 255.0f) + 0.5f);
    int b = cast(int)(clampF(c.array[2], 0.0f, 255.0f) * (31.0f / 255.0f) + 0.5f);
    return cast(ushort)((r << 11) | (g << 5) | b);
}

float4 unpackRgb565(ushort v) {
    int r5 = (v >> 11) & 31;
    int g6 = (v >> 5) & 63;
    int b5 = v & 31;
    int r8 = (r5 << 3) | (r5 >> 2);
    int g8 = (g6 << 2) | (g6 >> 4);
    int b8 = (b5 << 3) | (b5 >> 2);
    return f4(cast(float)r8, cast(float)g8, cast(float)b8, 255.0f);
}

/// Computes initial 4x4 block endpoints along the principal RGB covariance axis
/// using SIMD128 vector arithmetic and 8 power-method iterations.
BlockEndpoints fitPcaEndpoints(const float4* pixels, uint activeCount) {
    float4 sum = f4splat(0.0f);
    uint n = 0;
    for (uint i = 0; i < 16; i++) {
        if ((activeCount & (1u << i)) != 0) {
            sum = sum + pixels[i];
            n++;
        }
    }
    if (n == 0) {
        return BlockEndpoints(f4(0.0f, 0.0f, 0.0f, 255.0f), f4(0.0f, 0.0f, 0.0f, 255.0f));
    }

    float invN = 1.0f / cast(float)n;
    float4 mean = sum * f4splat(invN);

    float cxx = 0.0f, cxy = 0.0f, cxz = 0.0f;
    float cyy = 0.0f, cyz = 0.0f, czz = 0.0f;

    float4 minC = f4splat(255.0f);
    float4 maxC = f4splat(0.0f);

    for (uint i = 0; i < 16; i++) {
        if ((activeCount & (1u << i)) == 0) continue;
        float4 p = pixels[i];
        float4 d = p - mean;
        float4 d2 = d * d;
        cxx += d2.array[0];
        cyy += d2.array[1];
        czz += d2.array[2];
        cxy += d.array[0] * d.array[1];
        cxz += d.array[0] * d.array[2];
        cyz += d.array[1] * d.array[2];

        for (uint k = 0; k < 3; k++) {
            if (p.array[k] < minC.array[k]) minC.array[k] = p.array[k];
            if (p.array[k] > maxC.array[k]) maxC.array[k] = p.array[k];
        }
    }

    float4 axis = maxC - minC;
    float norm0 = axis.array[0] * axis.array[0] + axis.array[1] * axis.array[1] + axis.array[2] * axis.array[2];
    if (norm0 < 1.0e-5f) {
        return BlockEndpoints(clampColor(mean), clampColor(mean));
    }
    float inv0 = 1.0f / llvm_sqrtf(norm0);
    axis = axis * f4(inv0, inv0, inv0, 0.0f);

    for (uint it = 0; it < 8; it++) {
        float ax = axis.array[0];
        float ay = axis.array[1];
        float az = axis.array[2];
        float nx = cxx * ax + cxy * ay + cxz * az;
        float ny = cxy * ax + cyy * ay + cyz * az;
        float nz = cxz * ax + cyz * ay + czz * az;
        float len2 = nx * nx + ny * ny + nz * nz;
        if (len2 < 1.0e-8f) break;
        float invL = 1.0f / llvm_sqrtf(len2);
        axis = f4(nx * invL, ny * invL, nz * invL, 0.0f);
    }

    float minT = 1.0e9f;
    float maxT = -1.0e9f;
    for (uint i = 0; i < 16; i++) {
        if ((activeCount & (1u << i)) == 0) continue;
        float4 d = pixels[i] - mean;
        float4 prod = d * axis;
        float t = prod.array[0] + prod.array[1] + prod.array[2];
        if (t < minT) minT = t;
        if (t > maxT) maxT = t;
    }

    float4 eMax = clampColor(mean + axis * f4(maxT, maxT, maxT, 0.0f));
    float4 eMin = clampColor(mean + axis * f4(minT, minT, minT, 0.0f));
    return BlockEndpoints(eMax, eMin);
}

uint quantizeIndicesSimd(
    const float4* pixels,
    const float4* palette,
    uint paletteSize,
    bool hasAlphaCutout,
    const ubyte* alphas,
    out float totalErr
) {
    uint indices = 0;
    float errSum = 0.0f;
    float4 weights = f4(0.30f, 0.59f, 0.11f, 0.0f);

    for (uint i = 0; i < 16; i++) {
        if (hasAlphaCutout && alphas[i] < 128) {
            indices |= (3u << (i * 2));
            continue;
        }
        float4 p = pixels[i];
        uint bestIdx = 0;
        float bestErr = 1.0e18f;
        for (uint k = 0; k < paletteSize; k++) {
            float4 diff = p - palette[k];
            float4 wsq = diff * diff * weights;
            float e = wsq.array[0] + wsq.array[1] + wsq.array[2];
            if (e < bestErr) {
                bestErr = e;
                bestIdx = k;
            }
        }
        indices |= (bestIdx << (i * 2));
        errSum += bestErr;
    }
    totalErr = errSum;
    return indices;
}

BlockEndpoints refineEndpointsLeastSquares(const float4* pixels, uint indices, bool fourColorMode, const ubyte* alphas, bool hasAlphaCutout) {
    float[4] wLut = fourColorMode
        ? [1.0f, 0.0f, 2.0f / 3.0f, 1.0f / 3.0f]
        : [1.0f, 0.0f, 0.5f, 0.0f];

    float a2 = 0.0f, b2 = 0.0f, ab = 0.0f;
    float4 axSum = f4splat(0.0f);
    float4 bxSum = f4splat(0.0f);

    for (uint i = 0; i < 16; i++) {
        if (hasAlphaCutout && alphas[i] < 128) continue;
        uint idx = (indices >> (i * 2)) & 3u;
        if (!fourColorMode && idx == 3u) continue;
        float a = wLut[idx];
        float b = 1.0f - a;
        a2 += a * a;
        b2 += b * b;
        ab += a * b;
        axSum = axSum + pixels[i] * f4(a, a, a, 0.0f);
        bxSum = bxSum + pixels[i] * f4(b, b, b, 0.0f);
    }

    float det = a2 * b2 - ab * ab;
    if (det < 1.0e-5f) {
        return BlockEndpoints(f4(0.0f, 0.0f, 0.0f, 255.0f), f4(0.0f, 0.0f, 0.0f, 255.0f));
    }
    float invDet = 1.0f / det;
    float4 c0 = clampColor((axSum * f4(b2, b2, b2, 0.0f) - bxSum * f4(ab, ab, ab, 0.0f)) * f4(invDet, invDet, invDet, 0.0f));
    float4 c1 = clampColor((bxSum * f4(a2, a2, a2, 0.0f) - axSum * f4(ab, ab, ab, 0.0f)) * f4(invDet, invDet, invDet, 0.0f));
    return BlockEndpoints(c0, c1);
}
