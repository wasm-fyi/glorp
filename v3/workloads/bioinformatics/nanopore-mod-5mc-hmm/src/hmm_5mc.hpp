#ifndef HMM_5MC_HPP
#define HMM_5MC_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" int32_t mm_ml_validate_guard(
    int32_t mm_valid,
    int32_t mm_count,
    int32_t ml_count,
    int32_t cpg_idx,
    int32_t num_cpg,
    double llr_scaled);

struct CpGIsland {
    uint32_t island_id;
    uint32_t chrom_id;
    int32_t start_pos;
    int32_t end_pos;
    uint32_t first_cpg_idx;
    uint32_t cpg_count;
    float true_meth_level;
};

struct CpGSite {
    uint32_t island_id;
    uint32_t chrom_id;
    int32_t ref_pos; // position of 'C' in CG on '+' strand
    float true_beta;
    // Aggregated strand-specific posterior statistics
    uint32_t fwd_meth;
    uint32_t fwd_unmeth;
    uint32_t rev_meth;
    uint32_t rev_unmeth;
    uint32_t ambiguous;
    double fwd_llr_sum;
    double rev_llr_sum;
    double post_beta_sum;
    uint32_t cov_count;
};

struct ReadCpGObs {
    uint32_t cpg_idx;
    int32_t ref_pos;
    double llr;       // raw log(P(5mC)/P(C)) from ML tag
    double post_prob; // HMM smoothed P(methylated | read)
};

struct NanoporeRead {
    uint32_t read_id;
    uint32_t chrom_id;
    int32_t ref_start;
    bool is_reverse;
    uint16_t seq_len;
    char *seq;
    char *cigar;
    char *mm_tag;
    uint8_t *ml_probs;
    uint16_t ml_len;
};

struct MethylationDataset {
    static constexpr uint32_t NUM_CHROMS = 4;
    static constexpr uint32_t CHROM_LEN = 12000;
    static constexpr uint32_t NUM_ISLANDS = 16;
    static constexpr uint32_t NUM_READS = 220;

    char *chrom_seq[NUM_CHROMS];
    CpGIsland *islands;
    CpGSite *sites;
    uint32_t num_sites;
    NanoporeRead *reads;
    uint32_t num_reads;
};

struct DecodeStats {
    uint32_t decoded_reads;
    uint32_t malformed_mm_exn;
    uint32_t ml_mismatch_exn;
    uint32_t oob_cpg_exn;
    uint32_t total_cpg_obs;
};

void build_methylation_dataset(MethylationDataset &ds, uint64_t seed);
uint32_t decode_read_mm_ml(
    const MethylationDataset &ds,
    const NanoporeRead &read,
    ReadCpGObs *out_obs,
    uint32_t max_obs,
    DecodeStats &stats);

void run_cpg_hmm_and_aggregate(
    MethylationDataset &ds,
    DecodeStats &stats);

#endif
