#include "gotoh.hpp"
#include "corpus.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, 0x20260418ULL);

    // Three biologically realistic affine-gap scoring matrices
    const gotoh::ScoringParams matrices[3] = {
        {5, -3, -4, 10, 1},  // Standard viral nucleotide (high open, low extend)
        {4, -2, -5, 8, 2},   // Divergent RNA virus Ti/Tv sensitive
        {2, -4, -5, 6, 1},   // Strict alignment
    };

    char *seq_a = static_cast<char *>(glorp_malloc(512));
    char *seq_b = static_cast<char *>(glorp_malloc(512));

    // 1. Deterministic golden edge-case verification: affine-gap prefers 1 long gap over 2 short gaps
    const char *g1_a = "ACGTTTACGT";
    const char *g1_b = "ACGTACGT";
    gotoh::AlignResult gr = gotoh::align_gotoh(g1_a, 10, g1_b, 8, matrices[0], gotoh::AlignMode::Global);
    XXH64_update(xh, &gr.score, sizeof(gr.score));
    XXH64_update(xh, &gr.gap_opens, sizeof(gr.gap_opens));
    uint8_t g_ok = gr.valid_reconstruction ? 1 : 0;
    XXH64_update(xh, &g_ok, 1);

    // 2. Diverging viral genome pairs across global and semi-global modes
    for (uint32_t pair = 0; pair < 14; ++pair) {
        bool semi = (pair % 2 == 1);
        size_t len_b = 180 + (pair * 13) % 100;
        size_t len_a = 0;
        gotoh::synth_viral_pair(
            0x564952414C0001ULL + pair * 97ULL,
            seq_a, 360, len_a,
            seq_b, len_b,
            semi);

        const auto &params = matrices[pair % 3];
        gotoh::AlignMode mode = semi ? gotoh::AlignMode::SemiGlobalFit : gotoh::AlignMode::Global;
        gotoh::AlignResult res = gotoh::align_gotoh(seq_a, len_a, seq_b, len_b, params, mode);

        uint32_t metrics[8] = {
            static_cast<uint32_t>(res.score),
            res.matches,
            res.mismatches,
            res.gap_opens,
            res.gap_exts,
            res.cigar_count,
            res.ref_start,
            res.ref_end,
        };
        XXH64_update(xh, metrics, sizeof(metrics));
        uint8_t valid = res.valid_reconstruction ? 1 : 0;
        XXH64_update(xh, &valid, 1);
        XXH64_update(xh, res.cigar, res.cigar_count * sizeof(gotoh::CigarOp));
        glorp_free(res.cigar);
    }

    uint64_t digest = XXH64_digest(xh);
    XXH64_freeState(xh);
    return digest;
}
