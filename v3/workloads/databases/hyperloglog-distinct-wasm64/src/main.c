#include "hllpp.h"
#include "glorp_shim.h"
#include <stdint.h>

static uint64_t xorshift64(uint64_t *s) {
    uint64_t x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Hllpp s_small, s_med_a, s_med_b, s_large_a, s_large_b;
    hll_init(&s_small);
    hll_init(&s_med_a);
    hll_init(&s_med_b);
    hll_init(&s_large_a);
    hll_init(&s_large_b);

    /* 1. Small stream: 96 distinct elements with repeats -> stays sparse */
    for (uint32_t i = 0; i < 640; i++) {
        uint64_t key = (uint64_t)(i % 96) * 0x9E3779B97F4A7C15ULL + 7ULL;
        hll_add_u64(&s_small, key);
    }
    uint64_t est_small = hll_count(&s_small);
    if (s_small.is_dense || est_small < 85 || est_small > 110) {
        return 0xDEAD0001ULL + est_small;
    }

    /* 2. Two medium sparse streams whose monoid union promotes to dense */
    for (uint32_t i = 0; i < 1400; i++) {
        hll_add_u64(&s_med_a, 0x100000ULL + (uint64_t)i);
    }
    for (uint32_t i = 900; i < 2600; i++) {
        hll_add_u64(&s_med_b, 0x100000ULL + (uint64_t)i);
    }
    uint64_t est_ma = hll_count(&s_med_a);
    uint64_t est_mb = hll_count(&s_med_b);
    hll_merge(&s_med_a, &s_med_b);
    uint64_t est_m_union = hll_count(&s_med_a);
    if (!s_med_a.is_dense || est_m_union < 2400 || est_m_union > 2800) {
        return 0xDEAD0002ULL + est_m_union;
    }

    /* 3. Two large Zipfian / skewed streams (~12k and ~18k distinct, partial overlap) */
    uint64_t rng = 0xCAFEBABE12345678ULL;
    for (uint32_t i = 0; i < 36000; i++) {
        uint64_t r = xorshift64(&rng);
        uint64_t k = ((r & 3ULL) == 0ULL) ? (r % 512ULL) : (r % 12000ULL);
        hll_add_u64(&s_large_a, 0x5000000ULL + k);
    }
    for (uint32_t i = 0; i < 42000; i++) {
        uint64_t r = xorshift64(&rng);
        uint64_t k = 6000ULL + (r % 18000ULL);
        hll_add_u64(&s_large_b, 0x5000000ULL + k);
    }

    uint64_t est_la = hll_count(&s_large_a);
    uint64_t est_lb = hll_count(&s_large_b);
    hll_merge(&s_large_a, &s_large_b);
    uint64_t est_l_union = hll_count(&s_large_a);
    if (est_l_union < est_la || est_l_union < est_lb) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, est_small);
    h = glorp_fnv1a64_u64(h, est_ma);
    h = glorp_fnv1a64_u64(h, est_mb);
    h = glorp_fnv1a64_u64(h, est_m_union);
    h = glorp_fnv1a64_u64(h, est_la);
    h = glorp_fnv1a64_u64(h, est_lb);
    h = glorp_fnv1a64_u64(h, est_l_union);
    h = glorp_fnv1a64_bytes(h, s_med_a.dense, HLL_DENSE_BYTES);
    h = glorp_fnv1a64_bytes(h, s_large_a.dense, HLL_DENSE_BYTES);
    return h;
}
