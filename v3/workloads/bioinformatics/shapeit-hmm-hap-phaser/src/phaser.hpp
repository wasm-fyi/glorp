#ifndef SHAPEIT_PHASER_HPP
#define SHAPEIT_PHASER_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

extern "C" {
#include "glorp_shim.h"
#include "xxhash.h"
#include "lz4.h"
}

namespace shapeit {

// Cohort & HMM dimensions (substantive multi-iteration phasing workload)
static constexpr int NUM_REF_HAPS     = 192;   // Reference panel haplotypes
static constexpr int NUM_TARGETS      = 24;    // Diploid target individuals to phase
static constexpr int NUM_TOTAL_HAPS   = NUM_REF_HAPS + 2 * NUM_TARGETS; // 240 total haplotypes
static constexpr int NUM_SITES        = 384;   // Polymorphic markers spanning ~3.2 cM
static constexpr int K_STATES         = 16;    // PBWT-selected surrogate haplotypes per target
static constexpr int K2_STATES        = K_STATES * K_STATES; // 256 diploid states
static constexpr int NUM_WINDOWS      = 6;     // Overlapping/tiled PBWT conditioning windows
static constexpr int WINDOW_SIZE      = NUM_SITES / NUM_WINDOWS; // 64 sites per window
static constexpr int NUM_ITERATIONS   = 3;     // Burn-in + 2 Gibbs refinement iterations

// Genotype codes for diploid targets:
//   0 = HomRef (0|0), 1 = Het (0/1 unphased), 2 = HomAlt (1|1), 3 = Missing (./.)
static constexpr uint8_t GT_HOM_REF = 0;
static constexpr uint8_t GT_HET     = 1;
static constexpr uint8_t GT_HOM_ALT = 2;
static constexpr uint8_t GT_MISSING = 3;

struct GeneticMap {
    float cm_pos[NUM_SITES];       // Cumulative genetic position in centiMorgans
    float rho[NUM_SITES];          // Recombination switch probability between m-1 and m
    float maf[NUM_SITES];          // Minor allele frequency per marker
    int32_t phys_bp[NUM_SITES];    // Physical genomic coordinate (bp)
};

// Packed binary panel wire format (compressed/decompressed with LZ4)
struct PanelHeader {
    uint32_t magic;
    uint32_t num_ref_haps;
    uint32_t num_targets;
    uint32_t num_sites;
    uint64_t payload_xxh64;
};

struct CohortData {
    GeneticMap gmap;
    // Reference panel: [NUM_REF_HAPS][NUM_SITES] (0 or 1 per allele)
    uint8_t *ref_haps;
    // Working haplotype pool (ref + current phased target haplotypes): [NUM_TOTAL_HAPS][NUM_SITES]
    uint8_t *pool_haps;
    // Unphased diploid target genotypes: [NUM_TARGETS][NUM_SITES] in {0,1,2,3}
    uint8_t *target_gt;
    // Ground-truth target haplotypes (used strictly for post-phasing switch error audit)
    uint8_t *truth_hap0;
    uint8_t *truth_hap1;
    // Phased output haplotypes: [NUM_TARGETS][NUM_SITES]
    uint8_t *phased_hap0;
    uint8_t *phased_hap1;
    // Posterior phase confidence Q-score [0..99] per target & site
    uint8_t *phase_qual;
    // LZ4 compression telemetry
    uint32_t compressed_panel_bytes;
    uint64_t panel_xxh64;
};

// PBWT prefix/divergence arrays across all sites
struct PbwtIndex {
    // Forward PBWT prefix permutation ppa[site][rank] and divergence div[site][rank]
    uint16_t *fwd_ppa; // [NUM_SITES][NUM_TOTAL_HAPS]
    uint16_t *fwd_div; // [NUM_SITES][NUM_TOTAL_HAPS]
    // Backward PBWT prefix permutation and divergence
    uint16_t *bwd_ppa; // [NUM_SITES][NUM_TOTAL_HAPS]
    uint16_t *bwd_div; // [NUM_SITES][NUM_TOTAL_HAPS]
    // Selected K conditioning surrogate indices for each (target, window)
    uint16_t *surrogates; // [NUM_TARGETS][NUM_WINDOWS][K_STATES]
};

// Reusable Li-Stephens diploid HMM workspace for one target individual
struct HmmWorkspace {
    // Forward normalized probabilities: [NUM_SITES][K2_STATES] (16-byte aligned)
    float *alpha;
    // Backward normalized probabilities: [NUM_SITES][K2_STATES] (16-byte aligned)
    float *beta;
    // Viterbi log-score ping-pong buffers & backpointers
    float *vit_prev;
    float *vit_curr;
    uint16_t *vit_back; // [NUM_SITES][K2_STATES]
    // Local copied K surrogate haplotypes for active target: [NUM_SITES][K_STATES]
    // (site-major layout for contiguous SIMD emission evaluation!)
    uint8_t *cond_alleles;
    // Per-site scaling factors & posterior phase probability P(0|1)
    float *fwd_scale;
    float *post_01;
    // Scratch marginals
    float row_sum[K_STATES] __attribute__((aligned(16)));
    float col_sum[K_STATES] __attribute__((aligned(16)));
};

struct PhasingMetrics {
    uint32_t total_hets;
    uint32_t switch_errors;
    uint32_t flip_errors;
    uint32_t missing_total;
    uint32_t missing_correct;
    uint32_t qual_hist[10]; // Binned Q-score [0..9, 10..19, ..., 90..99]
    int64_t  total_loglik_q8;
    uint32_t compressed_out_bytes;
    uint64_t digest_xxh64;
};

// panel_codec.cpp
void allocate_cohort(CohortData *c);
void synthesize_and_roundtrip_panel(CohortData *c, uint64_t seed);
void initialize_target_phase(CohortData *c, uint64_t seed);

// pbwt.cpp
void allocate_pbwt(PbwtIndex *p);
void build_bidirectional_pbwt(const CohortData *c, PbwtIndex *p, int active_haps);
void select_pbwt_surrogates(const CohortData *c, const PbwtIndex *p, int target_idx, int active_haps, uint16_t *out_surrogates);

// hmm_tailcall.cpp
void allocate_hmm(HmmWorkspace *w);
int64_t phase_target_diploid_hmm(
    const CohortData *c,
    const uint16_t *target_surrogates,
    int target_idx,
    int iter,
    HmmWorkspace *w,
    uint8_t *out_hap0,
    uint8_t *out_hap1,
    uint8_t *out_qual);

// evaluation.cpp
PhasingMetrics evaluate_and_pack_results(const CohortData *c, int64_t total_loglik_q8);

} // namespace shapeit

#endif // SHAPEIT_PHASER_HPP
