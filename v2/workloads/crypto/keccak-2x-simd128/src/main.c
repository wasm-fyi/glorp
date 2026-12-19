#include "keccak2x.h"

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

static uint32_t verify_kat(void) {
    // 1. Dual-lane simultaneous NIST FIPS 202 SHA3-256 KAT:
    // Lane 0: SHA3-256("") = a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a
    // Lane 1: SHA3-256("abc") = 3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532
    static const uint8_t exp_empty[32] = {
        0xa7, 0xff, 0xc6, 0xf8, 0xbf, 0x1e, 0xd7, 0x66,
        0x51, 0xc1, 0x47, 0x56, 0xa0, 0x61, 0xd6, 0x62,
        0xf5, 0x80, 0xff, 0x4d, 0xe4, 0x3b, 0x49, 0xfa,
        0x82, 0xd8, 0x0a, 0x4b, 0x80, 0xf8, 0x43, 0x4a
    };
    static const uint8_t exp_abc[32] = {
        0x3a, 0x98, 0x5d, 0xa7, 0x4f, 0xe2, 0x25, 0xb2,
        0x04, 0x5c, 0x17, 0x2d, 0x6b, 0xd3, 0x90, 0xbd,
        0x85, 0x5f, 0x08, 0x6e, 0x3e, 0x9d, 0x52, 0x5b,
        0x46, 0xbf, 0xe2, 0x45, 0x11, 0x43, 0x15, 0x32
    };
    const uint8_t abc[3] = {'a', 'b', 'c'};
    uint8_t out0[32], out1[32];
    sha3_256_2x(abc, 0, out0, abc, 3, out1);
    for (int i = 0; i < 32; i++) {
        if (out0[i] != exp_empty[i]) return 0xDEAD0001u;
        if (out1[i] != exp_abc[i]) return 0xDEAD0002u;
    }

    // 2. Dual-lane NIST FIPS 202 SHAKE256("") first 32 bytes:
    // 46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762f
    static const uint8_t exp_shake_empty[32] = {
        0x46, 0xb9, 0xdd, 0x2b, 0x0b, 0xa8, 0x8d, 0x13,
        0x23, 0x3b, 0x3f, 0xeb, 0x74, 0x3e, 0xeb, 0x24,
        0x3f, 0xcd, 0x52, 0xea, 0x62, 0xb8, 0x1b, 0x82,
        0xb5, 0x0c, 0x27, 0x64, 0x6e, 0xd5, 0x76, 0x2f
    };
    uint8_t xof0[64], xof1[32];
    shake256_2x(abc, 0, xof0, 64, abc, 3, xof1, 32);
    for (int i = 0; i < 32; i++) {
        if (xof0[i] != exp_shake_empty[i]) return 0xDEAD0003u;
    }
    return 0;
}

#define NUM_LEAVES 64
#define LEAF_BYTES 256

static uint8_t g_leaves[NUM_LEAVES][LEAF_BYTES];
static uint8_t g_nodes[NUM_LEAVES][32];
static uint8_t g_xof_a[512];
static uint8_t g_xof_b[512];

uint64_t benchmark(void) {
    uint32_t err = verify_kat();
    if (err != 0) return (uint64_t)err;

    uint64_t acc = 14695981039346656037ULL;
    uint64_t rng = 0xbb67ae8584caa73bULL;

    for (size_t i = 0; i < NUM_LEAVES; i++) {
        for (size_t j = 0; j < LEAF_BYTES; j += 8) {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            for (int b = 0; b < 8; b++) g_leaves[i][j + b] = (uint8_t)(rng >> (b * 8));
        }
    }

    // 1. 2-way parallel leaf hashing of 64 256-byte leaves
    for (size_t i = 0; i < NUM_LEAVES; i += 2) {
        sha3_256_2x(
            g_leaves[i], LEAF_BYTES, g_nodes[i],
            g_leaves[i + 1], LEAF_BYTES, g_nodes[i + 1]
        );
    }

    // 2. Parallel Merkle tree reduction (pairs of 64-byte concatenated child hashes)
    size_t count = NUM_LEAVES;
    while (count > 2) {
        size_t next_count = count / 2;
        for (size_t i = 0; i < next_count; i += 2) {
            uint8_t pair0[64], pair1[64];
            __builtin_memcpy(pair0, g_nodes[2 * i], 32);
            __builtin_memcpy(pair0 + 32, g_nodes[2 * i + 1], 32);
            __builtin_memcpy(pair1, g_nodes[2 * i + 2], 32);
            __builtin_memcpy(pair1 + 32, g_nodes[2 * i + 3], 32);
            sha3_256_2x(pair0, 64, g_nodes[i], pair1, 64, g_nodes[i + 1]);
        }
        count = next_count;
    }

    // Final root from last 2 nodes
    uint8_t root_pair[64], root_hash[32], alt_hash[32];
    __builtin_memcpy(root_pair, g_nodes[0], 32);
    __builtin_memcpy(root_pair + 32, g_nodes[1], 32);
    sha3_256_2x(root_pair, 64, root_hash, g_leaves[0], LEAF_BYTES, alt_hash);
    acc = fnv1a_bytes(acc, root_hash, 32);
    acc = fnv1a_bytes(acc, alt_hash, 32);

    // 3. 2-way parallel SHAKE256 XOF stream expansion (512 bytes each)
    for (int round = 0; round < 8; round++) {
        shake256_2x(
            g_leaves[round * 2], 200 + (size_t)round * 7, g_xof_a, 512,
            g_leaves[round * 2 + 1], 180 + (size_t)round * 9, g_xof_b, 512
        );
        acc = fnv1a_bytes(acc, g_xof_a, 512);
        acc = fnv1a_bytes(acc, g_xof_b, 512);
        acc = fnv1a_u64(acc, (uint64_t)round);
    }

    return acc;
}
