#include "ksw2_types.hpp"
#include "read_corpus.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static inline uint64_t mix_u64(uint64_t acc, uint64_t v) {
    uint64_t buf[2] = {acc, v};
    return XXH64(buf, sizeof(buf), 0x9E3779B97F4A7C15ULL);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    ReadCorpus corpus = build_long_read_corpus(0x4B53573220260002ULL);

    // Preset 1: minimap2 map-ont / splice dual-piecewise affine gap (match=2, mis=-4, q=4,e=2, q2=24,e2=1)
    Ksw2Params p_ont{};
    p_ont.match = 2;
    p_ont.mismatch = -4;
    p_ont.ambig = -1;
    p_ont.q = 4;
    p_ont.e = 2;
    p_ont.q2 = 24;
    p_ont.e2 = 1;
    p_ont.end_bonus = 0;
    p_ont.flag = 0;
    ksw2_build_dna_matrix(p_ont);

    // Preset 2: minimap2 asm20 / extension-only mode with stricter long-gap open & end bonus
    Ksw2Params p_ext{};
    p_ext.match = 2;
    p_ext.mismatch = -5;
    p_ext.ambig = -1;
    p_ext.q = 6;
    p_ext.e = 2;
    p_ext.q2 = 32;
    p_ext.e2 = 1;
    p_ext.end_bonus = 10;
    p_ext.flag = KSW_EZ_EXTZ_ONLY;
    ksw2_build_dna_matrix(p_ext);

    uint64_t digest = 0x4B53573253494D44ULL;
    uint32_t verified_ok = 0;
    uint32_t zdropped_count = 0;
    uint32_t total_cigar_ops = 0;

    KswExtzResult ez{};
    for (int32_t pass = 0; pass < 2; pass++) {
        Ksw2Params params = (pass == 0) ? p_ont : p_ext;
        for (int32_t i = 0; i < corpus.count; i++) {
            const AlignmentTask &task = corpus.tasks[i];
            params.w = task.bandwidth;
            params.zdrop = task.zdrop;

            ksw2_extz2_simd128(task.qlen, task.query, task.tlen, task.target, params, &ez);

            if (ez.zdropped) zdropped_count++;
            total_cigar_ops += (uint32_t)ez.n_cigar;

            // Independently replay emitted CIGAR under exact dual-affine gap model to confirm DP accuracy
            int32_t q_cons = 0, t_cons = 0;
            int32_t replayed = ksw2_verify_cigar_score(
                task.qlen, task.query, task.tlen, task.target,
                params, ez.cigar, ez.n_cigar, &q_cons, &t_cons
            );
            int32_t expected_sc = ez.score;
            if (replayed != expected_sc) {
                __builtin_trap();
            }
            verified_ok++;

            uint64_t cigar_hash = ez.n_cigar > 0
                ? XXH64(ez.cigar, (size_t)ez.n_cigar * sizeof(uint32_t), (uint64_t)(i + 1 + pass * 100))
                : 0ULL;

            digest = mix_u64(digest, (uint64_t)(uint32_t)ez.max);
            digest = mix_u64(digest, ((uint64_t)(uint32_t)ez.max_q << 32) | (uint32_t)ez.max_t);
            digest = mix_u64(digest, (uint64_t)(uint32_t)ez.score);
            digest = mix_u64(digest, (uint64_t)(uint32_t)replayed);
            digest = mix_u64(digest, ((uint64_t)(uint32_t)ez.mqe << 32) | (uint32_t)ez.mte);
            digest = mix_u64(digest, ((uint64_t)(uint32_t)ez.zdropped << 32) | (uint32_t)ez.reach_end);
            digest = mix_u64(digest, ((uint64_t)(uint32_t)q_cons << 32) | (uint32_t)t_cons);
            digest = mix_u64(digest, cigar_hash);
        }
    }

    digest = mix_u64(digest, ((uint64_t)verified_ok << 32) | (uint64_t)zdropped_count);
    digest = mix_u64(digest, (uint64_t)total_cigar_ops);

    glorp_free(ez.cigar);
    return digest;
}
