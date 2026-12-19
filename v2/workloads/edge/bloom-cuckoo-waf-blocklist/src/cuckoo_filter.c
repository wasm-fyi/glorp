#include "cuckoo_filter.h"
#include "glorp_shim.h"
#include <string.h>
#include <wasm_simd128.h>

#include "xxhash.h"

static inline void hash_key_fp(const void *key, size_t len, uint32_t mask,
                               uint32_t *out_i1, uint16_t *out_fp) {
    uint64_t h = XXH64(key, len, 0x243F6A8885A308D3ULL);
    uint16_t fp = (uint16_t)(h >> 48);
    if (fp == 0u) {
        fp = (uint16_t)((h >> 32) | 1u);
        if (fp == 0u) fp = 1u;
    }
    *out_fp = fp;
    *out_i1 = (uint32_t)h & mask;
}

static inline uint32_t alt_bucket(uint32_t idx, uint16_t fp, uint32_t mask) {
    /* Symmetric partial-key hash: i2 = i1 ^ hash(fp) */
    uint32_t h = (uint32_t)XXH64(&fp, sizeof(fp), 0x9E3779B97F4A7C15ULL);
    /* Ensure non-zero perturbation so i2 != i1 whenever possible */
    h |= 1u;
    return (idx ^ h) & mask;
}

/* Probe both 4-slot buckets in a single 128-bit SIMD128 vector comparison. */
static inline int simd_probe_pair(const CuckooBucket *b1, const CuckooBucket *b2, uint16_t target) {
    v128_t pair = wasm_v128_load64_zero((const void *)b1);
    pair = wasm_v128_load64_lane((const void *)b2, pair, 1);
    v128_t needle = wasm_i16x8_splat((int16_t)target);
    v128_t eq = wasm_i16x8_eq(pair, needle);
    return wasm_i16x8_bitmask(eq);
}

static inline uint32_t ctz32(uint32_t x) {
    return (uint32_t)__builtin_ctz(x);
}

CuckooFilter *cuckoo_create(uint32_t num_buckets) {
    if (num_buckets < 4u || (num_buckets & (num_buckets - 1u)) != 0u) {
        return NULL;
    }
    CuckooFilter *cf = (CuckooFilter *)glorp_calloc(1u, sizeof(CuckooFilter));
    if (!cf) return NULL;
    cf->buckets = (CuckooBucket *)glorp_calloc(num_buckets, sizeof(CuckooBucket));
    if (!cf->buckets) return NULL;
    cf->num_buckets = num_buckets;
    cf->bucket_mask = num_buckets - 1u;
    cf->prng_state = 0x517CC1B727220A95ULL;
    return cf;
}

void cuckoo_reset(CuckooFilter *cf) {
    if (!cf || !cf->buckets) return;
    memset(cf->buckets, 0, (size_t)cf->num_buckets * sizeof(CuckooBucket));
    memset(cf->stash, 0, sizeof(cf->stash));
    cf->item_count = 0;
    cf->total_kicks = 0;
    cf->stash_len = 0;
    cf->prng_state = 0x517CC1B727220A95ULL;
}

