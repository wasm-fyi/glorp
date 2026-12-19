#ifndef LHASH_H
#define LHASH_H

#include <stdint.h>
#include <stddef.h>

#define LH_BUCKET_SLOTS 16u
#define LH_INVALID_IDX  0xFFFFFFFFu

typedef struct LHBucket {
    uint8_t  fp[LH_BUCKET_SLOTS];   /* 8-bit fingerprint tags (0 = empty, 1..255 = occupied) */
    uint32_t count;
    uint32_t overflow_idx;          /* next overflow bucket index or LH_INVALID_IDX */
    uint64_t keys[LH_BUCKET_SLOTS];
    uint64_t vals[LH_BUCKET_SLOTS];
} LHBucket;

typedef struct LinearHash {
    uint32_t init_pow;      /* N0 = 1u << init_pow */
    uint32_t n0;
    uint32_t level;         /* current round i */
    uint32_t split_ptr;     /* next bucket p to split in [0, n0 << level) */
    uint32_t num_primary;   /* active primary buckets = (n0 << level) + split_ptr */
    uint32_t dir_cap;
    uint32_t *primary_dir;  /* primary_dir[b] -> index in pool */

    LHBucket *pool;
    uint32_t pool_used;
    uint32_t pool_cap;
    uint32_t free_head;     /* freelist of recycled overflow/contracted buckets */

    uint64_t num_items;
    uint64_t total_splits;
    uint64_t total_merges;
    uint64_t total_overflows;
    uint32_t load_hi_pct;
    uint32_t load_lo_pct;
    uint64_t hash_seed;
} LinearHash;

void lh_init(LinearHash *lh, uint32_t init_pow, uint64_t seed);
void lh_put(LinearHash *lh, uint64_t key, uint64_t val);
int  lh_get(const LinearHash *lh, uint64_t key, uint64_t *out_val);
int  lh_del(LinearHash *lh, uint64_t key);
uint64_t lh_verify_and_digest(const LinearHash *lh);

#endif
