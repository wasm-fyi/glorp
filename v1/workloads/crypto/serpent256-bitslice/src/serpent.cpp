#include "serpent.hpp"

namespace glorp {
namespace {

constexpr uint32_t PHI = 0x9e3779b9U;

[[gnu::always_inline]] inline uint32_t rotl32(uint32_t x, unsigned n) noexcept {
    return (x << n) | (x >> (32U - n));
}

[[gnu::always_inline]] inline uint32_t rotr32(uint32_t x, unsigned n) noexcept {
    return (x >> n) | (x << (32U - n));
}

[[gnu::always_inline]] inline uint32_t load_le32(const uint8_t* p) noexcept {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8U) |
           (static_cast<uint32_t>(p[2]) << 16U) |
           (static_cast<uint32_t>(p[3]) << 24U);
}

[[gnu::always_inline]] inline void store_le32(uint8_t* p, uint32_t v) noexcept {
    p[0] = static_cast<uint8_t>(v);
    p[1] = static_cast<uint8_t>(v >> 8U);
    p[2] = static_cast<uint8_t>(v >> 16U);
    p[3] = static_cast<uint8_t>(v >> 24U);
}

// 8 Osvik-style pure boolean 4x32 bitsliced forward S-boxes (zero table lookups).
inline void sbox0(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r3 ^= r0; r4 = r1; r1 &= r3; r4 ^= r2; r1 ^= r0; r0 |= r3;
    r0 ^= r4; r4 ^= r3; r3 ^= r2; r2 |= r1; r2 ^= r4; r4 = ~r4;
    r4 |= r1; r1 ^= r3; r1 ^= r4; r3 |= r0; r1 ^= r3; r4 ^= r3;
    a = r1; b = r4; c = r2; d = r0;
}

inline void sbox1(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = ~a, r1 = b, r2 = ~c, r3 = d, r4;
    r4 = r0; r0 &= r1; r2 ^= r0; r0 |= r3;
    r3 ^= r2; r1 ^= r0; r0 ^= r4; r4 |= r1; r1 ^= r3; r2 |= r0;
    r2 &= r4; r0 ^= r1; r1 &= r2; r1 ^= r0; r0 &= r2; r0 ^= r4;
    a = r2; b = r0; c = r3; d = r1;
}

inline void sbox2(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r0; r0 &= r2; r0 ^= r3; r2 ^= r1; r2 ^= r0; r3 |= r4;
    r3 ^= r1; r4 ^= r2; r1 = r3; r3 |= r4; r3 ^= r0; r0 &= r1;
    r4 ^= r0; r1 ^= r3; r1 ^= r4; r4 = ~r4;
    a = r2; b = r3; c = r1; d = r4;
}

inline void sbox3(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r0; r0 |= r3; r3 ^= r1; r1 &= r4; r4 ^= r2; r2 ^= r3;
    r3 &= r0; r4 |= r1; r3 ^= r4; r0 ^= r1; r4 &= r0; r1 ^= r3;
    r4 ^= r2; r1 |= r0; r1 ^= r2; r0 ^= r3; r2 = r1; r1 |= r3; r1 ^= r0;
    a = r1; b = r2; c = r3; d = r4;
}

inline void sbox4(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r1 ^= r3; r3 = ~r3; r2 ^= r3; r3 ^= r0; r4 = r1; r1 &= r3;
    r1 ^= r2; r4 ^= r3; r0 ^= r4; r2 &= r4; r2 ^= r0; r0 &= r1;
    r3 ^= r0; r4 |= r1; r4 ^= r0; r0 |= r3; r0 ^= r2; r2 &= r3;
    r0 = ~r0; r4 ^= r2;
    a = r1; b = r4; c = r0; d = r3;
}

inline void sbox5(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r0 ^= r1; r1 ^= r3; r3 = ~r3; r4 = r1; r1 &= r0; r2 ^= r3;
    r1 ^= r2; r2 |= r4; r4 ^= r3; r3 &= r1; r3 ^= r0; r4 ^= r1;
    r4 ^= r2; r2 ^= r0; r0 &= r3; r2 = ~r2; r0 ^= r4; r4 |= r3; r2 ^= r4;
    a = r1; b = r3; c = r0; d = r2;
}

inline void sbox6(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r2 = ~r2; r4 = r3; r3 &= r0; r0 ^= r4; r3 ^= r2; r2 |= r4;
    r1 ^= r3; r2 ^= r0; r0 |= r1; r2 ^= r1; r4 ^= r0; r0 |= r3;
    r0 ^= r2; r4 ^= r3; r4 ^= r0; r3 = ~r3; r2 &= r4; r2 ^= r3;
    a = r0; b = r1; c = r4; d = r2;
}

inline void sbox7(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r1; r1 |= r2; r1 ^= r3; r4 ^= r2; r2 ^= r1; r3 |= r4;
    r3 &= r0; r4 ^= r2; r3 ^= r1; r1 |= r4; r1 ^= r0; r0 |= r4;
    r0 ^= r2; r1 ^= r4; r2 ^= r1; r1 &= r0; r1 ^= r4; r2 = ~r2;
    r2 |= r0; r4 ^= r2;
    a = r4; b = r3; c = r1; d = r0;
}

// 8 pure boolean 4x32 bitsliced inverse S-boxes.
inline void inv_sbox0(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = ~c, r3 = d, r4;
    r4 = r1; r1 |= r0; r4 = ~r4; r1 ^= r2; r2 |= r4;
    r1 ^= r3; r0 ^= r4; r2 ^= r0; r0 &= r3; r4 ^= r0; r0 |= r1;
    r0 ^= r2; r3 ^= r4; r2 ^= r1; r3 ^= r0; r3 ^= r1; r2 &= r3; r4 ^= r2;
    a = r0; b = r4; c = r1; d = r3;
}

inline void inv_sbox1(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r1; r1 ^= r3; r3 &= r1; r4 ^= r2; r3 ^= r0; r0 |= r1;
    r2 ^= r3; r0 ^= r4; r0 |= r2; r1 ^= r3; r0 ^= r1; r1 |= r3;
    r1 ^= r0; r4 = ~r4; r4 ^= r1; r1 |= r0; r1 ^= r0; r1 |= r4; r3 ^= r1;
    a = r4; b = r0; c = r3; d = r2;
}

inline void inv_sbox2(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r2 ^= r3; r3 ^= r0; r4 = r3; r3 &= r2; r3 ^= r1; r1 |= r2;
    r1 ^= r4; r4 &= r3; r2 ^= r3; r4 &= r0; r4 ^= r2; r2 &= r1;
    r2 |= r0; r3 = ~r3; r2 ^= r3; r0 ^= r3; r0 &= r1; r3 ^= r4; r3 ^= r0;
    a = r1; b = r4; c = r2; d = r3;
}

inline void inv_sbox3(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    const uint32_t r0 = a, r1 = b, r2 = c, r3 = d;
    const uint32_t t01 = r0 & r1, t02 = r0 & r2, t12 = r1 & r2;
    const uint32_t t03 = r0 & r3, t13 = r1 & r3, t23 = r2 & r3;
    const uint32_t t012 = t01 & r2, t013 = t01 & r3, t023 = t02 & r3, t123 = t12 & r3;
    a = r0 ^ r2 ^ t12 ^ r3 ^ t03 ^ t13 ^ t123;
    b = r1 ^ r2 ^ t12 ^ t012 ^ r3 ^ t03 ^ t023 ^ t123;
    c = t01 ^ t02 ^ t12 ^ t03 ^ t13 ^ t013 ^ t23 ^ t023;
    d = r0 ^ r1 ^ r2 ^ t02 ^ t012 ^ t03 ^ t013 ^ t23;
}

inline void inv_sbox4(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r2; r2 &= r3; r2 ^= r1; r1 |= r3; r1 &= r0; r4 ^= r2;
    r4 ^= r1; r1 &= r2; r0 = ~r0; r3 ^= r4; r1 ^= r3; r3 &= r0;
    r3 ^= r2; r0 ^= r1; r2 &= r0; r3 ^= r0; r2 ^= r4; r2 |= r3;
    r3 ^= r0; r2 ^= r1;
    a = r0; b = r3; c = r2; d = r4;
}

inline void inv_sbox5(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = ~b, r2 = c, r3 = d, r4;
    r4 = r3; r2 ^= r1; r3 |= r0; r3 ^= r2; r2 |= r1;
    r2 &= r0; r4 ^= r3; r2 ^= r4; r4 |= r0; r4 ^= r1; r1 &= r2;
    r1 ^= r3; r4 ^= r2; r3 &= r4; r4 ^= r1; r3 ^= r4; r4 = ~r4; r3 ^= r0;
    a = r1; b = r4; c = r3; d = r2;
}

inline void inv_sbox6(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r0 ^= r2; r4 = r2; r2 &= r0; r4 ^= r3; r2 = ~r2; r3 ^= r1;
    r2 ^= r3; r4 |= r0; r0 ^= r2; r3 ^= r4; r4 ^= r1; r1 &= r3;
    r1 ^= r0; r0 ^= r3; r0 |= r2; r3 ^= r1; r4 ^= r0;
    a = r1; b = r2; c = r4; d = r3;
}

inline void inv_sbox7(uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    uint32_t r0 = a, r1 = b, r2 = c, r3 = d, r4;
    r4 = r2; r2 ^= r0; r0 &= r3; r4 |= r3; r2 = ~r2; r3 ^= r1;
    r1 |= r0; r0 ^= r2; r2 &= r4; r3 &= r4; r1 ^= r2; r2 ^= r0;
    r0 |= r2; r4 ^= r1; r0 ^= r3; r3 ^= r4; r4 |= r0; r3 ^= r2; r4 ^= r2;
    a = r3; b = r0; c = r1; d = r4;
}

inline void apply_sbox(unsigned idx, uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    switch (idx & 7U) {
        case 0: sbox0(a, b, c, d); break;
        case 1: sbox1(a, b, c, d); break;
        case 2: sbox2(a, b, c, d); break;
        case 3: sbox3(a, b, c, d); break;
        case 4: sbox4(a, b, c, d); break;
        case 5: sbox5(a, b, c, d); break;
        case 6: sbox6(a, b, c, d); break;
        default: sbox7(a, b, c, d); break;
    }
}

inline void apply_inv_sbox(unsigned idx, uint32_t& a, uint32_t& b, uint32_t& c, uint32_t& d) noexcept {
    switch (idx & 7U) {
        case 0: inv_sbox0(a, b, c, d); break;
        case 1: inv_sbox1(a, b, c, d); break;
        case 2: inv_sbox2(a, b, c, d); break;
        case 3: inv_sbox3(a, b, c, d); break;
        case 4: inv_sbox4(a, b, c, d); break;
        case 5: inv_sbox5(a, b, c, d); break;
        case 6: inv_sbox6(a, b, c, d); break;
        default: inv_sbox7(a, b, c, d); break;
    }
}

[[gnu::always_inline]] inline void linear_transform(uint32_t& x0, uint32_t& x1, uint32_t& x2, uint32_t& x3) noexcept {
    x0 = rotl32(x0, 13);
    x2 = rotl32(x2, 3);
    x1 ^= x0 ^ x2;
    x3 ^= x2 ^ (x0 << 3U);
    x1 = rotl32(x1, 1);
    x3 = rotl32(x3, 7);
    x0 ^= x1 ^ x3;
    x2 ^= x3 ^ (x1 << 7U);
    x0 = rotl32(x0, 5);
    x2 = rotl32(x2, 22);
}

[[gnu::always_inline]] inline void inv_linear_transform(uint32_t& x0, uint32_t& x1, uint32_t& x2, uint32_t& x3) noexcept {
    x2 = rotr32(x2, 22);
    x0 = rotr32(x0, 5);
    x2 ^= x3 ^ (x1 << 7U);
    x0 ^= x1 ^ x3;
    x3 = rotr32(x3, 7);
    x1 = rotr32(x1, 1);
    x3 ^= x2 ^ (x0 << 3U);
    x1 ^= x0 ^ x2;
    x2 = rotr32(x2, 3);
    x0 = rotr32(x0, 13);
}

inline void increment_ctr_be(uint8_t ctr[16]) noexcept {
    for (int i = 15; i >= 0; --i) {
        if (++ctr[i] != 0) break;
    }
}

} // namespace

