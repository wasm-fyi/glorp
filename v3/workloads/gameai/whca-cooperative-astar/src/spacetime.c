#include "whca.h"
#include "string.h"
#include <wasm_simd128.h>

static inline uint64_t pack_vertex_key(int16_t x, int16_t y, int16_t t) {
    /* Bit 63 == 0 distinguishes vertex keys from edge keys */
    return ((uint64_t)(uint16_t)t << 20) | ((uint64_t)(uint16_t)y << 10) | (uint64_t)(uint16_t)x;
}

static inline uint64_t pack_edge_key(int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t t) {
    /* Directed edge key (x0,y0 -> x1,y1, t) with tag bit 63 = 1 */
    return (1ULL << 63)
         | ((uint64_t)(uint16_t)t << 40)
         | ((uint64_t)(uint16_t)y0 << 30)
         | ((uint64_t)(uint16_t)x0 << 20)
         | ((uint64_t)(uint16_t)y1 << 10)
         | (uint64_t)(uint16_t)x1;
}

static inline uint32_t hash_key(uint64_t k) {
    k ^= k >> 33;
    k *= 0xff51afd7ed558ccdULL;
    k ^= k >> 33;
    k *= 0xc4ceb9fe1a85ec53ULL;
    k ^= k >> 33;
    return (uint32_t)k;
}

void st_reset(SpacetimeTable *st) {
    st->current_gen++;
    if (st->current_gen == 0) {
        memset(st->table, 0, sizeof(st->table));
        st->current_gen = 1;
    }
}

static void st_insert(SpacetimeTable *st, uint64_t key, int16_t agent) {
    uint32_t idx = hash_key(key) & ST_TABLE_MASK;
    for (uint32_t step = 0; step < 64; step++) {
        uint32_t slot = (idx + step) & ST_TABLE_MASK;
        StEntry *e = &st->table[slot];
        if (e->gen != st->current_gen || e->key == key) {
            e->key = key;
            e->gen = st->current_gen;
            e->agent_id = agent;
            st->insertions++;
            return;
        }
    }
}

static bool st_lookup(SpacetimeTable *st, uint64_t key, int16_t self_agent) {
    uint32_t idx = hash_key(key) & ST_TABLE_MASK;
    for (uint32_t step = 0; step < 64; step++) {
        uint32_t slot = (idx + step) & ST_TABLE_MASK;
        const StEntry *e = &st->table[slot];
        st->probes++;
        if (e->gen != st->current_gen) {
            return false;
        }
        if (e->key == key) {
            return e->agent_id != self_agent;
        }
    }
    return false;
}

void st_reserve_vertex(SpacetimeTable *st, int16_t x, int16_t y, int16_t t, int16_t agent) {
    st_insert(st, pack_vertex_key(x, y, t), agent);
}

void st_reserve_edge(SpacetimeTable *st, int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t t, int16_t agent) {
    st_insert(st, pack_edge_key(x0, y0, x1, y1, t), agent);
}

bool st_is_vertex_reserved(SpacetimeTable *st, int16_t x, int16_t y, int16_t t, int16_t self_agent) {
    return st_lookup(st, pack_vertex_key(x, y, t), self_agent);
}

bool st_is_edge_reserved(SpacetimeTable *st, int16_t x0, int16_t y0, int16_t x1, int16_t y1, int16_t t, int16_t self_agent) {
    /* Check if another agent already moves in the opposite direction (x1,y1 -> x0,y0) at tick t */
    return st_lookup(st, pack_edge_key(x1, y1, x0, y0, t), self_agent);
}

/*
 * Batch-evaluates 4 cardinal neighbor f-scores using Wasm 3.0 relaxed SIMD
 * (`wasm_i32x4_relaxed_laneselect`).
 */
void st_eval_4dirs_simd(const int32_t h_vals[4], const int32_t blocked[4], int32_t base_g, int32_t out_f[4]) {
    v128_t vh = wasm_v128_load(h_vals);
    v128_t vg = wasm_i32x4_splat(base_g + 1);
    v128_t vf = wasm_i32x4_add(vg, vh);
    v128_t vblk = wasm_v128_load(blocked);
    v128_t vmask = wasm_i32x4_ne(vblk, wasm_i32x4_splat(0));
    v128_t vinf = wasm_i32x4_splat(0x3FFFFFFF);
    v128_t res = wasm_i32x4_relaxed_laneselect(vinf, vf, vmask);
    wasm_v128_store(out_f, res);
}
