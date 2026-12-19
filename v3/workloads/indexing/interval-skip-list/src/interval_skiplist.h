#ifndef INTERVAL_SKIPLIST_H
#define INTERVAL_SKIPLIST_H

#include <stdint.h>
#include <stddef.h>

#define ISL_MAX_LEVEL 14
#define ISL_MAX_INTERVALS 4096

typedef struct {
    int32_t *items;
    uint32_t count;
    uint32_t cap;
} IslIdVec;

typedef struct IslNode {
    int32_t key;
    uint8_t level;
    uint8_t is_head;
    uint16_t pad;
    struct IslNode *forward[ISL_MAX_LEVEL];
    IslIdVec markers[ISL_MAX_LEVEL];
    IslIdVec eq_markers;
} IslNode;

typedef struct {
    int32_t lo;
    int32_t hi;
    int32_t weight;
    uint8_t active;
    uint8_t tag[16];
} IslIntervalMeta;

typedef struct {
    IslNode *head;
    uint8_t max_level;
    uint32_t node_count;
    uint32_t active_intervals;
    uint64_t total_marker_placements;
    uint64_t total_marker_removals;
    IslIntervalMeta intervals[ISL_MAX_INTERVALS];
} IntervalSkipList;

/* Core Hanson Interval Skip List operations */
IntervalSkipList *isl_create(void);
int isl_insert_interval(IntervalSkipList *isl, int32_t id, int32_t lo, int32_t hi, int32_t weight, const uint8_t tag16[16]);
int isl_remove_interval(IntervalSkipList *isl, int32_t id);
uint32_t isl_stab(const IntervalSkipList *isl, int32_t q, int32_t *out_ids, uint32_t cap);
uint64_t isl_structure_digest(const IntervalSkipList *isl);

/* Relaxed-SIMD batch scoring & filtering over stabbed intervals */
uint64_t isl_simd_score_stabbed(
    const IntervalSkipList *isl,
    const int32_t *stabbed_ids,
    uint32_t n,
    int32_t min_weight,
    int32_t max_weight,
    const int8_t query_weights[16]);

/* Wasm 3.0 exception helpers from src/isl_exn.wat */
extern void isl_exn_reset(void);
extern int32_t isl_validate_interval_exn(int32_t id, int32_t lo, int32_t hi, int32_t max_id);
extern int32_t isl_exn_fault_digest(void);

#endif /* INTERVAL_SKIPLIST_H */
