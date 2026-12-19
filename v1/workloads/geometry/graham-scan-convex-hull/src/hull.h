#ifndef HULL_H
#define HULL_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    int64_t x;
    int64_t y;
} Point2i;

typedef struct {
    uint32_t hull_len;
    uint32_t pruned_count;
    uint32_t verified_inside;
    uint32_t violations;
    uint64_t double_area;
} HullSummary;

uint32_t graham_scan_hull(Point2i *pts, uint32_t n, Point2i *out_hull, HullSummary *summary);

#endif
