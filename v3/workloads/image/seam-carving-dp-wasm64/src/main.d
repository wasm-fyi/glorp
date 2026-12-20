module main;

import seam;

extern(C) @nogc nothrow:

private enum uint INIT_W = 80;
private enum uint INIT_H = 64;
private enum uint MAX_PIX = INIT_W * INIT_H;

private __gshared ubyte[MAX_PIX * 3] g_img;
private __gshared ubyte[MAX_PIX * 3] g_scratchImg;
private __gshared uint[MAX_PIX] g_energy;
private __gshared uint[MAX_PIX] g_dpCost;
private __gshared byte[MAX_PIX] g_backDir;
private __gshared uint[INIT_W] g_seamPath;

private ulong fnv1a64Bytes(ulong h, const(ubyte)* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64U32(ulong h, uint v) {
    h ^= cast(ulong)v;
    h *= 1099511628211UL;
    return h;
}

private void generateScene() {
    for (uint y = 0; y < INIT_H; y++) {
        for (uint x = 0; x < INIT_W; x++) {
            // Smooth background sky gradient (low energy)
            uint r = 40 + (y * 2);
            uint g = 80 + (y * 2);
            uint b = 140 + y;

            // High-energy diagonal ridge
            int ridgeY = 28 + cast(int)(x / 4) - (cast(int)(x & 7) - 3);
            if (cast(int)y > ridgeY) {
                r = 120 + ((x * 3) & 31);
                g = 72 + ((y * 2) & 31);
                b = 48;
            }

            // High-contrast foreground subject pillar (x in 28..44, y in 14..52)
            if (x >= 28 && x < 44 && y >= 14 && y < 52) {
                r = 232;
                g = 172 - (y - 14) * 2;
                b = 64 + ((x - 28) * 6);
            }

            // Secondary high-contrast circle (center 60, 24)
            int dx = cast(int)x - 60;
            int dy = cast(int)y - 24;
            if (dx * dx + dy * dy <= 81) {
                r = 240;
                g = 235;
                b = 200;
            }

            const uint off = (y * INIT_W + x) * 3;
            g_img[off + 0] = cast(ubyte)(r > 255 ? 255 : r);
            g_img[off + 1] = cast(ubyte)(g > 255 ? 255 : g);
            g_img[off + 2] = cast(ubyte)(b > 255 ? 255 : b);
        }
    }
}

ulong benchmark() {
    generateScene();
    ulong hash = 14695981039346656037UL;

    uint w = INIT_W;
    uint h = INIT_H;

    // 1. Carve 20 vertical seams (80x64 -> 60x64)
    for (uint s = 0; s < 20; s++) {
        uint cost = carveVerticalSeam(&g_img[0], w, h, &g_energy[0], &g_dpCost[0], &g_backDir[0], &g_seamPath[0]);
        hash = fnv1a64U32(hash, cost);
        for (uint y = 0; y < h; y++) {
            hash = fnv1a64U32(hash, g_seamPath[y]);
        }
        w -= 1;
    }

    // 2. Transpose (60x64 -> 64x60), carve 12 horizontal seams (64x60 -> 52x60), transpose back (60x52)
    transposeRgb(&g_img[0], &g_scratchImg[0], w, h);
    uint tw = h;
    uint th = w;
    for (uint s = 0; s < 12; s++) {
        uint cost = carveVerticalSeam(&g_scratchImg[0], tw, th, &g_energy[0], &g_dpCost[0], &g_backDir[0], &g_seamPath[0]);
        hash = fnv1a64U32(hash, cost);
        for (uint y = 0; y < th; y++) {
            hash = fnv1a64U32(hash, g_seamPath[y]);
        }
        tw -= 1;
    }
    transposeRgb(&g_scratchImg[0], &g_img[0], tw, th);
    w = th;
    h = tw;

    hash = fnv1a64U32(hash, w);
    hash = fnv1a64U32(hash, h);
    hash = fnv1a64Bytes(hash, &g_img[0], w * h * 3);
    return hash;
}
