#include "btree.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t fill_payload(uint8_t *buf, uint32_t len, uint64_t rowid, uint32_t gen) {
    uint64_t s = rowid * 0x9E3779B97F4A7C15ULL ^ ((uint64_t)gen * 0xBF58476D1CE4E5B9ULL);
    for (uint32_t i = 0u; i < len; i++) {
        s = glorp_splitmix64(&s);
        buf[i] = (uint8_t)(s & 0xFFu);
    }
    return glorp_fnv1a64_bytes(glorp_fnv1a64_init(), buf, len);
}

static uint64_t run_btree_workload() {
    SqliteBTree tree;
    if (!tree.init()) return 0xDEAD000100000001ULL;

    const uint32_t NUM_KEYS = 480u;
    const uint32_t MAX_PAY = 12000u;

    uint8_t *pay_buf = (uint8_t *)glorp_malloc(MAX_PAY);
    uint8_t *read_buf = (uint8_t *)glorp_malloc(MAX_PAY);
    uint64_t *rowids = (uint64_t *)glorp_malloc(NUM_KEYS * sizeof(uint64_t));
    uint32_t *lens = (uint32_t *)glorp_malloc(NUM_KEYS * sizeof(uint32_t));
    uint64_t *hashes = (uint64_t *)glorp_malloc(NUM_KEYS * sizeof(uint64_t));
    uint8_t  *alive = (uint8_t *)glorp_malloc(NUM_KEYS);
    if (!pay_buf || !read_buf || !rowids || !lens || !hashes || !alive) {
        return 0xDEAD000100000002ULL;
    }

    uint64_t rng = 0x50117E3B7EE4096ULL;
    uint64_t hash = glorp_fnv1a64_init();

    /* 1. Pseudo-random permutation of rowids with varying inline & spilled overflow payloads */
    for (uint32_t i = 0u; i < NUM_KEYS; i++) {
        rowids[i] = (uint64_t)(i + 1u) * 17ULL + (glorp_splitmix64(&rng) % 13ULL);
    }
    for (uint32_t i = NUM_KEYS - 1u; i > 0u; i--) {
        uint32_t j = (uint32_t)(glorp_splitmix64(&rng) % (i + 1u));
        uint64_t tmp = rowids[i];
        rowids[i] = rowids[j];
        rowids[j] = tmp;
    }

    for (uint32_t i = 0u; i < NUM_KEYS; i++) {
        uint32_t plen;
        if ((i % 19u) == 0u) {
            /* Large payload forcing 2-3 page overflow chain (> 8184 bytes) */
            plen = 4500u + (uint32_t)(glorp_splitmix64(&rng) % 6800u);
        } else if ((i % 7u) == 0u) {
            /* Medium inline payload (500..1200 bytes) forcing byte-balanced leaf splits */
            plen = 500u + (uint32_t)(glorp_splitmix64(&rng) % 700u);
        } else {
            /* Compact row payload (32..190 bytes) */
            plen = 32u + (uint32_t)(glorp_splitmix64(&rng) % 158u);
        }
        lens[i] = plen;
        hashes[i] = fill_payload(pay_buf, plen, rowids[i], 1u);
        alive[i] = 1u;
        if (!tree.insert_or_replace(rowids[i], pay_buf, plen)) {
            return 0xDEAD000200000000ULL | i;
        }
    }

    /* 2. Delete every 5th key (freeing overflow chains) and update every 4th key */
    for (uint32_t i = 0u; i < NUM_KEYS; i++) {
        if ((i % 5u) == 0u) {
            if (!tree.remove(rowids[i])) return 0xDEAD000300000000ULL | i;
            alive[i] = 0u;
        } else if ((i % 4u) == 1u) {
            uint32_t new_len = ((i % 12u) == 1u)
                ? (5200u + (uint32_t)(glorp_splitmix64(&rng) % 4000u))
                : (48u + (uint32_t)(glorp_splitmix64(&rng) % 240u));
            lens[i] = new_len;
            hashes[i] = fill_payload(pay_buf, new_len, rowids[i], 2u);
            if (!tree.insert_or_replace(rowids[i], pay_buf, new_len)) {
                return 0xDEAD000400000000ULL | i;
            }
        }
    }

    /* 3. Point-lookup verification for all keys (both alive & deleted) */
    for (uint32_t i = 0u; i < NUM_KEYS; i++) {
        uint32_t got_len = 0u;
        bool found = tree.find(rowids[i], read_buf, MAX_PAY, &got_len);
        if (alive[i]) {
            if (!found || got_len != lens[i]) return 0xDEAD000500000000ULL | i;
            uint64_t got_h = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), read_buf, got_len);
            if (got_h != hashes[i]) return 0xDEAD000600000000ULL | i;
            hash = glorp_fnv1a64_u64(hash, got_h);
        } else {
            if (found) return 0xDEAD000700000000ULL | i;
        }
    }

    /* 4. Ordered range scan over [1000 .. 4500] verifying strictly ascending rowids */
    uint64_t prev_rk = 0ULL;
    uint32_t scan_hits = tree.range_scan(1000ULL, 4500ULL, read_buf, MAX_PAY,
        [&](uint64_t rk, const uint8_t *data, uint32_t len) {
            if (rk <= prev_rk) {
                hash ^= 0xDEADULL;
            }
            prev_rk = rk;
            hash = glorp_fnv1a64_u64(hash, rk);
            hash = glorp_fnv1a64_bytes(hash, data, len < 32u ? len : 32u);
        });

    const BTreeStats &st = tree.stats();
    hash = glorp_fnv1a64_u64(hash, (uint64_t)scan_hits);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)tree.tree_depth());
    hash = glorp_fnv1a64_u64(hash, (uint64_t)tree.active_pages());
    hash = glorp_fnv1a64_u64(hash, st.inserts);
    hash = glorp_fnv1a64_u64(hash, st.updates);
    hash = glorp_fnv1a64_u64(hash, st.deletes);
    hash = glorp_fnv1a64_u64(hash, st.leaf_splits);
    hash = glorp_fnv1a64_u64(hash, st.interior_splits);
    hash = glorp_fnv1a64_u64(hash, st.overflow_pages_alloc);
    hash = glorp_fnv1a64_u64(hash, st.overflow_pages_freed);
    hash = glorp_fnv1a64_u64(hash, st.binary_search_probes);

    glorp_free(alive);
    glorp_free(hashes);
    glorp_free(lens);
    glorp_free(rowids);
    glorp_free(read_buf);
    glorp_free(pay_buf);
    return hash;
}

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_btree_workload();
}