void Serpent256::expand_key(const uint8_t key[KEY_BYTES]) noexcept {
    uint32_t w[8 + SUBKEY_WORDS];
    for (size_t i = 0; i < 8; ++i) {
        w[i] = load_le32(key + i * 4);
    }
    for (size_t i = 0; i < SUBKEY_WORDS; ++i) {
        const uint32_t t = w[i] ^ w[i + 3] ^ w[i + 5] ^ w[i + 7] ^ PHI ^ static_cast<uint32_t>(i);
        w[i + 8] = rotl32(t, 11);
    }
    for (size_t r = 0; r <= NUM_ROUNDS; ++r) {
        uint32_t a = w[8 + r * 4 + 0];
        uint32_t b = w[8 + r * 4 + 1];
        uint32_t c = w[8 + r * 4 + 2];
        uint32_t d = w[8 + r * 4 + 3];
        const unsigned sbox_idx = static_cast<unsigned>((35U - r) & 7U);
        apply_sbox(sbox_idx, a, b, c, d);
        subkeys_[r * 4 + 0] = a;
        subkeys_[r * 4 + 1] = b;
        subkeys_[r * 4 + 2] = c;
        subkeys_[r * 4 + 3] = d;
    }
}

void Serpent256::encrypt_block(const uint8_t in[BLOCK_BYTES], uint8_t out[BLOCK_BYTES]) const noexcept {
    uint32_t x0 = load_le32(in + 0);
    uint32_t x1 = load_le32(in + 4);
    uint32_t x2 = load_le32(in + 8);
    uint32_t x3 = load_le32(in + 12);

    for (unsigned r = 0; r < NUM_ROUNDS - 1; ++r) {
        x0 ^= subkeys_[r * 4 + 0];
        x1 ^= subkeys_[r * 4 + 1];
        x2 ^= subkeys_[r * 4 + 2];
        x3 ^= subkeys_[r * 4 + 3];
        apply_sbox(r, x0, x1, x2, x3);
        linear_transform(x0, x1, x2, x3);
    }

    // Final round (round 31): S7 followed by K32 whitening
    x0 ^= subkeys_[31 * 4 + 0];
    x1 ^= subkeys_[31 * 4 + 1];
    x2 ^= subkeys_[31 * 4 + 2];
    x3 ^= subkeys_[31 * 4 + 3];
    sbox7(x0, x1, x2, x3);
    x0 ^= subkeys_[32 * 4 + 0];
    x1 ^= subkeys_[32 * 4 + 1];
    x2 ^= subkeys_[32 * 4 + 2];
    x3 ^= subkeys_[32 * 4 + 3];

    store_le32(out + 0, x0);
    store_le32(out + 4, x1);
    store_le32(out + 8, x2);
    store_le32(out + 12, x3);
}

