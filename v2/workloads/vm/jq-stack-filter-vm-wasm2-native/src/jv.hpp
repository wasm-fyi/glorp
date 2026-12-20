#pragma once
#include <stdint.h>
#include <stddef.h>

struct yyjson_val;

namespace jqvm {

enum JvKind : uint8_t {
    JV_NULL = 0,
    JV_BOOL = 1,
    JV_INT  = 2,
    JV_NUM  = 3,
    JV_STR  = 4,
    JV_ARR  = 5,
    JV_OBJ  = 6
};

struct Jv;

struct JvStr {
    uint32_t len;
    const char* data;
};

struct JvArr {
    uint32_t len;
    uint32_t cap;
    Jv* elems;
};

struct JvPair {
    JvStr key;
    Jv* val;
};

struct JvObj {
    uint32_t len;
    uint32_t cap;
    JvPair* pairs;
};

struct Jv {
    JvKind kind;
    union {
        bool b;
        int64_t i;
        double d;
        JvStr s;
        JvArr* arr;
        JvObj* obj;
    };
};

Jv jv_null();
Jv jv_bool(bool b);
Jv jv_int(int64_t i);
Jv jv_num(double d);
Jv jv_str(const char* s, uint32_t len);
Jv jv_str_c(const char* s);
Jv jv_arr_new(uint32_t cap = 4);
void jv_arr_push(Jv& arr, Jv elem);
Jv jv_obj_new(uint32_t cap = 4);
void jv_obj_set(Jv& obj, const char* key, uint32_t klen, Jv val);
Jv jv_clone(const Jv& v);

Jv jv_from_yyjson(yyjson_val* val);
Jv parse_json_str(const char* json, size_t len);

bool jv_truthy(const Jv& v);
int jv_cmp(const Jv& a, const Jv& b);
bool jv_eq(const Jv& a, const Jv& b);

Jv jv_get_key(const Jv& obj, const char* key, uint32_t klen, bool& found);
Jv jv_get_idx(const Jv& arr, int64_t idx, bool& found);
int64_t jv_length(const Jv& v);
Jv jv_keys(const Jv& v);
bool jv_has(const Jv& v, const Jv& key);

Jv jv_add(const Jv& a, const Jv& b, bool& ok);
Jv jv_sub(const Jv& a, const Jv& b, bool& ok);
Jv jv_mul(const Jv& a, const Jv& b, bool& ok);
Jv jv_div(const Jv& a, const Jv& b, bool& ok);

uint64_t jv_hash(const Jv& v, uint64_t seed);

} // namespace jqvm
