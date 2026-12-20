#ifndef GRADIENT_H
#define GRADIENT_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    SPREAD_PAD = 0,
    SPREAD_REFLECT = 1,
    SPREAD_REPEAT = 2
} SpreadMode;

typedef enum {
    GRAD_LINEAR = 0,
    GRAD_RADIAL_2PT = 1,
    GRAD_CONIC = 2
} GradientKind;

typedef struct {
    float pos;
    uint8_t r, g, b, a;
} GradientStop;

typedef struct {
    uint8_t rgba[256 * 4]; /* premultiplied RGBA8 256-entry LUT */
} GradientLUT;

typedef struct {
    GradientKind kind;
    SpreadMode spread;
    GradientLUT lut;
    union {
        struct {
            float x0, y0;
            float dx, dy;
            float inv_len2;
        } linear;
        struct {
            float x0, y0, r0;
            float dx, dy, dr;
            float a_coeff;
        } radial;
        struct {
            float cx, cy;
            float start_angle;
            float inv_sweep;
        } conic;
    } params;
} GradientPaint;

typedef struct {
    int width;
    int height;
    uint8_t *rgba; /* premultiplied RGBA8 */
} Canvas;

void gradient_build_lut(GradientLUT *lut, const GradientStop *stops, size_t count);
void gradient_init_linear(GradientPaint *p, float x0, float y0, float x1, float y1, SpreadMode spread, const GradientLUT *lut);
void gradient_init_radial2(GradientPaint *p, float x0, float y0, float r0, float x1, float y1, float r1, SpreadMode spread, const GradientLUT *lut);
void gradient_init_conic(GradientPaint *p, float cx, float cy, float start_angle, float sweep_angle, SpreadMode spread, const GradientLUT *lut);

void gradient_fill_rect(Canvas *c, int rx, int ry, int rw, int rh, const GradientPaint *paint);
void gradient_fill_rounded_rect(Canvas *c, int rx, int ry, int rw, int rh, float radius, const GradientPaint *paint);

#endif
