#ifndef BN254_FIELD_H
#define BN254_FIELD_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    uint64_t v[4];
} u256_t;

typedef struct {
    u256_t c0;
    u256_t c1;
} fp2_t;

typedef struct {
    fp2_t c0;
    fp2_t c1;
    fp2_t c2;
} fp6_t;

typedef struct {
    fp6_t c0;
    fp6_t c1;
} fp12_t;

extern const u256_t BN254_P;
extern const u256_t BN254_P_ONE;
extern const u256_t BN254_R;
extern const u256_t BN254_R_ONE;
extern const u256_t BN254_OMEGA16;
extern const u256_t BN254_B_TWIST0;
extern const u256_t BN254_B_TWIST1;
extern const fp2_t  BN254_G2_X;
extern const fp2_t  BN254_G2_Y;

/* 256-bit helpers */
bool u256_is_zero(const u256_t *a);
bool u256_eq(const u256_t *a, const u256_t *b);
void u256_to_be(uint8_t out[32], const u256_t *a);
void u256_from_be(u256_t *out, const uint8_t in[32]);

/* Fp Montgomery arithmetic */
void fp_zero(u256_t *out);
void fp_one(u256_t *out);
void fp_from_u64(u256_t *out, uint64_t x);
void fp_to_mont(u256_t *out, const u256_t *a);
void fp_from_mont(u256_t *out, const u256_t *a);
void fp_add(u256_t *out, const u256_t *a, const u256_t *b);
void fp_sub(u256_t *out, const u256_t *a, const u256_t *b);
void fp_neg(u256_t *out, const u256_t *a);
void fp_mul(u256_t *out, const u256_t *a, const u256_t *b);
void fp_sq(u256_t *out, const u256_t *a);
void fp_inv(u256_t *out, const u256_t *a);

/* Fr Montgomery arithmetic */
void fr_zero(u256_t *out);
void fr_one(u256_t *out);
void fr_from_u64(u256_t *out, uint64_t x);
void fr_from_be_reduce(u256_t *out, const uint8_t in[32]);
void fr_to_mont(u256_t *out, const u256_t *a);
void fr_from_mont(u256_t *out, const u256_t *a);
void fr_add(u256_t *out, const u256_t *a, const u256_t *b);
void fr_sub(u256_t *out, const u256_t *a, const u256_t *b);
void fr_neg(u256_t *out, const u256_t *a);
void fr_mul(u256_t *out, const u256_t *a, const u256_t *b);
void fr_sq(u256_t *out, const u256_t *a);
void fr_pow_u64(u256_t *out, const u256_t *base, uint64_t exp);
void fr_inv(u256_t *out, const u256_t *a);

/* Fp2, Fp6, Fp12 tower */
void fp2_zero(fp2_t *out);
void fp2_one(fp2_t *out);
bool fp2_eq(const fp2_t *a, const fp2_t *b);
bool fp2_is_zero(const fp2_t *a);
void fp2_add(fp2_t *out, const fp2_t *a, const fp2_t *b);
void fp2_sub(fp2_t *out, const fp2_t *a, const fp2_t *b);
void fp2_neg(fp2_t *out, const fp2_t *a);
void fp2_conj(fp2_t *out, const fp2_t *a);
void fp2_mul(fp2_t *out, const fp2_t *a, const fp2_t *b);
void fp2_sq(fp2_t *out, const fp2_t *a);
void fp2_mul_xi(fp2_t *out, const fp2_t *a);
void fp2_inv(fp2_t *out, const fp2_t *a);

void fp6_zero(fp6_t *out);
void fp6_add(fp6_t *out, const fp6_t *a, const fp6_t *b);
void fp6_sub(fp6_t *out, const fp6_t *a, const fp6_t *b);
void fp6_neg(fp6_t *out, const fp6_t *a);
void fp6_mul(fp6_t *out, const fp6_t *a, const fp6_t *b);
void fp6_mul_v(fp6_t *out, const fp6_t *a);
void fp6_inv(fp6_t *out, const fp6_t *a);

void fp12_one(fp12_t *out);
bool fp12_eq(const fp12_t *a, const fp12_t *b);
void fp12_conj(fp12_t *out, const fp12_t *a);
void fp12_mul(fp12_t *out, const fp12_t *a, const fp12_t *b);
void fp12_sq(fp12_t *out, const fp12_t *a);
void fp12_inv(fp12_t *out, const fp12_t *a);
void fp12_pow_u64(fp12_t *out, const fp12_t *a, uint64_t exp);
void fp12_frob_p(fp12_t *out, const fp12_t *a);
void fp12_frob_p2(fp12_t *out, const fp12_t *a);
void fp12_frob_p3(fp12_t *out, const fp12_t *a);

void g2_frob_p(fp2_t *qx, fp2_t *qy, const fp2_t *x, const fp2_t *y);
void g2_frob_p2_neg(fp2_t *qx, fp2_t *qy, const fp2_t *x, const fp2_t *y);

#endif
