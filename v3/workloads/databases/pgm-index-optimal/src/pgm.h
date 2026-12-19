#ifndef PGM_H
#define PGM_H

#include <stdint.h>
#include <stddef.h>

typedef struct PGMSegment {
    uint64_t key;
    double   slope;
    double   intercept;
} PGMSegment;

typedef struct PGMLevel {
    PGMSegment *segs;
    uint32_t    len;
    uint32_t    cap;
} PGMLevel;

#define PGM_MAX_LEVELS 8u

typedef struct PGMIndex {
    const uint64_t *keys;
    uint32_t        n_keys;
    uint32_t        eps;
    uint32_t        eps_rec;
    PGMLevel        levels[PGM_MAX_LEVELS];
    uint32_t        num_levels;
} PGMIndex;

/* Implemented in src/pgm_hints.wat with @metadata.code.branch_hint */
extern uint32_t pgm_hinted_lower_bound(const uint64_t *keys, uint32_t lo, uint32_t hi, uint64_t target);

void pgm_build(PGMIndex *idx, const uint64_t *sorted_keys, uint32_t n_keys, uint32_t eps, uint32_t eps_rec);
uint32_t pgm_lower_bound(const PGMIndex *idx, uint64_t key);
void pgm_batch_predict_4(const PGMIndex *idx, const uint64_t keys[4], uint32_t out_pos[4]);

#endif
