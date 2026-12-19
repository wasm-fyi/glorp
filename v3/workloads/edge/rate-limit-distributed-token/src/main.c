#include "limiter.h"

static PopReplica g_pops[4];

uint64_t benchmark(void) {
    glorp_heap_reset();

    for (uint32_t i = 0; i < 4u; i++) {
        replica_init(&g_pops[i], 0x20261219ULL);
    }

    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    // Simulate 40 time ticks across 4 regional PoP coordinators with periodic CRDT gossip merges
    for (uint32_t tick = 0; tick < 40u; tick++) {
        for (uint32_t c = 0; c < 4u; c++) {
            uint32_t pop_id = (c * 4u + (tick & 3u)) & 15u;
            replica_tick_refill_and_serve(&g_pops[c], pop_id, tick, &rng);
        }
        if ((tick & 3u) == 3u) {
            // Bidirectional ring CRDT state reconciliation
            for (uint32_t c = 0; c < 4u; c++) {
                replica_merge_crdt(&g_pops[c], &g_pops[(c + 1u) & 3u]);
            }
            for (uint32_t c = 0; c < 4u; c++) {
                replica_merge_crdt(&g_pops[(c + 1u) & 3u], &g_pops[c]);
            }
        }
    }

    // Final all-to-all convergence round
    for (uint32_t c = 1; c < 4u; c++) {
        replica_merge_crdt(&g_pops[0], &g_pops[c]);
    }
    for (uint32_t c = 1; c < 4u; c++) {
        replica_merge_crdt(&g_pops[c], &g_pops[0]);
    }

    // Verify bounded overshoot invariant across every tenant
    uint64_t total_allowed = 0;
    uint64_t total_throttled = 0;
    uint64_t total_borrows = 0;
    for (uint32_t t = 0; t < NUM_TENANTS; t++) {
        const TenantQuota *q = &g_pops[0].tenants[t];
        int32_t cons = 0;
        for (uint32_t p = 0; p < NUM_POPS; p++) {
            cons += q->consumed[p];
        }
        if (cons > q->global_limit + q->max_overshoot * 6) {
            __builtin_trap();
        }
    }
    for (uint32_t c = 0; c < 4u; c++) {
        for (uint32_t t = 0; t < NUM_TENANTS; t++) {
            total_allowed += g_pops[c].tenants[t].allowed_reqs;
            total_throttled += g_pops[c].tenants[t].throttled_reqs;
            total_borrows += g_pops[c].tenants[t].borrow_events;
        }
    }
    if (total_allowed < 200u || total_throttled < 50u || total_borrows < 10u) {
        __builtin_trap();
    }

    uint64_t acc = glorp_fnv1a64_init();
    for (uint32_t c = 0; c < 4u; c++) {
        acc = glorp_fnv1a64_u64(acc, replica_digest(&g_pops[c]));
    }
    acc = glorp_fnv1a64_u64(acc, total_allowed);
    acc = glorp_fnv1a64_u64(acc, total_throttled);
    acc = glorp_fnv1a64_u64(acc, total_borrows);
    return acc;
}
