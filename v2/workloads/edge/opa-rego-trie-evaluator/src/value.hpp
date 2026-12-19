#pragma once

#include "arena.hpp"
#include "yyjson.h"

namespace rego {

enum class ValKind : uint8_t {
    Undefined = 0,
    Null,
    Bool,
    Number,
    String,
    Array,
    Object,
    Set
};

struct Value;

struct ObjEntry {
    StrView key;
    const Value *val;
};

struct Value {
    ValKind kind = ValKind::Undefined;
    bool bool_val = false;
    double num_val = 0.0;
    StrView str_val;
    Slice<const Value *> elems;    // Array or sorted unique Set
    Slice<ObjEntry> entries;       // Object sorted by key
    uint64_t hash64 = 0;

    bool is_truthy() const {
        return kind != ValKind::Undefined && !(kind == ValKind::Bool && !bool_val);
    }

    const Value *obj_get(StrView key) const;
    const Value *obj_get_cstr(const char *key) const { return obj_get(StrView::from_cstr(key)); }
    const Value *arr_get(int64_t idx) const;
    bool set_contains(const Value *v) const;
};

const Value *make_null(Arena &a);
const Value *make_bool(Arena &a, bool b);
const Value *make_number(Arena &a, double d);
const Value *make_string(Arena &a, StrView s);
const Value *make_array(Arena &a, Slice<const Value *> items);
const Value *make_object(Arena &a, ObjEntry *entries, uint32_t count);
const Value *make_set(Arena &a, const Value **items, uint32_t count);

const Value *value_from_yyjson(Arena &a, yyjson_val *v);
const Value *parse_json_value(Arena &a, const char *text, size_t len);

int value_compare(const Value *a, const Value *b);
bool value_equal(const Value *a, const Value *b);

} // namespace rego
