#ifndef LIMITER_H
#define LIMITER_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define NUM_POPS 16
#define NUM_TENANTS 48

typedef struct __attribute__((aligned(16))) {
    int32_t allocated[NUM_POPS];   // Initial/granted escrow per PoP (monotonic)
    int32_t reclaimed[NUM_POPS];   // Monotonic surplus returned to global escrow pool
    int32_t borrowed[NUM_POPS];    // Monotonic escrow loans granted to PoP
    int32_t consumed[NUM_POPS];    // Monotonic local consumption debt per PoP
    float   ewma_rate[NUM_POPS];   // Smoothed arrival rate for rebalance weighting
    int32_t global_limit;          // Target global quota per window
    int32_t max_overshoot;         // Strict bounded overshoot ceiling
    uint32_t allowed_reqs;
    uint32_t throttled_reqs;
    uint32_t borrow_events;
} TenantQuota;

typedef struct {
    TenantQuota tenants[NUM_TENANTS];
} PopReplica;

void replica_init(PopReplica *rep, uint64_t seed);
void replica_tick_refill_and_serve(PopReplica *rep, uint32_t pop_id, uint32_t tick, uint64_t *rng);
void replica_rebalance_escrow(PopReplica *rep, uint32_t pop_id);
void replica_merge_crdt(PopReplica *dst, const PopReplica *src);
uint64_t replica_digest(const PopReplica *rep);

#endif
