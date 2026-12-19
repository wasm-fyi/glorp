#ifndef RISTRETTO255_H
#define RISTRETTO255_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    uint64_t v[5];
} fe25519;

typedef struct {
    fe25519 X;
    fe25519 Y;
    fe25519 Z;
    fe25519 T;
} ge25519_p3;

void r255_from_uniform(ge25519_p3 *out, const uint8_t r64[64]);
void r255_encode(uint8_t out[32], const ge25519_p3 *p);
bool r255_decode(ge25519_p3 *out, const uint8_t in[32]);
void r255_scalarmult(ge25519_p3 *out, const uint8_t scalar[32], const ge25519_p3 *p);
void r255_scalarmult_base(ge25519_p3 *out, const uint8_t scalar[32]);
void r255_hash_to_group(ge25519_p3 *out, const uint8_t *msg, uint32_t msg_len, const uint8_t *dst, uint32_t dst_len);
void r255_scalar_reduce64(uint8_t out[32], const uint8_t in[64]);
void r255_scalar_invert(uint8_t out[32], const uint8_t scalar[32]);
void r255_scalar_mul(uint8_t out[32], const uint8_t a[32], const uint8_t b[32]);

#endif
