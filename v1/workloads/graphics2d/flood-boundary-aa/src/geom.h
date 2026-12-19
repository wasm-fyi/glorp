#ifndef GEOM_H
#define GEOM_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    double x;
    double y;
} Vec2;

typedef struct {
    Vec2 *pts;
    uint32_t *contour_starts;
    uint32_t *contour_lens;
    uint32_t num_pts;
    uint32_t cap_pts;
    uint32_t num_contours;
    uint32_t cap_contours;
} PolygonPath;

PolygonPath *path_create(uint32_t cap_pts, uint32_t cap_contours);
void path_reset(PolygonPath *p);
void path_begin_contour(PolygonPath *p);
void path_add_point(PolygonPath *p, double x, double y);
void path_end_contour(PolygonPath *p);
void path_add_rect(PolygonPath *p, double x, double y, double w, double h);
void path_add_ngon(PolygonPath *p, double cx, double cy, double r, uint32_t sides, double rot_rad, int ccw);
void path_add_star(PolygonPath *p, double cx, double cy, double r_out, double r_in, uint32_t points, double rot_rad);
void path_add_gear(PolygonPath *p, double cx, double cy, double r_base, double r_tip, uint32_t teeth, double rot_rad);
double path_signed_area(const PolygonPath *p);

#endif
