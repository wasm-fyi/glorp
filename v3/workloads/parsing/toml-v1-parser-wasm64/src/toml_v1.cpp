#include "toml_v1.hpp"
#include "toml_compat.h"
#include "glorp_shim.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

namespace tomlv1 {

namespace {

struct KeySeg {
    uint32_t off;
    uint32_t len;
};

struct Parser {
    const char *src;
    size_t len;
    size_t pos;
    TomlDoc *doc;
    int32_t cur_table;
    int depth;
};

static bool is_bare_key_char(char c) {
    return (c >= 'a' && c <= 'z') ||
           (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') ||
           c == '_' || c == '-';
}

static bool is_ws(char c) {
    return c == ' ' || c == '\t';
}

static void skip_ws(Parser *p) {
    while (p->pos < p->len && is_ws(p->src[p->pos])) p->pos++;
}

static void skip_ws_and_comment(Parser *p) {
    skip_ws(p);
    if (p->pos < p->len && p->src[p->pos] == '#') {
        while (p->pos < p->len && p->src[p->pos] != '\n' && p->src[p->pos] != '\r') {
            uint8_t ch = static_cast<uint8_t>(p->src[p->pos]);
            if (ch < 0x20 && ch != '\t') break;
            p->pos++;
        }
    }
}

static bool skip_newline(Parser *p) {
    if (p->pos < p->len && p->src[p->pos] == '\r' && p->pos + 1 < p->len && p->src[p->pos + 1] == '\n') {
        p->pos += 2;
        return true;
    }
    if (p->pos < p->len && p->src[p->pos] == '\n') {
        p->pos++;
        return true;
    }
    return false;
}

static void skip_ws_nl_comments(Parser *p) {
    while (p->pos < p->len) {
        skip_ws(p);
        if (p->pos < p->len && p->src[p->pos] == '#') {
            while (p->pos < p->len && p->src[p->pos] != '\n' && p->src[p->pos] != '\r') p->pos++;
        }
        if (!skip_newline(p)) break;
    }
}

static bool append_byte(TomlDoc *doc, uint8_t b) {
    if (doc->str_len >= TomlDoc::STR_CAP) return false;
    doc->strings[doc->str_len++] = static_cast<char>(b);
    return true;
}

static bool append_utf8(TomlDoc *doc, uint32_t cp) {
    if (cp >= 0xD800 && cp <= 0xDFFF) return false; // surrogates forbidden
    if (cp > 0x10FFFF) return false;
    if (cp <= 0x7F) {
        return append_byte(doc, static_cast<uint8_t>(cp));
    } else if (cp <= 0x7FF) {
        return append_byte(doc, static_cast<uint8_t>(0xC0 | (cp >> 6))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
        return append_byte(doc, static_cast<uint8_t>(0xE0 | (cp >> 12))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | ((cp >> 6) & 0x3F))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | (cp & 0x3F)));
    } else {
        return append_byte(doc, static_cast<uint8_t>(0xF0 | (cp >> 18))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | ((cp >> 12) & 0x3F))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | ((cp >> 6) & 0x3F))) &&
               append_byte(doc, static_cast<uint8_t>(0x80 | (cp & 0x3F)));
    }
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static bool parse_escape(Parser *p, TomlDoc *doc) {
    if (p->pos >= p->len) return false;
    char esc = p->src[p->pos++];
    switch (esc) {
        case 'b': return append_byte(doc, '\b');
        case 't': return append_byte(doc, '\t');
        case 'n': return append_byte(doc, '\n');
        case 'f': return append_byte(doc, '\f');
        case 'r': return append_byte(doc, '\r');
        case '"': return append_byte(doc, '"');
        case '\\': return append_byte(doc, '\\');
        case 'u':
        case 'U': {
            size_t nd = (esc == 'u') ? 4 : 8;
            if (p->pos + nd > p->len) return false;
            uint32_t cp = 0;
            for (size_t i = 0; i < nd; i++) {
                int hv = hex_val(p->src[p->pos++]);
                if (hv < 0) return false;
                cp = (cp << 4) | static_cast<uint32_t>(hv);
            }
            return append_utf8(doc, cp);
        }
        default: return false;
    }
}

static bool parse_basic_string(Parser *p, uint32_t *out_off, uint32_t *out_len) {
    if (p->pos >= p->len || p->src[p->pos] != '"') return false;
    p->pos++;
    uint32_t start = p->doc->str_len;
    while (p->pos < p->len) {
        char c = p->src[p->pos];
        if (c == '"') {
            p->pos++;
            *out_off = start;
            *out_len = p->doc->str_len - start;
            return true;
        }
        if (c == '\n' || c == '\r') return false;
        if (c == '\\') {
            p->pos++;
            if (!parse_escape(p, p->doc)) return false;
        } else {
            uint8_t uc = static_cast<uint8_t>(c);
            if (uc < 0x20 && uc != '\t') return false;
            if (!append_byte(p->doc, uc)) return false;
            p->pos++;
        }
    }
    return false;
}

static bool parse_literal_string(Parser *p, uint32_t *out_off, uint32_t *out_len) {
    if (p->pos >= p->len || p->src[p->pos] != '\'') return false;
    p->pos++;
    uint32_t start = p->doc->str_len;
    while (p->pos < p->len) {
        char c = p->src[p->pos];
        if (c == '\'') {
            p->pos++;
            *out_off = start;
            *out_len = p->doc->str_len - start;
            return true;
        }
        if (c == '\n' || c == '\r') return false;
        uint8_t uc = static_cast<uint8_t>(c);
        if (uc < 0x20 && uc != '\t') return false;
        if (!append_byte(p->doc, uc)) return false;
        p->pos++;
    }
    return false;
}

static bool parse_ml_basic_string(Parser *p, uint32_t *out_off, uint32_t *out_len) {
    p->pos += 3; // skip """
    skip_newline(p); // TOML v1.0: trim first newline immediately after opening delimiter
    uint32_t start = p->doc->str_len;
    while (p->pos < p->len) {
        if (p->pos + 2 < p->len && p->src[p->pos] == '"' && p->src[p->pos + 1] == '"' && p->src[p->pos + 2] == '"') {
            p->pos += 3;
            // Up to 2 extra quotes immediately before closing """ are content quotes
            int extra = 0;
            while (p->pos < p->len && p->src[p->pos] == '"' && extra < 2) {
                if (!append_byte(p->doc, '"')) return false;
                p->pos++;
                extra++;
            }
            if (p->pos < p->len && p->src[p->pos] == '"') return false;
            *out_off = start;
            *out_len = p->doc->str_len - start;
            return true;
        }
        char c = p->src[p->pos];
        if (c == '\\') {
            p->pos++;
            // Line-ending backslash trims backslash, whitespace, and newlines
            if (p->pos < p->len && (is_ws(p->src[p->pos]) || p->src[p->pos] == '\n' || p->src[p->pos] == '\r')) {
                bool saw_nl = false;
                while (p->pos < p->len) {
                    if (is_ws(p->src[p->pos])) { p->pos++; continue; }
                    if (skip_newline(p)) { saw_nl = true; continue; }
                    break;
                }
                if (!saw_nl) return false;
                continue;
            }
            if (!parse_escape(p, p->doc)) return false;
        } else if (c == '\r' && p->pos + 1 < p->len && p->src[p->pos + 1] == '\n') {
            if (!append_byte(p->doc, '\n')) return false;
            p->pos += 2;
        } else {
            uint8_t uc = static_cast<uint8_t>(c);
            if (uc < 0x20 && uc != '\t' && uc != '\n') return false;
            if (!append_byte(p->doc, uc)) return false;
            p->pos++;
        }
    }
    return false;
}

static bool parse_ml_literal_string(Parser *p, uint32_t *out_off, uint32_t *out_len) {
    p->pos += 3; // skip '''
    skip_newline(p);
    uint32_t start = p->doc->str_len;
    while (p->pos < p->len) {
        if (p->pos + 2 < p->len && p->src[p->pos] == '\'' && p->src[p->pos + 1] == '\'' && p->src[p->pos + 2] == '\'') {
            p->pos += 3;
            int extra = 0;
            while (p->pos < p->len && p->src[p->pos] == '\'' && extra < 2) {
                if (!append_byte(p->doc, '\'')) return false;
                p->pos++;
                extra++;
            }
            if (p->pos < p->len && p->src[p->pos] == '\'') return false;
            *out_off = start;
            *out_len = p->doc->str_len - start;
            return true;
        }
        char c = p->src[p->pos];
        if (c == '\r' && p->pos + 1 < p->len && p->src[p->pos + 1] == '\n') {
            if (!append_byte(p->doc, '\n')) return false;
            p->pos += 2;
        } else {
            uint8_t uc = static_cast<uint8_t>(c);
            if (uc < 0x20 && uc != '\t' && uc != '\n') return false;
            if (!append_byte(p->doc, uc)) return false;
            p->pos++;
        }
    }
    return false;
}

static bool parse_simple_key(Parser *p, KeySeg *out) {
    if (p->pos >= p->len) return false;
    char c = p->src[p->pos];
    if (c == '"') {
        if (p->pos + 2 < p->len && p->src[p->pos + 1] == '"' && p->src[p->pos + 2] == '"') return false;
        return parse_basic_string(p, &out->off, &out->len);
    }
    if (c == '\'') {
        if (p->pos + 2 < p->len && p->src[p->pos + 1] == '\'' && p->src[p->pos + 2] == '\'') return false;
        return parse_literal_string(p, &out->off, &out->len);
    }
    if (!is_bare_key_char(c)) return false;
    uint32_t start = p->doc->str_len;
    while (p->pos < p->len && is_bare_key_char(p->src[p->pos])) {
        if (!append_byte(p->doc, static_cast<uint8_t>(p->src[p->pos]))) return false;
        p->pos++;
    }
    out->off = start;
    out->len = p->doc->str_len - start;
    return out->len > 0;
}

static bool parse_dotted_key(Parser *p, KeySeg *segs, size_t max_segs, size_t *out_cnt) {
    size_t cnt = 0;
    while (true) {
        if (cnt >= max_segs) return false;
        if (!parse_simple_key(p, &segs[cnt++])) return false;
        skip_ws(p);
        if (p->pos < p->len && p->src[p->pos] == '.') {
            p->pos++;
            skip_ws(p);
            continue;
        }
        break;
    }
    *out_cnt = cnt;
    return cnt > 0;
}

static int32_t alloc_val(TomlDoc *doc, ValueKind kind) {
    if (doc->val_count >= TomlDoc::MAX_VALUES) return -1;
    int32_t idx = static_cast<int32_t>(doc->val_count++);
    memset(&doc->values[idx], 0, sizeof(ValueNode));
    doc->values[idx].kind = kind;
    return idx;
}

static int32_t alloc_table(TomlDoc *doc, TableOrigin origin, bool dotted_locked) {
    int32_t idx = alloc_val(doc, ValueKind::V_TABLE);
    if (idx < 0) return -1;
    doc->values[idx].u.tab.start = 0;
    doc->values[idx].u.tab.len = 0;
    doc->values[idx].u.tab.cap = 0;
    doc->values[idx].u.tab.origin = origin;
    doc->values[idx].u.tab.dotted_locked = dotted_locked;
    return idx;
}

static int32_t alloc_array(TomlDoc *doc, bool is_aot) {
    int32_t idx = alloc_val(doc, ValueKind::V_ARRAY);
    if (idx < 0) return -1;
    doc->values[idx].u.arr.start = 0;
    doc->values[idx].u.arr.len = 0;
    doc->values[idx].u.arr.cap = 0;
    doc->values[idx].u.arr.is_aot = is_aot;
    return idx;
}

static int32_t table_find_key_idx(const TomlDoc *doc, int32_t tab_idx, const char *kptr, uint32_t klen) {
    const ValueNode *t = &doc->values[tab_idx];
    for (uint32_t i = 0; i < t->u.tab.len; i++) {
        const KeyEntry &e = doc->entries[t->u.tab.start + i];
        if (e.name_len == klen && memcmp(doc->strings + e.name_off, kptr, klen) == 0) {
            return e.val_idx;
        }
    }
    return -1;
}

static bool table_insert(TomlDoc *doc, int32_t tab_idx, KeySeg key, int32_t val_idx) {
    ValueNode *t = &doc->values[tab_idx];
    if (t->u.tab.len == t->u.tab.cap) {
        uint32_t new_cap = (t->u.tab.cap == 0) ? 8 : t->u.tab.cap * 2;
        if (doc->entry_count + new_cap > TomlDoc::MAX_ENTRIES) return false;
        uint32_t new_start = doc->entry_count;
        doc->entry_count += new_cap;
        for (uint32_t i = 0; i < t->u.tab.len; i++) {
            doc->entries[new_start + i] = doc->entries[t->u.tab.start + i];
        }
        t->u.tab.start = new_start;
        t->u.tab.cap = new_cap;
    }
    doc->entries[t->u.tab.start + t->u.tab.len++] = KeyEntry{key.off, key.len, val_idx};
    return true;
}

static bool array_push(TomlDoc *doc, int32_t arr_idx, int32_t elem_idx) {
    ValueNode *a = &doc->values[arr_idx];
    if (a->u.arr.len == a->u.arr.cap) {
        uint32_t new_cap = (a->u.arr.cap == 0) ? 8 : a->u.arr.cap * 2;
        if (doc->elem_count + new_cap > TomlDoc::MAX_ELEMS) return false;
        uint32_t new_start = doc->elem_count;
        doc->elem_count += new_cap;
        for (uint32_t i = 0; i < a->u.arr.len; i++) {
            doc->elems[new_start + i] = doc->elems[a->u.arr.start + i];
        }
        a->u.arr.start = new_start;
        a->u.arr.cap = new_cap;
    }
    doc->elems[a->u.arr.start + a->u.arr.len++] = elem_idx;
    return true;
}

static bool is_leap(int y) {
    return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
}

static int days_in_month(int y, int m) {
    static const int kDays[12] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (m < 1 || m > 12) return 0;
    if (m == 2 && is_leap(y)) return 29;
    return kDays[m - 1];
}

static bool parse_2digits(const char *s, int *out) {
    if (s[0] < '0' || s[0] > '9' || s[1] < '0' || s[1] > '9') return false;
    *out = (s[0] - '0') * 10 + (s[1] - '0');
    return true;
}

static bool parse_4digits(const char *s, int *out) {
    int a, b;
    if (!parse_2digits(s, &a) || !parse_2digits(s + 2, &b)) return false;
    *out = a * 100 + b;
    return true;
}

static bool try_parse_datetime(Parser *p, int32_t *out_val) {
    size_t save = p->pos;
    size_t rem = p->len - p->pos;
    Rfc3339 dt;
    memset(&dt, 0, sizeof(dt));
    dt.tz_offset_min = INT16_MIN;

    // Check YYYY-MM-DD
    if (rem >= 10 && isdigit(static_cast<unsigned char>(p->src[p->pos])) &&
        p->src[p->pos + 4] == '-' && p->src[p->pos + 7] == '-') {
        int y, m, d;
        if (!parse_4digits(p->src + p->pos, &y) ||
            !parse_2digits(p->src + p->pos + 5, &m) ||
            !parse_2digits(p->src + p->pos + 8, &d)) {
            p->pos = save;
            return false;
        }
        if (m < 1 || m > 12 || d < 1 || d > days_in_month(y, m)) {
            return false;
        }
        dt.year = static_cast<int16_t>(y);
        dt.month = static_cast<uint8_t>(m);
        dt.day = static_cast<uint8_t>(d);
        dt.has_date = true;
        p->pos += 10;

        // Check optional time separator ('T', 't', or ' ' followed by HH:MM)
        if (p->pos + 6 <= p->len &&
            (p->src[p->pos] == 'T' || p->src[p->pos] == 't' ||
             (p->src[p->pos] == ' ' && isdigit(static_cast<unsigned char>(p->src[p->pos + 1])) &&
              isdigit(static_cast<unsigned char>(p->src[p->pos + 2])) && p->src[p->pos + 3] == ':'))) {
            p->pos++;
        } else {
            int32_t idx = alloc_val(p->doc, ValueKind::V_LOCAL_DATE);
            if (idx < 0) return false;
            p->doc->values[idx].u.dt = dt;
            *out_val = idx;
            return true;
        }
    } else if (rem >= 8 && isdigit(static_cast<unsigned char>(p->src[p->pos])) &&
               p->src[p->pos + 2] == ':' && p->src[p->pos + 5] == ':') {
        // Local time
    } else {
        p->pos = save;
        return false;
    }

    // Parse HH:MM:SS[.frac]
    if (p->pos + 8 > p->len || p->src[p->pos + 2] != ':' || p->src[p->pos + 5] != ':') {
        p->pos = save;
        return false;
    }
    int hh, mm, ss;
    if (!parse_2digits(p->src + p->pos, &hh) ||
        !parse_2digits(p->src + p->pos + 3, &mm) ||
        !parse_2digits(p->src + p->pos + 6, &ss)) {
        p->pos = save;
        return false;
    }
    if (hh > 23 || mm > 59 || ss > 60) return false;
    dt.hour = static_cast<uint8_t>(hh);
    dt.minute = static_cast<uint8_t>(mm);
    dt.second = static_cast<uint8_t>(ss);
    dt.has_time = true;
    p->pos += 8;

    if (p->pos < p->len && p->src[p->pos] == '.') {
        p->pos++;
        if (p->pos >= p->len || !isdigit(static_cast<unsigned char>(p->src[p->pos]))) return false;
        uint32_t nanos = 0;
        uint32_t mul = 100000000u;
        while (p->pos < p->len && isdigit(static_cast<unsigned char>(p->src[p->pos]))) {
            if (mul > 0) {
                nanos += static_cast<uint32_t>(p->src[p->pos] - '0') * mul;
                mul /= 10;
            }
            p->pos++;
        }
        dt.nanos = nanos;
    }

    if (dt.has_date && p->pos < p->len) {
        char z = p->src[p->pos];
        if (z == 'Z' || z == 'z') {
            p->pos++;
            dt.has_tz = true;
            dt.tz_offset_min = 0;
        } else if (z == '+' || z == '-') {
            int sign = (z == '-') ? -1 : 1;
            p->pos++;
            if (p->pos + 5 > p->len || p->src[p->pos + 2] != ':') return false;
            int oh, om;
            if (!parse_2digits(p->src + p->pos, &oh) || !parse_2digits(p->src + p->pos + 3, &om)) return false;
            if (oh > 23 || om > 59) return false;
            p->pos += 5;
            dt.has_tz = true;
            dt.tz_offset_min = static_cast<int16_t>(sign * (oh * 60 + om));
        }
    }

    ValueKind kind = dt.has_date ? (dt.has_tz ? ValueKind::V_OFFSET_DT : ValueKind::V_LOCAL_DT) : ValueKind::V_LOCAL_TIME;
    int32_t idx = alloc_val(p->doc, kind);
    if (idx < 0) return false;
    p->doc->values[idx].u.dt = dt;
    *out_val = idx;
    return true;
}

static bool parse_number(Parser *p, int32_t *out_val) {
    size_t start = p->pos;
    // Scan token up to delimiter
    auto is_num_char = [](char c) {
        return isalnum(static_cast<unsigned char>(c)) || c == '+' || c == '-' || c == '.' || c == '_';
    };
    size_t end = start;
    while (end < p->len && is_num_char(p->src[end])) end++;
    size_t tok_len = end - start;
    if (tok_len == 0 || tok_len >= 120) return false;

    const char *tok = p->src + start;
    // Check inf / nan
    if ((tok_len == 3 && memcmp(tok, "inf", 3) == 0) ||
        (tok_len == 4 && memcmp(tok, "+inf", 4) == 0)) {
        p->pos = end;
        int32_t idx = alloc_val(p->doc, ValueKind::V_FLOAT);
        if (idx < 0) return false;
        p->doc->values[idx].u.f64 = INFINITY;
        *out_val = idx;
        return true;
    }
    if (tok_len == 4 && memcmp(tok, "-inf", 4) == 0) {
        p->pos = end;
        int32_t idx = alloc_val(p->doc, ValueKind::V_FLOAT);
        if (idx < 0) return false;
        p->doc->values[idx].u.f64 = -INFINITY;
        *out_val = idx;
        return true;
    }
    if ((tok_len == 3 && memcmp(tok, "nan", 3) == 0) ||
        (tok_len == 4 && (memcmp(tok, "+nan", 4) == 0 || memcmp(tok, "-nan", 4) == 0))) {
        p->pos = end;
        int32_t idx = alloc_val(p->doc, ValueKind::V_FLOAT);
        if (idx < 0) return false;
        p->doc->values[idx].u.f64 = NAN;
        *out_val = idx;
        return true;
    }

    // Check radix integer (0x, 0o, 0b)
    if (tok_len >= 3 && tok[0] == '0' && (tok[1] == 'x' || tok[1] == 'o' || tok[1] == 'b')) {
        int base = (tok[1] == 'x') ? 16 : ((tok[1] == 'o') ? 8 : 2);
        uint64_t acc = 0;
        bool prev_us = false;
        bool saw_digit = false;
        for (size_t i = 2; i < tok_len; i++) {
            char c = tok[i];
            if (c == '_') {
                if (!saw_digit || prev_us || i + 1 == tok_len) return false;
                prev_us = true;
                continue;
            }
            prev_us = false;
            int d = hex_val(c);
            if (d < 0 || d >= base) return false;
            acc = acc * static_cast<uint64_t>(base) + static_cast<uint64_t>(d);
            saw_digit = true;
        }
        if (!saw_digit) return false;
        p->pos = end;
        int32_t idx = alloc_val(p->doc, ValueKind::V_INT);
        if (idx < 0) return false;
        p->doc->values[idx].u.i64 = static_cast<int64_t>(acc);
        *out_val = idx;
        return true;
    }

    // Decimal integer or float; validate underscores and leading zeros
    char clean[128];
    size_t clen = 0;
    bool is_float = false;
    size_t i = 0;
    if (tok[i] == '+' || tok[i] == '-') {
        clean[clen++] = tok[i++];
    }
    if (i >= tok_len || !isdigit(static_cast<unsigned char>(tok[i]))) return false;
    size_t int_start = clen;
    bool prev_us = false;
    while (i < tok_len && (isdigit(static_cast<unsigned char>(tok[i])) || tok[i] == '_')) {
        if (tok[i] == '_') {
            if (clen == int_start || prev_us || i + 1 >= tok_len || !isdigit(static_cast<unsigned char>(tok[i + 1]))) return false;
            prev_us = true;
        } else {
            prev_us = false;
            clean[clen++] = tok[i];
        }
        i++;
    }
    // Reject leading zero in multi-digit integer part
    if (clen - int_start > 1 && clean[int_start] == '0') return false;

    if (i < tok_len && tok[i] == '.') {
        is_float = true;
        clean[clen++] = '.';
        i++;
        if (i >= tok_len || !isdigit(static_cast<unsigned char>(tok[i]))) return false;
        size_t frac_start = clen;
        prev_us = false;
        while (i < tok_len && (isdigit(static_cast<unsigned char>(tok[i])) || tok[i] == '_')) {
            if (tok[i] == '_') {
                if (clen == frac_start || prev_us || i + 1 >= tok_len || !isdigit(static_cast<unsigned char>(tok[i + 1]))) return false;
                prev_us = true;
            } else {
                prev_us = false;
                clean[clen++] = tok[i];
            }
            i++;
        }
    }
    if (i < tok_len && (tok[i] == 'e' || tok[i] == 'E')) {
        is_float = true;
        clean[clen++] = tok[i++];
        if (i < tok_len && (tok[i] == '+' || tok[i] == '-')) clean[clen++] = tok[i++];
        if (i >= tok_len || !isdigit(static_cast<unsigned char>(tok[i]))) return false;
        size_t exp_start = clen;
        prev_us = false;
        while (i < tok_len && (isdigit(static_cast<unsigned char>(tok[i])) || tok[i] == '_')) {
            if (tok[i] == '_') {
                if (clen == exp_start || prev_us || i + 1 >= tok_len || !isdigit(static_cast<unsigned char>(tok[i + 1]))) return false;
                prev_us = true;
            } else {
                prev_us = false;
                clean[clen++] = tok[i];
            }
            i++;
        }
    }
    if (i != tok_len) return false;
    clean[clen] = '\0';
    p->pos = end;

    if (is_float) {
        char *ep = nullptr;
        double dv = strtod(clean, &ep);
        if (ep != clean + clen) return false;
        int32_t idx = alloc_val(p->doc, ValueKind::V_FLOAT);
        if (idx < 0) return false;
        p->doc->values[idx].u.f64 = dv;
        *out_val = idx;
    } else {
        char *ep = nullptr;
        long long iv = strtoll(clean, &ep, 10);
        if (ep != clean + clen) return false;
        int32_t idx = alloc_val(p->doc, ValueKind::V_INT);
        if (idx < 0) return false;
        p->doc->values[idx].u.i64 = static_cast<int64_t>(iv);
        *out_val = idx;
    }
    return true;
}

static bool parse_value(Parser *p, int32_t *out_val);

static bool insert_dotted_kv(Parser *p, int32_t base_tab, const KeySeg *segs, size_t cnt, int32_t val_idx) {
    int32_t cur = base_tab;
    for (size_t i = 0; i + 1 < cnt; i++) {
        const char *kptr = p->doc->strings + segs[i].off;
        int32_t existing = table_find_key_idx(p->doc, cur, kptr, segs[i].len);
        if (existing < 0) {
            int32_t sub = alloc_table(p->doc, TableOrigin::DOTTED_KEY, false);
            if (sub < 0) return false;
            if (!table_insert(p->doc, cur, segs[i], sub)) return false;
            cur = sub;
        } else {
            ValueNode &ev = p->doc->values[existing];
            if (ev.kind != ValueKind::V_TABLE) return false;
            if (ev.u.tab.origin == TableOrigin::INLINE_IMMUT) return false; // Inline table is immutable!
            if (ev.u.tab.origin == TableOrigin::EXPLICIT_HEADER && ev.u.tab.dotted_locked) return false;
            cur = existing;
        }
    }
    const char *last_ptr = p->doc->strings + segs[cnt - 1].off;
    if (table_find_key_idx(p->doc, cur, last_ptr, segs[cnt - 1].len) >= 0) {
        return false; // Duplicate key!
    }
    return table_insert(p->doc, cur, segs[cnt - 1], val_idx);
}

static bool parse_array(Parser *p, int32_t *out_val) {
    if (p->depth > 64) return false;
    p->depth++;
    p->pos++; // skip '['
    int32_t arr_idx = alloc_array(p->doc, false);
    if (arr_idx < 0) { p->depth--; return false; }

    while (true) {
        skip_ws_nl_comments(p);
        if (p->pos >= p->len) { p->depth--; return false; }
        if (p->src[p->pos] == ']') {
            p->pos++;
            p->depth--;
            *out_val = arr_idx;
            return true;
        }
        int32_t elem = -1;
        if (!parse_value(p, &elem)) { p->depth--; return false; }
        if (!array_push(p->doc, arr_idx, elem)) { p->depth--; return false; }
        skip_ws_nl_comments(p);
        if (p->pos < p->len && p->src[p->pos] == ',') {
            p->pos++;
            continue;
        }
        skip_ws_nl_comments(p);
        if (p->pos < p->len && p->src[p->pos] == ']') {
            p->pos++;
            p->depth--;
            *out_val = arr_idx;
            return true;
        }
        p->depth--;
        return false;
    }
}

static bool parse_inline_table(Parser *p, int32_t *out_val) {
    if (p->depth > 64) return false;
    p->depth++;
    p->pos++; // skip '{'
    int32_t tab_idx = alloc_table(p->doc, TableOrigin::INLINE_IMMUT, true);
    if (tab_idx < 0) { p->depth--; return false; }

    skip_ws(p);
    if (p->pos < p->len && p->src[p->pos] == '}') {
        p->pos++;
        p->depth--;
        *out_val = tab_idx;
        return true;
    }

    while (true) {
        skip_ws(p);
        KeySeg segs[16];
        size_t scnt = 0;
        if (!parse_dotted_key(p, segs, 16, &scnt)) { p->depth--; return false; }
        skip_ws(p);
        if (p->pos >= p->len || p->src[p->pos] != '=') { p->depth--; return false; }
        p->pos++;
        skip_ws(p);
        int32_t val = -1;
        if (!parse_value(p, &val)) { p->depth--; return false; }
        if (!insert_dotted_kv(p, tab_idx, segs, scnt, val)) { p->depth--; return false; }
        skip_ws(p);
        if (p->pos < p->len && p->src[p->pos] == ',') {
            p->pos++;
            skip_ws(p);
            // TOML v1.0 forbids trailing comma in inline tables
            if (p->pos < p->len && p->src[p->pos] == '}') { p->depth--; return false; }
            continue;
        }
        if (p->pos < p->len && p->src[p->pos] == '}') {
            p->pos++;
            p->depth--;
            *out_val = tab_idx;
            return true;
        }
        p->depth--;
        return false;
    }
}

static bool parse_value(Parser *p, int32_t *out_val) {
    if (p->pos >= p->len) return false;
    char c = p->src[p->pos];
    if (c == '"') {
        uint32_t off = 0, len = 0;
        bool ok = (p->pos + 2 < p->len && p->src[p->pos + 1] == '"' && p->src[p->pos + 2] == '"')
            ? parse_ml_basic_string(p, &off, &len)
            : parse_basic_string(p, &off, &len);
        if (!ok) return false;
        int32_t idx = alloc_val(p->doc, ValueKind::V_STRING);
        if (idx < 0) return false;
        p->doc->values[idx].u.str.off = off;
        p->doc->values[idx].u.str.len = len;
        *out_val = idx;
        return true;
    }
    if (c == '\'') {
        uint32_t off = 0, len = 0;
        bool ok = (p->pos + 2 < p->len && p->src[p->pos + 1] == '\'' && p->src[p->pos + 2] == '\'')
            ? parse_ml_literal_string(p, &off, &len)
            : parse_literal_string(p, &off, &len);
        if (!ok) return false;
        int32_t idx = alloc_val(p->doc, ValueKind::V_STRING);
        if (idx < 0) return false;
        p->doc->values[idx].u.str.off = off;
        p->doc->values[idx].u.str.len = len;
        *out_val = idx;
        return true;
    }
    if (c == '[') return parse_array(p, out_val);
    if (c == '{') return parse_inline_table(p, out_val);
    if (p->pos + 4 <= p->len && memcmp(p->src + p->pos, "true", 4) == 0 &&
        (p->pos + 4 == p->len || !is_bare_key_char(p->src[p->pos + 4]))) {
        p->pos += 4;
        int32_t idx = alloc_val(p->doc, ValueKind::V_BOOL);
        if (idx < 0) return false;
        p->doc->values[idx].u.b = true;
        *out_val = idx;
        return true;
    }
    if (p->pos + 5 <= p->len && memcmp(p->src + p->pos, "false", 5) == 0 &&
        (p->pos + 5 == p->len || !is_bare_key_char(p->src[p->pos + 5]))) {
        p->pos += 5;
        int32_t idx = alloc_val(p->doc, ValueKind::V_BOOL);
        if (idx < 0) return false;
        p->doc->values[idx].u.b = false;
        *out_val = idx;
        return true;
    }
    if (isdigit(static_cast<unsigned char>(c))) {
        size_t save = p->pos;
        if (try_parse_datetime(p, out_val)) return true;
        if (p->pos != save) return false; // invalid date/time rejected
    }
    return parse_number(p, out_val);
}

static bool navigate_header(Parser *p, const KeySeg *segs, size_t cnt, bool is_aot) {
    // Mark current table's dotted sub-tables as locked once we switch headers?
    int32_t cur = p->doc->root_idx;
    for (size_t i = 0; i + 1 < cnt; i++) {
        const char *kptr = p->doc->strings + segs[i].off;
        int32_t existing = table_find_key_idx(p->doc, cur, kptr, segs[i].len);
        if (existing < 0) {
            int32_t sub = alloc_table(p->doc, TableOrigin::IMPLICIT_PARENT, false);
            if (sub < 0) return false;
            if (!table_insert(p->doc, cur, segs[i], sub)) return false;
            cur = sub;
        } else {
            ValueNode &ev = p->doc->values[existing];
            if (ev.kind == ValueKind::V_ARRAY) {
                if (!ev.u.arr.is_aot || ev.u.arr.len == 0) return false;
                cur = p->doc->elems[ev.u.arr.start + ev.u.arr.len - 1];
            } else if (ev.kind == ValueKind::V_TABLE) {
                if (ev.u.tab.origin == TableOrigin::INLINE_IMMUT) return false;
                if (ev.u.tab.origin == TableOrigin::DOTTED_KEY) return false;
                cur = existing;
            } else {
                return false;
            }
        }
    }

    KeySeg last = segs[cnt - 1];
    const char *lptr = p->doc->strings + last.off;
    int32_t existing = table_find_key_idx(p->doc, cur, lptr, last.len);

    if (!is_aot) {
        if (existing < 0) {
            int32_t tab = alloc_table(p->doc, TableOrigin::EXPLICIT_HEADER, true);
            if (tab < 0) return false;
            if (!table_insert(p->doc, cur, last, tab)) return false;
            p->cur_table = tab;
            return true;
        }
        ValueNode &ev = p->doc->values[existing];
        if (ev.kind != ValueKind::V_TABLE) return false;
        if (ev.u.tab.origin != TableOrigin::IMPLICIT_PARENT) return false;
        ev.u.tab.origin = TableOrigin::EXPLICIT_HEADER;
        ev.u.tab.dotted_locked = true;
        p->cur_table = existing;
        return true;
    } else {
        if (existing < 0) {
            int32_t arr = alloc_array(p->doc, true);
            int32_t elem = alloc_table(p->doc, TableOrigin::AOT_ELEM, true);
            if (arr < 0 || elem < 0) return false;
            if (!array_push(p->doc, arr, elem)) return false;
            if (!table_insert(p->doc, cur, last, arr)) return false;
            p->cur_table = elem;
            return true;
        }
        ValueNode &ev = p->doc->values[existing];
        if (ev.kind != ValueKind::V_ARRAY || !ev.u.arr.is_aot) return false;
        int32_t elem = alloc_table(p->doc, TableOrigin::AOT_ELEM, true);
        if (elem < 0) return false;
        if (!array_push(p->doc, existing, elem)) return false;
        p->cur_table = elem;
        return true;
    }
}

} // namespace

