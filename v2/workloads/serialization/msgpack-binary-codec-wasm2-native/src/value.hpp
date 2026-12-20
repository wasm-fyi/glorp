#ifndef VALUE_HPP
#define VALUE_HPP

#include <stddef.h>
#include <stdint.h>

namespace mp {

enum class Kind : uint8_t {
    Nil = 0,
    Bool,
    Int,
    Uint,
    Float32,
    Float64,
    Str,
    Bin,
    Array,
    Map,
    Ext,
    Timestamp,
};

struct Value;

struct MapEntry {
    Value *key;
    Value *val;
};

struct Value {
    Kind kind;
    union {
        bool b;
        int64_t i64;
        uint64_t u64;
        float f32;
        double f64;
        struct {
            const uint8_t *ptr;
            uint32_t len;
        } bytes;
        struct {
            Value **items;
            uint32_t count;
            uint32_t cap;
        } arr;
        struct {
            MapEntry *entries;
            uint32_t count;
            uint32_t cap;
        } map;
        struct {
            int8_t exttype;
            const uint8_t *ptr;
            uint32_t len;
        } ext;
        struct {
            int64_t seconds;
            uint32_t nanoseconds;
        } ts;
    } u;
};

Value *make_nil();
Value *make_bool(bool b);
Value *make_int(int64_t v);
Value *make_uint(uint64_t v);
Value *make_f32(float f);
Value *make_f64(double d);
Value *make_str(const char *s);
Value *make_str_n(const char *s, uint32_t len);
Value *make_bin(const uint8_t *data, uint32_t len);
Value *make_array();
Value *make_map();
Value *make_ext(int8_t exttype, const uint8_t *data, uint32_t len);
Value *make_timestamp(int64_t seconds, uint32_t nanoseconds);

bool array_push(Value *arr, Value *elem);
bool map_put(Value *map, Value *key, Value *val);

bool values_equal(const Value *a, const Value *b);
uint64_t hash_value(uint64_t h, const Value *v);

} // namespace mp

#endif
