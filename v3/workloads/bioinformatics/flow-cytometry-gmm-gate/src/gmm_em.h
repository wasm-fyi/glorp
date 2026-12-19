#pragma once
#include <stdint.h>
#include <stddef.h>

#define FCS_N_EVENTS 2048
#define FCS_DIM 12
#define FCS_VEC4 (FCS_DIM / 4)
#define GMM_K 8

typedef struct {
    float data[FCS_N_EVENTS * FCS_DIM]; // 2048 x 12 row-major, 16-byte aligned in heap
    float chan_mean[FCS_DIM];
    float chan_std[FCS_DIM];
    uint8_t true_pop[FCS_N_EVENTS];
} FcsDataset;

typedef struct {
    float pi[GMM_K];
    float mu[GMM_K][FCS_DIM];
    float cov[GMM_K][FCS_DIM][FCS_DIM];
    float linv[GMM_K][FCS_DIM][FCS_DIM]; // L^{-1} lower-triangular precision factor
    float log_det[GMM_K];
    float resp[FCS_N_EVENTS * GMM_K];
    int32_t assigned[FCS_N_EVENTS];
    int32_t gate_counts[GMM_K + 1]; // 0..7 + ungated(8)
    float gate_mfi[GMM_K][FCS_DIM];
    double total_ll;
    int32_t em_iters;
} GmmModel;

void fcs_synthesize_and_transform(FcsDataset *ds);
void gmm_init_kmeans_pp(GmmModel *m, const FcsDataset *ds);
void gmm_fit_em(GmmModel *m, const FcsDataset *ds, int32_t max_iters);
void gmm_assign_gates(GmmModel *m, const FcsDataset *ds);
