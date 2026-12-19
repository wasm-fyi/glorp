#include "glorp_shim.h"
#include "blake2bp.hpp"
#include <string.h>

static uint8_t g_msg[16384];

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x7693b2b90001ULL;
    uint64_t h = glorp_fnv1a64_init();

    for (size_t i = 0; i < sizeof(g_msg); i += 8) {
        uint64_t v = glorp_splitmix64(&rng);
        __builtin_memcpy(g_msg + i, &v, 8);
    }

    uint8_t key[64];
    for (size_t i = 0; i < 64; i += 8) {
        uint64_t v = glorp_splitmix64(&rng);
        __builtin_memcpy(key + i, &v, 8);
    }

    // 1. Differential test: 4-way SIMD incremental update vs scalar RFC 7693 reference across edge lengths
    const size_t test_lens[] = { 0, 1, 127, 128, 129, 511, 512, 513, 1025, 4096, 16384 };
    for (size_t t = 0; t < sizeof(test_lens) / sizeof(test_lens[0]); t++) {
        size_t len = test_lens[t];
        size_t klen = (t & 1) ? 32 : 0;
        size_t olen = (t % 3 == 0) ? 32 : 64;

        Blake2bpState st;
        blake2bp_init(&st, olen, klen ? key : nullptr, klen);
        // Feed in irregular chunks (100, 300, rest) to test staging + 4-way SIMD flush
        size_t pos = 0;
        size_t c1 = len > 100 ? 100 : len;
        if (c1 > 0) { blake2bp_update(&st, g_msg, c1); pos += c1; }
        size_t c2 = (len - pos) > 300 ? 300 : (len - pos);
        if (c2 > 0) { blake2bp_update(&st, g_msg + pos, c2); pos += c2; }
        if (pos < len) { blake2bp_update(&st, g_msg + pos, len - pos); }

        uint8_t d_simd[64], d_ref[64];
        blake2bp_final(&st, d_simd, olen);
        blake2bp_scalar_hash(d_ref, olen, g_msg, len, klen ? key : nullptr, klen);

        uint64_t match = (memcmp(d_simd, d_ref, olen) == 0) ? 1ULL : 0ULL;
        h = glorp_fnv1a64_u64(h, match);
        h = glorp_fnv1a64_bytes(h, d_simd, olen);
    }

    // 2. High-throughput 4-way SIMD tree hashing across 4 rounds of 16 KiB
    uint8_t out[64];
    for (int r = 0; r < 4; r++) {
        Blake2bpState st;
        blake2bp_init(&st, 64, key, 64);
        blake2bp_update(&st, g_msg, sizeof(g_msg));
        blake2bp_final(&st, out, 64);
        h = glorp_fnv1a64_bytes(h, out, 64);
        key[0] ^= out[0];
    }

    return h;
}
