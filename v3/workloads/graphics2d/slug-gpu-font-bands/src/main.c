#include "slug.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

static int verify_kat(void) {
    SlugGlyph kat;
    SlugBandIndex idx;
    slug_build_diamond_circle_kat(&kat);
    slug_index_glyph(&kat, &idx);

    float c_in = slug_eval_pixel_coverage(&kat, &idx, 0.5f, 0.5f, 64.0f);
    float c_out = slug_eval_pixel_coverage(&kat, &idx, 0.02f, 0.02f, 64.0f);
    slug_free_index(&idx);

    return (fabsf(c_in - 1.0f) < 0.05f) && (c_out < 0.01f);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) return 0ULL;

    SlugGlyph glyphs[8];
    int n_glyphs = 0;
    slug_build_test_glyphs(glyphs, &n_glyphs);

    const int ATLAS_W = 256;
    const int ATLAS_H = 256;
    uint8_t *atlas = (uint8_t *)glorp_malloc((size_t)(ATLAS_W * ATLAS_H * 4));
    for (int i = 0; i < ATLAS_W * ATLAS_H; ++i) {
        atlas[i * 4 + 0] = 248;
        atlas[i * 4 + 1] = 247;
        atlas[i * 4 + 2] = 243;
        atlas[i * 4 + 3] = 255;
    }

    uint64_t band_hash = 0x534C55475F464F4EULL;
    const uint8_t palette[6][3] = {
        {28, 36, 48}, {180, 48, 60}, {32, 96, 168},
        {42, 128, 86}, {140, 72, 160}, {204, 110, 32}
    };

    for (int gi = 0; gi < n_glyphs; ++gi) {
        SlugBandIndex idx;
        slug_index_glyph(&glyphs[gi], &idx);

        for (int b = 0; b < SLUG_NUM_BANDS; ++b) {
            band_hash = glorp_fnv1a64_u64(band_hash, (uint64_t)idx.h_bands[b].count);
            band_hash = glorp_fnv1a64_u64(band_hash, (uint64_t)idx.v_bands[b].count);
        }

        // Large 80x80 glyph cell in top two rows, plus crisp 36x36 subpixel glyph in bottom row
        int col = gi % 3;
        int row = gi / 3;
        slug_rasterize_glyph(
            &glyphs[gi], &idx, atlas, ATLAS_W,
            8 + col * 82, 8 + row * 82, 76,
            palette[gi][0], palette[gi][1], palette[gi][2]
        );
        slug_rasterize_glyph(
            &glyphs[gi], &idx, atlas, ATLAS_W,
            8 + gi * 40, 184, 36,
            palette[gi][0], palette[gi][1], palette[gi][2]
        );

        slug_free_index(&idx);
    }

    qoi_desc desc;
    desc.width = ATLAS_W;
    desc.height = ATLAS_H;
    desc.channels = 4;
    desc.colorspace = QOI_SRGB;

    int qoi_len = 0;
    void *qoi_bytes = qoi_encode(atlas, &desc, &qoi_len);
    if (!qoi_bytes || qoi_len <= 0) return 0ULL;

    uint64_t h = XXH64(qoi_bytes, (size_t)qoi_len, band_hash);
    h = glorp_fnv1a64_u64(h, (uint64_t)qoi_len);

    glorp_free(qoi_bytes);
    glorp_free(atlas);
    return h;
}
