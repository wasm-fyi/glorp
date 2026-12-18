#include "value.hpp"
#include "glorp_shim.h"
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace mp {

static Value *alloc_val(Kind k) {
    Value *v = (Value *)glorp_calloc(1, sizeof(Value));
    if (v) v->kind = k;
    return v;
}

static uint8_t *dup_bytes(const uint8_t *src, uint32_t len) {
    uint8_t *p = (uint8_t *)glorp_malloc(len ? len + 1u : 1u);
    if (!p) return nullptr;
    if (len > 0) memcpy(p, src, len);
    p[len] = 0;
    return p;
}

Value *make_nil() { return alloc_val(Kind::Nil); }

Value *make_bool(bool b) {
    Value *v = alloc_val(Kind::Bool);
    if (v) v->u.b = b;
    return v;
}

Value *make_int(int64_t i) {
    Value *v = alloc_val(Kind::Int);
    if (v) v->u.i64 = i;
    return v;
}

Value *make_uint(uint64_t u) {
    Value *v = alloc_val(Kind::Uint);
    if (v) v->u.u64 = u;
    return v;
}

Value *make_f32(float f) {
    Value *v = alloc_val(Kind::Float32);
    if (v) v->u.f32 = f;
    return v;
}

Value *make_f64(double d) {
    Value *v = alloc_val(Kind::Float64);
    if (v) v->u.f64 = d;
    return v;
}

Value *make_str(const char *s) {
    return make_str_n(s, s ? (uint32_t)strlen(s) : 0u);
}

Value *make_str_n(const char *s, uint32_t len) {
    Value *v = alloc_val(Kind::Str);
    if (!v) return nullptr;
    v->u.bytes.ptr = dup_bytes((const uint8_t *)s, len);
    v->u.bytes.len = len;
    return v->u.bytes.ptr ? v : nullptr;
}

Value *make_bin(const uint8_t *data, uint32_t len) {
    Value *v = alloc_val(Kind::Bin);
    if (!v) return nullptr;
    v->u.bytes.ptr = dup_bytes(data, len);
    v->u.bytes.len = len;
    return v->u.bytes.ptr ? v : nullptr;
}

Value *make_array() { return alloc_val(Kind::Array); }
Value *make_map() { return alloc_val(Kind::Map); }

Value *make_ext(int8_t exttype, const uint8_t *data, uint32_t len) {
    Value *v = alloc_val(Kind::Ext);
    if (!v) return nullptr;
    v->u.ext.exttype = exttype;
    v->u.ext.ptr = dup_bytes(data, len);
    v->u.ext.len = len;
    return v->u.ext.ptr ? v : nullptr;
}

Value *make_timestamp(int64_t seconds, uint32_t nanoseconds) {
    Value *v = alloc_val(Kind::Timestamp);
    if (v) {
        v->u.ts.seconds = seconds;
        v->u.ts.nanoseconds = nanoseconds;
    }
    return v;
}

bool array_push(Value *arr, Value *elem) {
    if (!arr || arr->kind != Kind::Array || !elem) return false;
    if (arr->u.arr.count == arr->u.arr.cap) {
        uint32_t ncap = arr->u.arr.cap == 0 ? 8u : arr->u.arr.cap * 2u;
        Value **ni = (Value **)glorp_realloc(arr->u.arr.items, ncap * sizeof(Value *));
        if (!ni) return false;
        arr->u.arr.items = ni;
        arr->u.arr.cap = ncap;
    }
    arr->u.arr.items[arr->u.arr.count++] = elem;
    return true;
}

bool map_put(Value *map, Value *key, Value *val) {
    if (!map || map->kind != Kind::Map || !key || !val) return false;
    if (map->u.map.count == map->u.map.cap) {
        uint32_t ncap = map->u.map.cap == 0 ? 8u : map->u.map.cap * 2u;
        MapEntry *ne = (MapEntry *)glorp_realloc(map->u.map.entries, ncap * sizeof(MapEntry));
        if (!ne) return false;
        map->u.map.entries = ne;
        map->u.map.cap = ncap;
    }
    map->u.map.entries[map->u.map.count++] = { key, val };
    return true;
}

static bool int_eq_uint(int64_t i, uint64_t u) {
    return i >= 0 && (uint64_t)i == u;
}

bool values_equal(const Value *a, const Value *b) {
    if (!a || !b) return a == b;
    if (a->kind != b->kind) {
        /* Allow Int vs Uint numeric equivalence when decoded via minimal encoding */
        if (a->kind == Kind::Int && b->kind == Kind::Uint) return int_eq_uint(a->u.i64, b->u.u64);
        if (a->kind == Kind::Uint && b->kind == Kind::Int) return int_eq_uint(b->u.i64, a->u.u64);
        return false;
    }
    switch (a->kind) {
        case Kind::Nil: return true;
        case Kind::Bool: return a->u.b == b->u.b;
        case Kind::Int: return a->u.i64 == b->u.i64;
        case Kind::Uint: return a->u.u64 == b->u.u64;
        case Kind::Float32: {
            uint32_t ba = 0, bb = 0;
            memcpy(&ba, &a->u.f32, 4); memcpy(&bb, &b->u.f32, 4);
            return ba == bb;
        }
        case Kind::Float64: {
            uint64_t ba = 0, bb = 0;
            memcpy(&ba, &a->u.f64, 8); memcpy(&bb, &b->u.f64, 8);
            return ba == bb;
        }
        case Kind::Str:
        case Kind::Bin:
            if (a->u.bytes.len != b->u.bytes.len) return false;
            return a->u.bytes.len == 0 || memcmp(a->u.bytes.ptr, b->u.bytes.ptr, a->u.bytes.len) == 0;
        case Kind::Array:
            if (a->u.arr.count != b->u.arr.count) return false;
            for (uint32_t i = 0; i < a->u.arr.count; i++) {
                if (!values_equal(a->u.arr.items[i], b->u.arr.items[i])) return false;
            }
            return true;
        case Kind::Map:
            if (a->u.map.count != b->u.map.count) return false;
            for (uint32_t i = 0; i < a->u.map.count; i++) {
                if (!values_equal(a->u.map.entries[i].key, b->u.map.entries[i].key)) return false;
                if (!values_equal(a->u.map.entries[i].val, b->u.map.entries[i].val)) return false;
            }
            return true;
        case Kind::Ext:
            if (a->u.ext.exttype != b->u.ext.exttype || a->u.ext.len != b->u.ext.len) return false;
            return a->u.ext.len == 0 || memcmp(a->u.ext.ptr, b->u.ext.ptr, a->u.ext.len) == 0;
        case Kind::Timestamp:
            return a->u.ts.seconds == b->u.ts.seconds && a->u.ts.nanoseconds == b->u.ts.nanoseconds;
    }
    return false;
}

uint64_t hash_value(uint64_t h, const Value *v) {
    if (!v) return h;
    h = glorp_fnv1a64_u64(h, (uint64_t)v->kind);
    switch (v->kind) {
        case Kind::Nil: break;
        case Kind::Bool: h = glorp_fnv1a64_u64(h, v->u.b ? 1ULL : 0ULL); break;
        case Kind::Int:  h = glorp_fnv1a64_u64(h, (uint64_t)v->u.i64); break;
        case Kind::Uint: h = glorp_fnv1a64_u64(h, v->u.u64); break;
        case Kind::Float32: {
            uint32_t bits = 0;
            memcpy(&bits, &v->u.f32, 4);
            h = glorp_fnv1a64_u64(h, (uint64_t)bits);
            break;
        }
        case Kind::Float64: {
            uint64_t bits = 0;
            memcpy(&bits, &v->u.f64, 8);
            h = glorp_fnv1a64_u64(h, bits);
            break;
        }
        case Kind::Str:
        case Kind::Bin:
            h = glorp_fnv1a64_u64(h, v->u.bytes.len);
            if (v->u.bytes.len > 0) h = glorp_fnv1a64_bytes(h, v->u.bytes.ptr, v->u.bytes.len);
            break;
        case Kind::Array:
            h = glorp_fnv1a64_u64(h, v->u.arr.count);
            for (uint32_t i = 0; i < v->u.arr.count; i++) h = hash_value(h, v->u.arr.items[i]);
            break;
        case Kind::Map:
            h = glorp_fnv1a64_u64(h, v->u.map.count);
            for (uint32_t i = 0; i < v->u.map.count; i++) {
                h = hash_value(h, v->u.map.entries[i].key);
                h = hash_value(h, v->u.map.entries[i].val);
            }
            break;
        case Kind::Ext:
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint8_t)v->u.ext.exttype);
            if (v->u.ext.len > 0) h = glorp_fnv1a64_bytes(h, v->u.ext.ptr, v->u.ext.len);
            break;
        case Kind::Timestamp:
            h = glorp_fnv1a64_u64(h, (uint64_t)v->u.ts.seconds);
            h = glorp_fnv1a64_u64(h, (uint64_t)v->u.ts.nanoseconds);
            break;
    }
    return h;
}

} // namespace mp
