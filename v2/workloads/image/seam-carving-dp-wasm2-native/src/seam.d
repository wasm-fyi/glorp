module seam;

import energy;

extern(C) @nogc nothrow:

/// Find and remove one minimum-cost vertical seam using Rubinstein forward energy + dual gradient DP.
/// Returns the minimum seam cost and records chosen x-coordinates in `seamOut[0..h]`.
uint carveVerticalSeam(
    ubyte* img,
    uint w,
    uint h,
    uint* energyBuf,
    uint* dpCost,
    byte* backDir,
    uint* seamOut
) {
    computeDualGradientEnergy(img, w, h, energyBuf);

    // Row 0 initialization
    for (uint x = 0; x < w; x++) {
        const uint xm = x > 0 ? x - 1 : 0;
        const uint xp = (x + 1 < w) ? x + 1 : w - 1;
        dpCost[x] = energyBuf[x] + colorDistL1(img, xp, xm);
        backDir[x] = 0;
    }

    // Dynamic programming with Rubinstein forward-energy transition costs (C_L, C_U, C_R)
    for (uint y = 1; y < h; y++) {
        const uint row = y * w;
        const uint prev = (y - 1) * w;
        for (uint x = 0; x < w; x++) {
            const uint xm = x > 0 ? x - 1 : 0;
            const uint xp = (x + 1 < w) ? x + 1 : w - 1;

            const uint cU = colorDistL1(img, row + xp, row + xm);
            uint bestCost = dpCost[prev + x] + cU;
            byte bestDir = 0;

            if (x > 0) {
                const uint cL = cU + colorDistL1(img, prev + x, row + xm);
                const uint cand = dpCost[prev + x - 1] + cL;
                if (cand < bestCost) {
                    bestCost = cand;
                    bestDir = -1;
                }
            }
            if (x + 1 < w) {
                const uint cR = cU + colorDistL1(img, prev + x, row + xp);
                const uint cand = dpCost[prev + x + 1] + cR;
                if (cand < bestCost) {
                    bestCost = cand;
                    bestDir = 1;
                }
            }

            dpCost[row + x] = energyBuf[row + x] + bestCost;
            backDir[row + x] = bestDir;
        }
    }

    // Locate minimum cost endpoint in bottom row
    const uint lastRow = (h - 1) * w;
    uint minX = 0;
    uint minCost = dpCost[lastRow];
    for (uint x = 1; x < w; x++) {
        if (dpCost[lastRow + x] < minCost) {
            minCost = dpCost[lastRow + x];
            minX = x;
        }
    }

    // Backtrack seam path from bottom to top
    uint curX = minX;
    for (int y = cast(int)h - 1; y >= 0; y--) {
        seamOut[y] = curX;
        curX = cast(uint)(cast(int)curX + cast(int)backDir[cast(uint)y * w + curX]);
    }

    // Compact image in-place to width (w - 1)
    const uint newW = w - 1;
    for (uint y = 0; y < h; y++) {
        const uint sx = seamOut[y];
        const uint srcOff = y * w * 3;
        const uint dstOff = y * newW * 3;
        for (uint x = 0; x < sx; x++) {
            img[dstOff + x * 3 + 0] = img[srcOff + x * 3 + 0];
            img[dstOff + x * 3 + 1] = img[srcOff + x * 3 + 1];
            img[dstOff + x * 3 + 2] = img[srcOff + x * 3 + 2];
        }
        for (uint x = sx; x < newW; x++) {
            img[dstOff + x * 3 + 0] = img[srcOff + (x + 1) * 3 + 0];
            img[dstOff + x * 3 + 1] = img[srcOff + (x + 1) * 3 + 1];
            img[dstOff + x * 3 + 2] = img[srcOff + (x + 1) * 3 + 2];
        }
    }

    return minCost;
}

void transposeRgb(const(ubyte)* src, ubyte* dst, uint w, uint h) {
    for (uint y = 0; y < h; y++) {
        for (uint x = 0; x < w; x++) {
            const uint s = (y * w + x) * 3;
            const uint d = (x * h + y) * 3;
            dst[d + 0] = src[s + 0];
            dst[d + 1] = src[s + 1];
            dst[d + 2] = src[s + 2];
        }
    }
}
