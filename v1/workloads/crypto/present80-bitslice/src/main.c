#include "present80.h"

static uint64_t mix64(uint64_t acc, uint64_t val) {
    acc ^= val;
    acc *= 0x9e3779b97f4a7c15ULL;
    acc ^= acc >> 30;
    acc *= 0xbf58476d1ce4e5b9ULL;
    acc ^= acc >> 27;
    return acc;
}

static uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static int verify_iso_vectors(void) {
    static const struct {
        uint64_t pt;
        uint64_t key_hi;
        uint16_t key_lo;
        uint64_t ct;
    } vectors[4] = {
        { 0x0000000000000000ULL, 0x0000000000000000ULL, 0x0000U, 0x5579c1387b228445ULL },
        { 0x0000000000000000ULL, 0xffffffffffffffffULL, 0xffffU, 0xe72c46c0f5945049ULL },
        { 0xffffffffffffffffULL, 0x0000000000000000ULL, 0x0000U, 0xa112ffc72f68417bULL },
        { 0xffffffffffffffffULL, 0xffffffffffffffffULL, 0xffffU, 0x3333dcd3213210d2ULL }
    };

    present80_ctx_t ctx;
    for (int i = 0; i < 4; i++) {
        present80_init(&ctx, vectors[i].key_hi, vectors[i].key_lo);
        uint64_t ct = present80_encrypt_block(&ctx, vectors[i].pt);
        if (ct != vectors[i].ct) {
            return 0;
        }
        uint64_t pt = present80_decrypt_block(&ctx, ct);
        if (pt != vectors[i].pt) {
            return 0;
        }
    }
    return 1;
}

uint64_t benchmark(void) {
    if (!verify_iso_vectors()) {
        return 0xDEAD0001ULL;
    }

    uint64_t rng = 0x0123456789abcdefULL;
    uint64_t acc = 0xcbf29ce484222325ULL;

    uint64_t in_blocks[64];
    uint64_t bs_out[64];

    for (int k = 0; k < 8; k++) {
        present80_ctx_t ctx;
        uint64_t key_hi = splitmix64(&rng);
        uint16_t key_lo = (uint16_t)(splitmix64(&rng) & 0xFFFFU);
        present80_init(&ctx, key_hi, key_lo);

        for (int i = 0; i < 64; i++) {
            in_blocks[i] = splitmix64(&rng);
        }

        present80_encrypt_bitslice64(&ctx, in_blocks, bs_out);

        /* Verify every bitsliced output against scalar encryption + decryption round-trip */
        uint64_t mac = 0;
        for (int i = 0; i < 64; i++) {
            uint64_t sc = present80_encrypt_block(&ctx, in_blocks[i]);
            if (sc != bs_out[i]) {
                return 0xDEAD0002ULL ^ (uint64_t)i;
            }
            uint64_t dec = present80_decrypt_block(&ctx, bs_out[i]);
            if (dec != in_blocks[i]) {
                return 0xDEAD0003ULL ^ (uint64_t)i;
            }
            mac = present80_encrypt_block(&ctx, mac ^ bs_out[i]);
            acc = mix64(acc, bs_out[i]);
        }
        acc = mix64(acc, mac);
    }

    return acc;
}
