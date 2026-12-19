#pragma once
#include <stddef.h>
#include <stdint.h>

enum BitWidth : uint8_t {
    WIDTH_8  = 0,
    WIDTH_16 = 1,
    WIDTH_32 = 2,
    WIDTH_64 = 3,
};

enum FlexType : uint8_t {
    FBT_NULL         = 0,
    FBT_INT          = 1,
    FBT_UINT         = 2,
    FBT_FLOAT        = 3,
    FBT_KEY          = 4,
    FBT_STRING       = 5,
    FBT_INDIRECT_INT = 6,
    FBT_INDIRECT_UINT= 7,
    FBT_INDIRECT_FLOAT=8,
    FBT_MAP          = 9,
    FBT_VECTOR       = 10,
    FBT_VECTOR_INT   = 11,
    FBT_VECTOR_UINT  = 12,
    FBT_VECTOR_FLOAT = 13,
    FBT_VECTOR_KEY   = 14,
    FBT_BLOB         = 25,
    FBT_BOOL         = 26,
};

inline uint8_t pack_type(FlexType t, BitWidth bw) {
    return (uint8_t)(((uint8_t)t << 2) | (uint8_t)bw);
}

inline BitWidth width_to_bw(uint32_t byte_width) {
    if (byte_width <= 1) return WIDTH_8;
    if (byte_width <= 2) return WIDTH_16;
    if (byte_width <= 4) return WIDTH_32;
    return WIDTH_64;
}

inline uint32_t bw_bytes(BitWidth bw) {
    return 1u << (uint32_t)bw;
}

inline bool is_typed_vector(FlexType t) {
    return t >= FBT_VECTOR_INT && t <= FBT_VECTOR_KEY;
}

inline FlexType typed_vector_elem_type(FlexType t) {
    switch (t) {
        case FBT_VECTOR_INT: return FBT_INT;
        case FBT_VECTOR_UINT: return FBT_UINT;
        case FBT_VECTOR_FLOAT: return FBT_FLOAT;
        case FBT_VECTOR_KEY: return FBT_KEY;
        default: return FBT_NULL;
    }
}

struct FlexValue {
    FlexType type;
    BitWidth min_width;
    union {
        int64_t  i;
        uint64_t u;
        double   d;
    } val;
    uint32_t key_offset; /* for map pairs */
};

class FlexBuilder {
public:
    uint8_t *buf;
    uint32_t size;
    uint32_t cap;

    struct KeyEntry {
        uint32_t hash;
        uint32_t offset;
        uint32_t len;
        bool     used;
    };
    KeyEntry *key_table;
    uint32_t key_mask;
    uint32_t dedup_hits;

    struct StackItem {
        FlexValue v;
        uint32_t key_off;
    };
    StackItem *stack;
    uint32_t stack_len;
    uint32_t stack_cap;

    void init(uint32_t initial_cap = 65536);
    void reset();

    uint32_t start_vector();
    uint32_t start_map();

    void put_null(uint32_t key_off = 0);
    void put_bool(bool b, uint32_t key_off = 0);
    void put_int(int64_t v, uint32_t key_off = 0);
    void put_uint(uint64_t v, uint32_t key_off = 0);
    void put_double(double d, uint32_t key_off = 0);
    uint32_t intern_key(const char *k, uint32_t len);
    void put_string(const char *s, uint32_t len, uint32_t key_off = 0);

    void end_vector(uint32_t start_idx, uint32_t key_off = 0);
    void end_map(uint32_t start_idx, uint32_t key_off = 0);
    void finish();

private:
    void ensure_buf(uint32_t extra);
    void ensure_stack(uint32_t extra);
    void align_to(uint32_t align);
    void write_bytes(const void *src, uint32_t len);
    void write_u64_width(uint64_t v, uint32_t width);
    void write_i64_width(int64_t v, uint32_t width);
    void write_double_width(double d, uint32_t width);
    void write_any(const StackItem &item, uint32_t byte_width);
    BitWidth elem_width(const FlexValue &v, uint32_t elem_pos) const;
    FlexValue create_vector_core(uint32_t start_idx, uint32_t count, bool typed, bool fixed, const FlexValue *keys_vec);
};

class FlexRef {
public:
    const uint8_t *data;
    uint32_t parent_width;
    uint32_t byte_width;
    FlexType type;

    static FlexRef from_buffer(const uint8_t *buf, uint32_t len);

    bool is_null() const { return type == FBT_NULL; }
    bool is_bool() const { return type == FBT_BOOL; }
    bool is_int()  const { return type == FBT_INT || type == FBT_INDIRECT_INT; }
    bool is_uint() const { return type == FBT_UINT || type == FBT_INDIRECT_UINT; }
    bool is_float()const { return type == FBT_FLOAT || type == FBT_INDIRECT_FLOAT; }
    bool is_str()  const { return type == FBT_STRING || type == FBT_KEY; }
    bool is_vec()  const { return type == FBT_VECTOR || is_typed_vector(type); }
    bool is_map()  const { return type == FBT_MAP; }

    bool as_bool() const;
    int64_t as_int64() const;
    uint64_t as_uint64() const;
    double as_double() const;
    const char *as_str(uint32_t *out_len) const;

    uint32_t vec_len() const;
    FlexRef vec_get(uint32_t idx) const;

    uint32_t map_len() const;
    FlexRef map_get(const char *key, uint32_t key_len) const;
    FlexRef map_keys() const;
    FlexRef map_values() const;

private:
    const uint8_t *indirect() const;
};
