module raster;

import math_pure;
import quadtree;

@nogc nothrow:

private uint hash2D(int x, int y) {
    uint h = cast(uint)(x * 374761393 + y * 668265263);
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}

private void blendPremul(ubyte* dst, float sr, float sg, float sb, float sa) {
    if (sa <= 0.001f) return;
    float invA = 1.0f - sa;
    float dr = cast(float)dst[0] * (1.0f / 255.0f);
    float dg = cast(float)dst[1] * (1.0f / 255.0f);
    float db = cast(float)dst[2] * (1.0f / 255.0f);
    float da = cast(float)dst[3] * (1.0f / 255.0f);

    float outR = clampF(sr + dr * invA, 0.0f, 1.0f);
    float outG = clampF(sg + dg * invA, 0.0f, 1.0f);
    float outB = clampF(sb + db * invA, 0.0f, 1.0f);
    float outA = clampF(sa + da * invA, 0.0f, 1.0f);

    dst[0] = cast(ubyte)(outR * 255.0f + 0.5f);
    dst[1] = cast(ubyte)(outG * 255.0f + 0.5f);
    dst[2] = cast(ubyte)(outB * 255.0f + 0.5f);
    dst[3] = cast(ubyte)(outA * 255.0f + 0.5f);
}

private float distPointSeg(float px, float py, float ax, float ay, float bx, float by) {
    float vx = bx - ax;
    float vy = by - ay;
    float wx = px - ax;
    float wy = py - ay;
    float len2 = vx * vx + vy * vy;
    float t = len2 > 1e-6f ? clampF((wx * vx + wy * vy) / len2, 0.0f, 1.0f) : 0.0f;
    float dx = px - (ax + t * vx);
    float dy = py - (ay + t * vy);
    return sqrtF(dx * dx + dy * dy);
}

/* Quadratic Bezier approximate SDF by 8-piece polyline flattening */
private float distQuadBezier(float px, float py,
                             float x0, float y0, float x1, float y1, float x2, float y2) {
    float best = 1e9f;
    float prevX = x0;
    float prevY = y0;
    for (int s = 1; s <= 8; s++) {
        float t = cast(float)s * 0.125f;
        float u = 1.0f - t;
        float bx = u * u * x0 + 2.0f * u * t * x1 + t * t * x2;
        float by = u * u * y0 + 2.0f * u * t * y1 + t * t * y2;
        float d = distPointSeg(px, py, prevX, prevY, bx, by);
        if (d < best) best = d;
        prevX = bx;
        prevY = by;
    }
    return best;
}

/* Renders vector strokes, radial medallions, and blueprint raster layers into a Z12 patch */
void renderZ12Patch(TilePyramid* pyr, uint base_tx, uint base_ty, uint w_tiles, uint h_tiles, uint seed) {
    float patchW = cast(float)(w_tiles * TILE_SIZE);
    float patchH = cast(float)(h_tiles * TILE_SIZE);

    for (uint ty_off = 0; ty_off < h_tiles; ty_off++) {
        for (uint tx_off = 0; tx_off < w_tiles; tx_off++) {
            uint tx = base_tx + tx_off;
            uint ty = base_ty + ty_off;
            int slot_id = pyr.getOrAllocTile(MAX_ZOOM, tx, ty);
            if (slot_id < 0) continue;
            pyr.ensureAncestors(MAX_ZOOM, tx, ty);

            TileSlot* sl = &pyr.slots[slot_id];

            for (uint py = 0; py < TILE_SIZE; py++) {
                float ly = cast(float)(ty_off * TILE_SIZE + py) + 0.5f;
                float ny = ly / patchH;
                for (uint px = 0; px < TILE_SIZE; px++) {
                    float lx = cast(float)(tx_off * TILE_SIZE + px) + 0.5f;
                    float nx = lx / patchW;

                    /* Procedural blueprint grid + subtle hashed paper grain */
                    uint cell = hash2D(cast(int)(tx * TILE_SIZE + px) >> 2, cast(int)(ty * TILE_SIZE + py) >> 2);
                    float grain = cast(float)(cell & 0xff) * (1.0f / 255.0f);
                    bool major_grid = ((tx_off * TILE_SIZE + px) & 31) == 0 || ((ty_off * TILE_SIZE + py) & 31) == 0;

                    float br = 0.08f + 0.05f * nx + 0.03f * grain;
                    float bg = 0.12f + 0.08f * ny + 0.03f * grain;
                    float bb = 0.20f + 0.14f * (1.0f - nx) + 0.02f * grain;
                    if (major_grid) {
                        br += 0.12f;
                        bg += 0.16f;
                        bb += 0.22f;
                    }

                    ubyte* dst = &sl.rgba[(py * TILE_SIZE + px) * 4];
                    dst[0] = cast(ubyte)(clampF(br, 0.0f, 1.0f) * 255.0f);
                    dst[1] = cast(ubyte)(clampF(bg, 0.0f, 1.0f) * 255.0f);
                    dst[2] = cast(ubyte)(clampF(bb, 0.0f, 1.0f) * 255.0f);
                    dst[3] = 255;

                    /* Radial gradient circle */
                    float cx = patchW * (0.48f + 0.08f * cast(float)(seed & 1));
                    float cy = patchH * 0.52f;
                    float dx = lx - cx;
                    float dy = ly - cy;
                    float rad = sqrtF(dx * dx + dy * dy);
                    float r_max = patchW * 0.34f;
                    if (rad < r_max + 1.5f) {
                        float cov = 1.0f - smoothstepF(r_max - 1.2f, r_max + 1.2f, rad);
                        float t = clampF(rad / r_max, 0.0f, 1.0f);
                        float cr = (0.95f - 0.55f * t) * cov;
                        float cg = (0.45f + 0.35f * sinF(t * 3.14f)) * cov;
                        float cb = (0.18f + 0.70f * t) * cov;
                        blendPremul(dst, cr, cg, cb, cov * 0.85f);
                    }

                    /* Anti-aliased quadratic Bezier CAD arcs */
                    float d1 = distQuadBezier(
                        lx, ly,
                        patchW * 0.10f, patchH * 0.20f,
                        patchW * 0.55f, patchH * 0.92f,
                        patchW * 0.92f, patchH * 0.24f
                    );
                    if (d1 < 5.0f) {
                        float cov1 = 1.0f - smoothstepF(2.2f, 4.2f, d1);
                        blendPremul(dst, 0.98f * cov1, 0.86f * cov1, 0.24f * cov1, cov1);
                    }

                    float d2 = distQuadBezier(
                        lx, ly,
                        patchW * 0.12f, patchH * 0.80f,
                        patchW * 0.42f, patchH * 0.08f,
                        patchW * 0.88f, patchH * 0.78f
                    );
                    if (d2 < 4.5f) {
                        float cov2 = 1.0f - smoothstepF(1.8f, 3.8f, d2);
                        blendPremul(dst, 0.22f * cov2, 0.94f * cov2, 0.88f * cov2, cov2);
                    }
                }
            }
        }
    }
}
