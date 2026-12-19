#ifndef MYERS_HPP
#define MYERS_HPP

#include "glorp_shim.h"

struct MyersMatch {
    uint32_t end_pos;
    uint32_t distance;
};

struct MyersIndex {
    uint32_t pat_len;
    alignas(16) uint8_t peq_bytes[256 * 16];
};

void myers_compile_pattern(MyersIndex &idx, const uint8_t *pat, uint32_t m);

uint32_t myers_global_distance_128(const MyersIndex &idx, const uint8_t *text, uint32_t n);

uint32_t myers_search_128(const MyersIndex &idx, const uint8_t *text, uint32_t n,
                          uint32_t max_k, MyersMatch *out_matches, uint32_t max_matches);

uint32_t wagner_fischer_distance(const uint8_t *pat, uint32_t m, const uint8_t *text, uint32_t n);

#endif
