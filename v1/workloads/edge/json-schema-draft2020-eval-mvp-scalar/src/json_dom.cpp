#include "json_dom.hpp"
#include <math.h>
#include "xxhash.h"

namespace js2020 {

namespace {

inline double normalize_zero(double d) {
    return d == 0.0 ? 0.0 : d;
}

uint64_t hash_double_canonical(double d) {
    d = normalize_zero(d);
    if (isfinite(d) && floor(d) == d && d >= -9007199254740992.0 && d <= 9007199254740992.0) {
        int64_t iv = static_cast<int64_t>(d);
        uint8_t buf[9];
        buf[0] = 0x11;
        memcpy(buf + 1, &iv, 8);
        return XXH64(buf, sizeof(buf), 0x9E3779B97F4A7C15ULL);
    }
    uint8_t buf[9];
    buf[0] = 0x12;
    memcpy(buf + 1, &d, 8);
    return XXH64(buf, sizeof(buf), 0x9E3779B97F4A7C15ULL);
}

void sort_members(JsonMember *arr, uint32_t n) {
    // Insertion / shell sort (no stdlib qsort recursion issues, fast for JSON objects)
    uint32_t gap = 1;
    while (gap < n / 3) gap = gap * 3 + 1;
    while (gap >= 1) {
        for (uint32_t i = gap; i < n; ++i) {
            JsonMember tmp = arr[i];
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

JsonVal *convert_val(Arena &arena, yyjson_val *v) {
    JsonVal *out = arena.alloc<JsonVal>(1);
    if (!v || yyjson_is_null(v)) {
        out->kind = JsonKind::Null;
        uint8_t tag = 0x01;
        out->canonical_hash = XXH64(&tag, 1, 0x1111ULL);
        return out;
    }
    if (yyjson_is_bool(v)) {
        out->kind = JsonKind::Bool;
        out->bool_val = yyjson_get_bool(v);
        uint8_t tag = out->bool_val ? 0x03 : 0x02;
        out->canonical_hash = XXH64(&tag, 1, 0x1111ULL);
        return out;
    }
    if (yyjson_is_sint(v)) {
        out->kind = JsonKind::Int;
        out->int_val = yyjson_get_sint(v);
        out->real_val = static_cast<double>(out->int_val);
        out->canonical_hash = hash_double_canonical(out->real_val);
        return out;
    }
    if (yyjson_is_uint(v)) {
        uint64_t uv = yyjson_get_uint(v);
        if (uv <= 9223372036854775807ULL) {
            out->kind = JsonKind::Int;
            out->int_val = static_cast<int64_t>(uv);
            out->real_val = static_cast<double>(uv);
        } else {
            out->kind = JsonKind::Real;
            out->real_val = static_cast<double>(uv);
        }
        out->canonical_hash = hash_double_canonical(out->real_val);
        return out;
    }
    if (yyjson_is_real(v)) {
        out->kind = JsonKind::Real;
        out->real_val = yyjson_get_real(v);
        out->canonical_hash = hash_double_canonical(out->real_val);
        return out;
    }
    if (yyjson_is_str(v)) {
        out->kind = JsonKind::String;
        out->str_val = arena.copy_str(yyjson_get_str(v), static_cast<uint32_t>(yyjson_get_len(v)));
        uint64_t h = XXH64(out->str_val.data, out->str_val.len, 0x535452494E47ULL);
        out->canonical_hash = h ^ 0xA5A5A5A5A5A5A5A5ULL;
        return out;
    }
    if (yyjson_is_arr(v)) {
        out->kind = JsonKind::Array;
        uint32_t n = static_cast<uint32_t>(yyjson_arr_size(v));
        if (n > 0) {
            const JsonVal **items = arena.alloc<const JsonVal *>(n);
            uint64_t *hashes = arena.alloc<uint64_t>(n + 1);
            hashes[0] = 0x4152524159000000ULL ^ n;
            size_t idx = 0, max = 0;
            yyjson_val *elem = nullptr;
            yyjson_arr_foreach(v, idx, max, elem) {
                JsonVal *cv = convert_val(arena, elem);
                items[idx] = cv;
                hashes[idx + 1] = cv->canonical_hash;
            }
            out->elems = Slice<const JsonVal *>{items, n};
            out->canonical_hash = XXH64(hashes, sizeof(uint64_t) * (n + 1), 0x415252ULL);
        } else {
            uint64_t tag = 0x4152524159000000ULL;
            out->canonical_hash = XXH64(&tag, sizeof(tag), 0x415252ULL);
        }
        return out;
    }
    if (yyjson_is_obj(v)) {
        out->kind = JsonKind::Object;
        uint32_t n = static_cast<uint32_t>(yyjson_obj_size(v));
        if (n > 0) {
            JsonMember *mems = arena.alloc<JsonMember>(n);
            size_t idx = 0, max = 0;
            yyjson_val *key = nullptr, *val = nullptr;
            yyjson_obj_foreach(v, idx, max, key, val) {
                mems[idx].key = arena.copy_str(yyjson_get_str(key), static_cast<uint32_t>(yyjson_get_len(key)));
                mems[idx].val = convert_val(arena, val);
            }
            sort_members(mems, n);
            out->members = Slice<JsonMember>{mems, n};
            uint64_t *pairs = arena.alloc<uint64_t>(n * 2 + 1);
            pairs[0] = 0x4F424A4543540000ULL ^ n;
            for (uint32_t i = 0; i < n; ++i) {
                pairs[1 + i * 2] = XXH64(mems[i].key.data, mems[i].key.len, 0x4B4559ULL);
                pairs[2 + i * 2] = mems[i].val->canonical_hash;
            }
            out->canonical_hash = XXH64(pairs, sizeof(uint64_t) * (n * 2 + 1), 0x4F424AULL);
        } else {
            uint64_t tag = 0x4F424A4543540000ULL;
            out->canonical_hash = XXH64(&tag, sizeof(tag), 0x4F424AULL);
        }
        return out;
    }
    return out;
}

} // namespace

bool JsonVal::is_integer_value() const {
    if (kind == JsonKind::Int) return true;
    if (kind == JsonKind::Real) {
        return isfinite(real_val) && floor(real_val) == real_val;
    }
    return false;
}

const JsonVal *JsonVal::find_key(StrView k) const {
    if (kind != JsonKind::Object || members.len == 0) return nullptr;
    uint32_t lo = 0;
    uint32_t hi = members.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int cmp = members[mid].key.compare(k);
        if (cmp == 0) return members[mid].val;
        if (cmp < 0) lo = mid + 1;
        else hi = mid;
    }
    return nullptr;
}

const JsonVal *build_json_dom(Arena &arena, yyjson_val *root) {
    return convert_val(arena, root);
}

const JsonVal *parse_json_dom(Arena &arena, const char *text, size_t len) {
    yyjson_doc *doc = yyjson_read(text, len, YYJSON_READ_NOFLAG);
    if (!doc) return nullptr;
    const JsonVal *res = build_json_dom(arena, yyjson_doc_get_root(doc));
    yyjson_doc_free(doc);
    return res;
}

bool json_deep_equal(const JsonVal *a, const JsonVal *b) {
    if (a == b) return true;
    if (!a || !b) return false;
    if (a->canonical_hash != b->canonical_hash) return false;
    if (a->is_number() && b->is_number()) {
        if (a->kind == JsonKind::Int && b->kind == JsonKind::Int) {
            return a->int_val == b->int_val;
        }
        return normalize_zero(a->as_double()) == normalize_zero(b->as_double());
    }
    if (a->kind != b->kind) return false;
    switch (a->kind) {
        case JsonKind::Null:
            return true;
        case JsonKind::Bool:
            return a->bool_val == b->bool_val;
        case JsonKind::String:
            return a->str_val.equals(b->str_val);
        case JsonKind::Array:
            if (a->elems.len != b->elems.len) return false;
            for (uint32_t i = 0; i < a->elems.len; ++i) {
                if (!json_deep_equal(a->elems[i], b->elems[i])) return false;
            }
            return true;
        case JsonKind::Object:
            if (a->members.len != b->members.len) return false;
            for (uint32_t i = 0; i < a->members.len; ++i) {
                if (!a->members[i].key.equals(b->members[i].key)) return false;
                if (!json_deep_equal(a->members[i].val, b->members[i].val)) return false;
            }
            return true;
        case JsonKind::Int:
        case JsonKind::Real:
            return true;
    }
    return false;
}

} // namespace js2020
