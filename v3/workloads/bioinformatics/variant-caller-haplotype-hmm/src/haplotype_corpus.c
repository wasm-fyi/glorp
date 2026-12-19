#include "pairhmm.h"
#include "glorp_shim.h"
#include <string.h>

static const char BASES[4] = { 'A', 'C', 'G', 'T' };

void pairhmm_build_region(uint32_t region_idx, ActiveRegion *reg) {
    memset(reg, 0, sizeof(*reg));
    reg->num_haps = PAIRHMM_MAX_HAPS;
    reg->num_reads = PAIRHMM_MAX_READS;

    uint64_t rng = 0x4741544b484d4dULL ^ ((uint64_t)(region_idx + 1u) * 0x9e3779b97f4a7c15ULL);

    /* Reference haplotype (108 bp) */
    char ref_seq[PAIRHMM_MAX_HAP_LEN];
    const uint16_t ref_len = 108;
    for (uint16_t j = 0; j < ref_len; j++) {
        ref_seq[j] = BASES[glorp_splitmix64(&rng) & 3u];
    }
    memcpy(reg->haps[0].bases, ref_seq, ref_len);
    reg->haps[0].len = ref_len;
    reg->haps[0].is_alt = 0;
    reg->haps[0].variant_type = 0;

    /* Candidate haplotypes 1..15: SNVs, 2bp/4bp deletions, 3bp insertions, MNVs */
    for (uint16_t h = 1; h < PAIRHMM_MAX_HAPS; h++) {
        PairHmmHaplotype *hap = &reg->haps[h];
        hap->is_alt = 1;
        uint16_t pos = 36u + (uint16_t)((h * 5u) % 32u);
        if ((h % 4u) == 1u) {
            /* SNV */
            memcpy(hap->bases, ref_seq, ref_len);
            char alt = BASES[( (ref_seq[pos] == 'A' ? 1 : 0) + (h & 3u) ) & 3u];
            if (alt == ref_seq[pos]) alt = (alt == 'G') ? 'T' : 'G';
            hap->bases[pos] = alt;
            hap->len = ref_len;
            hap->variant_type = 1;
        } else if ((h % 4u) == 2u) {
            /* 3bp deletion */
            memcpy(hap->bases, ref_seq, pos);
            memcpy(hap->bases + pos, ref_seq + pos + 3u, ref_len - (pos + 3u));
            hap->len = ref_len - 3u;
            hap->variant_type = 2;
        } else if ((h % 4u) == 3u) {
            /* 3bp insertion */
            memcpy(hap->bases, ref_seq, pos);
            hap->bases[pos]     = BASES[glorp_splitmix64(&rng) & 3u];
            hap->bases[pos + 1] = BASES[glorp_splitmix64(&rng) & 3u];
            hap->bases[pos + 2] = BASES[glorp_splitmix64(&rng) & 3u];
            memcpy(hap->bases + pos + 3u, ref_seq + pos, ref_len - pos);
            hap->len = ref_len + 3u;
            hap->variant_type = 3;
        } else {
            /* Dinucleotide MNV */
            memcpy(hap->bases, ref_seq, ref_len);
            hap->bases[pos]     = (ref_seq[pos] == 'A') ? 'C' : 'A';
            hap->bases[pos + 1] = (ref_seq[pos + 1] == 'G') ? 'T' : 'G';
            hap->len = ref_len;
            hap->variant_type = 4;
        }
    }

    /* Synthesize 32 reads drawn from true genotype (het 0/1 on even regions, hom-alt 1/1 on odd) */
    uint16_t true_alt_idx = 1u + (region_idx % 7u);
    uint16_t is_hom_alt = (region_idx & 1u);

    for (uint16_t r = 0; r < PAIRHMM_MAX_READS; r++) {
        PairHmmRead *rd = &reg->reads[r];
        uint16_t src_hap = (is_hom_alt || (r & 1u)) ? true_alt_idx : 0u;
        const PairHmmHaplotype *src = &reg->haps[src_hap];

        uint16_t rlen = 72u + (uint16_t)(glorp_splitmix64(&rng) % 21u); /* 72..92 bp */
        if (rlen > src->len) rlen = src->len;
        uint16_t max_off = src->len - rlen;
        uint16_t off = (max_off > 0) ? (uint16_t)(glorp_splitmix64(&rng) % (max_off + 1u)) : 0u;

        rd->len = rlen;
        for (uint16_t i = 0; i < rlen; i++) {
            char b = src->bases[off + i];
            uint8_t bq = (uint8_t)(24u + (glorp_splitmix64(&rng) % 16u)); /* Q24..Q39 */
            /* Inject ~2% sequencing error */
            if ((glorp_splitmix64(&rng) % 50u) == 0u) {
                b = BASES[(glorp_splitmix64(&rng) + 1u) & 3u];
                bq = 12u;
            }
            rd->bases[i] = b;
            rd->base_quals[i] = bq;
            rd->ins_quals[i] = 42u;
            rd->del_quals[i] = 42u;
            rd->gcp_quals[i] = 10u;
        }
    }
}
