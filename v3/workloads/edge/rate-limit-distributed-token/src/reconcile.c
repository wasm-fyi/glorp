#include "limiter.h"
#include "xxhash.h"
#include <string.h>

void replica_init(PopReplica *rep, uint64_t seed) {
    memset(rep, 0, sizeof(*rep));
    for (uint32_t t = 0; t < NUM_TENANTS; t++) {
        TenantQuota *q = &rep->tenants[t];
        int32_t base_quota = 320 + (int32_t)((seed + t * 97u) % 480u);
        q->global_limit = (base_quota / NUM_POPS) * NUM_POPS;
        q->max_overshoot = q->global_limit / 10 + 16; // bounded overshoot per window
        int32_t per_pop = q->global_limit / NUM_POPS;
        for (uint32_t p = 0; p < NUM_POPS; p++) {
            q->allocated[p] = per_pop;
            q->ewma_rate[p] = 2.0f;
        }
    }
}

void replica_tick_refill_and_serve(PopReplica *rep, uint32_t pop_id, uint32_t tick, uint64_t *rng) {
    const v128_t alpha = wasm_f32x4_splat(0.25f);
    const v128_t one_minus_alpha = wasm_f32x4_splat(0.75f);
    const v128_t v_zero_f = wasm_f32x4_splat(0.0f);
    const v128_t v_cap_f = wasm_f32x4_splat(200.0f);

    for (uint32_t t = 0; t < NUM_TENANTS; t++) {
        TenantQuota *q = &rep->tenants[t];
        uint64_t r = glorp_splitmix64(rng);

        // Skewed traffic: PoPs 0..7 see high bursts, 8..15 stay mostly quiet
        uint32_t hotspot = (pop_id < 4u) ? 5u : ((pop_id < 8u) ? 3u : 1u);
        uint32_t burst = ((t + tick) % 5u == pop_id % 5u) ? 2u : 1u;
        int32_t demand = (int32_t)((r % 6u + 1u) * hotspot * burst);

        q->ewma_rate[pop_id] = 0.75f * q->ewma_rate[pop_id] + 0.25f * (float)demand;
        for (uint32_t base = 0; base < NUM_POPS; base += 4u) {
            v128_t ewma = wasm_v128_load(&q->ewma_rate[base]);
            v128_t scaled = wasm_f32x4_relaxed_madd(ewma, one_minus_alpha, wasm_f32x4_mul(alpha, ewma));
            scaled = wasm_f32x4_relaxed_max(v_zero_f, wasm_f32x4_relaxed_min(v_cap_f, scaled));
            wasm_v128_store(&q->ewma_rate[base], scaled);
        }

        int32_t avail = q->allocated[pop_id] - q->reclaimed[pop_id] + q->borrowed[pop_id] - q->consumed[pop_id];
        if (avail >= demand) {
            q->consumed[pop_id] += demand;
            q->allowed_reqs++;
        } else {
            replica_rebalance_escrow(rep, pop_id);
            avail = q->allocated[pop_id] - q->reclaimed[pop_id] + q->borrowed[pop_id] - q->consumed[pop_id];
            if (avail >= demand) {
                q->consumed[pop_id] += demand;
                q->allowed_reqs++;
            } else {
                q->throttled_reqs++;
            }
        }
    }
}

