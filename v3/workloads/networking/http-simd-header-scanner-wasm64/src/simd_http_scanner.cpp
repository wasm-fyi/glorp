#include "simd_http_scanner.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

namespace {

// RFC 9110 tchar lookup table: !#$%&'*+-.^_`|~0-9A-Za-z
static constexpr uint8_t kTcharTable[256] = {
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,1,0,1,1,1,1,1,0,0,1,1,0,1,1,0, 1,1,1,1,1,1,1,1,1,1,0,0,0,0,0,0,
    0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,
    1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1, 1,1,1,1,1,1,1,1,1,1,1,0,1,0,1,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
};

struct SimdMaskIndex {
    uint32_t cr_mask;
    uint32_t lf_mask;
    uint32_t colon_mask;
    uint32_t bad_ctl_mask;
};

static inline SimdMaskIndex scan_block16(const uint8_t *p) {
    v128_t v = wasm_v128_load(p);
    const v128_t v_cr    = wasm_i8x16_splat('\r');
    const v128_t v_lf    = wasm_i8x16_splat('\n');
    const v128_t v_tab   = wasm_i8x16_splat('\t');
    const v128_t v_colon = wasm_i8x16_splat(':');
    const v128_t v_sp    = wasm_i8x16_splat(0x20);
    const v128_t v_del   = wasm_i8x16_splat(0x7f);

    v128_t eq_cr    = wasm_i8x16_eq(v, v_cr);
    v128_t eq_lf    = wasm_i8x16_eq(v, v_lf);
    v128_t eq_tab   = wasm_i8x16_eq(v, v_tab);
    v128_t eq_colon = wasm_i8x16_eq(v, v_colon);
    v128_t eq_del   = wasm_i8x16_eq(v, v_del);

    // Control characters: unsigned < 0x20, excluding \r, \n, \t; plus 0x7f (DEL).
    v128_t lt_sp    = wasm_u8x16_lt(v, v_sp);
    v128_t allowed  = wasm_v128_or(wasm_v128_or(eq_cr, eq_lf), eq_tab);
    v128_t bad_ctl  = wasm_v128_or(wasm_v128_andnot(lt_sp, allowed), eq_del);

    SimdMaskIndex idx;
    idx.cr_mask      = static_cast<uint32_t>(wasm_i8x16_bitmask(eq_cr)) & 0xFFFFu;
    idx.lf_mask      = static_cast<uint32_t>(wasm_i8x16_bitmask(eq_lf)) & 0xFFFFu;
    idx.colon_mask   = static_cast<uint32_t>(wasm_i8x16_bitmask(eq_colon)) & 0xFFFFu;
    idx.bad_ctl_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(bad_ctl)) & 0xFFFFu;
    return idx;
}

static inline uint32_t next_bit(uint32_t &mask) {
    uint32_t bit = static_cast<uint32_t>(__builtin_ctz(mask));
    mask &= (mask - 1u);
    return bit;
}

static inline uint64_t hash_ascii_lower(const uint8_t *p, uint32_t len) {
    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t i = 0; i < len; ++i) {
        uint8_t c = p[i];
        if (c >= 'A' && c <= 'Z') c = static_cast<uint8_t>(c + 32);
        h ^= c;
        h *= 1099511628211ULL;
    }
    return h;
}

} // namespace

