#include "turner2004.hpp"
#include "zuker_dp.hpp"
#include "rna_corpus.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static inline uint64_t mix_u64(uint64_t acc, uint64_t v) {
    uint64_t pair[2] = {acc, v};
    return XXH64(pair, sizeof(pair), 0x5A554B4552323034ULL);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    TurnerParams tp{};
    turner2004_init(tp);

    RnaCorpus corpus = build_rna_corpus(0x524E41464F4C4434ULL);

    ZukerWorkspace ws{};
    ws.init();

    uint64_t digest = 0x5455524E45523034ULL;
    int32_t total_mfe = 0;
    int32_t total_pairs = 0;
    int32_t total_multiloops = 0;

    for (int32_t s = 0; s < corpus.count; s++) {
        const RnaSequence &rna = corpus.seqs[s];
        ZukerFoldResult res = zuker_fold_mfe_simd128(tp, rna.bases, rna.len, ws);

        // Ironclad thermodynamic consistency invariant:
        // independently re-evaluated Turner-2004 tree energy MUST match DP MFE to the exact dcal/mol!
        if (res.verified_energy != res.mfe) {
            __builtin_trap();
        }

        // Verify dot-bracket parenthesis balance and pair-table symmetry
        int32_t depth = 0;
        for (int32_t i = 0; i < rna.len; i++) {
            if (res.dot_bracket[i] == '(') depth++;
            else if (res.dot_bracket[i] == ')') depth--;
            if (depth < 0) __builtin_trap();
            int16_t p = res.pair_table[i];
            if (p >= 0 && res.pair_table[p] != i) __builtin_trap();
        }
        if (depth != 0) __builtin_trap();

        total_mfe += res.mfe;
        total_pairs += res.num_pairs;
        total_multiloops += res.num_multiloops;

        uint64_t db_hash = XXH64(res.dot_bracket, (size_t)rna.len, (uint64_t)(s + 1));
        uint64_t pt_hash = XXH64(res.pair_table, (size_t)rna.len * sizeof(int16_t), (uint64_t)(s + 101));

        digest = mix_u64(digest, (uint64_t)(uint32_t)res.mfe);
        digest = mix_u64(digest, ((uint64_t)(uint32_t)res.num_pairs << 32) | (uint32_t)res.num_hairpins);
        digest = mix_u64(digest, ((uint64_t)(uint32_t)res.num_stacks << 32) | (uint32_t)res.num_bulges);
        digest = mix_u64(digest, ((uint64_t)(uint32_t)res.num_internals << 32) | (uint32_t)res.num_multiloops);
        digest = mix_u64(digest, db_hash);
        digest = mix_u64(digest, pt_hash);

        zuker_free_result(res);
    }

    digest = mix_u64(digest, (uint64_t)(uint32_t)total_mfe);
    digest = mix_u64(digest, ((uint64_t)(uint32_t)total_pairs << 32) | (uint32_t)total_multiloops);

    ws.destroy();
    return digest;
}
