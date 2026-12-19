module terrain;

import core.simd;

@nogc nothrow:

enum int N = 256;
enum int GRID_STRIDE = N + 1; // 257 (power-of-2 + 1)
enum int GRID_LEN = GRID_STRIDE * GRID_STRIDE;

pragma(inline, true)
float4 splat4(float x) {
    float4 v = void;
    v[0] = x;
    v[1] = x;
    v[2] = x;
    v[3] = x;
    return v;
}

pragma(inline, true)
float4 make4(float a, float b, float c, float d) {
    float4 v = void;
    v[0] = a;
    v[1] = b;
    v[2] = c;
    v[3] = d;
    return v;
}

pragma(inline, true)
float nextSignedNoise(ref ulong rng) {
    rng += 0x9E3779B97F4A7C15UL;
    ulong z = rng;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    z ^= (z >> 31);
    float u = cast(float)(cast(uint)(z >> 40)) * (1.0f / 16777216.0f);
    return u * 2.0f - 1.0f;
}

pragma(inline, true)
int idxWrap(int y, int x) {
    int wy = y & (N - 1);
    int wx = x & (N - 1);
    return wy * GRID_STRIDE + wx;
}

void syncPeriodicBorders(float* grid) {
    for (int i = 0; i < N; ++i) {
        grid[N * GRID_STRIDE + i] = grid[i];
        grid[i * GRID_STRIDE + N] = grid[i * GRID_STRIDE];
    }
    grid[N * GRID_STRIDE + N] = grid[0];
}

/// Seamless wrap-around diamond-square midpoint displacement on a (N+1)x(N+1) grid.
void generateDiamondSquare(float* grid, ulong seed, float roughness, float baseAmp) {
    for (int i = 0; i < GRID_LEN; ++i) {
        grid[i] = 0.0f;
    }

    ulong rng = seed;
    // Seed periodic corner values (all 4 corners wrap to (0, 0) for seamless tiling).
    float c0 = 0.55f + 0.15f * nextSignedNoise(rng);
    grid[0] = c0;
    grid[N] = c0;
    grid[N * GRID_STRIDE] = c0;
    grid[N * GRID_STRIDE + N] = c0;

    float amp = baseAmp;
    for (int step = N; step >= 2; step >>= 1) {
        int half = step >> 1;

        // Diamond step: center of each step x step square.
        for (int y = 0; y < N; y += step) {
            for (int x = 0; x < N; x += step) {
                float a = grid[y * GRID_STRIDE + x];
                float b = grid[y * GRID_STRIDE + x + step];
                float c = grid[(y + step) * GRID_STRIDE + x];
                float d = grid[(y + step) * GRID_STRIDE + x + step];
                float avg = 0.25f * (a + b + c + d);
                grid[(y + half) * GRID_STRIDE + (x + half)] = avg + amp * nextSignedNoise(rng);
            }
        }

        // Square step: midpoints of diamond edges with periodic wrap-around.
        for (int y = 0; y < N; y += half) {
            int xStart = ((y / half) & 1) == 0 ? half : 0;
            for (int x = xStart; x < N; x += step) {
                float s0 = grid[idxWrap(y - half, x)];
                float s1 = grid[idxWrap(y + half, x)];
                float s2 = grid[idxWrap(y, x - half)];
                float s3 = grid[idxWrap(y, x + half)];
                float avg = 0.25f * (s0 + s1 + s2 + s3);
                grid[y * GRID_STRIDE + x] = avg + amp * nextSignedNoise(rng);
            }
        }

        syncPeriodicBorders(grid);
        amp *= roughness;
    }
}

/// Normalize heightfield and apply smooth radial island falloff using SIMD128 vectors.
void shapeIslandSIMD(float* grid, float seaDrop, float islandRadius) {
    float minV = grid[0];
    float maxV = grid[0];
    for (int y = 0; y < N; ++y) {
        int row = y * GRID_STRIDE;
        for (int x = 0; x < N; ++x) {
            float v = grid[row + x];
            if (v < minV) minV = v;
            if (v > maxV) maxV = v;
        }
    }

    float invRange = (maxV > minV + 1e-6f) ? (1.0f / (maxV - minV)) : 1.0f;
    float4 minVec = splat4(minV);
    float4 scaleVec = splat4(invRange);
    float4 dropVec = splat4(seaDrop);
    float4 oneVec = splat4(1.0f);
    float invHalf = 1.0f / (cast(float)N * 0.5f * islandRadius);
    float halfN = cast(float)N * 0.5f;

    for (int y = 0; y < N; ++y) {
        int row = y * GRID_STRIDE;
        float dy = (cast(float)y - halfN) * invHalf;
        float4 dy2 = splat4(dy * dy);

        for (int x = 0; x < N; x += 4) {
            float4 h = void;
            h[0] = grid[row + x];
            h[1] = grid[row + x + 1];
            h[2] = grid[row + x + 2];
            h[3] = grid[row + x + 3];

            float4 norm = (h - minVec) * scaleVec;

            float4 dx = make4(
                (cast(float)(x + 0) - halfN) * invHalf,
                (cast(float)(x + 1) - halfN) * invHalf,
                (cast(float)(x + 2) - halfN) * invHalf,
                (cast(float)(x + 3) - halfN) * invHalf
            );
            float4 d2 = dx * dx + dy2;
            // Smooth quartic radial mask: max(0, 1 - d2)^2
            float4 mask = oneVec - d2;
            foreach (k; 0 .. 4) {
                if (mask[k] < 0.0f) mask[k] = 0.0f;
            }
            float4 falloff = mask * mask;
            float4 shaped = norm * (splat4(0.45f) + splat4(0.65f) * falloff) - dropVec * (oneVec - falloff);
            foreach (k; 0 .. 4) {
                if (shaped[k] < 0.0f) shaped[k] = 0.0f;
                if (shaped[k] > 1.0f) shaped[k] = 1.0f;
                grid[row + x + k] = shaped[k];
            }
        }
    }

    syncPeriodicBorders(grid);
}
