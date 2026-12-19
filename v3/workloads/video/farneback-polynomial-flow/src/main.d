module main;

import types;
import poly_expand;
import flow_solve;

extern (C) @nogc nothrow:

float rt_sinf(float x);
float rt_cosf(float x);
ulong XXH64(const void* input, size_t length, ulong seed);
ulong fb_reg_tag();

private void synthFramePair(float* img0, float* img1, int seqIdx) {
    // Ground-truth affine + radial zoom + local shear warp
    float shiftX = 1.6f + cast(float)seqIdx * 0.45f;
    float shiftY = -1.1f + cast(float)seqIdx * 0.35f;
    float zoom = 1.0f + 0.035f * cast(float)(seqIdx + 1);
    float cx = cast(float)BASE_W * 0.5f;
    float cy = cast(float)BASE_H * 0.5f;

    for (int y = 0; y < BASE_H; y++) {
        for (int x = 0; x < BASE_W; x++) {
            float fx = cast(float)x;
            float fy = cast(float)y;

            // Textured scene at t=0
            float pat0 = 128.0f
                + 44.0f * rt_sinf(fx * 0.21f) * rt_cosf(fy * 0.19f)
                + 28.0f * rt_sinf((fx * 0.8f + fy * 0.6f) * 0.31f)
                + 18.0f * rt_cosf(((fx - cx) * (fx - cx) + (fy - cy) * (fy - cy)) * 0.008f);
            img0[y * BASE_W + x] = pat0;

            // Warped scene at t=1 (inverse map from target back to t=0)
            float dx = (fx - cx - shiftX) / zoom;
            float dy = (fy - cy - shiftY) / zoom;
            if (fx > 30.0f && fx < 66.0f && fy > 30.0f && fy < 66.0f) {
                dx -= 1.2f;
                dy += 0.8f;
            }
            float wx = cx + dx;
            float wy = cy + dy;

            float pat1 = 128.0f
                + 44.0f * rt_sinf(wx * 0.21f) * rt_cosf(wy * 0.19f)
                + 28.0f * rt_sinf((wx * 0.8f + wy * 0.6f) * 0.31f)
                + 18.0f * rt_cosf(((wx - cx) * (wx - cx) + (wy - cy) * (wy - cy)) * 0.008f);
            img1[y * BASE_W + x] = pat1;
        }
    }
}

private ulong mix64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

export ulong benchmark() {
    FarnebackWorkspace* ws = &gFb;
    ulong digest = 14695981039346656037UL ^ fb_reg_tag();

    for (int seq = 0; seq < 2; seq++) {
        synthFramePair(ws.pyr0.ptr, ws.pyr1.ptr, seq);

        buildGaussianPyramid(ws.pyr0.ptr, ws.pyrHoriz.ptr);
        buildGaussianPyramid(ws.pyr1.ptr, ws.pyrHoriz.ptr);

        computePolyPyramid(ws.pyr0.ptr, ws.poly0.ptr, ws.polyTmp.ptr);
        computePolyPyramid(ws.pyr1.ptr, ws.poly1.ptr, ws.polyTmp.ptr);

        runFarnebackFlow(ws);

        // Quantize flow field for bit-exact cross-engine verification and hash with xxHash64
        long sumU = 0;
        long sumV = 0;
        for (int i = 0; i < BASE_W * BASE_H; i++) {
            int qu = cast(int)(ws.u[i] * 256.0f);
            int qv = cast(int)(ws.v[i] * 256.0f);
            sumU += qu;
            sumV += qv;
            ws.qFlow[i] = (qu << 16) ^ (qv & 0xFFFF);
        }

        ulong hu = XXH64(ws.qFlow.ptr, BASE_W * BASE_H * int.sizeof, cast(ulong)(seq + 1));
        digest = mix64(digest, hu);
        digest = mix64(digest, cast(ulong)sumU);
        digest = mix64(digest, cast(ulong)sumV);
    }

    return digest;
}
