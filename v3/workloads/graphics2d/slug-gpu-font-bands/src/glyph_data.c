#include "slug.h"
#include <math.h>

static void init_quad(SlugQuad *q, float x0, float y0, float x1, float y1, float x2, float y2) {
    q->x0 = x0; q->y0 = y0;
    q->x1 = x1; q->y1 = y1;
    q->x2 = x2; q->y2 = y2;

    float mnx = x0 < x1 ? x0 : x1;
    if (x2 < mnx) mnx = x2;
    float mxx = x0 > x1 ? x0 : x1;
    if (x2 > mxx) mxx = x2;

    float mny = y0 < y1 ? y0 : y1;
    if (y2 < mny) mny = y2;
    float mxy = y0 > y1 ? y0 : y1;
    if (y2 > mxy) mxy = y2;

    q->min_x = mnx;
    q->max_x = mxx;
    q->min_y = mny;
    q->max_y = mxy;
}

static void add_quad(SlugGlyph *g, float x0, float y0, float x1, float y1, float x2, float y2) {
    if (g->num_curves >= SLUG_MAX_CURVES) return;
    SlugQuad *q = &g->curves[g->num_curves++];
    init_quad(q, x0, y0, x1, y1, x2, y2);
    if (q->min_x < g->bbox_min_x) g->bbox_min_x = q->min_x;
    if (q->min_y < g->bbox_min_y) g->bbox_min_y = q->min_y;
    if (q->max_x > g->bbox_max_x) g->bbox_max_x = q->max_x;
    if (q->max_y > g->bbox_max_y) g->bbox_max_y = q->max_y;
}

static void add_line_seg(SlugGlyph *g, float x0, float y0, float x2, float y2) {
    add_quad(g, x0, y0, 0.5f * (x0 + x2), 0.5f * (y0 + y2), x2, y2);
}

static void begin_glyph(SlugGlyph *g) {
    g->num_curves = 0;
    g->bbox_min_x = 1e9f;
    g->bbox_min_y = 1e9f;
    g->bbox_max_x = -1e9f;
    g->bbox_max_y = -1e9f;
}

// 8-segment TrueType-style quadratic spline circle/ellipse
static void add_ellipse_contour(
    SlugGlyph *g,
    float cx,
    float cy,
    float rx,
    float ry,
    int ccw
) {
    const float k = 0.41421356237f; // tan(pi/8)
    const float s = 0.70710678118f; // sqrt(2)/2
    const float pts[8][2] = {
        {1.0f, 0.0f}, {s, s}, {0.0f, 1.0f}, {-s, s},
        {-1.0f, 0.0f}, {-s, -s}, {0.0f, -1.0f}, {s, -s}
    };
    const float ctrl[8][2] = {
        {1.0f, k}, {s + k * s, s - k * s},
        {k, 1.0f}, {-s + k * s, s + k * s},
        {-1.0f, k}, {-s - k * s, -s + k * s},
        {-k, -1.0f}, {s - k * s, -s - k * s}
    };
    (void)ctrl;

    // Exact midpoint on-curve / off-curve TrueType quadratic ring
    for (int i = 0; i < 8; ++i) {
        int i0 = ccw ? i : (8 - i) % 8;
        int i1 = ccw ? (i + 1) % 8 : (7 - i);
        float ax = cx + rx * pts[i0][0];
        float ay = cy + ry * pts[i0][1];
        float bx = cx + rx * pts[i1][0];
        float by = cy + ry * pts[i1][1];
        float mid_ang = (ccw ? (i + 0.5f) : (7.5f - i)) * (3.14159265f / 4.0f);
        float r_ctrl_x = rx / cosf(3.14159265f / 8.0f);
        float r_ctrl_y = ry / cosf(3.14159265f / 8.0f);
        float ctrl_x = cx + r_ctrl_x * cosf(mid_ang);
        float ctrl_y = cy + r_ctrl_y * sinf(mid_ang);
        add_quad(g, ax, ay, ctrl_x, ctrl_y, bx, by);
    }
}

void slug_build_diamond_circle_kat(SlugGlyph *g) {
    begin_glyph(g);
    add_ellipse_contour(g, 0.5f, 0.5f, 0.4f, 0.4f, 1);
}

