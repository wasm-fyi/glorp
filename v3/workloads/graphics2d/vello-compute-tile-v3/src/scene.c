#include "vello.h"
#include <math.h>
#include <string.h>

Affine2D affine_rotate(float rad) {
    float cs = cosf(rad);
    float sn = sinf(rad);
    Affine2D m = {cs, sn, -sn, cs, 0.0f, 0.0f};
    return m;
}

Affine2D affine_mul(Affine2D l, Affine2D r) {
    Affine2D m;
    m.a  = l.a * r.a  + l.c * r.b;
    m.b  = l.b * r.a  + l.d * r.b;
    m.c  = l.a * r.c  + l.c * r.d;
    m.d  = l.b * r.c  + l.d * r.d;
    m.tx = l.a * r.tx + l.c * r.ty + l.tx;
    m.ty = l.b * r.tx + l.d * r.ty + l.ty;
    return m;
}

void scene_init(Scene *s) {
    s->cmd_cap = 2048;
    s->cmd_len = 0;
    s->cmds = (PathCmd *)glorp_malloc(s->cmd_cap * sizeof(PathCmd));

    s->paint_cap = 64;
    s->paint_len = 0;
    s->paints = (Paint *)glorp_malloc(s->paint_cap * sizeof(Paint));

    s->op_cap = 128;
    s->op_len = 0;
    s->ops = (SceneOp *)glorp_malloc(s->op_cap * sizeof(SceneOp));
}

static void scene_push_cmd(Scene *s, PathCmd c) {
    if (s->cmd_len >= s->cmd_cap) {
        s->cmd_cap *= 2u;
        s->cmds = (PathCmd *)glorp_realloc(s->cmds, s->cmd_cap * sizeof(PathCmd));
    }
    s->cmds[s->cmd_len++] = c;
}

static void path_move(Scene *s, float x, float y) {
    PathCmd c;
    c.tag = CMD_MOVE;
    c.p1 = (Vec2){x, y};
    c.p2 = (Vec2){0, 0};
    c.p3 = (Vec2){0, 0};
    scene_push_cmd(s, c);
}

static void path_line(Scene *s, float x, float y) {
    PathCmd c;
    c.tag = CMD_LINE;
    c.p1 = (Vec2){x, y};
    c.p2 = (Vec2){0, 0};
    c.p3 = (Vec2){0, 0};
    scene_push_cmd(s, c);
}

static void path_quad(Scene *s, float cx, float cy, float x, float y) {
    PathCmd c;
    c.tag = CMD_QUAD;
    c.p1 = (Vec2){cx, cy};
    c.p2 = (Vec2){x, y};
    c.p3 = (Vec2){0, 0};
    scene_push_cmd(s, c);
}

static void path_cubic(Scene *s, float c1x, float c1y, float c2x, float c2y, float x, float y) {
    PathCmd c;
    c.tag = CMD_CUBIC;
    c.p1 = (Vec2){c1x, c1y};
    c.p2 = (Vec2){c2x, c2y};
    c.p3 = (Vec2){x, y};
    scene_push_cmd(s, c);
}

static void path_close(Scene *s) {
    PathCmd c;
    c.tag = CMD_CLOSE;
    c.p1 = (Vec2){0, 0};
    c.p2 = (Vec2){0, 0};
    c.p3 = (Vec2){0, 0};
    scene_push_cmd(s, c);
}

static void append_circle_cubic(Scene *s, float cx, float cy, float r, bool ccw) {
    const float k = 0.5522847498f * r;
    if (!ccw) {
        path_move(s, cx + r, cy);
        path_cubic(s, cx + r, cy + k, cx + k, cy + r, cx, cy + r);
        path_cubic(s, cx - k, cy + r, cx - r, cy + k, cx - r, cy);
        path_cubic(s, cx - r, cy - k, cx - k, cy - r, cx, cy - r);
        path_cubic(s, cx + k, cy - r, cx + r, cy - k, cx + r, cy);
        path_close(s);
    } else {
        path_move(s, cx + r, cy);
        path_cubic(s, cx + r, cy - k, cx + k, cy - r, cx, cy - r);
        path_cubic(s, cx - k, cy - r, cx - r, cy - k, cx - r, cy);
        path_cubic(s, cx - r, cy + k, cx - k, cy + r, cx, cy + r);
        path_cubic(s, cx + k, cy + r, cx + r, cy + k, cx + r, cy);
        path_close(s);
    }
}

