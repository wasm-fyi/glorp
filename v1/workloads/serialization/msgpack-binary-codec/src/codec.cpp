#include "codec.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace mp {

struct BinWriter {
    uint8_t *buf;
    size_t pos;
    size_t cap;
    bool err;

    void u8(uint8_t b) {
        if (err || pos >= cap) { err = true; return; }
        buf[pos++] = b;
    }
    void u16(uint16_t v) {
        u8((uint8_t)(v >> 8));
        u8((uint8_t)(v & 0xFFu));
    }
    void u32(uint32_t v) {
        u8((uint8_t)(v >> 24));
        u8((uint8_t)((v >> 16) & 0xFFu));
        u8((uint8_t)((v >> 8) & 0xFFu));
        u8((uint8_t)(v & 0xFFu));
    }
    void u64(uint64_t v) {
        u32((uint32_t)(v >> 32));
        u32((uint32_t)(v & 0xFFFFFFFFu));
    }
    void bytes(const uint8_t *p, size_t n) {
        if (err || pos + n > cap) { err = true; return; }
        if (n > 0) memcpy(buf + pos, p, n);
        pos += n;
    }
};

static void encode_uint_min(BinWriter &w, uint64_t v) {
    if (v <= 0x7FULL) {
        w.u8((uint8_t)v);
    } else if (v <= 0xFFULL) {
        w.u8(0xCCu);
        w.u8((uint8_t)v);
    } else if (v <= 0xFFFFULL) {
        w.u8(0xCDu);
        w.u16((uint16_t)v);
    } else if (v <= 0xFFFFFFFFULL) {
        w.u8(0xCEu);
        w.u32((uint32_t)v);
    } else {
        w.u8(0xCFu);
        w.u64(v);
    }
}

static void encode_int_min(BinWriter &w, int64_t v) {
    if (v >= 0) {
        encode_uint_min(w, (uint64_t)v);
    } else if (v >= -32) {
        w.u8((uint8_t)(int8_t)v); /* 0xE0..0xFF */
    } else if (v >= -128) {
        w.u8(0xD0u);
        w.u8((uint8_t)(int8_t)v);
    } else if (v >= -32768) {
        w.u8(0xD1u);
        w.u16((uint16_t)(int16_t)v);
    } else if (v >= (-2147483647LL - 1LL)) {
        w.u8(0xD2u);
        w.u32((uint32_t)(int32_t)v);
    } else {
        w.u8(0xD3u);
        w.u64((uint64_t)v);
    }
}

static void encode_ext_raw(BinWriter &w, int8_t exttype, const uint8_t *data, uint32_t len) {
    if (len == 1u) {
        w.u8(0xD4u);
    } else if (len == 2u) {
        w.u8(0xD5u);
    } else if (len == 4u) {
        w.u8(0xD6u);
    } else if (len == 8u) {
        w.u8(0xD7u);
    } else if (len == 16u) {
        w.u8(0xD8u);
    } else if (len <= 0xFFu) {
        w.u8(0xC7u);
        w.u8((uint8_t)len);
    } else if (len <= 0xFFFFu) {
        w.u8(0xC8u);
        w.u16((uint16_t)len);
    } else {
        w.u8(0xC9u);
        w.u32(len);
    }
    w.u8((uint8_t)exttype);
    w.bytes(data, len);
}

