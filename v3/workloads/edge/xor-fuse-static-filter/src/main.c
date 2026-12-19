#include "binary_fuse.h"
#include "glorp_shim.h"
#include "xxhash.h"

extern int32_t fuse_probe_batch_bh(const uint8_t *fp_ptr, const fuse_probe_tuple_t *q_ptr, int32_t n);

uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t N = 100000u;
    uint64_t *keys = (uint64_t *)glorp_malloc(N * sizeof(uint64_t));
    fuse_probe_tuple_t *queries = (fuse_probe_tuple_t *)glorp_malloc(N * sizeof(fuse_probe_tuple_t));
    if (!keys || !queries) {
        return 0ULL;
    }

    /* Generate 100,000 deterministic CDN certificate / token revocation keys */
    uint64_t rng = 0x243f6a8885a308d3ULL;
    for (uint32_t i = 0; i < N; i++) {
        keys[i] = glorp_splitmix64(&rng) | 1ULL; /* odd keys = revoked */
    }

    binary_fuse8_t filter;
    if (!binary_fuse8_allocate(N, &filter)) {
        return 0ULL;
    }
    if (!binary_fuse8_populate(keys, N, &filter)) {
        return 0ULL;
    }

    /* Verify 100% recall (zero false negatives) on all 100k inserted keys */
    for (uint32_t i = 0; i < N; i++) {
        queries[i] = binary_fuse8_prepare_probe(keys[i], &filter);
    }
    int32_t member_hits = fuse_probe_batch_bh(filter.fingerprints, queries, (int32_t)N);
    if (member_hits != (int32_t)N) {
        return 0xdeadbeefULL;
    }

    /* Probe 100,000 disjoint non-revoked keys (even keys) via branch-hinted tail-call prober */
    uint64_t neg_rng = 0x13198a2e03707344ULL;
    for (uint32_t i = 0; i < N; i++) {
        uint64_t clean_key = glorp_splitmix64(&neg_rng) & ~1ULL;
        queries[i] = binary_fuse8_prepare_probe(clean_key, &filter);
    }
    int32_t false_positives = fuse_probe_batch_bh(filter.fingerprints, queries, (int32_t)N);

    /* Direct C spot check */
    int32_t direct_hits = 0;
    for (uint32_t i = 0; i < 1024u; i++) {
        if (binary_fuse8_contain(keys[i * 97u], &filter)) {
            direct_hits++;
        }
    }

    uint64_t table_hash = XXH64(filter.fingerprints, filter.array_length, filter.seed);
    uint64_t summary[5] = {
        table_hash,
        (uint64_t)member_hits,
        (uint64_t)false_positives,
        (uint64_t)direct_hits,
        (uint64_t)filter.build_attempts,
    };
    return XXH64(summary, sizeof(summary), 0x9e3779b97f4a7c15ULL);
}
