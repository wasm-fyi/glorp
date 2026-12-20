module stage1_hard;

import types;
import haar;
import block_match;

extern (C) @nogc nothrow:

// BM3D Stage 1: Collaborative Hard-Thresholding in 3D Haar domain -> Basic Estimate
ulong runStage1HardThreshold(VideoWorkspace* ws) @nogc nothrow {
    // 1. Precompute 2D Haar transforms & pre-thresholded patches of the noisy sequence
    precomputeHaar2dCache(ws, ws.noisy.ptr, true);

    // 2. Zero aggregation accumulators
    for (size_t i = 0; i < TOTAL_PIXELS; i++) {
        ws.accNum[i] = 0.0f;
        ws.accDen[i] = 0.0f;
    }

    const float thresh3d = LAMBDA_3D * NOISE_SIGMA;
    const size_t maxCoord = VideoWorkspace.PATCH_GRID - 1;
    ulong totalRetainedCoeffs = 0;

    // 3. Process reference patches on strided grid (including right/bottom border coverage)
    for (size_t f = 0; f < NUM_FRAMES; f++) {
        for (size_t yIdx = 0; ; yIdx += STEP_S1) {
            const size_t refY = (yIdx < maxCoord) ? yIdx : maxCoord;
            for (size_t xIdx = 0; ; xIdx += STEP_S1) {
                const size_t refX = (xIdx < maxCoord) ? xIdx : maxCoord;

                // Block-match in pre-thresholded 2D Haar domain
                const size_t K = matchBlocksStage1(ws, f, refY, refX);

                // Gather 2D Haar-transformed patches into 3D stack [K x 64]
                for (size_t k = 0; k < K; k++) {
                    const MatchEntry m = ws.matches[k];
                    const float* src = &ws.haar2dCache[patchCacheOffset(m.frame, m.y, m.x)];
                    float* dst = &ws.groupStackA[k * BLOCK_PIXELS];
                    for (size_t i = 0; i < BLOCK_PIXELS; i++) {
                        dst[i] = src[i];
                    }
                }

                // Forward 1D Haar along 3rd (group) dimension -> full 3D Haar coefficients
                haar1dGroupForward(ws.groupStackA.ptr, K);

                // Hard-thresholding (preserve global DC at k=0, pix=0)
                uint nonZeroCount = 1;
                const size_t totalCoeffs = K * BLOCK_PIXELS;
                for (size_t i = 1; i < totalCoeffs; i++) {
                    const float c = ws.groupStackA[i];
                    if (glorp_fabsf(c) < thresh3d) {
                        ws.groupStackA[i] = 0.0f;
                    } else {
                        nonZeroCount++;
                    }
                }
                totalRetainedCoeffs += nonZeroCount;

                // Adaptive collaborative aggregation weight
                const float groupWeight = 1.0f / (SIGMA_SQ * cast(float)nonZeroCount);

                // Inverse 1D Haar along 3rd dimension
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

    // 4. Normalize Basic Estimate
    for (size_t i = 0; i < TOTAL_PIXELS; i++) {
        const float den = ws.accDen[i];
        ws.basic[i] = (den > 1e-12f) ? clampPixel(ws.accNum[i] / den) : ws.noisy[i];
    }

    return totalRetainedCoeffs;
}
