module clahe;

import core.simd;
import ldc.simd;

@nogc nothrow:

enum int WIDTH = 160;
enum int HEIGHT = 128;
enum int PIXELS = WIDTH * HEIGHT;
enum int TILES_X = 8;
enum int TILES_Y = 8;
enum int NUM_TILES = TILES_X * TILES_Y;
enum int TILE_W = WIDTH / TILES_X;  // 20
enum int TILE_H = HEIGHT / TILES_Y; // 16
enum int TILE_PIXELS = TILE_W * TILE_H; // 320
enum int BINS = 256;

alias f32x4 = float4;
alias i32x4 = int4;

struct ClaheWorkspace {
    ubyte[PIXELS] src;
    ubyte[PIXELS] dst;
    uint[BINS][NUM_TILES] hist;
    ubyte[BINS][NUM_TILES] cdf;
    uint totalClipped;
}

pragma(inline, true)
ubyte clampU8(int v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return cast(ubyte)v;
}

pragma(inline, true)
int absI32(int v) {
    return v < 0 ? -v : v;
}

void synthesizeSurveillanceFrame(ClaheWorkspace* ws, int variant) {
    int shift = variant * 5;
    for (int y = 0; y < HEIGHT; y++) {
        for (int x = 0; x < WIDTH; x++) {
            // Low-light alley shadows [14..52] with subtle silhouette & plate text
            int val = 18 + ((x * 3 + y * 5) >> 4);
            // Dark figure silhouette in lower-left quadrant (subtle low contrast)
            int fx = x - (44 + shift);
            int fy = y - 82;
            if (fx * fx + (fy * fy) / 2 < 340) {
                val += 14 + (((x + y) & 3) == 0 ? 4 : 0);
            }
            // Faint license-plate bars in dark region (x=20..56, y=64..84)
            if (x >= 20 && x < 56 && y >= 64 && y < 84) {
                if (((x - 20) & 7) < 4) val += 12;
            }
            // Bright streetlamp glare in upper-right quadrant [185..248]
            int lx = x - 128;
            int ly = y - 24;
            int lr2 = lx * lx + ly * ly;
            if (lr2 < 625) {
                val = 242 - (lr2 >> 4);
            }
            // Subtle sensor grain
            int noise = ((x * 13 + y * 29 + variant * 17) & 7) - 3;
            ws.src[y * WIDTH + x] = clampU8(val + noise);
        }
    }
}

void synthesizeMedicalFrame(ClaheWorkspace* ws, int variant) {
    for (int y = 0; y < HEIGHT; y++) {
        for (int x = 0; x < WIDTH; x++) {
            int dx = x - 80;
            int dy = y - 64;
            int r2 = dx * dx + dy * dy;
            // Endoscopy/fluoroscopy vignette with low-contrast tissue vessels
            int base = 92 - (r2 >> 7);
            if (base < 16) base = 16;

            // Branching vessel ridges (low-contrast +/- 10 levels)
            int d1 = absI32((x - 40) * 2 - (y - 20) * 3 + variant * 4);
            int d2 = absI32((x - 95) * 3 + (y - 70) * 2 - variant * 3);
            if (d1 < 8) base -= 11;
            if (d2 < 6) base += 10;

            int grain = ((x * 11 + y * 19 + variant * 7) & 3) - 1;
            ws.src[y * WIDTH + x] = clampU8(base + grain);
        }
    }
}

void buildTileHistograms(ClaheWorkspace* ws) {
    for (int t = 0; t < NUM_TILES; t++) {
        for (int b = 0; b < BINS; b++) {
            ws.hist[t][b] = 0;
        }
    }
    for (int ty = 0; ty < TILES_Y; ty++) {
        int yStart = ty * TILE_H;
        for (int tx = 0; tx < TILES_X; tx++) {
            int xStart = tx * TILE_W;
            int tIdx = ty * TILES_X + tx;
            for (int dy = 0; dy < TILE_H; dy++) {
                int rowOff = (yStart + dy) * WIDTH + xStart;
                for (int dx = 0; dx < TILE_W; dx++) {
                    ubyte px = ws.src[rowOff + dx];
                    ws.hist[tIdx][px]++;
                }
            }
        }
    }
}

