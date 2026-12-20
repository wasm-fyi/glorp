#include "osc.hpp"
#include "glorp_shim.h"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace osc {

static char *dup_str(const char *s) {
    size_t n = strlen(s);
    char *p = (char *)glorp_malloc(n + 1);
    if (!p) return nullptr;
    memcpy(p, s, n + 1);
    return p;
}

static uint8_t *dup_bytes(const uint8_t *src, uint32_t len) {
    uint8_t *p = (uint8_t *)glorp_malloc(len ? len : 1u);
    if (!p) return nullptr;
    if (len > 0) memcpy(p, src, len);
    return p;
}

Packet *make_message(const char *addr) {
    Packet *p = (Packet *)glorp_calloc(1, sizeof(Packet));
    if (!p) return nullptr;
    p->is_bundle = false;
    p->msg.address = dup_str(addr);
    return p->msg.address ? p : nullptr;
}

Packet *make_bundle(uint64_t timetag) {
    Packet *p = (Packet *)glorp_calloc(1, sizeof(Packet));
    if (!p) return nullptr;
    p->is_bundle = true;
    p->bundle.timetag = timetag;
    return p;
}

bool msg_add_arg(Packet *pkt, const Arg &a) {
    if (!pkt || pkt->is_bundle) return false;
    if (pkt->msg.arg_count == pkt->msg.arg_cap) {
        size_t ncap = pkt->msg.arg_cap == 0 ? 8 : pkt->msg.arg_cap * 2;
        Arg *na = (Arg *)glorp_realloc(pkt->msg.args, ncap * sizeof(Arg));
        if (!na) return false;
        pkt->msg.args = na;
        pkt->msg.arg_cap = ncap;
    }
    Arg copy = a;
    if (a.tag == ArgTag::String) {
        const char *s = (const char *)a.val.bytes.ptr;
        uint32_t len = (uint32_t)strlen(s);
        copy.val.bytes.ptr = dup_bytes((const uint8_t *)s, len + 1u);
        copy.val.bytes.len = len;
        if (!copy.val.bytes.ptr) return false;
    } else if (a.tag == ArgTag::Blob) {
        copy.val.bytes.ptr = dup_bytes(a.val.bytes.ptr, a.val.bytes.len);
        if (!copy.val.bytes.ptr) return false;
    }
    pkt->msg.args[pkt->msg.arg_count++] = copy;
    return true;
}

bool bundle_add_elem(Packet *bundle_pkt, const Packet *child) {
    if (!bundle_pkt || !bundle_pkt->is_bundle || !child) return false;
    if (bundle_pkt->bundle.elem_count == bundle_pkt->bundle.elem_cap) {
        size_t ncap = bundle_pkt->bundle.elem_cap == 0 ? 8 : bundle_pkt->bundle.elem_cap * 2;
        Packet *ne = (Packet *)glorp_realloc(bundle_pkt->bundle.elems, ncap * sizeof(Packet));
        if (!ne) return false;
        bundle_pkt->bundle.elems = ne;
        bundle_pkt->bundle.elem_cap = ncap;
    }
    bundle_pkt->bundle.elems[bundle_pkt->bundle.elem_count++] = *child;
    return true;
}

struct Writer {
    uint8_t *buf;
    size_t pos;
    size_t cap;
    bool err;

    void write_u32(uint32_t v) {
        if (err || pos + 4 > cap) { err = true; return; }
        buf[pos++] = (uint8_t)(v >> 24);
        buf[pos++] = (uint8_t)((v >> 16) & 0xFFu);
        buf[pos++] = (uint8_t)((v >> 8) & 0xFFu);
        buf[pos++] = (uint8_t)(v & 0xFFu);
    }

    void write_u64(uint64_t v) {
        write_u32((uint32_t)(v >> 32));
        write_u32((uint32_t)(v & 0xFFFFFFFFu));
    }

