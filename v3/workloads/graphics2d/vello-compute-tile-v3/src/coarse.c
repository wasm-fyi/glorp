#include "vello.h"
#include <string.h>

void coarse_init(CoarseCtx *ctx, float bg_r, float bg_g, float bg_b, float bg_a) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->alpha_cap = 16384u;
    ctx->alpha_len = 0u;
    ctx->alpha_pool = (uint8_t *)glorp_malloc(ctx->alpha_cap);

    for (uint32_t wy = 0; wy < VELLO_WIDES_Y; wy++) {
        for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
            WideTile *wt = &ctx->tiles[wy][wx];
            wt->cap = 16u;
            wt->len = 0u;
            wt->cmds = (WideCmd *)glorp_malloc(wt->cap * sizeof(WideCmd));
            wt->bg_r = bg_r;
            wt->bg_g = bg_g;
            wt->bg_b = bg_b;
            wt->bg_a = bg_a;
        }
    }
}

static uint32_t coarse_copy_alphas(CoarseCtx *ctx, const uint8_t *src, uint32_t bytes) {
    while (ctx->alpha_len + bytes > ctx->alpha_cap) {
        ctx->alpha_cap *= 2u;
        ctx->alpha_pool = (uint8_t *)glorp_realloc(ctx->alpha_pool, ctx->alpha_cap);
    }
    uint32_t off = ctx->alpha_len;
    memcpy(&ctx->alpha_pool[off], src, bytes);
    ctx->alpha_len += bytes;
    return off;
}

static void widetile_push(CoarseCtx *ctx, WideTile *wt, WideCmd cmd) {
    if (wt->len >= wt->cap) {
        wt->cap *= 2u;
        wt->cmds = (WideCmd *)glorp_realloc(wt->cmds, wt->cap * sizeof(WideCmd));
    }
    wt->cmds[wt->len++] = cmd;
    ctx->total_wide_cmds++;
}

static void emit_fill_span(
    CoarseCtx *ctx,
    uint32_t wy,
    uint32_t x0,
    uint32_t x1,
    uint32_t paint_idx,
    const Paint *paint,
    uint32_t layer_depth
) {
    if (x1 <= x0 || wy >= VELLO_WIDES_Y) return;
    for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
        uint32_t tile_x0 = wx * VELLO_WIDE_W;
        uint32_t tile_x1 = tile_x0 + VELLO_WIDE_W;
        uint32_t cx0 = (x0 > tile_x0) ? x0 : tile_x0;
        uint32_t cx1 = (x1 < tile_x1) ? x1 : tile_x1;
        if (cx1 <= cx0) continue;

        uint32_t lx0 = cx0 - tile_x0;
        uint32_t lx1 = cx1 - tile_x0;
        WideTile *wt = &ctx->tiles[wy][wx];

        /* Branch-hinted fast classifier: returns 2 if full-tile opaque occlusion reset applies */
        uint32_t cls = vello_classify_wide_cmd(paint->opaque, lx0, lx1, VELLO_WIDE_W, layer_depth);
        if (cls == 2u) {
            ctx->culled_cmds += wt->len;
            wt->len = 0u;
            if (paint->kind == PAINT_SOLID) {
                wt->bg_r = paint->r;
                wt->bg_g = paint->g;
                wt->bg_b = paint->b;
                wt->bg_a = paint->a;
                continue;
            }
        }

        WideCmd cmd;
        cmd.kind = WCMD_FILL;
        cmd.blend_mode = 0u;
        cmd.x0 = (uint16_t)lx0;
        cmd.x1 = (uint16_t)lx1;
        cmd.paint_idx = paint_idx;
        cmd.alpha_offset = 0u;
        cmd.layer_alpha = 1.0f;
        widetile_push(ctx, wt, cmd);
    }
}

