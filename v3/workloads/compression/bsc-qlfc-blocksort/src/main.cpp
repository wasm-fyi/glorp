#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#include "qlfc.hpp"

extern "C" uint32_t qlfc_const_params(void);

namespace {

void generate_corpus_block(uint8_t* dst, uint32_t len, int kind, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t pos = 0;

    if (kind == 0) {
        // Structured JSON / log telemetry records
        static const char* kKeys[4] = {
            "{\"ts\":17345", ",\"node\":\"w3-blk", "\",\"op\":\"qlfc", "\",\"ok\":true}\n"
        };
        uint32_t seq = 1000;
        while (pos < len) {
            for (int k = 0; k < 4 && pos < len; k++) {
                const char* s = kKeys[k];
                while (*s && pos < len) dst[pos++] = static_cast<uint8_t>(*s++);
                if (k == 0 || k == 1) {
                    uint32_t v = (seq + static_cast<uint32_t>(glorp_splitmix64(&rng) & 0x3FFu)) % 10000u;
                    for (int d = 3; d >= 0 && pos < len; d--) {
                        uint32_t div = (d == 3) ? 1000u : (d == 2 ? 100u : (d == 1 ? 10u : 1u));
                        dst[pos++] = static_cast<uint8_t>('0' + ((v / div) % 10u));
                    }
                }
            }
            seq += 7;
        }
    } else if (kind == 1) {
        // Repetitive C-like AST / bytecode stream with local phrase repeats
        static const char* kTokens[6] = {
            "fn encode_block(ctx, ptr, len) {\n",
            "  let rank = mtf_lookup(ctx, *ptr);\n",
            "  ema_update(ctx, rank);\n",
            "  range_emit(ctx->rc, rank);\n",
            "  if (rank == 0) zero_run++;\n",
            "}\n"
        };
        while (pos < len) {
            uint64_t r = glorp_splitmix64(&rng);
            const char* tok = kTokens[(r >> 3) % 6u];
            while (*tok && pos < len) dst[pos++] = static_cast<uint8_t>(*tok++);
        }
    } else {
        // Skewed binary sensor deltas with periodic spikes
        uint8_t prev = 0x40;
        while (pos < len) {
            uint64_t r = glorp_splitmix64(&rng);
            int8_t delta = static_cast<int8_t>((r & 7u) - 3);
            if ((pos & 31u) == 0) delta = static_cast<int8_t>((r >> 8) & 0x3Fu);
            prev = static_cast<uint8_t>(prev + delta);
            dst[pos++] = prev;
        }
    }
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    const uint32_t cparams = qlfc_const_params();
    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, cparams);

    static constexpr uint32_t kBlockSizes[3] = {16384u, 24576u, 32768u};
    bsc::QlfcStats total_stats{};

    for (int b = 0; b < 3; b++) {
        const uint32_t len = kBlockSizes[b];
        uint8_t* orig = static_cast<uint8_t*>(glorp_malloc(len));
        uint8_t* bwt_out = static_cast<uint8_t*>(glorp_malloc(len));
        uint8_t* comp = static_cast<uint8_t*>(glorp_malloc(len + 4096u));
        uint8_t* dec_bwt = static_cast<uint8_t*>(glorp_malloc(len));
        uint8_t* recon = static_cast<uint8_t*>(glorp_malloc(len));

        generate_corpus_block(orig, len, b, 0xB5C00001ULL + b);

        uint32_t orig_ptr = 0;
        if (!bsc::bwt_forward_bz2(orig, len, bwt_out, &orig_ptr)) {
            return 0xDEAD1001ULL;
        }

        size_t comp_len = bsc::qlfc_encode(bwt_out, len, comp, len + 4096u, &total_stats);
        if (comp_len == 0 || comp_len >= len) {
            return 0xDEAD1002ULL;
        }

        if (!bsc::qlfc_decode(comp, comp_len, len, dec_bwt)) {
            return 0xDEAD1003ULL;
        }
        if (memcmp(bwt_out, dec_bwt, len) != 0) {
            return 0xDEAD1004ULL;
        }

        bsc::bwt_inverse(dec_bwt, len, orig_ptr, recon);
        if (memcmp(orig, recon, len) != 0) {
            return 0xDEAD1005ULL;
        }

        uint64_t h_comp = XXH64(comp, comp_len, 0x91FC0001ULL + b);
        uint64_t h_orig = XXH64(recon, len, 0x91FCDEC1ULL + b);
        acc = glorp_fnv1a64_u64(acc, h_comp);
        acc = glorp_fnv1a64_u64(acc, h_orig);
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(comp_len));
        acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(orig_ptr));

        glorp_free(recon);
        glorp_free(dec_bwt);
        glorp_free(comp);
        glorp_free(bwt_out);
        glorp_free(orig);
    }

    acc = glorp_fnv1a64_u64(acc, total_stats.zero_ranks);
    acc = glorp_fnv1a64_u64(acc, total_stats.nonzero_ranks);
    acc = glorp_fnv1a64_u64(acc, total_stats.ema_sum);

    return acc;
}
