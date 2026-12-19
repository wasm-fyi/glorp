#include "ndjson_simd.h"
#include <string.h>
#include <wasm_simd128.h>

/* Compiler-rt 128-bit multiply helper for wasm32-nostdlib (used by yyjson Schubfach) */
__extension__ unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = (uint64_t)a;
    uint64_t a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b;
    uint64_t b_hi = (uint64_t)(b >> 64);

    uint64_t a0 = (uint32_t)a_lo;
    uint64_t a1 = a_lo >> 32;
    uint64_t b0 = (uint32_t)b_lo;
    uint64_t b1 = b_lo >> 32;

    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (uint32_t)p00 | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    hi += a_lo * b_hi + a_hi * b_lo;
    return ((unsigned __int128)hi << 64) | (unsigned __int128)lo;
}

int ndjson_validate_single_line_simd(const uint8_t *line, size_t len) {
    if (!line || len == 0) return 0;

    const v128_t v_nl = wasm_i8x16_splat('\n');
    const v128_t v_cr = wasm_i8x16_splat('\r');
    const v128_t v_q = wasm_i8x16_splat('"');
    const v128_t v_bs = wasm_i8x16_splat('\\');

    size_t i = 0;
    uint32_t in_string = 0;
    uint32_t escaped = 0;

    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(line + i);
        uint32_t m_ctrl = (uint32_t)wasm_i8x16_bitmask(
            wasm_v128_or(wasm_i8x16_eq(v, v_nl), wasm_i8x16_eq(v, v_cr)));
        if (m_ctrl != 0) return 0;

        uint32_t m_q = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, v_q));
        uint32_t m_bs = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, v_bs));

        if ((m_q | m_bs) == 0) {
            escaped = 0;
            continue;
        }
        if (m_bs == 0 && !escaped) {
            /* Fast parity flip across all quotes in chunk */
            in_string ^= (uint32_t)(__builtin_popcount(m_q) & 1);
            continue;
        }
        uint32_t interesting = m_q | m_bs;
        if (escaped) {
            /* First byte of this chunk was escaped */
            interesting &= ~1u;
            escaped = 0;
        }
        while (interesting) {
            uint32_t bit = (uint32_t)__builtin_ctz(interesting);
            uint32_t mask = 1u << bit;
            interesting ^= mask;
            if (m_bs & mask) {
                if (in_string) {
                    if (bit == 15) {
                        escaped = 1;
                    } else {
                        interesting &= ~(1u << (bit + 1));
                    }
                }
            } else {
                in_string ^= 1u;
            }
        }
    }

    for (; i < len; i++) {
        uint8_t c = line[i];
        if (c == '\n' || c == '\r') return 0;
        if (escaped) {
            escaped = 0;
            continue;
        }
        if (c == '\\' && in_string) {
            escaped = 1;
        } else if (c == '"') {
            in_string ^= 1u;
        }
    }

    return (in_string == 0 && escaped == 0) ? 1 : 0;
}

int ndjson_batch_append_line(uint8_t *dst, size_t *pos, size_t cap,
                             const char *json_line, size_t line_len) {
    if (!dst || !pos || !json_line || line_len == 0) return -1;
    if (*pos + line_len + 1 > cap) return -1;

    /* Emit bulk-memory memory.copy for contiguous record append */
    memcpy(dst + *pos, json_line, line_len);
    dst[*pos + line_len] = '\n';
    *pos += line_len + 1;
    return 0;
}

static uint8_t is_valid_json_line_start(const uint8_t *line, size_t len) {
    size_t k = 0;
    while (k < len && (line[k] == ' ' || line[k] == '\t')) k++;
    if (k >= len) return 0;
    return (line[k] == '{' || line[k] == '[') ? 1 : 0;
}

