module mobilenet_ops;

import core.simd;

extern(C) @nogc nothrow {
    float expf(float x);
}

@nogc nothrow:

float4 splat4(float v) {
    float4 r = v;
    return r;
}

float hsum4(float4 v) {
    return v[0] + v[1] + v[2] + v[3];
}

float relu6Scalar(float x) {
    if (x < 0.0f) return 0.0f;
    if (x > 6.0f) return 6.0f;
    return x;
}

float4 relu6Simd4(float4 v) {
    float4 zero = splat4(0.0f);
    float4 six = splat4(6.0f);
    // Clamp [0, 6] elementwise
    float4 r;
    r[0] = v[0] < zero[0] ? 0.0f : (v[0] > six[0] ? 6.0f : v[0]);
    r[1] = v[1] < zero[1] ? 0.0f : (v[1] > six[1] ? 6.0f : v[1]);
    r[2] = v[2] < zero[2] ? 0.0f : (v[2] > six[2] ? 6.0f : v[2]);
    r[3] = v[3] < zero[3] ? 0.0f : (v[3] > six[3] ? 6.0f : v[3]);
    return r;
}

/// Stem 3x3 Conv2D on NHWC input (C_in=3) with fused BN bias and ReLU6.
void conv3x3StemNhwc(
    const(float)* src,
    uint hIn,
    uint wIn,
    uint cIn,
    uint cOut,
    uint stride,
    const(float)* weights, // [cOut][3][3][cIn]
    const(float)* bias,
    bool useRelu6,
    float* dst
) {
    uint hOut = (hIn - 1) / stride + 1;
    uint wOut = (wIn - 1) / stride + 1;

    for (uint oh = 0; oh < hOut; oh++) {
        for (uint ow = 0; ow < wOut; ow++) {
            float* dPx = dst + (oh * wOut + ow) * cOut;
            for (uint oc = 0; oc < cOut; oc++) {
                const(float)* wOc = weights + oc * 9 * cIn;
                float acc = bias[oc];
                for (uint kh = 0; kh < 3; kh++) {
                    int ih = cast(int)(oh * stride + kh) - 1;
                    if (ih < 0 || ih >= cast(int)hIn) continue;
                    for (uint kw = 0; kw < 3; kw++) {
                        int iw = cast(int)(ow * stride + kw) - 1;
                        if (iw < 0 || iw >= cast(int)wIn) continue;
                        const(float)* sPx = src + (cast(uint)ih * wIn + cast(uint)iw) * cIn;
                        const(float)* wK = wOc + (kh * 3 + kw) * cIn;
                        for (uint ic = 0; ic < cIn; ic++) {
                            acc += sPx[ic] * wK[ic];
                        }
                    }
                }
                dPx[oc] = useRelu6 ? relu6Scalar(acc) : acc;
            }
        }
    }
}

/// 1x1 Pointwise Conv2D on NHWC layout: [H*W, cIn] * [cOut, cIn]^T + bias, SIMD128 over cIn & 4-output tiling.
void pointwise1x1NhwcSimd(
    const(float)* src,
    uint numPixels,
    uint cIn,
    uint cOut,
    const(float)* weights, // [cOut][cIn]
    const(float)* bias,
    bool useRelu6,
    float* dst
) {
    for (uint p = 0; p < numPixels; p++) {
        const(float)* sPx = src + p * cIn;
        float* dPx = dst + p * cOut;

        uint oc = 0;
        for (; oc + 4 <= cOut; oc += 4) {
            const(float)* w0 = weights + (oc + 0) * cIn;
            const(float)* w1 = weights + (oc + 1) * cIn;
            const(float)* w2 = weights + (oc + 2) * cIn;
            const(float)* w3 = weights + (oc + 3) * cIn;

            float4 a0 = splat4(0.0f);
            float4 a1 = splat4(0.0f);
            float4 a2 = splat4(0.0f);
            float4 a3 = splat4(0.0f);

            for (uint ic = 0; ic + 4 <= cIn; ic += 4) {
                float4 vx = *cast(const(float4)*)(sPx + ic);
                a0 += vx * (*cast(const(float4)*)(w0 + ic));
                a1 += vx * (*cast(const(float4)*)(w1 + ic));
                a2 += vx * (*cast(const(float4)*)(w2 + ic));
                a3 += vx * (*cast(const(float4)*)(w3 + ic));
            }
            float4 outV;
            outV[0] = hsum4(a0) + bias[oc + 0];
            outV[1] = hsum4(a1) + bias[oc + 1];
            outV[2] = hsum4(a2) + bias[oc + 2];
            outV[3] = hsum4(a3) + bias[oc + 3];
            if (useRelu6) outV = relu6Simd4(outV);
            *cast(float4*)(dPx + oc) = outV;
        }
        for (; oc < cOut; oc++) {
            const(float)* wOc = weights + oc * cIn;
            float acc = bias[oc];
            for (uint ic = 0; ic < cIn; ic++) acc += sPx[ic] * wOc[ic];
            dPx[oc] = useRelu6 ? relu6Scalar(acc) : acc;
        }
    }
}