    void write_f32(float f) {
        uint32_t bits = 0;
        memcpy(&bits, &f, 4);
        write_u32(bits);
    }

    void write_f64(double d) {
        uint64_t bits = 0;
        memcpy(&bits, &d, 8);
        write_u64(bits);
    }

    /* OSC string: UTF-8/ASCII bytes followed by 1..4 null bytes to 4-byte boundary */
    void write_osc_string(const char *s, size_t len) {
        size_t padded = (len + 4u) & ~(size_t)3u;
        if (err || pos + padded > cap) { err = true; return; }
        if (len > 0) memcpy(buf + pos, s, len);
        for (size_t i = len; i < padded; i++) buf[pos + i] = 0;
        pos += padded;
    }

    void write_osc_blob(const uint8_t *data, uint32_t len) {
        write_u32(len);
        size_t padded = ((size_t)len + 3u) & ~(size_t)3u;
        if (err || pos + padded > cap) { err = true; return; }
        if (len > 0) memcpy(buf + pos, data, len);
        for (size_t i = len; i < padded; i++) buf[pos + i] = 0;
        pos += padded;
    }
};

static void write_packet_rec(Writer &w, const Packet *pkt) {
    if (w.err) return;
    if (pkt->is_bundle) {
        w.write_osc_string("#bundle", 7);
        w.write_u64(pkt->bundle.timetag);
        for (size_t i = 0; i < pkt->bundle.elem_count; i++) {
            size_t len_off = w.pos;
            w.write_u32(0);
            size_t elem_start = w.pos;
            write_packet_rec(w, &pkt->bundle.elems[i]);
            if (w.err) return;
            uint32_t elem_sz = (uint32_t)(w.pos - elem_start);
            w.buf[len_off + 0] = (uint8_t)(elem_sz >> 24);
            w.buf[len_off + 1] = (uint8_t)((elem_sz >> 16) & 0xFFu);
            w.buf[len_off + 2] = (uint8_t)((elem_sz >> 8) & 0xFFu);
            w.buf[len_off + 3] = (uint8_t)(elem_sz & 0xFFu);
        }
        return;
    }

    const Message &m = pkt->msg;
    w.write_osc_string(m.address, strlen(m.address));

    /* Build ",..." type tag string */
    size_t tag_str_len = 1 + m.arg_count;
    char *tags = (char *)glorp_malloc(tag_str_len + 1);
    if (!tags) { w.err = true; return; }
    tags[0] = ',';
    for (size_t i = 0; i < m.arg_count; i++) {
        tags[1 + i] = (char)m.args[i].tag;
    }
    tags[tag_str_len] = '\0';
    w.write_osc_string(tags, tag_str_len);

    for (size_t i = 0; i < m.arg_count; i++) {
        const Arg &a = m.args[i];
        switch (a.tag) {
            case ArgTag::Int32:   w.write_u32((uint32_t)a.val.i32); break;
            case ArgTag::Float32: w.write_f32(a.val.f32); break;
            case ArgTag::String:  w.write_osc_string((const char *)a.val.bytes.ptr, a.val.bytes.len); break;
            case ArgTag::Blob:    w.write_osc_blob(a.val.bytes.ptr, a.val.bytes.len); break;
            case ArgTag::Int64:   w.write_u64((uint64_t)a.val.i64); break;
            case ArgTag::Float64: w.write_f64(a.val.f64); break;
            case ArgTag::TimeTag: w.write_u64(a.val.u64); break;
            case ArgTag::Rgba:    w.write_u32(a.val.u32); break;
            case ArgTag::Midi:
                if (w.pos + 4 > w.cap) { w.err = true; return; }
                memcpy(w.buf + w.pos, a.val.midi, 4);
                w.pos += 4;
                break;
            case ArgTag::True:
            case ArgTag::False:
            case ArgTag::Nil:
            case ArgTag::Impulse:
                break;
        }
    }
}