TomlDoc *doc_create() {
    TomlDoc *doc = static_cast<TomlDoc *>(glorp_malloc(sizeof(TomlDoc)));
    if (!doc) return nullptr;
    doc->values = static_cast<ValueNode *>(glorp_malloc(sizeof(ValueNode) * TomlDoc::MAX_VALUES));
    doc->entries = static_cast<KeyEntry *>(glorp_malloc(sizeof(KeyEntry) * TomlDoc::MAX_ENTRIES));
    doc->elems = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * TomlDoc::MAX_ELEMS));
    doc->strings = static_cast<char *>(glorp_malloc(TomlDoc::STR_CAP));
    if (!doc->values || !doc->entries || !doc->elems || !doc->strings) return nullptr;
    return doc;
}

bool parse_toml_v1(const char *src, size_t len, TomlDoc *doc) {
    doc->val_count = 0;
    doc->entry_count = 0;
    doc->elem_count = 0;
    doc->str_len = 0;
    doc->root_idx = alloc_table(doc, TableOrigin::EXPLICIT_HEADER, true);
    if (doc->root_idx < 0) return false;

    Parser p{src, len, 0, doc, doc->root_idx, 0};

    while (p.pos < p.len) {
        skip_ws(&p);
        if (p.pos >= p.len) break;
        if (p.src[p.pos] == '#') {
            skip_ws_and_comment(&p);
        }
        if (p.pos >= p.len) break;
        if (skip_newline(&p)) continue;

        if (p.src[p.pos] == '[') {
            p.pos++;
            bool is_aot = false;
            if (p.pos < p.len && p.src[p.pos] == '[') {
                is_aot = true;
                p.pos++;
            }
            skip_ws(&p);
            KeySeg segs[16];
            size_t scnt = 0;
            if (!parse_dotted_key(&p, segs, 16, &scnt)) return false;
            skip_ws(&p);
            if (p.pos >= p.len || p.src[p.pos] != ']') return false;
            p.pos++;
            if (is_aot) {
                if (p.pos >= p.len || p.src[p.pos] != ']') return false;
                p.pos++;
            }
            skip_ws_and_comment(&p);
            if (p.pos < p.len && !skip_newline(&p)) return false;
            if (!navigate_header(&p, segs, scnt, is_aot)) return false;
            continue;
        }

        KeySeg segs[16];
        size_t scnt = 0;
        if (!parse_dotted_key(&p, segs, 16, &scnt)) return false;
        skip_ws(&p);
        if (p.pos >= p.len || p.src[p.pos] != '=') return false;
        p.pos++;
        skip_ws(&p);
        int32_t val = -1;
        if (!parse_value(&p, &val)) return false;
        if (!insert_dotted_kv(&p, p.cur_table, segs, scnt, val)) return false;
        skip_ws_and_comment(&p);
        if (p.pos < p.len && !skip_newline(&p)) return false;
    }
    return true;
}

