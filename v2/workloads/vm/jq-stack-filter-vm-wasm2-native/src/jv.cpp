#include "jv.hpp"
#include "glorp_shim.h"
#include "yyjson.h"
#include <string.h>

namespace jqvm {

static void* yy_malloc(void*, size_t size) { return glorp_malloc(size); }
static void* yy_realloc(void*, void* ptr, size_t, size_t size) { return glorp_realloc(ptr, size); }
static void yy_free(void*, void* ptr) { glorp_free(ptr); }

static char* dup_str(const char* s, uint32_t len) {
    char* p = static_cast<char*>(glorp_malloc(len + 1u));
    if (len > 0u) memcpy(p, s, len);
    p[len] = '\0';
    return p;
}

Jv jv_null() { Jv v; v.kind = JV_NULL; v.i = 0; return v; }
Jv jv_bool(bool b) { Jv v; v.kind = JV_BOOL; v.b = b; return v; }
Jv jv_int(int64_t i) { Jv v; v.kind = JV_INT; v.i = i; return v; }
Jv jv_num(double d) { Jv v; v.kind = JV_NUM; v.d = d; return v; }

Jv jv_str(const char* s, uint32_t len) {
    Jv v;
    v.kind = JV_STR;
    v.s.len = len;
    v.s.data = dup_str(s, len);
    return v;
}

Jv jv_str_c(const char* s) {
    return jv_str(s, static_cast<uint32_t>(strlen(s)));
}

Jv jv_arr_new(uint32_t cap) {
    Jv v;
    v.kind = JV_ARR;
    v.arr = static_cast<JvArr*>(glorp_malloc(sizeof(JvArr)));
    v.arr->len = 0;
    v.arr->cap = cap > 0u ? cap : 4u;
    v.arr->elems = static_cast<Jv*>(glorp_malloc(v.arr->cap * sizeof(Jv)));
    return v;
}

void jv_arr_push(Jv& arr, Jv elem) {
    if (arr.kind != JV_ARR) return;
    if (arr.arr->len >= arr.arr->cap) {
        uint32_t nc = arr.arr->cap * 2u;
        arr.arr->elems = static_cast<Jv*>(glorp_realloc(arr.arr->elems, nc * sizeof(Jv)));
        arr.arr->cap = nc;
    }
    arr.arr->elems[arr.arr->len++] = elem;
}

Jv jv_obj_new(uint32_t cap) {
    Jv v;
    v.kind = JV_OBJ;
    v.obj = static_cast<JvObj*>(glorp_malloc(sizeof(JvObj)));
    v.obj->len = 0;
    v.obj->cap = cap > 0u ? cap : 4u;
    v.obj->pairs = static_cast<JvPair*>(glorp_malloc(v.obj->cap * sizeof(JvPair)));
    return v;
}

void jv_obj_set(Jv& obj, const char* key, uint32_t klen, Jv val) {
    if (obj.kind != JV_OBJ) return;
    for (uint32_t i = 0; i < obj.obj->len; ++i) {
        if (obj.obj->pairs[i].key.len == klen &&
            (klen == 0u || memcmp(obj.obj->pairs[i].key.data, key, klen) == 0)) {
            *(obj.obj->pairs[i].val) = val;
            return;
        }
    }
    if (obj.obj->len >= obj.obj->cap) {
        uint32_t nc = obj.obj->cap * 2u;
        obj.obj->pairs = static_cast<JvPair*>(glorp_realloc(obj.obj->pairs, nc * sizeof(JvPair)));
        obj.obj->cap = nc;
    }
    JvPair& p = obj.obj->pairs[obj.obj->len++];
    p.key.len = klen;
    p.key.data = dup_str(key, klen);
    p.val = static_cast<Jv*>(glorp_malloc(sizeof(Jv)));
    *(p.val) = val;
}

Jv jv_clone(const Jv& v) {
    if (v.kind == JV_ARR) {
        Jv out = jv_arr_new(v.arr->len);
        for (uint32_t i = 0; i < v.arr->len; ++i) {
            jv_arr_push(out, jv_clone(v.arr->elems[i]));
        }
        return out;
    }
    if (v.kind == JV_OBJ) {
        Jv out = jv_obj_new(v.obj->len);
        for (uint32_t i = 0; i < v.obj->len; ++i) {
            jv_obj_set(out, v.obj->pairs[i].key.data, v.obj->pairs[i].key.len, jv_clone(*(v.obj->pairs[i].val)));
        }
        return out;
    }
    return v;
}

Jv jv_from_yyjson(yyjson_val* val) {
    if (!val) return jv_null();
    if (yyjson_is_null(val)) return jv_null();
    if (yyjson_is_bool(val)) return jv_bool(yyjson_get_bool(val));
    if (yyjson_is_sint(val)) return jv_int(yyjson_get_sint(val));
    if (yyjson_is_uint(val)) return jv_int(static_cast<int64_t>(yyjson_get_uint(val)));
    if (yyjson_is_real(val)) return jv_num(yyjson_get_real(val));
    if (yyjson_is_str(val)) return jv_str(yyjson_get_str(val), static_cast<uint32_t>(yyjson_get_len(val)));
    if (yyjson_is_arr(val)) {
        Jv arr = jv_arr_new(static_cast<uint32_t>(yyjson_arr_size(val)));
        yyjson_val* el;
        yyjson_arr_iter iter;
        yyjson_arr_iter_init(val, &iter);
        while ((el = yyjson_arr_iter_next(&iter)) != nullptr) {
            jv_arr_push(arr, jv_from_yyjson(el));
        }
        return arr;
    }
    if (yyjson_is_obj(val)) {
        Jv obj = jv_obj_new(static_cast<uint32_t>(yyjson_obj_size(val)));
        yyjson_val* k;
        yyjson_val* v;
        yyjson_obj_iter iter;
        yyjson_obj_iter_init(val, &iter);
        while ((k = yyjson_obj_iter_next(&iter)) != nullptr) {
            v = yyjson_obj_iter_get_val(k);
            jv_obj_set(obj, yyjson_get_str(k), static_cast<uint32_t>(yyjson_get_len(k)), jv_from_yyjson(v));
        }
        return obj;
    }
    return jv_null();
}

Jv parse_json_str(const char* json, size_t len) {
    yyjson_alc alc{yy_malloc, yy_realloc, yy_free, nullptr};
    yyjson_doc* doc = yyjson_read_opts(const_cast<char*>(json), len, 0, &alc, nullptr);
    if (!doc) return jv_null();
    Jv root = jv_from_yyjson(yyjson_doc_get_root(doc));
    yyjson_doc_free(doc);
    return root;
}

bool jv_truthy(const Jv& v) {
    if (v.kind == JV_NULL) return false;
    if (v.kind == JV_BOOL) return v.b;
    return true;
}

static int kind_rank(JvKind k) {
    switch (k) {
        case JV_NULL: return 0;
        case JV_BOOL: return 1;
        case JV_INT:
        case JV_NUM:  return 2;
        case JV_STR:  return 3;
        case JV_ARR:  return 4;
        case JV_OBJ:  return 5;
    }
    return 0;
}

static double to_double(const Jv& v) {
    return (v.kind == JV_INT) ? static_cast<double>(v.i) : v.d;
}

int jv_cmp(const Jv& a, const Jv& b) {
    int ra = kind_rank(a.kind);
    int rb = kind_rank(b.kind);
    if (ra != rb) return ra < rb ? -1 : 1;
    if (ra == 0) return 0;
    if (ra == 1) return (a.b == b.b) ? 0 : (a.b ? 1 : -1);
    if (ra == 2) {
        if (a.kind == JV_INT && b.kind == JV_INT) {
            return (a.i < b.i) ? -1 : ((a.i > b.i) ? 1 : 0);
        }
        double da = to_double(a);
        double db = to_double(b);
        return (da < db) ? -1 : ((da > db) ? 1 : 0);
    }
    if (ra == 3) {
        uint32_t ml = a.s.len < b.s.len ? a.s.len : b.s.len;
        int c = (ml > 0u) ? memcmp(a.s.data, b.s.data, ml) : 0;
        if (c != 0) return c < 0 ? -1 : 1;
        return (a.s.len < b.s.len) ? -1 : ((a.s.len > b.s.len) ? 1 : 0);
    }
    if (ra == 4) {
        uint32_t ml = a.arr->len < b.arr->len ? a.arr->len : b.arr->len;
        for (uint32_t i = 0; i < ml; ++i) {
            int c = jv_cmp(a.arr->elems[i], b.arr->elems[i]);
            if (c != 0) return c;
        }
        return (a.arr->len < b.arr->len) ? -1 : ((a.arr->len > b.arr->len) ? 1 : 0);
    }
    if (a.obj->len != b.obj->len) return a.obj->len < b.obj->len ? -1 : 1;
    for (uint32_t i = 0; i < a.obj->len; ++i) {
        bool found = false;
        Jv bv = jv_get_key(b, a.obj->pairs[i].key.data, a.obj->pairs[i].key.len, found);
        if (!found) return -1;
        int c = jv_cmp(*(a.obj->pairs[i].val), bv);
        if (c != 0) return c;
    }
    return 0;
}

bool jv_eq(const Jv& a, const Jv& b) {
    return jv_cmp(a, b) == 0;
}

Jv jv_get_key(const Jv& obj, const char* key, uint32_t klen, bool& found) {
    if (obj.kind == JV_NULL) {
        found = true;
        return jv_null();
    }
    if (obj.kind != JV_OBJ) {
        found = false;
        return jv_null();
    }
    for (uint32_t i = 0; i < obj.obj->len; ++i) {
        if (obj.obj->pairs[i].key.len == klen &&
            (klen == 0u || memcmp(obj.obj->pairs[i].key.data, key, klen) == 0)) {
            found = true;
            return *(obj.obj->pairs[i].val);
        }
    }
    found = true;
    return jv_null();
}

Jv jv_get_idx(const Jv& arr, int64_t idx, bool& found) {
    if (arr.kind == JV_NULL) {
        found = true;
        return jv_null();
    }
    if (arr.kind != JV_ARR) {
        found = false;
        return jv_null();
    }
    int64_t len = static_cast<int64_t>(arr.arr->len);
    if (idx < 0) idx += len;
    if (idx < 0 || idx >= len) {
        found = true;
        return jv_null();
    }
    found = true;
    return arr.arr->elems[idx];
}

int64_t jv_length(const Jv& v) {
    switch (v.kind) {
        case JV_NULL: return 0;
        case JV_STR:  return static_cast<int64_t>(v.s.len);
        case JV_ARR:  return static_cast<int64_t>(v.arr->len);
        case JV_OBJ:  return static_cast<int64_t>(v.obj->len);
        case JV_INT:  return v.i < 0 ? -v.i : v.i;
        default:      return 0;
    }
}

Jv jv_keys(const Jv& v) {
    if (v.kind == JV_OBJ) {
        Jv arr = jv_arr_new(v.obj->len);
        for (uint32_t i = 0; i < v.obj->len; ++i) {
            jv_arr_push(arr, jv_str(v.obj->pairs[i].key.data, v.obj->pairs[i].key.len));
        }
        return arr;
    }
    if (v.kind == JV_ARR) {
        Jv arr = jv_arr_new(v.arr->len);
        for (uint32_t i = 0; i < v.arr->len; ++i) {
            jv_arr_push(arr, jv_int(static_cast<int64_t>(i)));
        }
        return arr;
    }
    return jv_arr_new(0);
}

bool jv_has(const Jv& v, const Jv& key) {
    if (v.kind == JV_OBJ && key.kind == JV_STR) {
        for (uint32_t i = 0; i < v.obj->len; ++i) {
            if (v.obj->pairs[i].key.len == key.s.len &&
                memcmp(v.obj->pairs[i].key.data, key.s.data, key.s.len) == 0) {
                return true;
            }
        }
        return false;
    }
    if (v.kind == JV_ARR && key.kind == JV_INT) {
        return key.i >= 0 && static_cast<uint64_t>(key.i) < v.arr->len;
    }
    return false;
}

Jv jv_add(const Jv& a, const Jv& b, bool& ok) {
    ok = true;
    if (a.kind == JV_NULL) return b;
    if (b.kind == JV_NULL) return a;
    if (a.kind == JV_INT && b.kind == JV_INT) return jv_int(a.i + b.i);
    if ((a.kind == JV_INT || a.kind == JV_NUM) && (b.kind == JV_INT || b.kind == JV_NUM)) {
        return jv_num(to_double(a) + to_double(b));
    }
    if (a.kind == JV_STR && b.kind == JV_STR) {
        uint32_t nl = a.s.len + b.s.len;
        char* buf = static_cast<char*>(glorp_malloc(nl + 1u));
        if (a.s.len > 0u) memcpy(buf, a.s.data, a.s.len);
        if (b.s.len > 0u) memcpy(buf + a.s.len, b.s.data, b.s.len);
        buf[nl] = '\0';
        Jv r; r.kind = JV_STR; r.s = {nl, buf}; return r;
    }
    if (a.kind == JV_ARR && b.kind == JV_ARR) {
        Jv out = jv_arr_new(a.arr->len + b.arr->len);
        for (uint32_t i = 0; i < a.arr->len; ++i) jv_arr_push(out, a.arr->elems[i]);
        for (uint32_t i = 0; i < b.arr->len; ++i) jv_arr_push(out, b.arr->elems[i]);
        return out;
    }
    if (a.kind == JV_OBJ && b.kind == JV_OBJ) {
        Jv out = jv_clone(a);
        for (uint32_t i = 0; i < b.obj->len; ++i) {
            jv_obj_set(out, b.obj->pairs[i].key.data, b.obj->pairs[i].key.len, *(b.obj->pairs[i].val));
        }
        return out;
    }
    ok = false;
    return jv_null();
}

Jv jv_sub(const Jv& a, const Jv& b, bool& ok) {
    ok = true;
    if (a.kind == JV_INT && b.kind == JV_INT) return jv_int(a.i - b.i);
    if ((a.kind == JV_INT || a.kind == JV_NUM) && (b.kind == JV_INT || b.kind == JV_NUM)) {
        return jv_num(to_double(a) - to_double(b));
    }
    ok = false;
    return jv_null();
}

Jv jv_mul(const Jv& a, const Jv& b, bool& ok) {
    ok = true;
    if (a.kind == JV_INT && b.kind == JV_INT) return jv_int(a.i * b.i);
    if ((a.kind == JV_INT || a.kind == JV_NUM) && (b.kind == JV_INT || b.kind == JV_NUM)) {
        return jv_num(to_double(a) * to_double(b));
    }
    ok = false;
    return jv_null();
}

Jv jv_div(const Jv& a, const Jv& b, bool& ok) {
    ok = true;
    if (a.kind == JV_INT && b.kind == JV_INT) {
        if (b.i == 0) { ok = false; return jv_null(); }
        if (a.i % b.i == 0) return jv_int(a.i / b.i);
        return jv_num(static_cast<double>(a.i) / static_cast<double>(b.i));
    }
    if ((a.kind == JV_INT || a.kind == JV_NUM) && (b.kind == JV_INT || b.kind == JV_NUM)) {
        double db = to_double(b);
        if (db == 0.0) { ok = false; return jv_null(); }
        return jv_num(to_double(a) / db);
    }
    ok = false;
    return jv_null();
}

uint64_t jv_hash(const Jv& v, uint64_t seed) {
    auto mix = [&](uint64_t x) {
        seed ^= x;
        seed *= 1099511628211ULL;
    };
    mix(static_cast<uint64_t>(v.kind));
    switch (v.kind) {
        case JV_NULL: mix(0x11ULL); break;
        case JV_BOOL: mix(v.b ? 1ULL : 0ULL); break;
        case JV_INT:  mix(static_cast<uint64_t>(v.i)); break;
        case JV_NUM: {
            uint64_t bits = 0;
            memcpy(&bits, &v.d, sizeof(bits));
            mix(bits);
            break;
        }
        case JV_STR:
            mix(v.s.len);
            for (uint32_t i = 0; i < v.s.len; ++i) mix(static_cast<uint8_t>(v.s.data[i]));
            break;
        case JV_ARR:
            mix(v.arr->len);
            for (uint32_t i = 0; i < v.arr->len; ++i) seed = jv_hash(v.arr->elems[i], seed);
            break;
        case JV_OBJ:
            mix(v.obj->len);
            for (uint32_t i = 0; i < v.obj->len; ++i) {
                for (uint32_t j = 0; j < v.obj->pairs[i].key.len; ++j) {
                    mix(static_cast<uint8_t>(v.obj->pairs[i].key.data[j]));
                }
                seed = jv_hash(*(v.obj->pairs[i].val), seed);
            }
            break;
    }
    return seed;
}

} // namespace jqvm