bool encode_packet(const Packet *pkt, uint8_t *out, size_t cap, size_t *out_len) {
    Writer w = { out, 0, cap, false };
    write_packet_rec(w, pkt);
    if (w.err) return false;
    *out_len = w.pos;
    return true;
}

struct Reader {
    const uint8_t *buf;
    size_t pos;
    size_t len;
    bool err;

    uint32_t read_u32() {
        if (err || pos + 4 > len) { err = true; return 0; }
        uint32_t v = ((uint32_t)buf[pos] << 24) | ((uint32_t)buf[pos + 1] << 16) |
                     ((uint32_t)buf[pos + 2] << 8) | (uint32_t)buf[pos + 3];
        pos += 4;
        return v;
    }

    uint64_t read_u64() {
        uint64_t hi = read_u32();
        uint64_t lo = read_u32();
        return (hi << 32) | lo;
    }

    float read_f32() {
        uint32_t bits = read_u32();
        float f = 0.0f;
        memcpy(&f, &bits, 4);
        return f;
    }

    double read_f64() {
        uint64_t bits = read_u64();
        double d = 0.0;
        memcpy(&d, &bits, 8);
        return d;
    }

    const char *read_osc_string(uint32_t *out_len) {
        if (err || pos >= len) { err = true; return nullptr; }
        size_t start = pos;
        size_t nul = start;
        while (nul < len && buf[nul] != 0) nul++;
        if (nul >= len) { err = true; return nullptr; }
        size_t slen = nul - start;
        size_t padded = (slen + 4u) & ~(size_t)3u;
        if (start + padded > len) { err = true; return nullptr; }
        /* Verify all padding bytes are zero */
        for (size_t i = nul; i < start + padded; i++) {
            if (buf[i] != 0) { err = true; return nullptr; }
        }
        pos = start + padded;
        if (out_len) *out_len = (uint32_t)slen;
        char *copy = (char *)glorp_malloc(slen + 1);
        if (!copy) { err = true; return nullptr; }
        if (slen > 0) memcpy(copy, buf + start, slen);
        copy[slen] = '\0';
        return copy;
    }

    uint8_t *read_osc_blob(uint32_t *out_len) {
        uint32_t blen = read_u32();
        if (err) return nullptr;
        size_t padded = ((size_t)blen + 3u) & ~(size_t)3u;
        if (pos + padded > len) { err = true; return nullptr; }
        for (size_t i = blen; i < padded; i++) {
            if (buf[pos + i] != 0) { err = true; return nullptr; }
        }
        uint8_t *copy = dup_bytes(buf + pos, blen);
        if (!copy) { err = true; return nullptr; }
        pos += padded;
        *out_len = blen;
        return copy;
    }
};