static void encode_val_rec(BinWriter &w, const Value *v) {
    if (w.err || !v) { w.err = true; return; }
    switch (v->kind) {
        case Kind::Nil:
            w.u8(0xC0u);
            break;
        case Kind::Bool:
            w.u8(v->u.b ? 0xC3u : 0xC2u);
            break;
        case Kind::Int:
            encode_int_min(w, v->u.i64);
            break;
        case Kind::Uint:
            encode_uint_min(w, v->u.u64);
            break;
        case Kind::Float32: {
            uint32_t bits = 0;
            memcpy(&bits, &v->u.f32, 4);
            w.u8(0xCAu);
            w.u32(bits);
            break;
        }
        case Kind::Float64: {
            uint64_t bits = 0;
            memcpy(&bits, &v->u.f64, 8);
            w.u8(0xCBu);
            w.u64(bits);
            break;
        }
        case Kind::Str: {
            uint32_t n = v->u.bytes.len;
            if (n <= 31u) {
                w.u8((uint8_t)(0xA0u | n));
            } else if (n <= 0xFFu) {
                w.u8(0xD9u);
                w.u8((uint8_t)n);
            } else if (n <= 0xFFFFu) {
                w.u8(0xDAu);
                w.u16((uint16_t)n);
            } else {
                w.u8(0xDBu);
                w.u32(n);
            }
            w.bytes(v->u.bytes.ptr, n);
            break;
        }
        case Kind::Bin: {
            uint32_t n = v->u.bytes.len;
            if (n <= 0xFFu) {
                w.u8(0xC4u);
                w.u8((uint8_t)n);
            } else if (n <= 0xFFFFu) {
                w.u8(0xC5u);
                w.u16((uint16_t)n);
            } else {
                w.u8(0xC6u);
                w.u32(n);
            }
            w.bytes(v->u.bytes.ptr, n);
            break;
        }
        case Kind::Array: {
            uint32_t n = v->u.arr.count;
            if (n <= 15u) {
                w.u8((uint8_t)(0x90u | n));
            } else if (n <= 0xFFFFu) {
                w.u8(0xDCu);
                w.u16((uint16_t)n);
            } else {
                w.u8(0xDDu);
                w.u32(n);
            }
            for (uint32_t i = 0; i < n; i++) encode_val_rec(w, v->u.arr.items[i]);
            break;
        }
        case Kind::Map: {
            uint32_t n = v->u.map.count;
            if (n <= 15u) {
                w.u8((uint8_t)(0x80u | n));
            } else if (n <= 0xFFFFu) {
                w.u8(0xDEu);
                w.u16((uint16_t)n);
            } else {
                w.u8(0xDFu);
                w.u32(n);
            }
            for (uint32_t i = 0; i < n; i++) {
                encode_val_rec(w, v->u.map.entries[i].key);
                encode_val_rec(w, v->u.map.entries[i].val);
            }
            break;
        }
        case Kind::Ext:
            encode_ext_raw(w, v->u.ext.exttype, v->u.ext.ptr, v->u.ext.len);
            break;
        case Kind::Timestamp: {
            int64_t sec = v->u.ts.seconds;
            uint32_t nsec = v->u.ts.nanoseconds;
            if (nsec >= 1000000000u) { w.err = true; return; }
            if (sec < 0 || sec >= (1LL << 34)) {
                uint8_t buf[12];
                buf[0] = (uint8_t)(nsec >> 24);
                buf[1] = (uint8_t)((nsec >> 16) & 0xFFu);
                buf[2] = (uint8_t)((nsec >> 8) & 0xFFu);
                buf[3] = (uint8_t)(nsec & 0xFFu);
                uint64_t us = (uint64_t)sec;
                for (int i = 0; i < 8; i++) buf[4 + i] = (uint8_t)((us >> (56 - i * 8)) & 0xFFu);
                encode_ext_raw(w, -1, buf, 12u);
            } else if (sec > 0xFFFFFFFFLL || nsec > 0u) {
                uint64_t data64 = (((uint64_t)nsec) << 34) | (uint64_t)sec;
                uint8_t buf[8];
                for (int i = 0; i < 8; i++) buf[i] = (uint8_t)((data64 >> (56 - i * 8)) & 0xFFu);
                encode_ext_raw(w, -1, buf, 8u);
            } else {
                uint32_t s32 = (uint32_t)sec;
                uint8_t buf[4] = {
                    (uint8_t)(s32 >> 24),
                    (uint8_t)((s32 >> 16) & 0xFFu),
                    (uint8_t)((s32 >> 8) & 0xFFu),
                    (uint8_t)(s32 & 0xFFu)
                };
                encode_ext_raw(w, -1, buf, 4u);
            }
            break;
        }
    }
}

bool encode_minimal(const Value *root, uint8_t *out, size_t cap, size_t *out_len) {
    BinWriter w = { out, 0, cap, false };
    encode_val_rec(w, root);
    if (w.err) return false;
    *out_len = w.pos;
    return true;
}

/* -------------------------------------------------------------------------
 * 256-entry Type-Byte Dispatch Table Decoder
 * ------------------------------------------------------------------------- */
struct BinReader {
    const uint8_t *buf;
    size_t pos;
    size_t len;
    bool err;

