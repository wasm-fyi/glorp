#ifndef SWEEP_H
#define SWEEP_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    MR_INTERSECT = 0,
    MR_UNION     = 1,
    MR_DIFF      = 2,
    MR_XOR       = 3
} MrBoolOp;

typedef enum {
    MR_SUBJ = 0,
    MR_CLIP = 1
} MrPolyKind;

typedef enum {
    ET_NORMAL = 0,
    ET_NON_CONTRIBUTING = 1,
    ET_SAME_TRANSITION = 2,
    ET_DIFFERENT_TRANSITION = 3
} MrEdgeType;

typedef struct {
    double x;
    double y;
} MrPoint;

typedef struct {
    MrPoint *pts;
    uint32_t count;
} MrRing;

typedef struct {
    MrRing *rings;
    uint32_t count;
} MrPolygon;

typedef struct SweepEvent {
    MrPoint p;
    struct SweepEvent *other;
    int32_t status_node;
    uint32_t id;
    MrPolyKind poly;
    MrEdgeType type;
    bool left;
    bool below_self;
    bool below_other;
    bool in_result;
    bool visited;
} SweepEvent;

typedef struct {
    SweepEvent **data;
    uint32_t size;
    uint32_t cap;
} EventHeap;

typedef struct {
    SweepEvent *ev;
    int32_t left;
    int32_t right;
    int32_t parent;
    uint8_t color; /* 0 = black, 1 = red */
} RBNode;

typedef struct {
    RBNode *nodes;
    int32_t root;
    int32_t count;
    int32_t cap;
} StatusRBTree;

/* Geometry helpers */
int mr_pt_cmp(MrPoint a, MrPoint b);
bool mr_pt_eq(MrPoint a, MrPoint b);
double mr_orient(MrPoint a, MrPoint b, MrPoint c);
int mr_seg_cmp(const SweepEvent *a, const SweepEvent *b);

/* Priority queue (min-heap) */
void heap_init(EventHeap *h, uint32_t initial_cap);
void heap_push(EventHeap *h, SweepEvent *ev);
SweepEvent *heap_pop(EventHeap *h);
bool event_less(const SweepEvent *a, const SweepEvent *b);

/* Sweep-line status Red-Black Tree */
void rbt_init(StatusRBTree *t, int32_t cap);
int32_t rbt_insert(StatusRBTree *t, SweepEvent *ev);
void rbt_remove(StatusRBTree *t, int32_t node_idx);
int32_t rbt_prev(const StatusRBTree *t, int32_t node_idx);
int32_t rbt_next(const StatusRBTree *t, int32_t node_idx);

/* Polygon Boolean entry point */
MrPolygon mr_boolean_op(const MrPolygon *subj, const MrPolygon *clip, MrBoolOp op);
double mr_polygon_net_area(const MrPolygon *poly);
void mr_polygon_bbox_simd(const MrPolygon *poly, double out_box[4]);

#endif /* SWEEP_H */
