#include "logfmt.hpp"
#include <wasm_simd128.h>

void logfmt_init(LogfmtParser *p, uint32_t max_spans, uint32_t max_unesc) {
    p->spans = (KvSpan *)glorp_malloc(max_spans * sizeof(KvSpan));
    p->span_cap = max_spans;
    p->span_cnt = 0;
    p->unesc_buf = (char *)glorp_malloc(max_unesc);
    p->unesc_cap = max_unesc;
    p->unesc_len = 0;
    p->line_cnt = 0;
    p->simd_chunks = 0;
    p->errors = 0;
}

static uint32_t simd_skip_hws(const char *buf, uint32_t i, uint32_t len, uint32_t &chunks) {
    const v128_t v_sp = wasm_i8x16_splat(' ');
    const v128_t v_tb = wasm_i8x16_splat('\t');
    while (i + 16 <= len) {
        v128_t c = wasm_v128_load(buf + i);
        v128_t ws = wasm_v128_or(wasm_i8x16_eq(c, v_sp), wasm_i8x16_eq(c, v_tb));
        int mask = wasm_i8x16_bitmask(ws);
        if (mask == 0xFFFF) {
            i += 16;
            chunks++;
        } else {
            i += (uint32_t)__builtin_ctz(~mask & 0xFFFF);
            return i;
        }
    }
    while (i < len && (buf[i] == ' ' || buf[i] == '\t')) i++;
    return i;
}

static uint32_t simd_scan_key(const char *buf, uint32_t i, uint32_t len, uint32_t &chunks) {
    const v128_t v_sp = wasm_i8x16_splat(' ');
    const v128_t v_tb = wasm_i8x16_splat('\t');
    const v128_t v_nl = wasm_i8x16_splat('\n');
    const v128_t v_cr = wasm_i8x16_splat('\r');
    const v128_t v_eq = wasm_i8x16_splat('=');
    while (i + 16 <= len) {
        v128_t c = wasm_v128_load(buf + i);
        v128_t d1 = wasm_v128_or(wasm_i8x16_eq(c, v_sp), wasm_i8x16_eq(c, v_tb));
        v128_t d2 = wasm_v128_or(wasm_i8x16_eq(c, v_nl), wasm_i8x16_eq(c, v_cr));
        v128_t delim = wasm_v128_or(wasm_v128_or(d1, d2), wasm_i8x16_eq(c, v_eq));
        int mask = wasm_i8x16_bitmask(delim);
        if (mask != 0) {
            return i + (uint32_t)__builtin_ctz(mask);
        }
        i += 16;
        chunks++;
    }
    while (i < len) {
        char ch = buf[i];
        if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '=') break;
        i++;
    }
    return i;
}

static uint32_t simd_scan_unquoted_val(const char *buf, uint32_t i, uint32_t len, uint32_t &chunks) {
    const v128_t v_sp = wasm_i8x16_splat(' ');
    const v128_t v_tb = wasm_i8x16_splat('\t');
    const v128_t v_nl = wasm_i8x16_splat('\n');
    const v128_t v_cr = wasm_i8x16_splat('\r');
    while (i + 16 <= len) {
        v128_t c = wasm_v128_load(buf + i);
        v128_t d1 = wasm_v128_or(wasm_i8x16_eq(c, v_sp), wasm_i8x16_eq(c, v_tb));
        v128_t d2 = wasm_v128_or(wasm_i8x16_eq(c, v_nl), wasm_i8x16_eq(c, v_cr));
        int mask = wasm_i8x16_bitmask(wasm_v128_or(d1, d2));
        if (mask != 0) {
            return i + (uint32_t)__builtin_ctz(mask);
        }
        i += 16;
        chunks++;
    }
    while (i < len) {
        char ch = buf[i];
        if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') break;
        i++;
    }
    return i;
}

static uint32_t parse_quoted_val(LogfmtParser *p, const char *buf, uint32_t i, uint32_t len,
                                 uint32_t &out_off, uint32_t &out_len, uint8_t &has_esc) {
    const v128_t v_dq = wasm_i8x16_splat('"');
    const v128_t v_bs = wasm_i8x16_splat('\\');
    const v128_t v_nl = wasm_i8x16_splat('\n');

    i++; // skip opening quote
    out_off = p->unesc_len;
    uint32_t start_out = p->unesc_len;
    has_esc = 0;

    while (i < len) {
        uint32_t seg_start = i;
        while (i + 16 <= len) {
            v128_t c = wasm_v128_load(buf + i);
            v128_t hit = wasm_v128_or(
                wasm_v128_or(wasm_i8x16_eq(c, v_dq), wasm_i8x16_eq(c, v_bs)),
                wasm_i8x16_eq(c, v_nl)
            );
            int mask = wasm_i8x16_bitmask(hit);
            if (mask != 0) {
                i += (uint32_t)__builtin_ctz(mask);
                break;
            }
            i += 16;
            p->simd_chunks++;
        }
        while (i < len && buf[i] != '"' && buf[i] != '\\' && buf[i] != '\n') {
            i++;
        }
        uint32_t run = i - seg_start;
        if (run > 0 && p->unesc_len + run <= p->unesc_cap) {
            memcpy(p->unesc_buf + p->unesc_len, buf + seg_start, run);
            p->unesc_len += run;
        }
        if (i >= len || buf[i] == '\n') {
            p->errors++;
            break;
        }
        if (buf[i] == '"') {
            i++;
            break;
        }
        // Backslash escape
        has_esc = 1;
        i++;
        if (i < len) {
            char e = buf[i++];
            char decoded = e;
            if (e == 'n') decoded = '\n';
            else if (e == 't') decoded = '\t';
            else if (e == 'r') decoded = '\r';
            if (p->unesc_len < p->unesc_cap) {
                p->unesc_buf[p->unesc_len++] = decoded;
            }
        }
    }
    out_len = p->unesc_len - start_out;
    return i;
}

void logfmt_parse(LogfmtParser *p, const char *buf, uint32_t len) {
    uint32_t i = 0;
    uint32_t line = 1;
    while (i < len) {
        i = simd_skip_hws(buf, i, len, p->simd_chunks);
        if (i >= len) break;
        if (buf[i] == '\r' || buf[i] == '\n') {
            if (buf[i] == '\r' && i + 1 < len && buf[i + 1] == '\n') i += 2;
            else i += 1;
            line++;
            continue;
        }

        uint32_t k_off = i;
        uint32_t k_end = simd_scan_key(buf, i, len, p->simd_chunks);
        uint32_t k_len = k_end - k_off;
        i = k_end;

        KvSpan sp{};
        sp.key_off = k_off;
        sp.key_len = k_len;
        sp.line_no = line;

        if (i < len && buf[i] == '=') {
            sp.has_val = 1;
            i++;
            if (i < len && buf[i] == '"') {
                sp.quoted = 1;
                i = parse_quoted_val(p, buf, i, len, sp.val_off, sp.val_len, sp.unescaped);
            } else {
                uint32_t v_off = i;
                uint32_t v_end = simd_scan_unquoted_val(buf, i, len, p->simd_chunks);
                sp.val_off = v_off;
                sp.val_len = v_end - v_off;
                i = v_end;
            }
        }
        if (k_len > 0 && p->span_cnt < p->span_cap) {
            p->spans[p->span_cnt++] = sp;
        }
    }
    p->line_cnt = line;
}
