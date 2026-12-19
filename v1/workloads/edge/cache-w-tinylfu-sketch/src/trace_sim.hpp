#pragma once

#include <stdint.h>

namespace wtiny {

enum class TracePattern : uint8_t {
    SkewedWithScans = 0,
    ShiftingHotset  = 1,
    ZipfBurstMix    = 2,
};

struct TraceOutcome {
    uint32_t wtiny_hits;
    uint32_t wtiny_misses;
    uint32_t lru_hits;
    uint32_t admissions_won;
    uint32_t admissions_rejected;
    uint32_t sketch_resets;
    uint32_t window_resizes;
    uint64_t digest;
};

bool run_trace_simulation(uint32_t capacity, uint32_t num_ops, TracePattern pattern, TraceOutcome* out);

} // namespace wtiny
