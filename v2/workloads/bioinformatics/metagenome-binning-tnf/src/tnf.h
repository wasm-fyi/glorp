#ifndef TNF_BINNING_H
#define TNF_BINNING_H

#include <stdint.h>

#define TNF_DIM 136
#define NUM_GENOMES 6
#define NUM_CONTIGS 96
#define MAX_CONTIG_LEN 3200

typedef struct {
    uint8_t map256[256];
    float tnf_vecs[NUM_CONTIGS][TNF_DIM]; // L2-normalized CLR-transformed TNF vectors
    float sim_matrix[NUM_CONTIGS][NUM_CONTIGS];
    int32_t contig_len[NUM_CONTIGS];
    int32_t true_bin[NUM_CONTIGS];
    int32_t pred_bin[NUM_CONTIGS];
    uint32_t sim_hist[8];
    double mean_silhouette;
    double ari_score;
} TnfWorkspace;

void init_tnf_lookup(uint8_t map256[256]);
TnfWorkspace* build_metagenome_contigs(uint64_t seed);
void compute_tnf_vectors_simd(TnfWorkspace* ws, const uint8_t* contig_bufs, const int32_t* offsets);
void compute_cosine_matrix_simd(TnfWorkspace* ws);
void cluster_contigs_kmedoids(TnfWorkspace* ws, int max_iters);

#endif // TNF_BINNING_H
