#include "vello.h"
#include <string.h>

typedef struct {
    v128_t r[VELLO_WIDE_W];
    v128_t g[VELLO_WIDE_W];
    v128_t b[VELLO_WIDE_W];
    v128_t a[VELLO_WIDE_W];
} TileLayer;

static inline void eval_gradient_stops_4(
    const Paint *p,
    v128_t t,
    v128_t *out_r,
    v128_t *out_g,
    v128_t *out_b,
    v128_t *out_a
) {
    v128_t zero = wasm_f32x4_splat(0.0f);
    v128_t one  = wasm_f32x4_splat(1.0f);
    t = wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(t, one));

    const ColorStop *s0 = &p->stops[0];
    v128_t cr = wasm_f32x4_splat(s0->r);
    v128_t cg = wasm_f32x4_splat(s0->g);
    v128_t cb = wasm_f32x4_splat(s0->b);
    v128_t ca = wasm_f32x4_splat(s0->a);

    for (uint32_t i = 1u; i < p->stop_count; i++) {
        const ColorStop *prev = &p->stops[i - 1u];
        const ColorStop *curr = &p->stops[i];
        float denom = curr->offset - prev->offset;
        if (denom < 1e-6f) denom = 1e-6f;
        float inv_d = 1.0f / denom;

        v128_t u = wasm_f32x4_mul(wasm_f32x4_sub(t, wasm_f32x4_splat(prev->offset)), wasm_f32x4_splat(inv_d));
        u = wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(u, one));

        v128_t mask = wasm_f32x4_ge(t, wasm_f32x4_splat(prev->offset));
        v128_t nr = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(curr->r - prev->r), u, wasm_f32x4_splat(prev->r));
        v128_t ng = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(curr->g - prev->g), u, wasm_f32x4_splat(prev->g));
        v128_t nb = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(curr->b - prev->b), u, wasm_f32x4_splat(prev->b));
        v128_t na = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(curr->a - prev->a), u, wasm_f32x4_splat(prev->a));

        cr = wasm_i8x16_relaxed_laneselect(nr, cr, mask);
        cg = wasm_i8x16_relaxed_laneselect(ng, cg, mask);
        cb = wasm_i8x16_relaxed_laneselect(nb, cb, mask);
        ca = wasm_i8x16_relaxed_laneselect(na, ca, mask);
    }

    /* Premultiply */
    *out_r = wasm_f32x4_mul(cr, ca);
    *out_g = wasm_f32x4_mul(cg, ca);
    *out_b = wasm_f32x4_mul(cb, ca);
    *out_a = ca;
}

static inline void eval_paint_col(
    const Paint *p,
    float px,
    v128_t py,
    v128_t *sr,
    v128_t *sg,
    v128_t *sb,
    v128_t *sa
) {
    if (p->kind == PAINT_SOLID) {
        *sr = wasm_f32x4_splat(p->r);
        *sg = wasm_f32x4_splat(p->g);
        *sb = wasm_f32x4_splat(p->b);
        *sa = wasm_f32x4_splat(p->a);
        return;
    }

    if (p->kind == PAINT_LINEAR_GRAD) {
        float dx = p->p1.x - p->p0.x;
        float dy = p->p1.y - p->p0.y;
        float inv_len2 = 1.0f / (dx * dx + dy * dy + 1e-6f);
        float bx = (px - p->p0.x) * dx * inv_len2;
        v128_t t = wasm_f32x4_relaxed_madd(
            wasm_f32x4_sub(py, wasm_f32x4_splat(p->p0.y)),
            wasm_f32x4_splat(dy * inv_len2),
            wasm_f32x4_splat(bx)
        );
        eval_gradient_stops_4(p, t, sr, sg, sb, sa);
        return;
    }

    /* PAINT_RADIAL_GRAD */
    float dx = px - p->p0.x;
    v128_t dy = wasm_f32x4_sub(py, wasm_f32x4_splat(p->p0.y));
    v128_t dist2 = wasm_f32x4_relaxed_madd(dy, dy, wasm_f32x4_splat(dx * dx));
    v128_t dist = wasm_f32x4_sqrt(dist2);
    float dr = p->radius1 - p->radius0;
    if (dr < 1e-5f) dr = 1e-5f;
    v128_t t = wasm_f32x4_mul(wasm_f32x4_sub(dist, wasm_f32x4_splat(p->radius0)), wasm_f32x4_splat(1.0f / dr));
    eval_gradient_stops_4(p, t, sr, sg, sb, sa);
}

