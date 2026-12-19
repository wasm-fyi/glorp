#include "lhash.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    LinearHash lh;
    lh_init(&lh, 4u, 0x20261218ULL);

    uint64_t rng = 0x123456789ABCDEF0ULL;
    uint64_t checksum = 0xCBA9876543210FEDULL;

    /* Phase 1: Insert 60,000 deterministic keys causing continuous Litwin splits */
    const uint32_t N = 60000u;
    for (uint32_t i = 0; i < N; i++) {
        uint64_t k = (i % 5u == 0)
            ? ((uint64_t)i * 0x9E3779B97F4A7C15ULL)
            : glorp_splitmix64(&rng);
        k ^= ((uint64_t)i << 32);
        uint64_t v = (k ^ ((uint64_t)i * 0x100000001B3ULL)) | 1ULL;
        lh_put(&lh, k, v);
    }

    /* Phase 2: Point lookups (hits & misses) + in-place value updates */
    uint64_t rng2 = 0x123456789ABCDEF0ULL;
    uint64_t hits = 0;
    uint64_t misses = 0;
    for (uint32_t i = 0; i < N; i++) {
        uint64_t k = (i % 5u == 0)
            ? ((uint64_t)i * 0x9E3779B97F4A7C15ULL)
            : glorp_splitmix64(&rng2);
        k ^= ((uint64_t)i << 32);

        if ((i & 3u) == 0u) {
            uint64_t val = 0;
            if (lh_get(&lh, k, &val)) {
                hits++;
                checksum = glorp_fnv1a64_u64(checksum, val);
                /* Update value */
                lh_put(&lh, k, val ^ 0x55AA55AA55AA55AAULL);
            }
        } else if ((i & 7u) == 1u) {
            uint64_t val = 0;
            if (!lh_get(&lh, k ^ 0xDEADBEEFCAFEBABEULL, &val)) {
                misses++;
            }
        }
    }

    /* Phase 3: Delete 42,000 keys to exercise overflow reclamation & bucket merges */
    uint64_t rng3 = 0x123456789ABCDEF0ULL;
    uint64_t dels = 0;
    for (uint32_t i = 0; i < N; i++) {
        uint64_t k = (i % 5u == 0)
            ? ((uint64_t)i * 0x9E3779B97F4A7C15ULL)
            : glorp_splitmix64(&rng3);
        k ^= ((uint64_t)i << 32);
        if (i < 42000u) {
            if (lh_del(&lh, k)) dels++;
        }
    }

    /* Phase 4: Re-insert 15,000 keys into contracted/recycled buckets */
    for (uint32_t i = 0; i < 15000u; i++) {
        uint64_t k = glorp_splitmix64(&rng) ^ 0xF00DBAAD12340000ULL;
        lh_put(&lh, k, k + (uint64_t)i * 17ULL);
    }

    checksum = glorp_fnv1a64_u64(checksum, hits);
    checksum = glorp_fnv1a64_u64(checksum, misses);
    checksum = glorp_fnv1a64_u64(checksum, dels);
    checksum = glorp_fnv1a64_u64(checksum, lh_verify_and_digest(&lh));
    return checksum;
}