void replica_rebalance_escrow(PopReplica *rep, uint32_t pop_id) {
    const v128_t v_zero = wasm_i32x4_splat(0);
    const v128_t v_half = wasm_f32x4_splat(0.5f);

    for (uint32_t t = 0; t < NUM_TENANTS; t++) {
        TenantQuota *q = &rep->tenants[t];

        v128_t sum_c = v_zero;
        for (uint32_t base = 0; base < NUM_POPS; base += 4u) {
            sum_c = wasm_i32x4_add(sum_c, wasm_v128_load(&q->consumed[base]));
        }
        int32_t total_consumed =
            wasm_i32x4_extract_lane(sum_c, 0) + wasm_i32x4_extract_lane(sum_c, 1) +
            wasm_i32x4_extract_lane(sum_c, 2) + wasm_i32x4_extract_lane(sum_c, 3);

        int32_t global_cap = q->global_limit + q->max_overshoot;
        if (total_consumed >= q->global_limit) continue;

        int32_t donor_pool = 0;
        for (uint32_t base = 0; base < NUM_POPS; base += 4u) {
            v128_t alloc_v = wasm_v128_load(&q->allocated[base]);
            v128_t recl_v  = wasm_v128_load(&q->reclaimed[base]);
            v128_t cons_v  = wasm_v128_load(&q->consumed[base]);
            v128_t rem_v   = wasm_i32x4_sub(wasm_i32x4_sub(alloc_v, recl_v), cons_v);
            v128_t mask_v  = wasm_i32x4_gt(rem_v, wasm_i32x4_splat(4));
            v128_t half_rem = wasm_i32x4_relaxed_trunc_f32x4(
                wasm_f32x4_mul(wasm_f32x4_convert_i32x4(rem_v), v_half));
            v128_t take_v  = wasm_i32x4_relaxed_laneselect(half_rem, v_zero, mask_v);

            int32_t t0 = wasm_i32x4_extract_lane(take_v, 0);
            int32_t t1 = wasm_i32x4_extract_lane(take_v, 1);
            int32_t t2 = wasm_i32x4_extract_lane(take_v, 2);
            int32_t t3 = wasm_i32x4_extract_lane(take_v, 3);
            if (base + 0u != pop_id && t0 > 0) { q->reclaimed[base + 0u] += t0; donor_pool += t0; }
            if (base + 1u != pop_id && t1 > 0) { q->reclaimed[base + 1u] += t1; donor_pool += t1; }
            if (base + 2u != pop_id && t2 > 0) { q->reclaimed[base + 2u] += t2; donor_pool += t2; }
            if (base + 3u != pop_id && t3 > 0) { q->reclaimed[base + 3u] += t3; donor_pool += t3; }
        }
        if (donor_pool > 0) {
            int32_t max_grant = global_cap - total_consumed;
            int32_t grant = donor_pool < max_grant ? donor_pool : max_grant;
            if (grant > 0) {
                q->borrowed[pop_id] += grant;
                q->borrow_events++;
            }
        }
    }
}

void replica_merge_crdt(PopReplica *dst, const PopReplica *src) {
    for (uint32_t t = 0; t < NUM_TENANTS; t++) {
        TenantQuota *d = &dst->tenants[t];
        const TenantQuota *s = &src->tenants[t];

        for (uint32_t base = 0; base < NUM_POPS; base += 4u) {
            v128_t da = wasm_v128_load(&d->allocated[base]);
            v128_t sa = wasm_v128_load(&s->allocated[base]);
            wasm_v128_store(&d->allocated[base], wasm_i32x4_relaxed_laneselect(sa, da, wasm_i32x4_gt(sa, da)));

            v128_t dr = wasm_v128_load(&d->reclaimed[base]);
            v128_t sr = wasm_v128_load(&s->reclaimed[base]);
            wasm_v128_store(&d->reclaimed[base], wasm_i32x4_relaxed_laneselect(sr, dr, wasm_i32x4_gt(sr, dr)));

            v128_t dc = wasm_v128_load(&d->consumed[base]);
            v128_t sc = wasm_v128_load(&s->consumed[base]);
            wasm_v128_store(&d->consumed[base], wasm_i32x4_relaxed_laneselect(sc, dc, wasm_i32x4_gt(sc, dc)));

            v128_t db = wasm_v128_load(&d->borrowed[base]);
            v128_t sb = wasm_v128_load(&s->borrowed[base]);
            wasm_v128_store(&d->borrowed[base], wasm_i32x4_relaxed_laneselect(sb, db, wasm_i32x4_gt(sb, db)));

            v128_t de = wasm_v128_load(&d->ewma_rate[base]);
            v128_t se = wasm_v128_load(&s->ewma_rate[base]);
            wasm_v128_store(&d->ewma_rate[base], wasm_f32x4_relaxed_max(de, se));
        }
    }
}

uint64_t replica_digest(const PopReplica *rep) {
    return XXH64(rep, sizeof(*rep), 0x9e3779b97f4a7c15ULL);
}
