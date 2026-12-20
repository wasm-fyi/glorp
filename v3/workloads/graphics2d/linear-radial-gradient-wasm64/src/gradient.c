#include "gradient.h"
#include <math.h>
#include <string.h>

static float clamp01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

static uint8_t clamp_u8(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return (uint8_t)(v + 0.5f);
}

void gradient_build_lut(GradientLUT *lut, const GradientStop *stops, size_t count) {
    if (count == 0) {
        memset(lut->rgba, 0, sizeof(lut->rgba));
        return;
    }

    for (int i = 0; i < 256; i++) {
        float t = (float)i / 255.0f;
        const GradientStop *s0 = &stops[0];
        const GradientStop *s1 = &stops[count - 1];
        float local_t = 0.0f;

        if (t <= stops[0].pos) {
            s0 = s1 = &stops[0];
            local_t = 0.0f;
        } else if (t >= stops[count - 1].pos) {
            s0 = s1 = &stops[count - 1];
            local_t = 0.0f;
        } else {
            for (size_t k = 0; k + 1 < count; k++) {
                if (t >= stops[k].pos && t <= stops[k + 1].pos) {
                    s0 = &stops[k];
                    s1 = &stops[k + 1];
                    float span = s1->pos - s0->pos;
                    local_t = (span > 1e-6f) ? ((t - s0->pos) / span) : 0.0f;
                    break;
                }
            }
        }

        /* Interpolate in premultiplied space */
        float a0 = (float)s0->a / 255.0f;
        float a1 = (float)s1->a / 255.0f;
        float pr0 = (float)s0->r * a0, pg0 = (float)s0->g * a0, pb0 = (float)s0->b * a0;
        float pr1 = (float)s1->r * a1, pg1 = (float)s1->g * a1, pb1 = (float)s1->b * a1;

        float pr = pr0 + (pr1 - pr0) * local_t;
        float pg = pg0 + (pg1 - pg0) * local_t;
        float pb = pb0 + (pb1 - pb0) * local_t;
        float pa = ((float)s0->a + ((float)s1->a - (float)s0->a) * local_t);

        lut->rgba[i * 4 + 0] = clamp_u8(pr);
        lut->rgba[i * 4 + 1] = clamp_u8(pg);
        lut->rgba[i * 4 + 2] = clamp_u8(pb);
        lut->rgba[i * 4 + 3] = clamp_u8(pa);
    }
}

void gradient_init_linear(GradientPaint *p, float x0, float y0, float x1, float y1, SpreadMode spread, const GradientLUT *lut) {
    p->kind = GRAD_LINEAR;
    p->spread = spread;
    p->lut = *lut;
    float dx = x1 - x0;
    float dy = y1 - y0;
    float len2 = dx * dx + dy * dy;
    p->params.linear.x0 = x0;
    p->params.linear.y0 = y0;
    p->params.linear.dx = dx;
    p->params.linear.dy = dy;
    p->params.linear.inv_len2 = (len2 > 1e-8f) ? (1.0f / len2) : 0.0f;
}

void gradient_init_radial2(GradientPaint *p, float x0, float y0, float r0, float x1, float y1, float r1, SpreadMode spread, const GradientLUT *lut) {
    p->kind = GRAD_RADIAL_2PT;
    p->spread = spread;
    p->lut = *lut;
    float dx = x1 - x0;
    float dy = y1 - y0;
    float dr = r1 - r0;
    p->params.radial.x0 = x0;
    p->params.radial.y0 = y0;
    p->params.radial.r0 = r0;
    p->params.radial.dx = dx;
    p->params.radial.dy = dy;
    p->params.radial.dr = dr;
    p->params.radial.a_coeff = dx * dx + dy * dy - dr * dr;
}

void gradient_init_conic(GradientPaint *p, float cx, float cy, float start_angle, float sweep_angle, SpreadMode spread, const GradientLUT *lut) {
    p->kind = GRAD_CONIC;
    p->spread = spread;
    p->lut = *lut;
    p->params.conic.cx = cx;
    p->params.conic.cy = cy;
    p->params.conic.start_angle = start_angle;
    p->params.conic.inv_sweep = (fabsf(sweep_angle) > 1e-6f) ? (1.0f / sweep_angle) : 0.0f;
}

static float apply_spread(float t, SpreadMode mode) {
    switch (mode) {
        case SPREAD_PAD:
            return clamp01(t);
        case SPREAD_REPEAT: {
            float f = t - floorf(t);
            return clamp01(f);
        }
        case SPREAD_REFLECT: {
            float m = t - 2.0f * floorf(t * 0.5f);
            if (m > 1.0f) m = 2.0f - m;
            return clamp01(m);
        }
    }
    return clamp01(t);
}