void clipAndBuildCdfs(ClaheWorkspace* ws, float clipFactor) {
    ws.totalClipped = 0;
    uint clipLimit = cast(uint)(clipFactor * (cast(float)TILE_PIXELS / cast(float)BINS) + 0.5f);
    if (clipLimit < 1) clipLimit = 1;

    for (int t = 0; t < NUM_TILES; t++) {
        uint excess = 0;
        for (int b = 0; b < BINS; b++) {
            uint c = ws.hist[t][b];
            if (c > clipLimit) {
                excess += c - clipLimit;
                ws.hist[t][b] = clipLimit;
            }
        }
        ws.totalClipped += excess;

        uint avgInc = excess / BINS;
        uint rem = excess % BINS;
        uint upperLimit = clipLimit - avgInc;

        // Uniform redistribution pass
        uint leftover = 0;
        for (int b = 0; b < BINS; b++) {
            if (ws.hist[t][b] > upperLimit) {
                leftover += ws.hist[t][b] - upperLimit;
                ws.hist[t][b] = clipLimit;
            } else {
                ws.hist[t][b] += avgInc;
            }
        }
        // Residual redistribution pass with deterministic step
        uint totalRem = rem + leftover;
        if (totalRem > 0) {
            uint step = BINS / totalRem;
            if (step < 1) step = 1;
            int b = 0;
            while (totalRem > 0) {
                if (ws.hist[t][b] < clipLimit || avgInc > 0) {
                    ws.hist[t][b]++;
                    totalRem--;
                }
                b = (b + cast(int)step) & 255;
            }
        }

        // Cumulative distribution function normalized to [0..255]
        uint running = 0;
        uint cdfMin = 0;
        bool foundMin = false;
        uint[BINS] rawCdf;
        for (int b = 0; b < BINS; b++) {
            running += ws.hist[t][b];
            rawCdf[b] = running;
            if (!foundMin && running > 0) {
                cdfMin = running;
                foundMin = true;
            }
        }

        uint denom = running > cdfMin ? (running - cdfMin) : 1;
        float scale = 255.0f / cast(float)denom;
        for (int b = 0; b < BINS; b++) {
            if (rawCdf[b] <= cdfMin) {
                ws.cdf[t][b] = 0;
            } else {
                int mapped = cast(int)(cast(float)(rawCdf[b] - cdfMin) * scale + 0.5f);
                ws.cdf[t][b] = clampU8(mapped);
            }
        }
    }
}

void interpolateTilesSimd(ClaheWorkspace* ws) {
    const float invTW = 1.0f / cast(float)TILE_W;
    const float invTH = 1.0f / cast(float)TILE_H;
    f32x4 vOne = 1.0f;
    f32x4 vZero = 0.0f;
    f32x4 vMax = 255.0f;
    f32x4 vHalf = 0.5f;

    for (int y = 0; y < HEIGHT; y++) {
        float fy = (cast(float)y + 0.5f) * invTH - 0.5f;
        int ty0 = cast(int)fy;
        if (fy < 0.0f) ty0 = 0;
        int ty1 = ty0 + 1;
        float wy = fy - cast(float)ty0;
        if (fy < 0.0f) wy = 0.0f;
        if (ty1 >= TILES_Y) {
            ty0 = TILES_Y - 1;
            ty1 = TILES_Y - 1;
            wy = 0.0f;
        }
        f32x4 vWy = wy;
        f32x4 vIwy = vOne - vWy;

        int rowOff = y * WIDTH;
        int rowTile0 = ty0 * TILES_X;
        int rowTile1 = ty1 * TILES_X;

        int x = 0;
        for (; x + 3 < WIDTH; x += 4) {
            f32x4 v00, v10, v01, v11, vWx;
            for (int k = 0; k < 4; k++) {
                float fx = (cast(float)(x + k) + 0.5f) * invTW - 0.5f;
                int tx0 = cast(int)fx;
                if (fx < 0.0f) tx0 = 0;
                int tx1 = tx0 + 1;
                float wx = fx - cast(float)tx0;
                if (fx < 0.0f) wx = 0.0f;
                if (tx1 >= TILES_X) {
                    tx0 = TILES_X - 1;
                    tx1 = TILES_X - 1;
                    wx = 0.0f;
                }
                ubyte px = ws.src[rowOff + x + k];
                v00[k] = cast(float)ws.cdf[rowTile0 + tx0][px];
                v10[k] = cast(float)ws.cdf[rowTile0 + tx1][px];
                v01[k] = cast(float)ws.cdf[rowTile1 + tx0][px];
                v11[k] = cast(float)ws.cdf[rowTile1 + tx1][px];
                vWx[k] = wx;
            }

            f32x4 vIwx = vOne - vWx;
            f32x4 top = v00 * vIwx + v10 * vWx;
            f32x4 bot = v01 * vIwx + v11 * vWx;
            f32x4 blended = top * vIwy + bot * vWy + vHalf;

            i32x4 q = void;
            for (int k = 0; k < 4; k++) {
                float v = blended[k];
                if (v < 0.0f) v = 0.0f;
                else if (v > 255.0f) v = 255.0f;
                q[k] = cast(int)v;
                ws.dst[rowOff + x + k] = cast(ubyte)q[k];
            }
        }
    }
}

void runClahe(ClaheWorkspace* ws, float clipFactor) {
    buildTileHistograms(ws);
    clipAndBuildCdfs(ws, clipFactor);
    interpolateTilesSimd(ws);
}