void ndjson_scan_simd128(const uint8_t *buf, size_t len,
                         ndjson_line_span_t *spans, size_t max_spans,
                         ndjson_scan_result_t *out) {
    out->line_count = 0;
    out->max_line_len = 0;
    out->mask_checksum = 14695981039346656037ULL;
    out->valid = 1;

    if (!buf || len == 0) {
        out->valid = 0;
        return;
    }

    const v128_t v_nl = wasm_i8x16_splat('\n');
    const v128_t v_q = wasm_i8x16_splat('"');
    const v128_t v_bs = wasm_i8x16_splat('\\');

    size_t line_start = 0;
    uint32_t in_string = 0;
    uint32_t escaped = 0;
    uint16_t line_quotes = 0;
    uint16_t line_escapes = 0;

    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        uint32_t m_nl = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, v_nl));
        uint32_t m_q = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, v_q));
        uint32_t m_bs = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, v_bs));

        uint64_t sig = ((uint64_t)m_nl << 32) | ((uint64_t)m_q << 16) | (uint64_t)m_bs;
        out->mask_checksum = (out->mask_checksum ^ sig) * 1099511628211ULL;

        uint32_t active = m_nl | m_q | m_bs;
        if (active == 0) {
            escaped = 0;
            continue;
        }

        if (escaped) {
            /* Byte i+0 is escaped; still check if it's a raw newline inside string */
            if (m_nl & 1u) {
                out->valid = 0;
                return;
            }
            active &= ~1u;
            escaped = 0;
        }

        while (active) {
            uint32_t bit = (uint32_t)__builtin_ctz(active);
            uint32_t mask = 1u << bit;
            active ^= mask;

            if (m_bs & mask) {
                if (in_string) {
                    line_escapes++;
                    if (bit == 15) {
                        escaped = 1;
                    } else {
                        uint32_t next_mask = 1u << (bit + 1);
                        if (m_nl & next_mask) {
                            /* Raw newline right after backslash inside string is invalid JSON */
                            out->valid = 0;
                            return;
                        }
                        active &= ~next_mask;
                    }
                }
            } else if (m_q & mask) {
                in_string ^= 1u;
                line_quotes++;
            } else {
                /* Newline at i + bit */
                if (in_string) {
                    out->valid = 0;
                    return;
                }
                size_t nl_pos = i + bit;
                size_t rec_len = nl_pos - line_start;
                if (rec_len > 0 && buf[nl_pos - 1] == '\r') rec_len--;
                if (!is_valid_json_line_start(buf + line_start, rec_len)) {
                    out->valid = 0;
                    return;
                }
                if (out->line_count < max_spans) {
                    spans[out->line_count].offset = (uint32_t)line_start;
                    spans[out->line_count].len = (uint32_t)rec_len;
                    spans[out->line_count].quote_count = line_quotes;
                    spans[out->line_count].escape_count = line_escapes;
                }
                out->line_count++;
                if ((uint32_t)rec_len > out->max_line_len) {
                    out->max_line_len = (uint32_t)rec_len;
                }
                line_start = nl_pos + 1;
                line_quotes = 0;
                line_escapes = 0;
            }
        }
    }

    for (; i < len; i++) {
        uint8_t c = buf[i];
        if (escaped) {
            if (c == '\n') {
                out->valid = 0;
                return;
            }
            escaped = 0;
            continue;
        }
        if (c == '\\' && in_string) {
            escaped = 1;
            line_escapes++;
        } else if (c == '"') {
            in_string ^= 1u;
            line_quotes++;
        } else if (c == '\n') {
            if (in_string) {
                out->valid = 0;
                return;
            }
            size_t rec_len = i - line_start;
            if (rec_len > 0 && buf[i - 1] == '\r') rec_len--;
            if (!is_valid_json_line_start(buf + line_start, rec_len)) {
                out->valid = 0;
                return;
            }
            if (out->line_count < max_spans) {
                spans[out->line_count].offset = (uint32_t)line_start;
                spans[out->line_count].len = (uint32_t)rec_len;
                spans[out->line_count].quote_count = line_quotes;
                spans[out->line_count].escape_count = line_escapes;
            }
            out->line_count++;
            if ((uint32_t)rec_len > out->max_line_len) {
                out->max_line_len = (uint32_t)rec_len;
            }
            line_start = i + 1;
            line_quotes = 0;
            line_escapes = 0;
        }
    }

    if (in_string || escaped) {
        out->valid = 0;
        return;
    }

    if (line_start < len) {
        size_t rec_len = len - line_start;
        if (rec_len > 0 && buf[len - 1] == '\r') rec_len--;
        if (!is_valid_json_line_start(buf + line_start, rec_len)) {
            out->valid = 0;
            return;
        }
        if (out->line_count < max_spans) {
            spans[out->line_count].offset = (uint32_t)line_start;
            spans[out->line_count].len = (uint32_t)rec_len;
            spans[out->line_count].quote_count = line_quotes;
            spans[out->line_count].escape_count = line_escapes;
        }
        out->line_count++;
        if ((uint32_t)rec_len > out->max_line_len) {
            out->max_line_len = (uint32_t)rec_len;
        }
    }
}
