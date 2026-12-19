#include "phaser.hpp"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    // Guarantee 100% pure & idempotent execution across repeated calls
    glorp_heap_reset();

    using namespace shapeit;

    CohortData cohort;
    PbwtIndex pbwt;
    HmmWorkspace hmm;

    allocate_cohort(&cohort);
    allocate_pbwt(&pbwt);
    allocate_hmm(&hmm);

    // 1. Synthesize multi-hotspot coalescent reference panel + target cohort,
    //    LZ4-compress & decompress binary panel, verify with XXH64.
    synthesize_and_roundtrip_panel(&cohort, 0x5348415045495435ULL);

    // 2. Initialize target haplotypes at het/missing sites and populate PBWT pool.
    initialize_target_phase(&cohort, 0x20260418BEEFCAFEL);

    int64_t total_loglik_q8 = 0;

    // 3. Iterative SHAPEIT-style Gibbs phasing loop:
    //    Each iteration rebuilds the bidirectional Durbin PBWT over the full
    //    haplotype pool, selects K=16 window-local conditioning surrogates per
    //    target using PBWT neighbors + relaxed-SIMD concordance, and executes the
    //    tail-call Li-Stephens diploid HMM (forward, backward, Viterbi, traceback).
    for (int iter = 0; iter < NUM_ITERATIONS; iter++) {
        build_bidirectional_pbwt(&cohort, &pbwt, NUM_TOTAL_HAPS);

        for (int t = 0; t < NUM_TARGETS; t++) {
            uint16_t *t_surr = pbwt.surrogates + t * NUM_WINDOWS * K_STATES;
            select_pbwt_surrogates(&cohort, &pbwt, t, NUM_TOTAL_HAPS, t_surr);

            uint8_t *h0 = cohort.phased_hap0 + t * NUM_SITES;
            uint8_t *h1 = cohort.phased_hap1 + t * NUM_SITES;
            uint8_t *pq = cohort.phase_qual  + t * NUM_SITES;

            int64_t ll = phase_target_diploid_hmm(&cohort, t_surr, t, iter, &hmm, h0, h1, pq);
            total_loglik_q8 += ll;

            // Immediately feed updated phased target haplotypes back into PBWT pool
            memcpy(cohort.pool_haps + (NUM_REF_HAPS + 2 * t) * NUM_SITES, h0, NUM_SITES);
            memcpy(cohort.pool_haps + (NUM_REF_HAPS + 2 * t + 1) * NUM_SITES, h1, NUM_SITES);
        }
    }

    // 4. Evaluate phasing accuracy (switch/flip errors, missing imputation, Q-hist),
    //    LZ4-compress phased cohort output, and return XXH64 checksum.
    PhasingMetrics met = evaluate_and_pack_results(&cohort, total_loglik_q8);
    return met.digest_xxh64;
}
