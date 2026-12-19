#ifndef GLORP_FB_TYPES_H
#define GLORP_FB_TYPES_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

typedef uint32_t fb_uoffset_t;
typedef int32_t  fb_soffset_t;
typedef uint16_t fb_voffset_t;

#define FB_FILE_IDENT_LEN 4u
#define FB_VTABLE_HEADER_SIZE 4u /* vtable_size (u16) + table_size (u16) */

static inline uint16_t fb_read_u16(const uint8_t *p) {
    uint16_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline int16_t fb_read_i16(const uint8_t *p) {
    int16_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline uint32_t fb_read_u32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline int32_t fb_read_i32(const uint8_t *p) {
    int32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline uint64_t fb_read_u64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline int64_t fb_read_i64(const uint8_t *p) {
    int64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline float fb_read_f32(const uint8_t *p) {
    float v;
    memcpy(&v, p, sizeof(v));
    return v;
}
static inline double fb_read_f64(const uint8_t *p) {
    double v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline void fb_write_u16(uint8_t *p, uint16_t v) { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_i16(uint8_t *p, int16_t v)  { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_u32(uint8_t *p, uint32_t v) { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_i32(uint8_t *p, int32_t v)  { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_u64(uint8_t *p, uint64_t v) { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_i64(uint8_t *p, int64_t v)  { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_f32(uint8_t *p, float v)    { memcpy(p, &v, sizeof(v)); }
static inline void fb_write_f64(uint8_t *p, double v)   { memcpy(p, &v, sizeof(v)); }

/* Field kinds for schema-driven verification */
typedef enum FbFieldKind {
    FB_FIELD_SCALAR = 0,
    FB_FIELD_STRUCT = 1,
    FB_FIELD_STRING = 2,
    FB_FIELD_VEC_SCALAR = 3,
    FB_FIELD_VEC_STRING = 4,
    FB_FIELD_VEC_TABLE = 5,
    FB_FIELD_TABLE = 6,
    FB_FIELD_UNION_TYPE = 7,
    FB_FIELD_UNION_VAL = 8,
    FB_FIELD_KIND_COUNT = 9
} FbFieldKind;

typedef struct FbTableSchema FbTableSchema;

typedef struct FbUnionSchema {
    uint8_t max_type;
    const FbTableSchema *const *variants; /* indexed by union type [1..max_type] */
} FbUnionSchema;

typedef struct FbFieldSpec {
    uint16_t vtable_slot;     /* 0-based field index -> byte offset = 4 + 2*slot */
    uint8_t  kind;            /* FbFieldKind */
    uint8_t  align;           /* element/field alignment (1, 2, 4, 8) */
    uint16_t elem_size;       /* scalar/struct byte size or vector element size */
    uint16_t aux_slot;        /* for UNION_VAL: vtable_slot of companion UNION_TYPE */
    const FbTableSchema *sub_schema;
    const FbUnionSchema *union_schema;
} FbFieldSpec;

struct FbTableSchema {
    const char *name;
    const FbFieldSpec *fields;
    uint16_t field_count;
};

#endif /* GLORP_FB_TYPES_H */
