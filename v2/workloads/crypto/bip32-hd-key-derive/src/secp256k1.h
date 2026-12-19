#ifndef SECP256K1_H
#define SECP256K1_H

#include <stdint.h>

typedef struct {
    uint64_t d[4];
} u256_t;

typedef struct {
    u256_t x;
    u256_t y;
    u256_t z;
    int infinity;
} secp_point_t;

typedef struct {
    uint32_t ok;
    uint32_t tag;
} secp_status_t;

void u256_from_be(u256_t *out, const uint8_t be[32]);
void u256_to_be(uint8_t be[32], const u256_t *a);

int secp_scalar_is_valid(const u256_t *s);
secp_status_t secp_scalar_add_mod_n(u256_t *out, const u256_t *a, const u256_t *b);

void secp_point_mul_base(secp_point_t *r, const u256_t *k);
void secp_point_add(secp_point_t *r, const secp_point_t *p, const secp_point_t *q);
secp_status_t secp_point_to_compressed(uint8_t out[33], const secp_point_t *p);
secp_status_t secp_point_from_compressed(secp_point_t *p, const uint8_t in[33]);
int secp_verify_on_curve(const u256_t *x, const u256_t *y);

#endif