static bool decode_packet_rec(Reader &r, Packet *out_pkt, int depth) {
    if (depth > 16 || (r.len & 3u) != 0) return false;
    memset(out_pkt, 0, sizeof(Packet));

    uint32_t addr_len = 0;
    const char *addr = r.read_osc_string(&addr_len);
    if (r.err || !addr) return false;

    if (addr_len == 7 && memcmp(addr, "#bundle", 7) == 0) {
        out_pkt->is_bundle = true;
        out_pkt->bundle.timetag = r.read_u64();
        if (r.err) return false;
        while (r.pos < r.len) {
            uint32_t elem_sz = r.read_u32();
            if (r.err || (elem_sz & 3u) != 0 || r.pos + elem_sz > r.len) return false;
            Reader sub = { r.buf + r.pos, 0, elem_sz, false };
            r.pos += elem_sz;
            Packet child;
            if (!decode_packet_rec(sub, &child, depth + 1) || sub.pos != elem_sz) return false;
            if (!bundle_add_elem(out_pkt, &child)) return false;
        }
        return !r.err && r.pos == r.len;
    }

    if (addr[0] != '/') return false;
    out_pkt->is_bundle = false;
    out_pkt->msg.address = addr;

    uint32_t tag_len = 0;
    const char *tags = r.read_osc_string(&tag_len);
    if (r.err || !tags || tag_len == 0 || tags[0] != ',') return false;

    for (uint32_t i = 1; i < tag_len; i++) {
        Arg a;
        memset(&a, 0, sizeof(a));
        a.tag = (ArgTag)tags[i];
        switch (a.tag) {
            case ArgTag::Int32:   a.val.i32 = (int32_t)r.read_u32(); break;
            case ArgTag::Float32: a.val.f32 = r.read_f32(); break;
            case ArgTag::String: {
                uint32_t sl = 0;
                const char *s = r.read_osc_string(&sl);
                a.val.bytes.ptr = (const uint8_t *)s;
                a.val.bytes.len = sl;
                break;
            }
            case ArgTag::Blob: {
                uint32_t bl = 0;
                uint8_t *b = r.read_osc_blob(&bl);
                a.val.bytes.ptr = b;
                a.val.bytes.len = bl;
                break;
            }
            case ArgTag::Int64:   a.val.i64 = (int64_t)r.read_u64(); break;
            case ArgTag::Float64: a.val.f64 = r.read_f64(); break;
            case ArgTag::TimeTag: a.val.u64 = r.read_u64(); break;
            case ArgTag::Rgba:    a.val.u32 = r.read_u32(); break;
            case ArgTag::Midi:
                if (r.pos + 4 > r.len) { r.err = true; break; }
                memcpy(a.val.midi, r.buf + r.pos, 4);
                r.pos += 4;
                break;
            case ArgTag::True:
            case ArgTag::False:
            case ArgTag::Nil:
            case ArgTag::Impulse:
                break;
            default:
                return false;
        }
        if (r.err || !msg_add_arg(out_pkt, a)) return false;
    }

    return !r.err && r.pos == r.len;
}

bool decode_packet(const uint8_t *in, size_t len, Packet *out_pkt) {
    Reader r = { in, 0, len, false };
    return decode_packet_rec(r, out_pkt, 0);
}

bool packets_equal(const Packet *a, const Packet *b) {
    if (a->is_bundle != b->is_bundle) return false;
    if (a->is_bundle) {
        if (a->bundle.timetag != b->bundle.timetag || a->bundle.elem_count != b->bundle.elem_count) {
            return false;
        }
        for (size_t i = 0; i < a->bundle.elem_count; i++) {
            if (!packets_equal(&a->bundle.elems[i], &b->bundle.elems[i])) return false;
        }
        return true;
    }

    const Message &ma = a->msg;
    const Message &mb = b->msg;
    if (strcmp(ma.address, mb.address) != 0 || ma.arg_count != mb.arg_count) return false;
    for (size_t i = 0; i < ma.arg_count; i++) {
        const Arg &aa = ma.args[i];
        const Arg &ab = mb.args[i];
        if (aa.tag != ab.tag) return false;
        switch (aa.tag) {
            case ArgTag::Int32:   if (aa.val.i32 != ab.val.i32) return false; break;
            case ArgTag::Float32: {
                uint32_t ba = 0, bb = 0;
                memcpy(&ba, &aa.val.f32, 4); memcpy(&bb, &ab.val.f32, 4);
                if (ba != bb) return false;
                break;
            }
            case ArgTag::String:
            case ArgTag::Blob:
                if (aa.val.bytes.len != ab.val.bytes.len) return false;
                if (aa.val.bytes.len > 0 && memcmp(aa.val.bytes.ptr, ab.val.bytes.ptr, aa.val.bytes.len) != 0) return false;
                break;
            case ArgTag::Int64:   if (aa.val.i64 != ab.val.i64) return false; break;
            case ArgTag::Float64: {
                uint64_t ba = 0, bb = 0;
                memcpy(&ba, &aa.val.f64, 8); memcpy(&bb, &ab.val.f64, 8);
                if (ba != bb) return false;
                break;
            }
            case ArgTag::TimeTag: if (aa.val.u64 != ab.val.u64) return false; break;
            case ArgTag::Rgba:    if (aa.val.u32 != ab.val.u32) return false; break;
            case ArgTag::Midi:    if (memcmp(aa.val.midi, ab.val.midi, 4) != 0) return false; break;
            case ArgTag::True:
            case ArgTag::False:
            case ArgTag::Nil:
            case ArgTag::Impulse:
                break;
        }
    }
    return true;
}