static void emit_strip_span(
    CoarseCtx *ctx,
    uint32_t wy,
    uint32_t x0,
    uint32_t col_len,
    const uint8_t *alphas,
    uint32_t paint_idx
) {
    if (col_len == 0u || wy >= VELLO_WIDES_Y) return;
    uint32_t x1 = x0 + col_len;

    for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
        uint32_t tile_x0 = wx * VELLO_WIDE_W;
        uint32_t tile_x1 = tile_x0 + VELLO_WIDE_W;
        uint32_t cx0 = (x0 > tile_x0) ? x0 : tile_x0;
        uint32_t cx1 = (x1 < tile_x1) ? x1 : tile_x1;
        if (cx1 <= cx0) continue;

        uint32_t sub_cols = cx1 - cx0;
        const uint8_t *sub_alpha = alphas + (cx0 - x0) * 4u;

        /* Branch-hinted alpha visibility check (culls empty strips, promotes full-opaque strips) */
        uint32_t vis = vello_strip_visible_mask(sub_alpha, sub_cols);
        if (vis == 0u) {
            ctx->culled_cmds++;
            continue;
        }

        WideTile *wt = &ctx->tiles[wy][wx];
        if (vis == 2u) {
            /* Fully opaque coverage across entire strip: promote to fast WCMD_FILL */
            WideCmd cmd;
            cmd.kind = WCMD_FILL;
            cmd.blend_mode = 0u;
            cmd.x0 = (uint16_t)(cx0 - tile_x0);
            cmd.x1 = (uint16_t)(cx1 - tile_x0);
            cmd.paint_idx = paint_idx;
            cmd.alpha_offset = 0u;
            cmd.layer_alpha = 1.0f;
            widetile_push(ctx, wt, cmd);
            continue;
        }

        uint32_t pool_off = coarse_copy_alphas(ctx, sub_alpha, sub_cols * 4u);
        WideCmd cmd;
        cmd.kind = WCMD_STRIP;
        cmd.blend_mode = 0u;
        cmd.x0 = (uint16_t)(cx0 - tile_x0);
        cmd.x1 = (uint16_t)(cx1 - tile_x0);
        cmd.paint_idx = paint_idx;
        cmd.alpha_offset = pool_off;
        cmd.layer_alpha = 1.0f;
        widetile_push(ctx, wt, cmd);
    }
}

void coarse_emit_scene(CoarseCtx *ctx, const Scene *scene) {
    LineBuf lb;
    StripBuf sb;
    linebuf_init(&lb);
    stripbuf_init(&sb);

    uint32_t layer_depth = 0u;
    BlendMode layer_modes[VELLO_MAX_LAYERS];
    float layer_alphas[VELLO_MAX_LAYERS];

    for (uint32_t i = 0; i < scene->op_len; i++) {
        const SceneOp *op = &scene->ops[i];
        if (op->kind == SCENE_PUSH_LAYER) {
            if (layer_depth < VELLO_MAX_LAYERS) {
                layer_modes[layer_depth] = (BlendMode)op->blend_mode;
                layer_alphas[layer_depth] = op->layer_alpha;
                layer_depth++;
            }
            WideCmd cmd;
            cmd.kind = WCMD_PUSH_LAYER;
            cmd.blend_mode = op->blend_mode;
            cmd.x0 = 0u;
            cmd.x1 = (uint16_t)VELLO_WIDE_W;
            cmd.paint_idx = 0u;
            cmd.alpha_offset = 0u;
            cmd.layer_alpha = op->layer_alpha;
            for (uint32_t wy = 0; wy < VELLO_WIDES_Y; wy++) {
                for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
                    widetile_push(ctx, &ctx->tiles[wy][wx], cmd);
                }
            }
            continue;
        }

        if (op->kind == SCENE_POP_LAYER) {
            BlendMode bm = BLEND_SRC_OVER;
            float la = 1.0f;
            if (layer_depth > 0u) {
                layer_depth--;
                bm = layer_modes[layer_depth];
                la = layer_alphas[layer_depth];
            }
            WideCmd cmd;
            cmd.kind = WCMD_POP_LAYER;
            cmd.blend_mode = (uint8_t)bm;
            cmd.x0 = 0u;
            cmd.x1 = (uint16_t)VELLO_WIDE_W;
            cmd.paint_idx = 0u;
            cmd.alpha_offset = 0u;
            cmd.layer_alpha = la;
            for (uint32_t wy = 0; wy < VELLO_WIDES_Y; wy++) {
                for (uint32_t wx = 0; wx < VELLO_WIDES_X; wx++) {
                    widetile_push(ctx, &ctx->tiles[wy][wx], cmd);
                }
            }
            continue;
        }

        /* Flatten fill or stroke */
        if (op->kind == SCENE_FILL) {
            vello_flatten_fill(&scene->cmds[op->cmd_start], op->cmd_count, op->xform, &lb);
        } else {
            vello_flatten_stroke(&scene->cmds[op->cmd_start], op->cmd_count, op->xform, op->stroke, &lb);
        }
        ctx->total_segs += lb.len;

        /* Tile binning & sparse strip extraction */
        uint32_t nstrips = vello_render_strips(&lb, (FillRule)op->fill_rule, &sb, &ctx->total_crossings);
        ctx->total_strips += nstrips;

        const Paint *paint = &scene->paints[op->paint_idx];
        for (uint32_t s = 0; s < nstrips; s++) {
            const Strip *st = &sb.strips[s];
            if (st->fill_gap) {
                emit_fill_span(ctx, st->y, st->gap_x0, st->gap_x1, op->paint_idx, paint, layer_depth);
            }
            if (st->col_len > 0u) {
                emit_strip_span(ctx, st->y, st->x, st->col_len, &sb.alphas[st->col_offset], op->paint_idx);
            }
        }
    }

    glorp_free(lb.segs);
    glorp_free(sb.strips);
    glorp_free(sb.alphas);
}
