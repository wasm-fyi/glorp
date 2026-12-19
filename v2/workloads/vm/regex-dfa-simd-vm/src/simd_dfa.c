#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Maps 16 input bytes at a time to 8-bit equivalence-class bitmasks via
 * two i8x16.swizzle nibble lookups (lo nibble & hi nibble) and returns a
 * 16-bit mask of lanes matching `interesting_mask` (e.g. non-background bytes).
 */
uint32_t simd_classify_chunk16(
    const uint8_t *inp,
    const uint8_t *lo_lut,
    const uint8_t *hi_lut,
    uint8_t *out_classes,
    uint8_t bg_class_bit
) {
    v128_t chunk = wasm_v128_load(inp);
    v128_t lo_tbl = wasm_v128_load(lo_lut);
    v128_t hi_tbl = wasm_v128_load(hi_lut);

    v128_t lo_nib = wasm_v128_and(chunk, wasm_i8x16_splat(0x0F));
    v128_t hi_nib = wasm_u8x16_shr(chunk, 4);

    v128_t lo_res = wasm_i8x16_swizzle(lo_tbl, lo_nib);
    v128_t hi_res = wasm_i8x16_swizzle(hi_tbl, hi_nib);
    v128_t cls_bits = wasm_v128_and(lo_res, hi_res);

    /* Convert 1-hot 8-bit class mask -> class index 0..7 via nibble swizzle */
    static const uint8_t bit_to_idx[16] = {
        0, 0, 1, 0, 2, 0, 0, 0,
        3, 0, 0, 0, 0, 0, 0, 0
    };
    v128_t idx_tbl = wasm_v128_load(bit_to_idx);
    v128_t lo_idx = wasm_i8x16_swizzle(idx_tbl, wasm_v128_and(cls_bits, wasm_i8x16_splat(0x0F)));
    v128_t hi_cls = wasm_u8x16_shr(cls_bits, 4);
    v128_t hi_idx = wasm_i8x16_add(wasm_i8x16_swizzle(idx_tbl, hi_cls), wasm_i8x16_splat(4));
    v128_t has_hi = wasm_i8x16_ne(hi_cls, wasm_i8x16_splat(0));
    v128_t eq_cls = wasm_v128_bitselect(hi_idx, lo_idx, has_hi);

    wasm_v128_store(out_classes, eq_cls);

    /* Bitmask of lanes that are NOT background class (0) */
    v128_t is_bg = wasm_i8x16_eq(eq_cls, wasm_i8x16_splat(0));
    uint32_t bg_mask = (uint32_t)wasm_i8x16_bitmask(is_bg);
    return (~bg_mask) & 0xFFFFu;
}
