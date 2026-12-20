#ifndef TOML_V1_HPP
#define TOML_V1_HPP

#include <stddef.h>
#include <stdint.h>

namespace tomlv1 {

enum class ValueKind : uint8_t {
    V_NONE = 0,
    V_STRING,
    V_INT,
    V_FLOAT,
    V_BOOL,
    V_OFFSET_DT,
    V_LOCAL_DT,
    V_LOCAL_DATE,
    V_LOCAL_TIME,
    V_ARRAY,
    V_TABLE
};

enum class TableOrigin : uint8_t {
    EXPLICIT_HEADER = 0, // [a.b]
    IMPLICIT_PARENT = 1, // [a.b.c] created a.b
    DOTTED_KEY      = 2, // a.b = 1 created a
    INLINE_IMMUT    = 3, // a = { ... }
    AOT_ELEM        = 4  // [[a]] element
};

struct Rfc3339 {
    int16_t year;
    uint8_t month;
    uint8_t day;
    uint8_t hour;
    uint8_t minute;
    uint8_t second;
    uint32_t nanos;
    int16_t tz_offset_min; // 0 for Z, +/- minutes, or INT16_MIN for local
    bool has_date;
    bool has_time;
    bool has_tz;
};

struct KeyEntry {
    uint32_t name_off;
    uint32_t name_len;
    int32_t val_idx;
};

struct ValueNode {
    ValueKind kind;
    union {
        struct { uint32_t off; uint32_t len; } str;
        int64_t i64;
        double f64;
        bool b;
        Rfc3339 dt;
        struct { uint32_t start; uint32_t len; uint32_t cap; bool is_aot; } arr;
        struct { uint32_t start; uint32_t len; uint32_t cap; TableOrigin origin; bool dotted_locked; } tab;
    } u;
};

struct TomlDoc {
    static constexpr size_t MAX_VALUES = 4096;
    static constexpr size_t MAX_ENTRIES = 4096;
    static constexpr size_t MAX_ELEMS = 4096;
    static constexpr size_t STR_CAP = 131072;

    ValueNode *values;
    uint32_t val_count;

    KeyEntry *entries;
    uint32_t entry_count;

    int32_t *elems;
    uint32_t elem_count;

    char *strings;
    uint32_t str_len;

    int32_t root_idx;
};

TomlDoc *doc_create();
bool parse_toml_v1(const char *src, size_t len, TomlDoc *doc);
const ValueNode *table_lookup(const TomlDoc *doc, int32_t tab_idx, const char *key);
const char *get_str(const TomlDoc *doc, const ValueNode *v, uint32_t *out_len);
uint64_t hash_toml_doc(const TomlDoc *doc);

} // namespace tomlv1

#endif
