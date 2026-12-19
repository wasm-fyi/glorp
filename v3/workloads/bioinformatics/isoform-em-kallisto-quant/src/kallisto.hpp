#ifndef KALLISTO_HPP
#define KALLISTO_HPP

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

constexpr int KMER_LEN = 15;
constexpr int READ_LEN = 36;
constexpr int N_GENES = 64;
constexpr int N_FRAGMENTS = 4800;

struct Transcript {
    uint16_t id;
    uint16_t gene_id;
    uint32_t seq_off;
    uint16_t seq_len;
    float gc_frac;
    float true_tpm;
};

struct ReadFragment {
    char r1[READ_LEN];
    char r2[READ_LEN];
    uint16_t true_tx;
    uint16_t frag_len;
};

struct TranscriptomeData {
    Transcript *txs;
    int n_tx;
    char *seq_pool;
    uint32_t seq_pool_len;
    uint32_t lz4_comp_bytes;
    ReadFragment *reads;
    int n_reads;
};

/* Sparse Bipartite EC-to-Transcript CSR Matrix */
struct EcMatrix {
    int n_ecs;
    uint32_t *ec_row_ptr;   /* [n_ecs + 1] offsets into ec_tx_ids */
    uint16_t *ec_tx_ids;    /* sorted compatible transcript IDs per EC */
    uint32_t *ec_counts;    /* read count c_e per equivalence class */
    uint32_t total_mapped;
    uint32_t unique_mapped;
    double mean_frag_len;
    double sd_frag_len;
};

struct QuantResult {
    double *est_counts;
    double *tpm;
    double *boot_tpm_mean;
    double *boot_tpm_sd;
    double *eff_lengths;
    double final_ll;
    int em_iters;
    double pearson_tpm_r;
};

TranscriptomeData *build_transcriptome_and_reads(uint64_t *rng);
EcMatrix *pseudoalign_reads(const TranscriptomeData *td);
QuantResult *run_kallisto_em_and_bootstrap(
    const TranscriptomeData *td,
    const EcMatrix *ec,
    uint64_t *rng
);

#endif /* KALLISTO_HPP */
