#include "serpent.hpp"

#include <stddef.h>
#include <stdint.h>

namespace {

using glorp::Serpent256;

constexpr size_t MAX_BUF = 16384;
uint8_t g_pt[MAX_BUF];
uint8_t g_ct[MAX_BUF];
uint8_t g_dec[MAX_BUF];

inline uint64_t mix64(uint64_t h, uint64_t x) noexcept {
    h ^= x;
    h *= 0x100000001b3ULL;
    h ^= h >> 33U;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33U;
    return h;
}

uint64_t fold_bytes(uint64_t h, const uint8_t* p, size_t n) noexcept {
    size_t i = 0;
    while (i + 8 <= n) {
        const uint64_t v =
            static_cast<uint64_t>(p[i + 0]) |
            (static_cast<uint64_t>(p[i + 1]) << 8U) |
            (static_cast<uint64_t>(p[i + 2]) << 16U) |
            (static_cast<uint64_t>(p[i + 3]) << 24U) |
            (static_cast<uint64_t>(p[i + 4]) << 32U) |
            (static_cast<uint64_t>(p[i + 5]) << 40U) |
            (static_cast<uint64_t>(p[i + 6]) << 48U) |
            (static_cast<uint64_t>(p[i + 7]) << 56U);
        h = mix64(h, v);
        i += 8;
    }
    while (i < n) {
        h = mix64(h, static_cast<uint64_t>(p[i]));
        ++i;
    }
    return h;
}

bool bytes_eq(const uint8_t* a, const uint8_t* b, size_t n) noexcept {
    uint8_t diff = 0;
    for (size_t i = 0; i < n; ++i) {
        diff |= static_cast<uint8_t>(a[i] ^ b[i]);
    }
    return diff == 0;
}

void fill_pattern(uint8_t* dst, size_t n, uint64_t seed) noexcept {
    uint64_t s = seed;
    for (size_t i = 0; i < n; ++i) {
        s += 0x9e3779b97f4a7c15ULL;
        uint64_t z = s;
        z = (z ^ (z >> 30U)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27U)) * 0x94d049bb133111ebULL;
        z ^= z >> 31U;
        dst[i] = static_cast<uint8_t>(z >> 24U);
    }
}

bool verify_kat_vectors() noexcept {
    // KAT 1: NESSIE Serpent-256 all-zero key & plaintext vector (LE byte layout)
    static constexpr uint8_t k0[32] = {};
    static constexpr uint8_t p0[16] = {};
    static constexpr uint8_t expected0[16] = {
        0x49, 0x67, 0x2b, 0xa8, 0x98, 0xd9, 0x8d, 0xf9,
        0x50, 0x19, 0x18, 0x04, 0x45, 0x49, 0x10, 0x89,
    };

    // KAT 2: Incremental 256-bit key 00..1f, plaintext 00..0f
    uint8_t k1[32];
    uint8_t p1[16];
    for (size_t i = 0; i < 32; ++i) k1[i] = static_cast<uint8_t>(i);
    for (size_t i = 0; i < 16; ++i) p1[i] = static_cast<uint8_t>(i);
    static constexpr uint8_t expected1[16] = {
        0xde, 0x26, 0x9f, 0xf8, 0x33, 0xe4, 0x32, 0xb8,
        0x5b, 0x2e, 0x88, 0xd2, 0x70, 0x1c, 0xe7, 0x5c,
    };

    Serpent256 ctx;
    uint8_t ct[16];
    uint8_t dec[16];

    ctx.expand_key(k0);
    ctx.encrypt_block(p0, ct);
    if (!bytes_eq(ct, expected0, 16)) return false;
    ctx.decrypt_block(ct, dec);
    if (!bytes_eq(dec, p0, 16)) return false;

    ctx.expand_key(k1);
    ctx.encrypt_block(p1, ct);
    if (!bytes_eq(ct, expected1, 16)) return false;
    ctx.decrypt_block(ct, dec);
    if (!bytes_eq(dec, p1, 16)) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark() {
    if (!verify_kat_vectors()) {
        return 0xdead000100000001ULL;
    }

    uint64_t digest = 0xcbf29ce484222325ULL;
    Serpent256 ctx;

    // Phase 1: ECB encrypt/decrypt avalanche and round-trip verification across 32 keys
    uint8_t key[32];
    uint8_t blk[16];
    uint8_t ct_blk[16];
    uint8_t dec_blk[16];
    for (unsigned i = 0; i < 32; ++i) {
        fill_pattern(key, 32, 0x243f6a8885a308d3ULL ^ (static_cast<uint64_t>(i) * 0x9e3779b97f4a7c15ULL));
        fill_pattern(blk, 16, 0x13198a2e03707344ULL ^ (static_cast<uint64_t>(i) * 0xbf58476d1ce4e5b9ULL));
        ctx.expand_key(key);
        ctx.encrypt_block(blk, ct_blk);
        ctx.decrypt_block(ct_blk, dec_blk);
        if (!bytes_eq(dec_blk, blk, 16)) {
            return 0xdead000200000000ULL | i;
        }
        digest = fold_bytes(digest, ct_blk, 16);
    }

    // Phase 2: Serpent-256 CTR mode across varied buffer lengths (including non-block tails)
    static constexpr size_t LENS[5] = {64, 255, 1029, 4096, 16384};
    uint8_t iv[16];
    for (size_t t = 0; t < 5; ++t) {
        const size_t len = LENS[t];
        fill_pattern(key, 32, 0xa4093822299f31d0ULL + t * 17ULL);
        fill_pattern(iv, 16, 0x082efa98ec4e6c89ULL + t * 31ULL);
        // Set low bytes near 0xffff to exercise multi-byte big-endian counter carry
        iv[14] = 0xffU;
        iv[15] = 0xfcU;
        fill_pattern(g_pt, len, 0x452821e638d01377ULL ^ (t * 0x94d049bb133111ebULL));

        ctx.expand_key(key);
        ctx.ctr_crypt(iv, g_pt, g_ct, len);
        ctx.ctr_crypt(iv, g_ct, g_dec, len);
        if (!bytes_eq(g_dec, g_pt, len)) {
            return 0xdead000300000000ULL | static_cast<uint64_t>(t);
        }
        digest = fold_bytes(digest, g_ct, len);
    }

    return digest;
}
