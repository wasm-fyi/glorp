#include "rotsprite.h"
#include "glorp_shim.h"

static inline int colors_similar(uint32_t a, uint32_t b, uint32_t thresh) {
    if (a == b) return 1;
    uint32_t aa = (a >> 24) & 0xFFu;
    uint32_t ab = (b >> 24) & 0xFFu;
    if (aa == 0 && ab == 0) return 1;
    if (thresh == 0 || aa != ab) return 0;
    int dr = (int)(a & 0xFFu) - (int)(b & 0xFFu);
    int dg = (int)((a >> 8) & 0xFFu) - (int)((b >> 8) & 0xFFu);
    int db = (int)((a >> 16) & 0xFFu) - (int)((b >> 16) & 0xFFu);
    uint32_t dist2 = (uint32_t)(dr * dr + dg * dg + db * db);
    return dist2 <= thresh;
}

static inline uint32_t sample_clamped(const Sprite *s, int x, int y) {
    if (x < 0 || y < 0 || x >= s->width || y >= s->height) {
        return 0u;
    }
    return s->pixels[y * s->width + x];
}

Sprite scale2x_pass(const Sprite *src, uint32_t color_thresh) {
    Sprite dst;
    dst.width = src->width * 2;
    dst.height = src->height * 2;
    dst.pixels = (uint32_t *)glorp_malloc((size_t)dst.width * (size_t)dst.height * sizeof(uint32_t));
    if (!dst.pixels) {
        dst.width = 0;
        dst.height = 0;
        return dst;
    }

    const int w = src->width;
    const int h = src->height;
    const int dw = dst.width;

    for (int y = 0; y < h; y++) {
        uint32_t *row0 = dst.pixels + (y * 2) * dw;
        uint32_t *row1 = row0 + dw;
        for (int x = 0; x < w; x++) {
            uint32_t E = src->pixels[y * w + x];
            uint32_t B = sample_clamped(src, x, y - 1);
            uint32_t H = sample_clamped(src, x, y + 1);
            uint32_t D = sample_clamped(src, x - 1, y);
            uint32_t F = sample_clamped(src, x + 1, y);

            uint32_t E0 = E, E1 = E, E2 = E, E3 = E;
            if (!colors_similar(B, H, color_thresh) && !colors_similar(D, F, color_thresh)) {
                if (colors_similar(D, B, color_thresh)) E0 = D;
                if (colors_similar(B, F, color_thresh)) E1 = F;
                if (colors_similar(D, H, color_thresh)) E2 = D;
                if (colors_similar(H, F, color_thresh)) E3 = F;
            }

            row0[x * 2] = E0;
            row0[x * 2 + 1] = E1;
            row1[x * 2] = E2;
            row1[x * 2 + 1] = E3;
        }
    }

    return dst;
}

Sprite scale8x_epx(const Sprite *src, uint32_t color_thresh) {
    Sprite s2 = scale2x_pass(src, color_thresh);
    if (!s2.pixels) return s2;
    Sprite s4 = scale2x_pass(&s2, color_thresh);
    glorp_free(s2.pixels);
    if (!s4.pixels) return s4;
    Sprite s8 = scale2x_pass(&s4, color_thresh);
    glorp_free(s4.pixels);
    return s8;
}
