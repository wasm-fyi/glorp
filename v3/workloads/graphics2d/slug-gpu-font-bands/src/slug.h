#ifndef SLUG_H
#define SLUG_H

#include <stddef.h>
#include <stdint.h>

#define SLUG_NUM_BANDS 16
#define SLUG_MAX_CURVES 128

typedef struct {
    float x0, y0;
    float x1, y1;
    float x2, y2;
    float min_x, max_x;
    float min_y, max_y;
} SlugQuad;

typedef struct {
    SlugQuad curves[SLUG_MAX_CURVES];
    int num_curves;
    float bbox_min_x, bbox_min_y;
    float bbox_max_x, bbox_max_y;
} SlugGlyph;

typedef struct {
    uint16_t *indices;
    int count;
    int cap;
} SlugBandList;

typedef struct {
    SlugBandList h_bands[SLUG_NUM_BANDS];
    SlugBandList v_bands[SLUG_NUM_BANDS];
    float band_scale_x, band_offset_x;
    float band_scale_y, band_offset_y;
} SlugBandIndex;

void slug_build_test_glyphs(SlugGlyph *out_glyphs, int *out_count);
void slug_build_diamond_circle_kat(SlugGlyph *g);

void slug_index_glyph(const SlugGlyph *g, SlugBandIndex *idx);
void slug_free_index(SlugBandIndex *idx);

float slug_eval_pixel_coverage(
    const SlugGlyph *g,
    const SlugBandIndex *idx,
    float gx,
    float gy,
    float pixels_per_em
);

void slug_rasterize_glyph(
    const SlugGlyph *g,
    const SlugBandIndex *idx,
    uint8_t *rgba,
    int atlas_w,
    int dst_x,
    int dst_y,
    int box_size,
    uint8_t r,
    uint8_t gv,
    uint8_t b
);

#endif /* SLUG_H */
