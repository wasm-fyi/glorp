#ifndef GIFT128_HPP
#define GIFT128_HPP

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

// 4x32-bit bitsliced GIFT-128 block cipher state packed into v128_t (S0, S1, S2, S3)
struct Gift128Key {
    uint32_t rk_u[40]; // U = k5||k4 XORed into S2
    uint32_t rk_v[40]; // V = k1||k0 XORed into S1
    uint32_t rk_c[40]; // Round constant XORed into S3
};

void gift128_init_key(Gift128Key* ks, const uint8_t key[16]);
void gift128_encrypt_block(const Gift128Key* ks, const uint8_t in[16], uint8_t out[16]);
void gift128_decrypt_block(const Gift128Key* ks, const uint8_t in[16], uint8_t out[16]);

// GIFT-COFB-128 AEAD (128-bit key, 128-bit nonce, 128-bit tag)
void gift_cofb_encrypt(
    const uint8_t key[16],
    const uint8_t nonce[16],
    const uint8_t* ad, size_t ad_len,
    const uint8_t* pt, size_t pt_len,
    uint8_t* ct,
    uint8_t tag[16]
);

bool gift_cofb_decrypt(
    const uint8_t key[16],
    const uint8_t nonce[16],
    const uint8_t* ad, size_t ad_len,
    const uint8_t* ct, size_t ct_len,
    const uint8_t tag[16],
    uint8_t* pt
);

#endif // GIFT128_HPP
