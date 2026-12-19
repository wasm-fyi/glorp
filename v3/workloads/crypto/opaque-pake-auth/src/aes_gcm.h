#ifndef AES_GCM_H
#define AES_GCM_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

void aes128_gcm_seal(
    const uint8_t key[16],
    const uint8_t iv[12],
    const uint8_t *aad, size_t aad_len,
    const uint8_t *pt, size_t pt_len,
    uint8_t *ct,
    uint8_t tag[16]
);

bool aes128_gcm_open(
    const uint8_t key[16],
    const uint8_t iv[12],
    const uint8_t *aad, size_t aad_len,
    const uint8_t *ct, size_t ct_len,
    const uint8_t tag[16],
    uint8_t *pt
);

#endif
