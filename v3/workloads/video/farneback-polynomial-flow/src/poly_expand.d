module poly_expand;

import types;

extern (C) @nogc nothrow:

float rt_expf(float x);
void rt_poly_horiz_5x(const float* src, float* tmp6, int w, int h, const float* g, const float* xg, const float* xxg);
void rt_poly_vert_solve(const float* tmp6, float* poly5, int w, int h, const float* g, const float* xg, const float* xxg, float ig11, float ig03, float ig33, float ig55);

private int clampi(int v, int lo, int hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/// Builds 5-level Gaussian pyramid by separable [1, 4, 6, 4, 1]/16 downsampling.
void buildGaussianPyramid(float* pyrBase, float* horiz) {
    for (int lvl = 0; lvl < NUM_LEVELS - 1; lvl++) {
        const int sw = PYR_LEVELS[lvl].w;
        const int sh = PYR_LEVELS[lvl].h;
        const float* src = pyrBase + PYR_LEVELS[lvl].offset;

        const int dw = PYR_LEVELS[lvl + 1].w;
        const int dh = PYR_LEVELS[lvl + 1].h;
        float* dst = pyrBase + PYR_LEVELS[lvl + 1].offset;

        // Horizontal 5-tap blur at all rows, subsampled to dw columns
        for (int y = 0; y < sh; y++) {
            const float* srow = src + y * sw;
            float* hrow = horiz + y * dw;
            for (int dx = 0; dx < dw; dx++) {
                int sx = dx * 2;
                float sum = srow[clampi(sx - 2, 0, sw - 1)] * 1.0f
                          + srow[clampi(sx - 1, 0, sw - 1)] * 4.0f
                          + srow[sx] * 6.0f
                          + srow[clampi(sx + 1, 0, sw - 1)] * 4.0f
                          + srow[clampi(sx + 2, 0, sw - 1)] * 1.0f;
                hrow[dx] = sum * (1.0f / 16.0f);
            }
        }

        // Vertical 5-tap blur subsampled to dh rows
        for (int dy = 0; dy < dh; dy++) {
            int sy = dy * 2;
            const float* r_2 = horiz + clampi(sy - 2, 0, sh - 1) * dw;
            const float* r_1 = horiz + clampi(sy - 1, 0, sh - 1) * dw;
            const float* r0  = horiz + sy * dw;
            const float* r1  = horiz + clampi(sy + 1, 0, sh - 1) * dw;
            const float* r2  = horiz + clampi(sy + 2, 0, sh - 1) * dw;
            float* drow = dst + dy * dw;
            for (int dx = 0; dx < dw; dx++) {
                drow[dx] = (r_2[dx] + 4.0f * r_1[dx] + 6.0f * r0[dx] + 4.0f * r1[dx] + r2[dx]) * (1.0f / 16.0f);
            }
        }
    }
}

/// Computes normalized quadratic polynomial expansion (bx, by, axx, ayy, axy) at every level.
void computePolyPyramid(const float* pyrBase, float* polyBase, float* tmp6) {
    enum float SIGMA = 1.1f;
    float[POLY_N * 2 + 1] g;
    float[POLY_N * 2 + 1] xg;
    float[POLY_N * 2 + 1] xxg;

    double s = 0.0;
    for (int i = -POLY_N; i <= POLY_N; i++) {
        float val = rt_expf(-(cast(float)(i * i)) / (2.0f * SIGMA * SIGMA));
        g[i + POLY_N] = val;
        s += cast(double)val;
    }
    float invS = cast(float)(1.0 / s);
    for (int i = 0; i <= 2 * POLY_N; i++) {
        g[i] *= invS;
        int x = i - POLY_N;
        xg[i] = cast(float)x * g[i];
        xxg[i] = cast(float)(x * x) * g[i];
    }

    // Moment matrix G0 entries for separable symmetric Gaussian applicability
    double g00 = 0.0, g20 = 0.0, g40 = 0.0, g22 = 0.0;
    for (int y = -POLY_N; y <= POLY_N; y++) {
        double gy = cast(double)g[y + POLY_N];
        for (int x = -POLY_N; x <= POLY_N; x++) {
            double gx = cast(double)g[x + POLY_N];
            double w = gx * gy;
            double x2 = cast(double)(x * x);
            double y2 = cast(double)(y * y);
            g00 += w;
            g20 += w * x2;
            g40 += w * x2 * x2;
            g22 += w * x2 * y2;
        }
    }

    // Exact inverse blocks of 6x6 Gram matrix G0
    double det02 = g00 * g40 - g20 * g20;
    float ig03 = cast(float)(-g20 / det02);
    float ig33 = cast(float)(g00 / det02);
    float ig11 = cast(float)(1.0 / g20);
    float ig55 = cast(float)(1.0 / g22);

    for (int lvl = 0; lvl < NUM_LEVELS; lvl++) {
        const int w = PYR_LEVELS[lvl].w;
        const int h = PYR_LEVELS[lvl].h;
        const float* src = pyrBase + PYR_LEVELS[lvl].offset;
        float* polyOut = polyBase + PYR_LEVELS[lvl].offset * 5;

        rt_poly_horiz_5x(src, tmp6, w, h, g.ptr, xg.ptr, xxg.ptr);
        rt_poly_vert_solve(tmp6, polyOut, w, h, g.ptr, xg.ptr, xxg.ptr, ig11, ig03, ig33, ig55);
    }
}