static void append_rounded_rect(Scene *s, float x, float y, float w, float h, float rad) {
    float k = 0.5522847498f * rad;
    path_move(s, x + rad, y);
    path_line(s, x + w - rad, y);
    path_cubic(s, x + w - rad + k, y, x + w, y + rad - k, x + w, y + rad);
    path_line(s, x + w, y + h - rad);
    path_cubic(s, x + w, y + h - rad + k, x + w - rad + k, y + h, x + w - rad, y + h);
    path_line(s, x + rad, y + h);
    path_cubic(s, x + rad - k, y + h, x, y + h - rad + k, x, y + h - rad);
    path_line(s, x, y + rad);
    path_cubic(s, x, y + rad - k, x + rad - k, y, x + rad, y);
    path_close(s);
}

static void append_star_gear(Scene *s, float cx, float cy, float r_outer, float r_inner, uint32_t spikes, float phase) {
    const float pi = 3.14159265358979323846f;
    uint32_t total = spikes * 2u;
    for (uint32_t i = 0; i < total; i++) {
        float ang = phase + (2.0f * pi * (float)i) / (float)total;
        float r = (i & 1u) ? r_inner : r_outer;
        float px = cx + r * cosf(ang);
        float py = cy + r * sinf(ang);
        if (i == 0) {
            path_move(s, px, py);
        } else {
            float prev_ang = phase + (2.0f * pi * (float)(i - 1u)) / (float)total;
            float mid_ang = 0.5f * (ang + prev_ang);
            float mid_r = 0.52f * (r_outer + r_inner);
            path_quad(s, cx + mid_r * cosf(mid_ang), cy + mid_r * sinf(mid_ang), px, py);
        }
    }
    path_close(s);
}

static void append_bezier_ribbon(Scene *s, float y_base, float amp, float thickness, float phase) {
    path_move(s, -12.0f, y_base - thickness);
    path_cubic(s,
        68.0f,  y_base - amp * sinf(phase) - thickness,
        188.0f, y_base + amp * cosf(phase) - thickness,
        268.0f, y_base - thickness);
    path_line(s, 268.0f, y_base + thickness);
    path_cubic(s,
        188.0f, y_base + amp * cosf(phase) + thickness,
        68.0f,  y_base - amp * sinf(phase) + thickness,
        -12.0f, y_base + thickness);
    path_close(s);
}

static uint32_t scene_push_paint(Scene *s, Paint p) {
    if (s->paint_len >= s->paint_cap) {
        s->paint_cap *= 2u;
        s->paints = (Paint *)glorp_realloc(s->paints, s->paint_cap * sizeof(Paint));
    }
    uint32_t idx = s->paint_len++;
    s->paints[idx] = p;
    return idx;
}

uint32_t scene_add_paint_solid(Scene *s, float r, float g, float b, float a) {
    Paint p;
    memset(&p, 0, sizeof(p));
    p.kind = PAINT_SOLID;
    p.opaque = (a >= 0.999f) ? 1u : 0u;
    p.r = r * a;
    p.g = g * a;
    p.b = b * a;
    p.a = a;
    return scene_push_paint(s, p);
}

uint32_t scene_add_paint_linear(Scene *s, Vec2 p0, Vec2 p1, const ColorStop *stops, uint32_t nstops) {
    Paint p;
    memset(&p, 0, sizeof(p));
    p.kind = PAINT_LINEAR_GRAD;
    if (nstops > VELLO_MAX_STOPS) nstops = VELLO_MAX_STOPS;
    p.stop_count = (uint8_t)nstops;
    p.p0 = p0;
    p.p1 = p1;
    p.opaque = 1u;
    for (uint32_t i = 0; i < nstops; i++) {
        p.stops[i] = stops[i];
        if (stops[i].a < 0.999f) p.opaque = 0u;
    }
    return scene_push_paint(s, p);
}

uint32_t scene_add_paint_radial(Scene *s, Vec2 c0, float r0, Vec2 c1, float r1, const ColorStop *stops, uint32_t nstops) {
    Paint p;
    memset(&p, 0, sizeof(p));
    p.kind = PAINT_RADIAL_GRAD;
    if (nstops > VELLO_MAX_STOPS) nstops = VELLO_MAX_STOPS;
    p.stop_count = (uint8_t)nstops;
    p.p0 = c0;
    p.p1 = c1;
    p.radius0 = r0;
    p.radius1 = r1;
    p.opaque = 1u;
    for (uint32_t i = 0; i < nstops; i++) {
        p.stops[i] = stops[i];
        if (stops[i].a < 0.999f) p.opaque = 0u;
    }
    return scene_push_paint(s, p);
}