    uint8_t u8() {
        if (err || pos >= len) { err = true; return 0; }
        return buf[pos++];
    }
    uint16_t u16() {
        uint16_t hi = u8();
        uint16_t lo = u8();
        return (uint16_t)((hi << 8) | lo);
    }
    uint32_t u32() {
        uint32_t b0 = u8(), b1 = u8(), b2 = u8(), b3 = u8();
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
    }
    uint64_t u64() {
        uint64_t hi = u32();
        uint64_t lo = u32();
        return (hi << 32) | lo;
    }
    const uint8_t *take(size_t n) {
        if (err || pos + n > len) { err = true; return nullptr; }
        const uint8_t *p = buf + pos;
        pos += n;
        return p;
    }
};

using DispatchFn = Value *(*)(BinReader &r, uint8_t tag, int depth);
static Value *decode_rec(BinReader &r, int depth);

static Value *dec_invalid(BinReader &r, uint8_t, int) { r.err = true; return nullptr; }
static Value *dec_pos_fixint(BinReader &, uint8_t tag, int) { return make_uint(tag); }
static Value *dec_neg_fixint(BinReader &, uint8_t tag, int) { return make_int((int8_t)tag); }
static Value *dec_nil(BinReader &, uint8_t, int) { return make_nil(); }
static Value *dec_false(BinReader &, uint8_t, int) { return make_bool(false); }
static Value *dec_true(BinReader &, uint8_t, int) { return make_bool(true); }

static Value *dec_uint(BinReader &r, uint8_t tag, int) {
    uint64_t v = 0;
    if (tag == 0xCCu) v = r.u8();
    else if (tag == 0xCDu) v = r.u16();
    else if (tag == 0xCEu) v = r.u32();
    else v = r.u64();
    return r.err ? nullptr : make_uint(v);
}

static Value *dec_int(BinReader &r, uint8_t tag, int) {
    int64_t v = 0;
    if (tag == 0xD0u) v = (int8_t)r.u8();
    else if (tag == 0xD1u) v = (int16_t)r.u16();
    else if (tag == 0xD2u) v = (int32_t)r.u32();
    else v = (int64_t)r.u64();
    return r.err ? nullptr : make_int(v);
}

static Value *dec_f32(BinReader &r, uint8_t, int) {
    uint32_t bits = r.u32();
    if (r.err) return nullptr;
    float f = 0.0f;
    memcpy(&f, &bits, 4);
    return make_f32(f);
}

static Value *dec_f64(BinReader &r, uint8_t, int) {
    uint64_t bits = r.u64();
    if (r.err) return nullptr;
    double d = 0.0;
    memcpy(&d, &bits, 8);
    return make_f64(d);
}

static Value *dec_str(BinReader &r, uint8_t tag, int) {
    uint32_t n = 0;
    if ((tag & 0xE0u) == 0xA0u) n = tag & 0x1Fu;
    else if (tag == 0xD9u) n = r.u8();
    else if (tag == 0xDAu) n = r.u16();
    else n = r.u32();
    const uint8_t *p = r.take(n);
    return (r.err || !p) ? nullptr : make_str_n((const char *)p, n);
}

static Value *dec_bin(BinReader &r, uint8_t tag, int) {
    uint32_t n = (tag == 0xC4u) ? r.u8() : (tag == 0xC5u ? r.u16() : r.u32());
    const uint8_t *p = r.take(n);
    return (r.err || !p) ? nullptr : make_bin(p, n);
}

static Value *dec_array(BinReader &r, uint8_t tag, int depth) {
    uint32_t n = ((tag & 0xF0u) == 0x90u) ? (tag & 0x0Fu) : (tag == 0xDCu ? r.u16() : r.u32());
    if (r.err) return nullptr;
    Value *arr = make_array();
    if (!arr) { r.err = true; return nullptr; }
    for (uint32_t i = 0; i < n; i++) {
        Value *el = decode_rec(r, depth + 1);
        if (!el || !array_push(arr, el)) { r.err = true; return nullptr; }
    }
    return arr;
}

static Value *dec_map(BinReader &r, uint8_t tag, int depth) {
    uint32_t n = ((tag & 0xF0u) == 0x80u) ? (tag & 0x0Fu) : (tag == 0xDEu ? r.u16() : r.u32());
    if (r.err) return nullptr;
    Value *m = make_map();
    if (!m) { r.err = true; return nullptr; }
    for (uint32_t i = 0; i < n; i++) {
        Value *k = decode_rec(r, depth + 1);
        Value *v = decode_rec(r, depth + 1);
        if (!k || !v || !map_put(m, k, v)) { r.err = true; return nullptr; }
    }
    return m;
}

