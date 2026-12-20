#pragma once

#include <stddef.h>
#include <stdint.h>

namespace gh {

enum class BoolOp : uint8_t {
    Intersect = 0,
    Union     = 1,
    Diff      = 2,
};

struct Point {
    double x;
    double y;
};

struct GHVertex {
    double x;
    double y;
    GHVertex* next;
    GHVertex* prev;
    GHVertex* neighbor;
    double alpha;
    bool intersect;
    bool entry;
    bool visited;
};

struct Ring {
    Point* pts;
    uint32_t count;
};

struct PolyResult {
    Ring* rings;
    uint32_t count;
    uint32_t capacity;
};

double ring_signed_area(const Point* pts, uint32_t n);
double ring_abs_area(const Point* pts, uint32_t n);
double result_abs_area(const PolyResult& res);

PolyResult clip_polygons(const Point* subj, uint32_t subj_n,
                         const Point* clip, uint32_t clip_n,
                         BoolOp op);

} // namespace gh
