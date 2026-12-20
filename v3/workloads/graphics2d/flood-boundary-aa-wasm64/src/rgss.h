#ifndef RGSS_H
#define RGSS_H

#include "geom.h"
#include <stdint.h>

typedef enum {
    FILL_EVEN_ODD = 0,
    FILL_NON_ZERO = 1
} FillRule;

typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t *rgba;
    uint16_t *cov_masks;   // 16-bit RGSS coverage mask per pixel for active path
    uint8_t popcnt8[256];  // 8-bit popcount LUT for 16-sample coverage table
    uint32_t srgb_to_lin[256];
    uint8_t lin_to_srgb[4097];
} RgssCanvas;

RgssCanvas *rgss_create(uint32_t w, uint32_t h);
void rgss_clear(RgssCanvas *c, uint32_t rgba);
uint64_t rgss_rasterize_path(RgssCanvas *c, const PolygonPath *path, FillRule rule, uint32_t rgba);
double rgss_total_coverage_pixels(const RgssCanvas *c);

#endif
