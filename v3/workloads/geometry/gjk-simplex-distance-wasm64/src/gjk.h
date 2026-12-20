#ifndef GJK_H
#define GJK_H

#include "hull.h"

typedef struct {
    v128_t p[4];
    v128_t a[4];
    v128_t b[4];
    int32_t ia[4];
    int32_t ib[4];
    float lambda[4];
    int32_t n;
} GjkSimplex;

typedef struct {
    float distance;
    v128_t witness_a;
    v128_t witness_b;
    int32_t iterations;
    int32_t colliding;
} GjkResult;

GjkResult gjk_distance(ConvexHull *a, ConvexHull *b);

#endif /* GJK_H */
