#ifndef CTR_DRBG_HPP
#define CTR_DRBG_HPP

#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "aes.h"
}

namespace glorp::crypto {

// NIST SP 800-90A Rev 1 AES-128 CTR_DRBG with Derivation Function.
// Internal state: 16-byte Key + 16-byte V + 8-byte reseed_counter + flags (48 bytes).
class CtrDrbgAes128 {
public:
    static constexpr size_t kBlockLen = 16;
    static constexpr size_t kKeyLen = 16;
    static constexpr size_t kSeedLen = kBlockLen + kKeyLen; // 32 bytes

    CtrDrbgAes128();

    void instantiate(const uint8_t* entropy, size_t entropy_len,
                     const uint8_t* nonce, size_t nonce_len,
                     const uint8_t* personalization, size_t pers_len);

    void reseed(const uint8_t* entropy, size_t entropy_len,
                const uint8_t* additional_input, size_t add_len);

    bool generate(uint8_t* out, size_t out_len,
                  const uint8_t* additional_input, size_t add_len);

    uint64_t reseed_counter() const { return reseed_counter_; }
    void snapshot_state(uint8_t out_key[16], uint8_t out_v[16]) const;

private:
    uint8_t key_[kKeyLen];
    uint8_t v_[kBlockLen];
    uint64_t reseed_counter_;
    uint64_t flags_;

    void update(const uint8_t provided_data[kSeedLen]);
    static void block_cipher_df(const uint8_t* input, size_t input_len,
                                uint8_t output[kSeedLen]);
    static void bcc(const uint8_t key[kKeyLen], const uint8_t* data,
                    size_t data_len, uint8_t out_block[kBlockLen]);
    static void increment_be128(uint8_t v[kBlockLen]);
};

static_assert(sizeof(CtrDrbgAes128) == 48, "Expected 48-byte internal state");

} // namespace glorp::crypto

#endif // CTR_DRBG_HPP
