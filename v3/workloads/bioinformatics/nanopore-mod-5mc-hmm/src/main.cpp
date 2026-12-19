#include "hmm_5mc.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    MethylationDataset ds{};
    build_methylation_dataset(ds, 0x5A17C96A00BEEFULL);

    DecodeStats stats{};
    run_cpg_hmm_and_aggregate(ds, stats);

    // Aggregate per-island methylation statistics and fold into XXH64
    uint64_t digest = glorp_fnv1a64_init();
    uint64_t summary_words[6] = {
        stats.decoded_reads,
        stats.malformed_mm_exn,
        stats.ml_mismatch_exn,
        stats.oob_cpg_exn,
        stats.total_cpg_obs,
        ds.num_sites
    };
    digest = XXH64(summary_words, sizeof(summary_words), digest);

    for (uint32_t k = 0; k < MethylationDataset::NUM_ISLANDS; k++) {
        const CpGIsland &isl = ds.islands[k];
        uint32_t f_m = 0, f_u = 0, r_m = 0, r_u = 0, amb = 0;
        double beta_sum = 0.0;
        double llr_fwd = 0.0;
        double llr_rev = 0.0;
        uint32_t covered_sites = 0;

        for (uint32_t s = isl.first_cpg_idx; s < isl.first_cpg_idx + isl.cpg_count; s++) {
            const CpGSite &site = ds.sites[s];
            f_m += site.fwd_meth;
            f_u += site.fwd_unmeth;
            r_m += site.rev_meth;
            r_u += site.rev_unmeth;
            amb += site.ambiguous;
            if (site.cov_count > 0) {
                covered_sites++;
                beta_sum += site.post_beta_sum / (double)site.cov_count;
            }
            llr_fwd += site.fwd_llr_sum;
            llr_rev += site.rev_llr_sum;

            // Quantize site-level metrics with nontrapping FP-to-int semantics
            int32_t q_fwd_llr = mm_ml_validate_guard(1, 1, 1, (int32_t)s, (int32_t)ds.num_sites, site.fwd_llr_sum * 100.0);
            int32_t q_rev_llr = mm_ml_validate_guard(1, 1, 1, (int32_t)s, (int32_t)ds.num_sites, site.rev_llr_sum * 100.0);
            uint32_t site_pack[6] = {
                site.fwd_meth, site.fwd_unmeth,
                site.rev_meth, site.rev_unmeth,
                (uint32_t)q_fwd_llr, (uint32_t)q_rev_llr
            };
            digest = XXH64(site_pack, sizeof(site_pack), digest);
        }

        double mean_beta = covered_sites > 0 ? beta_sum / (double)covered_sites : 0.0;
        uint64_t isl_pack[8] = {
            isl.island_id,
            covered_sites,
            f_m, f_u, r_m, r_u, amb,
            (uint64_t)(int64_t)(mean_beta * 1000000.0 + llr_fwd * 10.0 - llr_rev * 10.0)
        };
        digest = XXH64(isl_pack, sizeof(isl_pack), digest);
    }

    return digest;
}
