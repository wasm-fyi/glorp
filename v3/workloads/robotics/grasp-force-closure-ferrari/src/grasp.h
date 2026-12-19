#ifndef GRASP_H
#define GRASP_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define MAX_WRENCHES 64
#define MAX_FACETS   4096
#define RIDGE_HT_CAP 32768

typedef struct {
    double v[6];
} Vec6;

typedef struct {
    double x, y, z;
} Vec3;

typedef struct {
    Vec3 pos;
    Vec3 normal; /* inward unit normal into object */
} ContactPoint;

typedef struct {
    uint16_t verts[6];   /* sorted vertex indices */
    int32_t  adj[6];     /* neighbor facet opposite verts[k], -1 if unlinked */
    double   normal[6];  /* outward unit normal */
    double   offset;     /* signed distance from origin: dot(normal, x) + offset = 0 */
    uint8_t  active;
    uint8_t  visited;
    uint8_t  visible;
    uint8_t  pad;
    int32_t  conflict_pts[MAX_WRENCHES];
    double   conflict_dists[MAX_WRENCHES];
    int32_t  conflict_count;
    int32_t  furthest_idx;
    double   furthest_dist;
} Facet6D;

typedef struct {
    Vec6     pts[MAX_WRENCHES];
    int32_t  num_pts;
    Facet6D *facets;
    int32_t  num_facets;
    int32_t  active_facets;
    Vec6     interior;
} Hull6D;

typedef struct {
    double   gws_radius;
    int32_t  force_closure;
    int32_t  active_facets;
    int32_t  total_facets;
    double   min_margin;
    double   avg_margin;
} GraspEvalResult;

/* Relaxed-SIMD 6D vector & geometry helpers */
double dot6_relaxed(const double *a, const double *b);
double dist_facet_relaxed(const Facet6D *f, const double *p);

/* 6D QuickHull solver */
bool hull6d_build(Hull6D *h, const Vec6 *points, int32_t count);
GraspEvalResult eval_ferrari_canny(const ContactPoint *contacts, int32_t num_contacts,
                                   Vec3 com, double mu, int32_t cone_edges, double torque_scale);

#endif /* GRASP_H */
