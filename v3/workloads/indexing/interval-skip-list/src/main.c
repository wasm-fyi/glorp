#include "interval_skiplist.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define INITIAL_INTERVALS 1800
#define DELETE_COUNT      450
#define REINSERT_COUNT    350
#define STAB_QUERIES      320

static uint32_t brute_force_stab(const IntervalSkipList *isl, int32_t q, uint64_t *xor_hash) {
    uint32_t cnt = 0;
    uint64_t xh = 0;
    for (int32_t id = 0; id < ISL_MAX_INTERVALS; id++) {
        if (isl->intervals[id].active &&
            isl->intervals[id].lo <= q &&
            q <= isl->intervals[id].hi) {
            cnt++;
            xh ^= (uint64_t)(uint32_t)(id + 1) * 0x9e3779b97f4a7c15ULL;
        }
    }
    *xor_hash = xh;
    return cnt;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    isl_exn_reset();

    IntervalSkipList *isl = isl_create();
    uint64_t rng = 0x48414E534F4E5F49ULL;
    uint64_t checksum = glorp_fnv1a64_init();

    /* 1. Exercise Wasm 3.0 exception handling on intentionally inverted/invalid intervals */
    int32_t bad_caught = 0;
    for (int k = 0; k < 12; k++) {
        int32_t a = (int32_t)(glorp_splitmix64(&rng) % 50000);
        int32_t b = a - 1 - (k * 13);
        uint8_t dummy_tag[16] = {0};
        if (isl_insert_interval(isl, k, a, b, 10, dummy_tag) < 0) {
            bad_caught++;
        }
    }
    /* Out-of-range interval ID exception */
    {
        uint8_t dummy_tag[16] = {0};
        if (isl_insert_interval(isl, ISL_MAX_INTERVALS + 5, 10, 20, 1, dummy_tag) < 0) {
            bad_caught++;
        }
    }
    checksum = glorp_fnv1a64_u64(checksum, (uint64_t)bad_caught);

    /* 2. Insert 1800 multi-scale intervals (point, short, medium, long-spanning) */
    for (int32_t id = 0; id < INITIAL_INTERVALS; id++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        int32_t lo = (int32_t)(r1 % 100000ULL) - 25000;
        int32_t span;
        if ((id % 19) == 0) {
            span = 0; /* degenerate point interval */
        } else if ((id % 7) == 0) {
            span = (int32_t)(r2 % 25000ULL) + 500; /* wide spanning interval */
        } else {
            span = (int32_t)(r2 % 1800ULL) + 5;
        }
        int32_t hi = lo + span;
        int32_t weight = (int32_t)((r1 >> 20) % 1000ULL) + 1;
        uint8_t tag[16];
        for (int j = 0; j < 16; j++) {
            tag[j] = (uint8_t)((glorp_splitmix64(&rng) >> 8) & 0x7Fu);
        }
        isl_insert_interval(isl, id, lo, hi, weight, tag);
    }
    checksum = glorp_fnv1a64_u64(checksum, isl_structure_digest(isl));

    /* 3. Dynamic deletions (marker removal + orphan node cleanup) */
    for (int32_t i = 0; i < DELETE_COUNT; i++) {
        int32_t victim = (i * 3 + 1) % INITIAL_INTERVALS;
        isl_remove_interval(isl, victim);
    }

    /* 4. Re-insert new intervals reusing/extending IDs (marker splitting across existing towers) */
    for (int32_t i = 0; i < REINSERT_COUNT; i++) {
        int32_t id = INITIAL_INTERVALS + i;
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        int32_t lo = (int32_t)(r1 % 90000ULL) - 20000;
        int32_t span = (int32_t)(r2 % 6000ULL) + 10;
        int32_t weight = (int32_t)((r1 >> 16) % 1000ULL) + 50;
        uint8_t tag[16];
        for (int j = 0; j < 16; j++) {
            tag[j] = (uint8_t)((glorp_splitmix64(&rng) >> 12) & 0x7Fu);
        }
        isl_insert_interval(isl, id, lo, lo + span, weight, tag);
    }
    checksum = glorp_fnv1a64_u64(checksum, isl_structure_digest(isl));

    /* 5. Stabbing queries with brute-force verification + relaxed-SIMD batch scoring */
    int32_t *stab_buf = (int32_t *)glorp_malloc((size_t)ISL_MAX_INTERVALS * sizeof(int32_t));
    int8_t query_weights[16] = {
        3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59
    };

    uint64_t total_stabbed = 0;
    uint64_t verification_mismatches = 0;

    for (int q_idx = 0; q_idx < STAB_QUERIES; q_idx++) {
        int32_t q;
        if ((q_idx % 5) == 0) {
            /* Hit exact interval endpoints to stress eq_markers */
            int32_t ref_id = (q_idx * 7) % (INITIAL_INTERVALS + REINSERT_COUNT);
            q = (q_idx & 1) ? isl->intervals[ref_id].hi : isl->intervals[ref_id].lo;
        } else {
            q = (int32_t)(glorp_splitmix64(&rng) % 110000ULL) - 28000;
        }

        uint32_t cnt = isl_stab(isl, q, stab_buf, ISL_MAX_INTERVALS);
        total_stabbed += cnt;

        uint64_t isl_xh = 0;
        for (uint32_t i = 0; i < cnt; i++) {
            isl_xh ^= (uint64_t)(uint32_t)(stab_buf[i] + 1) * 0x9e3779b97f4a7c15ULL;
        }

        if ((q_idx & 7) == 0) {
            uint64_t bf_xh = 0;
            uint32_t bf_cnt = brute_force_stab(isl, q, &bf_xh);
            if (bf_cnt != cnt || bf_xh != isl_xh) {
                verification_mismatches++;
            }
        }

        uint64_t simd_score = isl_simd_score_stabbed(isl, stab_buf, cnt, 200, 750, query_weights);
        checksum = glorp_fnv1a64_u64(checksum, ((uint64_t)cnt << 32) ^ isl_xh);
        checksum = glorp_fnv1a64_u64(checksum, simd_score);
    }

    checksum = glorp_fnv1a64_u64(checksum, total_stabbed);
    checksum = glorp_fnv1a64_u64(checksum, verification_mismatches);
    checksum = glorp_fnv1a64_u64(checksum, (uint64_t)(uint32_t)isl_exn_fault_digest());

    uint64_t final_xxh = XXH64(&checksum, sizeof(checksum), 0x49534C335F563300ULL);
    return final_xxh ^ (verification_mismatches << 56);
}
