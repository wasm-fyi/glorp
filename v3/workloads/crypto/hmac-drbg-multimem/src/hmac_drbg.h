#ifndef HMAC_DRBG_H
#define HMAC_DRBG_H

#include <stddef.h>
#include <stdint.h>

/* Multi-memory private bank functions implemented in src/drbg_mem1.wat */
void mm_drbg_zeroize(void);
void mm_drbg_write_k(const uint8_t *src32);
void mm_drbg_read_k(uint8_t *dst32);
void mm_drbg_write_v(const uint8_t *src32);
void mm_drbg_read_v(uint8_t *dst32);
void mm_drbg_set_counter(uint64_t cnt);
uint64_t mm_drbg_get_counter(void);
void mm_drbg_load_entropy(int32_t slot, uint8_t *dst, int32_t len);

/* SHA-256 & HMAC-SHA256 primitives */
typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t data[64];
    size_t datalen;
} Sha256Ctx;

void sha256_init(Sha256Ctx *ctx);
void sha256_update(Sha256Ctx *ctx, const uint8_t *data, size_t len);
void sha256_final(Sha256Ctx *ctx, uint8_t out[32]);

void hmac_sha256(const uint8_t *key, size_t key_len,
                 const uint8_t *msg, size_t msg_len,
                 uint8_t out[32]);

/* Multi-segment HMAC-SHA256 for DRBG Update */
typedef struct {
    const uint8_t *ptr;
    size_t len;
} HmacSlice;

void hmac_sha256_slices(const uint8_t key[32],
                        const HmacSlice *slices, size_t num_slices,
                        uint8_t out[32]);

/* NIST SP 800-90A HMAC_DRBG_SHA256 operating on private multi-memory (K, V) */
void hmac_drbg_instantiate(const uint8_t *entropy, size_t entropy_len,
                           const uint8_t *nonce, size_t nonce_len,
                           const uint8_t *pers, size_t pers_len);

void hmac_drbg_reseed(const uint8_t *entropy, size_t entropy_len,
                      const uint8_t *add_input, size_t add_len);

int hmac_drbg_generate(uint8_t *out, size_t out_len,
                       const uint8_t *add_input, size_t add_len);

#endif /* HMAC_DRBG_H */