static void scene_push_op(Scene *s, SceneOp op) {
    if (s->op_len >= s->op_cap) {
        s->op_cap *= 2u;
        s->ops = (SceneOp *)glorp_realloc(s->ops, s->op_cap * sizeof(SceneOp));
    }
    s->ops[s->op_len++] = op;
}

static void add_fill(Scene *s, uint32_t start, uint32_t count, FillRule rule, uint32_t paint_idx, Affine2D xf) {
    SceneOp op;
    memset(&op, 0, sizeof(op));
    op.kind = SCENE_FILL;
    op.fill_rule = (uint8_t)rule;
    op.cmd_start = start;
    op.cmd_count = count;
    op.paint_idx = paint_idx;
    op.xform = xf;
    scene_push_op(s, op);
}

static void add_stroke(Scene *s, uint32_t start, uint32_t count, StrokeStyle st, uint32_t paint_idx, Affine2D xf) {
    SceneOp op;
    memset(&op, 0, sizeof(op));
    op.kind = SCENE_STROKE;
    op.fill_rule = FILL_NONZERO;
    op.cmd_start = start;
    op.cmd_count = count;
    op.paint_idx = paint_idx;
    op.xform = xf;
    op.stroke = st;
    scene_push_op(s, op);
}

static void add_push_layer(Scene *s, BlendMode mode, float alpha) {
    SceneOp op;
    memset(&op, 0, sizeof(op));
    op.kind = SCENE_PUSH_LAYER;
    op.blend_mode = (uint8_t)mode;
    op.layer_alpha = alpha;
    scene_push_op(s, op);
}

static void add_pop_layer(Scene *s) {
    SceneOp op;
    memset(&op, 0, sizeof(op));
    op.kind = SCENE_POP_LAYER;
    scene_push_op(s, op);
}

