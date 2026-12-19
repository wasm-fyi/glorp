#ifndef SEIF_H
#define SEIF_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define SEIF_MAX_DIM   96
#define SEIF_MAX_NNZ   2400
#define SEIF_NUM_ROBOTS 3
#define SEIF_NUM_LMS    14

typedef struct {
    int32_t dim;
    double *Lambda;      /* dense-backed sparse-tracked dim x dim (max 96x96 = 73 KB) */
    uint8_t *active_nz;  /* dim x dim sparsity mask (1 if linked in Markov blanket) */
    double *eta;         /* dim */
    double *mu;          /* dim */
    int32_t row_nnz[SEIF_MAX_DIM];
    int32_t row_cols[SEIF_MAX_DIM][SEIF_MAX_DIM];
    int32_t updates_applied;
    int32_t marginalizations;
    int32_t pcg_iters_total;
} SeifState;

/* WasmGC factor graph exports (src/gc_seif_factors.wat) */
void   seif_gc_reset(void);
void   seif_gc_push_cam(int32_t var_a, int32_t var_b, double bearing, double weight);
void   seif_gc_push_range(int32_t var_a, int32_t var_b, double range, double bearing, double weight);
void   seif_gc_push_odom(int32_t var_a, int32_t var_b, double dx, double dy, double dth, double weight);
double seif_gc_eval_energy_tail(const double *mu_ptr);
int32_t seif_gc_count(void);

/* SEIF core operations */
void seif_init(SeifState *s, int32_t dim);
void seif_add_info(SeifState *s, const int32_t *idx, int32_t k,
                   const double *H_sub, const double *R_inv, const double *innov_lin, int32_t m);
void seif_marginalize_block(SeifState *s, int32_t start_col, int32_t block_dim);
int32_t seif_recover_mean_pcg(SeifState *s, int32_t max_iters, double tol);

#endif /* SEIF_H */
