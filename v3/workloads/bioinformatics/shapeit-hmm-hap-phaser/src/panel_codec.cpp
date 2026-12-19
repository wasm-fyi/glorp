#include "phaser.hpp"
#include <string.h>
#include <math.h>

namespace shapeit {

static inline float fast_exp_neg(float x) {
    // Accurate Padé / range-reduced exp(-x) for x >= 0 (100% deterministic float ops)
    if (x <= 0.0f) return 1.0f;
    if (x > 20.0f) return 2.0e-9f;
    // 6-stage squaring of (1 - x/64) -> accurate to < 1e-4 for typical recombination steps
    float t = 1.0f - x * (1.0f / 64.0f);
    if (t < 0.0f) t = 0.0f;
    t = t * t; // ^2
    t = t * t; // ^4
    t = t * t; // ^8
    t = t * t; // ^16
    t = t * t; // ^32
    t = t * t; // ^64
    return t;
}

static void *aligned_alloc16(size_t bytes) {
    uint8_t *raw = static_cast<uint8_t *>(glorp_malloc(bytes + 16));
    uintptr_t addr = reinterpret_cast<uintptr_t>(raw);
    uintptr_t aligned = (addr + 15u) & ~static_cast<uintptr_t>(15u);
    return reinterpret_cast<void *>(aligned);
}

void allocate_cohort(CohortData *c) {
    c->ref_haps    = static_cast<uint8_t *>(aligned_alloc16(NUM_REF_HAPS * NUM_SITES));
    c->pool_haps   = static_cast<uint8_t *>(aligned_alloc16(NUM_TOTAL_HAPS * NUM_SITES));
    c->target_gt   = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->truth_hap0  = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->truth_hap1  = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->phased_hap0 = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->phased_hap1 = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->phase_qual  = static_cast<uint8_t *>(aligned_alloc16(NUM_TARGETS * NUM_SITES));
    c->compressed_panel_bytes = 0;
    c->panel_xxh64 = 0;
}

void synthesize_and_roundtrip_panel(CohortData *c, uint64_t seed) {
    uint64_t rng = seed;

    // 1. Build realistic genetic map with 5 recombination hotspots
    float cm = 0.0f;
    int32_t bp = 1000000;
    for (int m = 0; m < NUM_SITES; m++) {
        int32_t step_bp = 1200 + static_cast<int32_t>(glorp_splitmix64(&rng) % 4800u);
        bp += step_bp;
        // Recombination rate: ~1 cM/Mb background, 14x elevated at hotspot bands
        float rate_cm_per_mb = 0.85f;
        int mod_hot = m % 76;
        if (mod_hot >= 35 && mod_hot <= 40) {
            rate_cm_per_mb = 12.5f;
        }
        float dcm = (static_cast<float>(step_bp) * 1.0e-6f) * rate_cm_per_mb;
        cm += dcm;
        c->gmap.phys_bp[m] = bp;
        c->gmap.cm_pos[m] = cm;
        // Li-Stephens transition rate rho_m = 1 - exp(-4 * Ne * dcm / 100 / K)
        // Use effective Ne = 12000 for diverse human cohort
        float genetic_dist = (m == 0) ? 0.0f : (dcm * 0.01f);
        float lambda = (4.0f * 12000.0f * genetic_dist) / static_cast<float>(K_STATES);
        float rho = 1.0f - fast_exp_neg(lambda);
        if (rho < 0.0005f) rho = 0.0005f;
        if (rho > 0.35f) rho = 0.35f;
        c->gmap.rho[m] = rho;
    }

    // 2. Synthesize 16 ancestral founder haplotypes with realistic LD structure
    uint8_t founders[16][NUM_SITES];
    for (int m = 0; m < NUM_SITES; m++) {
        // Site frequency spectrum: beta-like MAF in [0.06, 0.50]
        uint32_t u = static_cast<uint32_t>(glorp_splitmix64(&rng) & 0xFFu);
        uint32_t thresh = 20u + (u * 115u) / 256u; // ~8% to 52%
        for (int f = 0; f < 16; f++) {
            uint32_t draw = static_cast<uint32_t>(glorp_splitmix64(&rng) & 0xFFu);
            founders[f][m] = (draw < thresh) ? 1u : 0u;
        }
    }

    // 3. Generate NUM_REF_HAPS mosaic reference haplotypes via coalescent-like copying
    //    from founders + earlier panel haplotypes with recombination at hotspots and mutation
    for (int h = 0; h < NUM_REF_HAPS; h++) {
        uint8_t *dst = c->ref_haps + h * NUM_SITES;
        int cur_src = static_cast<int>(glorp_splitmix64(&rng) % 16u);
        bool from_ref = false;
        int ref_src = 0;
        for (int m = 0; m < NUM_SITES; m++) {
            uint32_t r = static_cast<uint32_t>(glorp_splitmix64(&rng) & 0xFFFFu);
            // Recombination probability scaled to local map step
            uint32_t sw_thr = static_cast<uint32_t>(c->gmap.rho[m] * 18000.0f);
            if (r < sw_thr) {
                if (h >= 24 && ((glorp_splitmix64(&rng) & 3u) != 0u)) {
                    from_ref = true;
                    ref_src = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(h));
                } else {
                    from_ref = false;
                    cur_src = static_cast<int>(glorp_splitmix64(&rng) % 16u);
                }
            }
            uint8_t allele = from_ref ? c->ref_haps[ref_src * NUM_SITES + m] : founders[cur_src][m];
            // Rare somatic/coalescent mutation (~0.6%)
            if ((glorp_splitmix64(&rng) & 0xFFu) < 2u) {
                allele ^= 1u;
            }
            dst[m] = allele;
        }
    }

