module halide_sched;

import pipeline_types;
import tile_cache;

@nogc nothrow:

private int clampIdx(int v, int lo, int hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

void generateLinearHdrInput(ImageRgb* img, uint frame_id) {
    float p = cast(float)frame_id * 0.65f;
    for (int y = 0; y < IMG_H; y++) {
        float fy = (cast(float)y - 96.0f) / 96.0f;
        for (int x = 0; x < IMG_W; x++) {
            float fx = (cast(float)x - 96.0f) / 96.0f;
            int idx = y * IMG_W + x;

            float r2 = fx * fx + fy * fy;
            float ring = 0.5f + 0.5f * sinf(r2 * 18.0f + p);
            float grid = ((x / 16 + y / 16) & 1) == 0 ? 1.15f : 0.35f;
            float spot = 1.6f * expf(-((fx - 0.25f) * (fx - 0.25f) + (fy + 0.2f) * (fy + 0.2f)) * 12.0f);

            img.r[idx] = 0.15f + 0.65f * ring * grid + spot * 1.1f;
            img.g[idx] = 0.12f + 0.58f * (1.0f - 0.4f * ring) * grid + spot * 0.9f;
            img.b[idx] = 0.18f + 0.72f * (0.5f + 0.5f * cosf(fx * 9.0f - fy * 7.0f + p)) * grid + spot * 0.7f;
        }
    }
}

/* Produce a single 34x34 sharpened tile (blur_x -> blur_y -> unsharp mask) */
private void computeSharpTileChannel(
    const(float)* src_plane,
    ProducerScratch* scratch,
    float* dst_tile,
    int tx, int ty, float gain
) {
    int base_x = tx * TILE_SIZE - SHARP_PAD - HALO;
    int base_y = ty * TILE_SIZE - SHARP_PAD - HALO;

    /* Load input tile with 2px halo apron */
    for (int ly = 0; ly < PROD_W; ly++) {
        int gy = clampIdx(base_y + ly, 0, IMG_H - 1);
        const(float)* srow = src_plane + gy * IMG_W;
        float* drow = scratch.in_tile.ptr + ly * PROD_W;
        for (int lx = 0; lx < PROD_W; lx++) {
            int gx = clampIdx(base_x + lx, 0, IMG_W - 1);
            drow[lx] = srow[gx];
        }
        /* Stage 1a: horizontal 5-tap Gaussian blur (relaxed-SIMD) */
        halide_blur5_row_simd(drow, scratch.blur_h.ptr + ly * PROD_W, PROD_W);
    }

    /* Stage 1b + Stage 2: vertical 5-tap blur fused with unsharp-mask sharpen */
    for (int sy = 0; sy < SHARP_TILE_W; sy++) {
        int ly = sy + HALO;
        const(float)* r_m2 = scratch.blur_h.ptr + (ly - 2) * PROD_W + HALO;
        const(float)* r_m1 = scratch.blur_h.ptr + (ly - 1) * PROD_W + HALO;
        const(float)* r_0  = scratch.blur_h.ptr + (ly)     * PROD_W + HALO;
        const(float)* r_p1 = scratch.blur_h.ptr + (ly + 1) * PROD_W + HALO;
        const(float)* r_p2 = scratch.blur_h.ptr + (ly + 2) * PROD_W + HALO;
        const(float)* orig = scratch.in_tile.ptr + ly * PROD_W + HALO;

        halide_blur5_vert_sharpen_simd(
            r_m2, r_m1, r_0, r_p1, r_p2,
            orig, dst_tile + sy * SHARP_TILE_W, SHARP_TILE_W, gain
        );
    }
}

private int ensureSharpTile(
    const(ImageRgb)* src,
    TileRingBuffer* cache,
    ProducerScratch* scratch,
    int tx, int ty
) {
    int slot = cache.findSlot(tx, ty);
    if (slot >= 0) return slot;

    slot = cache.allocSlot(tx, ty);
    computeSharpTileChannel(src.r.ptr, scratch, cache.slots[slot].r.ptr, tx, ty, 0.75f);
    computeSharpTileChannel(src.g.ptr, scratch, cache.slots[slot].g.ptr, tx, ty, 0.75f);
    computeSharpTileChannel(src.b.ptr, scratch, cache.slots[slot].b.ptr, tx, ty, 0.75f);
    return slot;
}

private float sampleSharpFromCache(
    const(ImageRgb)* src,
    TileRingBuffer* cache,
    ProducerScratch* scratch,
    int ch, float sx, float sy
) {
    if (sx < 0.0f) sx = 0.0f;
    if (sy < 0.0f) sy = 0.0f;
    if (sx > cast(float)(IMG_W - 2)) sx = cast(float)(IMG_W - 2);
    if (sy > cast(float)(IMG_H - 2)) sy = cast(float)(IMG_H - 2);

    int x0 = cast(int)sx;
    int y0 = cast(int)sy;
    float fx = sx - cast(float)x0;
    float fy = sy - cast(float)y0;

    int tx = x0 / TILE_SIZE;
    int ty = y0 / TILE_SIZE;
    int slot = ensureSharpTile(src, cache, scratch, tx, ty);

    /* SHARP_PAD == 1 allows reading (lx, ly) and (lx+1, ly+1) inside same cached tile! */
    int lx = (x0 - tx * TILE_SIZE) + SHARP_PAD;
    int ly = (y0 - ty * TILE_SIZE) + SHARP_PAD;

    const(float)* plane = (ch == 0) ? cache.slots[slot].r.ptr : ((ch == 1) ? cache.slots[slot].g.ptr : cache.slots[slot].b.ptr);
    float v00 = plane[ly * SHARP_TILE_W + lx];
    float v10 = plane[ly * SHARP_TILE_W + (lx + 1)];
    float v01 = plane[(ly + 1) * SHARP_TILE_W + lx];
    float v11 = plane[(ly + 1) * SHARP_TILE_W + (lx + 1)];

    return (v00 + fx * (v10 - v00)) * (1.0f - fy) + (v01 + fx * (v11 - v01)) * fy;
}

private ubyte acesTonemapByte(float x) {
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float t = num / den;
    if (t < 0.0f) t = 0.0f;
    if (t > 1.0f) t = 1.0f;
    int q = cast(int)(t * 255.0f + 0.5f);
    return cast(ubyte)(q > 255 ? 255 : q);
}

/* Consumer Stage 3: Tiled lens distortion + chromatic aberration remap + ACES tone-map */
void runHalideTiledPipeline(
    const(ImageRgb)* src,
    TileRingBuffer* cache,
    ProducerScratch* scratch,
    ubyte* out_rgb
) {
    cache.reset();
    int tiles_x = IMG_W / TILE_SIZE;
    int tiles_y = IMG_H / TILE_SIZE;
    float cx = cast(float)IMG_W * 0.5f;
    float cy = cast(float)IMG_H * 0.5f;
    float inv_r = 1.0f / cx;

    for (int ty = 0; ty < tiles_y; ty++) {
        for (int tx = 0; tx < tiles_x; tx++) {
            int oy0 = ty * TILE_SIZE;
            int ox0 = tx * TILE_SIZE;

            for (int ly = 0; ly < TILE_SIZE; ly++) {
                int y = oy0 + ly;
                float ny = (cast(float)y - cy) * inv_r;
                for (int lx = 0; lx < TILE_SIZE; lx++) {
                    int x = ox0 + lx;
                    float nx = (cast(float)x - cx) * inv_r;
                    float r2 = nx * nx + ny * ny;

                    /* Barrel distortion + subtle lateral chromatic aberration */
                    float dist_r = 1.0f + 0.11f * r2;
                    float dist_g = 1.0f + 0.10f * r2;
                    float dist_b = 1.0f + 0.09f * r2;

                    float sr = sampleSharpFromCache(src, cache, scratch, 0, cx + nx * dist_r * cx, cy + ny * dist_r * cy);
                    float sg = sampleSharpFromCache(src, cache, scratch, 1, cx + nx * dist_g * cx, cy + ny * dist_g * cy);
                    float sb = sampleSharpFromCache(src, cache, scratch, 2, cx + nx * dist_b * cx, cy + ny * dist_b * cy);

                    int oidx = (y * IMG_W + x) * 3;
                    out_rgb[oidx + 0] = acesTonemapByte(sr);
                    out_rgb[oidx + 1] = acesTonemapByte(sg);
                    out_rgb[oidx + 2] = acesTonemapByte(sb);
                }
            }
        }
    }
}
