#include "geom.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

PolygonPath *path_create(uint32_t cap_pts, uint32_t cap_contours) {
    PolygonPath *p = (PolygonPath *)glorp_calloc(1, sizeof(PolygonPath));
    p->pts = (Vec2 *)glorp_calloc(cap_pts, sizeof(Vec2));
    p->contour_starts = (uint32_t *)glorp_calloc(cap_contours, sizeof(uint32_t));
    p->contour_lens = (uint32_t *)glorp_calloc(cap_contours, sizeof(uint32_t));
    p->cap_pts = cap_pts;
    p->cap_contours = cap_contours;
    return p;
}

void path_reset(PolygonPath *p) {
    p->num_pts = 0;
    p->num_contours = 0;
}

void path_begin_contour(PolygonPath *p) {
    if (p->num_contours < p->cap_contours) {
        p->contour_starts[p->num_contours] = p->num_pts;
        p->contour_lens[p->num_contours] = 0;
        p->num_contours++;
    }
}

void path_add_point(PolygonPath *p, double x, double y) {
    if (p->num_contours == 0 || p->num_pts >= p->cap_pts) return;
    p->pts[p->num_pts++] = (Vec2){ x, y };
    p->contour_lens[p->num_contours - 1]++;
}

void path_end_contour(PolygonPath *p) {
    if (p->num_contours > 0 && p->contour_lens[p->num_contours - 1] < 3) {
        p->num_pts = p->contour_starts[p->num_contours - 1];
        p->num_contours--;
    }
}

void path_add_rect(PolygonPath *p, double x, double y, double w, double h) {
    path_begin_contour(p);
    path_add_point(p, x, y);
    path_add_point(p, x + w, y);
    path_add_point(p, x + w, y + h);
    path_add_point(p, x, y + h);
    path_end_contour(p);
}

void path_add_ngon(PolygonPath *p, double cx, double cy, double r, uint32_t sides, double rot_rad, int ccw) {
    if (sides < 3) return;
    path_begin_contour(p);
    const double two_pi = 6.28318530717958647692;
    for (uint32_t i = 0; i < sides; i++) {
        uint32_t idx = ccw ? i : (sides - 1 - i);
        double a = rot_rad + two_pi * (double)idx / (double)sides;
        path_add_point(p, cx + r * cos(a), cy + r * sin(a));
    }
    path_end_contour(p);
}

void path_add_star(PolygonPath *p, double cx, double cy, double r_out, double r_in, uint32_t points, double rot_rad) {
    if (points < 3) return;
    path_begin_contour(p);
    const double two_pi = 6.28318530717958647692;
    uint32_t n = points * 2;
    for (uint32_t i = 0; i < n; i++) {
        double a = rot_rad + two_pi * (double)i / (double)n;
        double r = (i & 1) == 0 ? r_out : r_in;
        path_add_point(p, cx + r * cos(a), cy + r * sin(a));
    }
    path_end_contour(p);
}

void path_add_gear(PolygonPath *p, double cx, double cy, double r_base, double r_tip, uint32_t teeth, double rot_rad) {
    if (teeth < 4) return;
    path_begin_contour(p);
    const double two_pi = 6.28318530717958647692;
    uint32_t steps = teeth * 4;
    for (uint32_t i = 0; i < steps; i++) {
        double a = rot_rad + two_pi * (double)i / (double)steps;
        uint32_t phase = i & 3;
        double r = (phase == 1 || phase == 2) ? r_tip : r_base;
        path_add_point(p, cx + r * cos(a), cy + r * sin(a));
    }
    path_end_contour(p);
}

double path_signed_area(const PolygonPath *p) {
    double total = 0.0;
    for (uint32_t c = 0; c < p->num_contours; c++) {
        uint32_t s = p->contour_starts[c];
        uint32_t n = p->contour_lens[c];
        double a2 = 0.0;
        for (uint32_t i = 0; i < n; i++) {
            Vec2 v0 = p->pts[s + i];
            Vec2 v1 = p->pts[s + ((i + 1 < n) ? (i + 1) : 0)];
            a2 += v0.x * v1.y - v1.x * v0.y;
        }
        total += 0.5 * a2;
    }
    return total;
}
