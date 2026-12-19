module stage2_wiener;

import types;
import haar;
import block_match;

extern (C) @nogc nothrow:

// BM3D Stage 2: Empirical Wiener Collaborative Filtering in 3D Haar domain -> Final Estimate
ulong runStage2Wiener(VideoWorkspace* ws) @nogc nothrow {
    // 1. Precompute 2D Haar cache for Stage 1 Basic Estimate (stored in haar2dThreshCache)
    //    while haar2dCache still holds the original Noisy 2D Haar transforms!
    for (size_t f = 0; f < NUM_FRAMES; f++) {
        for (size_t y = 0; y < VideoWorkspace.PATCH_GRID; y++) {
            for (size_t x = 0; x < VideoWorkspace.PATCH_GRID; x++) {
                const size_t dstOff = patchCacheOffset(f, y, x);
                float* dst = &ws.haar2dThreshCache[dstOff];
                for (size_t py = 0; py < BLOCK_SIZE; py++) {
                    const size_t rowBase = pixelIndex(f, y + py, x);
                    for (size_t px = 0; px < BLOCK_SIZE; px++) {
                        dst[py * BLOCK_SIZE + px] = ws.basic[rowBase + px];
                    }
                }
                haar2dForward8x8(dst);
            }
        }
    }

    // 2. Zero aggregation accumulators
    for (size_t i = 0; i < TOTAL_PIXELS; i++) {
        ws.accNum[i] = 0.0f;
        ws.accDen[i] = 0.0f;
    }

    const size_t maxCoord = VideoWorkspace.PATCH_GRID - 1;
    ulong totalMatchedPatches = 0;

    // 3. Process reference patches using Basic Estimate block matching + dual 3D Wiener stacks
    for (size_t f = 0; f < NUM_FRAMES; f++) {
        for (size_t yIdx = 0; ; yIdx += STEP_S2) {
            const size_t refY = (yIdx < maxCoord) ? yIdx : maxCoord;
            for (size_t xIdx = 0; ; xIdx += STEP_S2) {
                const size_t refX = (xIdx < maxCoord) ? xIdx : maxCoord;

                // Match blocks on the clean Basic Estimate
                const size_t K = matchBlocksStage2(ws, f, refY, refX);
                totalMatchedPatches += K;

                // Build dual 3D stacks:
                //   groupStackA = Noisy 2D Haar patches
                //   groupStackB = Basic Estimate 2D Haar patches
                for (size_t k = 0; k < K; k++) {
                    const MatchEntry m = ws.matches[k];
                    const size_t off = patchCacheOffset(m.frame, m.y, m.x);
                    const float* srcNoisy = &ws.haar2dCache[off];
                    const float* srcBasic = &ws.haar2dThreshCache[off];
                    float* dstNoisy = &ws.groupStackA[k * BLOCK_PIXELS];
                    float* dstBasic = &ws.groupStackB[k * BLOCK_PIXELS];
                    for (size_t i = 0; i < BLOCK_PIXELS; i++) {
                        dstNoisy[i] = srcNoisy[i];
                        dstBasic[i] = srcBasic[i];
                    }
                }

                // Forward 1D Haar along group dimension for BOTH stacks
                haar1dGroupForward(ws.groupStackA.ptr, K);
                haar1dGroupForward(ws.groupStackB.ptr, K);

                // Empirical Wiener shrinkage in 3D transform domain
                float sumW2 = 0.0f;
                const size_t totalCoeffs = K * BLOCK_PIXELS;
                for (size_t i = 0; i < totalCoeffs; i++) {
                    const float b = ws.groupStackB[i];
                    const float b2 = b * b;
                    const float w = b2 / (b2 + SIGMA_SQ);
                    ws.groupStackA[i] *= w;
                    sumW2 += w * w;
                }

                const float denomW = (sumW2 > 1e-6f) ? sumW2 : 1e-6f;
                const float groupWeight = 1.0f / (SIGMA_SQ * denomW);

                // Inverse 1D Haar along group dimension on filtered noisy stack
                haar1dGroupInverse(ws.groupStackA.ptr, K);

                // Inverse 2D Haar per patch and Kaiser-windowed aggregation
                for (size_t k = 0; k < K; k++) {
                    float* patch = &ws.groupStackA[k * BLOCK_PIXELS];
                    haar2dInverse8x8(patch);

                    const MatchEntry m = ws.matches[k];
                    for (size_t py = 0; py < BLOCK_SIZE; py++) {
                        const size_t rowOff = pixelIndex(m.frame, cast(size_t)m.y + py, cast(size_t)m.x);
                        const size_t kRow = py * BLOCK_SIZE;
                        for (size_t px = 0; px < BLOCK_SIZE; px++) {
                            const float w = groupWeight * KAISER_8X8[kRow + px];
                            ws.accNum[rowOff + px] += w * patch[kRow + px];
                            ws.accDen[rowOff + px] += w;
                        }
                    }
                }

                if (refX == maxCoord) break;
            }
            if (refY == maxCoord) break;
        }
    }

    // 4. Normalize Final Wiener Estimate
    for (size_t i = 0; i < TOTAL_PIXELS; i++) {
        const float den = ws.accDen[i];
        ws.finalImg[i] = (den > 1e-12f) ? clampPixel(ws.accNum[i] / den) : ws.basic[i];
    }

    return totalMatchedPatches;
}
