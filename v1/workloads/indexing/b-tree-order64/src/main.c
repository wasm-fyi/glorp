#include "btree.h"
#include "glorp_shim.h"

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t BULK_N = 18000u;
    uint64_t *keys = (uint64_t *)glorp_malloc((size_t)BULK_N * sizeof(uint64_t));
    uint64_t *vals = (uint64_t *)glorp_malloc((size_t)BULK_N * sizeof(uint64_t));
    if (!keys || !vals) return 1ULL;

    uint64_t rng = 0xB76E3064CAFE2026ULL;
    uint64_t acc = 100ULL;
    for (uint32_t i = 0u; i < BULK_N; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        acc += 3ULL + (r & 31ULL);
        keys[i] = acc;
        vals[i] = (acc * 0x9E3779B97F4A7C15ULL) ^ (uint64_t)i;
    }

    BTree tree;
    if (!btree_init(&tree, 1024u)) return 2ULL;

    /* 1. Bottom-up bulk load at 54/63 fill factor */
    if (!btree_bulk_load(&tree, keys, vals, BULK_N, 54u)) return 3ULL;

    uint64_t h = glorp_fnv1a64_init();
    BTreeStats st1 = btree_verify_invariants(&tree);
    h = glorp_fnv1a64_u64(h, (uint64_t)st1.ok);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.height);
    h = glorp_fnv1a64_u64(h, (uint64_t)st1.leaf_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)st1.internal_count);

    /* 2. Dynamic interleaved inserts (filling gaps + appending) causing splits */
    for (uint32_t i = 0u; i < 4000u; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t base_idx = (uint32_t)(r % (BULK_N - 1u));
        uint64_t k = keys[base_idx] + 1ULL + (r >> 62u);
        uint64_t v = r ^ k;
        if (!btree_insert(&tree, k, v)) return 4ULL;
    }
    BTreeStats st2 = btree_verify_invariants(&tree);
    h = glorp_fnv1a64_u64(h, (uint64_t)st2.ok);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.size);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.split_count);

    /* 3. Heavy deletions triggering node borrowing and node merges */
    uint32_t deleted = 0u;
    for (uint32_t i = 0u; i < BULK_N; i++) {
        if ((i % 3u) != 0u) {
            if (btree_delete(&tree, keys[i])) deleted++;
        }
    }
    BTreeStats st3 = btree_verify_invariants(&tree);
    h = glorp_fnv1a64_u64(h, (uint64_t)st3.ok);
    h = glorp_fnv1a64_u64(h, (uint64_t)deleted);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.borrow_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.merge_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)tree.size);

    /* 4. Point lookups for surviving and deleted keys */
    uint64_t found_sum = 0u;
    for (uint32_t i = 0u; i < BULK_N; i += 7u) {
        uint64_t out_v = 0u;
        if (btree_get(&tree, keys[i], &out_v)) {
            found_sum ^= out_v + i;
        }
    }
    h = glorp_fnv1a64_u64(h, found_sum);

    /* 5. Bidirectional range cursor scans (forward from seek_ge, backward from seek_le) */
    for (uint32_t q = 0u; q < 64u; q++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t idx = (uint32_t)(r % BULK_N);
        uint64_t pivot = keys[idx];

        BTreeCursor fwd = btree_seek_ge(&tree, pivot);
        uint64_t prev_k = 0u;
        for (uint32_t step = 0u; step < 90u && fwd.valid; step++) {
            uint64_t ck = 0u, cv = 0u;
            if (!btree_cursor_read(&tree, &fwd, &ck, &cv)) break;
            if (step > 0u && ck <= prev_k) return 5ULL;
            prev_k = ck;
            h = glorp_fnv1a64_u64(h, ck ^ (cv >> 3u));
            btree_cursor_next(&tree, &fwd);
        }

        BTreeCursor bwd = btree_seek_le(&tree, pivot + 2000ULL);
        uint64_t next_k = UINT64_MAX;
        for (uint32_t step = 0u; step < 90u && bwd.valid; step++) {
            uint64_t ck = 0u, cv = 0u;
            if (!btree_cursor_read(&tree, &bwd, &ck, &cv)) break;
            if (step > 0u && ck >= next_k) return 6ULL;
            next_k = ck;
            h = glorp_fnv1a64_u64(h, (ck << 1u) ^ cv);
            btree_cursor_prev(&tree, &bwd);
        }
    }

    /* Verify alignment invariant at runtime */
    if (((uintptr_t)tree.nodes & (BTREE_NODE_BYTES - 1u)) != 0u) return 7ULL;
    return h;
}