/// 3x3 Depthwise Conv2D in NHWC layout: weights stored as [9][C] so 4 channels compute in parallel via float4!
void depthwise3x3NhwcSimd(
    const(float)* src,
    uint hIn,
    uint wIn,
    uint c,
    uint stride,
    const(float)* dwWeights, // [9][c]
    const(float)* bias,      // [c]
    bool useRelu6,
    float* dst
) {
    uint hOut = (hIn - 1) / stride + 1;
    uint wOut = (wIn - 1) / stride + 1;

    for (uint oh = 0; oh < hOut; oh++) {
        for (uint ow = 0; ow < wOut; ow++) {
            float* dPx = dst + (oh * wOut + ow) * c;

            for (uint ch = 0; ch + 4 <= c; ch += 4) {
                float4 acc = *cast(const(float4)*)(bias + ch);

                for (uint kh = 0; kh < 3; kh++) {
                    int ih = cast(int)(oh * stride + kh) - 1;
                    if (ih < 0 || ih >= cast(int)hIn) continue;
                    for (uint kw = 0; kw < 3; kw++) {
                        int iw = cast(int)(ow * stride + kw) - 1;
                        if (iw < 0 || iw >= cast(int)wIn) continue;
                        const(float)* sPx = src + (cast(uint)ih * wIn + cast(uint)iw) * c + ch;
                        const(float)* wPtr = dwWeights + (kh * 3 + kw) * c + ch;
                        float4 vs = *cast(const(float4)*)sPx;
                        float4 vw = *cast(const(float4)*)wPtr;
                        acc += vs * vw;
                    }
                }
                if (useRelu6) acc = relu6Simd4(acc);
                *cast(float4*)(dPx + ch) = acc;
            }
        }
    }
}

void residualAddSimd(float* dst, const(float)* skip, uint totalFloats) {
    uint i = 0;
    for (; i + 4 <= totalFloats; i += 4) {
        float4 vd = *cast(const(float4)*)(dst + i);
        float4 vs = *cast(const(float4)*)(skip + i);
        *cast(float4*)(dst + i) = vd + vs;
    }
    for (; i < totalFloats; i++) {
        dst[i] += skip[i];
    }
}

void globalAvgPoolNhwcSimd(const(float)* src, uint h, uint w, uint c, float* outVec) {
    uint hw = h * w;
    float invHw = 1.0f / cast(float)hw;
    float4 vInv = splat4(invHw);

    for (uint ch = 0; ch < c; ch += 4) {
        *cast(float4*)(outVec + ch) = splat4(0.0f);
    }
    for (uint p = 0; p < hw; p++) {
        const(float)* px = src + p * c;
        for (uint ch = 0; ch + 4 <= c; ch += 4) {
            float4 cur = *cast(const(float4)*)(outVec + ch);
            *cast(float4*)(outVec + ch) = cur + (*cast(const(float4)*)(px + ch));
        }
    }
    for (uint ch = 0; ch + 4 <= c; ch += 4) {
        float4 cur = *cast(const(float4)*)(outVec + ch);
        *cast(float4*)(outVec + ch) = cur * vInv;
    }
}

void softmaxLogits(const(float)* logits, float* probs, uint n) {
    float m = logits[0];
    for (uint i = 1; i < n; i++) {
        if (logits[i] > m) m = logits[i];
    }
    float s = 0.0f;
    for (uint i = 0; i < n; i++) {
        float e = expf(logits[i] - m);
        probs[i] = e;
        s += e;
    }
    float inv = 1.0f / (s + 1e-12f);
    for (uint i = 0; i < n; i++) probs[i] *= inv;
}
