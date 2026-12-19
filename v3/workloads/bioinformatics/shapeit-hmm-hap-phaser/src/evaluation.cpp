#include "phaser.hpp"
#include <string.h>

namespace shapeit {

PhasingMetrics evaluate_and_pack_results(const CohortData *c, int64_t total_loglik_q8) {
    PhasingMetrics met;
    memset(&met, 0, sizeof(met));
    met.total_loglik_q8 = total_loglik_q8;

    // 1. Compute Switch Error Rate (SER), Flip Errors, Imputation Concordance, & Q-score calibration
    for (int t = 0; t < NUM_TARGETS; t++) {
        const uint8_t *gt  = c->target_gt   + t * NUM_SITES;
        const uint8_t *th0 = c->truth_hap0  + t * NUM_SITES;
        const uint8_t *th1 = c->truth_hap1  + t * NUM_SITES;
        const uint8_t *ph0 = c->phased_hap0 + t * NUM_SITES;
        const uint8_t *ph1 = c->phased_hap1 + t * NUM_SITES;
        const uint8_t *pq  = c->phase_qual  + t * NUM_SITES;

        int prev_orient = -1; // 0 = aligned (ph0==th0), 1 = swapped (ph0==th1)
        int prev_was_switch = 0;

        for (int m = 0; m < NUM_SITES; m++) {
            uint8_t qbin = pq[m] / 10u;
            if (qbin > 9u) qbin = 9u;
            met.qual_hist[qbin]++;

            if (gt[m] == GT_MISSING) {
                met.missing_total++;
                uint8_t truth_dos = static_cast<uint8_t>(th0[m] + th1[m]);
                uint8_t imp_dos   = static_cast<uint8_t>(ph0[m] + ph1[m]);
                if (truth_dos == imp_dos) {
                    met.missing_correct++;
                }
                continue;
            }

            // Switch error only defined on truly heterozygous sites where phased call is het
            if (th0[m] != th1[m] && ph0[m] != ph1[m]) {
                met.total_hets++;
                int orient = (ph0[m] == th0[m]) ? 0 : 1;
                if (prev_orient >= 0) {
                    if (orient != prev_orient) {
                        met.switch_errors++;
                        if (prev_was_switch) {
                            met.flip_errors++;
                            prev_was_switch = 0;
                        } else {
                            prev_was_switch = 1;
                        }
                    } else {
                        prev_was_switch = 0;
                    }
                }
                prev_orient = orient;
            }
        }
    }

    // 2. Pack phased diploid haplotypes + quality scores into a BCF-style binary buffer
    //    and compress via vendored LZ4, then hash everything with vendored XXH64!
    const size_t hap_bytes = static_cast<size_t>(NUM_TARGETS * NUM_SITES);
    const size_t out_raw_bytes = hap_bytes * 3;
    uint8_t *out_raw = static_cast<uint8_t *>(glorp_malloc(out_raw_bytes));
    memcpy(out_raw, c->phased_hap0, hap_bytes);
    memcpy(out_raw + hap_bytes, c->phased_hap1, hap_bytes);
    memcpy(out_raw + 2 * hap_bytes, c->phase_qual, hap_bytes);

    int max_comp = LZ4_compressBound(static_cast<int>(out_raw_bytes));
    uint8_t *out_lz4 = static_cast<uint8_t *>(glorp_malloc(static_cast<size_t>(max_comp)));
    int comp_sz = LZ4_compress_default(
        reinterpret_cast<const char *>(out_raw),
        reinterpret_cast<char *>(out_lz4),
        static_cast<int>(out_raw_bytes),
        max_comp);
    met.compressed_out_bytes = static_cast<uint32_t>(comp_sz);

    uint64_t h = c->panel_xxh64;
    h = XXH64(out_lz4, static_cast<size_t>(comp_sz), h);
    h = XXH64(out_raw, out_raw_bytes, h);
    h = glorp_fnv1a64_u64(h, met.total_hets);
    h = glorp_fnv1a64_u64(h, met.switch_errors);
    h = glorp_fnv1a64_u64(h, met.flip_errors);
    h = glorp_fnv1a64_u64(h, met.missing_total);
    h = glorp_fnv1a64_u64(h, met.missing_correct);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(met.total_loglik_q8));
    h = glorp_fnv1a64_u64(h, met.compressed_out_bytes);
    h = glorp_fnv1a64_u64(h, c->compressed_panel_bytes);
    for (int i = 0; i < 10; i++) {
        h = glorp_fnv1a64_u64(h, met.qual_hist[i]);
    }
    met.digest_xxh64 = h;
    return met;
}

} // namespace shapeit