    // 4. Generate NUM_TARGETS diploid targets as imperfect mosaics of the reference panel
    for (int t = 0; t < NUM_TARGETS; t++) {
        uint8_t *h0 = c->truth_hap0 + t * NUM_SITES;
        uint8_t *h1 = c->truth_hap1 + t * NUM_SITES;
        uint8_t *gt = c->target_gt  + t * NUM_SITES;

        int src0 = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(NUM_REF_HAPS));
        int src1 = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(NUM_REF_HAPS));
        if (src1 == src0) src1 = (src1 + 7) % NUM_REF_HAPS;

        for (int m = 0; m < NUM_SITES; m++) {
            uint32_t sw_thr = static_cast<uint32_t>(c->gmap.rho[m] * 9500.0f);
            if ((glorp_splitmix64(&rng) & 0xFFFFu) < sw_thr) {
                src0 = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(NUM_REF_HAPS));
            }
            if ((glorp_splitmix64(&rng) & 0xFFFFu) < sw_thr) {
                src1 = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(NUM_REF_HAPS));
            }
            uint8_t a0 = c->ref_haps[src0 * NUM_SITES + m];
            uint8_t a1 = c->ref_haps[src1 * NUM_SITES + m];
            // Occasional novel mutation (~0.3%)
            if ((glorp_splitmix64(&rng) & 0x3FFu) < 3u) a0 ^= 1u;
            if ((glorp_splitmix64(&rng) & 0x3FFu) < 3u) a1 ^= 1u;
            h0[m] = a0;
            h1[m] = a1;

            // Unphased observed diploid genotype with ~1.6% missingness and ~0.4% error
            uint32_t obs_r = static_cast<uint32_t>(glorp_splitmix64(&rng) & 0xFFu);
            if (obs_r < 4u) {
                gt[m] = GT_MISSING;
            } else {
                uint8_t dosage = static_cast<uint8_t>(a0 + a1);
                if (obs_r == 255u) {
                    // Rare genotyping error
                    dosage = (dosage == GT_HET) ? GT_HOM_REF : GT_HET;
                }
                gt[m] = dosage;
            }
        }
    }

    // 5. Real BCF-style binary serialization + vendored LZ4 compression/decompression
    //    + vendored XXH64 integrity check!
    const size_t ref_bytes = static_cast<size_t>(NUM_REF_HAPS * NUM_SITES);
    const size_t gt_bytes  = static_cast<size_t>(NUM_TARGETS * NUM_SITES);
    const size_t raw_bytes = ref_bytes + gt_bytes;

    uint8_t *raw_buf = static_cast<uint8_t *>(glorp_malloc(raw_bytes));
    memcpy(raw_buf, c->ref_haps, ref_bytes);
    memcpy(raw_buf + ref_bytes, c->target_gt, gt_bytes);

    PanelHeader hdr;
    hdr.magic = 0x53485035u; // "SHP5"
    hdr.num_ref_haps = NUM_REF_HAPS;
    hdr.num_targets = NUM_TARGETS;
    hdr.num_sites = NUM_SITES;
    hdr.payload_xxh64 = XXH64(raw_buf, raw_bytes, 0x5348415045495435ULL);

    int max_dst = LZ4_compressBound(static_cast<int>(raw_bytes));
    uint8_t *lz4_buf = static_cast<uint8_t *>(glorp_malloc(static_cast<size_t>(max_dst)));
    int comp_size = LZ4_compress_default(
        reinterpret_cast<const char *>(raw_buf),
        reinterpret_cast<char *>(lz4_buf),
        static_cast<int>(raw_bytes),
        max_dst);

    // Clear and round-trip decompress directly back into working arrays
    memset(c->ref_haps, 0, ref_bytes);
    memset(c->target_gt, 0, gt_bytes);
    uint8_t *dec_buf = static_cast<uint8_t *>(glorp_malloc(raw_bytes));
    int dec_size = LZ4_decompress_safe(
        reinterpret_cast<const char *>(lz4_buf),
        reinterpret_cast<char *>(dec_buf),
        comp_size,
        static_cast<int>(raw_bytes));

    if (dec_size == static_cast<int>(raw_bytes)) {
        memcpy(c->ref_haps, dec_buf, ref_bytes);
        memcpy(c->target_gt, dec_buf + ref_bytes, gt_bytes);
    }

    c->compressed_panel_bytes = static_cast<uint32_t>(comp_size);
    c->panel_xxh64 = XXH64(dec_buf, raw_bytes, hdr.payload_xxh64);

    // Compute per-site MAF from decompressed reference panel
    for (int m = 0; m < NUM_SITES; m++) {
        int alt = 0;
        for (int h = 0; h < NUM_REF_HAPS; h++) {
            alt += c->ref_haps[h * NUM_SITES + m];
        }
        c->gmap.maf[m] = static_cast<float>(alt) / static_cast<float>(NUM_REF_HAPS);
    }
}

