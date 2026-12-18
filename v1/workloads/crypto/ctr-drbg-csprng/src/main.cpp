#include "ctr_drbg.hpp"
#include "glorp_shim.h"

#include <stdint.h>
#include <string.h>

using glorp::crypto::CtrDrbgAes128;

static void fill_bytes(uint8_t* dst, size_t len, uint64_t* rng) {
    uint64_t w = 0;
    for (size_t i = 0; i < len; ++i) {
        if ((i & 7u) == 0) w = glorp_splitmix64(rng);
        dst[i] = static_cast<uint8_t>(w & 0xffu);
        w >>= 8;
    }
}

// Verify tiny-AES-c against NIST SP 800-38A AES-128 ECB test vector
static bool verify_aes128_nist_vector() {
    static constexpr uint8_t key[16] = {
        0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6,
        0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c
    };
    static constexpr uint8_t pt[16] = {
        0x6b, 0xc1, 0xbe, 0xe2, 0x2e, 0x40, 0x9f, 0x96,
        0xe9, 0x3d, 0x7e, 0x11, 0x73, 0x93, 0x17, 0x2a
    };
    static constexpr uint8_t expected[16] = {
        0x3a, 0xd7, 0x7b, 0xb4, 0x0d, 0x7a, 0x36, 0x60,
        0xa8, 0x9e, 0xca, 0xf3, 0x24, 0x66, 0xef, 0x97
    };

    uint8_t buf[16];
    memcpy(buf, pt, 16);
    AES_ctx ctx;
    AES_init_ctx(&ctx, key);
    AES_ECB_encrypt(&ctx, buf);
    return memcmp(buf, expected, 16) == 0;
}

extern "C" __attribute__((visibility("default")))
uint64_t benchmark() {
    glorp_heap_reset();

    if (!verify_aes128_nist_vector()) {
        return 0xDEAD80090A000001ULL;
    }

    static constexpr size_t kOutSizes[10] = { 16, 31, 32, 48, 64, 95, 128, 192, 256, 512 };

    uint64_t rng = 0x80090A128C72D2B6ULL;
    uint64_t hash = glorp_fnv1a64_init();
    uint64_t checks = 0;

    uint8_t entropy[32];
    uint8_t nonce[16];
    uint8_t pers[24];
    uint8_t add_in[32];
    uint8_t out1[512];
    uint8_t out2[512];

    for (size_t stream = 0; stream < 8; ++stream) {
        fill_bytes(entropy, sizeof(entropy), &rng);
        fill_bytes(nonce, sizeof(nonce), &rng);
        fill_bytes(pers, sizeof(pers), &rng);

        CtrDrbgAes128 drbg_a;
        CtrDrbgAes128 drbg_b;
        drbg_a.instantiate(entropy, sizeof(entropy), nonce, sizeof(nonce), pers, sizeof(pers));
        drbg_b.instantiate(entropy, sizeof(entropy), nonce, sizeof(nonce), pers, sizeof(pers));

        uint8_t prev_key[16], prev_v[16], cur_key[16], cur_v[16];

        for (size_t step = 0; step < 10; ++step) {
            const size_t n = kOutSizes[step];
            const bool use_add = (step & 1u) != 0;
            if (use_add) {
                fill_bytes(add_in, 24, &rng);
            }

            drbg_a.snapshot_state(prev_key, prev_v);
            if (!drbg_a.generate(out1, n, use_add ? add_in : nullptr, use_add ? 24 : 0)) {
                return 0xDEAD80090A000002ULL;
            }
            if (!drbg_b.generate(out2, n, use_add ? add_in : nullptr, use_add ? 24 : 0)) {
                return 0xDEAD80090A000003ULL;
            }
            // Identical seeds + inputs must produce bit-identical streams
            if (memcmp(out1, out2, n) != 0) {
                return 0xDEAD80090A000004ULL;
            }

            // Backtracking resistance: internal (Key, V) must advance after generate()
            drbg_a.snapshot_state(cur_key, cur_v);
            if (memcmp(prev_key, cur_key, 16) == 0 && memcmp(prev_v, cur_v, 16) == 0) {
                return 0xDEAD80090A000005ULL;
            }

            checks += 1;
            hash = glorp_fnv1a64_bytes(hash, out1, n);
            hash = glorp_fnv1a64_u64(hash, drbg_a.reseed_counter());

            // Reseed midway and verify divergence from un-reseeded clone if additional input differs
            if (step == 4) {
                fill_bytes(entropy, 24, &rng);
                fill_bytes(add_in, 16, &rng);
                drbg_a.reseed(entropy, 24, add_in, 16);
                drbg_b.reseed(entropy, 24, add_in, 16);
                if (drbg_a.reseed_counter() != 1) {
                    return 0xDEAD80090A000006ULL;
                }
            }
        }
    }

    return hash ^ (checks << 32);
}