void Serpent256::decrypt_block(const uint8_t in[BLOCK_BYTES], uint8_t out[BLOCK_BYTES]) const noexcept {
    uint32_t x0 = load_le32(in + 0) ^ subkeys_[32 * 4 + 0];
    uint32_t x1 = load_le32(in + 4) ^ subkeys_[32 * 4 + 1];
    uint32_t x2 = load_le32(in + 8) ^ subkeys_[32 * 4 + 2];
    uint32_t x3 = load_le32(in + 12) ^ subkeys_[32 * 4 + 3];

    inv_sbox7(x0, x1, x2, x3);
    x0 ^= subkeys_[31 * 4 + 0];
    x1 ^= subkeys_[31 * 4 + 1];
    x2 ^= subkeys_[31 * 4 + 2];
    x3 ^= subkeys_[31 * 4 + 3];

    for (int r = static_cast<int>(NUM_ROUNDS) - 2; r >= 0; --r) {
        inv_linear_transform(x0, x1, x2, x3);
        apply_inv_sbox(static_cast<unsigned>(r), x0, x1, x2, x3);
        x0 ^= subkeys_[r * 4 + 0];
        x1 ^= subkeys_[r * 4 + 1];
        x2 ^= subkeys_[r * 4 + 2];
        x3 ^= subkeys_[r * 4 + 3];
    }

    store_le32(out + 0, x0);
    store_le32(out + 4, x1);
    store_le32(out + 8, x2);
    store_le32(out + 12, x3);
}

void Serpent256::ctr_crypt(const uint8_t nonce_iv[BLOCK_BYTES],
                           const uint8_t* in,
                           uint8_t* out,
                           size_t len) const noexcept {
    uint8_t ctr[BLOCK_BYTES];
    uint8_t keystream[BLOCK_BYTES];
    for (size_t i = 0; i < BLOCK_BYTES; ++i) {
        ctr[i] = nonce_iv[i];
    }

    size_t offset = 0;
    while (offset + BLOCK_BYTES <= len) {
        encrypt_block(ctr, keystream);
        for (size_t i = 0; i < BLOCK_BYTES; ++i) {
            out[offset + i] = in[offset + i] ^ keystream[i];
        }
        increment_ctr_be(ctr);
        offset += BLOCK_BYTES;
    }

    if (offset < len) {
        encrypt_block(ctr, keystream);
        const size_t rem = len - offset;
        for (size_t i = 0; i < rem; ++i) {
            out[offset + i] = in[offset + i] ^ keystream[i];
        }
    }
}

} // namespace glorp
