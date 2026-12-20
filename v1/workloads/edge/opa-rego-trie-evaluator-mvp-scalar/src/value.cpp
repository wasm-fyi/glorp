#include "value.hpp"
#include <math.h>
#include "xxhash.h"

namespace rego {

namespace {

inline double norm_zero(double d) { return d == 0.0 ? 0.0 : d; }

void sort_entries(ObjEntry *arr, uint32_t n) {
    uint32_t gap = 1;
    while (gap < n / 3) gap = gap * 3 + 1;
    while (gap >= 1) {
        for (uint32_t i = gap; i < n; ++i) {
            ObjEntry tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && arr[j - gap].key.compare(tmp.key) > 0) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
        gap /= 3;
    }
}

void sort_values(const Value **arr, uint32_t n) {
    uint32_t gap = 1;
    while (gap < n / 3) gap = gap * 3 + 1;
    while (gap >= 1) {
        for (uint32_t i = gap; i < n; ++i) {
            const Value *tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && value_compare(arr[j - gap], tmp) > 0) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
        gap /= 3;
    }
}

} // namespace

const Value *Value::obj_get(StrView key) const {
    if (kind != ValKind::Object || entries.len == 0) return nullptr;
    uint32_t lo = 0, hi = entries.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int c = entries[mid].key.compare(key);
        if (c == 0) return entries[mid].val;
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    return nullptr;
}

const Value *Value::arr_get(int64_t idx) const {
    if (kind != ValKind::Array || idx < 0 || static_cast<uint64_t>(idx) >= elems.len) return nullptr;
    return elems[static_cast<uint32_t>(idx)];
}

bool Value::set_contains(const Value *v) const {
    if (kind != ValKind::Set || !v || elems.len == 0) return false;
    uint32_t lo = 0, hi = elems.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int c = value_compare(elems[mid], v);
        if (c == 0) return true;
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    return false;
}

const Value *make_null(Arena &a) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Null;
    uint8_t t = 1;
    v->hash64 = XXH64(&t, 1, 0x1001ULL);
    return v;
}

const Value *make_bool(Arena &a, bool b) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Bool;
    v->bool_val = b;
    uint8_t t = b ? 3 : 2;
    v->hash64 = XXH64(&t, 1, 0x1002ULL);
    return v;
}

const Value *make_number(Arena &a, double d) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Number;
    v->num_val = norm_zero(d);
    v->hash64 = XXH64(&v->num_val, sizeof(double), 0x1003ULL);
    return v;
}

const Value *make_string(Arena &a, StrView s) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::String;
    v->str_val = s;
    v->hash64 = XXH64(s.data ? s.data : "", s.len, 0x1004ULL);
    return v;
}

const Value *make_array(Arena &a, Slice<const Value *> items) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Array;
    v->elems = items;
    uint64_t *buf = a.alloc<uint64_t>(items.len + 1);
    buf[0] = 0x41525200ULL ^ items.len;
    for (uint32_t i = 0; i < items.len; ++i) buf[i + 1] = items[i]->hash64;
    v->hash64 = XXH64(buf, sizeof(uint64_t) * (items.len + 1), 0x1005ULL);
    return v;
}

const Value *make_object(Arena &a, ObjEntry *entries, uint32_t count) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Object;
    if (count > 0) {
        ObjEntry *copy = a.alloc<ObjEntry>(count);
        memcpy(copy, entries, sizeof(ObjEntry) * count);
        sort_entries(copy, count);
        // Deduplicate keys (last wins)
        uint32_t out_n = 0;
        for (uint32_t i = 0; i < count; ++i) {
            if (out_n > 0 && copy[out_n - 1].key.equals(copy[i].key)) {
                copy[out_n - 1].val = copy[i].val;
            } else {
                copy[out_n++] = copy[i];
            }
        }
        v->entries = Slice<ObjEntry>{copy, out_n};
        uint64_t *buf = a.alloc<uint64_t>(out_n * 2 + 1);
        buf[0] = 0x4F424A00ULL ^ out_n;
        for (uint32_t i = 0; i < out_n; ++i) {
            buf[1 + i * 2] = XXH64(copy[i].key.data, copy[i].key.len, 0x5555ULL);
            buf[2 + i * 2] = copy[i].val->hash64;
        }
        v->hash64 = XXH64(buf, sizeof(uint64_t) * (out_n * 2 + 1), 0x1006ULL);
    } else {
        uint64_t t = 0x4F424A00ULL;
        v->hash64 = XXH64(&t, sizeof(t), 0x1006ULL);
    }
    return v;
}

