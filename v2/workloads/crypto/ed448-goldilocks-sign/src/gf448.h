#ifndef GF448_H
#define GF448_H

#include <stdint.h>

// 8-limb radix-2^56 representation mod p = 2^448 - 2^224 - 1
typedef struct {
    uint64_t l[8];
} gf448_t;

void gf448_zero(gf448_t *r);
void gf448_one(gf448_t *r);
void gf448_copy(gf448_t *r, const gf448_t *a);
void gf448_add(gf448_t *r, const gf448_t *a, const gf448_t *b);
void gf448_sub(gf448_t *r, const gf448_t *a, const gf448_t *b);
void gf448_neg(gf448_t *r, const gf448_t *a);
void gf448_mul(gf448_t *r, const gf448_t *a, const gf448_t *b);
void gf448_sqr(gf448_t *r, const gf448_t *a);
void gf448_mul_i32(gf448_t *r, const gf448_t *a, int32_t k);
void gf448_canon(gf448_t *r);
int gf448_eq(const gf448_t *a, const gf448_t *b);
int gf448_is_zero(const gf448_t *a);
void gf448_inv(gf448_t *r, const gf448_t *a);
int gf448_sqrt(gf448_t *r, const gf448_t *a);
void gf448_from_bytes(gf448_t *r, const uint8_t b[56]);
void gf448_to_bytes(uint8_t b[56], const gf448_t *a);

#endif
