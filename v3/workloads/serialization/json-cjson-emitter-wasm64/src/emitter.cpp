#include "emitter.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

extern "C" int glorp_format_double_g(char *buf, size_t cap, double d, int prec);

namespace json_emit {

/* Control-char escape lookup table (0x00..0x7F):
 * 0 = literal, 1 = standard backslash escape, 2 = \u00XX hex escape */
static constexpr uint8_t ESC_TABLE[128] = {
    2,2,2,2,2,2,2,2, 'b','t','n',2,'f','r',2,2,
    2,2,2,2,2,2,2,2, 2,2,2,2,2,2,2,2,
    0,0,'"',0,0,0,0,0, 0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0, 0,0,0,0,'\\',0,0,0,
    0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,0,
    0,0,0,0,0,0,0,0, 0,0,0,0,0,0,0,2
};

RingSink::RingSink(char *sink_buf, size_t sink_cap)
    : head_(0), tail_(0), count_(0), sink_(sink_buf), sink_cap_(sink_cap),
      total_len_(0), hash_(glorp_fnv1a64_init()), err_(false) {}

void RingSink::flush_ring() {
    if (count_ == 0 || err_) return;
    if (total_len_ + count_ + 1 > sink_cap_) {
        err_ = true;
        count_ = 0;
        return;
    }
    while (count_ > 0) {
        size_t chunk = RING_CAP - head_;
        if (chunk > count_) chunk = count_;
        memcpy(sink_ + total_len_, ring_ + head_, chunk);
        hash_ = glorp_fnv1a64_bytes(hash_, ring_ + head_, chunk);
        total_len_ += chunk;
        head_ = (head_ + chunk) % RING_CAP;
        count_ -= chunk;
    }
}

void RingSink::put_char(char c) {
    if (err_) return;
    if (count_ == RING_CAP) flush_ring();
    if (err_) return;
    ring_[tail_] = c;
    tail_ = (tail_ + 1) % RING_CAP;
    count_++;
}

void RingSink::put_bytes(const char *s, size_t n) {
    for (size_t i = 0; i < n; i++) put_char(s[i]);
}

void RingSink::put_cstr(const char *s) {
    if (!s) return;
    while (*s) put_char(*s++);
}

bool RingSink::finish() {
    flush_ring();
    if (err_ || total_len_ >= sink_cap_) return false;
    sink_[total_len_] = '\0';
    return true;
}

StreamingEmitter::StreamingEmitter(RingSink &sink, bool pretty)
    : sink_(sink), pretty_(pretty) {}

void StreamingEmitter::emit_indent(int depth) {
    for (int i = 0; i < depth; i++) {
        sink_.put_bytes("  ", 2);
    }
}

void StreamingEmitter::emit_string(const char *s) {
    static const char HEX[] = "0123456789abcdef";
    sink_.put_char('"');
    if (s) {
        const unsigned char *p = (const unsigned char *)s;
        while (*p) {
            unsigned char c = *p;
            if (c < 128) {
                uint8_t rule = ESC_TABLE[c];
                if (rule == 0) {
                    sink_.put_char((char)c);
                } else if (rule == 2) {
                    char u[6] = { '\\', 'u', '0', '0', HEX[(c >> 4) & 0xF], HEX[c & 0xF] };
                    sink_.put_bytes(u, 6);
                } else {
                    sink_.put_char('\\');
                    sink_.put_char((char)rule);
                }
                p++;
            } else {
                /* Pass valid UTF-8 multi-byte sequences through intact, escape orphaned bytes */
                size_t seq_len = 0;
                uint32_t cp = 0;
                if ((c & 0xE0) == 0xC0 && p[1] && (p[1] & 0xC0) == 0x80) {
                    cp = ((uint32_t)(c & 0x1F) << 6) | (uint32_t)(p[1] & 0x3F);
                    if (cp >= 0x80) seq_len = 2;
                } else if ((c & 0xF0) == 0xE0 && p[1] && p[2] && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80) {
                    cp = ((uint32_t)(c & 0x0F) << 12) | ((uint32_t)(p[1] & 0x3F) << 6) | (uint32_t)(p[2] & 0x3F);
                    if (cp >= 0x800 && !(cp >= 0xD800 && cp <= 0xDFFF)) seq_len = 3;
                } else if ((c & 0xF8) == 0xF0 && p[1] && p[2] && p[3] &&
                           (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80 && (p[3] & 0xC0) == 0x80) {
                    cp = ((uint32_t)(c & 0x07) << 18) | ((uint32_t)(p[1] & 0x3F) << 12) |
                         ((uint32_t)(p[2] & 0x3F) << 6) | (uint32_t)(p[3] & 0x3F);
                    if (cp >= 0x10000 && cp <= 0x10FFFF) seq_len = 4;
                }
                if (seq_len > 0) {
                    sink_.put_bytes((const char *)p, seq_len);
                    p += seq_len;
                } else {
                    char u[6] = { '\\', 'u', '0', '0', HEX[(c >> 4) & 0xF], HEX[c & 0xF] };
                    sink_.put_bytes(u, 6);
                    p++;
                }
            }
        }
    }
    sink_.put_char('"');
}

void StreamingEmitter::emit_number(const cJSON *node) {
    double d = node->valuedouble;
    if (isnan(d) || isinf(d)) {
        sink_.put_bytes("null", 4);
        return;
    }
    /* Fast integer path */
    if (d >= -2147483648.0 && d <= 2147483647.0 && d == (double)node->valueint) {
        int32_t v = node->valueint;
        char buf[16];
        int n = 0;
        uint32_t uv = (v < 0) ? (uint32_t)(-(v + 1)) + 1u : (uint32_t)v;
        if (v < 0) sink_.put_char('-');
        do {
            buf[n++] = (char)('0' + (uv % 10u));
            uv /= 10u;
        } while (uv > 0);
        while (n > 0) sink_.put_char(buf[--n]);
        return;
    }
    char fbuf[32];
    int len = glorp_format_double_g(fbuf, sizeof(fbuf), d, 15);
    /* Verify 15-digit round-trip, fall back to 17 digits if needed */
    double rt = strtod(fbuf, nullptr);
    double maxv = fabs(d) > fabs(rt) ? fabs(d) : fabs(rt);
    if (fabs(d - rt) > maxv * 2.2204460492503131e-16) {
        len = glorp_format_double_g(fbuf, sizeof(fbuf), d, 17);
    }
    sink_.put_bytes(fbuf, (size_t)len);
}

void StreamingEmitter::emit_value(const cJSON *node, int depth) {
    if (!node) {
        sink_.put_bytes("null", 4);
        return;
    }
    if (cJSON_IsNull(node)) {
        sink_.put_bytes("null", 4);
    } else if (cJSON_IsFalse(node)) {
        sink_.put_bytes("false", 5);
    } else if (cJSON_IsTrue(node)) {
        sink_.put_bytes("true", 4);
    } else if (cJSON_IsNumber(node)) {
        emit_number(node);
    } else if (cJSON_IsString(node)) {
        emit_string(node->valuestring);
    } else if (cJSON_IsRaw(node)) {
        sink_.put_cstr(node->valuestring);
    } else if (cJSON_IsArray(node)) {
        sink_.put_char('[');
        const cJSON *child = node->child;
        if (child) {
            if (pretty_) sink_.put_char('\n');
            while (child) {
                if (pretty_) emit_indent(depth + 1);
                emit_value(child, depth + 1);
                child = child->next;
                if (child) sink_.put_char(',');
                if (pretty_) sink_.put_char('\n');
            }
            if (pretty_) emit_indent(depth);
        }
        sink_.put_char(']');
    } else if (cJSON_IsObject(node)) {
        sink_.put_char('{');
        const cJSON *child = node->child;
        if (child) {
            if (pretty_) sink_.put_char('\n');
            while (child) {
                if (pretty_) emit_indent(depth + 1);
                emit_string(child->string);
                sink_.put_char(':');
                if (pretty_) sink_.put_char(' ');
                emit_value(child, depth + 1);
                child = child->next;
                if (child) sink_.put_char(',');
                if (pretty_) sink_.put_char('\n');
            }
            if (pretty_) emit_indent(depth);
        }
        sink_.put_char('}');
    }
}

bool StreamingEmitter::emit(const cJSON *root) {
    emit_value(root, 0);
    return sink_.finish();
}

} // namespace json_emit