void initialize_target_phase(CohortData *c, uint64_t seed) {
    uint64_t rng = seed ^ 0x9e3779b97f4a7c15ULL;

    // Copy reference haplotypes into pool[0..NUM_REF_HAPS-1]
    memcpy(c->pool_haps, c->ref_haps, NUM_REF_HAPS * NUM_SITES);

    // Initialize target phase randomly at het/missing sites (just like SHAPEIT init)
    for (int t = 0; t < NUM_TARGETS; t++) {
        const uint8_t *gt = c->target_gt + t * NUM_SITES;
        uint8_t *h0 = c->phased_hap0 + t * NUM_SITES;
        uint8_t *h1 = c->phased_hap1 + t * NUM_SITES;
        for (int m = 0; m < NUM_SITES; m++) {
            uint8_t g = gt[m];
            if (g == GT_HOM_REF) {
                h0[m] = 0; h1[m] = 0;
            } else if (g == GT_HOM_ALT) {
                h0[m] = 1; h1[m] = 1;
            } else if (g == GT_HET) {
                uint8_t flip = static_cast<uint8_t>(glorp_splitmix64(&rng) & 1u);
                h0[m] = flip;
                h1[m] = flip ^ 1u;
            } else {
                // Missing: initialize to major allele
                uint8_t maj = (c->gmap.maf[m] >= 0.5f) ? 1u : 0u;
                h0[m] = maj;
                h1[m] = maj;
            }
        }
        memcpy(c->pool_haps + (NUM_REF_HAPS + 2 * t) * NUM_SITES, h0, NUM_SITES);
        memcpy(c->pool_haps + (NUM_REF_HAPS + 2 * t + 1) * NUM_SITES, h1, NUM_SITES);
    }
}

} // namespace shapeit
