module math_simd;

import core.simd;

extern(C) @nogc nothrow {
    float expf(float x);
    float sqrtf(float x);
    float sinf(float x);
    float cosf(float x);
}

@nogc nothrow:

float4 splat4(float v) {
    float4 r = v;
    return r;
}

float hsum4(float4 v) {
    return v[0] + v[1] + v[2] + v[3];
}

float tanhDet(float x) {
    if (x > 10.0f) return 1.0f;
    if (x < -10.0f) return -1.0f;
    float e2x = expf(2.0f * x);
    return (e2x - 1.0f) / (e2x + 1.0f);
}

float sigmoidDet(float x) {
    if (x >= 0.0f) {
        return 1.0f / (1.0f + expf(-x));
    }
    float ex = expf(x);
    return ex / (1.0f + ex);
}

float dotSimd4(const(float)* a, const(float)* b, uint dim) {
    float4 acc = splat4(0.0f);
    uint d = 0;
    for (; d + 4 <= dim; d += 4) {
        float4 va = *cast(const(float4)*)(a + d);
        float4 vb = *cast(const(float4)*)(b + d);
        acc += va * vb;
    }
    float sum = hsum4(acc);
    for (; d < dim; d++) {
        sum += a[d] * b[d];
    }
    return sum;
}

/// Y[seqLen, outDim] = X[seqLen, inDim] * W[outDim, inDim]^T + bias[outDim]
void linearBatchSimd(
    const(float)* x,
    const(float)* w,
    const(float)* bias,
    float* y,
    uint seqLen,
    uint inDim,
    uint outDim
) {
    for (uint t = 0; t < seqLen; t++) {
        const(float)* xt = x + t * inDim;
        float* yt = y + t * outDim;

        uint o = 0;
        for (; o + 4 <= outDim; o += 4) {
            const(float)* w0 = w + (o + 0) * inDim;
            const(float)* w1 = w + (o + 1) * inDim;
            const(float)* w2 = w + (o + 2) * inDim;
            const(float)* w3 = w + (o + 3) * inDim;

            float4 a0 = splat4(0.0f);
            float4 a1 = splat4(0.0f);
            float4 a2 = splat4(0.0f);
            float4 a3 = splat4(0.0f);

            for (uint d = 0; d + 4 <= inDim; d += 4) {
                float4 vx = *cast(const(float4)*)(xt + d);
                a0 += vx * (*cast(const(float4)*)(w0 + d));
                a1 += vx * (*cast(const(float4)*)(w1 + d));
                a2 += vx * (*cast(const(float4)*)(w2 + d));
                a3 += vx * (*cast(const(float4)*)(w3 + d));
            }
            yt[o + 0] = hsum4(a0) + bias[o + 0];
            yt[o + 1] = hsum4(a1) + bias[o + 1];
            yt[o + 2] = hsum4(a2) + bias[o + 2];
            yt[o + 3] = hsum4(a3) + bias[o + 3];
        }
        for (; o < outDim; o++) {
            yt[o] = dotSimd4(xt, w + o * inDim, inDim) + bias[o];
        }
    }
}

void layerNormSeqSimd(
    float* x,
    const(float)* gamma,
    const(float)* beta,
    uint seqLen,
    uint dim
) {
    float invDim = 1.0f / cast(float)dim;
    for (uint t = 0; t < seqLen; t++) {
        float* xt = x + t * dim;
        float4 sumV = splat4(0.0f);
        for (uint d = 0; d + 4 <= dim; d += 4) {
            sumV += *cast(const(float4)*)(xt + d);
        }
        float mean = hsum4(sumV) * invDim;
        float4 meanV = splat4(mean);

        float4 varV = splat4(0.0f);
        for (uint d = 0; d + 4 <= dim; d += 4) {
            float4 diff = *cast(const(float4)*)(xt + d) - meanV;
            varV += diff * diff;
        }
        float var = hsum4(varV) * invDim;
        float invStd = 1.0f / sqrtf(var + 1e-5f);
        float4 invStdV = splat4(invStd);

        for (uint d = 0; d + 4 <= dim; d += 4) {
            float4 vx = *cast(const(float4)*)(xt + d);
            float4 vg = *cast(const(float4)*)(gamma + d);
            float4 vb = *cast(const(float4)*)(beta + d);
            float4 norm = (vx - meanV) * invStdV;
            *cast(float4*)(xt + d) = norm * vg + vb;
        }
    }
}

void geluInplace(float* x, uint totalLen) {
    enum float SQRT_2_OVER_PI = 0.7978845608f;
    for (uint i = 0; i < totalLen; i++) {
        float v = x[i];
        float c = SQRT_2_OVER_PI * (v + 0.044715f * v * v * v);
        x[i] = 0.5f * v * (1.0f + tanhDet(c));
    }
}

void softmaxRow(float* row, uint len) {
    float maxVal = row[0];
    for (uint i = 1; i < len; i++) {
        if (row[i] > maxVal) maxVal = row[i];
    }
    float sum = 0.0f;
    for (uint i = 0; i < len; i++) {
        float diff = row[i] - maxVal;
        float e = (diff < -50.0f) ? 0.0f : expf(diff);
        row[i] = e;
        sum += e;
    }
    float invSum = 1.0f / (sum + 1e-12f);
    for (uint i = 0; i < len; i++) {
        row[i] *= invSum;
    }
}
