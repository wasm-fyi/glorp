#ifndef QUADTREE_H
#define QUADTREE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define QT_CAP 4
#define QT_MAX_DEPTH 16

typedef struct {
    double x;
    double y;
    uint32_t id;
    uint32_t active;
} QtPoint;

typedef struct {
    double cx;
    double cy;
    double half;
    int32_t count;      /* >= 0 for leaf, -1 for internal */
    QtPoint pts[QT_CAP];
    QtPoint *overflow;  /* only used at QT_MAX_DEPTH */
    int32_t overflow_len;
    int32_t overflow_cap;
    int32_t child[4];   /* NW=0, NE=1, SW=2, SE=3 */
} QtNode;

typedef struct {
    QtNode *nodes;
    int32_t node_count;
    int32_t node_cap;
    int32_t root;
    int32_t total_points;
    uint32_t splits;
} Quadtree;

void qt_init(Quadtree *qt, double cx, double cy, double half, int32_t initial_cap);
bool qt_insert(Quadtree *qt, QtPoint pt);
bool qt_remove(Quadtree *qt, uint32_t id, double x, double y);

int32_t qt_query_aabb(const Quadtree *qt, double xmin, double ymin, double xmax, double ymax,
                      uint32_t *out_ids, int32_t max_out, uint32_t *nodes_visited);
int32_t qt_query_circle(const Quadtree *qt, double qx, double qy, double radius,
                        uint32_t *out_ids, int32_t max_out, uint32_t *nodes_visited);

#endif