static inline void blend_src_over_col(
    TileLayer *dst,
    uint32_t col,
    v128_t sr, v128_t sg, v128_t sb, v128_t sa
) {
    v128_t inv_sa = wasm_f32x4_sub(wasm_f32x4_splat(1.0f), sa);
    dst->r[col] = wasm_f32x4_relaxed_madd(dst->r[col], inv_sa, sr);
    dst->g[col] = wasm_f32x4_relaxed_madd(dst->g[col], inv_sa, sg);
    dst->b[col] = wasm_f32x4_relaxed_madd(dst->b[col], inv_sa, sb);
    dst->a[col] = wasm_f32x4_relaxed_madd(dst->a[col], inv_sa, sa);
}

static void composite_layer(TileLayer *dst, const TileLayer *src, BlendMode mode, float layer_alpha) {
    v128_t vla = wasm_f32x4_splat(layer_alpha);
    v128_t one = wasm_f32x4_splat(1.0f);

    for (uint32_t c = 0; c < VELLO_WIDE_W; c++) {
        v128_t sr = wasm_f32x4_mul(src->r[c], vla);
        v128_t sg = wasm_f32x4_mul(src->g[c], vla);
        v128_t sb = wasm_f32x4_mul(src->b[c], vla);
        v128_t sa = wasm_f32x4_mul(src->a[c], vla);

        v128_t dr = dst->r[c];
        v128_t dg = dst->g[c];
        v128_t db = dst->b[c];
        v128_t da = dst->a[c];

        v128_t inv_sa = wasm_f32x4_sub(one, sa);
        v128_t inv_da = wasm_f32x4_sub(one, da);

        if (mode == BLEND_SRC_OVER) {
            dst->r[c] = wasm_f32x4_relaxed_madd(dr, inv_sa, sr);
            dst->g[c] = wasm_f32x4_relaxed_madd(dg, inv_sa, sg);
            dst->b[c] = wasm_f32x4_relaxed_madd(db, inv_sa, sb);
            dst->a[c] = wasm_f32x4_relaxed_madd(da, inv_sa, sa);
        } else if (mode == BLEND_MULTIPLY) {
            /* Premultiplied W3C Multiply: sr*dr + sr*(1-da) + dr*(1-sa) */
            dst->r[c] = wasm_f32x4_relaxed_madd(sr, dr, wasm_f32x4_relaxed_madd(sr, inv_da, wasm_f32x4_mul(dr, inv_sa)));
            dst->g[c] = wasm_f32x4_relaxed_madd(sg, dg, wasm_f32x4_relaxed_madd(sg, inv_da, wasm_f32x4_mul(dg, inv_sa)));
            dst->b[c] = wasm_f32x4_relaxed_madd(sb, db, wasm_f32x4_relaxed_madd(sb, inv_da, wasm_f32x4_mul(db, inv_sa)));
            dst->a[c] = wasm_f32x4_relaxed_madd(da, inv_sa, sa);
        } else if (mode == BLEND_SCREEN) {
            /* Premultiplied W3C Screen: sr + dr - sr*dr */
            dst->r[c] = wasm_f32x4_relaxed_nmadd(sr, dr, wasm_f32x4_add(sr, dr));
            dst->g[c] = wasm_f32x4_relaxed_nmadd(sg, dg, wasm_f32x4_add(sg, dg));
            dst->b[c] = wasm_f32x4_relaxed_nmadd(sb, db, wasm_f32x4_add(sb, db));
            dst->a[c] = wasm_f32x4_relaxed_madd(da, inv_sa, sa);
        } else {
            /* BLEND_PLUS (linear dodge / additive clamped) */
            dst->r[c] = wasm_f32x4_relaxed_min(one, wasm_f32x4_add(sr, dr));
            dst->g[c] = wasm_f32x4_relaxed_min(one, wasm_f32x4_add(sg, dg));
            dst->b[c] = wasm_f32x4_relaxed_min(one, wasm_f32x4_add(sb, db));
            dst->a[c] = wasm_f32x4_relaxed_min(one, wasm_f32x4_add(sa, da));
        }
    }
}

