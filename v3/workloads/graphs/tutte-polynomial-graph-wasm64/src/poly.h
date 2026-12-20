#ifndef TUTTE_POLY_H
#define TUTTE_POLY_H

#include <stdint.h>

#define POLY_DIM 20

typedef struct __attribute__((aligned(16))) {
    uint8_t max_x;
    uint8_t max_y;
    uint8_t pad[14];
    int64_t c[POLY_DIM][POLY_DIM]; /* row i = x^i, col j = y^j; 28 int64 = 14 v128_t */
} TuttePoly;

void poly_zero(TuttePoly *p);
void poly_one(TuttePoly *p);
void poly_copy(TuttePoly *dst, const TuttePoly *src);
void poly_add(TuttePoly *dst, const TuttePoly *a, const TuttePoly *b);
void poly_add_inplace(TuttePoly *dst, const TuttePoly *src);
void poly_shift_xy(TuttePoly *dst, const TuttePoly *src, uint32_t sx, uint32_t sy);
void poly_mul(TuttePoly *dst, const TuttePoly *a, const TuttePoly *b);
void poly_add_y_sum_mul(TuttePoly *dst, const TuttePoly *src, uint32_t k_parallel);
int64_t poly_eval(const TuttePoly *p, int64_t x, int64_t y);
uint64_t poly_hash(const TuttePoly *p, uint64_t seed);

#endif /* TUTTE_POLY_H */
