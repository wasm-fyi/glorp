#include <stdint.h>
#include <wasm_simd128.h>

// Relaxed-SIMD 16-byte CSV character classifier.
// Uses i8x16.relaxed_swizzle (indices masked 0..15) + i8x16.relaxed_laneselect
// (canonical 0x00/0xFF comparison masks) so output is 100% deterministic across V8 & Wasmtime.
// Packs 4 x 16-bit bitmasks into a single uint64_t:
//   bits [0..15]  = quote_mask  ('"')
//   bits [16..31] = comma_mask  (',')
//   bits [32..47] = nl_mask     ('\n')
//   bits [48..63] = cr_mask     ('\r')
uint64_t csv_classify_16_relaxed(const uint8_t *ptr) {
    v128_t v = wasm_v128_load(ptr);

    // Low-nibble lookup table classifying ASCII structural chars via relaxed_swizzle:
    //   '"' = 0x22 (lo=2), ',' = 0x2C (lo=12), '\n' = 0x0A (lo=10), '\r' = 0x0D (lo=13)
    const v128_t lo_lut = wasm_i8x16_const(
        0, 0, 1, 0, 0, 0, 0, 0,
        0, 0, 4, 0, 2, 8, 0, 0
    );
    const v128_t lo_nibble = wasm_v128_and(v, wasm_i8x16_splat(0x0F));
    const v128_t lo_tag = wasm_i8x16_relaxed_swizzle(lo_lut, lo_nibble);

    // Exact lane comparisons for structural characters
    v128_t is_quote = wasm_i8x16_eq(v, wasm_i8x16_splat('"'));
    v128_t is_comma = wasm_i8x16_eq(v, wasm_i8x16_splat(','));
    v128_t is_nl    = wasm_i8x16_eq(v, wasm_i8x16_splat('\n'));
    v128_t is_cr    = wasm_i8x16_eq(v, wasm_i8x16_splat('\r'));

    // Combine nibble tag confirmation via relaxed_laneselect (canonical 0x00/0xFF masks)
    v128_t zero = wasm_i8x16_splat(0);
    v128_t q_lane = wasm_i8x16_relaxed_laneselect(lo_tag, zero, is_quote);
    v128_t c_lane = wasm_i8x16_relaxed_laneselect(lo_tag, zero, is_comma);
    v128_t n_lane = wasm_i8x16_relaxed_laneselect(lo_tag, zero, is_nl);
    v128_t r_lane = wasm_i8x16_relaxed_laneselect(lo_tag, zero, is_cr);

    uint32_t q_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_ne(q_lane, zero));
    uint32_t c_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_ne(c_lane, zero));
    uint32_t n_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_ne(n_lane, zero));
    uint32_t r_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_ne(r_lane, zero));

    return (uint64_t)q_mask |
           ((uint64_t)c_mask << 16) |
           ((uint64_t)n_mask << 32) |
           ((uint64_t)r_mask << 48);
}
