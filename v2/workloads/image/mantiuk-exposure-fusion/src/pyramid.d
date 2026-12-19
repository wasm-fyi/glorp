module pyramid;

import types;

nothrow @nogc:

// Burt-Adelson 5-tap separable Gaussian kernel: [1, 4, 6, 4, 1] / 16
private immutable float[5] K5 = [0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f];

// Downsamples RGBA Float4 image (w x h) -> (w/2 x h/2) using SIMD128 vector arithmetic.
void downsampleRGBA(const(Float4)* src, int w, int h, Float4* tmp, Float4* dst) {
    // Horizontal 5-tap pass
    for (int y = 0; y < h; ++y) {
        const(Float4)* row = src + y * w;
        Float4* dstRow = tmp + y * w;
        for (int x = 0; x < w; ++x) {
            Float4 acc = splat4(0.0f);
            static foreach (t; -2 .. 3) {{
                int sx = clampI(x + t, 0, w - 1);
                acc += row[sx] * splat4(K5[t + 2]);
            }}
            dstRow[x] = acc;
        }
    }

    // Vertical 5-tap pass + 2x decimation
    int hw = w >> 1;
    int hh = h >> 1;
    for (int y = 0; y < hh; ++y) {
        int sy0 = y * 2;
        Float4* outRow = dst + y * hw;
        for (int x = 0; x < hw; ++x) {
            int sx = x * 2;
            Float4 acc = splat4(0.0f);
            static foreach (t; -2 .. 3) {{
                int sy = clampI(sy0 + t, 0, h - 1);
                acc += tmp[sy * w + sx] * splat4(K5[t + 2]);
            }}
            outRow[x] = acc;
        }
    }
}

// Upsamples RGBA Float4 image (hw x hh) -> (w x h) using separable 5-tap interpolation.
void upsampleRGBA(const(Float4)* src, int hw, int hh, Float4* tmp, Float4* dst) {
    int w = hw * 2;
    int h = hh * 2;

    // Horizontal expansion (w x hh)
    for (int y = 0; y < hh; ++y) {
        const(Float4)* sRow = src + y * hw;
        Float4* tRow = tmp + y * w;
        for (int x = 0; x < w; ++x) {
            if ((x & 1) == 0) {
                int hx = x >> 1;
                int hm = clampI(hx - 1, 0, hw - 1);
                int hp = clampI(hx + 1, 0, hw - 1);
                // Even samples get taps -2 (0.0625), 0 (0.375), +2 (0.0625), * 2
                tRow[x] = sRow[hm] * splat4(0.125f) + sRow[hx] * splat4(0.75f) + sRow[hp] * splat4(0.125f);
            } else {
                int hx = x >> 1;
                int hp = clampI(hx + 1, 0, hw - 1);
                // Odd samples get taps -1 (0.25), +1 (0.25), * 2
                tRow[x] = sRow[hx] * splat4(0.5f) + sRow[hp] * splat4(0.5f);
            }
        }
    }

    // Vertical expansion (w x h)
    for (int y = 0; y < h; ++y) {
        Float4* dRow = dst + y * w;
        if ((y & 1) == 0) {
            int hy = y >> 1;
            int hm = clampI(hy - 1, 0, hh - 1);
            int hp = clampI(hy + 1, 0, hh - 1);
            const(Float4)* r0 = tmp + hm * w;
            const(Float4)* r1 = tmp + hy * w;
            const(Float4)* r2 = tmp + hp * w;
            for (int x = 0; x < w; ++x) {
                dRow[x] = r0[x] * splat4(0.125f) + r1[x] * splat4(0.75f) + r2[x] * splat4(0.125f);
            }
        } else {
            int hy = y >> 1;
            int hp = clampI(hy + 1, 0, hh - 1);
            const(Float4)* r0 = tmp + hy * w;
            const(Float4)* r1 = tmp + hp * w;
            for (int x = 0; x < w; ++x) {
                dRow[x] = r0[x] * splat4(0.5f) + r1[x] * splat4(0.5f);
            }
        }
    }
}

void downsampleScalar(const(float)* src, int w, int h, float* tmp, float* dst) {
    for (int y = 0; y < h; ++y) {
        const(float)* row = src + y * w;
        float* dstRow = tmp + y * w;
        for (int x = 0; x < w; ++x) {
            float acc = 0.0f;
            static foreach (t; -2 .. 3) {{
                int sx = clampI(x + t, 0, w - 1);
                acc += row[sx] * K5[t + 2];
            }}
            dstRow[x] = acc;
        }
    }
    int hw = w >> 1;
    int hh = h >> 1;
    for (int y = 0; y < hh; ++y) {
        int sy0 = y * 2;
        float* outRow = dst + y * hw;
        for (int x = 0; x < hw; ++x) {
            int sx = x * 2;
            float acc = 0.0f;
            static foreach (t; -2 .. 3) {{
                int sy = clampI(sy0 + t, 0, h - 1);
                acc += tmp[sy * w + sx] * K5[t + 2];
            }}
            outRow[x] = acc;
        }
    }
}

