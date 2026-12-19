#include "minkowski.h"
#include "glorp_shim.h"
#include <math.h>

static Polygon2D alloc_poly(size_t num_rings) {
    Polygon2D p;
    p.num_rings = num_rings;
    p.rings = (PolyRing *)glorp_calloc(num_rings, sizeof(PolyRing));
    return p;
}

Polygon2D build_cad_part(uint32_t part_id) {
    if (part_id == 0) {
        /* Non-convex L-bracket with chamfered inner corner (CCW) */
        Polygon2D p = alloc_poly(1);
        const Vec2 pts[] = {
            {0.0, 0.0}, {90.0, 0.0}, {90.0, 26.0}, {34.0, 26.0},
            {26.0, 34.0}, {26.0, 88.0}, {0.0, 88.0}
        };
        p.rings[0].count = sizeof(pts) / sizeof(pts[0]);
        p.rings[0].is_hole = false;
        p.rings[0].pts = (Vec2 *)glorp_malloc(sizeof(pts));
        for (size_t i = 0; i < p.rings[0].count; ++i) p.rings[0].pts[i] = pts[i];
        return p;
    } else if (part_id == 1) {
        /* Non-convex 6-tooth star sprocket (12 vertices CCW) */
        Polygon2D p = alloc_poly(1);
        size_t n = 12;
        p.rings[0].count = n;
        p.rings[0].is_hole = false;
        p.rings[0].pts = (Vec2 *)glorp_malloc(n * sizeof(Vec2));
        for (size_t i = 0; i < n; ++i) {
            double ang = (double)i * (2.0 * M_PI / (double)n);
            double r = (i & 1) ? 32.0 : 58.0;
            p.rings[0].pts[i] = (Vec2){r * cos(ang), r * sin(ang)};
        }
        return p;
    } else if (part_id == 2) {
        /* U-shaped CNC pocket with narrow slot (CCW) */
        Polygon2D p = alloc_poly(1);
        const Vec2 pts[] = {
            {-50.0, -40.0}, {50.0, -40.0}, {50.0, 42.0}, {24.0, 42.0},
            {24.0, -8.0}, {-24.0, -8.0}, {-24.0, 42.0}, {-50.0, 42.0}
        };
        p.rings[0].count = sizeof(pts) / sizeof(pts[0]);
        p.rings[0].is_hole = false;
        p.rings[0].pts = (Vec2 *)glorp_malloc(sizeof(pts));
        for (size_t i = 0; i < p.rings[0].count; ++i) p.rings[0].pts[i] = pts[i];
        return p;
    } else {
        /* Outer notched octagon (CCW) + interior square hole (CW) */
        Polygon2D p = alloc_poly(2);
        const Vec2 outer[] = {
            {-60.0, -45.0}, {60.0, -45.0}, {72.0, -20.0}, {72.0, 20.0},
            {60.0, 45.0}, {-60.0, 45.0}, {-72.0, 20.0}, {-72.0, -20.0}
        };
        const Vec2 hole[] = {
            {-22.0, -16.0}, {-22.0, 16.0}, {22.0, 16.0}, {22.0, -16.0}
        };
        p.rings[0].count = sizeof(outer) / sizeof(outer[0]);
        p.rings[0].is_hole = false;
        p.rings[0].pts = (Vec2 *)glorp_malloc(sizeof(outer));
        for (size_t i = 0; i < p.rings[0].count; ++i) p.rings[0].pts[i] = outer[i];

        p.rings[1].count = sizeof(hole) / sizeof(hole[0]);
        p.rings[1].is_hole = true;
        p.rings[1].pts = (Vec2 *)glorp_malloc(sizeof(hole));
        for (size_t i = 0; i < p.rings[1].count; ++i) p.rings[1].pts[i] = hole[i];
        return p;
    }
}

Polygon2D build_tool_footprint(uint32_t tool_id, double radius) {
    Polygon2D q = alloc_poly(1);
    if (tool_id == 0) {
        /* 12-gon circular CNC milling cutter */
        size_t n = 12;
        q.rings[0].count = n;
        q.rings[0].is_hole = false;
        q.rings[0].pts = (Vec2 *)glorp_malloc(n * sizeof(Vec2));
        for (size_t i = 0; i < n; ++i) {
            double ang = (double)i * (2.0 * M_PI / (double)n);
            q.rings[0].pts[i] = (Vec2){radius * cos(ang), radius * sin(ang)};
        }
    } else if (tool_id == 1) {
        /* Chamfered octagon pad */
        size_t n = 8;
        q.rings[0].count = n;
        q.rings[0].is_hole = false;
        q.rings[0].pts = (Vec2 *)glorp_malloc(n * sizeof(Vec2));
        for (size_t i = 0; i < n; ++i) {
            double ang = (double)i * (2.0 * M_PI / (double)n) + (M_PI / 8.0);
            q.rings[0].pts[i] = (Vec2){radius * cos(ang), radius * sin(ang)};
        }
    } else {
        /* Non-convex asymmetric L-shaped tool / robot footprint */
        const Vec2 pts[] = {
            {-radius * 0.5, -radius * 0.5},
            {radius * 0.9, -radius * 0.5},
            {radius * 0.9, radius * 0.1},
            {radius * 0.1, radius * 0.1},
            {radius * 0.1, radius * 0.9},
            {-radius * 0.5, radius * 0.9}
        };
        q.rings[0].count = sizeof(pts) / sizeof(pts[0]);
        q.rings[0].is_hole = false;
        q.rings[0].pts = (Vec2 *)glorp_malloc(sizeof(pts));
        for (size_t i = 0; i < q.rings[0].count; ++i) q.rings[0].pts[i] = pts[i];
    }
    return q;
}