bool cuckoo_insert(CuckooFilter *cf, const void *key, size_t len) {
    uint32_t i1;
    uint16_t fp;
    hash_key_fp(key, len, cf->bucket_mask, &i1, &fp);
    uint32_t i2 = alt_bucket(i1, fp, cf->bucket_mask);

    int empty_mask = simd_probe_pair(&cf->buckets[i1], &cf->buckets[i2], 0u);
    if (empty_mask != 0) {
        uint32_t lane = ctz32((uint32_t)empty_mask);
        if (lane < 4u) {
            cf->buckets[i1].slots[lane] = fp;
        } else {
            cf->buckets[i2].slots[lane - 4u] = fp;
        }
        cf->item_count++;
        return true;
    }

    uint32_t cur = (glorp_splitmix64(&cf->prng_state) & 1u) ? i2 : i1;
    uint16_t cur_fp = fp;

    for (uint32_t kick = 0; kick < CUCKOO_MAX_KICKS; kick++) {
        uint32_t slot = (uint32_t)(glorp_splitmix64(&cf->prng_state) & 3u);
        uint16_t evicted = cf->buckets[cur].slots[slot];
        cf->buckets[cur].slots[slot] = cur_fp;
        cur_fp = evicted;
        cur = alt_bucket(cur, cur_fp, cf->bucket_mask);
        cf->total_kicks++;

        v128_t bvec = wasm_v128_load64_zero((const void *)&cf->buckets[cur]);
        v128_t zvec = wasm_i16x8_splat(0);
        int bmask = wasm_i16x8_bitmask(wasm_i16x8_eq(bvec, zvec)) & 0x0F;
        if (bmask != 0) {
            uint32_t lane = ctz32((uint32_t)bmask);
            cf->buckets[cur].slots[lane] = cur_fp;
            cf->item_count++;
            return true;
        }
    }

    if (cf->stash_len < CUCKOO_STASH_CAP) {
        CuckooStashEntry *e = &cf->stash[cf->stash_len++];
        e->bucket_idx = cur;
        e->fp = cur_fp;
        e->valid = 1u;
        cf->item_count++;
        return true;
    }
    return false;
}

bool cuckoo_lookup(const CuckooFilter *cf, const void *key, size_t len) {
    uint32_t i1;
    uint16_t fp;
    hash_key_fp(key, len, cf->bucket_mask, &i1, &fp);
    uint32_t i2 = alt_bucket(i1, fp, cf->bucket_mask);

    if (simd_probe_pair(&cf->buckets[i1], &cf->buckets[i2], fp) != 0) {
        return true;
    }
    for (uint32_t s = 0; s < cf->stash_len; s++) {
        if (cf->stash[s].valid && cf->stash[s].fp == fp &&
            (cf->stash[s].bucket_idx == i1 || cf->stash[s].bucket_idx == i2)) {
            return true;
        }
    }
    return false;
}

bool cuckoo_delete(CuckooFilter *cf, const void *key, size_t len) {
    uint32_t i1;
    uint16_t fp;
    hash_key_fp(key, len, cf->bucket_mask, &i1, &fp);
    uint32_t i2 = alt_bucket(i1, fp, cf->bucket_mask);

    int mask = simd_probe_pair(&cf->buckets[i1], &cf->buckets[i2], fp);
    if (mask != 0) {
        uint32_t lane = ctz32((uint32_t)mask);
        if (lane < 4u) {
            cf->buckets[i1].slots[lane] = 0u;
        } else {
            cf->buckets[i2].slots[lane - 4u] = 0u;
        }
        if (cf->item_count > 0u) cf->item_count--;
        return true;
    }

    for (uint32_t s = 0; s < cf->stash_len; s++) {
        if (cf->stash[s].valid && cf->stash[s].fp == fp &&
            (cf->stash[s].bucket_idx == i1 || cf->stash[s].bucket_idx == i2)) {
            cf->stash[s] = cf->stash[cf->stash_len - 1u];
            cf->stash_len--;
            if (cf->item_count > 0u) cf->item_count--;
            return true;
        }
    }
    return false;
}

uint32_t cuckoo_count_occupied_simd(const CuckooFilter *cf) {
    v128_t zvec = wasm_i16x8_splat(0);
    uint32_t total = 0;
    for (uint32_t i = 0; i < cf->num_buckets; i += 2u) {
        v128_t pair = wasm_v128_load((const void *)&cf->buckets[i]);
        v128_t empty = wasm_i16x8_eq(pair, zvec);
        int occ_mask = (~wasm_i16x8_bitmask(empty)) & 0xFF;
        total += (uint32_t)__builtin_popcount((unsigned)occ_mask);
    }
    return total + cf->stash_len;
}
