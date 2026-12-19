#include "hmac_drbg.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

/* NIST SP 800-90A known-answer vector sanity check for SHA-256 & HMAC-SHA256 */
static int verify_rfc4231_tc1(void) {
    static const uint8_t key[20] = {
        0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b,
        0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b, 0x0b
    };
    static const uint8_t data[8] = {'H','i',' ','T','h','e','r','e'};
    static const uint8_t expected[32] = {
        0xb0, 0x34, 0x4c, 0x61, 0xd8, 0xdb, 0x38, 0x53,
        0x5c, 0xa8, 0xaf, 0xce, 0xaf, 0x0b, 0xf1, 0x2b,
        0x88, 0x1d, 0xc2, 0x00, 0xc9, 0x83, 0x3d, 0xa7,
        0x26, 0xe9, 0x37, 0x6c, 0x2e, 0x32, 0xcf, 0xf7
    };
    uint8_t mac[32];
    hmac_sha256(key, sizeof(key), data, sizeof(data), mac);
    return memcmp(mac, expected, 32) == 0;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    mm_drbg_zeroize();

    if (!verify_rfc4231_tc1()) {
        return 0xBAD00001ULL;
    }

    uint8_t entropy0[32];
    uint8_t entropy1[32];
    mm_drbg_load_entropy(0, entropy0, 32);
    mm_drbg_load_entropy(1, entropy1, 32);

    static const uint8_t nonce[16] = {
        0x10, 0x21, 0x32, 0x43, 0x54, 0x65, 0x76, 0x87,
        0x98, 0xa9, 0xba, 0xcb, 0xdc, 0xed, 0xfe, 0x0f
    };
    static const uint8_t pers[] = "glorp-v3-multimem-hmac-drbg";

    hmac_drbg_instantiate(entropy0, sizeof(entropy0), nonce, sizeof(nonce), pers, sizeof(pers) - 1);

    uint8_t *out_buf = (uint8_t *)glorp_malloc(256);
    uint8_t add_in[16];
    uint64_t digest_acc = 0x9e3779b97f4a7c15ULL;

    for (int round = 0; round < 16; round++) {
        for (int i = 0; i < 16; i++) {
            add_in[i] = (uint8_t)((round * 37 + i * 13) & 0xFF);
        }
        if (hmac_drbg_generate(out_buf, 128, add_in, sizeof(add_in)) != 0) {
            return 0xBAD00002ULL;
        }
        uint64_t h = XXH64(out_buf, 128, digest_acc ^ (uint64_t)round);
        digest_acc = glorp_fnv1a64_u64(digest_acc, h);

        if ((round & 3) == 3) {
            hmac_drbg_reseed(entropy1, sizeof(entropy1), add_in, sizeof(add_in));
        }

        if (hmac_drbg_generate(out_buf, 256, NULL, 0) != 0) {
            return 0xBAD00003ULL;
        }
        uint64_t h2 = XXH64(out_buf, 256, digest_acc ^ (uint64_t)(round + 100));
        digest_acc = glorp_fnv1a64_u64(digest_acc, h2);
    }

    uint64_t final_cnt = mm_drbg_get_counter();
    digest_acc = glorp_fnv1a64_u64(digest_acc, final_cnt);

    /* Zeroize multi-memory (K, V) bank before returning */
    mm_drbg_zeroize();
    return digest_acc;
}
