#include "bp128.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace {

void generate_postings(uint32_t* out, uint32_t count, uint32_t regime, uint64_t& rng) {
    uint32_t cur = 100 + (uint32_t)(glorp_splitmix64(&rng) & 0xFFu);
    for (uint32_t i = 0; i < count; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t gap = 1;
        if (regime == 0) {
            // Dense clustered (gaps 1..4)
            gap = 1u + (uint32_t)(r & 3u);
        } else if (regime == 1) {
            // Medium postings (gaps 4..190)
            gap = 4u + (uint32_t)(r % 187u);
        } else if (regime == 2) {
            // Sparse term postings (gaps 500..30000)
            gap = 500u + (uint32_t)(r % 29500u);
        } else {
            // Bursty: constant runs (gap 0) + occasional large jumps
            uint32_t blk = (i / 128u) & 3u;
            if (blk == 0) gap = 0;
            else if (blk == 1) gap = 1u + (uint32_t)(r & 15u);
            else if (blk == 2) gap = 1000u + (uint32_t)(r & 0xFFFFu);
            else gap = (i % 128u == 17u) ? 500000u : 2u;
        }
        cur += gap;
        out[i] = cur;
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t digest = glorp_fnv1a64_init();

    // 1. Exhaustive round-trip test for ALL bit-widths b = 0..32 on 128-int blocks
    alignas(16) uint32_t src128[128];
    alignas(16) uint32_t dst128[128];
    alignas(16) uint8_t  packed[600];

    for (uint32_t b = 0; b <= 32; b++) {
        uint32_t init_v = 42u + b * 17u;
        uint32_t max_d = (b == 0) ? 0u : ((b == 32) ? 0xFFFFFFFFu : ((1u << b) - 1u));
        uint32_t lanes[4] = { init_v, init_v, init_v, init_v };

        for (uint32_t k = 0; k < 32; k++) {
            for (uint32_t c = 0; c < 4; c++) {
                uint32_t d = (b == 0) ? 0u : ((uint32_t)glorp_splitmix64(&rng) & max_d);
                if (k == 0 && c == 0 && b > 0) {
                    // Ensure at least one delta actually uses the top bit (b-1)
                    d |= (1u << (b - 1));
                }
                lanes[c] += d;
                src128[k * 4 + c] = lanes[c];
            }
        }

        uint32_t detected = bp128::max_delta_bits128(init_v, src128);
        if (detected != b) {
            return 0xDEAD0001ULL | b;
        }
        uint32_t pbytes = bp128::pack128_d1(init_v, src128, b, packed);
        if (pbytes != 16u * b) {
            return 0xDEAD0040ULL | b;
        }
        memset(dst128, 0xA5, sizeof(dst128));
        uint32_t cbytes = bp128::unpack128_d1(init_v, packed, b, dst128);
        if (cbytes != pbytes) {
            return 0xDEAD0080ULL | b;
        }
        if (memcmp(src128, dst128, sizeof(src128)) != 0) {
            return 0xDEAD00C0ULL | b;
        }
        digest = glorp_fnv1a64_u64(digest, XXH64(dst128, sizeof(dst128), b));
    }

    // 2. Full inverted-index posting list encode/decode across 4 density regimes (4096 ints each)
    constexpr uint32_t LIST_LEN = 4096;
    uint32_t* postings = (uint32_t*)glorp_malloc(LIST_LEN * sizeof(uint32_t));
    uint32_t* decoded  = (uint32_t*)glorp_malloc(LIST_LEN * sizeof(uint32_t));
    uint8_t*  encoded  = (uint8_t*)glorp_malloc(LIST_LEN * 5 + 256);

    for (uint32_t regime = 0; regime < 4; regime++) {
        generate_postings(postings, LIST_LEN, regime, rng);
        uint32_t enc_bytes = bp128::encode_postings(postings, LIST_LEN, encoded);
        memset(decoded, 0, LIST_LEN * sizeof(uint32_t));
        uint32_t dec_cnt = bp128::decode_postings(encoded, decoded);

        if (dec_cnt != LIST_LEN) {
            return 0xDEAD0100ULL | regime;
        }
        if (memcmp(postings, decoded, LIST_LEN * sizeof(uint32_t)) != 0) {
            return 0xDEAD0200ULL | regime;
        }
        digest = glorp_fnv1a64_u64(digest, enc_bytes);
        digest = glorp_fnv1a64_u64(digest, XXH64(encoded, enc_bytes, 0xBEEF00ULL + regime));
        digest = glorp_fnv1a64_u64(digest, XXH64(decoded, LIST_LEN * 4u, 0xCAFE00ULL + regime));
    }

    return digest;
}
