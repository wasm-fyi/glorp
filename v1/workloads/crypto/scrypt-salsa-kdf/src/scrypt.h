#ifndef GLORP_SCRYPT_H
#define GLORP_SCRYPT_H

#include <stddef.h>
#include <stdint.h>

int scrypt_kdf(const uint8_t *passwd, size_t passwd_len,
               const uint8_t *salt, size_t salt_len,
               uint32_t N, uint32_t r, uint32_t p,
               uint8_t *buf, size_t buf_len);

#endif