void scene_build_frame(Scene *s, uint32_t frame_idx) {
    s->cmd_len = 0;
    s->paint_len = 0;
    s->op_len = 0;

    float t = (float)frame_idx * 0.42f;

    /* Paints */
    ColorStop sky_stops[3] = {
        {0.0f, 0.06f, 0.10f, 0.22f, 1.0f},
        {0.55f, 0.14f, 0.28f, 0.46f, 1.0f},
        {1.0f, 0.92f, 0.56f, 0.32f, 1.0f}
    };
    uint32_t p_sky = scene_add_paint_linear(s, (Vec2){0.0f, 0.0f}, (Vec2){256.0f, 256.0f}, sky_stops, 3);

    ColorStop sun_stops[4] = {
        {0.0f, 1.00f, 0.97f, 0.78f, 0.95f},
        {0.35f, 0.99f, 0.68f, 0.22f, 0.85f},
        {0.75f, 0.88f, 0.24f, 0.34f, 0.55f},
        {1.0f, 0.20f, 0.08f, 0.32f, 0.0f}
    };
    uint32_t p_sun = scene_add_paint_radial(
        s,
        (Vec2){128.0f + 18.0f * cosf(t), 112.0f + 14.0f * sinf(t)}, 6.0f,
        (Vec2){128.0f, 128.0f}, 115.0f,
        sun_stops, 4);

    ColorStop ribbon_stops[3] = {
        {0.0f, 0.12f, 0.85f, 0.78f, 0.72f},
        {0.5f, 0.36f, 0.44f, 0.98f, 0.78f},
        {1.0f, 0.96f, 0.28f, 0.66f, 0.70f}
    };
    uint32_t p_ribbon = scene_add_paint_linear(s, (Vec2){0.0f, 40.0f}, (Vec2){256.0f, 210.0f}, ribbon_stops, 3);

    uint32_t p_gold     = scene_add_paint_solid(s, 0.98f, 0.82f, 0.28f, 0.88f);
    uint32_t p_emerald  = scene_add_paint_solid(s, 0.16f, 0.78f, 0.52f, 0.68f);
    uint32_t p_coral    = scene_add_paint_solid(s, 0.96f, 0.35f, 0.32f, 0.76f);
    uint32_t p_navy     = scene_add_paint_solid(s, 0.09f, 0.14f, 0.28f, 1.00f);
    uint32_t p_cream    = scene_add_paint_solid(s, 0.98f, 0.96f, 0.90f, 0.92f);
    uint32_t p_violet   = scene_add_paint_solid(s, 0.64f, 0.26f, 0.94f, 0.62f);

    /* 1. Full opaque background panel (tests coarse occlusion fast path) */
    uint32_t c0 = s->cmd_len;
    append_rounded_rect(s, 0.0f, 0.0f, 256.0f, 256.0f, 0.0f);
    add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, p_sky, affine_identity());

    /* 2. Radial glow orb */
    c0 = s->cmd_len;
    append_circle_cubic(s, 128.0f, 128.0f, 114.0f, false);
    add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, p_sun, affine_identity());

    /* 3. Opaque card inset with rounded corners */
    c0 = s->cmd_len;
    append_rounded_rect(s, 18.0f, 18.0f, 220.0f, 220.0f, 26.0f);
    add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, p_navy,
             affine_mul(affine_translate(128.0f, 128.0f),
             affine_mul(affine_rotate(0.05f * sinf(t)), affine_translate(-128.0f, -128.0f))));

    /* 4. Layer 1 (Screen blend): Three overlapping cubic Bezier ribbons */
    add_push_layer(s, BLEND_SCREEN, 0.90f);
    for (uint32_t r = 0; r < 3u; r++) {
        c0 = s->cmd_len;
        append_bezier_ribbon(s, 72.0f + 56.0f * (float)r, 38.0f + 8.0f * (float)r, 14.0f, t + 1.1f * (float)r);
        add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, (r == 1u) ? p_ribbon : ((r == 0u) ? p_emerald : p_coral), affine_identity());
    }
    add_pop_layer(s);

    /* 5. Compound Even-Odd star-gear with concentric holes */
    c0 = s->cmd_len;
    append_star_gear(s, 128.0f, 128.0f, 88.0f, 54.0f, 11u, t * 0.6f);
    append_circle_cubic(s, 128.0f, 128.0f, 42.0f, false);
    append_circle_cubic(s, 128.0f, 128.0f, 22.0f, false);
    add_fill(s, c0, s->cmd_len - c0, FILL_EVENODD, p_gold, affine_identity());

    /* 6. Layer 2 (Multiply blend): Nested geometric glyphs / Bezier petals */
    add_push_layer(s, BLEND_MULTIPLY, 0.85f);
    for (uint32_t k = 0; k < 6u; k++) {
        float ang = t * 0.4f + (float)k * (3.14159265f / 3.0f);
        Affine2D xf = affine_mul(affine_translate(128.0f, 128.0f),
                      affine_mul(affine_rotate(ang), affine_translate(-128.0f, -128.0f)));
        c0 = s->cmd_len;
        path_move(s, 128.0f, 128.0f);
        path_cubic(s, 152.0f, 76.0f, 196.0f, 82.0f, 192.0f, 128.0f);
        path_cubic(s, 196.0f, 174.0f, 152.0f, 180.0f, 128.0f, 128.0f);
        path_close(s);
        add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, (k & 1u) ? p_violet : p_ribbon, xf);
    }
    add_pop_layer(s);

    /* 7. Stroked calligraphic cubic spiral & wireframe overlay (tests stroke expansion) */
    c0 = s->cmd_len;
    path_move(s, 36.0f, 200.0f);
    for (uint32_t seg = 0; seg < 6u; seg++) {
        float x0 = 36.0f + (float)seg * 30.0f;
        float y0 = 128.0f + 64.0f * sinf(t + (float)seg * 0.9f);
        float x1 = x0 + 15.0f;
        float y1 = 128.0f - 64.0f * cosf(t + (float)seg * 0.9f);
        float x2 = x0 + 30.0f;
        float y2 = 128.0f + 48.0f * sinf(t + (float)(seg + 1u) * 0.9f);
        path_cubic(s, x0 + 8.0f, y0, x1, y1, x2, y2);
    }
    StrokeStyle st1 = {4.25f, 4.0f, JOIN_MITER, CAP_SQUARE};
    add_stroke(s, c0, s->cmd_len - c0, st1, p_cream, affine_identity());

    /* 8. Additive highlight sparks (Plus blend mode) */
    add_push_layer(s, BLEND_PLUS, 0.65f);
    for (uint32_t i = 0; i < 8u; i++) {
        float ang = (float)i * 0.78539816f + t * 0.35f;
        float cx = 128.0f + 78.0f * cosf(ang);
        float cy = 128.0f + 78.0f * sinf(ang);
        c0 = s->cmd_len;
        append_star_gear(s, cx, cy, 14.0f, 5.5f, 5u, -t + (float)i);
        add_fill(s, c0, s->cmd_len - c0, FILL_NONZERO, p_coral, affine_identity());
    }
    add_pop_layer(s);
}
