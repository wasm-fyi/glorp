#include "pgm.h"
#include "glorp_shim.h"
#include "xxhash.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t N = 65536u;
    uint64_t *keys = (uint64_t *)glorp_malloc((size_t)N * sizeof(uint64_t));

    /* Generate sorted non-uniform clustered + log-normal-like gaps */
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t cur = 1000ULL;
    for (uint32_t i = 0; i < N; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint64_t step;
        if ((i & 511u) < 400u) {
            step = 1ULL + (r & 7ULL);
        } else {
            step = 64ULL + (r & 4095ULL);
        }
        cur += step;
        keys[i] = cur;
    }

    PGMIndex pgm;
    pgm_build(&pgm, keys, N, 16u, 4u);

    uint64_t checksum = XXH64(pgm.levels[0].segs, (size_t)pgm.levels[0].len * sizeof(PGMSegment), 0x42ULL);
    checksum = glorp_fnv1a64_u64(checksum, pgm.num_levels);
    checksum = glorp_fnv1a64_u64(checksum, pgm.levels[0].len);

    /* Exact lookup verification for 16,384 keys + 4,096 non-existent predecessor probes */
    for (uint32_t q = 0; q < 16384u; q++) {
        uint32_t idx = (q * 2654435761u) & (N - 1u);
        uint32_t found = pgm_lower_bound(&pgm, keys[idx]);
        if (found != idx) {
            return 0xDEAD0001ULL ^ found;
        }
        checksum = glorp_fnv1a64_u64(checksum, found);
    }

    for (uint32_t q = 0; q < 4096u; q++) {
        uint32_t idx = (q * 1140071481u) & (N - 2u);
        uint64_t probe = keys[idx] + 1ULL;
        uint32_t lb = pgm_lower_bound(&pgm, probe);
        uint32_t expected = (keys[idx + 1u] >= probe && keys[idx] < probe) ? (idx + 1u) : lb;
        if (lb != expected) {
            return 0xDEAD0002ULL ^ lb;
        }
        checksum = glorp_fnv1a64_u64(checksum, lb);
    }

    /* Batch relaxed-SIMD predictions */
    for (uint32_t q = 0; q < 1024u; q += 4u) {
        uint64_t qk[4] = {
            keys[(q * 61u) & (N - 1u)],
            keys[((q + 1u) * 61u) & (N - 1u)],
            keys[((q + 2u) * 61u) & (N - 1u)],
            keys[((q + 3u) * 61u) & (N - 1u)]
        };
        uint32_t out[4];
        pgm_batch_predict_4(&pgm, qk, out);
        for (int i = 0; i < 4; i++) {
            checksum = glorp_fnv1a64_u64(checksum, out[i]);
        }
    }

    return checksum;
}
