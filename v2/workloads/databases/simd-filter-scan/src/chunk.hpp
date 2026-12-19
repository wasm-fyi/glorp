#pragma once

#include <stdint.h>

namespace simd_scan {

inline constexpr uint32_t CHUNK_ROWS = 1024;
inline constexpr uint32_t VALIDITY_WORDS = CHUNK_ROWS / 32; // 32 * 32 = 1024 bits

struct alignas(16) ColumnChunk {
    int32_t  key[CHUNK_ROWS];
    int32_t  val[CHUNK_ROWS];
    int32_t  tag[CHUNK_ROWS];
    float    metric[CHUNK_ROWS];
    uint32_t valid_bits[VALIDITY_WORDS];
};

struct alignas(16) SelectionVector {
    uint16_t indices[CHUNK_ROWS];
    uint16_t count;
};

struct RangePredicate {
    int32_t key_lo;
    int32_t key_hi;
    int32_t val_lo;
    int32_t val_hi;
    int32_t tag_target_a;
    int32_t tag_target_b;
    float   metric_min;
};

struct ScanSummary {
    uint64_t matched_rows;
    int64_t  sum_val;
    int64_t  sum_key;
    uint64_t digest;
};

} // namespace simd_scan
