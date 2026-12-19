#include "pairhmm.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static inline int64_t round_i64(double x) {
    return (int64_t)(x >= 0.0 ? (x + 0.5) : (x - 0.5));
}

VariantCall pairhmm_score_locus(const PairHmmTables *tbl, const ActiveRegion *reg, uint64_t *matrix_hash_out) {
    double ll[PAIRHMM_MAX_READS][PAIRHMM_MAX_HAPS];

    for (uint16_t h = 0; h < reg->num_haps; h++) {
        for (uint16_t r0 = 0; r0 < reg->num_reads; r0 += 4) {
            const PairHmmRead *batch[4] = {
                &reg->reads[r0],
                &reg->reads[r0 + 1],
                &reg->reads[r0 + 2],
                &reg->reads[r0 + 3]
            };
            double out4[4];
            pairhmm_forward_4reads_relaxed(tbl, batch, &reg->haps[h], out4);
            for (int k = 0; k < 4; k++) {
                ll[r0 + k][h] = out4[k];
            }
        }
    }

    /* Find best alt haplotype by sum of read log-likelihoods */
    uint8_t best_alt = 1;
    double best_alt_sum = -1e300;
    for (uint16_t h = 1; h < reg->num_haps; h++) {
        double s = 0.0;
        for (uint16_t r = 0; r < reg->num_reads; r++) {
            s += ll[r][h];
        }
        if (s > best_alt_sum) {
            best_alt_sum = s;
            best_alt = (uint8_t)h;
        }
    }

    /* Diploid genotype log10-likelihoods across Ref (0) vs BestAlt (best_alt) */
    const double LN10 = 2.302585092994046;
    const double LOG_HALF = -0.6931471805599453;
    double gl00 = 0.0, gl01 = 0.0, gl11 = 0.0;

    for (uint16_t r = 0; r < reg->num_reads; r++) {
        double l_ref = ll[r][0];
        double l_alt = ll[r][best_alt];
        double pair[2] = { l_ref + LOG_HALF, l_alt + LOG_HALF };
        gl00 += l_ref;
        gl11 += l_alt;
        gl01 += pairhmm_logsumexp(pair, 2);
    }

    gl00 /= LN10;
    gl01 /= LN10;
    gl11 /= LN10;

    double best_gl = gl00;
    uint8_t best_gt = 0;
    if (gl01 > best_gl) { best_gl = gl01; best_gt = 1; }
    if (gl11 > best_gl) { best_gl = gl11; best_gt = 2; }

    /* Phred-scaled variant quality relative to homozygous reference */
    double nonref_pair[2] = { gl01 * LN10, gl11 * LN10 };
    double l_nonref = pairhmm_logsumexp(nonref_pair, 2) / LN10;
    double qual = (l_nonref > gl00) ? 10.0 * (l_nonref - gl00) : 0.0;

    /* Quantize log-likelihood matrix to 0.01 nats for bit-exact cross-engine hashing */
    uint64_t h = glorp_fnv1a64_init();
    for (uint16_t r = 0; r < reg->num_reads; r++) {
        for (uint16_t hap = 0; hap < reg->num_haps; hap++) {
            int64_t q = round_i64(ll[r][hap] * 100.0);
            h = glorp_fnv1a64_u64(h, (uint64_t)q);
        }
    }
    *matrix_hash_out = XXH64(&h, sizeof(h), (uint64_t)best_alt * 31u + best_gt);

    VariantCall vc;
    vc.gl_00 = gl00;
    vc.gl_01 = gl01;
    vc.gl_11 = gl11;
    vc.qual_phred = qual;
    vc.best_gt = best_gt;
    vc.best_alt_hap = best_alt;
    return vc;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    PairHmmTables *tbl = (PairHmmTables *)glorp_malloc(sizeof(PairHmmTables));
    ActiveRegion *reg  = (ActiveRegion *)glorp_malloc(sizeof(ActiveRegion));
    pairhmm_init_tables(tbl);

    uint64_t acc = glorp_fnv1a64_init();

    for (uint32_t loc = 0; loc < 6u; loc++) {
        pairhmm_build_region(loc, reg);
        uint64_t mhash = 0;
        VariantCall vc = pairhmm_score_locus(tbl, reg, &mhash);

        /* Cross-check scalar PairHMM against relaxed-SIMD on first read/hap of locus 0 */
        if (loc == 0u) {
            double s_ll = pairhmm_forward_scalar(tbl, &reg->reads[0], &reg->haps[1]);
            acc = glorp_fnv1a64_u64(acc, (uint64_t)round_i64(s_ll * 100.0));
        }

        acc = glorp_fnv1a64_u64(acc, mhash);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)vc.best_gt << 40) |
                                     ((uint64_t)vc.best_alt_hap << 32) |
                                     (uint64_t)round_i64(vc.qual_phred * 10.0));
    }

    return acc;
}
