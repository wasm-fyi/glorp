module lanczos;

import math_pure;
import quadtree;

@nogc nothrow:

/* Lanczos-3 (a=3) kernel evaluated at fractional offset x */
private float lanczos3Weight(float x) {
    float ax = absF(x);
    if (ax < 1e-5f) return 1.0f;
    if (ax >= 3.0f) return 0.0f;
    float pix = PI * x;
    float pix3 = pix * (1.0f / 3.0f);
    return (sinF(pix) / pix) * (sinF(pix3) / pix3);
}

struct LanczosKernel {
    float[6] w;
}

private LanczosKernel buildDownsampleKernel(float phase) {
    LanczosKernel k;
    float sum = 0.0f;
    for (int i = 0; i < 6; i++) {
        float offset = cast(float)(i - 2) - phase;
        float v = lanczos3Weight(offset * 0.5f);
        k.w[i] = v;
        sum += v;
    }
    float inv = 1.0f / sum;
    for (int i = 0; i < 6; i++) k.w[i] *= inv;
    return k;
}

/* Scratch padded 2x2 child block (64x64) + horizontal float intermediate (32x64x4) */
__gshared ubyte[64 * 64 * 4] gChildBlock;
__gshared float[32 * 64 * 4] gHorizTmp;

/* Separable Lanczos-3 2:1 downsample of 2x2 child tiles into parent tile (z, tx, ty) */
void downsampleLevelLanczos(TilePyramid* pyr) {
    const LanczosKernel kern = buildDownsampleKernel(0.5f);

    for (int z = MAX_ZOOM - 1; z >= 0; z--) {
        uint cur = pyr.level_head[cast(uint)z];
        while (cur != uint.max) {
            TileSlot* parent = &pyr.slots[cur];
            uint ptx = parent.key.tx;
            uint pty = parent.key.ty;
            ubyte cz = cast(ubyte)(z + 1);

            /* Gather 2x2 children into 64x64 block */
            for (uint i = 0; i < 64 * 64 * 4; i++) gChildBlock[i] = 0;

            for (uint cy_off = 0; cy_off < 2; cy_off++) {
                for (uint cx_off = 0; cx_off < 2; cx_off++) {
                    int child_slot = pyr.findSlot(cz, ptx * 2 + cx_off, pty * 2 + cy_off);
                    if (child_slot < 0) continue;
                    const TileSlot* ch = &pyr.slots[child_slot];
                    for (uint row = 0; row < TILE_SIZE; row++) {
                        uint dst_y = cy_off * TILE_SIZE + row;
                        uint dst_x0 = cx_off * TILE_SIZE;
                        const ubyte* src = &ch.rgba[row * TILE_SIZE * 4];
                        ubyte* dst = &gChildBlock[(dst_y * 64 + dst_x0) * 4];
                        for (uint b = 0; b < TILE_SIZE * 4; b++) {
                            dst[b] = src[b];
                        }
                    }
                }
            }

            /* Horizontal 6-tap Lanczos-3 pass: 64 -> 32 columns */
            for (uint y = 0; y < 64; y++) {
                for (uint x = 0; x < TILE_SIZE; x++) {
                    int center = cast(int)(x * 2);
                    float ar = 0.0f, ag = 0.0f, ab = 0.0f, aa = 0.0f;
                    for (int tap = 0; tap < 6; tap++) {
                        int sx = center + (tap - 2);
                        if (sx < 0) sx = 0;
                        if (sx > 63) sx = 63;
                        float wt = kern.w[tap];
                        const ubyte* p = &gChildBlock[(y * 64 + cast(uint)sx) * 4];
                        ar += wt * cast(float)p[0];
                        ag += wt * cast(float)p[1];
                        ab += wt * cast(float)p[2];
                        aa += wt * cast(float)p[3];
                    }
                    float* h = &gHorizTmp[(y * TILE_SIZE + x) * 4];
                    h[0] = ar;
                    h[1] = ag;
                    h[2] = ab;
                    h[3] = aa;
                }
            }

            /* Vertical 6-tap Lanczos-3 pass: 64 -> 32 rows */
            for (uint y = 0; y < TILE_SIZE; y++) {
                int center = cast(int)(y * 2);
                for (uint x = 0; x < TILE_SIZE; x++) {
                    float ar = 0.0f, ag = 0.0f, ab = 0.0f, aa = 0.0f;
                    for (int tap = 0; tap < 6; tap++) {
                        int sy = center + (tap - 2);
                        if (sy < 0) sy = 0;
                        if (sy > 63) sy = 63;
                        float wt = kern.w[tap];
                        const float* h = &gHorizTmp[(cast(uint)sy * TILE_SIZE + x) * 4];
                        ar += wt * h[0];
                        ag += wt * h[1];
                        ab += wt * h[2];
                        aa += wt * h[3];
                    }
                    ubyte* outp = &parent.rgba[(y * TILE_SIZE + x) * 4];
                    outp[0] = cast(ubyte)(clampF(ar, 0.0f, 255.0f) + 0.5f);
                    outp[1] = cast(ubyte)(clampF(ag, 0.0f, 255.0f) + 0.5f);
                    outp[2] = cast(ubyte)(clampF(ab, 0.0f, 255.0f) + 0.5f);
                    outp[3] = cast(ubyte)(clampF(aa, 0.0f, 255.0f) + 0.5f);
                }
            }

            cur = parent.next_in_level;
        }
    }
}
