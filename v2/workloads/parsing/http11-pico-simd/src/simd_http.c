#include <wasm_simd128.h>
#include <stdint.h>

// RFC 9110 tchar lookup table (256 bytes) for scalar tail and exact delimiter validation.
static const uint8_t kTcharMap[256] = {
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,1,0,1,1,1,1,1,0,0,1,1,0,1,1,0, 1,1,1,1,1,1,1,1,1,1,0,0,0,0,0,0,
    0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,
    1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1,1,0,1,0,1,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
};

// Scans 16 bytes at a time via i8x16 range comparisons for CTL (< 0x20, == 0x7F),
// or CR/LF ('\r', '\n'). Note: HTAB (0x09) is allowed in header values, so we also
// flag bytes < 0x20 (caller inspects whether byte == '\t' or error/CRLF).
// Returns index of first byte matching CTL/CR/LF or >= 0x80? Actually HTTP obs-text
// (>= 0x80) is allowed in header field values; only CTL (< 0x20 and == 0x7F) stops!
int32_t simd_scan_vchar_or_ctl(const uint8_t* buf, int32_t len) {
    int32_t i = 0;
    const v128_t v_sp  = wasm_i8x16_splat(0x20);
    const v128_t v_del = wasm_i8x16_splat(0x7f);

    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t is_ctl_lo = wasm_u8x16_lt(v, v_sp);
        v128_t is_del    = wasm_i8x16_eq(v, v_del);
        v128_t bad       = wasm_v128_or(is_ctl_lo, is_del);
        int32_t mask     = wasm_i8x16_bitmask(bad);
        if (mask != 0) {
            return i + __builtin_ctz((uint32_t)mask);
        }
    }
    for (; i < len; i++) {
        uint8_t c = buf[i];
        if (c < 0x20 || c == 0x7f) {
            return i;
        }
    }
    return len;
}

// Scans 16 bytes at a time via i8x16 for '\r' or '\n' boundaries.
int32_t simd_scan_crlf(const uint8_t* buf, int32_t len) {
    int32_t i = 0;
    const v128_t v_cr = wasm_i8x16_splat('\r');
    const v128_t v_lf = wasm_i8x16_splat('\n');

    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t hit = wasm_v128_or(wasm_i8x16_eq(v, v_cr), wasm_i8x16_eq(v, v_lf));
        int32_t mask = wasm_i8x16_bitmask(hit);
        if (mask != 0) {
            return i + __builtin_ctz((uint32_t)mask);
        }
    }
    for (; i < len; i++) {
        uint8_t c = buf[i];
        if (c == '\r' || c == '\n') {
            return i;
        }
    }
    return len;
}

// Scans HTTP header field-name token using i8x16 range checks:
// Fast path checks if all 16 bytes are in [0x21..0x7E] excluding ':' and delimiters,
// stopping at the first ':' or non-token byte and validating with kTcharMap.
int32_t simd_scan_token(const uint8_t* buf, int32_t len) {
    int32_t i = 0;
    const v128_t v_a     = wasm_i8x16_splat('a');
    const v128_t v_z     = wasm_i8x16_splat('z');
    const v128_t v_A     = wasm_i8x16_splat('A');
    const v128_t v_Z     = wasm_i8x16_splat('Z');
    const v128_t v_0     = wasm_i8x16_splat('0');
    const v128_t v_9     = wasm_i8x16_splat('9');
    const v128_t v_dash  = wasm_i8x16_splat('-');
    const v128_t v_under = wasm_i8x16_splat('_');

    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t is_lo = wasm_v128_and(wasm_i8x16_ge(v, v_a), wasm_i8x16_le(v, v_z));
        v128_t is_hi = wasm_v128_and(wasm_i8x16_ge(v, v_A), wasm_i8x16_le(v, v_Z));
        v128_t is_dg = wasm_v128_and(wasm_i8x16_ge(v, v_0), wasm_i8x16_le(v, v_9));
        v128_t is_sp = wasm_v128_or(wasm_i8x16_eq(v, v_dash), wasm_i8x16_eq(v, v_under));
        v128_t common = wasm_v128_or(wasm_v128_or(is_lo, is_hi), wasm_v128_or(is_dg, is_sp));
        int32_t mask = wasm_i8x16_bitmask(common);
        if (mask != 0xFFFF) {
            int32_t first_other = __builtin_ctz((uint32_t)(~mask & 0xFFFF));
            int32_t p = i + first_other;
            while (p < len && kTcharMap[buf[p]]) {
                p++;
            }
            return p;
        }
    }
    while (i < len && kTcharMap[buf[i]]) {
        i++;
    }
    return i;
}

// Case-insensitive header name comparison via SIMD128 ASCII lowercase folding
int32_t simd_hdr_eq_ci(const uint8_t* a, const uint8_t* b, int32_t len) {
    int32_t i = 0;
    const v128_t v_A = wasm_i8x16_splat('A');
    const v128_t v_Z = wasm_i8x16_splat('Z');
    const v128_t v_case = wasm_i8x16_splat(0x20);

    for (; i + 16 <= len; i += 16) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t ma = wasm_v128_and(wasm_i8x16_ge(va, v_A), wasm_i8x16_le(va, v_Z));
        v128_t mb = wasm_v128_and(wasm_i8x16_ge(vb, v_A), wasm_i8x16_le(vb, v_Z));
        va = wasm_v128_or(va, wasm_v128_and(ma, v_case));
        vb = wasm_v128_or(vb, wasm_v128_and(mb, v_case));
        if (wasm_i8x16_bitmask(wasm_i8x16_eq(va, vb)) != 0xFFFF) {
            return 0;
        }
    }
    for (; i < len; i++) {
        uint8_t ca = a[i];
        uint8_t cb = b[i];
        if (ca >= 'A' && ca <= 'Z') ca |= 0x20;
        if (cb >= 'A' && cb <= 'Z') cb |= 0x20;
        if (ca != cb) return 0;
    }
    return 1;
}

uint64_t simd_http_fnv64(uint64_t h, const uint8_t* data, int32_t len) {
    int32_t i = 0;
    v128_t acc = wasm_i64x2_make(0, 0);
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(data + i);
        acc = wasm_v128_xor(acc, v);
        acc = wasm_i64x2_add(acc, wasm_i64x2_shl(acc, 5));
    }
    uint64_t fold = (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^
                    (uint64_t)wasm_i64x2_extract_lane(acc, 1);
    h = (h ^ fold) * 1099511628211ULL;
    for (; i < len; i++) {
        h = (h ^ (uint64_t)data[i]) * 1099511628211ULL;
    }
    return h;
}
