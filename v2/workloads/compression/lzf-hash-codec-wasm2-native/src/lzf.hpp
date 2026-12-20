#pragma once

#include <stddef.h>
#include <stdint.h>

namespace lzf {

constexpr uint32_t HLOG = 13;
constexpr uint32_t HSIZE = 1u << HLOG;     // 8192-entry hash table
constexpr uint32_t MAX_LIT = 1u << 5;      // 32 bytes max literal run (5-bit count - 1)
constexpr uint32_t MAX_OFF = 1u << 13;     // 8192-byte lookback window
constexpr uint32_t MAX_REF = (1u << 8) + (1u << 3); // 264 bytes max match length

struct CodecState {
    uint32_t htab[HSIZE];
    uint32_t matches_found;
    uint32_t long_matches;
    uint32_t bailouts;
};

// Single-pass LZF compression.
// Returns compressed byte count, or 0 if output exceeds out_cap (early bailout).
uint32_t compress(
    CodecState& state,
    const uint8_t* in_data,
    uint32_t in_len,
    uint8_t* out_data,
    uint32_t out_cap
);

// LZF decompression with bounds checking and overlapping-match support.
// Returns decompressed byte count, or 0 on malformed stream / overflow.
uint32_t decompress(
    const uint8_t* in_data,
    uint32_t in_len,
    uint8_t* out_data,
    uint32_t out_cap
);

} // namespace lzf
