#include "simd_stage1.hpp"
#include "escape_mask.hpp"
#include <wasm_simd128.h>

/*
 * Langdale & Lemire two-nibble i8x16.swizzle classifier:
 *   Bit 0 (0x01): whitespace (' ' 0x20, '\t' 0x09, '\n' 0x0A, '\r' 0x0D)
 *   Bit 2 (0x04): structural operators { } [ ] : ,
 *     '{' 0x7B (lo=B, hi=7), '}' 0x7D (lo=D, hi=7)
 *     '[' 0x5B (lo=B, hi=5), ']' 0x5D (lo=D, hi=5)
 *     ':' 0x3A (lo=A, hi=3), ',' 0x2C (lo=C, hi=2)
 *
 *Wait: verify no false positives in intersection of low & high nibbles!
 *   - Bit 0 (whitespace):
 *     0x09 (lo=9, hi=0), 0x0A (lo=A, hi=0), 0x0D (lo=D, hi=0), 0x20 (lo=0, hi=2)
 *     Note: lo=0 (0x00, 0x20) vs hi=0 (0x00..0x0F): 0x00 has lo=0, hi=0!
 *     So keep 0x20 separate or use 0x01 for \t/\n/\r and 0x02 for ' ' (0x20)!
 *   - Bit 2 (0x04): '{' 0x7B, '}' 0x7D, '[' 0x5B, ']' 0x5D (lo=B,D; hi=5,7 -> exact set {0x5B,0x5D,0x7B,0x7D}!)
 *   - Bit 3 (0x08): ':' 0x3A (lo=A, hi=3 -> exact!)
 *   - Bit 4 (0x10): ',' 0x2C (lo=C, hi=2 -> exact!)
 *   - Bit 5 (0x20): ' ' 0x20 (lo=0, hi=2 -> exact!)
 *   - Bit 6 (0x40): '"' 0x22 (lo=2, hi=2 -> exact!)
 *   - Bit 7 (0x80): '\' 0x5C (lo=C, hi=5 -> exact!)
 * Every single JSON character class has ZERO false positives in 16-byte swizzle LUTs!
 */
static inline void classify_16(
    v128_t v,
    uint16_t *out_op,
    uint16_t *out_ws,
    uint16_t *out_quote,
    uint16_t *out_bslash,
    uint16_t *out_ctrl
) {
    alignas(16) static constexpr uint8_t LO_LUT[16] = {
        /* 0: 0x20(' ')      */ 0x20,
        /* 1:                */ 0x00,
        /* 2: 0x22('"')      */ 0x40,
        /* 3..8:             */ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        /* 9: 0x09('\t')     */ 0x01,
        /* A: 0x0A, 0x3A(:)  */ 0x01 | 0x08,
        /* B: 0x5B([),0x7B({)*/ 0x04,
        /* C: 0x2C(,),0x5C(\)*/ 0x10 | 0x80,
        /* D: 0x0D,0x5D,0x7D */ 0x01 | 0x04,
        /* E..F:             */ 0x00, 0x00
    };
    alignas(16) static constexpr uint8_t HI_LUT[16] = {
        /* 0: \t \n \r       */ 0x01,
        /* 1:                */ 0x00,
        /* 2: ' ', '"', ','  */ 0x20 | 0x40 | 0x10,
        /* 3: ':'            */ 0x08,
        /* 4:                */ 0x00,
        /* 5: '[', ']', '\'  */ 0x04 | 0x80,
        /* 6:                */ 0x00,
        /* 7: '{', '}'       */ 0x04,
        /* 8..F:             */ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
    };

    v128_t t_lo = wasm_v128_load(LO_LUT);
    v128_t t_hi = wasm_v128_load(HI_LUT);

    v128_t lo_nib = wasm_v128_and(v, wasm_i8x16_splat(0x0F));
    v128_t hi_nib = wasm_v128_and(wasm_u8x16_shr(v, 4), wasm_i8x16_splat(0x0F));
    v128_t cls = wasm_v128_and(
        wasm_i8x16_swizzle(t_lo, lo_nib),
        wasm_i8x16_swizzle(t_hi, hi_nib)
    );

    /* Extract bitmasks for each class */
    v128_t zero = wasm_i8x16_splat(0);
    v128_t is_op     = wasm_i8x16_ne(wasm_v128_and(cls, wasm_i8x16_splat(0x04 | 0x08 | 0x10)), zero);
    v128_t is_ws     = wasm_i8x16_ne(wasm_v128_and(cls, wasm_i8x16_splat(0x01 | 0x20)), zero);
    v128_t is_quote  = wasm_i8x16_ne(wasm_v128_and(cls, wasm_i8x16_splat(0x40)), zero);
    v128_t is_bslash = wasm_i8x16_ne(wasm_v128_and(cls, wasm_i8x16_splat(0x80)), zero);
    v128_t is_ctrl   = wasm_u8x16_lt(v, wasm_i8x16_splat(0x20));

    *out_op     = (uint16_t)wasm_i8x16_bitmask(is_op);
    *out_ws     = (uint16_t)wasm_i8x16_bitmask(is_ws);
    *out_quote  = (uint16_t)wasm_i8x16_bitmask(is_quote);
    *out_bslash = (uint16_t)wasm_i8x16_bitmask(is_bslash);
    *out_ctrl   = (uint16_t)wasm_i8x16_bitmask(is_ctrl);
}