void slug_build_test_glyphs(SlugGlyph *out_glyphs, int *out_count) {
    // Glyph 0: 'O' ring with outer CCW + inner CW hole
    begin_glyph(&out_glyphs[0]);
    add_ellipse_contour(&out_glyphs[0], 0.5f, 0.5f, 0.42f, 0.45f, 1);
    add_ellipse_contour(&out_glyphs[0], 0.5f, 0.5f, 0.24f, 0.28f, 0);

    // Glyph 1: 'S'-like double-inflection Bezier ribbon
    {
        SlugGlyph *g = &out_glyphs[1];
        begin_glyph(g);
        const float pts[12][2] = {
            {0.76f, 0.24f}, {0.62f, 0.10f}, {0.26f, 0.14f}, {0.20f, 0.36f},
            {0.28f, 0.52f}, {0.70f, 0.56f}, {0.74f, 0.78f}, {0.58f, 0.90f},
            {0.24f, 0.88f}, {0.18f, 0.74f}, {0.38f, 0.76f}, {0.58f, 0.72f}
        };
        for (int i = 0; i < 12; ++i) {
            int j = (i + 1) % 12;
            int k = (i + 2) % 12;
            float mx0 = 0.5f * (pts[i][0] + pts[j][0]);
            float my0 = 0.5f * (pts[i][1] + pts[j][1]);
            float mx1 = 0.5f * (pts[j][0] + pts[k][0]);
            float my1 = 0.5f * (pts[j][1] + pts[k][1]);
            add_quad(g, mx0, my0, pts[j][0], pts[j][1], mx1, my1);
        }
    }

    // Glyph 2: 'R' with curved bowl + inner hole + leg
    {
        SlugGlyph *g = &out_glyphs[2];
        begin_glyph(g);
        add_line_seg(g, 0.18f, 0.12f, 0.18f, 0.88f);
        add_line_seg(g, 0.18f, 0.88f, 0.32f, 0.88f);
        add_line_seg(g, 0.32f, 0.88f, 0.32f, 0.56f);
        add_line_seg(g, 0.32f, 0.56f, 0.48f, 0.56f);
        add_line_seg(g, 0.48f, 0.56f, 0.68f, 0.88f);
        add_line_seg(g, 0.68f, 0.88f, 0.84f, 0.88f);
        add_line_seg(g, 0.84f, 0.88f, 0.60f, 0.54f);
        add_quad(g, 0.60f, 0.54f, 0.82f, 0.48f, 0.82f, 0.32f);
        add_quad(g, 0.82f, 0.32f, 0.82f, 0.12f, 0.52f, 0.12f);
        add_line_seg(g, 0.52f, 0.12f, 0.18f, 0.12f);
        // Inner counter hole (opposite winding)
        add_line_seg(g, 0.32f, 0.24f, 0.50f, 0.24f);
        add_quad(g, 0.50f, 0.24f, 0.66f, 0.24f, 0.66f, 0.34f);
        add_quad(g, 0.66f, 0.34f, 0.66f, 0.44f, 0.50f, 0.44f);
        add_line_seg(g, 0.50f, 0.44f, 0.32f, 0.44f);
        add_line_seg(g, 0.32f, 0.44f, 0.32f, 0.24f);
    }

    // Glyph 3: Concentric target / '@' emblem (3 nested contours)
    begin_glyph(&out_glyphs[3]);
    add_ellipse_contour(&out_glyphs[3], 0.5f, 0.5f, 0.44f, 0.44f, 1);
    add_ellipse_contour(&out_glyphs[3], 0.5f, 0.5f, 0.30f, 0.30f, 0);
    add_ellipse_contour(&out_glyphs[3], 0.5f, 0.5f, 0.16f, 0.16f, 1);

    // Glyph 4: Organic leaf / ampersand spline loop
    {
        SlugGlyph *g = &out_glyphs[4];
        begin_glyph(g);
        const int N = 16;
        float vx[16], vy[16];
        for (int i = 0; i < N; ++i) {
            float a = (float)i * (6.2831853f / N);
            float r = 0.30f + 0.12f * cosf(3.0f * a) + 0.05f * sinf(5.0f * a);
            vx[i] = 0.5f + r * cosf(a);
            vy[i] = 0.5f + r * sinf(a);
        }
        for (int i = 0; i < N; ++i) {
            int j = (i + 1) % N;
            int k = (i + 2) % N;
            add_quad(
                g,
                0.5f * (vx[i] + vx[j]), 0.5f * (vy[i] + vy[j]),
                vx[j], vy[j],
                0.5f * (vx[j] + vx[k]), 0.5f * (vy[j] + vy[k])
            );
        }
        add_ellipse_contour(g, 0.5f, 0.5f, 0.13f, 0.13f, 0);
    }

    // Glyph 5: 'e'-like asymmetric counter glyph
    {
        SlugGlyph *g = &out_glyphs[5];
        begin_glyph(g);
        add_ellipse_contour(g, 0.5f, 0.5f, 0.38f, 0.42f, 1);
        add_ellipse_contour(g, 0.5f, 0.42f, 0.21f, 0.18f, 0);
        add_ellipse_contour(g, 0.5f, 0.70f, 0.18f, 0.10f, 0);
    }

    *out_count = 6;
}
