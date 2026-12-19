#ifndef CHACHA_SIMD_H
#define CHACHA_SIMD_H

#include <stddef.h>
#include <stdint.h>

void chacha20_ietf_simd4_xor(
    uint8_t *out,
    const uint8_t *in,
    size_t len,
    const uint8_t key[32],
    const uint8_t nonce[12],
    uint32_t counter
);

void chacha20_poly1305_key_simd4(
    uint8_t poly_key[32],
    const uint8_t key[32],
    const uint8_t nonce[12]
);

#endif
