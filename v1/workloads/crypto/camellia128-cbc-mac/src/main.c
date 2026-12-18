#include "camellia.h"
#include <stdint.h>
#include <stddef.h>

static inline uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static void fill_bytes(uint8_t *dst, size_t len, uint64_t *rng) {
    uint64_t w = 0;
    for (size_t i = 0; i < len; i++) {
        if ((i & 7u) == 0) w = splitmix64(rng);
        dst[i] = (uint8_t)(w & 0xffu);
        w >>= 8;
    }
}

static inline uint64_t fnv1a_bytes(uint64_t h, const uint8_t *p, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static int eq_bytes(const uint8_t *a, const uint8_t *b, size_t len) {
    uint8_t diff = 0;
    for (size_t i = 0; i < len; i++) diff |= (uint8_t)(a[i] ^ b[i]);
    return diff == 0;
}

/* Verify RFC 3713 Appendix A Camellia-128 test vector */
static int verify_rfc3713_vector(void) {
    static const uint8_t key[16] = {
        0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef,
        0xfe, 0xdc, 0xba, 0x98, 0x76, 0x54, 0x32, 0x10
    };
    static const uint8_t pt[16] = {
        0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef,
        0xfe, 0xdc, 0xba, 0x98, 0x76, 0x54, 0x32, 0x10
    };
    static const uint8_t expected_ct[16] = {
        0x67, 0x67, 0x31, 0x38, 0x54, 0x96, 0x69, 0x73,
        0x08, 0x57, 0x06, 0x56, 0x48, 0xea, 0xbe, 0x43
    };

    Camellia128Ctx ctx;
    uint8_t ct[16];
    uint8_t dec[16];
    camellia128_init(&ctx, key);
    camellia128_encrypt_block(&ctx, pt, ct);
    if (!eq_bytes(ct, expected_ct, 16)) return 0;

    camellia128_decrypt_block(&ctx, ct, dec);
    if (!eq_bytes(dec, pt, 16)) return 0;

    /* Also verify all-zero key/plaintext test vector from CRYPTREC/RFC 3713 */
    static const uint8_t zero[16] = {0};
    static const uint8_t zero_ct[16] = {
        0x3d, 0x02, 0x80, 0x25, 0xb1, 0x56, 0x32, 0x7c,
        0x17, 0xf7, 0x62, 0xc1, 0xf2, 0xcb, 0xca, 0x71
    };
    camellia128_init(&ctx, zero);
    camellia128_encrypt_block(&ctx, zero, ct);
    if (!eq_bytes(ct, zero_ct, 16)) return 0;
    camellia128_decrypt_block(&ctx, ct, dec);
    if (!eq_bytes(dec, zero, 16)) return 0;

    return 1;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    if (!verify_rfc3713_vector()) {
        return 0xDEAD371300000001ULL;
    }

    static const size_t cbc_lengths[12] = {
        16, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024
    };
    static const size_t mac_lengths[16] = {
        0, 1, 7, 15, 16, 17, 31, 32, 47, 64, 95, 128, 255, 512, 777, 1024
    };

    uint64_t rng = 0x3713CA3E111A128ULL;
    uint8_t k1[16], k2[16], iv[16];
    uint8_t pt[1024], ct[1024], dec[1024];
    uint8_t tag1[16], tag2[16], tag_tampered[16];

    Camellia128Ctx ctx1, ctx2;
    uint64_t hash = 14695981039346656037ULL;
    uint64_t verified = 0;

    for (size_t epoch = 0; epoch < 8; epoch++) {
        fill_bytes(k1, 16, &rng);
        fill_bytes(k2, 16, &rng);
        camellia128_init(&ctx1, k1);
        camellia128_init(&ctx2, k2);

        /* CBC encrypt -> decrypt round-trip verification */
        for (size_t idx = 0; idx < 12; idx++) {
            size_t len = cbc_lengths[idx];
            fill_bytes(iv, 16, &rng);
            fill_bytes(pt, len, &rng);

            camellia128_cbc_encrypt(&ctx1, iv, pt, ct, len);
            for (size_t z = 0; z < len; z++) dec[z] = 0xA5u;
            camellia128_cbc_decrypt(&ctx1, iv, ct, dec, len);

            if (!eq_bytes(pt, dec, len)) {
                return 0xDEAD371300000002ULL;
            }
            verified++;
            hash = fnv1a_bytes(hash, ct, len);
        }

        /* CBC-MAC (ISO/IEC 9797-1 M2) + EMAC tag generation & tamper rejection */
        for (size_t idx = 0; idx < 16; idx++) {
            size_t len = mac_lengths[idx];
            fill_bytes(pt, len, &rng);

            camellia128_cbc_mac_iso9797_m2(&ctx1, pt, len, tag1);
            camellia128_cbc_mac_emac(&ctx1, &ctx2, pt, len, tag2);

            if (len > 0) {
                pt[len / 2u] ^= 0x40u;
                camellia128_cbc_mac_emac(&ctx1, &ctx2, pt, len, tag_tampered);
                if (eq_bytes(tag2, tag_tampered, 16)) {
                    return 0xDEAD371300000003ULL;
                }
                verified++;
            }

            hash = fnv1a_bytes(hash, tag1, 16);
            hash = fnv1a_bytes(hash, tag2, 16);
        }
    }

    return hash ^ (verified << 32);
}