static Value *dec_ext(BinReader &r, uint8_t tag, int) {
    uint32_t n = 0;
    if (tag == 0xD4u) n = 1u;
    else if (tag == 0xD5u) n = 2u;
    else if (tag == 0xD6u) n = 4u;
    else if (tag == 0xD7u) n = 8u;
    else if (tag == 0xD8u) n = 16u;
    else if (tag == 0xC7u) n = r.u8();
    else if (tag == 0xC8u) n = r.u16();
    else n = r.u32();
    int8_t exttype = (int8_t)r.u8();
    const uint8_t *p = r.take(n);
    if (r.err || !p) return nullptr;

    if (exttype == -1) {
        if (n == 4u) {
            uint32_t s = ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
            return make_timestamp((int64_t)s, 0u);
        }
        if (n == 8u) {
            uint64_t v = 0;
            for (int i = 0; i < 8; i++) v = (v << 8) | p[i];
            uint32_t nsec = (uint32_t)(v >> 34);
            int64_t sec = (int64_t)(v & 0x3FFFFFFFFULL);
            if (nsec >= 1000000000u) { r.err = true; return nullptr; }
            return make_timestamp(sec, nsec);
        }
        if (n == 12u) {
            uint32_t nsec = ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
            uint64_t us = 0;
            for (int i = 0; i < 8; i++) us = (us << 8) | p[4 + i];
            if (nsec >= 1000000000u) { r.err = true; return nullptr; }
            return make_timestamp((int64_t)us, nsec);
        }
        r.err = true;
        return nullptr;
    }

    return make_ext(exttype, p, n);
}

static DispatchFn g_dispatch[256];
static bool g_dispatch_init = false;

static void init_dispatch_table() {
    if (g_dispatch_init) return;
    for (int i = 0; i < 256; i++) {
        uint8_t t = (uint8_t)i;
        if (t <= 0x7Fu) g_dispatch[i] = dec_pos_fixint;
        else if (t <= 0x8Fu) g_dispatch[i] = dec_map;
        else if (t <= 0x9Fu) g_dispatch[i] = dec_array;
        else if (t <= 0xBFu) g_dispatch[i] = dec_str;
        else if (t >= 0xE0u) g_dispatch[i] = dec_neg_fixint;
        else g_dispatch[i] = dec_invalid;
    }
    g_dispatch[0xC0] = dec_nil;
    g_dispatch[0xC2] = dec_false;
    g_dispatch[0xC3] = dec_true;
    g_dispatch[0xC4] = dec_bin;
    g_dispatch[0xC5] = dec_bin;
    g_dispatch[0xC6] = dec_bin;
    g_dispatch[0xC7] = dec_ext;
    g_dispatch[0xC8] = dec_ext;
    g_dispatch[0xC9] = dec_ext;
    g_dispatch[0xCA] = dec_f32;
    g_dispatch[0xCB] = dec_f64;
    g_dispatch[0xCC] = dec_uint;
    g_dispatch[0xCD] = dec_uint;
    g_dispatch[0xCE] = dec_uint;
    g_dispatch[0xCF] = dec_uint;
    g_dispatch[0xD0] = dec_int;
    g_dispatch[0xD1] = dec_int;
    g_dispatch[0xD2] = dec_int;
    g_dispatch[0xD3] = dec_int;
    g_dispatch[0xD4] = dec_ext;
    g_dispatch[0xD5] = dec_ext;
    g_dispatch[0xD6] = dec_ext;
    g_dispatch[0xD7] = dec_ext;
    g_dispatch[0xD8] = dec_ext;
    g_dispatch[0xD9] = dec_str;
    g_dispatch[0xDA] = dec_str;
    g_dispatch[0xDB] = dec_str;
    g_dispatch[0xDC] = dec_array;
    g_dispatch[0xDD] = dec_array;
    g_dispatch[0xDE] = dec_map;
    g_dispatch[0xDF] = dec_map;
    g_dispatch_init = true;
}

static Value *decode_rec(BinReader &r, int depth) {
    if (depth > 32 || r.err) { r.err = true; return nullptr; }
    uint8_t tag = r.u8();
    if (r.err) return nullptr;
    return g_dispatch[tag](r, tag, depth);
}

Value *decode_dispatch(const uint8_t *in, size_t len) {
    init_dispatch_table();
    BinReader r = { in, 0, len, false };
    Value *v = decode_rec(r, 0);
    if (r.err || r.pos != len) return nullptr;
    return v;
}

