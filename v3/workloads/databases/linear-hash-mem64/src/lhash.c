#include "lhash.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

static inline uint64_t lh_hash(const LinearHash *lh, uint64_t key) {
    return XXH64(&key, sizeof(key), lh->hash_seed);
}

static inline uint8_t lh_fp_from_hash(uint64_t h) {
    uint8_t f = (uint8_t)(h >> 56);
    return f == 0 ? 1u : f;
}

static inline uint32_t lh_addr(const LinearHash *lh, uint64_t h) {
    uint32_t mask0 = (lh->n0 << lh->level) - 1u;
    uint32_t idx = (uint32_t)(h & (uint64_t)mask0);
    if (idx < lh->split_ptr) {
        uint32_t mask1 = (lh->n0 << (lh->level + 1u)) - 1u;
        idx = (uint32_t)(h & (uint64_t)mask1);
    }
    return idx;
}

static uint32_t lh_alloc_bucket(LinearHash *lh) {
    uint32_t idx;
    if (lh->free_head != LH_INVALID_IDX) {
        idx = lh->free_head;
        lh->free_head = lh->pool[idx].overflow_idx;
    } else {
        if (lh->pool_used == lh->pool_cap) {
            uint32_t new_cap = lh->pool_cap ? lh->pool_cap * 2u : 256u;
            lh->pool = (LHBucket *)glorp_realloc(lh->pool, (size_t)new_cap * sizeof(LHBucket));
            lh->pool_cap = new_cap;
        }
        idx = lh->pool_used++;
    }
    LHBucket *b = &lh->pool[idx];
    for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
        b->fp[i] = 0;
    }
    b->count = 0;
    b->overflow_idx = LH_INVALID_IDX;
    return idx;
}

static void lh_free_bucket(LinearHash *lh, uint32_t idx) {
    lh->pool[idx].count = 0;
    lh->pool[idx].overflow_idx = lh->free_head;
    lh->free_head = idx;
}

/* SIMD128 + relaxed-SIMD fingerprint probe over all 16 slots of a bucket */
static inline uint32_t lh_match_mask(const uint8_t fp[16], uint8_t needle) {
    v128_t v_fp = wasm_v128_load(fp);
    v128_t v_needle = wasm_i8x16_splat((int8_t)needle);
    v128_t eq = wasm_i8x16_eq(v_fp, v_needle);
    v128_t ones = wasm_i8x16_splat(1);
    v128_t zeros = wasm_i8x16_splat(0);
    v128_t sel = wasm_i8x16_relaxed_laneselect(ones, zeros, eq);
    v128_t cmp = wasm_i8x16_eq(sel, ones);
    return (uint32_t)wasm_i8x16_bitmask(cmp);
}

static inline uint32_t lh_empty_mask(const uint8_t fp[16]) {
    v128_t v_fp = wasm_v128_load(fp);
    v128_t zeros = wasm_i8x16_splat(0);
    return (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v_fp, zeros));
}

void lh_init(LinearHash *lh, uint32_t init_pow, uint64_t seed) {
    lh->init_pow = init_pow;
    lh->n0 = 1u << init_pow;
    lh->level = 0;
    lh->split_ptr = 0;
    lh->num_primary = lh->n0;
    lh->dir_cap = lh->n0 * 4u;
    lh->primary_dir = (uint32_t *)glorp_malloc((size_t)lh->dir_cap * sizeof(uint32_t));
    lh->pool_cap = lh->n0 * 4u;
    lh->pool = (LHBucket *)glorp_malloc((size_t)lh->pool_cap * sizeof(LHBucket));
    lh->pool_used = 0;
    lh->free_head = LH_INVALID_IDX;
    lh->num_items = 0;
    lh->total_splits = 0;
    lh->total_merges = 0;
    lh->total_overflows = 0;
    lh->load_hi_pct = 75u;
    lh->load_lo_pct = 30u;
    lh->hash_seed = seed;
    for (uint32_t i = 0; i < lh->n0; i++) {
        lh->primary_dir[i] = lh_alloc_bucket(lh);
    }
}

static void lh_insert_into_chain(LinearHash *lh, uint32_t head_idx, uint8_t fp, uint64_t key, uint64_t val) {
    uint32_t cur = head_idx;
    while (1) {
        LHBucket *b = &lh->pool[cur];
        if (b->count < LH_BUCKET_SLOTS) {
            uint32_t em = lh_empty_mask(b->fp);
            uint32_t slot = (uint32_t)__builtin_ctz(em);
            b->fp[slot] = fp;
            b->keys[slot] = key;
            b->vals[slot] = val;
            b->count++;
            return;
        }
        if (b->overflow_idx == LH_INVALID_IDX) {
            uint32_t ov = lh_alloc_bucket(lh);
            lh->pool[cur].overflow_idx = ov;
            lh->total_overflows++;
            LHBucket *ob = &lh->pool[ov];
            ob->fp[0] = fp;
            ob->keys[0] = key;
            ob->vals[0] = val;
            ob->count = 1u;
            return;
        }
        cur = b->overflow_idx;
    }
}

