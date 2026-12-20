#pragma once

#include <stdint.h>
#include <stddef.h>

namespace glorp::patas {

// DuckDB Patas 2-byte packed metadata descriptor:
//   bits [15..9] (7 bits): index_diff (0 = exact duplicate of prev; 1..127 = lookback offset)
//   bits [ 8..6] (3 bits): byte_count - 1 (0..7 => 1..8 significant XOR bytes)
//   bits [ 5..0] (6 bits): trailing_zeros (0..63)
struct PackedMeta {
    uint16_t raw;

    static inline uint16_t pack(uint32_t idx_diff, uint32_t byte_count, uint32_t tz) {
        if (idx_diff == 0) return 0;
        return static_cast<uint16_t>(
            ((idx_diff & 0x7Fu) << 9) |
            (((byte_count - 1u) & 0x7u) << 6) |
            (tz & 0x3Fu)
        );
    }

    inline uint32_t idx_diff() const { return (raw >> 9) & 0x7Fu; }
    inline uint32_t byte_count() const { return ((raw >> 6) & 0x7u) + 1u; }
    inline uint32_t trailing_zeros() const { return raw & 0x3Fu; }
};

struct PatasBlock {
    uint32_t count;
    uint32_t payload_bytes;
    uint64_t first_value;
    uint16_t* meta;       // length = count - 1
    uint8_t* payload;     // byte-aligned XOR payloads (+ 8-byte safe tail padding)
};

// Encodes a column of `count` 64-bit doubles into a PatasBlock using lookback
// candidate selection (Chimp128-style recent window) and branchless trailing-zero packing.
void encode_patas_column(const double* values, uint32_t count, PatasBlock& out);

// Decodes a PatasBlock back into `out_values` using branchless metadata decoding
// and Wasm SIMD128 128-bit lane alignment/XOR reconstruction.
void decode_patas_column_simd(const PatasBlock& blk, double* out_values);

// Scalar reference decoder for strict bit-exact verification.
void decode_patas_column_scalar(const PatasBlock& blk, double* out_values);

} // namespace glorp::patas