/* -------------------------------------------------------------------------
 * Vendored MPack v1.1.1 Bridge
 * ------------------------------------------------------------------------- */
static void mpack_write_value(mpack_writer_t *w, const Value *v) {
    switch (v->kind) {
        case Kind::Nil:     mpack_write_nil(w); break;
        case Kind::Bool:    mpack_write_bool(w, v->u.b); break;
        case Kind::Int:     mpack_write_i64(w, v->u.i64); break;
        case Kind::Uint:    mpack_write_u64(w, v->u.u64); break;
        case Kind::Float32: mpack_write_float(w, v->u.f32); break;
        case Kind::Float64: mpack_write_double(w, v->u.f64); break;
        case Kind::Str:     mpack_write_str(w, (const char *)v->u.bytes.ptr, v->u.bytes.len); break;
        case Kind::Bin:     mpack_write_bin(w, (const char *)v->u.bytes.ptr, v->u.bytes.len); break;
        case Kind::Array:
            mpack_start_array(w, v->u.arr.count);
            for (uint32_t i = 0; i < v->u.arr.count; i++) mpack_write_value(w, v->u.arr.items[i]);
            mpack_finish_array(w);
            break;
        case Kind::Map:
            mpack_start_map(w, v->u.map.count);
            for (uint32_t i = 0; i < v->u.map.count; i++) {
                mpack_write_value(w, v->u.map.entries[i].key);
                mpack_write_value(w, v->u.map.entries[i].val);
            }
            mpack_finish_map(w);
            break;
        case Kind::Ext:
            mpack_write_ext(w, v->u.ext.exttype, (const char *)v->u.ext.ptr, v->u.ext.len);
            break;
        case Kind::Timestamp:
            mpack_write_timestamp(w, v->u.ts.seconds, v->u.ts.nanoseconds);
            break;
    }
}

bool encode_via_mpack(const Value *root, uint8_t *out, size_t cap, size_t *out_len) {
    mpack_writer_t writer;
    mpack_writer_init(&writer, (char *)out, cap);
    mpack_write_value(&writer, root);
    size_t used = mpack_writer_buffer_used(&writer);
    mpack_error_t err = mpack_writer_destroy(&writer);
    if (err != mpack_ok) return false;
    *out_len = used;
    return true;
}

Value *decode_via_mpack_node(mpack_node_t node) {
    switch (mpack_node_type(node)) {
        case mpack_type_nil:   return make_nil();
        case mpack_type_bool:  return make_bool(mpack_node_bool(node));
        case mpack_type_int:   return make_int(mpack_node_i64(node));
        case mpack_type_uint:  return make_uint(mpack_node_u64(node));
        case mpack_type_float: return make_f32(mpack_node_float(node));
        case mpack_type_double:return make_f64(mpack_node_double(node));
        case mpack_type_str:
            return make_str_n(mpack_node_str(node), (uint32_t)mpack_node_strlen(node));
        case mpack_type_bin:
            return make_bin((const uint8_t *)mpack_node_data(node), (uint32_t)mpack_node_data_len(node));
        case mpack_type_array: {
            uint32_t n = (uint32_t)mpack_node_array_length(node);
            Value *arr = make_array();
            if (!arr) return nullptr;
            for (uint32_t i = 0; i < n; i++) {
                Value *el = decode_via_mpack_node(mpack_node_array_at(node, i));
                if (!el || !array_push(arr, el)) return nullptr;
            }
            return arr;
        }
        case mpack_type_map: {
            uint32_t n = (uint32_t)mpack_node_map_count(node);
            Value *m = make_map();
            if (!m) return nullptr;
            for (uint32_t i = 0; i < n; i++) {
                Value *k = decode_via_mpack_node(mpack_node_map_key_at(node, i));
                Value *v = decode_via_mpack_node(mpack_node_map_value_at(node, i));
                if (!k || !v || !map_put(m, k, v)) return nullptr;
            }
            return m;
        }
        case mpack_type_ext: {
            int8_t et = mpack_node_exttype(node);
            if (et == MPACK_EXTTYPE_TIMESTAMP) {
                mpack_timestamp_t ts = mpack_node_timestamp(node);
                return make_timestamp(ts.seconds, ts.nanoseconds);
            }
            return make_ext(et, (const uint8_t *)mpack_node_data(node), (uint32_t)mpack_node_data_len(node));
        }
        default:
            return nullptr;
    }
}

} // namespace mp