static void lh_split_next(LinearHash *lh) {
    uint32_t old_b = lh->split_ptr;
    uint32_t new_b = old_b + (lh->n0 << lh->level);
    if (new_b >= lh->dir_cap) {
        uint32_t new_cap = lh->dir_cap * 2u;
        lh->primary_dir = (uint32_t *)glorp_realloc(lh->primary_dir, (size_t)new_cap * sizeof(uint32_t));
        lh->dir_cap = new_cap;
    }

    uint32_t old_head = lh->primary_dir[old_b];
    uint32_t new_head = lh_alloc_bucket(lh);
    lh->primary_dir[new_b] = new_head;

    /* Detach existing chain from old_b and reset primary bucket */
    uint32_t old_ov = lh->pool[old_head].overflow_idx;
    LHBucket tmp_first = lh->pool[old_head];
    for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
        lh->pool[old_head].fp[i] = 0;
    }
    lh->pool[old_head].count = 0;
    lh->pool[old_head].overflow_idx = LH_INVALID_IDX;

    uint32_t bit_pos = lh->level + lh->init_pow;

    /* Advance split pointer before or after redistributing using bit_pos */
    lh->split_ptr++;
    lh->num_primary++;
    if (lh->split_ptr == (lh->n0 << lh->level)) {
        lh->level++;
        lh->split_ptr = 0;
    }
    lh->total_splits++;

    /* Redistribute entries from detached first bucket */
    for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
        if (tmp_first.fp[i] != 0) {
            uint64_t k = tmp_first.keys[i];
            uint64_t h = lh_hash(lh, k);
            uint32_t target = ((h >> bit_pos) & 1ULL) ? new_head : old_head;
            lh_insert_into_chain(lh, target, tmp_first.fp[i], k, tmp_first.vals[i]);
        }
    }

    /* Redistribute and free detached overflow chain */
    uint32_t cur = old_ov;
    while (cur != LH_INVALID_IDX) {
        LHBucket ob = lh->pool[cur];
        uint32_t next = ob.overflow_idx;
        lh_free_bucket(lh, cur);
        for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
            if (ob.fp[i] != 0) {
                uint64_t k = ob.keys[i];
                uint64_t h = lh_hash(lh, k);
                uint32_t target = ((h >> bit_pos) & 1ULL) ? new_head : old_head;
                lh_insert_into_chain(lh, target, ob.fp[i], k, ob.vals[i]);
            }
        }
        cur = next;
    }
}

static void lh_merge_prev(LinearHash *lh) {
    if (lh->num_primary <= lh->n0) return;

    if (lh->split_ptr == 0) {
        lh->level--;
        lh->split_ptr = (lh->n0 << lh->level) - 1u;
    } else {
        lh->split_ptr--;
    }
    uint32_t keep_b = lh->split_ptr;
    uint32_t drop_b = keep_b + (lh->n0 << lh->level);
    lh->num_primary--;
    lh->total_merges++;

    uint32_t keep_head = lh->primary_dir[keep_b];
    uint32_t cur = lh->primary_dir[drop_b];
    while (cur != LH_INVALID_IDX) {
        LHBucket ob = lh->pool[cur];
        uint32_t next = ob.overflow_idx;
        lh_free_bucket(lh, cur);
        for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
            if (ob.fp[i] != 0) {
                lh_insert_into_chain(lh, keep_head, ob.fp[i], ob.keys[i], ob.vals[i]);
            }
        }
        cur = next;
    }
}

void lh_put(LinearHash *lh, uint64_t key, uint64_t val) {
    uint64_t h = lh_hash(lh, key);
    uint8_t fp = lh_fp_from_hash(h);
    uint32_t b_idx = lh_addr(lh, h);
    uint32_t cur = lh->primary_dir[b_idx];

    /* Check if key already exists in chain */
    while (cur != LH_INVALID_IDX) {
        LHBucket *b = &lh->pool[cur];
        uint32_t m = lh_match_mask(b->fp, fp);
        while (m) {
            uint32_t slot = (uint32_t)__builtin_ctz(m);
            if (b->keys[slot] == key) {
                b->vals[slot] = val;
                return;
            }
            m &= (m - 1u);
        }
        cur = b->overflow_idx;
    }

    lh_insert_into_chain(lh, lh->primary_dir[b_idx], fp, key, val);
    lh->num_items++;

    /* Trigger Litwin round-robin incremental split when load exceeds threshold */
    uint64_t cap = (uint64_t)lh->num_primary * (uint64_t)LH_BUCKET_SLOTS;
    while (lh->num_items * 100ULL > cap * (uint64_t)lh->load_hi_pct) {
        lh_split_next(lh);
        cap = (uint64_t)lh->num_primary * (uint64_t)LH_BUCKET_SLOTS;
    }
}

