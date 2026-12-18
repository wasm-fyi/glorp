#include "ctr_drbg.hpp"
#include "glorp_shim.h"

#include <string.h>

namespace glorp::crypto {

CtrDrbgAes128::CtrDrbgAes128() : reseed_counter_(0), flags_(0) {
    memset(key_, 0, sizeof(key_));
    memset(v_, 0, sizeof(v_));
}

void CtrDrbgAes128::increment_be128(uint8_t v[kBlockLen]) {
    for (int i = static_cast<int>(kBlockLen) - 1; i >= 0; --i) {
        if (++v[i] != 0) {
            break;
        }
    }
}

void CtrDrbgAes128::bcc(const uint8_t key[kKeyLen], const uint8_t* data,
                        size_t data_len, uint8_t out_block[kBlockLen]) {
    AES_ctx ctx;
    AES_init_ctx(&ctx, key);

    uint8_t chaining[kBlockLen];
    memset(chaining, 0, kBlockLen);

    uint8_t block[kBlockLen];
    for (size_t off = 0; off < data_len; off += kBlockLen) {
        for (size_t j = 0; j < kBlockLen; ++j) {
            block[j] = static_cast<uint8_t>(chaining[j] ^ data[off + j]);
        }
        AES_ECB_encrypt(&ctx, block);
        memcpy(chaining, block, kBlockLen);
    }
    memcpy(out_block, chaining, kBlockLen);
}

void CtrDrbgAes128::block_cipher_df(const uint8_t* input, size_t input_len,
                                    uint8_t output[kSeedLen]) {
    // S = L || N || input || 0x80 || 0x00... padded to multiple of 16 bytes
    const size_t s_min = 8 + input_len + 1;
    const size_t s_len = ((s_min + kBlockLen - 1) / kBlockLen) * kBlockLen;
    // Stack/heap buffer for IV (16 bytes) + S (s_len bytes)
    const size_t iv_s_len = kBlockLen + s_len;
    uint8_t* iv_s = static_cast<uint8_t*>(glorp_malloc(iv_s_len));
    memset(iv_s, 0, iv_s_len);

    uint8_t* s = iv_s + kBlockLen;
    const uint32_t l_val = static_cast<uint32_t>(input_len);
    const uint32_t n_val = static_cast<uint32_t>(kSeedLen);

    s[0] = static_cast<uint8_t>(l_val >> 24);
    s[1] = static_cast<uint8_t>(l_val >> 16);
    s[2] = static_cast<uint8_t>(l_val >> 8);
    s[3] = static_cast<uint8_t>(l_val);
    s[4] = static_cast<uint8_t>(n_val >> 24);
    s[5] = static_cast<uint8_t>(n_val >> 16);
    s[6] = static_cast<uint8_t>(n_val >> 8);
    s[7] = static_cast<uint8_t>(n_val);

    if (input_len > 0) {
        memcpy(s + 8, input, input_len);
    }
    s[8 + input_len] = 0x80;

    static constexpr uint8_t kDfKey[kKeyLen] = {
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f
    };

    uint8_t temp[kSeedLen];
    for (uint32_t i = 0; i < 2; ++i) {
        memset(iv_s, 0, kBlockLen);
        iv_s[0] = static_cast<uint8_t>(i >> 24);
        iv_s[1] = static_cast<uint8_t>(i >> 16);
        iv_s[2] = static_cast<uint8_t>(i >> 8);
        iv_s[3] = static_cast<uint8_t>(i);
        bcc(kDfKey, iv_s, iv_s_len, temp + i * kBlockLen);
    }
    glorp_free(iv_s);

    AES_ctx ctx;
    AES_init_ctx(&ctx, temp); // First 16 bytes = K
    uint8_t x[kBlockLen];
    memcpy(x, temp + kKeyLen, kBlockLen); // Next 16 bytes = X

    for (size_t i = 0; i < 2; ++i) {
        AES_ECB_encrypt(&ctx, x);
        memcpy(output + i * kBlockLen, x, kBlockLen);
    }
}

void CtrDrbgAes128::update(const uint8_t provided_data[kSeedLen]) {
    AES_ctx ctx;
    AES_init_ctx(&ctx, key_);

    uint8_t temp[kSeedLen];
    for (size_t i = 0; i < 2; ++i) {
        increment_be128(v_);
        uint8_t block[kBlockLen];
        memcpy(block, v_, kBlockLen);
        AES_ECB_encrypt(&ctx, block);
        memcpy(temp + i * kBlockLen, block, kBlockLen);
    }

    for (size_t i = 0; i < kSeedLen; ++i) {
        temp[i] ^= provided_data[i];
    }

    memcpy(key_, temp, kKeyLen);
    memcpy(v_, temp + kKeyLen, kBlockLen);
}

void CtrDrbgAes128::instantiate(const uint8_t* entropy, size_t entropy_len,
                                const uint8_t* nonce, size_t nonce_len,
                                const uint8_t* personalization, size_t pers_len) {
    const size_t total = entropy_len + nonce_len + pers_len;
    uint8_t* seed_in = static_cast<uint8_t*>(glorp_malloc(total > 0 ? total : 1));
    size_t pos = 0;
    if (entropy_len > 0) {
        memcpy(seed_in + pos, entropy, entropy_len);
        pos += entropy_len;
    }
    if (nonce_len > 0) {
        memcpy(seed_in + pos, nonce, nonce_len);
        pos += nonce_len;
    }
    if (pers_len > 0) {
        memcpy(seed_in + pos, personalization, pers_len);
        pos += pers_len;
    }

    uint8_t seed_material[kSeedLen];
    block_cipher_df(seed_in, total, seed_material);
    glorp_free(seed_in);

    memset(key_, 0, kKeyLen);
    memset(v_, 0, kBlockLen);
    update(seed_material);
    reseed_counter_ = 1;
    flags_ = 1;
}

void CtrDrbgAes128::reseed(const uint8_t* entropy, size_t entropy_len,
                           const uint8_t* additional_input, size_t add_len) {
    const size_t total = entropy_len + add_len;
    uint8_t* seed_in = static_cast<uint8_t*>(glorp_malloc(total > 0 ? total : 1));
    if (entropy_len > 0) {
        memcpy(seed_in, entropy, entropy_len);
    }
    if (add_len > 0) {
        memcpy(seed_in + entropy_len, additional_input, add_len);
    }

    uint8_t seed_material[kSeedLen];
    block_cipher_df(seed_in, total, seed_material);
    glorp_free(seed_in);

    update(seed_material);
    reseed_counter_ = 1;
}

bool CtrDrbgAes128::generate(uint8_t* out, size_t out_len,
                             const uint8_t* additional_input, size_t add_len) {
    if (flags_ == 0 || reseed_counter_ == 0) {
        return false;
    }

    uint8_t add_seed[kSeedLen];
    if (additional_input != nullptr && add_len > 0) {
        block_cipher_df(additional_input, add_len, add_seed);
        update(add_seed);
    } else {
        memset(add_seed, 0, kSeedLen);
    }

    AES_ctx ctx;
    AES_init_ctx(&ctx, key_);

    size_t off = 0;
    while (off < out_len) {
        increment_be128(v_);
        uint8_t block[kBlockLen];
        memcpy(block, v_, kBlockLen);
        AES_ECB_encrypt(&ctx, block);

        const size_t take = (out_len - off < kBlockLen) ? (out_len - off) : kBlockLen;
        memcpy(out + off, block, take);
        off += take;
    }

    update(add_seed);
    reseed_counter_ += 1;
    return true;
}

void CtrDrbgAes128::snapshot_state(uint8_t out_key[16], uint8_t out_v[16]) const {
    memcpy(out_key, key_, kKeyLen);
    memcpy(out_v, v_, kBlockLen);
}

} // namespace glorp::crypto