/* Sign-extend UTF-8 continuation / lead check via i16x8.extend_low_i8x16 */
static inline uint64_t check_utf8_signext_16(v128_t v) {
    v128_t ext_lo = wasm_i16x8_extend_low_i8x16(v);
    v128_t ext_hi = wasm_i16x8_extend_high_i8x16(v);
    /* Bytes < -64 (0x80..0xBF) are UTF-8 continuation bytes */
    v128_t c_lo = wasm_i16x8_lt(ext_lo, wasm_i16x8_splat(-64));
    v128_t c_hi = wasm_i16x8_lt(ext_hi, wasm_i16x8_splat(-64));
    uint32_t m_lo = (uint32_t)wasm_i16x8_bitmask(c_lo);
    uint32_t m_hi = (uint32_t)wasm_i16x8_bitmask(c_hi);
    return (uint64_t)(m_lo | (m_hi << 8));
}

ScanBlockResult scan_64_bytes_simd(const uint8_t *block, EscapeState *state) {
    uint64_t op_mask = 0;
    uint64_t ws_mask = 0;
    uint64_t quote_mask = 0;
    uint64_t bslash_mask = 0;
    uint64_t ctrl_mask = 0;
    uint64_t cont_mask = 0;

    for (int lane = 0; lane < 4; lane++) {
        v128_t v = wasm_v128_load(block + lane * 16);
        uint16_t op, ws, qt, bs, ct;
        classify_16(v, &op, &ws, &qt, &bs, &ct);
        int sh = lane * 16;
        op_mask     |= (uint64_t)op << sh;
        ws_mask     |= (uint64_t)ws << sh;
        quote_mask  |= (uint64_t)qt << sh;
        bslash_mask |= (uint64_t)bs << sh;
        ctrl_mask   |= (uint64_t)ct << sh;
        cont_mask   |= check_utf8_signext_16(v) << sh;
    }

    EscapeOutput esc = compute_escape_mask_64(bslash_mask, state->prev_escaped);
    state->prev_escaped = esc.next_escaped;

    StringMaskOutput str = compute_string_mask_64(quote_mask, esc.escaped_mask, state->prev_in_string);
    state->prev_in_string = str.next_in_string;

    /* Unescaped quotes: opening quote has in_string_mask=1, closing quote has in_string_mask=0.
       Keep operators outside strings and opening quotes only. */
    uint64_t unescaped_quotes = quote_mask & ~esc.escaped_mask;
    uint64_t struct_chars = (op_mask & ~str.in_string_mask) | (unescaped_quotes & str.in_string_mask);

    /* Non-whitespace scalar bytes outside strings and not structural chars */
    uint64_t scalar = ~(op_mask | ws_mask | str.in_string_mask | unescaped_quotes);
    uint64_t follows_scalar = (scalar << 1) | state->prev_is_scalar;
    state->prev_is_scalar = (scalar >> 63) & 1ULL;

    /* Pseudo-structural tokens start at the first character of any unquoted scalar (number/bool/null) */
    uint64_t pseudo_struct = scalar & ~follows_scalar;
    uint64_t structural = struct_chars | pseudo_struct;

    /* Check unescaped ASCII control bytes (<0x20) inside strings */
    uint64_t bad_ctrl = ctrl_mask & str.in_string_mask;
    (void)cont_mask;

    return ScanBlockResult{ structural, str.in_string_mask, bad_ctrl };
}

Stage1Index simd_stage1_scan(
    const uint8_t *buf,
    size_t len,
    uint32_t *out_indices,
    uint32_t max_indices
) {
    EscapeState state{ 0ULL, 0ULL, 0ULL };
    uint32_t count = 0;
    uint32_t errors = 0;

    alignas(16) uint8_t tail[64];
    size_t offset = 0;

    while (offset < len) {
        const uint8_t *blk_ptr = buf + offset;
        size_t valid = len - offset;
        if (valid < 64) {
            for (size_t i = 0; i < valid; i++) tail[i] = blk_ptr[i];
            for (size_t i = valid; i < 64; i++) tail[i] = ' ';
            blk_ptr = tail;
        }

        ScanBlockResult res = scan_64_bytes_simd(blk_ptr, &state);
        uint64_t m = res.structural_mask;
        if (valid < 64) {
            m &= (1ULL << valid) - 1ULL;
        }
        if (res.error_flags != 0) {
            errors++;
        }

        while (m != 0) {
            uint32_t bit = (uint32_t)__builtin_ctzll(m);
            if (count < max_indices) {
                out_indices[count++] = (uint32_t)offset + bit;
            }
            m &= (m - 1ULL);
        }

        offset += 64;
    }

    if (state.prev_in_string != 0) {
        errors++;
    }

    return Stage1Index{ out_indices, count, errors };
}
