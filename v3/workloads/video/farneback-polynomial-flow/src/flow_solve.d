module flow_solve;

import types;

extern (C) @nogc nothrow:

void rt_smooth_tensor_relaxed(const float* src5, float* tmp5, float* dst5, int w, int h, int halfWin);
int fb_solve_2x2_hinted(float gxx, float gxy, float gyy, float hx, float hy, float* du_out, float* dv_out);

private int clampi(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

private float clampf(float v, float lo, float hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

private void upsampleFlow2x(
    const float* uIn, const float* vIn, int sw, int sh,
    float* uOut, float* vOut, int dw, int dh)
{
    for (int y = 0; y < dh; y++) {
        float sy = (cast(float)y + 0.5f) * 0.5f - 0.5f;
        int y0 = clampi(cast(int)sy, 0, sh - 1);
        int y1 = clampi(y0 + 1, 0, sh - 1);
        float fy = clampf(sy - cast(float)y0, 0.0f, 1.0f);

        for (int x = 0; x < dw; x++) {
            float sx = (cast(float)x + 0.5f) * 0.5f - 0.5f;
            int x0 = clampi(cast(int)sx, 0, sw - 1);
            int x1 = clampi(x0 + 1, 0, sw - 1);
            float fx = clampf(sx - cast(float)x0, 0.0f, 1.0f);

            float w00 = (1.0f - fx) * (1.0f - fy);
            float w10 = fx * (1.0f - fy);
            float w01 = (1.0f - fx) * fy;
            float w11 = fx * fy;

            int i00 = y0 * sw + x0;
            int i10 = y0 * sw + x1;
            int i01 = y1 * sw + x0;
            int i11 = y1 * sw + x1;

            int dstIdx = y * dw + x;
            uOut[dstIdx] = 2.0f * (uIn[i00] * w00 + uIn[i10] * w10 + uIn[i01] * w01 + uIn[i11] * w11);
            vOut[dstIdx] = 2.0f * (vIn[i00] * w00 + vIn[i10] * w10 + vIn[i01] * w01 + vIn[i11] * w11);
        }
    }
}

private void updateMatrices(
    const float* poly0,
    const float* poly1,
    const float* u,
    const float* v,
    float* M,
    int w,
    int h)
{
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            int idx = y * w + x;
            float dx = u[idx];
            float dy = v[idx];

            float fx = cast(float)x + dx;
            float fy = cast(float)y + dy;
            int wx = clampi(cast(int)(fx + 0.5f), 0, w - 1);
            int wy = clampi(cast(int)(fy + 0.5f), 0, h - 1);
            int widx = wy * w + wx;

            const float* p0 = poly0 + idx * 5;
            const float* p1 = poly1 + widx * 5;

            float r2_0 = p0[0], r3_0 = p0[1], r4_0 = p0[2], r5_0 = p0[3], r6_0 = p0[4];
            float r2_1 = p1[0], r3_1 = p1[1], r4_1 = p1[2], r5_1 = p1[3], r6_1 = p1[4];

            float a00 = 0.5f * (r4_0 + r4_1);
            float a11 = 0.5f * (r5_0 + r5_1);
            float a01 = 0.25f * (r6_0 + r6_1);

            float db0 = -0.5f * (r2_1 - r2_0) + a00 * dx + a01 * dy;
            float db1 = -0.5f * (r3_1 - r3_0) + a01 * dx + a11 * dy;

            float* m = M + idx * 5;
            m[0] = a00 * a00 + a01 * a01;
            m[1] = a01 * (a00 + a11);
            m[2] = a01 * a01 + a11 * a11;
            m[3] = a00 * db0 + a01 * db1;
            m[4] = a01 * db0 + a11 * db1;
        }
    }
}

void runFarnebackFlow(FarnebackWorkspace* ws) {
    // Initialize coarsest flow to zero
    const int coarseW = PYR_LEVELS[NUM_LEVELS - 1].w;
    const int coarseH = PYR_LEVELS[NUM_LEVELS - 1].h;
    for (int i = 0; i < coarseW * coarseH; i++) {
        ws.u[i] = 0.0f;
        ws.v[i] = 0.0f;
    }

    for (int lvl = NUM_LEVELS - 1; lvl >= 0; lvl--) {
        const int w = PYR_LEVELS[lvl].w;
        const int h = PYR_LEVELS[lvl].h;
        const float* poly0 = ws.poly0.ptr + PYR_LEVELS[lvl].offset * 5;
        const float* poly1 = ws.poly1.ptr + PYR_LEVELS[lvl].offset * 5;

        if (lvl < NUM_LEVELS - 1) {
            const int prevW = PYR_LEVELS[lvl + 1].w;
            const int prevH = PYR_LEVELS[lvl + 1].h;
            for (int i = 0; i < prevW * prevH; i++) {
                ws.uPrev[i] = ws.u[i];
                ws.vPrev[i] = ws.v[i];
            }
            upsampleFlow2x(ws.uPrev.ptr, ws.vPrev.ptr, prevW, prevH, ws.u.ptr, ws.v.ptr, w, h);
        }

        int halfWin = WIN_SIZE / 2;
        if (w <= 12) halfWin = 2;

        // 3 Gauss-Newton Farneback displacement refinement iterations at this scale
        for (int iter = 0; iter < 3; iter++) {
            updateMatrices(poly0, poly1, ws.u.ptr, ws.v.ptr, ws.M.ptr, w, h);
            rt_smooth_tensor_relaxed(ws.M.ptr, ws.Mtmp.ptr, ws.M.ptr, w, h, halfWin);

            for (int i = 0; i < w * h; i++) {
                const float* m = ws.M.ptr + i * 5;
                float nu = 0.0f, nv = 0.0f;
                fb_solve_2x2_hinted(m[0], m[1], m[2], m[3], m[4], &nu, &nv);
                ws.u[i] = clampf(nu, -16.0f, 16.0f);
                ws.v[i] = clampf(nv, -16.0f, 16.0f);
            }
        }
    }
}
