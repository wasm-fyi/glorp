#include "graphite.hpp"
#include <math.h>

namespace graphite {

static void make_rounded_rect(VectorPath &p, float w, float h, float r) {
    p.reset();
    p.move_to(r, 0.0f);
    p.line_to(w - r, 0.0f);
    p.quad_to(w, 0.0f, w, r);
    p.line_to(w, h - r);
    p.quad_to(w, h, w - r, h);
    p.line_to(r, h);
    p.quad_to(0.0f, h, 0.0f, h - r);
    p.line_to(0.0f, r);
    p.quad_to(0.0f, 0.0f, r, 0.0f);
    p.close();
}

static void make_star_icon(VectorPath &p, float r_out, float r_in, int points) {
    p.reset();
    p.even_odd = 0;
    const float pi = 3.14159265f;
    for (int i = 0; i < points * 2; ++i) {
        float ang = (float)i * (pi / (float)points) - 0.5f * pi;
        float r = (i & 1) ? r_in : r_out;
        float x = r_out + r * cosf(ang);
        float y = r_out + r * sinf(ang);
        if (i == 0) p.move_to(x, y);
        else p.line_to(x, y);
    }
    p.close();
}

static void make_even_odd_badge(VectorPath &p, float r_outer, float r_inner) {
    p.reset();
    p.even_odd = 1;
    // Outer circle via 4 cubic Beziers
    const float k = 0.55228475f;
    float c = r_outer;
    float ko = r_outer * k;
    p.move_to(c + r_outer, c);
    p.cubic_to(c + r_outer, c + ko, c + ko, c + r_outer, c, c + r_outer);
    p.cubic_to(c - ko, c + r_outer, c - r_outer, c + ko, c - r_outer, c);
    p.cubic_to(c - r_outer, c - ko, c - ko, c - r_outer, c, c - r_outer);
    p.cubic_to(c + ko, c - r_outer, c + r_outer, c - ko, c + r_outer, c);
    p.close();
    // Inner square cutout
    p.move_to(c - r_inner, c - r_inner);
    p.line_to(c + r_inner, c - r_inner);
    p.line_to(c + r_inner, c + r_inner);
    p.line_to(c - r_inner, c + r_inner);
    p.close();
}

static void make_route_spline(VectorPath &p, float scale_x, float scale_y, float phase) {
    p.reset();
    p.move_to(0.0f, 16.0f * scale_y);
    p.cubic_to(24.0f * scale_x, (4.0f + phase) * scale_y,
               48.0f * scale_x, (32.0f - phase) * scale_y,
               74.0f * scale_x, 14.0f * scale_y);
    p.cubic_to(96.0f * scale_x, (2.0f + phase) * scale_y,
               118.0f * scale_x, 30.0f * scale_y,
               144.0f * scale_x, 18.0f * scale_y);
}

static void make_glyph_s_curve(VectorPath &p, float s) {
    p.reset();
    p.move_to(4.0f * s, 6.0f * s);
    p.cubic_to(14.0f * s, 0.0f, 26.0f * s, 6.0f * s, 20.0f * s, 14.0f * s);
    p.cubic_to(14.0f * s, 20.0f * s, 4.0f * s, 18.0f * s, 6.0f * s, 26.0f * s);
    p.cubic_to(10.0f * s, 32.0f * s, 24.0f * s, 30.0f * s, 26.0f * s, 22.0f * s);
    p.cubic_to(22.0f * s, 16.0f * s, 12.0f * s, 14.0f * s, 4.0f * s, 6.0f * s);
    p.close();
}

void emit_graphite_scene(DeferredRenderer &renderer, uint32_t frame_id) {
    const float fx = (float)(frame_id * 3);
    const float fy = (float)(frame_id * 2);

    // 1. Dashboard rounded cards: SDF drop shadows + linear gradient fills + crisp SDF borders
    VectorPath card_sm;
    make_rounded_rect(card_sm, 68.0f, 52.0f, 9.0f);

    const float card_pos[4][2] = {
        {14.0f + fx, 14.0f + fy},
        {96.0f + fx, 14.0f + fy},
        {176.0f + fx, 14.0f + fy},
        {14.0f + fx, 82.0f + fy},
    };
    const RGBA card_top[4] = {
        {42, 68, 122, 242},
        {48, 108, 96, 242},
        {118, 56, 98, 242},
        {58, 74, 114, 242},
    };
    const RGBA card_bot[4] = {
        {24, 34, 62, 245},
        {24, 52, 54, 245},
        {56, 26, 48, 245},
        {28, 36, 58, 245},
    };

    for (int i = 0; i < 4; ++i) {
        // Identical card geometry translated by integer offsets -> hits Path Atlas Cache!
        PaintStyle shadow = {};
        shadow.kind = PaintKind::Solid;
        shadow.blend = BlendMode::Multiply;
        shadow.c0 = {10, 12, 18, 140};
        shadow.stroke_half_width = 2.0f;
        shadow.sdf_aa_width = 4.0f;
        renderer.submit_path(card_sm, Affine2D::translate(card_pos[i][0] + 3.0f, card_pos[i][1] + 4.0f),
                             DrawKind::SdfDropShadow, shadow);

        PaintStyle fill = {};
        fill.kind = PaintKind::LinearGrad;
        fill.blend = BlendMode::SrcOver;
        fill.c0 = card_top[i];
        fill.c1 = card_bot[i];
        fill.p0x = card_pos[i][0];
        fill.p0y = card_pos[i][1];
        fill.p1x = card_pos[i][0] + 68.0f;
        fill.p1y = card_pos[i][1] + 52.0f;
        renderer.submit_path(card_sm, Affine2D::translate(card_pos[i][0], card_pos[i][1]),
                             DrawKind::FillMask, fill);

        PaintStyle border = {};
        border.kind = PaintKind::Solid;
        border.blend = BlendMode::Screen;
        border.c0 = {180, 215, 255, 160};
        border.stroke_half_width = 1.1f;
        border.sdf_aa_width = 1.1f;
        renderer.submit_path(card_sm, Affine2D::translate(card_pos[i][0], card_pos[i][1]),
                             DrawKind::SdfStroke, border);
    }

    // 2. Large lower chart card with dashed & solid analytic SDF vector routes
    VectorPath chart_card;
    make_rounded_rect(chart_card, 152.0f, 102.0f, 10.0f);
    PaintStyle chart_fill = {};
    chart_fill.kind = PaintKind::LinearGrad;
    chart_fill.c0 = {26, 36, 54, 248};
    chart_fill.c1 = {18, 22, 34, 248};
    chart_fill.p0x = 92.0f; chart_fill.p0y = 82.0f;
    chart_fill.p1x = 92.0f; chart_fill.p1y = 184.0f;
    renderer.submit_path(chart_card, Affine2D::translate(92.0f, 82.0f),
                         DrawKind::FillMask, chart_fill);

    VectorPath route_a, route_b;
    make_route_spline(route_a, 0.95f, 1.4f, (float)frame_id * 3.0f);
    make_route_spline(route_b, 0.95f, 1.1f, 8.0f - (float)frame_id * 2.0f);

    PaintStyle solid_stroke = {};
    solid_stroke.kind = PaintKind::LinearGrad;
    solid_stroke.c0 = {80, 220, 255, 255};
    solid_stroke.c1 = {120, 255, 175, 255};
    solid_stroke.p0x = 96.0f; solid_stroke.p0y = 100.0f;
    solid_stroke.p1x = 236.0f; solid_stroke.p1y = 160.0f;
    solid_stroke.stroke_half_width = 2.0f;
    solid_stroke.sdf_aa_width = 1.25f;
    renderer.submit_path(route_a, Affine2D::translate(98.0f, 102.0f),
                         DrawKind::SdfStroke, solid_stroke);

    PaintStyle dashed_stroke = {};
    dashed_stroke.kind = PaintKind::Solid;
    dashed_stroke.c0 = {255, 196, 72, 235};
    dashed_stroke.stroke_half_width = 1.6f;
    dashed_stroke.sdf_aa_width = 1.15f;
    dashed_stroke.dash_period = 11.0f;
    renderer.submit_path(route_b, Affine2D::translate(98.0f, 130.0f),
                         DrawKind::SdfStroke, dashed_stroke);

    // 3. Repeated 5-point star icons (8 instances sharing 1 cached Mask Atlas entry + 1 SDF entry!)
    VectorPath star;
    make_star_icon(star, 11.0f, 4.8f, 5);
    for (int i = 0; i < 8; ++i) {
        float sx = 16.0f + (float)(i * 29);
        float sy = 200.0f + (float)((i & 1) * 14);
        PaintStyle sf = {};
        sf.kind = PaintKind::RadialGrad;
        sf.c0 = {255, 235, 120, 255};
        sf.c1 = {235, 110, 40, 255};
        sf.p0x = sx + 11.0f;
        sf.p0y = sy + 11.0f;
        sf.p1x = 12.0f;
        renderer.submit_path(star, Affine2D::translate(sx, sy), DrawKind::FillMask, sf);

        PaintStyle sb = {};
        sb.kind = PaintKind::Solid;
        sb.c0 = {255, 250, 220, 210};
        sb.stroke_half_width = 0.85f;
        sb.sdf_aa_width = 1.0f;
        renderer.submit_path(star, Affine2D::translate(sx, sy), DrawKind::SdfStroke, sb);
    }

    // 4. Repeated even-odd cutout badges + cubic Bezier S-glyph emblems
    VectorPath badge;
    make_even_odd_badge(badge, 14.0f, 6.0f);
    for (int i = 0; i < 4; ++i) {
        float bx = 24.0f + (float)(i * 58);
        float by = 152.0f;
        PaintStyle bf = {};
        bf.kind = PaintKind::RadialGrad;
        bf.blend = BlendMode::Screen;
        bf.c0 = {140, 180, 255, 200};
        bf.c1 = {60, 40, 160, 160};
        bf.p0x = bx + 14.0f;
        bf.p0y = by + 14.0f;
        bf.p1x = 15.0f;
        renderer.submit_path(badge, Affine2D::translate(bx, by), DrawKind::FillMask, bf);
    }

    VectorPath glyph_s;
    make_glyph_s_curve(glyph_s, 1.0f);
    for (int i = 0; i < 5; ++i) {
        float gx = 20.0f + (float)(i * 44);
        float gy = 26.0f + (float)((i % 2) * 58);
        PaintStyle gf = {};
        gf.kind = PaintKind::Solid;
        gf.c0 = {240, 245, 255, 235};
        renderer.submit_path(glyph_s, Affine2D::translate(gx, gy), DrawKind::FillMask, gf);
    }
}

} // namespace graphite
