#ifndef GLORP_FB_BUILDER_H
#define GLORP_FB_BUILDER_H

#include "fb_types.h"

#define FB_MAX_TABLE_FIELDS 32u

typedef struct FbFieldLoc {
    fb_uoffset_t off;  /* distance from buffer end */
    fb_voffset_t slot; /* 0-based field slot */
} FbFieldLoc;

typedef struct FbVtableBucket {
    uint32_t hash;
    fb_uoffset_t vtable_off; /* distance from buffer end; 0 = empty */
} FbVtableBucket;

typedef struct FbBuilder {
    uint8_t *buf;
    size_t   cap;
    size_t   head;          /* current write cursor, grows downward toward 0 */
    size_t   min_align;

    /* Current in-progress table state */
    bool         nested;
    fb_uoffset_t table_start;
    FbFieldLoc   fields[FB_MAX_TABLE_FIELDS];
    uint16_t     field_count;
    uint16_t     max_slot;

    /* Vtable deduplication open-addressing hash table */
    FbVtableBucket *vt_buckets;
    size_t          vt_cap;
    size_t          vt_count;

    /* Telemetry counters */
    uint32_t vtables_written;
    uint32_t vtables_deduped;
    uint32_t bytes_saved;
    bool     finished;
} FbBuilder;

void fb_builder_init(FbBuilder *b, size_t initial_cap);
void fb_builder_reset(FbBuilder *b);

static inline fb_uoffset_t fb_builder_offset(const FbBuilder *b) {
    return (fb_uoffset_t)(b->cap - b->head);
}

static inline const uint8_t *fb_builder_data(const FbBuilder *b) {
    return b->buf + b->head;
}

static inline size_t fb_builder_size(const FbBuilder *b) {
    return b->cap - b->head;
}

void fb_prep(FbBuilder *b, size_t size, size_t additional_bytes);
void fb_push_bytes(FbBuilder *b, const void *src, size_t len);
void fb_push_u8(FbBuilder *b, uint8_t v);
void fb_push_u16(FbBuilder *b, uint16_t v);
void fb_push_i16(FbBuilder *b, int16_t v);
void fb_push_u32(FbBuilder *b, uint32_t v);
void fb_push_i32(FbBuilder *b, int32_t v);
void fb_push_u64(FbBuilder *b, uint64_t v);
void fb_push_i64(FbBuilder *b, int64_t v);
void fb_push_f32(FbBuilder *b, float v);
void fb_push_f64(FbBuilder *b, double v);
void fb_push_uoffset(FbBuilder *b, fb_uoffset_t off);

/* Strings & Vectors */
fb_uoffset_t fb_create_string(FbBuilder *b, const char *s, size_t len);
void         fb_start_vector(FbBuilder *b, size_t elem_size, size_t count, size_t align);
fb_uoffset_t fb_end_vector(FbBuilder *b, size_t count);
fb_uoffset_t fb_create_u32_vector(FbBuilder *b, const uint32_t *vals, size_t count);
fb_uoffset_t fb_create_f32_vector(FbBuilder *b, const float *vals, size_t count);
fb_uoffset_t fb_create_offset_vector(FbBuilder *b, const fb_uoffset_t *offs, size_t count);
fb_uoffset_t fb_create_sorted_table_vector_u32(
    FbBuilder *b,
    fb_uoffset_t *table_offs,
    size_t count,
    uint16_t key_vtable_slot
);

/* Table construction with default elision & vtable deduplication */
void         fb_start_table(FbBuilder *b);
void         fb_add_u8(FbBuilder *b, uint16_t slot, uint8_t v, uint8_t def);
void         fb_add_u16(FbBuilder *b, uint16_t slot, uint16_t v, uint16_t def);
void         fb_add_i32(FbBuilder *b, uint16_t slot, int32_t v, int32_t def);
void         fb_add_u32(FbBuilder *b, uint16_t slot, uint32_t v, uint32_t def);
void         fb_add_i64(FbBuilder *b, uint16_t slot, int64_t v, int64_t def);
void         fb_add_u64(FbBuilder *b, uint16_t slot, uint64_t v, uint64_t def);
void         fb_add_f32(FbBuilder *b, uint16_t slot, float v, float def);
void         fb_add_f64(FbBuilder *b, uint16_t slot, double v, double def);
void         fb_add_offset(FbBuilder *b, uint16_t slot, fb_uoffset_t off);
void         fb_add_struct(FbBuilder *b, uint16_t slot, const void *data, size_t size, size_t align);
fb_uoffset_t fb_end_table(FbBuilder *b);

/* Buffer finalization */
void fb_finish_with_ident(FbBuilder *b, fb_uoffset_t root_table, const char ident[4]);

#endif /* GLORP_FB_BUILDER_H */
