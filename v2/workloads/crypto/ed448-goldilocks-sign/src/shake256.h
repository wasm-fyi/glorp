#ifndef SHAKE256_H
#define SHAKE256_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint64_t st[25];
    uint8_t buf[136];
    size_t pos;
    int squeezing;
} shake256_ctx_t;

void shake256_init(shake256_ctx_t *ctx);
void shake256_absorb(shake256_ctx_t *ctx, const uint8_t *data, size_t len);
void shake256_final(shake256_ctx_t *ctx);
void shake256_squeeze(shake256_ctx_t *ctx, uint8_t *out, size_t outlen);

#endif