HttpScanResult simd_scan_http_message(const uint8_t *buf, size_t len,
                                      HttpHeaderSlice *out_headers,
                                      uint32_t max_headers) {
    HttpScanResult res{};
    res.status = -2;
    res.slice_digest = glorp_fnv1a64_init();

    if (!buf || len < 4) {
        return res;
    }

    // Collect line end offsets (CRLF) and first colon per line using 16-byte SIMD bitmasks.
    uint32_t line_start = 0;
    int32_t first_colon = -1;
    bool have_start_line = false;
    bool prev_cr = false;

    size_t pos = 0;
    while (pos < len) {
        uint32_t lf_mask = 0;
        uint32_t cr_mask = 0;
        uint32_t colon_mask = 0;
        uint32_t bad_mask = 0;
        uint32_t chunk_len = 0;

        if (pos + 16 <= len) {
            SimdMaskIndex m = scan_block16(buf + pos);
            lf_mask = m.lf_mask;
            cr_mask = m.cr_mask;
            colon_mask = m.colon_mask;
            bad_mask = m.bad_ctl_mask;
            chunk_len = 16;
        } else {
            chunk_len = static_cast<uint32_t>(len - pos);
            for (uint32_t i = 0; i < chunk_len; ++i) {
                uint8_t c = buf[pos + i];
                uint32_t bit = 1u << i;
                if (c == '\r') cr_mask |= bit;
                else if (c == '\n') lf_mask |= bit;
                else if (c == ':') colon_mask |= bit;
                else if ((c < 0x20 && c != '\t') || c == 0x7f) bad_mask |= bit;
            }
        }

        if (bad_mask != 0) {
            res.ctl_violations += static_cast<uint32_t>(__builtin_popcount(bad_mask));
            res.status = -1;
            return res;
        }

        // Fast path: no LF and no CR in this 16-byte block.
        if (lf_mask == 0 && cr_mask == 0) {
            if (have_start_line && first_colon < 0 && colon_mask != 0) {
                uint32_t c_bit = static_cast<uint32_t>(__builtin_ctz(colon_mask));
                first_colon = static_cast<int32_t>(pos + c_bit);
            }
            prev_cr = false;
            pos += chunk_len;
            continue;
        }

        // Process LF events inside this 16-byte chunk via bit-mask iteration.
        uint32_t lf_iter = lf_mask;
        uint32_t sub_cursor = 0;
        while (lf_iter != 0) {
            uint32_t lf_rel = next_bit(lf_iter);
            uint32_t lf_abs = static_cast<uint32_t>(pos) + lf_rel;

            // Locate any colon between sub_cursor and lf_rel if we haven't found one on this line.
            if (have_start_line && first_colon < 0) {
                uint32_t range_mask = ((1u << lf_rel) - 1u) & ~((1u << sub_cursor) - 1u);
                uint32_t c_masked = colon_mask & range_mask;
                if (c_masked != 0) {
                    uint32_t c_rel = static_cast<uint32_t>(__builtin_ctz(c_masked));
                    first_colon = static_cast<int32_t>(pos + c_rel);
                }
            }

            // Require CRLF (or check strictness)
            bool has_cr = (lf_rel > 0) ? ((cr_mask & (1u << (lf_rel - 1))) != 0) : prev_cr;
            uint32_t line_end = has_cr ? (lf_abs - 1u) : lf_abs;

            if (!have_start_line) {
                if (line_end == line_start) {
                    res.status = -1;
                    return res;
                }
                res.first_line_len = line_end - line_start;
                res.slice_digest = glorp_fnv1a64_bytes(res.slice_digest, buf + line_start, res.first_line_len);
                have_start_line = true;
            } else {
                // Empty line signals end of HTTP headers.
                if (line_end == line_start) {
                    res.status = static_cast<int32_t>(lf_abs + 1u);
                    return res;
                }

                // Validate header line: must have ':' and valid tchar name
                if (first_colon < static_cast<int32_t>(line_start) ||
                    first_colon == static_cast<int32_t>(line_start)) {
                    res.status = -1;
                    return res;
                }

                uint32_t name_len = static_cast<uint32_t>(first_colon) - line_start;
                for (uint32_t k = 0; k < name_len; ++k) {
                    if (!kTcharTable[buf[line_start + k]]) {
                        res.status = -1;
                        return res;
                    }
                }

                uint32_t val_start = static_cast<uint32_t>(first_colon) + 1u;
                uint32_t val_end = line_end;
                while (val_start < val_end && (buf[val_start] == ' ' || buf[val_start] == '\t')) {
                    ++val_start;
                }
                while (val_end > val_start && (buf[val_end - 1] == ' ' || buf[val_end - 1] == '\t')) {
                    --val_end;
                }

                uint64_t nh = hash_ascii_lower(buf + line_start, name_len);
                uint32_t val_len = val_end - val_start;
                if (res.header_count < max_headers && out_headers) {
                    HttpHeaderSlice &sl = out_headers[res.header_count];
                    sl.name_off = line_start;
                    sl.name_len = static_cast<uint16_t>(name_len);
                    sl.val_off = val_start;
                    sl.val_len = static_cast<uint16_t>(val_len);
                    sl.name_hash = nh;
                }
                res.header_count++;
                res.slice_digest = glorp_fnv1a64_u64(res.slice_digest, nh);
                res.slice_digest = glorp_fnv1a64_bytes(res.slice_digest, buf + val_start, val_len);
            }

            line_start = lf_abs + 1u;
            first_colon = -1;
            sub_cursor = lf_rel + 1u;
            prev_cr = false;
        }

        // Check for colon after last LF in this chunk.
        if (have_start_line && first_colon < 0 && sub_cursor < chunk_len) {
            uint32_t tail_mask = ((chunk_len == 16) ? 0xFFFFu : ((1u << chunk_len) - 1u)) &
                                 ~((1u << sub_cursor) - 1u);
            uint32_t c_masked = colon_mask & tail_mask;
            if (c_masked != 0) {
                uint32_t c_rel = static_cast<uint32_t>(__builtin_ctz(c_masked));
                first_colon = static_cast<int32_t>(pos + c_rel);
            }
        }

        prev_cr = (chunk_len > 0) && ((cr_mask & (1u << (chunk_len - 1u))) != 0);
        pos += chunk_len;
    }

    return res;
}
