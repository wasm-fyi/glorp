#ifndef KECCAK2X_H
#define KECCAK2X_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

typedef struct {
    v128_t state[25];
} Keccak2xState;

void keccak_f1600_2x(Keccak2xState* s);

// Hash two independent messages in parallel using SHA3-256 (rate = 136 bytes, ds = 0x06)
void sha3_256_2x(
    const uint8_t* msg0, size_t len0, uint8_t out0[32],
    const uint8_t* msg1, size_t len1, uint8_t out1[32]
);

// Hash two independent messages in parallel using SHAKE256 (rate = 136 bytes, ds = 0x1f)
void shake256_2x(
    const uint8_t* msg0, size_t len0, uint8_t* out0, size_t out_len0,
    const uint8_t* msg1, size_t len1, uint8_t* out1, size_t out_len1
);

#endif // KECCAK2X_H
