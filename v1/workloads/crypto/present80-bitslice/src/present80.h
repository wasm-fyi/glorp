#ifndef PRESENT80_H
#define PRESENT80_H

#include <stdint.h>

typedef struct {
    uint64_t rk[32];
} present80_ctx_t;

void present80_init(present80_ctx_t *ctx, uint64_t key_hi, uint16_t key_lo);
uint64_t present80_encrypt_block(const present80_ctx_t *ctx, uint64_t plaintext);
uint64_t present80_decrypt_block(const present80_ctx_t *ctx, uint64_t ciphertext);

void present80_encrypt_bitslice64(const present80_ctx_t *ctx,
                                  const uint64_t in[64],
                                  uint64_t out[64]);

#endif