// Fixed level pixel offsets inside a pyramid storage buffer:
// L0: 128*128 = 16384 (off 0)
// L1: 64*64   = 4096  (off 16384)
// L2: 32*32   = 1024  (off 20480)
// L3: 16*16   = 256   (off 21504)
// L4: 8*8     = 64    (off 21760)
// Total = 21824 entries
enum int PYR_TOTAL = 21824;
immutable int[NUM_LEVELS] LEVEL_OFF = [0, 16384, 20480, 21504, 21760];
immutable int[NUM_LEVELS] LEVEL_DIM = [128, 64, 32, 16, 8];

void runMertensFusion(
    const(Float4)* exposures,
    const(float)* weights,
    Float4* fusedPyr,
    Float4* imgPyr,
    float* wPyr,
    Float4* tmpRGBA,
    Float4* expRGBA,
    float* tmpScalar,
    ubyte* outRGBA8,
    out ulong statsEnergyQ16
) {
    // Zero fused pyramid
    for (int i = 0; i < PYR_TOTAL; ++i) {
        fusedPyr[i] = splat4(0.0f);
    }

    // Process each exposure independently and accumulate into fusedPyr
    for (int k = 0; k < NUM_EXP; ++k) {
        const(Float4)* srcImg = exposures + k * N_PIX;
        const(float)* srcW = weights + k * N_PIX;

        for (int i = 0; i < N_PIX; ++i) {
            imgPyr[i] = srcImg[i];
            wPyr[i] = srcW[i];
        }

        // Build Gaussian pyramids for exposure k and weight map k
        for (int lvl = 0; lvl < NUM_LEVELS - 1; ++lvl) {
            int dim = LEVEL_DIM[lvl];
            int offCur = LEVEL_OFF[lvl];
            int offNext = LEVEL_OFF[lvl + 1];
            downsampleRGBA(imgPyr + offCur, dim, dim, tmpRGBA, imgPyr + offNext);
            downsampleScalar(wPyr + offCur, dim, dim, tmpScalar, wPyr + offNext);
        }

        // Accumulate weighted Laplacian levels into fusedPyr
        for (int lvl = 0; lvl < NUM_LEVELS - 1; ++lvl) {
            int dim = LEVEL_DIM[lvl];
            int hdim = LEVEL_DIM[lvl + 1];
            int n = dim * dim;
            int offCur = LEVEL_OFF[lvl];
            int offNext = LEVEL_OFF[lvl + 1];

            upsampleRGBA(imgPyr + offNext, hdim, hdim, tmpRGBA, expRGBA);

            Float4* fCur = fusedPyr + offCur;
            const(Float4)* gCur = imgPyr + offCur;
            const(float)* gw = wPyr + offCur;

            for (int i = 0; i < n; ++i) {
                Float4 lap = gCur[i] - expRGBA[i];
                fCur[i] += lap * splat4(gw[i]);
            }
        }

        // Coarsest Gaussian residual level
        int cOff = LEVEL_OFF[NUM_LEVELS - 1];
        int cN = LEVEL_DIM[NUM_LEVELS - 1] * LEVEL_DIM[NUM_LEVELS - 1];
        for (int i = 0; i < cN; ++i) {
            fusedPyr[cOff + i] += imgPyr[cOff + i] * splat4(wPyr[cOff + i]);
        }
    }

    // Collapse fused Laplacian pyramid from coarsest level to finest level
    int topOff = LEVEL_OFF[NUM_LEVELS - 1];
    int topN = LEVEL_DIM[NUM_LEVELS - 1] * LEVEL_DIM[NUM_LEVELS - 1];
    for (int i = 0; i < topN; ++i) {
        imgPyr[topOff + i] = fusedPyr[topOff + i];
    }

    for (int lvl = NUM_LEVELS - 2; lvl >= 0; --lvl) {
        int dim = LEVEL_DIM[lvl];
        int hdim = LEVEL_DIM[lvl + 1];
        int n = dim * dim;
        int offCur = LEVEL_OFF[lvl];
        int offNext = LEVEL_OFF[lvl + 1];

        upsampleRGBA(imgPyr + offNext, hdim, hdim, tmpRGBA, expRGBA);

        Float4* dstCur = imgPyr + offCur;
        const(Float4)* fCur = fusedPyr + offCur;
        for (int i = 0; i < n; ++i) {
            dstCur[i] = expRGBA[i] + fCur[i];
        }
    }

    // Quantize to RGBA8 with SIMD clamping and float-to-int conversion
    double energySum = 0.0;
    immutable Float4 scale255 = splat4(255.0f);
    for (int i = 0; i < N_PIX; ++i) {
        Float4 c = clamp4(imgPyr[i], 0.0f, 1.0f);
        energySum += cast(double)(c[0] + c[1] + c[2]);
        Float4 scaled = c * scale255 + splat4(0.5f);
        outRGBA8[i * 4 + 0] = cast(ubyte)clampI(cast(int)scaled[0], 0, 255);
        outRGBA8[i * 4 + 1] = cast(ubyte)clampI(cast(int)scaled[1], 0, 255);
        outRGBA8[i * 4 + 2] = cast(ubyte)clampI(cast(int)scaled[2], 0, 255);
        outRGBA8[i * 4 + 3] = 255;
    }

    statsEnergyQ16 = cast(ulong)(energySum * 65536.0);
}
