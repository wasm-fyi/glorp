#pragma once

#include <stddef.h>
#include <stdint.h>

namespace blosc2 {

void shuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst);
void unshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst);

void bitshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst, uint8_t* scratch);
void bitunshuffle_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst, uint8_t* scratch);

void delta_encode_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst);
void delta_decode_simd128(size_t typesize, size_t blocksize, const uint8_t* src, uint8_t* dst);

void trunc_prec_f32_simd128(size_t blocksize, uint8_t prec_bits, const uint8_t* src, uint8_t* dst);

/// Quantizes a float32 column to int32 using Wasm 2.0 saturating float-to-int
/// (both `i32x4.trunc_sat_f32x4_s` and scalar `i32.trunc_sat_f32_s` for tail elements).
void quantize_f32_to_i32_sat(const float* src, int32_t* dst, size_t count, float scale);

} // namespace blosc2
