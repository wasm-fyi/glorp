#pragma once

#include <stddef.h>
#include <stdint.h>

namespace glorp {

/// 32-round Serpent-256 bitsliced block cipher (pure boolean 4x32 S-boxes, zero LUTs).
class Serpent256 {
public:
    static constexpr size_t KEY_BYTES = 32;
    static constexpr size_t BLOCK_BYTES = 16;
    static constexpr size_t NUM_ROUNDS = 32;
    static constexpr size_t SUBKEY_WORDS = (NUM_ROUNDS + 1) * 4; // 132 words

    void expand_key(const uint8_t key[KEY_BYTES]) noexcept;

    void encrypt_block(const uint8_t in[BLOCK_BYTES], uint8_t out[BLOCK_BYTES]) const noexcept;
    void decrypt_block(const uint8_t in[BLOCK_BYTES], uint8_t out[BLOCK_BYTES]) const noexcept;

    void ctr_crypt(const uint8_t nonce_iv[BLOCK_BYTES],
                   const uint8_t* in,
                   uint8_t* out,
                   size_t len) const noexcept;

private:
    uint32_t subkeys_[SUBKEY_WORDS];
};

} // namespace glorp
