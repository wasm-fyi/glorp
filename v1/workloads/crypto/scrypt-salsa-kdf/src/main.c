#include "glorp_shim.h"
#include "scrypt.h"
#include "sha256.h"
#include <string.h>

static uint64_t mix64(uint64_t acc, uint64_t val) {
    acc ^= val;
    acc *= 0x9e3779b97f4a7c15ULL;
    acc ^= acc >> 30;
    acc *= 0xbf58476d1ce4e5b9ULL;
    acc ^= acc >> 27;
    return acc;
}

static int verify_rfc7914_vectors(void) {
    static const uint8_t exp_v1[64] = {
        0x77, 0xd6, 0x57, 0x62, 0x38, 0x65, 0x7b, 0x20, 0x3b, 0x19, 0xca, 0x42, 0xc1, 0x8a, 0x04, 0x97,
        0xf1, 0x6b, 0x48, 0x44, 0xe3, 0x07, 0x4a, 0xe8, 0xdf, 0xdf, 0xfa, 0x3f, 0xed, 0xe2, 0x14, 0x42,
        0xfc, 0xd0, 0x06, 0x9d, 0xed, 0x09, 0x48, 0xf8, 0x32, 0x6a, 0x75, 0x3a, 0x0f, 0xc8, 0x1f, 0x17,
        0xe8, 0xd3, 0xe0, 0xfb, 0x2e, 0x0d, 0x36, 0x28, 0xcf, 0x35, 0xe2, 0x0c, 0x38, 0xd1, 0x89, 0x06
    };
    static const uint8_t exp_v2[64] = {
        0xfd, 0xba, 0xbe, 0x1c, 0x9d, 0x34, 0x72, 0x00, 0x78, 0x56, 0xe7, 0x19, 0x0d, 0x01, 0xe9, 0xfe,
        0x7c, 0x6a, 0xd7, 0xcb, 0xc8, 0x23, 0x78, 0x30, 0xe7, 0x73, 0x76, 0x63, 0x4b, 0x37, 0x31, 0x62,
        0x2e, 0xaf, 0x30, 0xd9, 0x2e, 0x22, 0xa3, 0x88, 0x6f, 0xf1, 0x09, 0x27, 0x9d, 0x98, 0x30, 0xda,
        0xc7, 0x27, 0xaf, 0xb9, 0x4a, 0x83, 0xee, 0x6d, 0x83, 0x60, 0xcb, 0xdf, 0xa2, 0xcc, 0x06, 0x40
    };

    uint8_t dk[64];
    if (scrypt_kdf((const uint8_t *)"", 0, (const uint8_t *)"", 0, 16, 1, 1, dk, 64) != 0) {
        return 0;
    }
    if (memcmp(dk, exp_v1, 64) != 0) {
        return 0;
    }

    if (scrypt_kdf((const uint8_t *)"password", 8, (const uint8_t *)"NaCl", 4, 1024, 8, 16, dk, 64) != 0) {
        return 0;
    }
    if (memcmp(dk, exp_v2, 64) != 0) {
        return 0;
    }
    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_rfc7914_vectors()) {
        return 0xDEAD0001ULL;
    }

    static const struct {
        const char *pass;
        size_t pass_len;
        const char *salt;
        size_t salt_len;
        uint32_t N;
        uint32_t r;
        uint32_t p;
    } jobs[4] = {
        { "glorp-kdf-master-key-01", 23, "wasm-salt-alpha", 15, 256, 4, 2 },
        { "correct-horse-battery",   21, "rfc7914-romix-2", 15, 512, 8, 2 },
        { "salsa20-8-blockmix-3",    20, "pbkdf2-sha256-3", 15, 1024, 4, 2 },
        { "deterministic-kdf-4",     19, "entropy-pool-04", 15, 2048, 4, 1 }
    };

    uint64_t acc = 0xcbf29ce484222325ULL;
    uint8_t dk[64];

    for (size_t j = 0; j < 4; j++) {
        if (scrypt_kdf((const uint8_t *)jobs[j].pass, jobs[j].pass_len,
                       (const uint8_t *)jobs[j].salt, jobs[j].salt_len,
                       jobs[j].N, jobs[j].r, jobs[j].p, dk, 64) != 0) {
            return 0xDEAD0002ULL ^ j;
        }
        for (size_t i = 0; i < 64; i += 8) {
            uint64_t w = (uint64_t)dk[i] | ((uint64_t)dk[i + 1] << 8) |
                         ((uint64_t)dk[i + 2] << 16) | ((uint64_t)dk[i + 3] << 24) |
                         ((uint64_t)dk[i + 4] << 32) | ((uint64_t)dk[i + 5] << 40) |
                         ((uint64_t)dk[i + 6] << 48) | ((uint64_t)dk[i + 7] << 56);
            acc = mix64(acc, w);
        }
    }

    return acc;
}
