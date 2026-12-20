#ifndef SIMD_BP128_HPP
#define SIMD_BP128_HPP

#include <stdint.h>
#include <stddef.h>

namespace bp128 {

// Compute bit width required for 128 vertical-delta-coded u32 values (returns 0..32).
uint32_t max_delta_bits128(uint32_t init_val, const uint32_t* in128);

// Encode 128 sorted u32 posting IDs via vertical D1 delta + SIMD128 bit-packing at `bits` (0..32).
// Returns number of bytes written (16 * bits). `out` must be 16-byte aligned (or v128 store safe).
uint32_t pack128_d1(uint32_t init_val, const uint32_t* in128, uint32_t bits, uint8_t* out);

// Decode 128 posting IDs via SIMD128 vertical bit-unpacking + fused vertical D1 prefix sum.
// Returns number of compressed bytes consumed (16 * bits).
uint32_t unpack128_d1(uint32_t init_val, const uint8_t* in, uint32_t bits, uint32_t* out128);

// Encode an entire posting list (length must be multiple of 128, grouped in 16-block BP128 frames).
// Format: [u32 count][u32 init_val=first_id][16-byte bitwidth header per 16 blocks + packed payloads]
uint32_t encode_postings(const uint32_t* postings, uint32_t count, uint8_t* out);

// Decode an entire BP128-encoded posting list into `out_postings`. Returns decoded count.
uint32_t decode_postings(const uint8_t* in, uint32_t* out_postings);

} // namespace bp128

#endif
