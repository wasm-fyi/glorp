#include <stdint.h>
#include "lzf.hpp"
#include "corpus.hpp"

static lzf::CodecState g_state;
static uint8_t g_in[corpus::MAX_BLOCK_LEN];
static uint8_t g_comp[corpus::MAX_BLOCK_LEN + 1024];
static uint8_t g_decomp[corpus::MAX_BLOCK_LEN];

static inline uint64_t fnv1a_bytes(uint64_t h, const uint8_t* data, uint32_t len) {
    for (uint32_t i = 0; i < len; ++i) {
        h ^= static_cast<uint64_t>(data[i]);
        h *= 1099511628211ULL;
    }
    return h;
}

static inline uint64_t fnv1a_u32(uint64_t h, uint32_t v) {
    h ^= static_cast<uint64_t>(v);
    h *= 1099511628211ULL;
    return h;
}

extern "C" __attribute__((visibility("default")))
uint64_t benchmark(void) {
    g_state.matches_found = 0;
    g_state.long_matches = 0;
    g_state.bailouts = 0;

    uint64_t hash = 14695981039346656037ULL;

    // Profiles 0, 1, 2: Compressible and mixed blocks
    for (uint32_t p = 0; p < 3; ++p) {
        uint32_t in_len = corpus::generate_block(p, g_in);
        uint32_t comp_len = lzf::compress(g_state, g_in, in_len, g_comp, in_len + 512u);
        if (comp_len == 0) {
            return 0xDEAD000100000000ULL | p;
        }

        for (uint32_t i = 0; i < in_len; ++i) {
            g_decomp[i] = 0x5Au;
        }
        uint32_t dec_len = lzf::decompress(g_comp, comp_len, g_decomp, corpus::MAX_BLOCK_LEN);
        if (dec_len != in_len) {
            return 0xDEAD000200000000ULL | dec_len;
        }
        for (uint32_t i = 0; i < in_len; ++i) {
            if (g_decomp[i] != g_in[i]) {
                return 0xDEAD000300000000ULL | i;
            }
        }

        hash = fnv1a_u32(hash, comp_len);
        hash = fnv1a_bytes(hash, g_comp, comp_len);
        hash = fnv1a_bytes(hash, g_decomp, dec_len);
    }

    // Profile 3: Incompressible block -> verify early bailout when out_cap < in_len
    {
        uint32_t in_len = corpus::generate_block(3, g_in);
        uint32_t bail = lzf::compress(g_state, g_in, in_len, g_comp, in_len - 4u);
        if (bail != 0 || g_state.bailouts == 0) {
            return 0xDEAD000400000000ULL | bail;
        }

        // Also round-trip incompressible block with ample literal expansion room
        uint32_t expanded_cap = in_len + (in_len / 32u) + 16u;
        uint32_t comp_len = lzf::compress(g_state, g_in, in_len, g_comp, expanded_cap);
        if (comp_len == 0) {
            return 0xDEAD000500000000ULL;
        }
        uint32_t dec_len = lzf::decompress(g_comp, comp_len, g_decomp, corpus::MAX_BLOCK_LEN);
        if (dec_len != in_len) {
            return 0xDEAD000600000000ULL | dec_len;
        }
        for (uint32_t i = 0; i < in_len; ++i) {
            if (g_decomp[i] != g_in[i]) {
                return 0xDEAD000700000000ULL | i;
            }
        }
        hash = fnv1a_u32(hash, comp_len);
        hash = fnv1a_bytes(hash, g_comp, comp_len);
    }

    hash = fnv1a_u32(hash, g_state.matches_found);
    hash = fnv1a_u32(hash, g_state.long_matches);
    hash = fnv1a_u32(hash, g_state.bailouts);
    return hash;
}
