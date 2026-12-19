#ifndef GLORP_BKD_TREE_H
#define GLORP_BKD_TREE_H

#include <stdint.h>
#include <stddef.h>

#define BKD_DIMS 4
#define BKD_BUF_CAP 64u
#define BKD_LEAF_CAP 16u
#define BKD_MAX_LEVELS 14u
#define BKD_TOMB_CAP 32768u

typedef struct {
    float coords[BKD_DIMS];
    uint64_t id;
} BkdPoint;

typedef struct {
    float bmin[BKD_DIMS];
    float bmax[BKD_DIMS];
    float split_val;
    uint32_t left_or_start;
    uint32_t right_or_end;
    uint8_t split_dim;
    uint8_t is_leaf;
    uint16_t pad;
} BkdNode;

typedef struct {
    BkdPoint *points;
    BkdNode *nodes;
    size_t num_points;
    size_t num_nodes;
    uint8_t active;
} BkdStaticTree;

typedef struct {
    BkdPoint buf[BKD_BUF_CAP];
    size_t buf_len;
    BkdStaticTree levels[BKD_MAX_LEVELS];
    uint64_t tomb_keys[BKD_TOMB_CAP];
    uint8_t tomb_state[BKD_TOMB_CAP];
    size_t tomb_count;
    size_t live_count;
    uint64_t merge_count;
} BkdForest;

void bkd_init(BkdForest *f);
void bkd_insert(BkdForest *f, const BkdPoint *pt);
int bkd_delete(BkdForest *f, uint64_t id);
size_t bkd_range_query(const BkdForest *f,
                       const float qmin[BKD_DIMS],
                       const float qmax[BKD_DIMS],
                       uint64_t *out_ids,
                       size_t max_out);

typedef struct {
    uint64_t id;
    float dist_sq;
} BkdNeighbor;

size_t bkd_knn_query(const BkdForest *f,
                     const float query[BKD_DIMS],
                     size_t k,
                     BkdNeighbor *out_knn);

#endif /* GLORP_BKD_TREE_H */
