#ifndef ROTSPRITE_H
#define ROTSPRITE_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int width;
    int height;
    uint32_t *pixels; /* RGBA8888 packed: R | (G<<8) | (B<<16) | (A<<24) */
} Sprite;

/* Single 2x Scale2x (EPX) pass. If color_thresh == 0, uses exact RGBA match;
 * otherwise compares RGBA channels with squared RGB distance <= color_thresh
 * and alpha match. Caller owns returned buffer (allocated via glorp_malloc). */
Sprite scale2x_pass(const Sprite *src, uint32_t color_thresh);

/* 3-pass Scale2x producing an 8x upscaled sprite buffer. */
Sprite scale8x_epx(const Sprite *src, uint32_t color_thresh);

/* RotSprite inverse-rotation sampler over an 8x upscaled scratch buffer.
 * If majority_clean != 0, performs 3x3 subpixel mode filtering in 8x space;
 * otherwise performs direct clean nearest sampling in 8x space. */
Sprite rotsprite_rotate(const Sprite *src, double angle_rad, uint32_t color_thresh, int majority_clean);

#endif /* ROTSPRITE_H */
