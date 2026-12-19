#ifndef BIP32_HASH_H
#define BIP32_HASH_H

#include <stdint.h>
#include <stddef.h>

void sha256(const uint8_t *data, size_t len, uint8_t out[32]);
void hash160(const uint8_t *data, size_t len, uint8_t out[20]);
void sha256d_4(const uint8_t *data, size_t len, uint8_t out[4]);

void pbkdf2_hmac_sha512(
    const uint8_t *pass, size_t pass_len,
    const uint8_t *salt, size_t salt_len,
    uint32_t iterations,
    uint8_t *dk, size_t dk_len
);

size_t base58check_encode(const uint8_t *payload, size_t len, char *out, size_t out_cap);
int base58check_decode(const char *str, size_t str_len, uint8_t *out, size_t *out_len);

#endif
