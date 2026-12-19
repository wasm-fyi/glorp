#ifndef RIBBON_HPP
#define RIBBON_HPP

#include <stdint.h>
#include <stddef.h>

constexpr uint32_t RIBBON_NUM_KEYS  = 65536u;
constexpr uint32_t RIBBON_NUM_SLOTS = 71680u; /* ~1.093x overhead => ~8.75 bits/key vs ~12 bits/key Bloom */
constexpr uint32_t RIBBON_WIDTH     = 128u;

struct RibbonBand {
    uint64_t lo;
    uint64_t hi;
};

struct RibbonFilter {
    uint32_t num_slots;
    uint32_t seed;
    uint8_t *sol; /* compact 8-bit fingerprint solution array [num_slots] */

    bool build(const uint64_t *keys, size_t n);
    bool query(uint64_t key) const;
};

extern "C" uint32_t ribbon_query_batch(const RibbonFilter *rf, const uint64_t *keys, uint32_t n);

#endif