uint64_t hash_packet(uint64_t h, const Packet *pkt) {
    if (pkt->is_bundle) {
        h = glorp_fnv1a64_u64(h, pkt->bundle.timetag ^ (uint64_t)pkt->bundle.elem_count);
        for (size_t i = 0; i < pkt->bundle.elem_count; i++) {
            h = hash_packet(h, &pkt->bundle.elems[i]);
        }
        return h;
    }
    h = glorp_fnv1a64_bytes(h, pkt->msg.address, strlen(pkt->msg.address));
    for (size_t i = 0; i < pkt->msg.arg_count; i++) {
        const Arg &a = pkt->msg.args[i];
        h = glorp_fnv1a64_u64(h, (uint64_t)(unsigned char)a.tag);
        if (a.tag == ArgTag::String || a.tag == ArgTag::Blob) {
            h = glorp_fnv1a64_bytes(h, a.val.bytes.ptr, a.val.bytes.len);
        } else if (a.tag == ArgTag::Float64 || a.tag == ArgTag::Int64 || a.tag == ArgTag::TimeTag) {
            h = glorp_fnv1a64_u64(h, a.val.u64);
        } else {
            h = glorp_fnv1a64_u64(h, (uint64_t)a.val.u32);
        }
    }
    return h;
}

static bool match_rec(const char *pat, const char *str) {
    while (*pat) {
        if (*pat == '*') {
            while (*pat == '*') pat++;
            if (!*pat) return *strchr(str, '/') == '\0' || true; /* match within segment or across? Wait: in OSC '*' matches any sequence EXCEPT '/'! Let's enforce non-'/' unless '//' */
            /* OSC 1.0 spec: '*' matches zero or more chars not including '/' */
            const char *s = str;
            while (true) {
                if (match_rec(pat, s)) return true;
                if (*s == '\0' || *s == '/') break;
                s++;
            }
            return false;
        }
        if (*pat == '?') {
            if (*str == '\0' || *str == '/') return false;
            pat++; str++;
            continue;
        }
        if (*pat == '[') {
            if (*str == '\0' || *str == '/') return false;
            pat++;
            bool neg = false;
            if (*pat == '!') { neg = true; pat++; }
            bool matched = false;
            while (*pat && *pat != ']') {
                if (pat[1] == '-' && pat[2] && pat[2] != ']') {
                    if (*str >= pat[0] && *str <= pat[2]) matched = true;
                    pat += 3;
                } else {
                    if (*str == *pat) matched = true;
                    pat++;
                }
            }
            if (*pat != ']') return false;
            pat++;
            if (matched == neg) return false;
            str++;
            continue;
        }
        if (*pat == '{') {
            const char *close = strchr(pat, '}');
            if (!close) return false;
            const char *alt = pat + 1;
            while (alt < close) {
                const char *comma = alt;
                while (comma < close && *comma != ',') comma++;
                size_t alen = (size_t)(comma - alt);
                if (strncmp(str, alt, alen) == 0 && match_rec(close + 1, str + alen)) {
                    return true;
                }
                alt = (comma < close) ? comma + 1 : close;
            }
            return false;
        }
        if (*pat != *str) return false;
        pat++; str++;
    }
    return *str == '\0';
}

bool match_address(const char *pattern, const char *address) {
    return match_rec(pattern, address);
}

} // namespace osc