int lh_get(const LinearHash *lh, uint64_t key, uint64_t *out_val) {
    uint64_t h = lh_hash(lh, key);
    uint8_t fp = lh_fp_from_hash(h);
    uint32_t b_idx = lh_addr(lh, h);
    uint32_t cur = lh->primary_dir[b_idx];

    while (cur != LH_INVALID_IDX) {
        const LHBucket *b = &lh->pool[cur];
        uint32_t m = lh_match_mask(b->fp, fp);
        while (m) {
            uint32_t slot = (uint32_t)__builtin_ctz(m);
            if (b->keys[slot] == key) {
                if (out_val) *out_val = b->vals[slot];
                return 1;
            }
            m &= (m - 1u);
        }
        cur = b->overflow_idx;
    }
    return 0;
}

int lh_del(LinearHash *lh, uint64_t key) {
    uint64_t h = lh_hash(lh, key);
    uint8_t fp = lh_fp_from_hash(h);
    uint32_t b_idx = lh_addr(lh, h);
    uint32_t cur = lh->primary_dir[b_idx];
    uint32_t prev = LH_INVALID_IDX;

    while (cur != LH_INVALID_IDX) {
        LHBucket *b = &lh->pool[cur];
        uint32_t m = lh_match_mask(b->fp, fp);
        while (m) {
            uint32_t slot = (uint32_t)__builtin_ctz(m);
            if (b->keys[slot] == key) {
                b->fp[slot] = 0;
                b->keys[slot] = 0;
                b->vals[slot] = 0;
                b->count--;
                lh->num_items--;

                /* Reclaim completely empty overflow bucket */
                if (prev != LH_INVALID_IDX && b->count == 0) {
                    lh->pool[prev].overflow_idx = b->overflow_idx;
                    lh_free_bucket(lh, cur);
                }

                uint64_t cap = (uint64_t)lh->num_primary * (uint64_t)LH_BUCKET_SLOTS;
                while (lh->num_primary > lh->n0 &&
                       lh->num_items * 100ULL < cap * (uint64_t)lh->load_lo_pct) {
                    lh_merge_prev(lh);
                    cap = (uint64_t)lh->num_primary * (uint64_t)LH_BUCKET_SLOTS;
                }
                return 1;
            }
            m &= (m - 1u);
        }
        prev = cur;
        cur = b->overflow_idx;
    }
    return 0;
}

uint64_t lh_verify_and_digest(const LinearHash *lh) {
    uint64_t acc = 0x9E3779B97F4A7C15ULL;
    uint64_t counted = 0;
    v128_t score = wasm_f32x4_splat(0.0f);
    v128_t weight = wasm_f32x4_make(1.0f, 0.5f, 0.25f, 0.125f);

    for (uint32_t b_idx = 0; b_idx < lh->num_primary; b_idx++) {
        uint32_t cur = lh->primary_dir[b_idx];
        uint32_t chain_len = 0;
        uint64_t bucket_xor = 0;
        while (cur != LH_INVALID_IDX) {
            const LHBucket *b = &lh->pool[cur];
            chain_len++;
            for (uint32_t i = 0; i < LH_BUCKET_SLOTS; i++) {
                if (b->fp[i] != 0) {
                    uint64_t h = lh_hash(lh, b->keys[i]);
                    if (lh_addr(lh, h) != b_idx) {
                        return 0xDEAD0001ULL;
                    }
                    counted++;
                    bucket_xor ^= (b->keys[i] * 0xBF58476D1CE4E5B9ULL) ^ b->vals[i];
                }
            }
            cur = b->overflow_idx;
        }
        float c = (float)chain_len;
        v128_t vc = wasm_f32x4_make(c, (float)(bucket_xor & 0xFFu), (float)((bucket_xor >> 8) & 0xFFu), 1.0f);
        score = wasm_f32x4_relaxed_madd(vc, weight, score);
        acc = glorp_fnv1a64_u64(acc, bucket_xor ^ ((uint64_t)chain_len << 32) ^ b_idx);
    }

    if (counted != lh->num_items) {
        return 0xDEAD0002ULL;
    }

    acc = glorp_fnv1a64_u64(acc, lh->num_items);
    acc = glorp_fnv1a64_u64(acc, lh->num_primary);
    acc = glorp_fnv1a64_u64(acc, lh->total_splits);
    acc = glorp_fnv1a64_u64(acc, lh->total_merges);
    acc = glorp_fnv1a64_u64(acc, (uint64_t)(uint32_t)wasm_f32x4_extract_lane(score, 0));
    return acc;
}
