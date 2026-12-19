#ifndef GLORP_ED25519_OPS_H
#define GLORP_ED25519_OPS_H

#include <stdint.h>

typedef struct {
    uint64_t v[5];
} fe25519;

typedef struct {
    fe25519 X;
    fe25519 Y;
    fe25519 Z;
    fe25519 T;
} ge25519_p3;

void ge25519_zero(ge25519_p3 *r);
void ge25519_neg(ge25519_p3 *r, const ge25519_p3 *p);
void ge25519_add(ge25519_p3 *r, const ge25519_p3 *p, const ge25519_p3 *q);
void ge25519_dbl(ge25519_p3 *r, const ge25519_p3 *p);
void ge25519_scalarmult(ge25519_p3 *r, const uint8_t s[32], const ge25519_p3 *p);
void ge25519_mul_cofactor8(ge25519_p3 *r, const ge25519_p3 *p);

int ge25519_frombytes(ge25519_p3 *r, const uint8_t s[32]);
void ge25519_tobytes(uint8_t s[32], const ge25519_p3 *p);
int ge25519_is_identity(const ge25519_p3 *p);
int ge25519_is_on_curve(const ge25519_p3 *p);

#endif
