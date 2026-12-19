#include "morton.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 256 blocks * 48 slots = 12,288 fingerprint slots; insert 9,000 keys (~73.2% load) */
    MortonFilter mf(256u);
    uint64_t rng = 0x123456789ABCDEF0ULL;

    constexpr uint32_t N_KEYS = 9000u;
    uint64_t *keys = (uint64_t *)glorp_malloc(N_KEYS * sizeof(uint64_t));

    for (uint32_t i = 0; i < N_KEYS; i++) {
        keys[i] = glorp_splitmix64(&rng);
        mf.insert(keys[i]);
    }

    uint64_t h = glorp_fnv1a64_init();
    const MortonStats &st = mf.stats();
    h = glorp_fnv1a64_u64(h, st.inserted_primary);
    h = glorp_fnv1a64_u64(h, st.inserted_secondary);
    h = glorp_fnv1a64_u64(h, st.cuckoo_kicks);
    h = glorp_fnv1a64_u64(h, st.overflow_count);

    /* 1. Positive membership verification: zero false negatives allowed */
    for (uint32_t i = 0; i < N_KEYS; i++) {
        bool sc = false;
        if (!mf.contains(keys[i], sc)) {
            return 0xDEAD0001ULL | i;
        }
    }

    /* 2. Negative membership queries & OTA short-circuit check */
    uint32_t false_positives = 0;
    for (uint32_t i = 0; i < 8192u; i++) {
        uint64_t neg = glorp_splitmix64(&rng) ^ 0xA5A5A5A500000001ULL;
        bool sc = false;
        if (mf.contains(neg, sc)) {
            false_positives++;
        }
    }
    if (false_positives > 160u) { /* 8-bit fingerprints -> ~0.78% expected FP rate (~64/8192) */
        return 0xDEAD0002ULL | false_positives;
    }
    h = glorp_fnv1a64_u64(h, false_positives);
    h = glorp_fnv1a64_u64(h, mf.stats().ota_short_circuits);

    /* 3. Delete 1,500 keys and verify remaining 7,500 keys remain present */
    uint32_t deleted = 0;
    for (uint32_t i = 0; i < 1500u; i++) {
        if (mf.remove(keys[i])) {
            deleted++;
        }
    }
    if (deleted != 1500u) {
        return 0xDEAD0003ULL | deleted;
    }
    for (uint32_t i = 1500u; i < N_KEYS; i++) {
        bool sc = false;
        if (!mf.contains(keys[i], sc)) {
            return 0xDEAD0004ULL | i;
        }
    }
    h = glorp_fnv1a64_u64(h, deleted);

    /* 4. Mix block header state into checksum */
    const MortonBlock *blks = mf.blocks();
    for (uint32_t b = 0; b < mf.num_blocks(); b++) {
        h = glorp_fnv1a64_u64(h, blks[b].total_fp);
        h = glorp_fnv1a64_u64(h, blks[b].ota);
    }

    glorp_free(keys);
    return h;
}
