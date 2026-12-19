#ifndef TTC_H
#define TTC_H

#include <stdint.h>
#include <stddef.h>

#define TTC_MAX_AGENTS 192

/* Multi-memory slab FFI (resolved by wasm-merge against src/ttc_mem.wat) */
void ttc_mem_reset(void);
void ttc_mem_store(uint32_t dst_off, const void *src_m0, uint32_t nbytes);
void ttc_mem_load(void *dst_m0, uint32_t src_off, uint32_t nbytes);
uint64_t ttc_mem_digest(uint32_t active_bytes);

typedef struct {
    int32_t n_agents;
    int32_t match[TTC_MAX_AGENTS];      /* match[i] = item assigned to agent i */
    int32_t uf_parent[TTC_MAX_AGENTS];  /* cycle-peeling union-find parent */
    int32_t uf_size[TTC_MAX_AGENTS];    /* cycle component size */
    int32_t rounds;
    int32_t cycles_peeled;
    uint64_t total_rank_sum;
} ttc_housing_result_t;

typedef struct {
    int32_t n_pairs;       /* incompatible patient-donor pairs */
    int32_t n_altruistic;  /* non-directed altruistic donors */
    int32_t match[TTC_MAX_AGENTS]; /* matched donor index, or -1 = wait-list */
    int32_t rounds;
    int32_t cycles_peeled;
    int32_t chains_peeled;
    int32_t matched_count;
    uint64_t total_score;
} ttc_kidney_result_t;

void ttc_solve_housing(int32_t n, uint64_t seed, ttc_housing_result_t *out);
void ttc_solve_kidney(int32_t n_pairs, int32_t n_altruistic, uint64_t seed, ttc_kidney_result_t *out);

#endif /* TTC_H */