const ValueNode *table_lookup(const TomlDoc *doc, int32_t tab_idx, const char *key) {
    if (tab_idx < 0 || static_cast<uint32_t>(tab_idx) >= doc->val_count) return nullptr;
    if (doc->values[tab_idx].kind != ValueKind::V_TABLE) return nullptr;
    uint32_t klen = static_cast<uint32_t>(strlen(key));
    int32_t idx = table_find_key_idx(doc, tab_idx, key, klen);
    if (idx < 0) return nullptr;
    return &doc->values[idx];
}

const char *get_str(const TomlDoc *doc, const ValueNode *v, uint32_t *out_len) {
    if (!v || v->kind != ValueKind::V_STRING) return nullptr;
    *out_len = v->u.str.len;
    return doc->strings + v->u.str.off;
}

static uint64_t hash_val(const TomlDoc *doc, int32_t val_idx, int depth) {
    if (val_idx < 0 || depth > 64) return 0xdeadULL;
    const ValueNode &v = doc->values[val_idx];
    uint64_t h = glorp_fnv1a64_u64(glorp_fnv1a64_init(), static_cast<uint64_t>(v.kind));
    switch (v.kind) {
        case ValueKind::V_NONE: break;
        case ValueKind::V_STRING:
            h = glorp_fnv1a64_bytes(h, doc->strings + v.u.str.off, v.u.str.len);
            break;
        case ValueKind::V_INT:
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(v.u.i64));
            break;
        case ValueKind::V_FLOAT: {
            uint64_t bits = 0;
            if (isnan(v.u.f64)) bits = 0x7ff8000000000000ULL;
            else if (v.u.f64 == 0.0) bits = 0;
            else memcpy(&bits, &v.u.f64, sizeof(bits));
            h = glorp_fnv1a64_u64(h, bits);
            break;
        }
        case ValueKind::V_BOOL:
            h = glorp_fnv1a64_u64(h, v.u.b ? 1ULL : 0ULL);
            break;
        case ValueKind::V_OFFSET_DT:
        case ValueKind::V_LOCAL_DT:
        case ValueKind::V_LOCAL_DATE:
        case ValueKind::V_LOCAL_TIME:
            h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(v.u.dt.year) << 24) |
                                     (static_cast<uint64_t>(v.u.dt.month) << 16) |
                                     (static_cast<uint64_t>(v.u.dt.day) << 8) |
                                     static_cast<uint64_t>(v.u.dt.hour));
            h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(v.u.dt.minute) << 40) |
                                     (static_cast<uint64_t>(v.u.dt.second) << 32) |
                                     static_cast<uint64_t>(v.u.dt.nanos));
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(v.u.dt.tz_offset_min));
            break;
        case ValueKind::V_ARRAY:
            h = glorp_fnv1a64_u64(h, v.u.arr.len);
            for (uint32_t i = 0; i < v.u.arr.len; i++) {
                h = glorp_fnv1a64_u64(h, hash_val(doc, doc->elems[v.u.arr.start + i], depth + 1));
            }
            break;
        case ValueKind::V_TABLE:
            h = glorp_fnv1a64_u64(h, v.u.tab.len);
            for (uint32_t i = 0; i < v.u.tab.len; i++) {
                const KeyEntry &e = doc->entries[v.u.tab.start + i];
                h = glorp_fnv1a64_bytes(h, doc->strings + e.name_off, e.name_len);
                h = glorp_fnv1a64_u64(h, hash_val(doc, e.val_idx, depth + 1));
            }
            break;
    }
    return h;
}

uint64_t hash_toml_doc(const TomlDoc *doc) {
    return hash_val(doc, doc->root_idx, 0);
}

} // namespace tomlv1
