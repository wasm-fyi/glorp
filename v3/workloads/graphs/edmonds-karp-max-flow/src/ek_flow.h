#ifndef EK_FLOW_H
#define EK_FLOW_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

void flow_arena_reset(void);
int64_t flow_guard_cap_exn(int64_t cap, int32_t eid);
void flow_edge_write(int32_t idx, int32_t to, int32_t next, int64_t cap, int64_t orig_cap);
int32_t flow_edge_to(int32_t idx);
int32_t flow_edge_next(int32_t idx);
int64_t flow_edge_cap(int32_t idx);
int64_t flow_edge_orig_cap(int32_t idx);
void flow_edge_add_cap(int32_t idx, int64_t delta);

typedef struct {
    int32_t n;
    int32_t s;
    int32_t t;
    int32_t edge_cnt;
    int32_t *head;
} EkNetwork;

typedef struct {
    int64_t max_flow;
    int64_t min_cut;
    uint32_t augmentations;
    uint32_t bfs_visits;
    uint32_t s_side_count;
    uint64_t simd_digest;
} EkResult;

EkNetwork *ek_net_create(int32_t n, int32_t s, int32_t t);
void ek_net_add_edge(EkNetwork *net, int32_t u, int32_t v, int64_t cap);
EkResult ek_solve_and_verify(EkNetwork *net, uint64_t seed);

#endif