static int eval_gradient_t(const GradientPaint *p, float x, float y, float *out_t) {
    switch (p->kind) {
        case GRAD_LINEAR: {
            float vx = x - p->params.linear.x0;
            float vy = y - p->params.linear.y0;
            *out_t = (vx * p->params.linear.dx + vy * p->params.linear.dy) * p->params.linear.inv_len2;
            return 1;
        }
        case GRAD_RADIAL_2PT: {
            float px = x - p->params.radial.x0;
            float py = y - p->params.radial.y0;
            float b = px * p->params.radial.dx + py * p->params.radial.dy + p->params.radial.r0 * p->params.radial.dr;
            float c = px * px + py * py - p->params.radial.r0 * p->params.radial.r0;
            float a = p->params.radial.a_coeff;

            if (fabsf(a) < 1e-6f) {
                if (fabsf(b) < 1e-6f) return 0;
                float t = c / (2.0f * b);
                if (p->params.radial.r0 + t * p->params.radial.dr < 0.0f) return 0;
                *out_t = t;
                return 1;
            }

            float disc = b * b - a * c;
            if (disc < 0.0f) return 0;
            float sq = sqrtf(disc);
            float t1 = (b + sq) / a;
            float t2 = (b - sq) / a;
            float r1 = p->params.radial.r0 + t1 * p->params.radial.dr;
            float r2 = p->params.radial.r0 + t2 * p->params.radial.dr;

            if (a > 0.0f) {
                /* Larger root corresponds to expanding circle when dr >= 0 */
                if (r1 >= 0.0f && (t1 >= t2 || r2 < 0.0f)) { *out_t = t1; return 1; }
                if (r2 >= 0.0f) { *out_t = t2; return 1; }
            } else {
                float cand = (t1 > t2) ? t1 : t2;
                float rc = p->params.radial.r0 + cand * p->params.radial.dr;
                if (rc >= 0.0f) { *out_t = cand; return 1; }
                float alt = (t1 > t2) ? t2 : t1;
                if (p->params.radial.r0 + alt * p->params.radial.dr >= 0.0f) { *out_t = alt; return 1; }
            }
            return 0;
        }
        case GRAD_CONIC: {
            float ang = (float)atan2((double)(y - p->params.conic.cy), (double)(x - p->params.conic.cx));
            float rel = ang - p->params.conic.start_angle;
            /* Wrap into [0, 2*PI) */
            const float two_pi = 6.283185307179586f;
            rel = rel - two_pi * floorf(rel / two_pi);
            *out_t = rel * p->params.conic.inv_sweep;
            return 1;
        }
    }
    return 0;
}

static void blend_premul_cov(uint8_t *dst, const uint8_t *src, float cov) {
    uint32_t c = (uint32_t)(cov * 255.0f + 0.5f);
    if (c == 0) return;
    uint32_t sr = (src[0] * c + 127) / 255;
    uint32_t sg = (src[1] * c + 127) / 255;
    uint32_t sb = (src[2] * c + 127) / 255;
    uint32_t sa = (src[3] * c + 127) / 255;
    uint32_t inv_a = 255 - sa;
    dst[0] = (uint8_t)(sr + (dst[0] * inv_a + 127) / 255);
    dst[1] = (uint8_t)(sg + (dst[1] * inv_a + 127) / 255);
    dst[2] = (uint8_t)(sb + (dst[2] * inv_a + 127) / 255);
    dst[3] = (uint8_t)(sa + (dst[3] * inv_a + 127) / 255);
}

void gradient_fill_rect(Canvas *c, int rx, int ry, int rw, int rh, const GradientPaint *paint) {
    int x0 = rx < 0 ? 0 : rx;
    int y0 = ry < 0 ? 0 : ry;
    int x1 = (rx + rw > c->width) ? c->width : (rx + rw);
    int y1 = (ry + rh > c->height) ? c->height : (ry + rh);

    for (int y = y0; y < y1; y++) {
        float py = (float)y + 0.5f;
        for (int x = x0; x < x1; x++) {
            float px = (float)x + 0.5f;
            float t = 0.0f;
            if (!eval_gradient_t(paint, px, py, &t)) continue;
            float st = apply_spread(t, paint->spread);
            int idx = (int)(st * 255.0f + 0.5f);
            if (idx < 0) idx = 0;
            if (idx > 255) idx = 255;
            blend_premul_cov(&c->rgba[(y * c->width + x) * 4], &paint->lut.rgba[idx * 4], 1.0f);
        }
    }
}

void gradient_fill_rounded_rect(Canvas *c, int rx, int ry, int rw, int rh, float radius, const GradientPaint *paint) {
    int x0 = rx < 0 ? 0 : rx;
    int y0 = ry < 0 ? 0 : ry;
    int x1 = (rx + rw > c->width) ? c->width : (rx + rw);
    int y1 = (ry + rh > c->height) ? c->height : (ry + rh);

    float cx = (float)rx + (float)rw * 0.5f;
    float cy = (float)ry + (float)rh * 0.5f;
    float hx = (float)rw * 0.5f - radius;
    float hy = (float)rh * 0.5f - radius;

    for (int y = y0; y < y1; y++) {
        float py = (float)y + 0.5f;
        float dy = fabsf(py - cy) - hy;
        float qy = dy > 0.0f ? dy : 0.0f;
        for (int x = x0; x < x1; x++) {
            float px = (float)x + 0.5f;
            float dx = fabsf(px - cx) - hx;
            float qx = dx > 0.0f ? dx : 0.0f;
            float outside = sqrtf(qx * qx + qy * qy);
            float inside = (dx > dy ? dx : dy);
            if (inside > 0.0f) inside = 0.0f;
            float sdf = outside + inside - radius;
            float cov = clamp01(0.5f - sdf);
            if (cov <= 0.0f) continue;

            float t = 0.0f;
            if (!eval_gradient_t(paint, px, py, &t)) continue;
            float st = apply_spread(t, paint->spread);
            int idx = (int)(st * 255.0f + 0.5f);
            if (idx < 0) idx = 0;
            if (idx > 255) idx = 255;
            blend_premul_cov(&c->rgba[(y * c->width + x) * 4], &paint->lut.rgba[idx * 4], cov);
        }
    }
}
