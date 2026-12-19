#include "gift128.hpp"

extern "C" {

// Provide freestanding memcpy/memset in case LLVM emits libcalls for bulk operations
void* memcpy(void* dst, const void* src, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    const uint8_t* s = (const uint8_t*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    uint8_t* d = (uint8_t*)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

} // extern "C"

static inline uint64_t fnv1a_u64(uint64_t h, uint64_t v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffu;
        h *= 1099511628211ULL;
    }
    return h;
}

static inline uint64_t fnv1a_bytes(uint64_t h, const uint8_t* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static uint8_t g_ad[256];
static uint8_t g_pt[2048];
static uint8_t g_ct[2048];
static uint8_t g_dec[2048];

static bool verify_kat() {
    // 1. GIFT-128 single-block encrypt/decrypt invertibility test
    const uint8_t k0[16] = {0};
    const uint8_t p0[16] = {0};
    uint8_t c0[16], d0[16];
    Gift128Key ks;
    gift128_init_key(&ks, k0);
    gift128_encrypt_block(&ks, p0, c0);
    gift128_decrypt_block(&ks, c0, d0);
    for (int i = 0; i < 16; i++) {
        if (d0[i] != p0[i]) return false;
    }

    // Check against non-zero key & plaintext invertibility
    uint8_t k1[16], p1[16], c1[16], d1[16];
    for (int i = 0; i < 16; i++) {
        k1[i] = (uint8_t)(0x10 + i * 7);
        p1[i] = (uint8_t)(0xa5 ^ (i * 13));
    }
    gift128_init_key(&ks, k1);
    gift128_encrypt_block(&ks, p1, c1);
    gift128_decrypt_block(&ks, c1, d1);
    for (int i = 0; i < 16; i++) {
        if (d1[i] != p1[i]) return false;
    }

    // 2. GIFT-COFB AEAD roundtrip across empty, partial, and multi-block messages
    const uint8_t nonce[16] = {
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f
    };
    const size_t ad_lens[4] = {0, 7, 16, 37};
    const size_t pt_lens[4] = {0, 11, 16, 53};

    for (int t = 0; t < 4; t++) {
        size_t alen = ad_lens[t];
        size_t plen = pt_lens[t];
        for (size_t i = 0; i < alen; i++) g_ad[i] = (uint8_t)(i * 3 + 1);
        for (size_t i = 0; i < plen; i++) g_pt[i] = (uint8_t)(i * 5 + 7);

        uint8_t tag[16];
        gift_cofb_encrypt(k1, nonce, g_ad, alen, g_pt, plen, g_ct, tag);
        if (!gift_cofb_decrypt(k1, nonce, g_ad, alen, g_ct, plen, tag, g_dec)) {
            return false;
        }
        for (size_t i = 0; i < plen; i++) {
            if (g_dec[i] != g_pt[i]) return false;
        }

        // Tamper detection: flipping 1 bit in tag must fail authentication
        uint8_t bad_tag[16];
        __builtin_memcpy(bad_tag, tag, 16);
        bad_tag[0] ^= 0x01;
        if (gift_cofb_decrypt(k1, nonce, g_ad, alen, g_ct, plen, bad_tag, g_dec)) {
            return false;
        }

        // Flipping 1 bit in ciphertext (when non-empty) must fail authentication
        if (plen > 0) {
            g_ct[plen - 1] ^= 0x80;
            bool ok = gift_cofb_decrypt(k1, nonce, g_ad, alen, g_ct, plen, tag, g_dec);
            g_ct[plen - 1] ^= 0x80;
            if (ok) return false;
        }
    }

    return true;
}

extern "C" uint64_t benchmark() {
    if (!verify_kat()) {
        return 0xDEAD0001ULL;
    }

    uint64_t acc = 14695981039346656037ULL;
    uint64_t rng = 0x6a09e667f3bcc908ULL;

    for (size_t i = 0; i < sizeof(g_ad); i++) {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
        g_ad[i] = (uint8_t)(rng >> 32);
    }
    for (size_t i = 0; i < sizeof(g_pt); i++) {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
        g_pt[i] = (uint8_t)(rng >> 24);
    }

    uint8_t key[16], nonce[16], tag[16];
    for (int round = 0; round < 16; round++) {
        for (int i = 0; i < 16; i++) {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            key[i] = (uint8_t)(rng >> 40);
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            nonce[i] = (uint8_t)(rng >> 40);
        }

        size_t alen = (size_t)(13 + round * 15);
        size_t plen = (size_t)(128 + round * 119);
        gift_cofb_encrypt(key, nonce, g_ad, alen, g_pt, plen, g_ct, tag);
        if (!gift_cofb_decrypt(key, nonce, g_ad, alen, g_ct, plen, tag, g_dec)) {
            return 0xDEAD0002ULL;
        }
        for (size_t i = 0; i < plen; i++) {
            if (g_dec[i] != g_pt[i]) return 0xDEAD0003ULL;
        }

        acc = fnv1a_bytes(acc, g_ct, plen);
        acc = fnv1a_bytes(acc, tag, 16);
        acc = fnv1a_u64(acc, (uint64_t)plen);
    }

    return acc;
}