const Value *make_set(Arena &a, const Value **items, uint32_t count) {
    Value *v = a.alloc<Value>(1);
    v->kind = ValKind::Set;
    if (count > 0) {
        const Value **copy = a.alloc<const Value *>(count);
        memcpy(copy, items, sizeof(const Value *) * count);
        sort_values(copy, count);
        uint32_t out_n = 0;
        for (uint32_t i = 0; i < count; ++i) {
            if (out_n == 0 || !value_equal(copy[out_n - 1], copy[i])) {
                copy[out_n++] = copy[i];
            }
        }
        v->elems = Slice<const Value *>{copy, out_n};
        uint64_t *buf = a.alloc<uint64_t>(out_n + 1);
        buf[0] = 0x53455400ULL ^ out_n;
        for (uint32_t i = 0; i < out_n; ++i) buf[i + 1] = copy[i]->hash64;
        v->hash64 = XXH64(buf, sizeof(uint64_t) * (out_n + 1), 0x1007ULL);
    } else {
        uint64_t t = 0x53455400ULL;
        v->hash64 = XXH64(&t, sizeof(t), 0x1007ULL);
    }
    return v;
}

const Value *value_from_yyjson(Arena &a, yyjson_val *v) {
    if (!v || yyjson_is_null(v)) return make_null(a);
    if (yyjson_is_bool(v)) return make_bool(a, yyjson_get_bool(v));
    if (yyjson_is_sint(v)) return make_number(a, static_cast<double>(yyjson_get_sint(v)));
    if (yyjson_is_uint(v)) return make_number(a, static_cast<double>(yyjson_get_uint(v)));
    if (yyjson_is_real(v)) return make_number(a, yyjson_get_real(v));
    if (yyjson_is_str(v)) {
        return make_string(a, a.copy_str(yyjson_get_str(v), static_cast<uint32_t>(yyjson_get_len(v))));
    }
    if (yyjson_is_arr(v)) {
        uint32_t n = static_cast<uint32_t>(yyjson_arr_size(v));
        const Value **items = n > 0 ? a.alloc<const Value *>(n) : nullptr;
        size_t idx = 0, max = 0;
        yyjson_val *el = nullptr;
        yyjson_arr_foreach(v, idx, max, el) {
            items[idx] = value_from_yyjson(a, el);
        }
        return make_array(a, Slice<const Value *>{items, n});
    }
    if (yyjson_is_obj(v)) {
        uint32_t n = static_cast<uint32_t>(yyjson_obj_size(v));
        ObjEntry *entries = n > 0 ? a.alloc<ObjEntry>(n) : nullptr;
        size_t idx = 0, max = 0;
        yyjson_val *k = nullptr, *val = nullptr;
        yyjson_obj_foreach(v, idx, max, k, val) {
            entries[idx].key = a.copy_str(yyjson_get_str(k), static_cast<uint32_t>(yyjson_get_len(k)));
            entries[idx].val = value_from_yyjson(a, val);
        }
        return make_object(a, entries, n);
    }
    return make_null(a);
}

const Value *parse_json_value(Arena &a, const char *text, size_t len) {
    yyjson_doc *doc = yyjson_read(text, len, YYJSON_READ_NOFLAG);
    if (!doc) return nullptr;
    const Value *v = value_from_yyjson(a, yyjson_doc_get_root(doc));
    yyjson_doc_free(doc);
    return v;
}

int value_compare(const Value *a, const Value *b) {
    if (a == b) return 0;
    if (!a) return -1;
    if (!b) return 1;
    if (a->kind != b->kind) {
        return static_cast<int>(a->kind) < static_cast<int>(b->kind) ? -1 : 1;
    }
    switch (a->kind) {
        case ValKind::Undefined:
        case ValKind::Null:
            return 0;
        case ValKind::Bool:
            return (a->bool_val == b->bool_val) ? 0 : (a->bool_val ? 1 : -1);
        case ValKind::Number:
            if (a->num_val < b->num_val) return -1;
            if (a->num_val > b->num_val) return 1;
            return 0;
        case ValKind::String:
            return a->str_val.compare(b->str_val);
        case ValKind::Array:
        case ValKind::Set: {
            uint32_t m = a->elems.len < b->elems.len ? a->elems.len : b->elems.len;
            for (uint32_t i = 0; i < m; ++i) {
                int c = value_compare(a->elems[i], b->elems[i]);
                if (c != 0) return c;
            }
            if (a->elems.len < b->elems.len) return -1;
            if (a->elems.len > b->elems.len) return 1;
            return 0;
        }
        case ValKind::Object: {
            uint32_t m = a->entries.len < b->entries.len ? a->entries.len : b->entries.len;
            for (uint32_t i = 0; i < m; ++i) {
                int kc = a->entries[i].key.compare(b->entries[i].key);
                if (kc != 0) return kc;
                int vc = value_compare(a->entries[i].val, b->entries[i].val);
                if (vc != 0) return vc;
            }
            if (a->entries.len < b->entries.len) return -1;
            if (a->entries.len > b->entries.len) return 1;
            return 0;
        }
    }
    return 0;
}

bool value_equal(const Value *a, const Value *b) {
    if (a == b) return true;
    if (!a || !b) return false;
    if (a->hash64 != b->hash64) return false;
    return value_compare(a, b) == 0;
}

} // namespace rego
