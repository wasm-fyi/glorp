#ifndef GLORP_SHA256_H
#define GLORP_SHA256_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t buf[64];
    size_t buf_len;
} sha256_ctx;

void sha256_init(sha256_ctx *ctx);
void sha256_update(sha256_ctx *ctx, const uint8_t *data, size_t len);
void sha256_final(sha256_ctx *ctx, uint8_t out[32]);
void sha256_hash(uint8_t out[32], const uint8_t *data, size_t len);

void hmac_sha256(uint8_t out[32], const uint8_t *key, size_t key_len,
                 const uint8_t *msg, size_t msg_len);

void hkdf_sha256(uint8_t *okm, size_t okm_len,
                 const uint8_t *salt, size_t salt_len,
                 const uint8_t *ikm, size_t ikm_len,
                 const uint8_t *info, size_t info_len);

#endif
