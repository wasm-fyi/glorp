#ifndef CUCKOO_FILTER_H
#define CUCKOO_FILTER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define CUCKOO_SLOTS_PER_BUCKET 4u
#define CUCKOO_MAX_KICKS        500u
#define CUCKOO_STASH_CAP        32u

typedef struct {
    uint16_t slots[CUCKOO_SLOTS_PER_BUCKET];
} CuckooBucket;

typedef struct {
    uint32_t bucket_idx;
    uint16_t fp;
    uint16_t valid;
} CuckooStashEntry;

typedef struct {
    CuckooBucket *buckets;
    uint32_t num_buckets;
    uint32_t bucket_mask;
    uint32_t item_count;
    uint64_t total_kicks;
    uint32_t stash_len;
    uint64_t prng_state;
    CuckooStashEntry stash[CUCKOO_STASH_CAP];
} CuckooFilter;

/* Initialize filter with power-of-two bucket count (allocated via glorp_calloc). */
CuckooFilter *cuckoo_create(uint32_t num_buckets);
void cuckoo_reset(CuckooFilter *cf);
bool cuckoo_insert(CuckooFilter *cf, const void *key, size_t len);
bool cuckoo_lookup(const CuckooFilter *cf, const void *key, size_t len);
bool cuckoo_delete(CuckooFilter *cf, const void *key, size_t len);
uint32_t cuckoo_count_occupied_simd(const CuckooFilter *cf);

#endif /* CUCKOO_FILTER_H */
