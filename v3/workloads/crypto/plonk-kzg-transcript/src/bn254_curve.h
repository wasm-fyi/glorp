#ifndef BN254_CURVE_H
#define BN254_CURVE_H

#include "bn254_field.h"

typedef struct {
    u256_t x;
    u256_t y;
    bool inf;
} g1_aff_t;

typedef struct {
    u256_t x;
    u256_t y;
    u256_t z;
    bool inf;
} g1_jac_t;

typedef struct {
    fp2_t x;
    fp2_t y;
    bool inf;
} g2_aff_t;

void g1_gen(g1_aff_t *out);
void g1_inf(g1_aff_t *out);
void g1_neg(g1_aff_t *out, const g1_aff_t *p);
void g1_add_aff(g1_aff_t *out, const g1_aff_t *p, const g1_aff_t *q);
void g1_jac_from_aff(g1_jac_t *out, const g1_aff_t *p);
void g1_jac_to_aff(g1_aff_t *out, const g1_jac_t *p);
void g1_jac_add(g1_jac_t *out, const g1_jac_t *p, const g1_jac_t *q);
void g1_jac_dbl(g1_jac_t *out, const g1_jac_t *p);
void g1_scalar_mul(g1_aff_t *out, const g1_aff_t *p, const u256_t *s_mont);
void g1_msm(g1_aff_t *out, const g1_aff_t *pts, const u256_t *scalars_mont, int count);

void g2_gen(g2_aff_t *out);
void g2_add_aff(g2_aff_t *out, const g2_aff_t *p, const g2_aff_t *q);
void g2_scalar_mul(g2_aff_t *out, const g2_aff_t *p, const u256_t *s_mont);

/* Optimal Ate Pairing check: returns true iff e(p1, q1) * e(p2, q2) == 1 */
bool bn254_pairing_check(
    const g1_aff_t *p1, const g2_aff_t *q1,
    const g1_aff_t *p2, const g2_aff_t *q2
);

#endif
