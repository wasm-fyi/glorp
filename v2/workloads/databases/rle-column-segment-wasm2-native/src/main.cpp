#include "rle_segment.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t run_rle_workload() {
    const uint32_t NUM_ROWS = 8192u;
    int64_t *raw = (int64_t *)glorp_malloc((size_t)NUM_ROWS * sizeof(int64_t));
    int64_t *slice_buf = (int64_t *)glorp_malloc(512u * sizeof(int64_t));
    uint32_t *row_hits = (uint32_t *)glorp_malloc((size_t)NUM_ROWS * sizeof(uint32_t));
    if (!raw || !slice_buf || !row_hits) return 0xDEAD000100000001ULL;

    uint64_t hash = glorp_fnv1a64_init();
    uint64_t rng = 0x726C655F636F6C31ULL;

    for (uint32_t profile = 0u; profile < 4u; profile++) {
        /* Synthesize 4 realistic columnar distributions */
        if (profile == 0u) {
            /* Monotonically sorted cluster IDs (average run len ~64) */
            uint32_t pos = 0u;
            int64_t val = 100;
            while (pos < NUM_ROWS) {
                uint32_t rlen = 16u + (uint32_t)(glorp_splitmix64(&rng) % 96u);
                for (uint32_t k = 0u; k < rlen && pos < NUM_ROWS; k++) {
                    raw[pos++] = val;
                }
                val += 1 + (int64_t)(glorp_splitmix64(&rng) % 5u);
            }
        } else if (profile == 1u) {
            /* Low-cardinality categorical enum with sticky bursts */
            int64_t cur = 3;
            for (uint32_t i = 0u; i < NUM_ROWS; i++) {
                if ((glorp_splitmix64(&rng) & 15u) == 0u) {
                    cur = (int64_t)(glorp_splitmix64(&rng) % 12u);
                }
                raw[i] = cur;
            }
        } else if (profile == 2u) {
            /* Stepped sensor plateau + periodic spikes */
            int64_t base = 500;
            for (uint32_t i = 0u; i < NUM_ROWS; i++) {
                if ((i % 47u) == 0u) {
                    base = 400 + (int64_t)(glorp_splitmix64(&rng) % 300u);
                }
                raw[i] = ((i % 199u) == 0u) ? -999 : base;
            }
        } else {
            /* Mixed short runs (length 1..8) */
            uint32_t pos = 0u;
            while (pos < NUM_ROWS) {
                uint32_t rlen = 1u + (uint32_t)(glorp_splitmix64(&rng) % 8u);
                int64_t val = (int64_t)(glorp_splitmix64(&rng) % 32u) - 16;
                for (uint32_t k = 0u; k < rlen && pos < NUM_ROWS; k++) {
                    raw[pos++] = val;
                }
            }
        }

        RleColumnSegment seg;
        if (!seg.build_from_column(raw, NUM_ROWS)) return 0xDEAD000200000001ULL;

        /* Verify O(log R) random access matches raw array at every 7th index + endpoints */
        for (uint32_t r = 0u; r < NUM_ROWS; r += 7u) {
            int64_t got = 0;
            if (!seg.lookup(r, &got) || got != raw[r]) {
                return 0xDEAD000300000000ULL | ((uint64_t)profile << 16) | r;
            }
        }
        int64_t last_got = 0;
        if (!seg.lookup(NUM_ROWS - 1u, &last_got) || last_got != raw[NUM_ROWS - 1u]) {
            return 0xDEAD0003FFFFFFFFULL;
        }

        /* Verify strided random probes */
        for (uint32_t p = 0u; p < 512u; p++) {
            uint32_t row = (uint32_t)(glorp_splitmix64(&rng) % NUM_ROWS);
            int64_t got = 0;
            if (!seg.lookup(row, &got) || got != raw[row]) {
                return 0xDEAD000400000000ULL | row;
            }
            hash = glorp_fnv1a64_u64(hash, (uint64_t)got);
        }

        /* Verify range scan against raw array */
        uint32_t slice_lo = 1337u + profile * 311u;
        uint32_t slice_len = 512u;
        uint32_t scanned = seg.scan_range(slice_lo, slice_lo + slice_len, slice_buf);
        if (scanned != slice_len) return 0xDEAD000500000001ULL;
        for (uint32_t k = 0u; k < scanned; k++) {
            if (slice_buf[k] != raw[slice_lo + k]) return 0xDEAD000500000002ULL;
        }

        /* Compressed-domain equality & range filters + aggregate equivalence check */
        int64_t probe_val = raw[NUM_ROWS / 2u];
        uint32_t eq_cnt = seg.filter_eq(probe_val, row_hits, NUM_ROWS);
        int64_t lo_val = probe_val - 2;
        int64_t hi_val = probe_val + 5;
        uint32_t bw_cnt = seg.filter_between(lo_val, hi_val, row_hits, NUM_ROWS);
        RleAggResult agg = seg.aggregate_between(lo_val, hi_val);

        if (agg.count != (uint64_t)bw_cnt) return 0xDEAD000600000001ULL;

        int64_t raw_sum = 0;
        for (uint32_t k = 0u; k < bw_cnt; k++) {
            raw_sum += raw[row_hits[k]];
        }
        if (raw_sum != agg.sum) return 0xDEAD000600000002ULL;

        hash = glorp_fnv1a64_u64(hash, (uint64_t)seg.num_runs());
        hash = glorp_fnv1a64_u64(hash, (uint64_t)eq_cnt);
        hash = glorp_fnv1a64_u64(hash, agg.count);
        hash = glorp_fnv1a64_u64(hash, (uint64_t)agg.sum);
        hash = glorp_fnv1a64_u64(hash, (uint64_t)(agg.max_val - agg.min_val));
    }

    glorp_free(row_hits);
    glorp_free(slice_buf);
    glorp_free(raw);
    return hash;
}

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_rle_workload();
}
