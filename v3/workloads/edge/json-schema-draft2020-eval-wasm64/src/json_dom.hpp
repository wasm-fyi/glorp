#pragma once

#include "arena.hpp"
#include "yyjson.h"

namespace js2020 {

enum class JsonKind : uint8_t {
    Null = 0,
    Bool,
    Int,
    Real,
    String,
    Array,
    Object
};

struct JsonVal;

struct JsonMember {
    StrView key;
    const JsonVal *val;
};

struct JsonVal {
    JsonKind kind = JsonKind::Null;
    bool bool_val = false;
    int64_t int_val = 0;
    double real_val = 0.0;
    StrView str_val;
    Slice<const JsonVal *> elems;
    Slice<JsonMember> members; // sorted by key
    uint64_t canonical_hash = 0;

    bool is_null() const { return kind == JsonKind::Null; }
    bool is_bool() const { return kind == JsonKind::Bool; }
    bool is_number() const { return kind == JsonKind::Int || kind == JsonKind::Real; }
    bool is_integer_value() const;
    bool is_string() const { return kind == JsonKind::String; }
    bool is_array() const { return kind == JsonKind::Array; }
    bool is_object() const { return kind == JsonKind::Object; }

    double as_double() const {
        return kind == JsonKind::Int ? static_cast<double>(int_val) : real_val;
    }

    const JsonVal *find_key(StrView k) const;
    const JsonVal *find_key_cstr(const char *k) const {
        return find_key(StrView::from_cstr(k));
    }
};

const JsonVal *build_json_dom(Arena &arena, yyjson_val *root);
const JsonVal *parse_json_dom(Arena &arena, const char *text, size_t len);
bool json_deep_equal(const JsonVal *a, const JsonVal *b);

} // namespace js2020
