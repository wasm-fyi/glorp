#ifndef CAMELLIA_H
#define CAMELLIA_H

#include <stdint.h>
#include <stddef.h>

#define CAMELLIA_BLOCK_SIZE 16u
#define CAMELLIA_KEY_SIZE   16u

typedef struct {
    uint64_t kw1, kw2, kw3, kw4;
    uint64_t ke1, ke2, ke3, ke4;
    uint64_t k[18];
} Camellia128Ctx;

void camellia128_init(Camellia128Ctx *ctx, const uint8_t key[16]);
void camellia128_encrypt_block(const Camellia128Ctx *ctx, const uint8_t in[16], uint8_t out[16]);
void camellia128_decrypt_block(const Camellia128Ctx *ctx, const uint8_t in[16], uint8_t out[16]);

/* CBC encryption/decryption (length must be a non-zero multiple of 16) */
void camellia128_cbc_encrypt(const Camellia128Ctx *ctx, const uint8_t iv[16],
                             const uint8_t *in, uint8_t *out, size_t len);
void camellia128_cbc_decrypt(const Camellia128Ctx *ctx, const uint8_t iv[16],
                             const uint8_t *in, uint8_t *out, size_t len);

/* CBC-MAC with ISO/IEC 9797-1 Padding Method 2 (0x80 || 0x00...) */
void camellia128_cbc_mac_iso9797_m2(const Camellia128Ctx *ctx,
                                    const uint8_t *msg, size_t len,
                                    uint8_t tag[16]);

/* Two-key / EMAC-style final encryption variant (DMAC/CBC-MAC with K2) */
void camellia128_cbc_mac_emac(const Camellia128Ctx *k1_ctx,
                              const Camellia128Ctx *k2_ctx,
                              const uint8_t *msg, size_t len,
                              uint8_t tag[16]);

#endif /* CAMELLIA_H */