void vello_fine_render(const CoarseCtx *ctx, const Scene *scene, uint8_t *rgba_out) {
    TileLayer *stack = (TileLayer *)glorp_malloc((VELLO_MAX_LAYERS + 1u) * sizeof(TileLayer));
    const v128_t inv255 = wasm_f32x4_splat(1.0f / 255.0f);
    const v128_t c255   = wasm_f32x4_splat(255.0f);
    const v128_t half   = wasm_f32x4_splat(0.5f);
    const v128_t zero   = wasm_f32x4_splat(0.0f);

    for (uint32_t wy = 0; wy < VELLO_WIDES_Y; wy++) {
        float y_base = (float)(wy * VELLO_WIDE_H) + 0.5f;
        v128_t py = wasm_f32x4_make(y_base, y_base + 1.0f, y_base + 2.0f, y_base + 3.0f);

        for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
            const WideTile *wt = &ctx->tiles[wy][wx];
            uint32_t sp = 0u;
            TileLayer *cur = &stack[0];

            v128_t br = wasm_f32x4_splat(wt->bg_r);
            v128_t bg = wasm_f32x4_splat(wt->bg_g);
            v128_t bb = wasm_f32x4_splat(wt->bg_b);
            v128_t ba = wasm_f32x4_splat(wt->bg_a);
            for (uint32_t c = 0; c < VELLO_WIDE_W; c++) {
                cur->r[c] = br;
                cur->g[c] = bg;
                cur->b[c] = bb;
                cur->a[c] = ba;
            }

            float tile_x0 = (float)(wx * VELLO_WIDE_W) + 0.5f;

            for (uint32_t ci = 0; ci < wt->len; ci++) {
                const WideCmd *cmd = &wt->cmds[ci];
                if (cmd->kind == WCMD_PUSH_LAYER) {
                    if (sp < VELLO_MAX_LAYERS) {
                        sp++;
                        cur = &stack[sp];
                        memset(cur, 0, sizeof(TileLayer));
                    }
                } else if (cmd->kind == WCMD_POP_LAYER) {
                    if (sp > 0u) {
                        TileLayer *src_layer = &stack[sp];
                        sp--;
                        cur = &stack[sp];
                        composite_layer(cur, src_layer, (BlendMode)cmd->blend_mode, cmd->layer_alpha);
                    }
                } else if (cmd->kind == WCMD_FILL) {
                    const Paint *p = &scene->paints[cmd->paint_idx];
                    if (p->kind == PAINT_SOLID) {
                        v128_t sr = wasm_f32x4_splat(p->r);
                        v128_t sg = wasm_f32x4_splat(p->g);
                        v128_t sb = wasm_f32x4_splat(p->b);
                        v128_t sa = wasm_f32x4_splat(p->a);
                        if (p->opaque) {
                            for (uint32_t c = cmd->x0; c < cmd->x1; c++) {
                                cur->r[c] = sr;
                                cur->g[c] = sg;
                                cur->b[c] = sb;
                                cur->a[c] = sa;
                            }
                        } else {
                            for (uint32_t c = cmd->x0; c < cmd->x1; c++) {
                                blend_src_over_col(cur, c, sr, sg, sb, sa);
                            }
                        }
                    } else {
                        for (uint32_t c = cmd->x0; c < cmd->x1; c++) {
                            v128_t sr, sg, sb, sa;
                            eval_paint_col(p, tile_x0 + (float)c, py, &sr, &sg, &sb, &sa);
                            blend_src_over_col(cur, c, sr, sg, sb, sa);
                        }
                    }
                } else if (cmd->kind == WCMD_STRIP) {
                    const Paint *p = &scene->paints[cmd->paint_idx];
                    const uint8_t *ap = &ctx->alpha_pool[cmd->alpha_offset];
                    for (uint32_t c = cmd->x0; c < cmd->x1; c++) {
                        uint32_t idx4 = (c - cmd->x0) * 4u;
                        v128_t cov = wasm_f32x4_mul(
                            wasm_f32x4_make((float)ap[idx4 + 0u], (float)ap[idx4 + 1u],
                                            (float)ap[idx4 + 2u], (float)ap[idx4 + 3u]),
                            inv255
                        );
                        v128_t sr, sg, sb, sa;
                        eval_paint_col(p, tile_x0 + (float)c, py, &sr, &sg, &sb, &sa);
                        sr = wasm_f32x4_mul(sr, cov);
                        sg = wasm_f32x4_mul(sg, cov);
                        sb = wasm_f32x4_mul(sb, cov);
                        sa = wasm_f32x4_mul(sa, cov);
                        blend_src_over_col(cur, c, sr, sg, sb, sa);
                    }
                }
            }

            /* Pack final wide-tile pixels to RGBA8 framebuffer using Relaxed SIMD */
            uint32_t x_off = wx * VELLO_WIDE_W;
            uint32_t y_off = wy * VELLO_WIDE_H;
            for (uint32_t c = 0; c < VELLO_WIDE_W; c++) {
                v128_t rr = wasm_i32x4_relaxed_trunc_f32x4(
                    wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(c255, wasm_f32x4_relaxed_madd(cur->r[c], c255, half))));
                v128_t gg = wasm_i32x4_relaxed_trunc_f32x4(
                    wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(c255, wasm_f32x4_relaxed_madd(cur->g[c], c255, half))));
                v128_t bb = wasm_i32x4_relaxed_trunc_f32x4(
                    wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(c255, wasm_f32x4_relaxed_madd(cur->b[c], c255, half))));
                v128_t aa = wasm_i32x4_relaxed_trunc_f32x4(
                    wasm_f32x4_relaxed_max(zero, wasm_f32x4_relaxed_min(c255, wasm_f32x4_relaxed_madd(cur->a[c], c255, half))));

                uint32_t r0 = (uint32_t)wasm_i32x4_extract_lane(rr, 0);
                uint32_t r1 = (uint32_t)wasm_i32x4_extract_lane(rr, 1);
                uint32_t r2 = (uint32_t)wasm_i32x4_extract_lane(rr, 2);
                uint32_t r3 = (uint32_t)wasm_i32x4_extract_lane(rr, 3);

                uint32_t g0 = (uint32_t)wasm_i32x4_extract_lane(gg, 0);
                uint32_t g1 = (uint32_t)wasm_i32x4_extract_lane(gg, 1);
                uint32_t g2 = (uint32_t)wasm_i32x4_extract_lane(gg, 2);
                uint32_t g3 = (uint32_t)wasm_i32x4_extract_lane(gg, 3);

                uint32_t b0 = (uint32_t)wasm_i32x4_extract_lane(bb, 0);
                uint32_t b1 = (uint32_t)wasm_i32x4_extract_lane(bb, 1);
                uint32_t b2 = (uint32_t)wasm_i32x4_extract_lane(bb, 2);
                uint32_t b3 = (uint32_t)wasm_i32x4_extract_lane(bb, 3);

                uint32_t a0 = (uint32_t)wasm_i32x4_extract_lane(aa, 0);
                uint32_t a1 = (uint32_t)wasm_i32x4_extract_lane(aa, 1);
                uint32_t a2 = (uint32_t)wasm_i32x4_extract_lane(aa, 2);
                uint32_t a3 = (uint32_t)wasm_i32x4_extract_lane(aa, 3);

                uint32_t px = x_off + c;
                uint8_t *p0 = &rgba_out[((y_off + 0u) * VELLO_WIDTH + px) * 4u];
                uint8_t *p1 = &rgba_out[((y_off + 1u) * VELLO_WIDTH + px) * 4u];
                uint8_t *p2 = &rgba_out[((y_off + 2u) * VELLO_WIDTH + px) * 4u];
                uint8_t *p3 = &rgba_out[((y_off + 3u) * VELLO_WIDTH + px) * 4u];

                p0[0] = (uint8_t)r0; p0[1] = (uint8_t)g0; p0[2] = (uint8_t)b0; p0[3] = (uint8_t)a0;
                p1[0] = (uint8_t)r1; p1[1] = (uint8_t)g1; p1[2] = (uint8_t)b1; p1[3] = (uint8_t)a1;
                p2[0] = (uint8_t)r2; p2[1] = (uint8_t)g2; p2[2] = (uint8_t)b2; p2[3] = (uint8_t)a2;
                p3[0] = (uint8_t)r3; p3[1] = (uint8_t)g3; p3[2] = (uint8_t)b3; p3[3] = (uint8_t)a3;
            }
        }
    }

    glorp_free(stack);
}
